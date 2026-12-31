import { RdbHelper } from '../../common/db/RdbHelper';
import { LearningTaskRules } from '../../common/model/learning/LearningTask';
import { EasEventItem, EasEventType, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { TimetableTimeline } from '../timetable/data/TimetableTimeline';
import { STUDY_BUFFER, StudyPeriod, StudyPlanner, StudySlot } from './StudyPlanner';

export class StudyGoal {
  id: string = '';
  title: string = '自由自习';
  deadline: number = 0;
  exam: boolean = false;

  constructor(id: string = '', title: string = '自由自习', deadline: number = 0, exam: boolean = false) {
    this.id = id;
    this.title = title;
    this.deadline = deadline;
    this.exam = exam;
  }
}

/** 使用和“今日”一致的学期归属与事件来源，不受时间表当前翻到哪一周的影响。 */
export class StudyPlanData {
  goals: StudyGoal[] = [new StudyGoal()];
  private anchor: EasTimetable;
  private timeline?: TimetableTimeline;
  private events: EasEventItem[] = [];

  private constructor(anchor: EasTimetable) {
    this.anchor = anchor;
  }

  static async load(db: RdbHelper, anchorId: string, now: number): Promise<StudyPlanData> {
    const anchor = await db.getTimetableById(anchorId, true);
    if (!anchor) throw new Error('课表已变化，请重新打开');
    const data = new StudyPlanData(anchor);
    data.timeline = await TimetableTimeline.load(db, anchor, now);
    data.events = data.timeline ? await data.timeline.events(db, true) : await db.getEventsOfTimetable(anchorId, true);
    data.events = data.events.filter(row => row.type !== EasEventType.TAG && row.to > row.from);
    const goals: StudyGoal[] = [];
    const ids = data.timeline?.ids() ?? [anchor.id];
    for (const task of await db.getPendingLearningTasks()) {
      if (task.completedAt || (task.timetableId && !ids.includes(task.timetableId)) ||
        (task.platformCourseLink && !ids.includes(task.platformCourseLink.timetableId))) continue;
      const review = LearningTaskRules.reviewBlock(task);
      if (review && review.to > now) data.events.push(review);
      let deadline = LearningTaskRules.deadline(task);
      if (task.examId) {
        const exam = data.events.find(row => row.id === task.examId && row.type === EasEventType.EXAM);
        if (!exam) continue;
        deadline = Math.min(deadline || exam.from, exam.from);
      }
      if (deadline && deadline <= now) continue;
      const prefix = task.courseName && !task.title.includes(task.courseName) ? task.courseName + ' · ' : '';
      goals.push(new StudyGoal('task:' + task.id, prefix + task.title, deadline));
    }
    for (const event of data.events) {
      if (event.type !== EasEventType.EXAM || event.from <= now) continue;
      goals.push(new StudyGoal('exam:' + event.id, '复习' + event.name, event.from, true));
    }
    goals.sort((a, b) => (a.deadline || Number.MAX_SAFE_INTEGER) - (b.deadline || Number.MAX_SAFE_INTEGER));
    data.goals = data.goals.concat(goals);
    return data;
  }

  tableAt(time: number): EasTimetable | undefined {
    if (this.timeline) return this.timeline.termAt(time);
    return time >= this.anchor.startTime && time < this.anchor.endTime ? this.anchor : undefined;
  }

  suggest(now: number, minutes: number, period: StudyPeriod, goal: StudyGoal): StudySlot[] {
    const slots: StudySlot[] = [];
    const tables = this.timeline?.tables ?? [this.anchor];
    for (const table of tables) {
      for (const slot of StudyPlanner.suggest(table, this.events, now, minutes, period, goal.deadline)) {
        if (this.tableAt(slot.from)?.id === table.id) slots.push(slot);
      }
    }
    return slots.sort((a, b) => a.from - b.from).slice(0, 6);
  }

  // 用户可能在预览时切到其他窗口修改课表。复核选中的时间，不自动换成另一个时段。
  async save(db: RdbHelper, event: EasEventItem, goal: StudyGoal): Promise<void> {
    const previous = this.tableAt(event.from);
    const fresh = await StudyPlanData.load(db, this.anchor.id, Date.now());
    const table = fresh.tableAt(event.from);
    const target = fresh.goals.find(row => row.id === goal.id);
    if (!table || table.id !== previous?.id || table.code !== previous.code || event.timetableId !== table.id ||
      event.to > table.endTime || event.from <= Date.now()) throw new Error('课表或时间已变化，请重新选择时段');
    if (!target || target.deadline !== goal.deadline || target.title !== goal.title ||
      (target.deadline && event.to > target.deadline)) throw new Error('学习目标已变化，请重新选择');
    if ((event.personalReminderMinutes ?? -1) > 0 &&
      event.from - (event.personalReminderMinutes ?? 0) * 60000 <= Date.now()) throw new Error('请选择未来的提醒时间');
    const conflict = fresh.events.find(row => row.to > event.from && row.from < event.to);
    if (conflict) throw new Error('与“' + conflict.name + '”时间重叠');
    const adjacent = fresh.events.find(row => row.to + STUDY_BUFFER > event.from && row.from - STUDY_BUFFER < event.to);
    if (adjacent) throw new Error('与“' + adjacent.name + '”间隔不足 10 分钟');
    await db.addPersonalEvent(event, table.code);
  }
}

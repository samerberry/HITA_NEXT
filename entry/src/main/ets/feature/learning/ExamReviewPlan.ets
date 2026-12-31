import { LearningTask, LearningTaskKind, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { EasEventItem, EasEventType, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { StudyPlanner, StudySlot } from './StudyPlanner';

const STAGES: string[] = ['梳理知识点', '巩固基础', '练习重点题型', '模拟考试', '整理错题', '考前回顾'];

/** 只生成复习待办。已有计划视为占用，未确认的时段不写入时间表。 */
export class ExamReviewPlan {
  examId: string = '';
  examAt: number = 0;
  name: string = '';
  timetableId: string = '';
  code: string = '';
  days: number = 7;
  count: number = 3;
  minutes: number = 60;
  existing: number = 0;
  message: string = '';
  selected: StudySlot[] = [];
  candidates: StudySlot[] = [];
  stages: string[] = [];

  static build(table: EasTimetable, exam: EasEventItem, events: EasEventItem[], tasks: LearningTask[],
    now: number, days: number, count: number, minutes: number): ExamReviewPlan {
    const plan = new ExamReviewPlan();
    plan.examId = exam.id;
    plan.examAt = exam.from;
    plan.name = exam.name;
    plan.timetableId = table.id;
    plan.code = table.code;
    plan.days = days;
    plan.count = count;
    plan.minutes = minutes;
    if (exam.timetableId !== table.id || exam.type !== EasEventType.EXAM || exam.from <= now ||
      !Number.isInteger(count) || count < 1 || count > STAGES.length) {
      plan.message = '考试已变化或已开始';
      return plan;
    }
    const busy = events.filter(event => event.timetableId === table.id);
    const used = new Set<string>();
    for (const task of tasks) {
      if (task.kind !== LearningTaskKind.REVIEW || task.timetableId !== table.id) continue;
      if (task.examId === exam.id) {
        if (!task.completedAt && task.examAt && task.examAt !== exam.from) {
          plan.message = '考试已改期，请先调整复习日期';
          return plan;
        }
        const stage = STAGES.find(label => task.title === label || task.title.endsWith(' · ' + label));
        if (stage) used.add(stage);
        if (task.reviewMinutes || stage) plan.existing++;
      }
      const block = LearningTaskRules.reviewBlock(task);
      if (block) busy.push(block);
      else if (!task.completedAt && !task.allDay && task.dueAt > now) {
        // 手动待办只有截止时刻，避开该时刻即可，不替用户猜测复习时长。
        const point = new EasEventItem();
        point.from = task.dueAt - 1;
        point.to = task.dueAt;
        busy.push(point);
      }
    }
    const needed = count - plan.existing;
    if (needed <= 0) {
      plan.message = '已有 ' + plan.existing + ' 次复习，可增加总次数或在清单中调整';
      return plan;
    }
    plan.candidates = StudyPlanner.beforeExam(table, busy, now, minutes, exam.from, days);
    if (plan.candidates.length < needed) {
      plan.message = (plan.candidates.length ? '仅有 ' + plan.candidates.length + ' 个空档' : '考前暂无合适的空档') +
        '，请减少次数、缩短时长或扩大范围';
      return plan;
    }
    // 尽量分散到不同日期；日期不足时允许同一天分时段安排。
    const daysFree = plan.candidates.filter((slot, index) => index === 0 ||
      LearningTaskRules.dayStart(slot.from) !== LearningTaskRules.dayStart(plan.candidates[index - 1].from));
    const before = daysFree.filter(slot => slot.from < LearningTaskRules.dayStart(exam.from));
    const free = before.length >= needed ? before : daysFree.length >= needed ? daysFree : plan.candidates;
    const stages = STAGES.filter(label => !used.has(label));
    for (let i = 0; i < needed; i++) {
      const index = needed === 1 ? free.length - 1 : Math.round(i * (free.length - 1) / (needed - 1));
      plan.selected.push(free[index]);
      plan.stages.push(stages[needed === 1 ? stages.length - 1 : Math.round(i * (stages.length - 1) / (needed - 1))]);
    }
    return plan;
  }

  options(index: number): StudySlot[] {
    const start = index > 0 ? this.selected[index - 1].to : 0;
    const end = index + 1 < this.selected.length ? this.selected[index + 1].from : this.examAt;
    return this.candidates.filter(slot => slot.from >= start && slot.to <= end);
  }

  /** 在写事务内按最新课表、考试和待办重算，用户已预览的选择不得悄悄改时段。 */
  confirm(preview: ExamReviewPlan, remind: boolean): LearningTask[] {
    if (this.examAt !== preview.examAt || this.name !== preview.name || this.code !== preview.code ||
      this.timetableId !== preview.timetableId || this.examId !== preview.examId) throw new Error('考试已变化，请重新安排');
    if (this.message || !this.selected.length || this.selected.length !== preview.selected.length ||
      this.existing !== preview.existing || this.stages.some((title, i) => title !== preview.stages[i])) {
      throw new Error('复习安排已变化，请重新选择');
    }
    const result: LearningTask[] = [];
    let previous = 0;
    for (const slot of preview.selected) {
      if (slot.from < previous || !this.candidates.some(item => item.from === slot.from && item.to === slot.to)) {
        throw new Error('复习时段已变化，请重新选择');
      }
      const task = new LearningTask();
      task.kind = LearningTaskKind.REVIEW;
      task.title = this.name.slice(0, 100) + ' · ' + this.stages[result.length];
      task.examName = this.name;
      task.examId = this.examId;
      task.examAt = this.examAt;
      task.timetableId = this.timetableId;
      task.dueAt = slot.to;
      task.reviewMinutes = this.minutes;
      task.remindAt = remind ? slot.from : 0;
      result.push(task);
      previous = slot.to;
    }
    return result;
  }
}

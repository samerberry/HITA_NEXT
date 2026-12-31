import { EasEventItem, EasEventType, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { EVENING_START_MINUTES } from '../timetable/data/EveningCourseHint';

const MINUTE: number = 60000;
const STEP: number = 5 * MINUTE;
export const STUDY_BUFFER: number = 10 * MINUTE;
const DAYS: number = 7;
const MAX_SLOTS: number = 6;

export enum StudyPeriod {
  ANY = 0,
  MORNING = 1,
  AFTERNOON = 2,
  EVENING = 3
}

export class StudySlot {
  from: number = 0;
  to: number = 0;
  period: StudyPeriod = StudyPeriod.ANY;
}

/** 时间表的上下课时刻决定各段起止，残缺的自定义作息可以使用常规时段。 */
class StudyWindow {
  period: StudyPeriod;
  startMinute: number;
  endMinute: number;

  constructor(table: EasTimetable, period: StudyPeriod, opening: number, closing: number) {
    this.period = period;
    let first = closing;
    let last = opening;
    for (const lesson of table.scheduleStructure) {
      const start = lesson.from.hour * 60 + lesson.from.minute;
      const end = lesson.to.hour * 60 + lesson.to.minute;
      if (!(start < end && start < closing && end > opening)) continue;
      first = Math.min(first, start);
      last = Math.max(last, end);
    }
    // 只有接近首尾的节次才用来收窄窗口。午餐、晚餐和 22 点以后不安排自习。
    this.startMinute = first <= opening + 60 ? Math.max(first, opening) : opening;
    this.endMinute = last >= closing - 60 ? Math.min(last, closing) : closing;
  }
}

function roundUp(time: number): number {
  return Math.ceil(time / STEP) * STEP;
}

/** 按开始时间扫描实际课次，一次跳过重叠或间隔过短的占用段。 */
function firstFree(busy: EasEventItem[], start: number, end: number, duration: number): number {
  let from = roundUp(start);
  for (const event of busy) {
    if (event.to + STUDY_BUFFER <= from) continue;
    if (event.from - STUDY_BUFFER >= from + duration) break;
    from = roundUp(event.to + STUDY_BUFFER);
    if (from + duration > end) return 0;
  }
  return from + duration <= end ? from : 0;
}

export class StudyPlanner {
  /** events 包含所有需要避开的课次、考试和个人日程。截止时间为 0 表示不设限。 */
  static suggest(table: EasTimetable, events: EasEventItem[], now: number, minutes: number = 60,
    period: StudyPeriod = StudyPeriod.ANY, deadline: number = 0): StudySlot[] {
    return StudyPlanner.scan(table, events, now, minutes, period, deadline, now, DAYS, MAX_SLOTS);
  }

  /** 从开考日期往前倒推，在复习期内保留各天可选的时段，不受首页推荐条数限制。 */
  static beforeExam(table: EasTimetable, events: EasEventItem[], now: number, minutes: number,
    examAt: number, days: number): StudySlot[] {
    if (!Number.isInteger(days) || days < 1 || days > 30 || !Number.isSafeInteger(examAt) || examAt <= now) return [];
    const date = new Date(examAt);
    const start = new Date(date.getFullYear(), date.getMonth(), date.getDate() - days).getTime();
    return StudyPlanner.scan(table, events, now, minutes, StudyPeriod.ANY, examAt - STUDY_BUFFER,
      start, days + 1, (days + 1) * 3);
  }

  private static scan(table: EasTimetable, events: EasEventItem[], now: number, minutes: number,
    period: StudyPeriod, deadline: number, startDay: number, days: number, limit: number): StudySlot[] {
    if (!Number.isSafeInteger(now) || !Number.isSafeInteger(table.startTime) || table.startTime <= 0 ||
      !Number.isSafeInteger(table.endTime) || table.endTime <= table.startTime ||
      !Number.isSafeInteger(deadline) || deadline < 0 || ![30, 45, 60, 90, 120].includes(minutes)) return [];
    const duration = minutes * MINUTE;
    const first = Math.max(now + STUDY_BUFFER, table.startTime);
    const today = new Date(startDay);
    const after = new Date(today.getFullYear(), today.getMonth(), today.getDate() + days).getTime();
    const last = Math.min(table.endTime, after, deadline || after);
    if (first + duration > last) return [];

    const busy = events.filter(event => event.type !== EasEventType.TAG && event.to > event.from &&
      event.to + STUDY_BUFFER > first && event.from - STUDY_BUFFER < last)
      .sort((a: EasEventItem, b: EasEventItem): number => a.from - b.from);
    const windows: StudyWindow[] = [
      new StudyWindow(table, StudyPeriod.MORNING, 8 * 60, 12 * 60),
      new StudyWindow(table, StudyPeriod.AFTERNOON, 13 * 60 + 30, 18 * 60),
      new StudyWindow(table, StudyPeriod.EVENING, EVENING_START_MINUTES, 22 * 60)
    ];
    const slots: StudySlot[] = [];
    // 按本地自然日推进，每个时段只给一个时间，避免连续几条仅相差五分钟。
    for (let offset = 0; offset < days; offset++) {
      const date = new Date(today.getFullYear(), today.getMonth(), today.getDate() + offset);
      for (const window of windows) {
        if (period !== StudyPeriod.ANY && period !== window.period) continue;
        const start = Math.max(first, date.setHours(0, window.startMinute, 0, 0));
        const end = Math.min(last, date.setHours(0, window.endMinute, 0, 0));
        if (start + duration > end) continue;
        const from = firstFree(busy, start, end, duration);
        if (!from) continue;
        const slot = new StudySlot();
        slot.from = from;
        slot.to = from + duration;
        slot.period = window.period;
        slots.push(slot);
        if (slots.length === limit) return slots;
      }
    }
    return slots;
  }
}

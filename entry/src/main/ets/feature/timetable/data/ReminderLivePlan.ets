import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { CalendarReminderOptions } from './CalendarSyncStore';

// SCHEDULE only covers courses. Exam notifications are independent of this gate.
export const EXAM_LIVE_ENABLED: boolean = false;

export function courseLiveEnd(start: number, end: number): number {
  return Math.min(start + 5 * 60000, end);
}

export class ReminderLivePlan {
  course?: EasEventItem;
  exam?: EasEventItem;
  next: number = 0;

  static at(events: EasEventItem[], options: CalendarReminderOptions, now: number,
    localCourses: boolean = true): ReminderLivePlan {
    const plan = new ReminderLivePlan();
    if (!options.liveViews) return plan;
    for (const event of events) {
      const exam = event.type === EasEventType.EXAM;
      if (exam ? (!EXAM_LIVE_ENABLED || !options.exams) :
        (!localCourses || !options.classes || event.type !== EasEventType.CLASS)) continue;
      if (!Number.isFinite(event.from) || !Number.isFinite(event.to) || event.to <= event.from) continue;
      const end = exam ? event.to : courseLiveEnd(event.from, event.to);
      if (end <= now) continue;
      const open = event.from - (exam ? options.examMinutes : options.classMinutes) * 60000;
      const boundary = now < open ? open : (now < event.from ? event.from : end);
      if (!plan.next || boundary < plan.next) plan.next = boundary;
      if (now < open) continue;
      // Only prioritize the current occurrence until its reminder window closes.
      const previous = exam ? plan.exam : plan.course;
      if (previous && (previous.from < event.from || (previous.from === event.from && previous.id <= event.id))) continue;
      if (exam) plan.exam = event;
      else plan.course = event;
    }
    return plan;
  }
}

import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';

import { CalendarReminderOptions } from './CalendarSyncStore';

export class ReminderLivePlan {
  course?: EasEventItem;
  exam?: EasEventItem;
  next: number = 0;

  static at(events: EasEventItem[], options: CalendarReminderOptions, now: number): ReminderLivePlan {
    const plan = new ReminderLivePlan();
    if (!options.liveViews) return plan;
    for (const event of events) {
      const exam = event.type === EasEventType.EXAM;
      if (exam ? !options.exams : (!options.classes || event.type !== EasEventType.CLASS)) continue;
      if (!Number.isFinite(event.from) || !Number.isFinite(event.to) || event.to <= event.from || event.to <= now) continue;
      const open = event.from - (exam ? options.examMinutes : options.classMinutes) * 60000;
      const boundary = now < open ? open : (now < event.from ? event.from : event.to);
      if (!plan.next || boundary < plan.next) plan.next = boundary;
      if (now < open) continue;
      // Keep the ongoing occurrence until it ends; an upcoming one must not displace it.
      const previous = exam ? plan.exam : plan.course;
      if (previous && (previous.from < event.from || (previous.from === event.from && previous.id <= event.id))) continue;
      if (exam) plan.exam = event;
      else plan.course = event;
    }
    return plan;
  }
}

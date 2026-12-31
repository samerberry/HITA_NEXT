import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';

/** Only pick from painted events in this week. A merged class may have several original IDs. */
export function paneCourseForWeek(events: EasEventItem[], visible: Set<string>, selectedId: string,
  now: number): EasEventItem | undefined {
  let next: EasEventItem | undefined = undefined;
  let last: EasEventItem | undefined = undefined;
  for (const event of events) {
    if (event.type !== EasEventType.CLASS && event.type !== EasEventType.EXAM) continue;
    if (!visible.has(event.id) && !event.displayParts?.some(part => visible.has(part.id))) continue;
    if (event.id === selectedId || event.displayParts?.some(part => part.id === selectedId)) return event;
    if (event.to > now && (!next || event.from < next.from)) next = event;
    if (!last || event.from > last.from) last = event;
  }
  return next ?? last;
}

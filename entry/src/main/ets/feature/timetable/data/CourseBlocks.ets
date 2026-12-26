import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { CourseBatchEdit } from '../CourseBatchEdit';

/** 教务可能按小节返回同一门课。只合并显示副本，保留原课次及其主键。 */
export class CourseBlocks {
  static display(events: EasEventItem[]): EasEventItem[] {
    const result: EasEventItem[] = [];
    const last = new Map<string, number>();
    for (const event of events.slice().sort((a: EasEventItem, b: EasEventItem): number => a.from - b.from)) {
      const name = event.name.trim();
      if (event.type !== EasEventType.CLASS || !name || name === 'NULL' || !(event.to > event.from)) {
        result.push(event);
        continue;
      }
      const key = JSON.stringify([event.timetableId, event.subjectId, name, event.teacher.trim(), event.place.trim()]);
      const index = last.get(key);
      if (index !== undefined) {
        const previous = result[index];
        const gap = event.from - previous.to;
        const consecutive = previous.lastNumber <= 0 || event.fromNumber <= 0 ||
          event.fromNumber === previous.lastNumber + 1;
        if (gap <= 20 * 60000 && (gap < 0 || consecutive) &&
          new Date(previous.from).toDateString() === new Date(event.from).toDateString()) {
          const block = CourseBatchEdit.copy(previous);
          block.displayParts = (previous.displayParts ?? [previous]).concat(event.displayParts ?? [event]);
          block.to = Math.max(previous.to, event.to);
          if (event.to > previous.to) block.lastNumber = event.lastNumber;
          result[index] = block;
          continue;
        }
      }
      last.set(key, result.length);
      result.push(event);
    }
    return result;
  }
}

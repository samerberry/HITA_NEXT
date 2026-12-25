import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasEventItem, EasEventType, EasTimetable, WEEK_MILLIS } from '../../../common/model/timetable/TimetableModels';

/** 翻页的坐标是周一，教学周只在各自课表内有效。 */
export class TimetableTimeline {
  anchor: EasTimetable;
  tables: EasTimetable[] = [];
  first: number;
  last: number;
  private ends: Map<string, number> = new Map<string, number>();

  private constructor(anchor: EasTimetable, now: number) {
    this.anchor = anchor;
    this.first = EasTimetable.mondayMsOf(now);
    this.last = this.first;
  }

  private static group(table: EasTimetable): string {
    const match = /^(SHENZHEN|BENBU|WEIHAI)(:GRAD)?:/.exec(table.code);
    if (match) return match[0];
    if (table.timelineCampus === 'SHENZHEN' &&
      (!table.code || table.code.startsWith('LOCAL:') || table.code.startsWith('ICS:'))) return 'SHENZHEN:';
    return '';
  }

  static build(anchor: EasTimetable, tables: EasTimetable[], now: number): TimetableTimeline | undefined {
    const group = TimetableTimeline.group(anchor);
    if (!group || !(anchor.startTime > 0 && anchor.endTime > anchor.startTime)) return undefined;
    const timeline = new TimetableTimeline(anchor, now);
    const byTerm = new Map<string, EasTimetable>();
    for (const table of tables) {
      if (TimetableTimeline.group(table) !== group || !(table.startTime > 0 && table.endTime > table.startTime)) continue;
      const key = table.code || table.id;
      const previous = byTerm.get(key);
      if (!previous || table.id === anchor.id || (previous.id !== anchor.id && table.createdAt > previous.createdAt)) {
        byTerm.set(key, table);
      }
    }
    timeline.tables = Array.from(byTerm.values()).sort((a: EasTimetable, b: EasTimetable) =>
      b.startTime - a.startTime || (a.id === anchor.id ? -1 : b.id === anchor.id ? 1 : b.createdAt - a.createdAt));
    if (!timeline.tables.length) return undefined;
    for (const table of timeline.tables) {
      const end = EasTimetable.mondayMsOf(table.endTime - 1);
      timeline.first = Math.min(timeline.first, EasTimetable.mondayMsOf(table.startTime));
      timeline.last = Math.max(timeline.last, end);
      timeline.ends.set(table.id, end);
    }
    return timeline;
  }

  static async load(db: RdbHelper, anchor: EasTimetable, now: number): Promise<TimetableTimeline | undefined> {
    if (!TimetableTimeline.group(anchor)) return undefined;
    return TimetableTimeline.build(anchor, await db.getTimetables(true), now);
  }

  ids(): string[] {
    return this.tables.map((table: EasTimetable) => table.id);
  }

  // 较晚开学的课表优先。旧表因补考而延长，也不能在新学期结束后重新出现。
  termAt(date: number): EasTimetable | undefined {
    const monday = EasTimetable.mondayMsOf(date);
    const table = this.tables.find((item: EasTimetable) => item.startTime <= monday);
    return table && monday <= (this.ends.get(table.id) ?? 0) ? table : undefined;
  }

  weekAt(date: number): number {
    return this.termAt(date)?.getWeekNumber(date) ?? -1;
  }

  /** 假期借用相邻课表的坐标系画空网格，不将它的周次作为教学周显示。 */
  gridAt(date: number): EasTimetable {
    return this.tables.find((item: EasTimetable) => item.startTime <= date) ?? this.tables[this.tables.length - 1];
  }

  static offset(table: EasTimetable, monday: number): number {
    return Math.round((monday - table.startTime) / WEEK_MILLIS) + 1;
  }

  async events(db: RdbHelper, strict: boolean = false): Promise<EasEventItem[]> {
    const rows = await db.getTimelineEvents(this.ids(), strict);
    const lastClass = new Map<string, number>();
    const lastExam = new Map<string, number>();
    for (const row of rows) {
      const ends = row.type === EasEventType.CLASS ? lastClass : row.type === EasEventType.EXAM ? lastExam : undefined;
      if (ends) ends.set(row.timetableId, Math.max(ends.get(row.timetableId) ?? 0, row.to));
    }
    // 考试按绝对日期保留，但考试撑长的课表尾部不继续累加教学周。
    for (const table of this.tables) {
      const course = lastClass.get(table.id);
      const exam = lastExam.get(table.id);
      if (course && exam && exam > course && EasTimetable.mondayMsOf(exam) === this.ends.get(table.id)) {
        this.ends.set(table.id, EasTimetable.mondayMsOf(course));
      }
    }
    return rows.filter((event: EasEventItem) => event.type !== EasEventType.CLASS ||
      this.termAt(event.from)?.id === event.timetableId);
  }
}

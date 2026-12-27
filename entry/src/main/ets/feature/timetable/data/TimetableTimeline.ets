import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasEventItem, EasEventType, EasTimetable, WEEK_MILLIS } from '../../../common/model/timetable/TimetableModels';

// 补考保存后可能把旧课表的结束时间推到下一学期开学前后。
class TermTail {
  cutoff: number;
  endWeek: number;
  lastRegular: number = 0;
  hasLateExam: boolean = false;

  constructor(cutoff: number, endTime: number) {
    this.cutoff = cutoff;
    this.endWeek = EasTimetable.mondayMsOf(endTime - 1);
  }
}

/** 翻页的坐标是周一，教学周只在各自课表内有效。 */
export class TimetableTimeline {
  anchor: EasTimetable;
  tables: EasTimetable[] = [];
  first: number;
  last: number;
  private lastWeekBeforeBreak: Map<string, number> = new Map<string, number>();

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
    if (!table || monday >= table.endTime) return undefined;
    const lastWeek = this.lastWeekBeforeBreak.get(table.id);
    return lastWeek === undefined || monday <= lastWeek ? table : undefined;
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
    this.resolveExamGaps(rows);
    return rows.filter((event: EasEventItem) => event.type !== EasEventType.CLASS ||
      this.termAt(event.from)?.id === event.timetableId);
  }

  private resolveExamGaps(rows: EasEventItem[]): void {
    this.lastWeekBeforeBreak.clear();
    if (this.tables.length < 2) return;
    // 以课表保存的结束周为准。最后一堂课之后的复习周、考试周仍然可以排课。
    const tails = new Map<string, TermTail>();
    for (let i = 1; i < this.tables.length; i++) {
      const table = this.tables[i];
      const nextStart = this.tables[i - 1].startTime;
      const cutoff = EasTimetable.mondayMsOf(nextStart - 1);
      if (table.endTime <= cutoff || table.startTime >= cutoff) continue;
      tails.set(table.id, new TermTail(cutoff, table.endTime));
    }
    if (!tails.size) return;

    for (const row of rows) {
      const tail = tails.get(row.timetableId);
      if (!tail || (row.type !== EasEventType.CLASS && row.type !== EasEventType.EXAM)) continue;
      if (row.type === EasEventType.EXAM && row.from >= tail.cutoff) {
        if (EasTimetable.mondayMsOf(row.to) === tail.endWeek) tail.hasLateExam = true;
      } else {
        tail.lastRegular = Math.max(tail.lastRegular, row.to);
      }
    }
    // 仅排除与原学期相隔至少两个完整空周的开学前补考，保留此前的正常考试周。
    tails.forEach((tail: TermTail, id: string) => {
      if (!tail.hasLateExam || !tail.lastRegular) return;
      const monday = EasTimetable.mondayMsOf(tail.lastRegular);
      const emptyWeeks = Math.round((tail.cutoff - monday) / WEEK_MILLIS) - 1;
      if (emptyWeeks >= 2) this.lastWeekBeforeBreak.set(id, monday);
    });
  }
}

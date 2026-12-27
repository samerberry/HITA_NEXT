import { EasTimePeriodInDay, EasTimetable } from '../../../common/model/timetable/TimetableModels';

interface PhysicsRow {
  scheduleId?: string | number;
  subjectName?: string;
  classDate?: string;
  startTime?: string;
  endTime?: string;
  labName?: string;
  labAddress?: string;
  tableNo?: string | number;
  eduWeek?: string | number;
}

interface PhysicsCapture {
  status: string;
  rows?: PhysicsRow[];
}

interface PhysicsBlock {
  first: number;
  end: string;
}

const CLOCK: RegExp = /^(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?$/;
const WEIHAI_PERIODS: EasTimePeriodInDay[] = EasTimetable.getWeihaiTimeStructure();

// 大物实验大节独立于普通课表，晚间两种开课时间共用结束时间。
const PHYSICS_BLOCKS: Record<string, PhysicsBlock> = {
  '07:45': { first: 1, end: '09:30' },
  '10:05': { first: 3, end: '11:50' },
  '13:45': { first: 5, end: '15:30' },
  '16:05': { first: 7, end: '17:50' },
  '18:40': { first: 9, end: '20:25' },
  '19:00': { first: 9, end: '20:25' },
  '20:35': { first: 11, end: '22:30' }
};

export class WeihaiPhysicsLesson {
  scheduleId: string = '';
  name: string = '';
  date: string = '';
  lab: string = '';
  seat: string = '';
  place: string = '';
  from: number = 0;
  to: number = 0;
  first: number = -1;
  last: number = -1;
  eduWeek: number = 0;
  estimated: boolean = false;
}

export class WeihaiPhysicsResult {
  status: string = 'invalid';
  lessons: WeihaiPhysicsLesson[] = [];
}

export class WeihaiPhysicsParser {
  static parse(raw: string, physics: boolean = true): WeihaiPhysicsResult {
    const result: WeihaiPhysicsResult = new WeihaiPhysicsResult();
    try {
      let text: string = raw.trim();
      // ArkWeb 可能会给脚本返回的字符串再套一层 JSON 引号。
      if (text.startsWith('"')) text = (JSON.parse(text) as string).trim();
      if (text === 'pending') {
        result.status = 'pending';
        return result;
      }
      const capture: PhysicsCapture = JSON.parse(text) as PhysicsCapture;
      if (!capture || typeof capture.status !== 'string') return result;
      const status: string = capture.status;
      if (status !== 'ok' && status !== 'ok_page') {
        if (status === 'auth' || status === 'network' || /^server_-?\d{1,9}$/.test(status)) result.status = status;
        return result;
      }
      if (!Array.isArray(capture.rows) || capture.rows.length > 300) return result;
      const seen: Set<string> = new Set<string>();
      const lessons: WeihaiPhysicsLesson[] = [];
      for (const row of capture.rows) {
        const lesson: WeihaiPhysicsLesson | undefined = WeihaiPhysicsParser.lesson(row, physics);
        // 整批校验后再交给导入页，避免用不完整的数据替换已有实验。
        if (lesson === undefined) return result;
        const key: string = lesson.scheduleId ? 'id:' + lesson.scheduleId :
          JSON.stringify([lesson.name, String(lesson.from), lesson.lab]);
        if (seen.has(key)) continue;
        seen.add(key);
        lessons.push(lesson);
      }
      result.lessons = lessons.sort((a: WeihaiPhysicsLesson, b: WeihaiPhysicsLesson): number =>
        a.from - b.from || a.name.localeCompare(b.name));
      result.status = status;
    } catch (_) {
      // 非 JSON 或意外的网页返回值保留 invalid 状态。
    }
    return result;
  }

  private static field(value?: string | number): string {
    if (typeof value !== 'string' && typeof value !== 'number') return '';
    return String(value).replace(/[\s\u0000-\u001f\u007f]+/g, ' ').trim().slice(0, 240);
  }

  private static lesson(row: PhysicsRow, physics: boolean): WeihaiPhysicsLesson | undefined {
    if (!row || typeof row.subjectName !== 'string') return undefined;
    const lesson: WeihaiPhysicsLesson = new WeihaiPhysicsLesson();
    lesson.name = WeihaiPhysicsParser.field(row.subjectName);
    lesson.date = WeihaiPhysicsParser.field(row.classDate);
    const time: string = WeihaiPhysicsParser.field(row.startTime);
    const end = WeihaiPhysicsParser.field(row.endTime);
    if (!lesson.name || !WeihaiPhysicsParser.setTime(lesson, time, end, physics)) return undefined;

    const id: string = WeihaiPhysicsParser.field(row.scheduleId);
    lesson.scheduleId = id === '0' ? '' : id;
    lesson.lab = WeihaiPhysicsParser.field(row.labName) || WeihaiPhysicsParser.field(row.labAddress);
    const seat: string = WeihaiPhysicsParser.field(row.tableNo);
    lesson.seat = seat === '0' ? '' : seat;
    lesson.place = (lesson.lab || '实验室待定') + (lesson.seat ? ' · 座位 ' + lesson.seat : '');
    const week: string = WeihaiPhysicsParser.field(row.eduWeek);
    if (/^\d{1,2}$/.test(week) && Number(week) <= 53) lesson.eduWeek = Number(week);
    return lesson;
  }

  private static setTime(lesson: WeihaiPhysicsLesson, time: string, endTime: string, physics: boolean): boolean {
    const day: RegExpExecArray | null = /^(\d{4})-(\d{2})-(\d{2})$/.exec(lesson.date);
    if (!day || !CLOCK.test(time)) return false;
    const year: number = Number(day[1]);
    const month: number = Number(day[2]) - 1;
    const date: number = Number(day[3]);
    let clock: string = time.slice(0, 5);
    if (physics && clock === '08:00') clock = '07:45';
    if (physics && clock === '14:00') clock = '13:45';
    const hour: number = Number(clock.slice(0, 2));
    const minute: number = Number(clock.slice(3));
    const seconds = physics || time.length === 5 ? 0 : Number(time.slice(6));
    const start: Date = new Date(year, month, date, hour, minute, seconds);
    if (start.getFullYear() !== year || start.getMonth() !== month || start.getDate() !== date ||
      start.getHours() !== hour || start.getMinutes() !== minute) return false;
    lesson.from = start.getTime();
    if (!physics && WeihaiPhysicsParser.ordinaryTime(lesson, start, endTime)) return true;
    const block: PhysicsBlock | undefined = physics ? PHYSICS_BLOCKS[clock] : undefined;
    if (block) {
      lesson.first = block.first;
      lesson.last = block.first + 1;
      lesson.to = new Date(year, month, date, Number(block.end.slice(0, 2)), Number(block.end.slice(3))).getTime();
    } else {
      lesson.estimated = true;
      lesson.to = lesson.from + 105 * 60 * 1000;
      if (new Date(lesson.to).getDate() !== date) return false;
    }
    return true;
  }

  private static ordinaryTime(lesson: WeihaiPhysicsLesson, start: Date, endTime: string): boolean {
    const first = WEIHAI_PERIODS.findIndex((period: EasTimePeriodInDay) =>
      period.from.hour === start.getHours() && period.from.minute === start.getMinutes() && start.getSeconds() === 0);
    // 平台明确给出结束时间时，保留真实时段。两端都符合学校作息才标节次。
    const end = new Date(start.getTime());
    if (CLOCK.test(endTime)) {
      const hour = Number(endTime.slice(0, 2));
      const minute = Number(endTime.slice(3, 5));
      const second = endTime.length === 5 ? 0 : Number(endTime.slice(6));
      end.setHours(hour, minute, second, 0);
      if (end.getTime() > lesson.from && end.getDate() === start.getDate() &&
        end.getHours() === hour && end.getMinutes() === minute) {
        lesson.to = end.getTime();
        const last = WEIHAI_PERIODS.findIndex((period: EasTimePeriodInDay) =>
          period.to.hour === hour && period.to.minute === minute && second === 0);
        if (first >= 0 && last >= first) {
          lesson.first = first + 1;
          lesson.last = last + 1;
        }
        return true;
      }
    }
    if (first < 0) return false;
    // 只提供开始时刻时，按所在大节结束，避免从偶数节跨到下一大节。
    const last = Math.min(first + 1 - first % 2, WEIHAI_PERIODS.length - 1);
    const finish = WEIHAI_PERIODS[last].to;
    lesson.first = first + 1;
    lesson.last = last + 1;
    lesson.to = end.setHours(finish.hour, finish.minute, 0, 0);
    return true;
  }
}

/**
 * TimetableModels.ets - local timetable/event domain models ported from HITA_X
 * (Timetable/TimeInDay/TimePeriodInDay/TermSubject/EventItem/SubjectColor).
 * Time values are epoch-ms numbers. Enums stored as name strings in RDB.
 */

export const DAY_MILLIS: number = 24 * 60 * 60 * 1000;
export const WEEK_MILLIS: number = 7 * DAY_MILLIS;
/** 威海开放实验平台的课次按实际日期排课，独立于教务的周次基准。 */
export const WEIHAI_PHYSICS_FIELD: string = 'wh-openlab-dxwl';

/** 生成简易 id（原 UUID；ArkTS 侧以 时间戳+随机 兜底，后续可换 UUID Kit）。 */
export function newId(): string {
  return Date.now().toString(36) + '-' + Math.floor(Math.random() * 0x7fffffff).toString(36);
}

/** 科目类型（TermSubject.TYPE）。 */
export enum EasSubjectType {
  COM_A = 'COM_A',   // 必修-考试
  COM_B = 'COM_B',   // 必修-考察
  OPT_A = 'OPT_A',   // 选修-专选
  OPT_B = 'OPT_B',   // 选修-任选
  MOOC = 'MOOC',     // 慕课
  TAG = 'TAG'
}

/** 事件类型（EventItem.TYPE）。 */
export enum EasEventType {
  CLASS = 'CLASS',
  EXAM = 'EXAM',
  OTHER = 'OTHER',
  TAG = 'TAG'
}

/** 一天内时刻（TimeInDay.kt 直迁）。 */
export class EasTimeInDay {
  hour: number = 0;
  minute: number = 0;

  constructor(h: number, m: number) {
    this.hour = h;
    this.minute = m;
  }

  /** 由 ms 时间戳取本地时刻。 */
  static fromTimestamp(ts: number): EasTimeInDay {
    const d: Date = new Date(ts);
    return new EasTimeInDay(d.getHours(), d.getMinutes());
  }

  toString(): string {
    if (this.minute === 0) {
      return this.hour.toString() + ':00';
    }
    return this.hour.toString() + ':' + (this.minute < 10 ? '0' : '') + this.minute.toString();
  }

  compareTo(o: EasTimeInDay): number {
    return this.hour === o.hour ? this.minute - o.minute : this.hour - o.hour;
  }

  before(timeInDay: EasTimeInDay): boolean {
    return this.compareTo(timeInDay) < 0;
  }

  after(timeInDay: EasTimeInDay): boolean {
    return this.compareTo(timeInDay) >= 0;
  }

  /** 距离另一时刻的分钟数。 */
  distanceInMinutes(hour: number, minute: number): number {
    return (hour - this.hour) * 60 + minute - this.minute;
  }

  getAdded(minutes: number): EasTimeInDay {
    let m: number = this.minute + minutes;
    let h: number = this.hour + Math.floor(m / 60);
    m = ((m % 60) + 60) % 60;
    return new EasTimeInDay(h, m);
  }

  toMills(): number {
    return (this.hour * 60 * 60 * 1000 + this.minute * 60 * 1000);
  }

  equals(o: EasTimeInDay | undefined): boolean {
    return o !== undefined && o !== null && this.hour === o.hour && this.minute === o.minute;
  }
}

/** 时间段（TimePeriodInDay.kt 直迁；构造时拷贝）。 */
export class EasTimePeriodInDay {
  from: EasTimeInDay = new EasTimeInDay(0, 0);
  to: EasTimeInDay = new EasTimeInDay(0, 0);

  constructor(f: EasTimeInDay, t: EasTimeInDay) {
    this.from = f.getAdded(0);
    this.to = t.getAdded(0);
  }

  static ofHour(fh: number, fm: number, th: number, tm: number): EasTimePeriodInDay {
    return new EasTimePeriodInDay(new EasTimeInDay(fh, fm), new EasTimeInDay(th, tm));
  }

  getLengthInMinutes(): number {
    return this.from.distanceInMinutes(this.to.hour, this.to.minute);
  }

  toString(): string {
    return this.from.toString() + '-' + this.to.toString();
  }

  /** 拷贝。 */
  clone(): EasTimePeriodInDay {
    return new EasTimePeriodInDay(this.from, this.to);
  }

  contains(tm: EasTimeInDay): boolean {
    return (this.from.before(tm) && tm.before(this.to)) || tm.equals(this.from) || tm.equals(this.to);
  }

  /** 是否包含某 ms 时刻（严格在开区间内，对应原 contains(ts)：from.before && t.before(to)）。 */
  containsTimestamp(ts: number): boolean {
    const t: EasTimeInDay = EasTimeInDay.fromTimestamp(ts);
    return this.from.before(t) && t.before(this.to);
  }
}

/** 课表（Timetable.kt 直迁；scheduleStructure 以 JSON 落库）。 */
export class EasTimetable {
  id: string = newId();
  name: string = '';
  code: string = '';
  // 仅本地/日历课表主动同步选课时设置；教务课表直接使用 code 确定校区。
  timelineCampus: string = '';
  startTime: number = 0;
  endTime: number = 0;
  createdAt: number = Date.now();
  scheduleStructure: EasTimePeriodInDay[] = EasTimetable.getDefaultTimeStructure();

  /** 某时间戳对应第几周（周一0点为界；超出学期末返回 -1）。 */
  getWeekNumber(ts: number): number {
    const mondayMs: number = EasTimetable.mondayMsOf(ts);
    if (mondayMs > this.endTime) {
      return -1;
    }
    const x: number = Math.round((mondayMs - this.startTime) / WEEK_MILLIS);
    return x < 0 ? -1 : x + 1;
  }

  /** 第 week 周、dow（周一=1）的第 start..end 节 起止 ms。 */
  getTimestamps(week: number, dow: number, start: number, end: number): number[] {
    const startOfDay: number = this.startTime +
      (week - 1) * WEEK_MILLIS + (dow - 1) * DAY_MILLIS;
    const fromPeriod: EasTimePeriodInDay = this.scheduleStructure[start - 1];
    const toPeriod: EasTimePeriodInDay = this.scheduleStructure[end - 1];
    return [startOfDay + fromPeriod.from.toMills(), startOfDay + toPeriod.to.toMills()];
  }

  transformTimePeriod(start: number, end: number): EasTimePeriodInDay {
    return new EasTimePeriodInDay(this.scheduleStructure[start - 1].from,
      this.scheduleStructure[end - 1].to);
  }

  /** 由时间段反查节次区间 (start节, end节)。 */
  transformCourseNumber(period: EasTimePeriodInDay): number[] {
    let start: number = 0;
    let end: number = 0;
    for (let i = 0; i < this.scheduleStructure.length; i++) {
      if (this.scheduleStructure[i].contains(period.from)) {
        start = i;
      }
      if (this.scheduleStructure[i].contains(period.to)) {
        end = i;
      }
    }
    return [start + 1, end + 1];
  }

  setScheduleStructure(tp: EasTimePeriodInDay, position: number): void {
    if (position < this.scheduleStructure.length) {
      const target: EasTimePeriodInDay = this.scheduleStructure[position];
      target.from = tp.from.getAdded(0);
      target.to = tp.to.getAdded(0);
    }
  }

  static getDefaultTimeStructure(): EasTimePeriodInDay[] {
    const res: EasTimePeriodInDay[] = [];
    res.push(EasTimePeriodInDay.ofHour(8, 30, 9, 20));
    res.push(EasTimePeriodInDay.ofHour(9, 25, 10, 15));
    res.push(EasTimePeriodInDay.ofHour(10, 30, 11, 20));
    res.push(EasTimePeriodInDay.ofHour(11, 25, 12, 15));
    res.push(EasTimePeriodInDay.ofHour(14, 0, 14, 50));
    res.push(EasTimePeriodInDay.ofHour(14, 55, 15, 45));
    res.push(EasTimePeriodInDay.ofHour(16, 0, 16, 50));
    res.push(EasTimePeriodInDay.ofHour(16, 55, 17, 45));
    res.push(EasTimePeriodInDay.ofHour(18, 45, 19, 35));
    res.push(EasTimePeriodInDay.ofHour(19, 40, 20, 30));
    res.push(EasTimePeriodInDay.ofHour(20, 45, 21, 35));
    res.push(EasTimePeriodInDay.ofHour(21, 40, 22, 30));
    return res;
  }

  /** 本部本科作息，与安卓端 CampusDefaultSchedule 的本部表一致。 */
  static getBenbuTimeStructure(): EasTimePeriodInDay[] {
    return [
      EasTimePeriodInDay.ofHour(8, 0, 8, 50),
      EasTimePeriodInDay.ofHour(8, 55, 9, 45),
      EasTimePeriodInDay.ofHour(10, 0, 10, 50),
      EasTimePeriodInDay.ofHour(10, 55, 11, 45),
      EasTimePeriodInDay.ofHour(13, 45, 14, 35),
      EasTimePeriodInDay.ofHour(14, 40, 15, 30),
      EasTimePeriodInDay.ofHour(15, 45, 16, 35),
      EasTimePeriodInDay.ofHour(16, 40, 17, 30),
      EasTimePeriodInDay.ofHour(18, 30, 19, 20),
      EasTimePeriodInDay.ofHour(19, 25, 20, 15),
      EasTimePeriodInDay.ofHour(20, 30, 21, 20),
      EasTimePeriodInDay.ofHour(21, 25, 22, 15)
    ];
  }

  /** 本部本科教务表使用“BENBU:学年学期”，研究生另有 GRAD: 标识。 */
  static isBenbuUndergraduateCode(code: string): boolean {
    const term = /^BENBU:(\d{4})-(\d{4})-?0?[1-4]$/.exec(code);
    return term !== null && Number(term[2]) === Number(term[1]) + 1;
  }

  /** 仅补齐原样截短的本科默认表，自定义钟点和扩展节次保持不变。 */
  static completeBenbuSchedule(code: string, current: EasTimePeriodInDay[]): EasTimePeriodInDay[] | undefined {
    if (current.length === 0 || current.length >= 12 || !EasTimetable.isBenbuUndergraduateCode(code)) return undefined;
    const defaults = EasTimetable.getBenbuTimeStructure();
    return current.every((period: EasTimePeriodInDay, index: number): boolean =>
      defaults[index].from.equals(period.from) && defaults[index].to.equals(period.to)) ? defaults : undefined;
  }

  /** 威海校区作息（与安卓端 WeihaiEASWebSource 保持一致）。 */
  static getWeihaiTimeStructure(): EasTimePeriodInDay[] {
    const res: EasTimePeriodInDay[] = [];
    res.push(EasTimePeriodInDay.ofHour(8, 0, 8, 45));
    res.push(EasTimePeriodInDay.ofHour(9, 0, 9, 45));
    res.push(EasTimePeriodInDay.ofHour(10, 5, 10, 50));
    res.push(EasTimePeriodInDay.ofHour(11, 5, 11, 50));
    res.push(EasTimePeriodInDay.ofHour(14, 0, 14, 45));
    res.push(EasTimePeriodInDay.ofHour(15, 0, 15, 45));
    res.push(EasTimePeriodInDay.ofHour(16, 5, 16, 50));
    res.push(EasTimePeriodInDay.ofHour(17, 5, 17, 50));
    res.push(EasTimePeriodInDay.ofHour(18, 40, 19, 25));
    res.push(EasTimePeriodInDay.ofHour(19, 40, 20, 25));
    res.push(EasTimePeriodInDay.ofHour(20, 45, 21, 30));
    res.push(EasTimePeriodInDay.ofHour(21, 45, 22, 30));
    return res;
  }

  /** 某 ms 所在周的周一 0 点。 */
  static mondayMsOf(ts: number): number {
    const d: Date = new Date(ts);
    d.setHours(0, 0, 0, 0);
    const dow: number = EasTimetable.dowOfMs(d.getTime());
    return d.getTime() - (dow - 1) * DAY_MILLIS;
  }

  /** 星期几：周一=1 … 周日=7（对应 TimeTools.getDow）。 */
  static dowOfMs(ts: number): number {
    const d: Date = new Date(ts);
    const wd: number = d.getDay(); // 0=Sun
    return wd === 0 ? 7 : wd;
  }

  /** 结构 JSON 编解码（落库）。 */
  static encodeStructure(structure: EasTimePeriodInDay[]): string {
    const arr: Array<Record<string, number>> = [];
    for (let i = 0; i < structure.length; i++) {
      arr.push({
        'fh': structure[i].from.hour,
        'fm': structure[i].from.minute,
        'th': structure[i].to.hour,
        'tm': structure[i].to.minute
      });
    }
    return JSON.stringify(arr);
  }

  static decodeStructure(raw: string): EasTimePeriodInDay[] {
    const out: EasTimePeriodInDay[] = [];
    if (raw === undefined || raw === null || raw.length === 0) {
      return EasTimetable.getDefaultTimeStructure();
    }
    try {
      const arr: Array<Record<string, Object>> = JSON.parse(raw) as Array<Record<string, Object>>;
      for (let i = 0; i < arr.length; i++) {
        const it: Record<string, Object> = arr[i];
        const num = (k: string): number => {
          const v = it[k];
          return v === undefined || v === null ? 0 : Number(v);
        };
        out.push(EasTimePeriodInDay.ofHour(num('fh'), num('fm'), num('th'), num('tm')));
      }
    } catch (e) {
      return EasTimetable.getDefaultTimeStructure();
    }
    return out;
  }
}

/** 科目（TermSubject.kt 直迁；color 为 ARGB int）。 */
export class EasTermSubject {
  id: string = newId();
  name: string = '';
  timetableId: string = '';
  type: EasSubjectType = EasSubjectType.COM_A;
  field: string = '';
  credit: number = 0;
  school: string = '';
  countInSPA: boolean = false;
  code: string = '';
  key: string = '';
  createdAt: number = Date.now();
  // 色板在白字对比度达标的亮度范围内选色，避免绘制时被二次压暗。
  private static readonly palette: number[] = [
    0xFF2D63C8, 0xFF007667, 0xFFB8421D, 0xFF834DB7,
    0xFFB53268, 0xFF576E16, 0xFF01728F, 0xFF945904,
    0xFF494BAF, 0xFFA33739, 0xFF20763B, 0xFF974C8A,
    0xFF355575, 0xFF745238, 0xFF6943CF, 0xFF853D59
  ];
  color: number = EasTermSubject.palette[0];

  /** 重新配色时轮换首色，保证连续点击也能得到另一组搭配。 */
  static rearrange(previous: number[]): number[] {
    const used: number[] = [];
    if (previous.length === 0) return used;
    const start = EasTermSubject.palette.indexOf(previous[0] >>> 0) + 1;
    for (let i = 0; i < previous.length; i++) {
      used.push(EasTermSubject.nextColor(used, start));
    }
    return used;
  }

  /** 优先选使用次数最少、离最近已有色最远的颜色。手选色和旧课表颜色也参与比较。 */
  static nextColor(used: number[], start: number = 0): number {
    const colors = EasTermSubject.palette;
    let best = colors[0];
    let fewest = used.length + 1;
    let largest = -1;
    for (let i = 0; i < colors.length; i++) {
      const candidate = colors[(start + i) % colors.length];
      let count = 0;
      let nearest = Number.MAX_VALUE;
      for (const color of used) {
        if ((color & 0xFFFFFF) === (candidate & 0xFFFFFF)) {
          count++;
        } else {
          nearest = Math.min(nearest, EasTermSubject.distance(candidate, color));
        }
      }
      // 色板用完后，从上一门课的对比色开始下一轮。
      const score = count > 0 ? EasTermSubject.distance(candidate, used[used.length - 1]) : nearest;
      if (count < fewest || (count === fewest && score > largest)) {
        best = candidate;
        largest = score;
        fewest = count;
      }
    }
    return best;
  }

  // Redmean 加权色差的平方。按红色分量调整红蓝权重，绿色差异更容易被察觉。
  private static distance(a: number, b: number): number {
    const r1 = (a >> 16) & 255;
    const r2 = (b >> 16) & 255;
    const weight = (r1 + r2) / 512;
    const g = ((a >> 8) & 255) - ((b >> 8) & 255);
    const blue = (a & 255) - (b & 255);
    return (2 + weight) * (r1 - r2) * (r1 - r2) + 4 * g * g + (3 - weight) * blue * blue;
  }
}

/** 事件/课程实例（EventItem.kt 直迁）。 */
/** 上次导入或更新时教务端的一节课：名称与起止时间定位课次，signature 记录会单独变化的字段。 */
export class EasImportBaseEntry {
  name: string = '';
  from: number = 0;
  to: number = 0;
  signature: string = '';

  constructor(name: string, from: number, to: number, signature: string) {
    this.name = name;
    this.from = from;
    this.to = to;
    this.signature = signature;
  }
}

export class EasEventItem {
  id: string = newId();
  type: EasEventType = EasEventType.CLASS;
  name: string = 'NULL';
  place: string = '';
  teacher: string = '';
  subjectId: string = '';
  timetableId: string = '';
  from: number = 0;
  to: number = 0;
  fromNumber: number = 0;
  lastNumber: number = 0;
  createdAt: number = Date.now();
  /** 课程颜色由科目填充；考试颜色按事件保存，0 表示使用默认颜色。 */
  color: number = 0;
  /** 仅供连堂显示和编辑选择使用，不写入数据库。 */
  displayParts?: EasEventItem[];
  /** 教务考试的校区、学期、课程和考试类型，用于同步改期。 */
  examSource: string = '';
  /** 本机私人日程的提醒提前量。未设置或 -1 表示关闭，预约仍沿用馆方日程的单独规则。 */
  personalReminderMinutes?: number;

  static getTagInstance(name: string): EasEventItem {
    const result: EasEventItem = new EasEventItem();
    result.type = EasEventType.TAG;
    result.name = name;
    return result;
  }

  /** 距开始时间的分钟差（abs）。 */
  getFromTimeDistance(): number {
    return Math.round(Math.abs(this.from - Date.now()) / 60000);
  }

  getDurationInMinutes(): number {
    return Math.round((this.to - this.from) / 60000);
  }

  /** 星期几（周一=1）。 */
  getDow(): number {
    return EasTimetable.dowOfMs(this.from);
  }

  containsTimestamp(ts: number): boolean {
    return this.from < ts && this.to > ts;
  }

  /** 某时间戳在事件中的进度 0..1。 */
  getProgress(ts: number): number {
    if (ts < this.from) {
      return 0;
    }
    if (ts > this.to) {
      return 1;
    }
    if (this.to === this.from) {
      return 1;
    }
    return (ts - this.from) / (this.to - this.from);
  }
}

/** 科目颜色投影（SubjectColor.kt）。 */
export class EasSubjectColor {
  id: string = '';
  color: number = 0;
}

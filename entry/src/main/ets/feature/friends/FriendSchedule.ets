import { util } from '@kit.ArkTS';
import {
  DAY_MILLIS, WEEK_MILLIS, EasEventItem, EasEventType, EasTimetable, EasTimeInDay
} from '../../common/model/timetable/TimetableModels';
import { FriendOccurrence, FriendPeriod, SharedTimetable } from './FriendCodec';

const MINUTE: number = 60000;
const DETAILS_PER_PERSON: number = 4;
// HITA1 的日期和节次统一按 Asia/Shanghai 解释，不能随设备时区改变。
const OFFSET: number = 8 * 60 * MINUTE;

function dayStart(ms: number): number {
  return Math.floor((ms + OFFSET) / DAY_MILLIS) * DAY_MILLIS - OFFSET;
}

function monday(ms: number): number {
  const day = dayStart(ms);
  const weekday = new Date(day + OFFSET).getUTCDay();
  return day - ((weekday + 6) % 7) * DAY_MILLIS;
}

function minutes(time: EasTimeInDay): number {
  if (!Number.isInteger(time.hour) || !Number.isInteger(time.minute) || time.hour < 0 ||
    time.minute < 0 || time.minute >= 60 || time.hour * 60 + time.minute > 1440) {
    throw new Error('课表节次时间无效');
  }
  return time.hour * 60 + time.minute;
}

export class FriendSlot {
  day: number;
  period: number;
  from: number;
  to: number;
  busy: string[] = [];
  unknown: string[] = [];
  details: string[] = [];
  // 只影响与上一节连选，不影响本节单独查询。
  busyBefore: boolean = false;

  constructor(day: number, period: number, from: number, to: number) {
    this.day = day;
    this.period = period;
    this.from = from;
    this.to = to;
  }

  get free(): boolean {
    return this.busy.length === 0 && this.unknown.length === 0;
  }
}

export class FriendSchedule {
  // 从数据库中的有效课次构建快照，不能按周次模板重排，否则会复活已停课的课次。
  static share(table: EasTimetable, events: EasEventItem[], nickname: string, full: boolean = false,
    shareId: string = ''): SharedTimetable {
    if (!table.id || !Number.isSafeInteger(table.startTime) || !Number.isSafeInteger(table.endTime) ||
      table.startTime <= 0 || table.endTime <= table.startTime || table.scheduleStructure.length === 0) {
      throw new Error('课表缺少有效的学期或节次信息');
    }
    const result = new SharedTimetable();
    result.shareId = shareId || util.generateRandomUUID();
    result.nickname = nickname.trim();
    if (!result.nickname) throw new Error('请填写分享昵称');
    result.mode = full ? 'full' : 'busy';
    result.timetableName = '课表';
    result.termName = '学期';
    result.startMillis = table.startTime;
    result.endMillis = table.endTime;
    let previous = 0;
    for (const period of table.scheduleStructure) {
      const from = minutes(period.from);
      const to = minutes(period.to);
      if (from < previous || to <= from) throw new Error('课表节次重叠或时间无效');
      result.periods.push(new FriendPeriod(from, to));
      previous = to;
    }
    const first = dayStart(table.startTime);
    const after = dayStart(table.endTime) + DAY_MILLIS;
    for (const event of events) {
      if (event.timetableId !== table.id ||
        (event.type !== EasEventType.CLASS && event.type !== EasEventType.EXAM)) continue;
      if (!Number.isSafeInteger(event.from) || !Number.isSafeInteger(event.to) || event.to <= event.from) {
        throw new Error('存在时间无效的课程或考试，请检查课表');
      }
      if (event.to <= first || event.from >= after) continue;
      const start = Math.max(first, event.from);
      const end = Math.min(after, event.to);
      if (!full) {
        result.occurrences.push(new FriendOccurrence(start, end));
        continue;
      }
      const name = event.name.trim() || (event.type === EasEventType.EXAM ? '考试' : '课程');
      let index = result.courses.indexOf(name);
      if (index < 0) {
        index = result.courses.length;
        result.courses.push(name);
      }
      result.occurrences.push(new FriendOccurrence(start, end, index, event.place.trim()));
    }
    if (result.occurrences.length === 0) throw new Error('这张课表暂无可用的课程或考试');
    return result;
  }

  static weekCount(table: SharedTimetable): number {
    return Math.floor((monday(table.endMillis) - monday(table.startMillis)) / WEEK_MILLIS) + 1;
  }

  static weekOf(table: SharedTimetable, now: number): number {
    const current = Math.floor((now - monday(table.startMillis)) / WEEK_MILLIS) + 1;
    return Math.max(1, Math.min(FriendSchedule.weekCount(table), current));
  }

  // 以第一张表为网格，逐日排列。各校区作息不同，按绝对时刻比较左闭右开的课次区间。
  static week(own: SharedTimetable, friends: SharedTimetable[], week: number,
    personal: EasEventItem[] = []): FriendSlot[] {
    const start = monday(own.startMillis) + (week - 1) * WEEK_MILLIS;
    const slots: FriendSlot[] = [];
    for (let day = 1; day <= 7; day++) {
      const date = start + (day - 1) * DAY_MILLIS;
      for (let i = 0; i < own.periods.length; i++) {
        const period = own.periods[i];
        slots.push(new FriendSlot(day, i + 1, date + period.startMinute * MINUTE, date + period.endMinute * MINUTE));
      }
    }
    FriendSchedule.mark(slots, own, start);
    // 私人日程只遮住本机网格的对应时段，不会进入分享快照或好友详情。
    for (const row of personal) {
      if (row.type !== EasEventType.OTHER || row.from >= start + WEEK_MILLIS || row.to <= start) continue;
      for (let i = 0; i < slots.length; i++) {
        const slot = slots[i];
        const previous = slots[i - 1];
        if (row.from < slot.to && row.to > slot.from && !slot.busy.includes(own.nickname)) {
          slot.busy.push(own.nickname);
          slot.details.push(own.nickname + ' · 私人日程');
        }
        if (previous && previous.day === slot.day && row.from < slot.from && row.to > previous.to) {
          slot.busyBefore = true;
        }
      }
    }
    for (const friend of friends) FriendSchedule.mark(slots, friend, start);
    return slots;
  }

  static consecutive(slots: FriendSlot[], from: number): FriendSlot[] {
    const index = slots.findIndex((slot: FriendSlot) => slot.from === from);
    if (index < 0 || !slots[index].free) return [];
    const result: FriendSlot[] = [slots[index]];
    for (let i = index + 1; i < slots.length; i++) {
      const next = slots[i];
      const previous = slots[i - 1];
      const gap = next.from - previous.to;
      if (!next.free || next.busyBefore || next.day !== previous.day || next.period !== previous.period + 1 ||
        gap < 0 || gap > 20 * MINUTE) break;
      result.push(next);
    }
    return result;
  }

  private static mark(slots: FriendSlot[], table: SharedTimetable, weekStart: number): void {
    const first = dayStart(table.startMillis);
    const after = dayStart(table.endMillis) + DAY_MILLIS;
    const events = table.occurrences.filter((event: FriendOccurrence): boolean =>
      event.startMillis < weekStart + WEEK_MILLIS && event.endMillis > weekStart)
      .sort((a: FriendOccurrence, b: FriendOccurrence): number => a.startMillis - b.startMillis);
    for (let i = 0; i < slots.length; i++) {
      const slot = slots[i];
      const previous = slots[i - 1];
      if (!table.occurrences.length || !(first <= slot.from && slot.to <= after)) {
        slot.unknown.push(table.nickname);
        continue;
      }
      let busy = false;
      const details: string[] = [];
      for (const event of events) {
        if (event.startMillis >= slot.to) break;
        if (event.endMillis <= slot.from) {
          if (previous && previous.day === slot.day && event.endMillis > previous.to) slot.busyBefore = true;
          continue;
        }
        busy = true;
        if (table.mode !== 'full') break;
        const name = table.courses[event.courseIndex] || '有课';
        const detail = table.nickname + ' · ' + name + (event.place ? ' · ' + event.place : '');
        if (details.includes(detail)) continue;
        // 同一人同一格的详情有上限，避免大量重叠课次把整个周视图撑大。
        if (details.length >= DETAILS_PER_PERSON) {
          details.push(table.nickname + ' · 另有重叠安排');
          break;
        }
        details.push(detail);
      }
      if (busy) slot.busy.push(table.nickname);
      for (const detail of details) slot.details.push(detail);
    }
  }
}

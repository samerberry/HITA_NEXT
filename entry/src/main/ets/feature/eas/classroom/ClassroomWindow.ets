import {
  DAY_MILLIS, WEEK_MILLIS, EasTimeInDay, EasTimePeriodInDay
} from '../../../common/model/timetable/TimetableModels';
import { ClassroomAvailability, ClassroomRoom, EmptyClassroomData } from './EmptyClassroomData';
import { EmptyClassroomDisplay } from './EmptyClassroomDisplay';

const MINUTE: number = 60000;
const BEIJING: number = 8 * 60 * MINUTE;
const MAX_BREAK: number = 20 * MINUTE;
const DAYS: string[] = ['日', '一', '二', '三', '四', '五', '六'];

function validTimestamp(ms: number): boolean {
  return Number.isSafeInteger(ms) && ms > 0 && Number.isFinite(new Date(ms + BEIJING).getTime());
}

function dayStart(ms: number): number {
  return Math.floor((ms + BEIJING) / DAY_MILLIS) * DAY_MILLIS - BEIJING;
}

function clock(time: EasTimeInDay): number {
  if (!time || !Number.isInteger(time.hour) || !Number.isInteger(time.minute) ||
    time.hour < 0 || time.minute < 0 || time.minute >= 60) return -1;
  return (time.hour * 60 + time.minute) * MINUTE;
}

function clockLabel(ms: number): string {
  const minutes = Math.floor(ms / MINUTE);
  return Math.floor(minutes / 60).toString().padStart(2, '0') + ':' + (minutes % 60).toString().padStart(2, '0');
}

// 仅传本人课表和选定时段，不携带好友身份、课表口令或其他人的上课内容。
export class ClassroomTarget {
  from: number;
  to: number;
  timetableId: string;

  constructor(from: number, to: number, timetableId: string) {
    this.from = from;
    this.to = to;
    this.timetableId = timetableId;
  }
}

function validTarget(target: ClassroomTarget): boolean {
  return !!target && validTimestamp(target.from) && validTimestamp(target.to) &&
    target.from < target.to && target.to <= dayStart(target.from) + DAY_MILLIS;
}

// 起止时间均为当日零点起的毫秒数。课间可计入连续时长，已上了一部分的课不算完整一节。
export class ClassroomOpening {
  status: ClassroomAvailability = ClassroomAvailability.UNKNOWN;
  start: number = 0;
  end: number = 0;
  from: number = 0;
  to: number = 0;
  fullPeriods: number = 0;

  duration(): number {
    return this.to - this.from;
  }

  until(): string {
    return this.duration() > 0 ? clockLabel(this.to) : '';
  }
}

export class ClassroomWindow {
  day: number;
  start: number;
  end: number;

  private constructor(day: number, start: number, end: number) {
    this.day = day;
    this.start = start;
    this.end = end;
  }

  static coversDates(target: ClassroomTarget, start: number, end: number): boolean {
    return validTarget(target) && validTimestamp(start) && validTimestamp(end) && start <= end &&
      target.from >= dayStart(start) && target.to <= dayStart(end) + DAY_MILLIS;
  }

  static validSchedule(schedule: EasTimePeriodInDay[]): boolean {
    if (!Array.isArray(schedule) || !schedule.length) return false;
    let previous = 0;
    for (const period of schedule) {
      if (!period) return false;
      const left = clock(period.from);
      const right = clock(period.to);
      if (left < previous || left >= right || right > DAY_MILLIS) return false;
      previous = right;
    }
    return true;
  }

  // 从指定时刻所在节或下一节起算，不将尚未上课前的空档、午休或未知节次推定为空闲。
  static opening(room: ClassroomRoom, day: number, schedule: EasTimePeriodInDay[], from: number): ClassroomOpening {
    const result = new ClassroomOpening();
    if (!Number.isInteger(from) || from < 0 || from >= DAY_MILLIS || !ClassroomWindow.validSchedule(schedule) ||
      !room || !Number.isInteger(room.periodCount) || !Array.isArray(room.occupied) || !Array.isArray(room.unknown)) {
      return result;
    }
    for (let i = 0; i < schedule.length; i++) {
      const right = clock(schedule[i].to);
      if (right <= from) continue;
      const left = clock(schedule[i].from);
      if (result.end && left - result.to > MAX_BREAK) break;
      const state = EmptyClassroomData.availability(room, day, i + 1, i + 1);
      if (!result.start) result.status = state;
      if (state !== ClassroomAvailability.FREE) break;
      if (!result.start) {
        result.start = i + 1;
        result.from = Math.max(left, from);
      }
      result.end = i + 1;
      result.to = right;
      if (left >= from) result.fullPeriods++;
    }
    return result;
  }

  // 本人课表和当前教务校区可能采用不同作息。只要与 [from, to) 有交集就需要核对该节。
  static match(target: ClassroomTarget, schedule: EasTimePeriodInDay[]): ClassroomWindow | undefined {
    if (!validTarget(target) || !ClassroomWindow.validSchedule(schedule)) return undefined;
    const midnight = dayStart(target.from);
    const from = target.from - midnight;
    const to = target.to - midnight;
    let start = 0;
    let end = 0;
    let previous = 0;
    for (let i = 0; i < schedule.length; i++) {
      const left = clock(schedule[i].from);
      const right = clock(schedule[i].to);
      if (left < to && right > from) {
        if (start && left - previous > MAX_BREAK) return undefined;
        if (!start) start = i + 1;
        end = i + 1;
      }
      previous = right;
    }
    if (!start || !end) return undefined;
    return new ClassroomWindow(new Date(midnight + BEIJING).getUTCDay() || 7, start, end);
  }

  static week(from: number, firstMonday: number): number {
    if (!validTimestamp(from) || !validTimestamp(firstMonday) ||
      new Date(firstMonday + BEIJING).getUTCDay() !== 1) return 0;
    const week = Math.floor((from - dayStart(firstMonday)) / WEEK_MILLIS) + 1;
    return week >= 1 && week <= EmptyClassroomDisplay.PICKER_WEEKS ? week : 0;
  }

  static label(target: ClassroomTarget): string {
    if (!validTarget(target)) return '';
    const date = new Date(target.from + BEIJING);
    const midnight = dayStart(target.from);
    return (date.getUTCMonth() + 1) + '月' + date.getUTCDate() + '日 周' + DAYS[date.getUTCDay()] + ' · ' +
      clockLabel(target.from - midnight) + '–' + clockLabel(target.to - midnight);
  }

  availability(room: ClassroomRoom): ClassroomAvailability {
    if (!room || !Number.isInteger(room.periodCount) ||
      !Array.isArray(room.occupied) || !Array.isArray(room.unknown)) return ClassroomAvailability.UNKNOWN;
    return EmptyClassroomData.availability(room, this.day, this.start, this.end);
  }
}

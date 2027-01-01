import { EasTermSubject, EasEventItem, EasTimePeriodInDay, EasTimetable, WEEK_MILLIS } from '../../../common/model/timetable/TimetableModels';
import { CourseBatchEdit } from '../../timetable/CourseBatchEdit';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

function selectionWeeks(expression: string, parity: string): number[] {
  let source = expression.replace(/\s/g, '').replace(/[，、]/g, ',').replace(/[至到~～]/g, '-');
  const suffix = /(?:\(([单双])周?\)|([单双]))$/.exec(source);
  if (suffix) {
    parity = suffix[1] || suffix[2];
    source = source.slice(0, suffix.index);
  }
  const weeks = new Set<number>();
  for (const part of source.split(',')) {
    const range = /^(\d+)(?:-(\d+))?$/.exec(part);
    if (!range) return [];
    const first = Number(range[1]);
    const last = Number(range[2] || range[1]);
    if (first < 1 || first > last || last > 33) return [];
    for (let week = first; week <= last; week++) {
      if (parity === '单' && week % 2 === 0 || parity === '双' && week % 2 !== 0) continue;
      weeks.add(week);
    }
  }
  return Array.from(weeks);
}

function meetingEvents(line: string, course: ShenzhenSelectedCourse, table: EasTimetable,
  color: number): EasEventItem[] {
  const text = line.replace(/[！-～]/g, (c: string): string => String.fromCharCode(c.charCodeAt(0) - 65248))
    .replace(/[–—]/g, '-');
  const parts = /^(.+?)周(?:\s*\(([单双])周?\))?\s*,\s*星期([一二三四五六日天])\s*第\s*(\d+)(?:\s*-\s*(\d+))?\s*节(?:\s+(.*))?$/.exec(text);
  if (!parts) return [];
  const day = parts[3] === '天' ? 7 : '一二三四五六日'.indexOf(parts[3]) + 1;
  const first = Number(parts[4]);
  const last = Number(parts[5] || parts[4]);
  if (first < 1 || first > last || last > table.scheduleStructure.length) return [];
  const events: EasEventItem[] = [];
  for (const week of selectionWeeks(parts[1], parts[2] || '')) {
    const times = table.getTimestamps(week, day, first, last);
    const event = new EasEventItem();
    event.name = course.name;
    event.subjectId = course.key;
    event.timetableId = table.id;
    event.teacher = course.teacher;
    event.place = parts[6] || '';
    event.fromNumber = first;
    event.lastNumber = last;
    event.from = times[0];
    event.to = times[1];
    event.color = color;
    events.push(event);
  }
  return events;
}

/** 预览与正式课表相互独立；仅在用户主动同步时复制已排课的课次。 */
export class ShenzhenSelectionPreview {
  table: EasTimetable = new EasTimetable();
  courses: ShenzhenSelectedCourse[] = [];
  events: EasEventItem[] = [];
  /** 课格较窄，优先显示体育项目；同步始终读取原名的 events。 */
  gridEvents: EasEventItem[] = [];
  incomplete: string[] = [];
  weeks: number[] = [];
  firstWeek: number = 1;
  credits: number = 0;
  hasCalendar: boolean = false;
  defaultSchedule: boolean = false;

  firstWeekFor(keys: string[]): number {
    let first = 0;
    for (const event of this.events) {
      if (!keys.includes(event.subjectId)) continue;
      const week = this.table.getWeekNumber(event.from);
      if (week > 0 && (!first || week < first)) first = week;
    }
    return first;
  }

  /** 按本地自然日比较，距离开学恰好七天时全天可预览。 */
  static canPreview(startTime: number, now: number = Date.now()): boolean {
    if (!Number.isFinite(startTime) || !Number.isFinite(now) || startTime <= 0) return false;
    const threshold = new Date(now);
    threshold.setHours(0, 0, 0, 0);
    threshold.setDate(threshold.getDate() + 7);
    return new Date(startTime).getTime() >= threshold.getTime();
  }

  static build(courses: ShenzhenSelectedCourse[], start: number | undefined,
    schedule: EasTimePeriodInDay[]): ShenzhenSelectionPreview {
    const result = new ShenzhenSelectionPreview();
    result.courses = courses;
    const table = result.table;
    // 绘制器会跳过非正时间戳。校历缺失时用固定的周一计算相对周次，不显示日期。
    result.hasCalendar = start !== undefined && Number.isFinite(start) && start > 0;
    table.startTime = result.hasCalendar ? EasTimetable.mondayMsOf(start as number) : new Date(2001, 0, 1).getTime();
    result.defaultSchedule = schedule.length === 0 || schedule.some((period: EasTimePeriodInDay, i: number): boolean =>
      period.getLengthInMinutes() <= 0 || (i > 0 && period.from.before(schedule[i - 1].to)));
    if (!result.defaultSchedule) table.scheduleStructure = schedule;
    const used: number[] = [];
    let maxWeek = 0;
    for (let i = 0; i < courses.length; i++) {
      const course = courses[i];
      result.credits += course.credits;
      const color = EasTermSubject.nextColor(used);
      const events: EasEventItem[] = [];
      for (const line of course.lines) {
        const meetings = meetingEvents(line, course, table, color);
        if (meetings.length === 0) {
          // 有一段无法识别就保留整门课在清单里，避免把不完整的安排当成完整周表。
          events.length = 0;
          break;
        }
        events.push(...meetings);
      }
      if (events.length === 0) {
        result.incomplete.push(course.key);
        continue;
      }
      for (const event of events) {
        const week = Math.floor((event.from - table.startTime) / WEEK_MILLIS) + 1;
        result.firstWeek = maxWeek === 0 ? week : Math.min(result.firstWeek, week);
        maxWeek = Math.max(maxWeek, week);
        if (course.sportsProject) {
          const card = CourseBatchEdit.copy(event);
          card.name = course.sportsProject;
          result.gridEvents.push(card);
        } else {
          result.gridEvents.push(event);
        }
      }
      used.push(color);
      result.events.push(...events);
    }
    result.credits = Number(result.credits.toFixed(2));
    table.endTime = table.startTime + maxWeek * WEEK_MILLIS - 1;
    for (let week = 1; week <= maxWeek; week++) result.weeks.push(week);
    return result;
  }
}

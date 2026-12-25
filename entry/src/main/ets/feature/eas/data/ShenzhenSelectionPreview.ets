import { EasEventItem, EasTimePeriodInDay, EasTimetable, WEEK_MILLIS } from '../../../common/model/timetable/TimetableModels';
import { CourseColorModel } from '../../timetable/views/CourseColorModel';
import { EasTermItem } from '../model/EasModels';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

// 教学年从秋季开始，次年春、夏仍属同一学年。优先用学期名称，保留接口原始代码。
function termOrder(term: EasTermItem): number {
  const year = parseInt(term.yearCode, 10);
  const season = /[秋春夏冬寒]/.exec(term.termName);
  const index = season ? '秋春夏'.indexOf(season[0]) : Number(term.termCode) - 1;
  return index >= 0 && index < 3 ? year * 3 + index : -1;
}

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
  incomplete: string[] = [];
  weeks: number[] = [];
  credits: number = 0;
  hasCalendar: boolean = false;
  defaultSchedule: boolean = false;

  static nextTerm(terms: EasTermItem[], timetableCode: string, now: Date = new Date()): EasTermItem | undefined {
    const current = terms.find((term: EasTermItem) => term.isCurrent);
    const local = terms.find((term: EasTermItem) => timetableCode === 'SHENZHEN:' + term.getCode());
    const month = now.getMonth() + 1;
    const year = now.getFullYear() - (month < 9 ? 1 : 0);
    const estimate = year * 3 + (month === 1 || month >= 9 ? 0 : month < 7 ? 1 : 2);
    // 无教学学期标记时优先参考当前课表，但不让多年前的历史课表决定预览学期。
    const order = current ? termOrder(current) :
      local && Math.abs(termOrder(local) - estimate) <= 1 ? termOrder(local) : estimate;
    if (order < 0) return undefined;
    return terms.find((term: EasTermItem) => termOrder(term) === order + 1);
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
    let maxWeek = 0;
    for (let i = 0; i < courses.length; i++) {
      const course = courses[i];
      result.credits += course.credits;
      const color = CourseColorModel.toColor(211 + i * 137, 0.72, 0.78);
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
        maxWeek = Math.max(maxWeek, Math.floor((event.from - table.startTime) / WEEK_MILLIS) + 1);
      }
      result.events.push(...events);
    }
    result.credits = Number(result.credits.toFixed(2));
    table.endTime = table.startTime + maxWeek * WEEK_MILLIS - 1;
    for (let week = 1; week <= maxWeek; week++) result.weeks.push(week);
    return result;
  }
}

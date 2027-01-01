import { DAY_MILLIS, EasEventItem, EasTimePeriodInDay } from '../../../common/model/timetable/TimetableModels';
import { ShenzhenSelectionPreview } from './ShenzhenSelectionPreview';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

export const PLAN_LABELS: string[] = ['方案 A', '方案 B', '方案 C'];
export const PLAN_DAYS: string[] = ['一', '二', '三', '四', '五', '六', '日'];

/** 模拟与教务预览只共享值，不共享任何可修改的对象。 */
export function planCourseCopy(course: ShenzhenSelectedCourse): ShenzhenSelectedCourse {
  const next = new ShenzhenSelectedCourse();
  next.key = course.key;
  next.name = course.name;
  next.teacher = course.teacher;
  next.code = course.code;
  next.section = course.section || '';
  // 试排只保留展示分类。提交所需的凭据和开放状态只在实时选课页面使用。
  next.categoryName = course.categoryName || '';
  next.natureName = course.natureName || '';
  next.selectionModeName = course.selectionModeName || '';
  next.credits = course.credits;
  next.lines = course.lines.slice();
  return next;
}

export function planCourseValid(course: ShenzhenSelectedCourse): boolean {
  return !!course && typeof course.key === 'string' && !!course.key && typeof course.name === 'string' &&
    !!course.name.trim() && typeof course.teacher === 'string' && typeof course.code === 'string' &&
    typeof course.section === 'string' && Number.isFinite(course.credits) && course.credits >= 0 &&
    (course.categoryName === undefined || typeof course.categoryName === 'string') &&
    (course.natureName === undefined || typeof course.natureName === 'string') &&
    (course.selectionModeName === undefined || typeof course.selectionModeName === 'string') &&
    Array.isArray(course.lines) && course.lines.every((line: string) => typeof line === 'string');
}

function rangeLabel(first: number, last: number): string {
  return first === last ? first.toString() : first.toString() + '-' + last.toString();
}

export function planWeekLabel(values: number[]): string {
  const weeks = Array.from(new Set<number>(values)).sort((a: number, b: number): number => a - b);
  const parts: string[] = [];
  for (let i = 0; i < weeks.length; i++) {
    const start = weeks[i];
    while (i + 1 < weeks.length && weeks[i + 1] === weeks[i] + 1) i++;
    parts.push(rangeLabel(start, weeks[i]));
  }
  return parts.join('、');
}

export function planMeeting(weeks: string, day: number, first: number, last: number, place: string): string {
  if (!PLAN_DAYS[day - 1] || first < 1 || last < first) throw new Error('请检查上课日和节次');
  const expression = weeks.trim().replace(/^第/, '').replace(/周$/, '').replace(/[（(]([单双])周?[）)]$/, '$1')
    .replace(/周([单双])$/, '$1');
  return (expression + '周,星期' + PLAN_DAYS[day - 1] + '第' + rangeLabel(first, last) + '节 ' + place.trim()).trim();
}

export class PlanConflict {
  names: string = '';
  day: number = 0;
  first: number = 0;
  last: number = 0;
  weeks: number[] = [];

  detail(): string {
    return '第 ' + planWeekLabel(this.weeks) + ' 周 · 周' + PLAN_DAYS[this.day - 1] + ' · ' +
      rangeLabel(this.first, this.last) + ' 节';
  }
}

/** 只统计已完整排课的课程。早八按有第一节课的天数计，空档按同日首末课之间的空节计。 */
export class ShenzhenCoursePlan {
  preview: ShenzhenSelectionPreview = new ShenzhenSelectionPreview();
  mornings: number = 0;
  gaps: number = 0;
  conflicts: PlanConflict[] = [];

  static build(courses: ShenzhenSelectedCourse[], start: number, schedule: EasTimePeriodInDay[]): ShenzhenCoursePlan {
    const result = new ShenzhenCoursePlan();
    result.preview = ShenzhenSelectionPreview.build(courses.map(planCourseCopy), start, schedule);
    const perDay = new Map<number, EasEventItem[]>();
    const table = result.preview.table;
    for (const event of result.preview.events) {
      const day = Math.floor((event.from - table.startTime) / DAY_MILLIS);
      const items: EasEventItem[] = perDay.get(day) || [];
      items.push(event);
      perDay.set(day, items);
    }
    const conflicts = new Map<string, PlanConflict>();
    perDay.forEach((events: EasEventItem[], day: number) => {
      const week = Math.floor(day / 7) + 1;
      const dow = day % 7 + 1;
      const slots = new Set<number>();
      let first = table.scheduleStructure.length;
      let last = 0;
      for (let i = 0; i < events.length; i++) {
        const a = events[i];
        first = Math.min(first, a.fromNumber);
        last = Math.max(last, a.lastNumber);
        for (let s = a.fromNumber; s <= a.lastNumber; s++) slots.add(s);
        for (let j = i + 1; j < events.length; j++) {
          const b = events[j];
          const begin = Math.max(a.fromNumber, b.fromNumber);
          const end = Math.min(a.lastNumber, b.lastNumber);
          if (begin > end || a.subjectId === b.subjectId) continue;
          const key = JSON.stringify([a.subjectId, b.subjectId, dow, begin, end]);
          let conflict = conflicts.get(key);
          if (!conflict) {
            conflict = new PlanConflict();
            conflict.names = a.name + ' 与 ' + b.name;
            conflict.day = dow;
            conflict.first = begin;
            conflict.last = end;
            conflicts.set(key, conflict);
          }
          if (!conflict.weeks.includes(week)) conflict.weeks.push(week);
        }
      }
      if (slots.has(1)) result.mornings++;
      result.gaps += last - first + 1 - slots.size;
    });
    result.conflicts = Array.from(conflicts.values());
    return result;
  }

  /** 同号教学班默认换班。同名且课号不同的班允许共存。 */
  replacement(course: ShenzhenSelectedCourse): ShenzhenSelectedCourse | undefined {
    const code = course.code.trim().toUpperCase();
    if (!code) return undefined;
    return this.preview.courses.find(item => item.code.trim().toUpperCase() === code);
  }

  adding(course: ShenzhenSelectedCourse, replaceKey: string = ''): ShenzhenSelectedCourse[] {
    const rows = this.preview.courses.slice();
    if (!planCourseValid(course)) throw new Error('请填写课程名称并检查学分');
    if (rows.some(item => item.key === course.key && item.key !== replaceKey)) throw new Error('该教学班已在方案中');
    const target = replaceKey || this.replacement(course)?.key || '';
    const index = rows.findIndex(item => item.key === target);
    if (target && index < 0) throw new Error('原教学班已变化，请重新选择');
    if (index >= 0) {
      const previous = rows[index];
      const same = previous.code && course.code ?
        previous.code.trim().toUpperCase() === course.code.trim().toUpperCase() :
        previous.name.trim() === course.name.trim();
      if (!same) throw new Error('换班请选择同一门课的其他教学班');
      rows[index] = planCourseCopy(course);
    } else {
      rows.push(planCourseCopy(course));
    }
    return rows;
  }
}

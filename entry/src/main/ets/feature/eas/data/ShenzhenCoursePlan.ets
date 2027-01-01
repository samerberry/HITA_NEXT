import { DAY_MILLIS, EasEventItem, EasTimePeriodInDay } from '../../../common/model/timetable/TimetableModels';
import { ShenzhenSelectionPreview } from './ShenzhenSelectionPreview';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

const PLAN_DAYS: string[] = ['一', '二', '三', '四', '五', '六', '日'];

/** 为清单和周表复制展示字段，避免修改教务原始数据。 */
export function planCourseCopy(course: ShenzhenSelectedCourse): ShenzhenSelectedCourse {
  const next = new ShenzhenSelectedCourse();
  next.key = course.key;
  next.name = course.name;
  next.sportsProject = course.sportsProject || '';
  next.teacher = course.teacher;
  next.code = course.code;
  next.section = course.section || '';
  // 提交所需的凭据和开放状态只在实时选课页面使用。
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
    (course.sportsProject === undefined || typeof course.sportsProject === 'string') &&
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
  keys: string[] = [];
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

/** 教务已选和清单共用一张周表，仅对排课完整的课程检查时间冲突。 */
export class ShenzhenCoursePlan {
  preview: ShenzhenSelectionPreview = new ShenzhenSelectionPreview();
  conflicts: PlanConflict[] = [];
  pendingKeys: string[] = [];
  conflictKeys: string[] = [];

  /** 同一个教学任务以教务为准。不同教学班可并排比较，不隐式替换清单中的任何一项。 */
  static forSelection(selected: ShenzhenSelectedCourse[], pending: ShenzhenSelectedCourse[],
    start: number, schedule: EasTimePeriodInDay[]): ShenzhenCoursePlan {
    const rows = new Map<string, ShenzhenSelectedCourse>();
    for (const row of selected) rows.set(row.key, row);
    const keys: string[] = [];
    for (const row of pending) {
      if (rows.has(row.key)) continue;
      keys.push(row.key);
      rows.set(row.key, row);
    }
    const plan = ShenzhenCoursePlan.build(Array.from(rows.values()), start, schedule);
    plan.pendingKeys = keys;
    return plan;
  }

  /** 同课号的多个备选班只计一次。缺少学分或同课号学分不一致时不猜总数。 */
  static estimatedCredits(courses: ShenzhenSelectedCourse[]): number | undefined {
    const seen = new Map<string, number>();
    let total = 0;
    for (const course of courses) {
      if (!(course.credits > 0)) return undefined;
      const code = course.code.trim().toUpperCase();
      const key = code ? 'code:' + code : 'task:' + course.key;
      if (seen.has(key)) {
        if (seen.get(key) !== course.credits) return undefined;
        continue;
      }
      seen.set(key, course.credits);
      total += course.credits;
    }
    return Number(total.toFixed(2));
  }

  static build(courses: ShenzhenSelectedCourse[], start: number, schedule: EasTimePeriodInDay[]): ShenzhenCoursePlan {
    const result = new ShenzhenCoursePlan();
    result.preview = ShenzhenSelectionPreview.build(courses.map(planCourseCopy), start, schedule);
    const perDay = new Map<number, EasEventItem[]>();
    const table = result.preview.table;
    for (const event of result.preview.gridEvents) {
      const day = Math.floor((event.from - table.startTime) / DAY_MILLIS);
      const items: EasEventItem[] = perDay.get(day) || [];
      items.push(event);
      perDay.set(day, items);
    }
    const conflicts = new Map<string, PlanConflict>();
    perDay.forEach((events: EasEventItem[], day: number) => {
      const week = Math.floor(day / 7) + 1;
      const dow = day % 7 + 1;
      for (let i = 0; i < events.length; i++) {
        const a = events[i];
        for (let j = i + 1; j < events.length; j++) {
          const b = events[j];
          const begin = Math.max(a.fromNumber, b.fromNumber);
          const end = Math.min(a.lastNumber, b.lastNumber);
          if (begin > end || a.subjectId === b.subjectId) continue;
          const key = JSON.stringify([a.subjectId, b.subjectId, dow, begin, end]);
          let conflict = conflicts.get(key);
          if (!conflict) {
            conflict = new PlanConflict();
            conflict.keys = [a.subjectId, b.subjectId];
            conflict.names = a.name + ' 与 ' + b.name;
            conflict.day = dow;
            conflict.first = begin;
            conflict.last = end;
            conflicts.set(key, conflict);
          }
          if (!conflict.weeks.includes(week)) conflict.weeks.push(week);
        }
      }
    });
    result.conflicts = Array.from(conflicts.values());
    const keys = new Set<string>();
    for (const conflict of result.conflicts) {
      for (const id of conflict.keys) keys.add(id);
    }
    result.conflictKeys = Array.from(keys);
    return result;
  }
}

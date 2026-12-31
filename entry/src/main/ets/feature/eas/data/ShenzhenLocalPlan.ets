import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasEventType, EasTimetable, EasTimePeriodInDay, WEEK_MILLIS } from '../../../common/model/timetable/TimetableModels';
import { TimetableSnapshot } from '../../timetable/data/TimetableHistory';
import { EasTermItem } from '../model/EasModels';
import { planMeeting, planWeekLabel } from './ShenzhenCoursePlan';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

export class ShenzhenPlanTerm {
  term: EasTermItem = new EasTermItem();
  tableId: string = '';
  start: number = 0;
  schedule: EasTimePeriodInDay[] = [];

  static create(year: number, code: number): ShenzhenPlanTerm {
    const item = new ShenzhenPlanTerm();
    item.term.yearCode = year.toString() + '-' + (year + 1).toString();
    item.term.yearName = item.term.yearCode;
    item.term.termCode = code.toString();
    item.term.termName = ['', '秋季', '春季', '夏季', '冬季'][code] || '';
    return item;
  }
}

class LocalSlot {
  day: number = 1;
  first: number = 1;
  last: number = 1;
  weeks: number[] = [];
  place: string = '';
}

/** 进入模拟时就地确定学期，不等待正在进行的教务请求，也不把临时学期传回导入表单。 */
export class ShenzhenLocalPlan {
  static async tables(context: common.Context): Promise<EasTimetable[]> {
    try {
      const db = RdbHelper.getInstance();
      await db.init(context);
      return await db.getTimetables();
    } catch (_) {
      return [];
    }
  }

  static terms(tables: EasTimetable[], preferredId: string, hint?: EasTermItem, now: number = Date.now()): ShenzhenPlanTerm[] {
    const date = new Date(now);
    const month = date.getMonth() + 1;
    const year = date.getFullYear() - (month < 8 ? 1 : 0);
    const current = ShenzhenPlanTerm.create(year, month === 1 || month >= 8 ? 1 : month <= 5 ? 2 : 3);
    const terms = new Map<string, ShenzhenPlanTerm>();
    let localCurrent = '';
    for (const table of tables) {
      const match = /^SHENZHEN:(\d{4})-(\d{4})-?([1234])$/.exec(table.code);
      if (!match || Number(match[2]) !== Number(match[1]) + 1) continue;
      const entry = ShenzhenPlanTerm.create(Number(match[1]), Number(match[3]));
      const key = entry.term.getCode();
      if (terms.has(key) && table.id !== preferredId) continue;
      entry.tableId = table.id;
      entry.schedule = table.scheduleStructure;
      entry.start = table.startTime;
      terms.set(key, entry);
      if (now >= table.startTime && now <= table.endTime && (!localCurrent || table.id === preferredId)) localCurrent = key;
    }
    for (const y of [year + 1, year, year - 1]) {
      for (const season of [3, 2, 1]) {
        const entry = ShenzhenPlanTerm.create(y, season);
        if (!terms.has(entry.term.getCode())) terms.set(entry.term.getCode(), entry);
      }
    }
    if (hint?.yearCode && hint.termCode) {
      const entry = terms.get(hint.getCode()) || new ShenzhenPlanTerm();
      entry.term = hint;
      terms.set(hint.getCode(), entry);
    }
    const selected = hint?.getCode() || localCurrent || current.term.getCode();
    return Array.from(terms.values()).sort((a: ShenzhenPlanTerm, b: ShenzhenPlanTerm): number => {
      if (a.term.getCode() === selected) return -1;
      if (b.term.getCode() === selected) return 1;
      return b.term.getCode().localeCompare(a.term.getCode());
    });
  }

  static async read(option: ShenzhenPlanTerm): Promise<ShenzhenSelectedCourse[]> {
    if (!option.tableId) return [];
    // 历史接口在同一只读事务中检查当前账号并取出本表课程，不加载考试或私人日程。
    const snapshot = (await RdbHelper.getInstance().getTimetableHistory(option.tableId)).current;
    if (snapshot.timetable.code.replace(/-(\d)$/, '$1') !== 'SHENZHEN:' + option.term.getCode()) return [];
    option.start = snapshot.timetable.startTime;
    option.schedule = snapshot.timetable.scheduleStructure;
    return ShenzhenLocalPlan.project(snapshot);
  }

  static project(snapshot: TimetableSnapshot): ShenzhenSelectedCourse[] {
    const courses = new Map<string, ShenzhenSelectedCourse>();
    const times = new Map<string, Map<string, LocalSlot>>();
    const table = snapshot.timetable;
    for (const event of snapshot.events) {
      if (event.type !== EasEventType.CLASS || event.timetableId !== table.id) continue;
      const key = event.subjectId || event.name;
      if (!courses.has(key)) {
        const subject = snapshot.subjects.find(item => item.id === event.subjectId);
        const course = new ShenzhenSelectedCourse();
        course.key = 'local-' + key;
        course.name = event.name;
        course.teacher = event.teacher;
        course.code = subject?.code || '';
        course.credits = subject?.credit || 0;
        courses.set(key, course);
        times.set(key, new Map<string, LocalSlot>());
      }
      const slots = times.get(key);
      if (!slots) continue;
      const day = new Date(event.from).getDay() || 7;
      const slotKey = JSON.stringify([day, event.fromNumber, event.lastNumber, event.place]);
      const slot = slots.get(slotKey) || new LocalSlot();
      slot.day = day;
      slot.first = event.fromNumber;
      slot.last = event.lastNumber;
      slot.place = event.place;
      slot.weeks.push(1 + Math.round((EasTimetable.mondayMsOf(event.from) - EasTimetable.mondayMsOf(table.startTime)) /
        WEEK_MILLIS));
      slots.set(slotKey, slot);
    }
    courses.forEach((course: ShenzhenSelectedCourse, key: string) => {
      times.get(key)?.forEach((slot: LocalSlot) => {
        const valid = slot.first > 0 && slot.last >= slot.first && slot.last <= table.scheduleStructure.length;
        course.lines.push(valid ? planMeeting(planWeekLabel(slot.weeks), slot.day, slot.first, slot.last, slot.place) :
          '时段待核对');
      });
    });
    return Array.from(courses.values());
  }
}

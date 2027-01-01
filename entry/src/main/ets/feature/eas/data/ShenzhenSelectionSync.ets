import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasEventItem, EasEventType, EasTermSubject, EasTimetable } from '../../../common/model/timetable/TimetableModels';
import { TimetableUpdateDiff } from '../../timetable/data/TimetableUpdateDiff';
import { TimetablePreviewSource } from '../../timetable/data/TimetablePreviewSource';
import { EasCampus } from '../EasSession';
import { EmptyClassroomDisplay } from '../classroom/EmptyClassroomDisplay';
import { EasTermItem } from '../model/EasModels';
import { EasAcademicCalendar } from './EasAcademicCalendar';
import { ShenzhenSelectionPreview } from './ShenzhenSelectionPreview';
import { ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

export class ShenzhenSelectionSync {
  static async append(db: RdbHelper, timetableId: string, term: EasTermItem,
    preview: ShenzhenSelectionPreview, stillActive: () => boolean): Promise<string> {
    if (!timetableId) return '请先新建或选择一张课表';
    if (!preview.hasCalendar || !EasAcademicCalendar.matchesTerm(preview.table.startTime, term)) {
      return '请先确认所选学期的开学日期';
    }
    if (!preview.events.length) return '暂无可同步的已排课课程';
    const tables = await db.getTimetables(true);
    let source = tables.find((item: EasTimetable) => item.id === timetableId);
    if (source && TimetablePreviewSource.isPreview(source.code)) {
      // 预览课表不得作为正式时间轴的起点，也不参与旧课次迁移。
      const originalId = TimetablePreviewSource.originalId(source.code);
      source = tables.find((item: EasTimetable) => item.id === originalId);
      if (!originalId || !source || TimetablePreviewSource.isPreview(source.code)) return '请先选择正式课表再同步';
    }
    if (!source || (source.code !== '' && !source.code.startsWith('LOCAL:') && !source.code.startsWith('ICS:') &&
      !source.code.startsWith(EasCampus.SHENZHEN + ':'))) {
      return '请先选择深圳校区课表或本地课表';
    }
    const code = EasCampus.SHENZHEN + ':' + term.getCode();
    const saved = source.code === code ? source : tables.find((item: EasTimetable) => item.code === code);
    const table = saved ? await db.getTimetableById(saved.id, true) : new EasTimetable();
    if (!table || (saved && table.code !== code)) return '课表已变化，请重新打开选课预览';
    if (!saved) {
      table.code = code;
      table.name = EmptyClassroomDisplay.termName(term);
      table.startTime = preview.table.startTime;
      table.scheduleStructure = preview.table.scheduleStructure;
    } else if (table.startTime !== preview.table.startTime) {
      return '该学期已有课表，开学日期不一致，请在课表管理中核对';
    }
    const previousEnd = table.endTime;
    const existing = saved ? await db.getEventsOfTimetable(table.id, true) : [];
    const occupied = new Set<string>();
    for (const event of existing) {
      if (event.type === EasEventType.CLASS) occupied.add(TimetableUpdateDiff.keyOf(event));
    }
    // 教学班标识只用于匹配预览科目，不拿它当本地数据库主键。
    const used: number[] = [];
    const subjects = new Map<string, EasTermSubject>();
    for (const subject of saved ? await db.getSubjectsOfTimetable(table.id, true) : []) {
      used.push(subject.color);
      if (subject.key) subjects.set(subject.key, subject);
    }
    const prefix = 'SZ-SELECT:' + term.getCode() + ':';
    const legacySubjects: EasTermSubject[] = [];
    const legacyEvents: EasEventItem[] = [];
    if (source.id !== table.id && source.endTime >= table.startTime) {
      const candidates = (await db.getSubjectsOfTimetable(source.id, true)).filter((s: EasTermSubject) =>
        s.key.startsWith(prefix) && !subjects.has(s.key));
      if (candidates.length) {
        const old = await db.getEventsOfTimetable(source.id, true);
        for (const subject of candidates) {
          const rows = old.filter((e: EasEventItem) => e.subjectId === subject.id);
          // 有考试、跨期手工课次或目标表已占用的记录，保留原样，不猜测用户的取舍。
          if (!rows.length || rows.some((e: EasEventItem) => e.type !== EasEventType.CLASS ||
            e.from < table.startTime || e.to > preview.table.endTime || occupied.has(TimetableUpdateDiff.keyOf(e)))) continue;
          legacySubjects.push(subject);
          used.push(subject.color);
          legacyEvents.push(...rows);
          subjects.set(subject.key, subject);
          for (const event of rows) occupied.add(TimetableUpdateDiff.keyOf(event));
        }
      }
    }
    const courses = new Map<string, ShenzhenSelectedCourse>();
    for (const course of preview.courses) courses.set(course.key, course);
    const additions: EasTermSubject[] = [];
    const inserts: EasEventItem[] = [];
    const addedCourses = new Set<string>();
    // 用户已删除或挪动的教务课次，不因重复导入预览而重新出现。
    const base = saved ? TimetableUpdateDiff.baseMap(await db.getImportBase(table.id)) : new Map<string, string>();
    for (const event of preview.events) {
      const slot = TimetableUpdateDiff.keyOf(event);
      const course = courses.get(event.subjectId);
      if (!course || occupied.has(slot) || base.has(slot)) continue;
      const key = prefix + course.key;
      let subject = subjects.get(key);
      if (!subject) {
        subject = new EasTermSubject();
        subject.timetableId = table.id;
        subject.key = key;
        subject.name = course.name;
        subject.code = course.code;
        subject.credit = course.credits;
        subject.color = EasTermSubject.nextColor(used);
        used.push(subject.color);
        subjects.set(key, subject);
        additions.push(subject);
      }
      inserts.push(ShenzhenSelectionSync.copyEvent(event, table, subject));
      occupied.add(slot);
      addedCourses.add(key);
    }
    if (!stillActive()) return '课表或账号已变化，请重新打开选课预览';
    const linkLocal = !source.code.startsWith(EasCampus.SHENZHEN + ':') && source.timelineCampus !== EasCampus.SHENZHEN;
    if (!inserts.length && !legacyEvents.length && !linkLocal) return '已排课课程均在时间表中，保留本地修改';
    table.endTime = Math.max(previousEnd, preview.table.endTime);
    await db.syncSelectionTerm({ source, target: table, create: !saved, previousEnd, subjects: additions, inserts,
      expectedClasses: existing.filter((event: EasEventItem): boolean => event.type === EasEventType.CLASS),
      // 追加的课次同样记录导入基准，用户删除后再次同步不能把它补回来。
      legacySubjects, legacyEvents, base: TimetableUpdateDiff.baseOf(saved ? inserts : preview.events) }, stillActive);
    if (!inserts.length) return legacyEvents.length ? '已将旧版同步的课程移到' + table.name : '已接入该学期课表';
    return '已添加 ' + addedCourses.size.toString() + ' 门课程，共 ' + inserts.length.toString() + ' 个课次' +
      (preview.incomplete.length ? '，跳过 ' + preview.incomplete.length.toString() + ' 门排课不完整的课程' : '');
  }

  private static copyEvent(source: EasEventItem, table: EasTimetable, subject: EasTermSubject): EasEventItem {
    const event = new EasEventItem();
    event.timetableId = table.id;
    event.subjectId = subject.id;
    event.name = source.name;
    event.teacher = source.teacher;
    event.place = source.place;
    event.from = source.from;
    event.to = source.to;
    // 目标课表与预览的作息可能不同，节次不匹配时按真实起止时间保存。
    const schedule = table.scheduleStructure;
    const day = new Date(source.from).setHours(0, 0, 0, 0);
    const matches = schedule[source.fromNumber - 1]?.from.toMills() === source.from - day &&
      schedule[source.lastNumber - 1]?.to.toMills() === source.to - day;
    event.fromNumber = matches ? source.fromNumber : -1;
    event.lastNumber = matches ? source.lastNumber : -1;
    return event;
  }
}

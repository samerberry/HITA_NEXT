import { RdbHelper } from '../../../common/db/RdbHelper';
import {
  EasEventItem, EasEventType, EasSubjectType, EasTermSubject, EasTimetable
} from '../../../common/model/timetable/TimetableModels';
import { TimetableHistoryAccount } from '../../timetable/data/TimetableHistoryAccount';
import { TimetablePreviewSource } from '../../timetable/data/TimetablePreviewSource';
import { TimetableResolver } from '../../timetable/data/TimetableResolver';
import { TimetableSelectionStore } from '../../timetable/data/TimetableSelectionStore';
import { EasCampus, EasSession } from '../EasSession';
import { EmptyClassroomDisplay } from '../classroom/EmptyClassroomDisplay';
import { EasTermItem } from '../model/EasModels';
import { EasAcademicCalendar } from './EasAcademicCalendar';
import { ShenzhenSelectionPreview } from './ShenzhenSelectionPreview';
import { selectionCourseTitle, ShenzhenSelectedCourse } from './ShenzhenWebTimetableParser';

const STALE: string = '课表或账号已变化，请重新打开选课预览';

/** 仅在用户选择“在时间表中显示”时生成独立副本。不走教务同步，也不替换已有课表。 */
export class ShenzhenPreviewTimetable {
  static async show(db: RdbHelper, session: EasSession, term: EasTermItem,
    preview: ShenzhenSelectionPreview, stillActive: () => boolean): Promise<string> {
    if (!stillActive() || session.demoMode || session.campus !== EasCampus.SHENZHEN ||
      !term.yearCode || !term.termCode) return STALE;
    if (!preview.hasCalendar || !EasAcademicCalendar.matchesTerm(preview.table.startTime, term)) {
      return '请先确认所选学期的开学日期';
    }
    if (!preview.events.length) return '暂无可显示的已排课课程';
    const owner = await TimetableHistoryAccount.key(session);
    if (!owner || !stillActive()) return STALE;
    const store = TimetableSelectionStore.getInstance();
    const selectedId = await store.load(true);
    const tables = await db.getTimetables(true);
    const active = tables.find(t => t.id === selectedId) ?? tables.find(t => TimetableResolver.isReal(t)) ??
      tables.find(t => TimetableResolver.isLocal(t));
    const originalId = active && TimetablePreviewSource.isPreview(active.code) ?
      TimetablePreviewSource.originalId(active.code) : active?.id ?? '';
    const codeFor = (id: string): string =>
      TimetablePreviewSource.code(owner, session.getStudentType(), term.yearCode, term.termCode, originalId, id);
    const table = new EasTimetable();
    table.code = codeFor(table.id);
    table.startTime = preview.table.startTime;
    table.endTime = preview.table.endTime;
    table.scheduleStructure = preview.table.scheduleStructure;
    const baseName = '选课预览 · ' + EmptyClassroomDisplay.termName(term);
    table.name = baseName;
    let number = 1;
    while (tables.some(t => t.name === table.name)) table.name = baseName + ' (' + (++number).toString() + ')';

    const subjects: EasTermSubject[] = [];
    const events: EasEventItem[] = [];
    ShenzhenPreviewTimetable.copy(preview, table, subjects, events);
    const requested = ShenzhenPreviewTimetable.content(subjects, events);
    let id = '';
    for (const item of tables) {
      if (!TimetablePreviewSource.isPreview(item.code) || item.code !== codeFor(item.id) ||
        item.timelineCampus || item.startTime !== table.startTime || item.endTime !== table.endTime ||
        EasTimetable.encodeStructure(item.scheduleStructure) !== EasTimetable.encodeStructure(table.scheduleStructure)) continue;
      if (!stillActive()) return STALE;
      const saved = await db.getSubjectsOfTimetable(item.id, true);
      if (saved.length !== subjects.length) continue;
      const rows = await db.getEventsOfTimetable(item.id, true);
      if (rows.length === events.length && ShenzhenPreviewTimetable.content(saved, rows) === requested) {
        id = item.id;
        break;
      }
    }
    if (await TimetableHistoryAccount.current(table.code) !== owner ||
      await store.load(true) !== selectedId || !stillActive()) return STALE;
    if (!id) {
      await db.saveImportedTimetable(table, subjects, events, false, [], undefined, owner);
      id = table.id;
    }
    if (await TimetableHistoryAccount.current(table.code) !== owner ||
      await store.load(true) !== selectedId || !stillActive()) return STALE;
    if (id !== selectedId) await store.save(id);
    if (await store.load(true) !== id) return '预览课表已保存，请在课表管理中切换';
    return '已在时间表中显示预览课表' +
      (preview.incomplete.length ? '，跳过 ' + preview.incomplete.length.toString() + ' 门排课不完整的课程' : '');
  }

  /** 只复制展示字段。教务任务编号、选课请求参数与本地数据库主键均不复用。 */
  private static copy(preview: ShenzhenSelectionPreview, table: EasTimetable, subjects: EasTermSubject[],
    events: EasEventItem[]): void {
    const courses = new Map<string, ShenzhenSelectedCourse>();
    for (const course of preview.courses) courses.set(course.key, course);
    const byKey = new Map<string, EasTermSubject>();
    for (const row of preview.events) {
      const course = courses.get(row.subjectId);
      if (!course || row.type !== EasEventType.CLASS || row.timetableId !== preview.table.id ||
        !(row.from >= table.startTime && row.to > row.from && row.to <= table.endTime)) throw new Error(STALE);
      let subject = byKey.get(course.key);
      if (!subject) {
        subject = new EasTermSubject();
        subject.timetableId = table.id;
        subject.id = table.id + '-s' + subjects.length.toString();
        subject.key = 'SZ-PREVIEW:' + course.section;
        subject.type = EasSubjectType.TAG; // 预选学分不作为本人已修学分汇总。
        subject.name = selectionCourseTitle(course);
        subject.code = course.code;
        subject.credit = course.credits;
        subject.color = row.color;
        subjects.push(subject);
        byKey.set(course.key, subject);
      }
      const event = new EasEventItem();
      event.id = table.id + '-e' + events.length.toString();
      event.timetableId = table.id;
      event.subjectId = subject.id;
      event.name = subject.name;
      event.teacher = row.teacher;
      event.place = row.place;
      event.from = row.from;
      event.to = row.to;
      event.fromNumber = row.fromNumber;
      event.lastNumber = row.lastNumber;
      events.push(event);
    }
  }

  /** 数据库行序、主键和个性化颜色不影响复用；课程和任一课次变更时保留旧表，另存新表。 */
  private static content(subjects: EasTermSubject[], events: EasEventItem[]): string {
    const grouped = new Map<string, string[]>();
    for (const subject of subjects) grouped.set(subject.id, []);
    for (const row of events) {
      const rows = grouped.get(row.subjectId);
      if (!rows || row.type !== EasEventType.CLASS) return '';
      rows.push(JSON.stringify([row.name, row.place, row.teacher, row.from.toString(), row.to.toString(),
        row.fromNumber.toString(), row.lastNumber.toString()]));
    }
    return JSON.stringify(subjects.map((subject: EasTermSubject) => JSON.stringify([subject.key, subject.name,
      subject.code, subject.type, subject.credit.toString(), JSON.stringify(grouped.get(subject.id)?.sort())])).sort());
  }
}

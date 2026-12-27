import { RdbHelper } from '../../../common/db/RdbHelper';
import {
  EasEventItem, EasEventType, EasSubjectType, EasTermSubject, EasTimetable, WEEK_MILLIS, WEIHAI_PHYSICS_FIELD
} from '../../../common/model/timetable/TimetableModels';
import { CourseBatchEdit } from '../../timetable/CourseBatchEdit';
import { WeihaiPhysicsLesson } from './WeihaiPhysicsParser';

const PHYSICS_PLATFORM: string = '大学物理实验';

export class PhysicsPreviewRow {
  lesson: WeihaiPhysicsLesson = new WeihaiPhysicsLesson();
  action: string = '';
  conflict: string = '';
  eventId: string = '';
}

class SubjectEdit {
  id: string = '';
  previousKey: string = '';
  key: string = '';
  name: string = '';
}

export class WeihaiPhysicsPlan {
  table: EasTimetable = new EasTimetable();
  owner: string = '';
  platform: string = PHYSICS_PLATFORM;
  rows: PhysicsPreviewRow[] = [];
  skipped: number = 0;
  subjects: EasTermSubject[] = [];
  edits: SubjectEdit[] = [];
  inserts: EasEventItem[] = [];
  updates: EasEventItem[] = [];
  expectedClasses: EasEventItem[] = [];
}

// 选课系统与实验平台各有基准。实验基准随科目一起备份、恢复，不污染教务的 import_base。
class PhysicsSource {
  // 旧版只支持大物实验。保留原有键格式，其他平台的排课编号只在本平台内有效。
  platform?: string;
  scheduleId: string = '';
  name: string = '';
  place: string = '';
  from: number = 0;
  to: number = 0;
  first: number = 0;
  last: number = 0;

  static of(lesson: WeihaiPhysicsLesson, name: string, platform: string, previousId: string = ''): PhysicsSource {
    const source = new PhysicsSource();
    if (platform !== PHYSICS_PLATFORM) source.platform = platform;
    source.scheduleId = lesson.scheduleId || previousId;
    source.name = name;
    source.place = lesson.place;
    source.from = lesson.from;
    source.to = lesson.to;
    source.first = lesson.first;
    source.last = lesson.last;
    return source;
  }

  static unchanged(event: EasEventItem, source: PhysicsSource): boolean {
    return event.name === source.name && event.place === source.place && !event.teacher &&
      event.from === source.from && event.to === source.to &&
      event.fromNumber === source.first && event.lastNumber === source.last;
  }
}

class TrackedLesson {
  subject: EasTermSubject;
  source: PhysicsSource;
  constructor(subject: EasTermSubject) {
    this.subject = subject;
    this.source = JSON.parse(subject.key) as PhysicsSource;
    if (!this.source || typeof this.source.name !== 'string' || typeof this.source.scheduleId !== 'string' ||
      !Number.isFinite(this.source.from) || (this.source.platform !== undefined &&
      (typeof this.source.platform !== 'string' || !this.source.platform.trim()))) {
      throw new Error('已导入的实验记录不完整');
    }
  }
}

function platformTitle(platform: string): string {
  return platform === PHYSICS_PLATFORM ? '大物实验' : platform;
}

function topic(name: string, platform: string): string {
  const prefix = name.startsWith(platform) ? platform : platformTitle(platform);
  const text = name.startsWith(prefix) ? name.slice(prefix.length).replace(/^[\s:：·\-]+/, '') : name;
  return text.replace(/\s/g, '');
}

function inTerm(table: EasTimetable, lesson: WeihaiPhysicsLesson, tables: EasTimetable[]): boolean {
  if (lesson.from < table.startTime || !Number.isFinite(lesson.to) || lesson.to <= lesson.from) return false;
  // 旧学期可能因为补考而延长。已导入后续学期时，以新学期的起点为界。
  if (tables.some((other: EasTimetable) => other.startTime > table.startTime && other.startTime <= lesson.from)) {
    return false;
  }
  if (lesson.to <= table.endTime) return true;
  // 教务的结束时间有时只到最后一节普通课。仅用一致的教学周佐证扩展，不用它计算实验日期。
  const week = Math.round((EasTimetable.mondayMsOf(lesson.from) - table.startTime) / WEEK_MILLIS) + 1;
  return week > 0 && week <= 25 && week === lesson.eduWeek;
}

export class WeihaiPhysicsImport {
  static tables(all: EasTimetable[]): EasTimetable[] {
    return all.filter((t: EasTimetable) => /^WEIHAI:[^:]+$/.test(t.code) && t.startTime > 0 && t.endTime > t.startTime)
      .sort((a: EasTimetable, b: EasTimetable) => b.startTime - a.startTime || b.createdAt - a.createdAt);
  }

  static targets(all: EasTimetable[], lessons: WeihaiPhysicsLesson[]): EasTimetable[] {
    const tables = WeihaiPhysicsImport.tables(all);
    return tables.filter((t: EasTimetable) => lessons.some((l: WeihaiPhysicsLesson) => inTerm(t, l, tables)));
  }

  static async prepare(db: RdbHelper, tableId: string, lessons: WeihaiPhysicsLesson[],
    owner: string, platform: string = PHYSICS_PLATFORM): Promise<WeihaiPhysicsPlan> {
    platform = platform.trim();
    if (!platform) throw new Error('请选择实验平台');
    const title = platformTitle(platform);
    const tables = WeihaiPhysicsImport.tables(await db.getTimetables(true));
    const table = tables.find((t: EasTimetable) => t.id === tableId);
    if (!owner || !table || !lessons.length || lessons.length > 300) throw new Error(RdbHelper.STALE_MERGE);
    const plan = new WeihaiPhysicsPlan();
    plan.table = table;
    plan.owner = owner;
    plan.platform = platform;
    const subjects = await db.getSubjectsOfTimetable(tableId, true);
    const events = await db.getEventsOfTimetable(tableId, true);
    plan.expectedClasses = events.filter((e: EasEventItem) => e.type === EasEventType.CLASS);
    const colors = subjects.map((s: EasTermSubject) => s.color);
    const tracked: TrackedLesson[] = [];
    const otherPlatforms = new Set<string>();
    for (const subject of subjects) {
      if (subject.field !== WEIHAI_PHYSICS_FIELD) continue;
      const entry = new TrackedLesson(subject);
      if ((entry.source.platform ?? PHYSICS_PLATFORM) === platform) tracked.push(entry);
      else otherPlatforms.add(subject.id);
    }
    // 其他平台的实验参与时段冲突提示，不参与本平台的去重与改期。
    const comparable = plan.expectedClasses.filter((e: EasEventItem) => !otherPlatforms.has(e.subjectId));
    const used = new Set<string>();
    for (const lesson of lessons) {
      if (!inTerm(table, lesson, tables)) {
        plan.skipped++;
        continue;
      }
      const row = new PhysicsPreviewRow();
      row.lesson = lesson;
      plan.rows.push(row);
      const name = lesson.name.startsWith(platform) || lesson.name.startsWith(title) ?
        lesson.name : title + ' · ' + lesson.name;
      const subjectTopic = topic(name, platform);
      const same = (entry: TrackedLesson): boolean => topic(entry.source.name, platform) === subjectTopic;
      // 网页卡片没有 scheduleId。重新读取 API 时允许按名称和实际日期匹配，避免两种来源相互重复。
      const trackedItem = (lesson.scheduleId ? tracked.find((v: TrackedLesson) =>
        v.source.scheduleId === lesson.scheduleId) : undefined) ??
        tracked.find((v: TrackedLesson) => same(v) && v.source.from === lesson.from);
      const existing = trackedItem ? plan.expectedClasses.filter((e: EasEventItem) =>
        e.subjectId === trackedItem.subject.id) : [];
      if (trackedItem && (used.has(trackedItem.subject.id) || existing.length !== 1 ||
        !PhysicsSource.unchanged(existing[0], trackedItem.source))) {
        row.action = '保留本地修改';
        continue;
      }
      const duplicate = comparable.concat(plan.inserts).some((e: EasEventItem) =>
        e.id !== existing[0]?.id && topic(e.name, platform) === subjectTopic &&
        (e.from === lesson.from || (e.fromNumber > 0 && e.fromNumber === lesson.first &&
          EasTimetable.mondayMsOf(e.from) === EasTimetable.mondayMsOf(lesson.from) &&
          new Date(e.from).getDay() === new Date(lesson.from).getDay())));
      if (duplicate) {
        row.action = '课表已有';
        continue;
      }
      const source = PhysicsSource.of(lesson, name, platform, trackedItem?.source.scheduleId);
      const key = JSON.stringify(source);
      const event = existing.length ? CourseBatchEdit.copy(existing[0]) : new EasEventItem();
      if (trackedItem) {
        used.add(trackedItem.subject.id);
        const unchanged = PhysicsSource.unchanged(event, source);
        if (unchanged && trackedItem.source.scheduleId === source.scheduleId) {
          row.action = '已导入';
          continue;
        }
        const edit = new SubjectEdit();
        edit.id = trackedItem.subject.id;
        edit.previousKey = trackedItem.subject.key;
        edit.key = key;
        edit.name = name;
        plan.edits.push(edit);
        plan.updates.push(event);
        row.action = unchanged ? '关联排课编号' : '更新';
      } else {
        const subject = new EasTermSubject();
        subject.timetableId = table.id;
        subject.name = name;
        subject.type = EasSubjectType.TAG;
        subject.field = WEIHAI_PHYSICS_FIELD;
        subject.key = key;
        subject.color = EasTermSubject.nextColor(colors);
        colors.push(subject.color);
        plan.subjects.push(subject);
        event.subjectId = subject.id;
        event.timetableId = table.id;
        plan.inserts.push(event);
        row.action = '新增';
      }
      row.eventId = event.id;
      event.name = name;
      event.place = lesson.place;
      event.from = lesson.from;
      event.to = lesson.to;
      event.fromNumber = lesson.first;
      event.lastNumber = lesson.last;
    }
    if (!plan.rows.length) throw new Error('没有对应学期的实验');
    // 在整批调课之后检查冲突，避免把已经移走的实验误报为占用。
    const updated = new Set<string>(plan.updates.map((e: EasEventItem) => e.id));
    const projected = events.filter((e: EasEventItem) => !updated.has(e.id)).concat(plan.inserts, plan.updates);
    for (const row of plan.rows) {
      if (row.action !== '新增' && row.action !== '更新') continue;
      const lesson = row.lesson;
      const conflict = projected.find((other: EasEventItem) =>
        other.id !== row.eventId && other.from < lesson.to && other.to > lesson.from);
      if (conflict) row.conflict = conflict.name;
    }
    return plan;
  }

  static async apply(db: RdbHelper, plan: WeihaiPhysicsPlan, stillActive: () => boolean): Promise<void> {
    if (!stillActive()) throw new Error(RdbHelper.STALE_MERGE);
    if (!plan.inserts.length && !plan.updates.length) return;
    await db.mergeImportedEvents(plan.table.id, plan.subjects, plan.inserts, plan.updates, {
      table: plan.table, owner: plan.owner, platformTitle: platformTitle(plan.platform),
      expectedClasses: plan.expectedClasses, edits: plan.edits, stillActive: stillActive
    });
  }
}

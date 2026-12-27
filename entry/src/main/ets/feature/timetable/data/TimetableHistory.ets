import {
  EasEventItem, EasEventType, EasImportBaseEntry, EasSubjectType, EasTermSubject, EasTimetable, EasTimePeriodInDay
} from '../../../common/model/timetable/TimetableModels';
import { TimetableUpdateDiff } from './TimetableUpdateDiff';

/** 只包含一张课表的课程和更新基线。考试、日程、学习任务不参与版本替换。 */
export class TimetableSnapshot {
  version: number = 1;
  timetable: EasTimetable = new EasTimetable();
  subjects: EasTermSubject[] = [];
  events: EasEventItem[] = [];
  base: EasImportBaseEntry[] = [];
}

export class TimetableHistoryVersion {
  id: string = '';
  unreadable: boolean = false;
  createdAt: number = 0;
  reason: string = '';
  snapshot: TimetableSnapshot = new TimetableSnapshot();
}

export class TimetableHistoryList {
  current: TimetableSnapshot = new TimetableSnapshot();
  expectedCurrent: string = '';
  versions: TimetableHistoryVersion[] = [];
}

export class TimetableHistoryDiff {
  addedCourses: number = 0;
  removedCourses: number = 0;
  addedClasses: number = 0;
  removedClasses: number = 0;
  timeChanges: number = 0;
  placeChanges: number = 0;
  details: string[] = [];
  changed: boolean = false;
}

// 明确持久化字段和顺序。displayParts 等显示状态不应进入历史，也不影响并发检查。
const FIELDS: string[] = [
  'version', 'timetable', 'subjects', 'events', 'base', 'id', 'name', 'code', 'timelineCampus', 'startTime',
  'endTime', 'createdAt', 'scheduleStructure', 'from', 'to', 'hour', 'minute', 'timetableId', 'type', 'field',
  'credit', 'school', 'countInSPA', 'key', 'color', 'place', 'teacher', 'subjectId', 'fromNumber', 'lastNumber',
  'examSource', 'signature'
];

function compareText(a: string, b: string): number {
  return a === b ? 0 : (a < b ? -1 : 1);
}

function sortBase(rows: EasImportBaseEntry[]): EasImportBaseEntry[] {
  return rows.slice().sort((a: EasImportBaseEntry, b: EasImportBaseEntry): number =>
    a.from - b.from || a.to - b.to || compareText(a.name, b.name) || compareText(a.signature, b.signature));
}

function check(valid: boolean): void {
  if (!valid) throw new Error('历史版本数据不完整或与当前课表不符');
}

function checkId(id: string, seen: Set<string>): void {
  check(typeof id === 'string' && id.trim().length > 0 && id.length <= 1024 && !seen.has(id));
  seen.add(id);
}

function integer(value: number, max: number = 8640000000000000, min: number = 0): number {
  check(Number.isSafeInteger(value) && value >= min && value <= max);
  return value;
}

function text(value: string): string {
  check(typeof value === 'string' && value.length <= 65536);
  return value;
}

function readTable(row: EasTimetable, id: string, code: string): EasTimetable {
  check(id.length > 0 && row.id === id && row.code === code);
  check(row.timelineCampus === '' || row.timelineCampus === 'SHENZHEN');
  const table = new EasTimetable();
  table.id = id;
  table.code = code;
  table.timelineCampus = row.timelineCampus;
  table.name = text(row.name);
  table.startTime = integer(row.startTime);
  table.endTime = integer(row.endTime);
  check(table.endTime >= table.startTime);
  table.createdAt = integer(row.createdAt);
  check(Array.isArray(row.scheduleStructure) && row.scheduleStructure.length > 0 && row.scheduleStructure.length <= 200);
  table.scheduleStructure = row.scheduleStructure.map((p: EasTimePeriodInDay): EasTimePeriodInDay => {
    const period = EasTimePeriodInDay.ofHour(integer(p.from.hour, 23), integer(p.from.minute, 59),
      integer(p.to.hour, 23), integer(p.to.minute, 59));
    check(period.getLengthInMinutes() > 0);
    return period;
  });
  return table;
}

function readSubject(row: EasTermSubject, id: string, seen: Set<string>): EasTermSubject {
  checkId(row.id, seen);
  check(row.timetableId === id && typeof row.countInSPA === 'boolean');
  check([EasSubjectType.COM_A, EasSubjectType.COM_B, EasSubjectType.OPT_A, EasSubjectType.OPT_B,
    EasSubjectType.MOOC, EasSubjectType.TAG].includes(row.type));
  check(Number.isFinite(row.credit) && row.credit >= 0 && row.credit <= 10000);
  const s = new EasTermSubject();
  s.id = row.id;
  s.name = text(row.name);
  s.timetableId = id;
  s.type = row.type;
  s.field = text(row.field);
  s.credit = row.credit;
  s.school = text(row.school);
  s.countInSPA = row.countInSPA;
  s.code = text(row.code);
  s.key = text(row.key);
  s.createdAt = integer(row.createdAt);
  s.color = integer(row.color, 4294967295, -2147483648);
  return s;
}

function readClass(row: EasEventItem, id: string, subjects: Set<string>, seen: Set<string>): EasEventItem {
  checkId(row.id, seen);
  check(row.timetableId === id && row.type === EasEventType.CLASS && row.examSource === '');
  check(row.subjectId === '' || subjects.has(row.subjectId));
  const e = new EasEventItem();
  e.id = row.id;
  e.timetableId = id;
  e.subjectId = row.subjectId;
  e.name = text(row.name);
  e.place = text(row.place);
  e.teacher = text(row.teacher);
  e.from = integer(row.from);
  e.to = integer(row.to);
  check(e.to > e.from);
  // 自定义时段在教务导入/深圳选课中用 -1 表示，手动添加时用 0 表示。
  e.fromNumber = integer(row.fromNumber, 200, -1);
  e.lastNumber = integer(row.lastNumber, 200, -1);
  check(e.fromNumber <= 0 ? e.lastNumber === e.fromNumber : e.lastNumber >= e.fromNumber);
  e.createdAt = integer(row.createdAt);
  e.color = integer(row.color, 4294967295, -2147483648);
  return e;
}

/** 先按原 ID 配对，覆盖导入重新分配 ID 后再按内容配对。同名同时段的多条课次逐条消耗，不能去重。 */
class Matches<T> {
  removed: T[];
  added: T[];
  pairs: T[][] = [];

  constructor(before: T[], after: T[]) {
    this.removed = before;
    this.added = after;
  }

  match(key: (value: T) => string): void {
    const byKey = new Map<string, T[]>();
    for (const row of this.removed) {
      const k = key(row);
      const bucket: T[] = byKey.get(k) ?? [];
      bucket.push(row);
      byKey.set(k, bucket);
    }
    const used = new Set<T>();
    this.added = this.added.filter((row: T): boolean => {
      const before = byKey.get(key(row))?.pop();
      if (before === undefined) return true;
      used.add(before);
      this.pairs.push([before, row]);
      return false;
    });
    this.removed = this.removed.filter((row: T): boolean => !used.has(row));
  }
}

export class TimetableHistory {
  static encode(snapshot: TimetableSnapshot): string {
    const data = new TimetableSnapshot();
    data.timetable = snapshot.timetable;
    data.subjects = snapshot.subjects.slice().sort((a: EasTermSubject, b: EasTermSubject): number => compareText(a.id, b.id));
    data.events = snapshot.events.slice().sort((a: EasEventItem, b: EasEventItem): number =>
      a.from - b.from || a.to - b.to || compareText(a.id, b.id));
    data.base = sortBase(snapshot.base);
    return JSON.stringify(data, FIELDS);
  }

  static decode(payload: string, timetableId: string, code: string): TimetableSnapshot {
    try {
      const raw = JSON.parse(payload) as TimetableSnapshot;
      check(raw.version === 1 && Array.isArray(raw.subjects) && Array.isArray(raw.events) && Array.isArray(raw.base));
      const result = new TimetableSnapshot();
      result.timetable = readTable(raw.timetable, timetableId, code);
      const subjects = new Set<string>();
      const events = new Set<string>();
      for (const s of raw.subjects) result.subjects.push(readSubject(s, timetableId, subjects));
      for (const e of raw.events) result.events.push(readClass(e, timetableId, subjects, events));
      for (const b of raw.base) {
        check(b.to > b.from);
        result.base.push(new EasImportBaseEntry(text(b.name), integer(b.from), integer(b.to), text(b.signature)));
      }
      return result;
    } catch (_) {
      throw new Error('历史版本数据不完整或与当前课表不符');
    }
  }

  /** 从当前版本恢复到目标时会发生的变化，不把重新导入生成的新 ID 当成新增或删除。 */
  static diff(current: TimetableSnapshot, target: TimetableSnapshot): TimetableHistoryDiff {
    const result = new TimetableHistoryDiff();
    const a = current.timetable;
    const b = target.timetable;
    if (a.name !== b.name) result.details.push('课表名称 ' + a.name + ' → ' + b.name);
    if (a.startTime !== b.startTime) result.details.push('开学日期 ' + dateText(a.startTime) + ' → ' + dateText(b.startTime));
    if (a.endTime !== b.endTime) result.details.push('结束日期 ' + dateText(a.endTime) + ' → ' + dateText(b.endTime));
    if (a.timelineCampus !== b.timelineCampus ||
      EasTimetable.encodeStructure(a.scheduleStructure) !== EasTimetable.encodeStructure(b.scheduleStructure)) {
      result.details.push('调整节次时间');
    }
    compareSubjects(current.subjects, target.subjects, result);
    compareEvents(current, target, result);
    if (JSON.stringify(sortBase(current.base), FIELDS) !== JSON.stringify(sortBase(target.base), FIELDS)) {
      result.details.push('教务更新基线变更');
    }
    result.changed = result.details.length > 0 || TimetableHistory.encode(current) !== TimetableHistory.encode(target);
    if (result.changed && result.details.length === 0) result.details.push('课表记录已更新，课程安排相同');
    return result;
  }
}

function dateText(value: number): string {
  const d = new Date(value);
  return d.getFullYear().toString() + '/' + (d.getMonth() + 1).toString() + '/' + d.getDate().toString();
}

function compareSubjects(before: EasTermSubject[], after: EasTermSubject[], result: TimetableHistoryDiff): void {
  const subjects = new Matches<EasTermSubject>(before, after);
  subjects.match((s: EasTermSubject): string => s.id);
  subjects.match((s: EasTermSubject): string => s.name + '\u0001' + s.code);
  subjects.match((s: EasTermSubject): string => s.name);
  result.addedCourses = subjects.added.length;
  result.removedCourses = subjects.removed.length;
  for (const s of subjects.added) result.details.push('新增课程 ' + TimetableUpdateDiff.displayName(s.name));
  for (const s of subjects.removed) result.details.push('删除课程 ' + TimetableUpdateDiff.displayName(s.name));
  for (const pair of subjects.pairs) {
    const a = pair[0];
    const b = pair[1];
    const changes: string[] = [];
    if (a.name !== b.name) changes.push('更名为 ' + b.name);
    if (a.color !== b.color) changes.push('颜色调整');
    if (a.credit !== b.credit) changes.push('学分 ' + a.credit.toString() + ' → ' + b.credit.toString());
    if (a.type !== b.type) changes.push('课程类型调整');
    if (a.school !== b.school || a.countInSPA !== b.countInSPA || a.code !== b.code || a.field !== b.field ||
      a.key !== b.key) changes.push('课程信息调整');
    if (changes.length > 0) result.details.push(TimetableUpdateDiff.displayName(a.name) + ' · ' + changes.join('，'));
  }
}

function slot(e: EasEventItem): string {
  const day = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'][new Date(e.from).getDay()];
  const number = e.fromNumber > 0 ? ' 第' + e.fromNumber.toString() +
    (e.lastNumber > e.fromNumber ? '-' + e.lastNumber.toString() : '') + '节' : '';
  return day + number + ' ' + clock(e.from) + '-' + clock(e.to);
}

function clock(value: number): string {
  const d = new Date(value);
  return d.getHours().toString() + ':' + d.getMinutes().toString().padStart(2, '0');
}

function compareEvents(current: TimetableSnapshot, target: TimetableSnapshot, result: TimetableHistoryDiff): void {
  const events = new Matches<EasEventItem>(current.events, target.events);
  events.match((e: EasEventItem): string => e.id);
  events.match((e: EasEventItem): string => TimetableUpdateDiff.keyOf(e) + '|' + TimetableUpdateDiff.signatureOf(e));
  events.match((e: EasEventItem): string => TimetableUpdateDiff.keyOf(e));
  events.match((e: EasEventItem): string => e.name + '|' + EasTimetable.mondayMsOf(e.from).toString());
  result.addedClasses = events.added.length;
  result.removedClasses = events.removed.length;
  const groups = new Map<string, number[]>();
  const record = (table: EasTimetable, e: EasEventItem, action: string, extra: string): void => {
    const week = table.getWeekNumber(e.from);
    const key = action + TimetableUpdateDiff.displayName(e.name) + ' · ' +
      (week > 0 ? '' : dateText(e.from) + ' ') + slot(e) + extra;
    const weeks: number[] = groups.get(key) ?? [];
    if (week > 0 && !weeks.includes(week)) weeks.push(week);
    groups.set(key, weeks);
  };
  for (const e of events.added) record(target.timetable, e, '新增课次 ', e.place ? ' · ' + e.place : '');
  for (const e of events.removed) record(current.timetable, e, '删除课次 ', '');
  for (const pair of events.pairs) {
    const a = pair[0];
    const b = pair[1];
    const changes: string[] = [];
    if (a.from !== b.from || a.to !== b.to || a.fromNumber !== b.fromNumber || a.lastNumber !== b.lastNumber) {
      result.timeChanges++;
      const crossWeek = EasTimetable.mondayMsOf(a.from) !== EasTimetable.mondayMsOf(b.from);
      changes.push(' → ' + (crossWeek ? dateText(b.from) + ' ' : '') + slot(b));
    }
    if (a.place !== b.place) {
      result.placeChanges++;
      changes.push(' · 地点 ' + (a.place || '无') + ' → ' + (b.place || '无'));
    }
    if (a.teacher !== b.teacher) changes.push(' · 教师 ' + (a.teacher || '无') + ' → ' + (b.teacher || '无'));
    if (a.name !== b.name) changes.push(' · 更名为 ' + b.name);
    if (a.color !== b.color) changes.push(' · 颜色调整');
    if (changes.length > 0) record(current.timetable, a, '', changes.join(''));
  }
  groups.forEach((weeks: number[], key: string) => {
    weeks.sort((a: number, b: number): number => a - b);
    result.details.push(key + (weeks.length > 0 ? ' · ' + TimetableUpdateDiff.weeksText(weeks) : ''));
  });
}

/**
 * RdbHelper.ets — 本地 RDB（对应 HITA_X AppDatabase v1：timetable/subject/events；Room → relationalStore）。
 *
 * 对齐：
 *  - AppDatabase.kt（三实体，库名 "hita"）
 *  - TypeConverters.kt（Timestamp→Long、枚举→name 文本、scheduleStructure→JSON）
 *  - TimetableDao / SubjectDao / EventItemDao（同步方法面，LiveData 观察由页面状态层承担）
 * Event timestamps use fromTime/toTime instead of SQLite reserved words so
 * ValuesBucket inserts work consistently on HarmonyOS devices.
 */
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { relationalStore } from '@kit.ArkData';
import { HomeworkBoard } from '../../feature/learning/platform/HomeworkBoard';
import { ExamReviewPlan } from '../../feature/learning/ExamReviewPlan';
import { STUDY_BUFFER } from '../../feature/learning/StudyPlanner';
import {
  EasEventItem,
  EasEventType,
  EasImportBaseEntry,
  EasSubjectColor,
  EasSubjectType,
  EasTermSubject,
  EasTimePeriodInDay,
  EasTimetable,
  WEIHAI_PHYSICS_FIELD,
  newId
} from '../model/timetable/TimetableModels';
import { TimetableBackup } from '../model/timetable/TimetableBackup';
import { CourseDateSelection } from '../../feature/timetable/CourseDateSelection';
import { EasSessionStore } from '../../feature/eas/EasSessionStore';
import { TimetableHistoryAccount } from '../../feature/timetable/data/TimetableHistoryAccount';
import { TimetableHistory, TimetableHistoryList, TimetableHistoryVersion, TimetableSnapshot }
  from '../../feature/timetable/data/TimetableHistory';
import { TimetableUpdateStore } from '../../feature/timetable/data/TimetableUpdateStore';
import { normalizeHtmlSpaces } from '../util/HtmlSpaces';
import { ScheduleChangeSignal } from '../util/ScheduleChangeSignal';
import { LearningContext, LearningTask, LearningTaskKind, LearningTaskRules } from '../model/learning/LearningTask';
import { StudyOperation, StudyScheduleDraft, studyOperationExpired, sameStudyOperationTarget, normalizedCourseName,
  sameStudyCourse, studyCourseValidation } from '../model/learning/StudyOperation';

// The first prototype shipped a different schema under this name.  Use a
// versioned store so an upgrade cannot keep an incompatible old table layout.
const DB_NAME: string = 'hita_next_v3.db';
const DOMAIN: number = 0x0000;
const TAG: string = 'HitaRdb';

export interface TermMove {
  previousStart: number;
  previousEnd: number;
  nextStart: number;
}

const CREATE_TIMETABLE: string =
  'CREATE TABLE IF NOT EXISTS timetable (' +
  'id TEXT PRIMARY KEY, name TEXT, code TEXT, startTime INTEGER NOT NULL, ' +
  "endTime INTEGER NOT NULL, createdAt INTEGER NOT NULL, scheduleStructure TEXT NOT NULL, timelineCampus TEXT NOT NULL DEFAULT '')";

const CREATE_SUBJECT: string =
  'CREATE TABLE IF NOT EXISTS subject (' +
  'id TEXT PRIMARY KEY, timetableId TEXT NOT NULL, name TEXT NOT NULL, type TEXT NOT NULL, ' +
  'field TEXT, credit REAL NOT NULL, school TEXT, countInSPA INTEGER NOT NULL, ' +
  'code TEXT, key TEXT, createdAt INTEGER NOT NULL, color INTEGER NOT NULL)';

const CREATE_EVENTS: string =
  'CREATE TABLE IF NOT EXISTS events (' +
  'id TEXT PRIMARY KEY, type TEXT NOT NULL, name TEXT NOT NULL, place TEXT, teacher TEXT, ' +
  'subjectId TEXT NOT NULL, timetableId TEXT NOT NULL, fromTime INTEGER NOT NULL, toTime INTEGER NOT NULL, ' +
  'fromNumber INTEGER NOT NULL, lastNumber INTEGER NOT NULL, createdAt INTEGER NOT NULL, ' +
  "color INTEGER NOT NULL DEFAULT 0, examSource TEXT NOT NULL DEFAULT '', " +
  'personalReminderMinutes INTEGER NOT NULL DEFAULT -1)';

/**
 * 每张教务课表上次导入或更新时的教务版本，用来区分教务端变化与用户自己的修改。
 * 不设唯一约束：调整开学日期时整表平移，逐行检查唯一性会在中途误报冲突。
 */
const CREATE_IMPORT_BASE: string =
  'CREATE TABLE IF NOT EXISTS import_base (' +
  'timetableId TEXT NOT NULL, name TEXT NOT NULL, fromTime INTEGER NOT NULL, toTime INTEGER NOT NULL, ' +
  'signature TEXT NOT NULL)';

const CREATE_TIMETABLE_HISTORY: string = 'CREATE TABLE IF NOT EXISTS timetable_history (' +
  'id TEXT PRIMARY KEY, timetableId TEXT NOT NULL, code TEXT NOT NULL, owner TEXT NOT NULL, ' +
  'createdAt INTEGER NOT NULL, reason TEXT NOT NULL, payload TEXT NOT NULL)';
const CREATE_TIMETABLE_OWNER: string = 'CREATE TABLE IF NOT EXISTS timetable_owner (' +
  'timetableId TEXT PRIMARY KEY, code TEXT NOT NULL, owner TEXT NOT NULL)';
const HISTORY_LIMIT: number = 20;
const CREATE_BACKUP_RECEIPT: string = 'CREATE TABLE IF NOT EXISTS backup_restore_receipt (id TEXT PRIMARY KEY)';
const CREATE_HOMEWORK_PLATFORM: string = 'CREATE TABLE IF NOT EXISTS homework_platform (platform TEXT PRIMARY KEY, body TEXT NOT NULL)';
const CREATE_STUDY_OPERATION: string = 'CREATE TABLE IF NOT EXISTS assistant_study_operation (' +
  'id TEXT PRIMARY KEY, requestKey TEXT NOT NULL UNIQUE, body TEXT NOT NULL)';
const LEARNING_TASK_TODAY_COLUMN: string = 'showInToday INTEGER NOT NULL DEFAULT 1';
const REVIEW_MINUTES_COLUMN: string = 'reviewMinutes INTEGER NOT NULL DEFAULT 0';
const CREATE_LEARNING_TASK: string = 'CREATE TABLE IF NOT EXISTS learning_task (' +
  'id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL, note TEXT NOT NULL, ' +
  'timetableId TEXT NOT NULL, subjectId TEXT NOT NULL, courseName TEXT NOT NULL, courseCode TEXT NOT NULL, ' +
  'examId TEXT NOT NULL, examName TEXT NOT NULL, examAt INTEGER NOT NULL, dueAt INTEGER NOT NULL, ' +
  'allDay INTEGER NOT NULL, completedAt INTEGER NOT NULL, remindAt INTEGER NOT NULL, notifiedAt INTEGER NOT NULL, ' +
  'createdAt INTEGER NOT NULL, updatedAt INTEGER NOT NULL, ' + LEARNING_TASK_TODAY_COLUMN + ', ' + REVIEW_MINUTES_COLUMN + ')';

interface MergeContext {
  owner?: string;
  reimport?: boolean;
  move?: TermMove;
  expectedTable?: EasTimetable;
  requireFreeTime?: boolean;
}

interface HistoryWrite {
  owner?: string;
  reimport?: boolean;
  linkedCode?: string;
  changed?: (snapshot: TimetableSnapshot) => boolean;
}

interface PhysicsSubjectEdit {
  id: string;
  previousKey: string;
  key: string;
  name: string;
}

interface PhysicsWrite {
  table: EasTimetable;
  owner: string;
  platformTitle: string;
  expectedClasses: EasEventItem[];
  edits: PhysicsSubjectEdit[];
  stillActive: () => boolean;
}

interface SelectionTermWrite {
  source: EasTimetable;
  target: EasTimetable;
  create: boolean;
  previousEnd: number;
  subjects: EasTermSubject[];
  inserts: EasEventItem[];
  legacySubjects: EasTermSubject[];
  legacyEvents: EasEventItem[];
  expectedClasses: EasEventItem[];
  base: EasImportBaseEntry[];
}

export class RdbHelper {
  /** applyTimetableMerge found the timetable changed after the plan was built. */
  static readonly STALE_MERGE: string = 'Timetable changed since the update check';
  static readonly TERM_TAKEN: string = 'Another timetable already holds this term';
  static readonly HISTORY_SCOPE: string = '请切换至此课表的教务账号';
  private historyOwner?: (code: string) => Promise<string>;
  private static instance: RdbHelper | undefined = undefined;
  private store: relationalStore.RdbStore | undefined = undefined;
  private initializing: Promise<void> | undefined = undefined;

  static getInstance(): RdbHelper {
    if (RdbHelper.instance === undefined) {
      RdbHelper.instance = new RdbHelper();
    }
    return RdbHelper.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (this.initializing !== undefined) {
      await this.initializing;
      return;
    }
    if (this.store !== undefined) {
      return;
    }
    this.initializing = this.openStore(context);
    try {
      await this.initializing;
    } catch (e) {
      this.store = undefined;
      throw new Error(e instanceof Error ? e.message : String(e));
    } finally {
      this.initializing = undefined;
    }
  }

  private async openStore(context: common.Context): Promise<void> {
    const config: relationalStore.StoreConfig = {
      name: DB_NAME,
      securityLevel: relationalStore.SecurityLevel.S1
    };
    try {
      this.store = await relationalStore.getRdbStore(context, config);
    } catch (e) {
      throw new Error('RdbHelper init failed');
    }
    await this.execSql(CREATE_TIMETABLE);
    await this.execSql(CREATE_SUBJECT);
    await this.execSql(CREATE_EVENTS);
    await this.execSql(CREATE_IMPORT_BASE);
    await this.execSql(CREATE_TIMETABLE_HISTORY);
    await this.execSql(CREATE_TIMETABLE_OWNER);
    await this.execSql('CREATE INDEX IF NOT EXISTS timetable_history_scope ' +
      'ON timetable_history(timetableId, code, owner, createdAt DESC)');
    await this.execSql(CREATE_BACKUP_RECEIPT);
    await this.execSql(CREATE_LEARNING_TASK);
    await this.execSql(CREATE_HOMEWORK_PLATFORM);
    await this.execSql(CREATE_STUDY_OPERATION);
    if (!await this.hasColumn('timetable', 'timelineCampus')) {
      await this.execSql("ALTER TABLE timetable ADD COLUMN timelineCampus TEXT NOT NULL DEFAULT ''");
    }
    await this.ensureEventColorColumn();
    await this.ensureExamSourceColumn();
    if (!await this.hasColumn('events', 'personalReminderMinutes')) {
      await this.execSql('ALTER TABLE events ADD COLUMN personalReminderMinutes INTEGER NOT NULL DEFAULT -1');
    }
    await this.ensureLearningTaskTodayColumn();
    await this.ensureReviewMinutesColumn();
    await this.repairLegacyWeihaiTimetables();
    await this.repairLegacyBenbuTimetables();
    await this.repairLegacyImportedWeeks();
    await EasSessionStore.getInstance().init(context);
    await TimetableUpdateStore.getInstance().init(context);
    this.historyOwner = TimetableHistoryAccount.current;
  }

  private async ensureEventColorColumn(): Promise<void> {
    if (!await this.hasColumn('events', 'color')) {
      await this.execSql('ALTER TABLE events ADD COLUMN color INTEGER NOT NULL DEFAULT 0');
    }
  }

  private async ensureExamSourceColumn(): Promise<void> {
    if (!await this.hasColumn('events', 'examSource')) {
      await this.execSql("ALTER TABLE events ADD COLUMN examSource TEXT NOT NULL DEFAULT ''");
    }
  }

  private async ensureLearningTaskTodayColumn(): Promise<void> {
    if (!await this.hasColumn('learning_task', 'showInToday')) {
      await this.execSql('ALTER TABLE learning_task ADD COLUMN ' + LEARNING_TASK_TODAY_COLUMN);
    }
  }

  private async ensureReviewMinutesColumn(): Promise<void> {
    if (!await this.hasColumn('learning_task', 'reviewMinutes')) {
      await this.execSql('ALTER TABLE learning_task ADD COLUMN ' + REVIEW_MINUTES_COLUMN);
    }
  }

  private async hasColumn(table: string, column: string): Promise<boolean> {
    const columns: relationalStore.ResultSet = await this.s().querySql('PRAGMA table_info(' + table + ')');
    try {
      while (columns.goToNextRow()) {
        if (columns.getString(columns.getColumnIndex('name')) === column) return true;
      }
      return false;
    } finally {
      columns.close();
    }
  }

  private s(): relationalStore.RdbStore {
    if (this.store === undefined) {
      throw new Error('RdbHelper 未初始化：请先 init(context)');
    }
    return this.store;
  }

  // —— 异常安全助手（函数 may throw → 就地吞掉/返回 null）——
  private async del(pred: relationalStore.RdbPredicates): Promise<void> {
    try {
      await this.s().delete(pred);
      ScheduleChangeSignal.notify();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'delete failed %{public}s', String(e));
      throw new Error(String(e));
    }
  }

  private async ins(table: string, bucket: relationalStore.ValuesBucket): Promise<void> {
    try {
      const rowId: number = await this.s().insert(table, bucket);
      if (rowId < 0) {
        throw new Error('insert returned ' + rowId.toString());
      }
      ScheduleChangeSignal.notify();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'insert table=%{public}s failed %{public}s', table, String(e));
      throw new Error(String(e));
    }
  }

  private async upd(values: relationalStore.ValuesBucket, pred: relationalStore.RdbPredicates): Promise<void> {
    try {
      await this.s().update(values, pred);
      ScheduleChangeSignal.notify();
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'update failed %{public}s', String(e));
      throw new Error(String(e));
    }
  }

  private async qry(pred: relationalStore.RdbPredicates,
    columns?: string[]): Promise<relationalStore.ResultSet | null> {
    try {
      if (columns === undefined || columns === null) {
        return await this.s().query(pred);
      }
      return await this.s().query(pred, columns);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'query failed %{public}s', String(e));
      return null;
    }
  }

  private async execSql(sql: string): Promise<void> {
    try {
      await this.s().executeSql(sql);
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'execSql failed %{public}s', String(e));
      throw new Error(String(e));
    }
  }

  // ------------------------------------------------------------------
  // 通用
  // ------------------------------------------------------------------

  async clearTable(table: string): Promise<void> {
    await this.del(new relationalStore.RdbPredicates(table));
  }

  private async writeTransaction(action: (transaction: relationalStore.Transaction) => Promise<void>,
    notify: boolean = true): Promise<void> {
    const transaction: relationalStore.Transaction = await this.s().createTransaction();
    try {
      await action(transaction);
      await transaction.commit();
      if (notify) ScheduleChangeSignal.notify();
    } catch (error) {
      try { await transaction.rollback(); } catch (_) {}
      throw new Error(error instanceof Error ? error.message : String(error));
    }
  }

  private static async upsertRow(transaction: relationalStore.Transaction, table: string,
    bucket: relationalStore.ValuesBucket, pkColumn: string, pkValue: string): Promise<void> {
    const predicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates(table).equalTo(pkColumn, pkValue);
    const rows: relationalStore.ResultSet = await transaction.query(predicate, [pkColumn]);
    let exists: boolean = false;
    try { exists = rows.goToFirstRow(); } finally { rows.close(); }
    if (exists) {
      if (await transaction.update(bucket, predicate) !== 1) throw new Error('Record update failed');
    } else if (await transaction.insert(table, bucket) < 0) {
      throw new Error('Record insert failed');
    }
  }

  /** 修复早期版本把威海误存为本部作息的本地课表。 */
  private async repairLegacyWeihaiTimetables(): Promise<void> {
    const timetables: EasTimetable[] = await this.getTimetables();
    const correct: EasTimePeriodInDay[] = EasTimetable.getWeihaiTimeStructure();
    for (let i: number = 0; i < timetables.length; i++) {
      const timetable: EasTimetable = timetables[i];
      if (!timetable.code.startsWith('WEIHAI:') || !RdbHelper.isLegacyBenbuSchedule(timetable)) {
        continue;
      }
      const events: EasEventItem[] = await this.getEventsOfTimetable(timetable.id);
      timetable.scheduleStructure = correct;
      await this.saveTimetable(timetable);
      for (let j: number = 0; j < events.length; j++) {
        const event: EasEventItem = events[j];
        if (event.type !== EasEventType.CLASS || event.fromNumber < 1 || event.lastNumber < event.fromNumber ||
          event.lastNumber > correct.length) {
          continue;
        }
        const oldDate: Date = new Date(event.from);
        const dayStart: number = new Date(oldDate.getFullYear(), oldDate.getMonth(), oldDate.getDate(),
          0, 0, 0, 0).getTime();
        event.from = dayStart + correct[event.fromNumber - 1].from.toMills();
        event.to = dayStart + correct[event.lastNumber - 1].to.toMills();
        await this.saveEvent(event);
      }
      hilog.info(DOMAIN, TAG, 'repaired legacy Weihai timetable=%{public}s events=%{public}d',
        timetable.id, events.length);
    }
  }

  /** Correct only untouched legacy Benbu course times, atomically with their bell schedule. */
  private async repairLegacyBenbuTimetables(): Promise<void> {
    const timetables: EasTimetable[] = await this.getTimetables();
    for (const timetable of timetables) {
      if (!EasTimetable.isBenbuUndergraduateCode(timetable.code)) continue;
      const full = EasTimetable.completeBenbuSchedule(timetable.code, timetable.scheduleStructure);
      if (full) {
        // 仅在原表未被并发编辑时追加缺失节次，保留所有课次及其时间戳。
        await this.upd({ scheduleStructure: EasTimetable.encodeStructure(full) },
          new relationalStore.RdbPredicates('timetable').equalTo('id', timetable.id).equalTo('code', timetable.code)
            .equalTo('scheduleStructure', EasTimetable.encodeStructure(timetable.scheduleStructure)));
        continue;
      }
      if (!RdbHelper.isLegacyBenbuSchedule(timetable)) continue;
      await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
        const predicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('timetable')
          .equalTo('id', timetable.id).equalTo('code', timetable.code);
        const rows: relationalStore.ResultSet = await transaction.query(predicate, ['scheduleStructure']);
        try {
          if (!rows.goToFirstRow()) return;
          timetable.scheduleStructure = EasTimetable.decodeStructure(rows.getString(rows.getColumnIndex('scheduleStructure')));
        } finally { rows.close(); }
        if (!RdbHelper.isLegacyBenbuSchedule(timetable)) return;
        const previous: EasTimePeriodInDay[] = timetable.scheduleStructure;
        const correct: EasTimePeriodInDay[] = EasTimetable.getBenbuTimeStructure();
        const events: EasEventItem[] = RdbHelper.readRows(await transaction.query(
          new relationalStore.RdbPredicates('events').equalTo('timetableId', timetable.id)
            .equalTo('type', EasEventType.CLASS)), RdbHelper.eventMapper);
        for (const event of events) {
          if (!Number.isInteger(event.fromNumber) || !Number.isInteger(event.lastNumber) ||
            event.fromNumber < 1 || event.lastNumber < event.fromNumber || event.lastNumber > correct.length ||
            !Number.isFinite(event.from) || !Number.isFinite(event.to)) continue;
          const date: Date = new Date(event.from);
          const dayStart: number = new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
          if (event.from !== dayStart + previous[event.fromNumber - 1].from.toMills() ||
            event.to !== dayStart + previous[event.lastNumber - 1].to.toMills()) continue;
          await transaction.update({
            fromTime: dayStart + correct[event.fromNumber - 1].from.toMills(),
            toTime: dayStart + correct[event.lastNumber - 1].to.toMills()
          }, new relationalStore.RdbPredicates('events').equalTo('id', event.id));
        }
        await transaction.update({
          scheduleStructure: EasTimetable.encodeStructure(correct)
        }, predicate);
      });
    }
  }

  private async repairLegacyImportedWeeks(): Promise<void> {
    const timetables = await this.getTimetables();
    for (const timetable of timetables) {
      if (timetable.code.length === 0 || timetable.endTime !== timetable.startTime + 25 * 7 * 86400000) continue;
      const events = await this.getEventsOfTimetable(timetable.id);
      const endTime = CourseDateSelection.repairedImportedEnd(timetable, events);
      if (endTime !== timetable.endTime) {
        await this.upd({ 'endTime': endTime }, new relationalStore.RdbPredicates('timetable')
          .equalTo('id', timetable.id).equalTo('endTime', timetable.endTime));
      }
    }
  }

  private static isLegacyBenbuSchedule(timetable: EasTimetable): boolean {
    if (timetable.scheduleStructure.length !== 12) {
      return false;
    }
    const legacy: number[][] = [
      [8, 0, 8, 50], [8, 55, 9, 45], [10, 5, 10, 55], [11, 0, 11, 50],
      [13, 30, 14, 20], [14, 25, 15, 15], [15, 25, 16, 15], [16, 20, 17, 10],
      [17, 20, 18, 10], [18, 30, 19, 20], [19, 30, 20, 20], [20, 30, 21, 20]
    ];
    for (let i: number = 0; i < legacy.length; i++) {
      const period: EasTimePeriodInDay = timetable.scheduleStructure[i];
      const old: number[] = legacy[i];
      if (period.from.hour !== old[0] || period.from.minute !== old[1] ||
        period.to.hour !== old[2] || period.to.minute !== old[3]) return false;
    }
    return true;
  }

  // ------------------------------------------------------------------
  // timetable
  // ------------------------------------------------------------------

  // 版本数据和课表共用事务。每次写入只捕获一次修改前的课程，不历史化考试、日程和待办。
  private static async historySnapshot(tx: relationalStore.Transaction, id: string): Promise<TimetableSnapshot> {
    const table = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable')
      .equalTo('id', id)), RdbHelper.timetableMapper, true);
    if (!table) throw new Error('Timetable no longer exists');
    const result = new TimetableSnapshot();
    result.timetable = table;
    result.subjects = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('subject')
      .equalTo('timetableId', id).orderByAsc('id')), RdbHelper.subjectMapper, true);
    result.events = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('events')
      .equalTo('timetableId', id).equalTo('type', EasEventType.CLASS).orderByAsc('fromTime')), RdbHelper.eventMapper, true);
    result.base = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('import_base')
      .equalTo('timetableId', id).orderByAsc('fromTime')), RdbHelper.importBaseMapper, true);
    return result;
  }

  private static importBaseMapper(col: (name: string) => ValueGetter): EasImportBaseEntry {
    return new EasImportBaseEntry(col('name').str(), col('fromTime').num(), col('toTime').num(), col('signature').str());
  }

  private static async boundOwner(tx: relationalStore.Transaction, table: EasTimetable): Promise<string> {
    return RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable_owner')
      .equalTo('timetableId', table.id).equalTo('code', table.code)),
      (col: (name: string) => ValueGetter): string => col('owner').str(), true) ?? '';
  }

  private static async bindOwner(tx: relationalStore.Transaction, table: EasTimetable, owner: string): Promise<void> {
    if (!owner || !TimetableHistoryAccount.isSchool(table.code)) return;
    await RdbHelper.upsertRow(tx, 'timetable_owner', {
      timetableId: table.id, code: table.code, owner: owner
    }, 'timetableId', table.id);
  }

  private async activeOwner(tx: relationalStore.Transaction, table: EasTimetable): Promise<string> {
    const owner = await this.historyOwner?.(table.code) ?? '';
    const bound = await RdbHelper.boundOwner(tx, table);
    if (bound && owner !== bound) throw new Error(RdbHelper.HISTORY_SCOPE);
    return owner || 'offline';
  }

  private static historyRows(table: EasTimetable, owner: string): relationalStore.RdbPredicates {
    return new relationalStore.RdbPredicates('timetable_history').equalTo('timetableId', table.id)
      .equalTo('code', table.code).equalTo('owner', owner);
  }

  private static async appendHistory(tx: relationalStore.Transaction, table: EasTimetable,
    owner: string, reason: string, payload: string): Promise<void> {
    // rowid 保证同毫秒写入或系统时间回调时，保留的仍是最近提交的版本。
    const previous = RdbHelper.readRows(await tx.query(RdbHelper.historyRows(table, owner)
      .orderByDesc('rowid'), ['id']), (col: (name: string) => ValueGetter): string => col('id').str(), true);
    if (await tx.insert('timetable_history', {
      id: newId(), timetableId: table.id, code: table.code, owner: owner,
      createdAt: Date.now(), reason: reason, payload: payload
    }) < 0) throw new Error('历史版本保存失败');
    if (previous.length >= HISTORY_LIMIT) {
      await tx.delete(RdbHelper.historyRows(table, owner).in('id', previous.slice(HISTORY_LIMIT - 1)));
    }
  }

  private async recordHistory(tx: relationalStore.Transaction, id: string, reason: string,
    options?: HistoryWrite): Promise<void> {
    if (!this.historyOwner || !id) return;
    const snapshot = await RdbHelper.historySnapshot(tx, id);
    if (options?.changed && !options.changed(snapshot)) return;
    const table = snapshot.timetable;
    // 手建/ICS 首次关联时，快照仍属于关联后的同一学期，恢复课程不撤销教务关联。
    if (options?.linkedCode && !TimetableHistoryAccount.isSchool(table.code)) table.code = options.linkedCode;
    const owner = await this.historyOwner(table.code);
    if (options?.owner && options.owner !== owner) throw new Error(RdbHelper.STALE_MERGE);
    const bound = await RdbHelper.boundOwner(tx, table);
    // 同学期换号重导，覆盖前的课表只能归旧账号。未登录时不重新分配归属。
    const hasPersonalLabs = table.code.startsWith('WEIHAI:') &&
      snapshot.subjects.some((s: EasTermSubject) => s.field === WEIHAI_PHYSICS_FIELD);
    if (bound && owner && owner !== bound && (!options?.reimport || hasPersonalLabs)) {
      throw new Error(RdbHelper.HISTORY_SCOPE);
    }
    if (!bound || (options?.reimport && owner !== bound)) await RdbHelper.bindOwner(tx, table, owner);
    await RdbHelper.appendHistory(tx, table, bound || owner || 'offline', reason, TimetableHistory.encode(snapshot));
  }

  async getTimetableHistory(timetableId: string): Promise<TimetableHistoryList> {
    const tx = await this.s().createTransaction();
    try {
      const result = new TimetableHistoryList();
      result.current = await RdbHelper.historySnapshot(tx, timetableId);
      const table = result.current.timetable;
      const owner = await this.activeOwner(tx, table);
      result.expectedCurrent = TimetableHistory.encode(result.current);
      result.versions = RdbHelper.readRows(await tx.query(RdbHelper.historyRows(table, owner)
        .orderByDesc('rowid').limitAs(HISTORY_LIMIT)), (col: (name: string) => ValueGetter): TimetableHistoryVersion => {
          const version = new TimetableHistoryVersion();
          version.id = col('id').str();
          version.reason = col('reason').str();
          version.createdAt = col('createdAt').num();
          const payload = col('payload').str();
          try {
            version.snapshot = TimetableHistory.decode(payload, timetableId, table.code);
          } catch (_) {
            // 旧数据损坏时，其余版本仍可查看，也能单独删除这一条。
            version.unreadable = true;
          }
          return version;
        }, true);
      if (await this.activeOwner(tx, table) !== owner) throw new Error(RdbHelper.HISTORY_SCOPE);
      await tx.commit();
      return result;
    } catch (error) {
      try { await tx.rollback(); } catch (_) {}
      throw error as Error;
    }
  }

  async deleteTimetableHistory(timetableId: string, versionId: string): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const table = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable')
        .equalTo('id', timetableId)), RdbHelper.timetableMapper, true);
      if (!table) throw new Error(RdbHelper.STALE_MERGE);
      const owner = await this.activeOwner(tx, table);
      if (await tx.delete(RdbHelper.historyRows(table, owner).equalTo('id', versionId)) !== 1) {
        throw new Error(RdbHelper.STALE_MERGE);
      }
    }, false);
  }

  async restoreTimetableHistory(timetableId: string, versionId: string, expectedCurrent: string): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const current = await RdbHelper.historySnapshot(tx, timetableId);
      const table = current.timetable;
      const owner = await this.activeOwner(tx, table);
      if (TimetableHistory.encode(current) !== expectedCurrent) throw new Error(RdbHelper.STALE_MERGE);
      const payload = RdbHelper.firstRow(await tx.query(RdbHelper.historyRows(table, owner)
        .equalTo('id', versionId), ['payload']), (col: (name: string) => ValueGetter): string => col('payload').str(), true);
      if (!payload) throw new Error(RdbHelper.STALE_MERGE);
      const target = TimetableHistory.decode(payload, table.id, table.code);
      if (expectedCurrent === payload) return;
      await RdbHelper.appendHistory(tx, table, owner, '恢复前', expectedCurrent);
      await tx.delete(new relationalStore.RdbPredicates('events').equalTo('timetableId', table.id)
        .equalTo('type', EasEventType.CLASS));
      await tx.delete(new relationalStore.RdbPredicates('subject').equalTo('timetableId', table.id));
      // 只用 INSERT，若历史 ID 已归另一张课表、考试或日程所有，整笔恢复回滚。
      for (const subject of target.subjects) {
        if (await tx.insert('subject', RdbHelper.subjectValues(subject)) < 0) throw new Error('科目恢复失败');
      }
      for (const event of target.events) {
        if (await tx.insert('events', RdbHelper.eventValues(event)) < 0) throw new Error('课程恢复失败');
      }
      await RdbHelper.replaceImportBase(tx, table.id, target.base);
      const last = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('events')
        .equalTo('timetableId', table.id).orderByDesc('toTime').limitAs(1), ['toTime']),
        (col: (name: string) => ValueGetter): number => col('toTime').num(), true);
      if (last && last > target.timetable.endTime) target.timetable.endTime = CourseDateSelection.weekEnd(last);
      if (await tx.update(RdbHelper.timetableValues(target.timetable),
        new relationalStore.RdbPredicates('timetable').equalTo('id', table.id)) !== 1) {
        throw new Error(RdbHelper.STALE_MERGE);
      }
      if (await this.activeOwner(tx, table) !== owner) throw new Error(RdbHelper.HISTORY_SCOPE);
    });
    await TimetableUpdateStore.getInstance().invalidate(timetableId);
  }

  async saveTimetable(t: EasTimetable): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const previous = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable')
        .equalTo('id', t.id)), RdbHelper.timetableMapper, true);
      if (previous && JSON.stringify(previous) !== JSON.stringify(t)) {
        await this.recordHistory(tx, t.id, '课表设置修改前');
      }
      await RdbHelper.upsertRow(tx, 'timetable', RdbHelper.timetableValues(t), 'id', t.id);
      if (!previous) await RdbHelper.bindOwner(tx, t, await this.historyOwner?.(t.code) ?? '');
    });
  }

  private static timetableValues(t: EasTimetable): relationalStore.ValuesBucket {
    return {
      'id': t.id,
      'name': t.name,
      'code': t.code,
      'timelineCampus': t.timelineCampus === 'SHENZHEN' ? 'SHENZHEN' : '',
      'startTime': t.startTime,
      'endTime': t.endTime,
      'createdAt': t.createdAt,
      'scheduleStructure': EasTimetable.encodeStructure(t.scheduleStructure)
    };
  }

  private static async assertClassesUnchanged(transaction: relationalStore.Transaction, timetableId: string,
    expectedLocal: EasEventItem[]): Promise<void> {
    const current: EasEventItem[] = RdbHelper.readRows(await transaction.query(
      new relationalStore.RdbPredicates('events').equalTo('timetableId', timetableId)
        .equalTo('type', EasEventType.CLASS)), RdbHelper.eventMapper, true);
    const expected: Map<string, EasEventItem> = new Map<string, EasEventItem>();
    for (const item of expectedLocal) expected.set(item.id, item);
    if (current.length !== expected.size || current.some((item: EasEventItem): boolean => {
      const before: EasEventItem | undefined = expected.get(item.id);
      return before === undefined || RdbHelper.occurrenceChanged(before, item);
    })) {
      throw new Error(RdbHelper.STALE_MERGE);
    }
  }

  /**
   * Publish a complete import together; re-importing courses must retain exams and other events.
   * The school version of the imported classes becomes the base for later merge updates.
   */
  async saveImportedTimetable(timetable: EasTimetable, subjects: EasTermSubject[], events: EasEventItem[],
    replaceCourses: boolean, base: EasImportBaseEntry[] = [], expectedLocal?: EasEventItem[],
    expectedOwner: string = ''): Promise<void> {
    if (timetable.id.length === 0 || !Number.isFinite(timetable.startTime) ||
      !Number.isFinite(timetable.endTime) || timetable.endTime <= timetable.startTime || events.length === 0 ||
      subjects.some((subject: EasTermSubject): boolean => subject.timetableId !== timetable.id) ||
      events.some((event: EasEventItem): boolean => event.timetableId !== timetable.id ||
        !Number.isFinite(event.from) || !Number.isFinite(event.to) || event.to <= event.from ||
        (replaceCourses && event.type !== EasEventType.CLASS))) {
      throw new Error('Invalid timetable import');
    }
    let finalEnd: number = timetable.endTime;
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      if (replaceCourses) {
        if (expectedLocal !== undefined) {
          await RdbHelper.assertClassesUnchanged(transaction, timetable.id, expectedLocal);
        }
        await this.recordHistory(transaction, timetable.id, '重新导入前', { reimport: true, owner: expectedOwner });
        const changed: number = await transaction.update(RdbHelper.timetableValues(timetable),
          new relationalStore.RdbPredicates('timetable').equalTo('id', timetable.id));
        if (changed !== 1) throw new Error('Timetable no longer exists');
        if (timetable.code.startsWith('WEIHAI:')) {
          // 重新导入教务只替换教务课次，独立同步的实验仍归各开放实验平台管理。
          await transaction.execute('DELETE FROM events WHERE timetableId = ? AND type = ? AND subjectId NOT IN ' +
            '(SELECT id FROM subject WHERE timetableId = ? AND field = ?)',
            [timetable.id, EasEventType.CLASS.toString(), timetable.id, WEIHAI_PHYSICS_FIELD]);
        } else {
          await transaction.delete(new relationalStore.RdbPredicates('events')
            .equalTo('timetableId', timetable.id).equalTo('type', EasEventType.CLASS));
        }
      } else if (await transaction.insert('timetable', RdbHelper.timetableValues(timetable)) < 0) {
        throw new Error('Timetable insert failed');
      } else {
        const owner = await this.historyOwner?.(timetable.code) ?? '';
        if (expectedOwner && expectedOwner !== owner) throw new Error(RdbHelper.STALE_MERGE);
        await RdbHelper.bindOwner(transaction, timetable, owner);
      }
      for (const subject of subjects) {
        await RdbHelper.upsertRow(transaction, 'subject', RdbHelper.subjectValues(subject), 'id', subject.id);
      }
      for (const event of events) {
        if (await transaction.insert('events', RdbHelper.eventValues(event)) < 0) {
          throw new Error('Event insert failed');
        }
      }
      if (base.length > 0) {
        await RdbHelper.replaceImportBase(transaction, timetable.id, base);
      }
      // Retained exams or reminders can extend beyond the imported teaching weeks.
      const last: relationalStore.ResultSet = await transaction.query(
        new relationalStore.RdbPredicates('events').equalTo('timetableId', timetable.id)
          .orderByDesc('toTime').limitAs(1), ['toTime']);
      try {
        if (last.goToFirstRow()) {
          finalEnd = Math.max(finalEnd, CourseDateSelection.weekEnd(last.getLong(last.getColumnIndex('toTime'))));
        }
      } finally { last.close(); }
      if (finalEnd !== timetable.endTime) {
        await transaction.update({ endTime: finalEnd },
          new relationalStore.RdbPredicates('timetable').equalTo('id', timetable.id));
      }
    });
    timetable.endTime = finalEnd;
  }

  /** 一次提交新学期和旧版追加的选课，保留旧课次 ID、颜色、手动修改及关联任务。 */
  async syncSelectionTerm(plan: SelectionTermWrite, stillActive: () => boolean): Promise<void> {
    const source = plan.source;
    const target = plan.target;
    if (!target.code.startsWith('SHENZHEN:') || target.startTime <= 0 || target.endTime <= target.startTime ||
      plan.subjects.some((s: EasTermSubject) => s.timetableId !== target.id) ||
      plan.inserts.some((e: EasEventItem) => e.timetableId !== target.id || e.type !== EasEventType.CLASS ||
        !(e.from >= target.startTime && e.to > e.from && e.to <= target.endTime))) {
      throw new Error('Invalid selection sync');
    }
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      if (!stillActive()) throw new Error(RdbHelper.STALE_MERGE);
      const from = new relationalStore.RdbPredicates('timetable').equalTo('id', source.id)
        .equalTo('code', source.code).equalTo('startTime', source.startTime).equalTo('endTime', source.endTime);
      const origin = await tx.query(from, ['id']);
      try {
        if (!origin.goToFirstRow()) throw new Error(RdbHelper.STALE_MERGE);
      } finally { origin.close(); }
      if (plan.create) {
        const owners = await tx.query(new relationalStore.RdbPredicates('timetable').equalTo('code', target.code), ['id']);
        try {
          if (owners.goToFirstRow()) throw new Error(RdbHelper.TERM_TAKEN);
        } finally { owners.close(); }
        if (await tx.insert('timetable', RdbHelper.timetableValues(target)) < 0) throw new Error('Term insert failed');
        await RdbHelper.bindOwner(tx, target, await this.historyOwner?.(target.code) ?? '');
      } else {
        await RdbHelper.assertClassesUnchanged(tx, target.id, plan.expectedClasses);
        await this.recordHistory(tx, target.id, '选课同步前');
        const changed = await tx.update({ endTime: target.endTime }, new relationalStore.RdbPredicates('timetable')
          .equalTo('id', target.id).equalTo('code', target.code).equalTo('startTime', target.startTime)
          .equalTo('endTime', plan.previousEnd));
        if (changed !== 1) throw new Error(RdbHelper.STALE_MERGE);
      }
      if (source.id !== target.id && (plan.legacySubjects.length > 0 ||
        (!source.code.startsWith('SHENZHEN:') && source.timelineCampus !== 'SHENZHEN'))) {
        await this.recordHistory(tx, source.id, '选课同步前');
      }
      if (source.id !== target.id && !source.code.startsWith('SHENZHEN:')) {
        await tx.update({ timelineCampus: 'SHENZHEN' }, from);
      }
      if (plan.legacySubjects.length) {
        const ids = plan.legacySubjects.map((s: EasTermSubject) => s.id);
        const prefix = 'SZ-SELECT:' + target.code.substring('SHENZHEN:'.length) + ':';
        if (source.id === target.id || plan.legacySubjects.some((s: EasTermSubject) => !s.key.startsWith(prefix))) {
          throw new Error('Invalid legacy selection');
        }
        const rows = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('events')
          .equalTo('timetableId', source.id).in('subjectId', ids)), RdbHelper.eventMapper, true);
        const original = new Map<string, EasEventItem>();
        for (const event of plan.legacyEvents) original.set(event.id, event);
        if (rows.length !== original.size || rows.some((event: EasEventItem): boolean => {
          const before = original.get(event.id);
          return !before || RdbHelper.occurrenceChanged(before, event) || event.type !== EasEventType.CLASS ||
            event.from < target.startTime || event.to > target.endTime;
        })) {
          throw new Error(RdbHelper.STALE_MERGE);
        }
        if (await tx.update({ timetableId: target.id }, new relationalStore.RdbPredicates('subject')
          .equalTo('timetableId', source.id).in('id', ids)) !== ids.length) throw new Error(RdbHelper.STALE_MERGE);
        await tx.update({ timetableId: target.id }, new relationalStore.RdbPredicates('events')
          .equalTo('timetableId', source.id).in('subjectId', ids));
        await tx.update({ timetableId: target.id }, new relationalStore.RdbPredicates('learning_task')
          .equalTo('timetableId', source.id).in('subjectId', ids));
        // 仅收回旧版由这批课次延长的尾部，不裁掉其余课程或考试。
        const movedEnd = rows.reduce((end: number, e: EasEventItem) => Math.max(end, e.to), 0);
        if (source.endTime === CourseDateSelection.weekEnd(movedEnd)) {
          const last = await tx.query(new relationalStore.RdbPredicates('events').equalTo('timetableId', source.id)
            .orderByDesc('toTime').limitAs(1), ['toTime']);
          try {
            const end = last.goToFirstRow() ? CourseDateSelection.weekEnd(last.getLong(last.getColumnIndex('toTime'))) :
              target.startTime - 1;
            if (end > source.startTime && end < source.endTime) await tx.update({ endTime: end }, from);
          } finally { last.close(); }
        }
      }
      for (const subject of plan.subjects) {
        if (await tx.insert('subject', RdbHelper.subjectValues(subject)) < 0) throw new Error('Subject insert failed');
      }
      for (const event of plan.inserts) {
        if (await tx.insert('events', RdbHelper.eventValues(event)) < 0) throw new Error('Event insert failed');
      }
      await RdbHelper.appendImportBase(tx, target.id, plan.base);
      if (!stillActive()) throw new Error(RdbHelper.STALE_MERGE);
    });
  }

  /** 上次导入或更新时的教务版本；旧版本导入、还没有记录时为空。 */
  async getImportBase(timetableId: string): Promise<EasImportBaseEntry[]> {
    const rows: relationalStore.ResultSet = await this.s().query(
      new relationalStore.RdbPredicates('import_base').equalTo('timetableId', timetableId),
      ['name', 'fromTime', 'toTime', 'signature']);
    const out: EasImportBaseEntry[] = [];
    try {
      while (rows.goToNextRow()) {
        out.push(new EasImportBaseEntry(rows.getString(rows.getColumnIndex('name')),
          rows.getLong(rows.getColumnIndex('fromTime')), rows.getLong(rows.getColumnIndex('toTime')),
          rows.getString(rows.getColumnIndex('signature'))));
      }
    } finally {
      rows.close();
    }
    return out;
  }

  private async checkImportOwner(tx: relationalStore.Transaction, id: string, owner?: string): Promise<void> {
    if (!owner) return;
    const table = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable')
      .equalTo('id', id)), RdbHelper.timetableMapper, true);
    if (!table || await this.activeOwner(tx, table) !== owner) throw new Error(RdbHelper.STALE_MERGE);
  }

  async saveImportBase(timetableId: string, base: EasImportBaseEntry[], expectedOwner: string = ''): Promise<void> {
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      await this.checkImportOwner(transaction, timetableId, expectedOwner);
      await RdbHelper.replaceImportBase(transaction, timetableId, base);
    });
  }

  /**
   * 合并更新：逐条新增、修改、删除课程并记录新的教务基准，整体在一个事务里完成。
   * 只动合并结果点名的课次；用户翘过、改过、添加的课，考试等其他日程和已有科目都不动。
   */
  async applyTimetableMerge(timetableId: string, newSubjects: EasTermSubject[], inserts: EasEventItem[],
    updates: EasEventItem[], deletes: EasEventItem[], base: EasImportBaseEntry[],
    expectedLocal?: EasEventItem[], relink?: EasTimetable, context?: MergeContext): Promise<void> {
    if ((relink !== undefined && (relink.id !== timetableId || relink.code.length === 0 ||
      !Number.isFinite(relink.startTime) || !Number.isFinite(relink.endTime) || relink.endTime <= relink.startTime)) ||
      newSubjects.some((subject: EasTermSubject): boolean => subject.timetableId !== timetableId) ||
      inserts.concat(updates).some((event: EasEventItem): boolean => event.timetableId !== timetableId ||
        event.type !== EasEventType.CLASS || !Number.isFinite(event.from) || !Number.isFinite(event.to) ||
        event.to <= event.from)) {
      throw new Error('Invalid timetable merge');
    }
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      const table = RdbHelper.firstRow(await transaction.query(new relationalStore.RdbPredicates('timetable')
        .equalTo('id', timetableId)), RdbHelper.timetableMapper, true);
      if (!table) throw new Error('Timetable no longer exists');
      let currentEnd = table.endTime;
      const expected = context?.expectedTable;
      if (expected && (expected.code !== table.code || expected.startTime !== table.startTime ||
        EasTimetable.encodeStructure(expected.scheduleStructure) !== EasTimetable.encodeStructure(table.scheduleStructure))) {
        throw new Error(RdbHelper.STALE_MERGE);
      }
      // 课次快照不含考试和个人日程。自动新增前在同一事务内重新检查占用。
      if (context?.requireFreeTime && inserts.length) {
        const events = RdbHelper.readRows(await transaction.query(new relationalStore.RdbPredicates('events')
          .equalTo('timetableId', timetableId)), RdbHelper.eventMapper, true);
        if (events.some((event: EasEventItem): boolean => event.type !== EasEventType.TAG &&
          inserts.some((added: EasEventItem): boolean => event.from < added.to && added.from < event.to))) {
          throw new Error(RdbHelper.STALE_MERGE);
        }
      }
      if (relink || context?.move || newSubjects.length || inserts.length || updates.length || deletes.length) {
        const reason = relink ? '合并教务课表前' : context?.reimport ? '重新导入前' : '教务更新前';
        await this.recordHistory(transaction, timetableId, reason, {
          owner: context?.owner, reimport: context?.reimport, linkedCode: relink?.code
        });
      } else {
        await this.checkImportOwner(transaction, timetableId, context?.owner);
      }
      if (context?.move) {
        currentEnd = await RdbHelper.moveTerm(transaction, timetableId, context.move);
      }
      if (relink !== undefined) {
        // 手建或 ICS 导入的课表关联到教务学期；同一学期只能对应一张课表。
        const owners: relationalStore.ResultSet = await transaction.query(
          new relationalStore.RdbPredicates('timetable').equalTo('code', relink.code), ['id']);
        try {
          while (owners.goToNextRow()) {
            if (owners.getString(owners.getColumnIndex('id')) !== timetableId) throw new Error(RdbHelper.TERM_TAKEN);
          }
        } finally { owners.close(); }
        currentEnd = Math.max(currentEnd, relink.endTime);
        const linked: number = await transaction.update({
          'code': relink.code,
          'startTime': relink.startTime,
          'endTime': currentEnd,
          'scheduleStructure': EasTimetable.encodeStructure(relink.scheduleStructure)
        }, new relationalStore.RdbPredicates('timetable').equalTo('id', timetableId));
        if (linked !== 1) throw new Error('Timetable no longer exists');
      }
      if (expectedLocal !== undefined) {
        await RdbHelper.assertClassesUnchanged(transaction, timetableId, expectedLocal);
      }
      for (const subject of newSubjects) {
        // 关联学期时也会带上要修正类型的已有科目。
        await RdbHelper.upsertRow(transaction, 'subject', RdbHelper.subjectValues(subject), 'id', subject.id);
      }
      for (const event of inserts) {
        if (await transaction.insert('events', RdbHelper.eventValues(event)) < 0) {
          throw new Error('Event insert failed');
        }
      }
      for (const event of updates) {
        const changed: number = await transaction.update(RdbHelper.eventValues(event),
          new relationalStore.RdbPredicates('events').equalTo('id', event.id)
            .equalTo('timetableId', timetableId).equalTo('type', EasEventType.CLASS));
        if (changed !== 1) throw new Error('Course changed during update');
      }
      for (const event of deletes) {
        await transaction.delete(new relationalStore.RdbPredicates('events').equalTo('id', event.id)
          .equalTo('timetableId', timetableId).equalTo('type', EasEventType.CLASS));
      }
      await RdbHelper.replaceImportBase(transaction, timetableId, base);
      const lastEnd: number = inserts.reduce((end: number, event: EasEventItem): number =>
        Math.max(end, event.to), currentEnd);
      if (lastEnd > currentEnd) {
        const updated: number = await transaction.update({ 'endTime': CourseDateSelection.weekEnd(lastEnd) },
          new relationalStore.RdbPredicates('timetable').equalTo('id', timetableId));
        if (updated !== 1) throw new Error('Timetable update failed');
      }
    });
  }

  /**
   * 把日历文件或威海实验合并进已有课表，整体在一个事务里完成。
   * 不删除任何日程，也不改教务基准，之后的教务更新把这些课当作用户添加或修改过的课。
   */
  async mergeImportedEvents(timetableId: string, newSubjects: EasTermSubject[], inserts: EasEventItem[],
    updates: EasEventItem[], physics?: PhysicsWrite): Promise<void> {
    if (newSubjects.some((subject: EasTermSubject): boolean => subject.timetableId !== timetableId) ||
      inserts.concat(updates).some((event: EasEventItem): boolean => event.timetableId !== timetableId ||
        !Number.isFinite(event.from) || !Number.isFinite(event.to) || event.to <= event.from)) {
      throw new Error('Invalid timetable merge');
    }
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      const table: relationalStore.ResultSet = await transaction.query(
        new relationalStore.RdbPredicates('timetable').equalTo('id', timetableId), ['endTime']);
      let currentEnd: number = 0;
      try {
        if (!table.goToFirstRow()) throw new Error('Timetable no longer exists');
        currentEnd = table.getLong(table.getColumnIndex('endTime'));
      } finally { table.close(); }
      if (physics) {
        const target = physics.table;
        if (!physics.stillActive() || !physics.owner || target.id !== timetableId ||
          !/^WEIHAI:[^:]+$/.test(target.code) || target.endTime !== currentEnd ||
          newSubjects.some((s: EasTermSubject) => s.field !== WEIHAI_PHYSICS_FIELD) ||
          inserts.concat(updates).some((e: EasEventItem) => e.type !== EasEventType.CLASS || e.from < target.startTime)) {
          throw new Error(RdbHelper.STALE_MERGE);
        }
        const found = RdbHelper.firstRow(await transaction.query(new relationalStore.RdbPredicates('timetable')
          .equalTo('id', timetableId).equalTo('code', target.code).equalTo('startTime', target.startTime)),
          RdbHelper.timetableMapper, true);
        if (!found) throw new Error(RdbHelper.STALE_MERGE);
        await RdbHelper.assertClassesUnchanged(transaction, timetableId, physics.expectedClasses);
        await this.recordHistory(transaction, timetableId, physics.platformTitle + '导入前', { owner: physics.owner });
        for (const edit of physics.edits) {
          const count = await transaction.update({ key: edit.key, name: edit.name },
            new relationalStore.RdbPredicates('subject').equalTo('id', edit.id).equalTo('timetableId', timetableId)
              .equalTo('field', WEIHAI_PHYSICS_FIELD).equalTo('key', edit.previousKey));
          if (count !== 1) throw new Error(RdbHelper.STALE_MERGE);
        }
      } else if (newSubjects.length > 0 || inserts.concat(updates).some((e: EasEventItem) => e.type === EasEventType.CLASS)) {
        await this.recordHistory(transaction, timetableId, '合并日历前');
      }
      for (const subject of newSubjects) {
        if (await transaction.insert('subject', RdbHelper.subjectValues(subject)) < 0) {
          throw new Error('Subject insert failed');
        }
      }
      for (const event of inserts) {
        if (await transaction.insert('events', RdbHelper.eventValues(event)) < 0) {
          throw new Error('Event insert failed');
        }
      }
      for (const event of updates) {
        const changed: number = await transaction.update(RdbHelper.eventValues(event),
          new relationalStore.RdbPredicates('events').equalTo('id', event.id)
            .equalTo('timetableId', timetableId).equalTo('type', event.type));
        if (changed !== 1) throw new Error('Course changed during merge');
      }
      const affected = physics ? inserts.concat(updates) : inserts;
      const lastEnd: number = affected.reduce((end: number, event: EasEventItem): number =>
        Math.max(end, event.to), currentEnd);
      if (lastEnd > currentEnd) {
        const updated: number = await transaction.update({ 'endTime': CourseDateSelection.weekEnd(lastEnd) },
          new relationalStore.RdbPredicates('timetable').equalTo('id', timetableId));
        if (updated !== 1) throw new Error('Timetable update failed');
      }
      if (physics) {
        const owner = await this.historyOwner?.(physics.table.code);
        if (!physics.stillActive() || owner !== physics.owner) throw new Error(RdbHelper.STALE_MERGE);
      }
    });
  }

  private static async replaceImportBase(transaction: relationalStore.Transaction, timetableId: string,
    base: EasImportBaseEntry[]): Promise<void> {
    await transaction.delete(new relationalStore.RdbPredicates('import_base').equalTo('timetableId', timetableId));
    await RdbHelper.appendImportBase(transaction, timetableId, base);
  }

  private static async appendImportBase(transaction: relationalStore.Transaction, timetableId: string,
    base: EasImportBaseEntry[]): Promise<void> {
    for (const entry of base) {
      const row: relationalStore.ValuesBucket = {
        'timetableId': timetableId,
        'name': entry.name,
        'fromTime': entry.from,
        'toTime': entry.to,
        'signature': entry.signature
      };
      if (await transaction.insert('import_base', row) < 0) {
        throw new Error('Import base insert failed');
      }
    }
  }

  /** Move the term and its classes in one transaction; exams and other dated events keep their dates. */
  async shiftTimetableStart(id: string, previousStart: number, previousEnd: number, nextStart: number): Promise<void> {
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      if (nextStart !== previousStart) await this.recordHistory(transaction, id, '开学日期修改前');
      await RdbHelper.moveTerm(transaction, id, {
        previousStart: previousStart, previousEnd: previousEnd, nextStart: nextStart
      });
    });
  }

  private static async moveTerm(transaction: relationalStore.Transaction, id: string, move: TermMove): Promise<number> {
    const previousStart = move.previousStart;
    const previousEnd = move.previousEnd;
    const nextStart = move.nextStart;
    if (id.length === 0 || !Number.isFinite(previousStart) || !Number.isFinite(previousEnd) ||
      !Number.isFinite(nextStart) || nextStart <= 0 || previousEnd < previousStart) {
      throw new Error('Invalid timetable date');
    }
    const delta: number = nextStart - EasTimetable.mondayMsOf(previousStart);
    const nextEnd: number = nextStart + Math.max(86400000, previousEnd - previousStart);
    const changed: number = await transaction.update({ startTime: nextStart, endTime: nextEnd },
      new relationalStore.RdbPredicates('timetable').equalTo('id', id)
        .equalTo('startTime', previousStart).equalTo('endTime', previousEnd));
    if (changed !== 1) throw new Error('Timetable changed; reload before editing');
    // 实验平台直接指定日历日期，调整教务周次不能移动这些预约。
    await transaction.execute(
      'UPDATE events SET fromTime = fromTime + ?, toTime = toTime + ? WHERE timetableId = ? AND type = ? ' +
      'AND subjectId NOT IN (SELECT id FROM subject WHERE timetableId = ? AND field = ?)',
      [delta, delta, id, EasEventType.CLASS.toString(), id, WEIHAI_PHYSICS_FIELD]);
    // 教务基准随课次一起平移，否则下次检查会把整学期误当作教务端变化。
    await transaction.execute(
      'UPDATE import_base SET fromTime = fromTime + ?, toTime = toTime + ? WHERE timetableId = ?', [delta, delta, id]);
    // Exams stay on their dates, so the term must still reach the latest of them.
    const last: relationalStore.ResultSet = await transaction.query(
      new relationalStore.RdbPredicates('events').equalTo('timetableId', id).orderByDesc('toTime').limitAs(1), ['toTime']);
    let lastEnd: number = 0;
    try {
      if (last.goToFirstRow()) lastEnd = last.getLong(last.getColumnIndex('toTime'));
    } finally { last.close(); }
    if (lastEnd <= nextEnd) return nextEnd;
    const end = CourseDateSelection.weekEnd(lastEnd);
    await transaction.update({ endTime: end }, new relationalStore.RdbPredicates('timetable').equalTo('id', id));
    return end;
  }

  /** 按 -startTime 排序的全量课表。 */
  async getTimetables(strict: boolean = false): Promise<EasTimetable[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('timetable');
    pred.orderByDesc('startTime');
    const rs: relationalStore.ResultSet | null = await (strict ? this.s().query(pred) : this.qry(pred));
    return RdbHelper.readRows(rs, RdbHelper.timetableMapper, strict);
  }

  async getTimetableById(id: string, strict: boolean = false): Promise<EasTimetable | undefined> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('timetable');
    pred.equalTo('id', id);
    return RdbHelper.firstRow(await (strict ? this.s().query(pred) : this.qry(pred)), RdbHelper.timetableMapper, strict);
  }

  async getTimetableByEasCode(easCode: string, strict: boolean = false): Promise<EasTimetable | undefined> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('timetable');
    pred.equalTo('code', easCode);
    return RdbHelper.firstRow(await (strict ? this.s().query(pred) : this.qry(pred)), RdbHelper.timetableMapper, strict);
  }

  async deleteTimetablesInIds(ids: string[]): Promise<void> {
    if (ids.length === 0) {
      return;
    }
    await this.deleteTimetablesCascade(ids);
  }

  /** 删除课表以及其科目、课程事件，避免留下无法再访问的孤立数据。 */
  async deleteTimetablesCascade(ids: string[]): Promise<void> {
    if (ids.length === 0) {
      return;
    }
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      await transaction.delete(new relationalStore.RdbPredicates('events').in('timetableId', ids));
      await transaction.delete(new relationalStore.RdbPredicates('subject').in('timetableId', ids));
      await transaction.delete(new relationalStore.RdbPredicates('import_base').in('timetableId', ids));
      await transaction.delete(new relationalStore.RdbPredicates('timetable_history').in('timetableId', ids));
      await transaction.delete(new relationalStore.RdbPredicates('timetable_owner').in('timetableId', ids));
      await transaction.delete(new relationalStore.RdbPredicates('timetable').in('id', ids));
    });
  }

  // ------------------------------------------------------------------
  // subject
  // ------------------------------------------------------------------

  async saveSubject(s: EasTermSubject): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      await this.recordHistory(tx, s.timetableId, '课程修改前');
      await RdbHelper.upsertRow(tx, 'subject', RdbHelper.subjectValues(s), 'id', s.id);
    });
  }

  async saveSubjectType(id: string, timetableId: string, type: EasSubjectType): Promise<void> {
    if (id.length === 0 || timetableId.length === 0) {
      throw new Error('Missing course identity');
    }
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      await this.recordHistory(tx, timetableId, '课程性质修改前', {
        changed: (before: TimetableSnapshot) => before.subjects.some((s: EasTermSubject) => s.id === id && s.type !== type)
      });
      const changed = await tx.update({ 'type': type.toString() },
        new relationalStore.RdbPredicates('subject').equalTo('id', id).equalTo('timetableId', timetableId));
      if (changed !== 1) throw new Error('Course no longer exists');
    });
  }

  private static subjectValues(s: EasTermSubject): relationalStore.ValuesBucket {
    return {
      'id': s.id,
      'timetableId': s.timetableId,
      'name': s.name,
      'type': s.type.toString(),
      'field': s.field,
      'credit': s.credit,
      'school': s.school,
      'countInSPA': s.countInSPA ? 1 : 0,
      'code': s.code,
      'key': s.key,
      'createdAt': s.createdAt,
      'color': s.color
    };
  }

  /** 某课表科目，按 credit 降序（对应 SubjectDao.getSubjects）。 */
  async getSubjectsOfTimetable(timetableId: string, strict: boolean = false): Promise<EasTermSubject[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('subject');
    pred.equalTo('timetableId', timetableId);
    pred.orderByDesc('credit');
    return strict ? RdbHelper.readRows(await this.s().query(pred), RdbHelper.subjectMapper, true) : this.readSubjects(pred);
  }

  /** Credit statistics aggregate all saved timetables, with deduplication in the credit feature. */
  async getAllSubjects(): Promise<EasTermSubject[]> {
    return this.readSubjects(new relationalStore.RdbPredicates('subject').orderByDesc('createdAt'));
  }

  private async readSubjects(pred: relationalStore.RdbPredicates): Promise<EasTermSubject[]> {
    const rs: relationalStore.ResultSet | null = await this.qry(pred);
    return RdbHelper.readRows(rs, RdbHelper.subjectMapper);
  }

  /** 指定科目 id 的 (id,color) 投影（对应 SubjectDao.getSubjectColorsWithId）。 */
  async getSubjectColors(ids: string[]): Promise<EasSubjectColor[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('subject');
    pred.in('id', ids);
    const rs: relationalStore.ResultSet | null = await this.qry(pred, ['id', 'color']);
    return RdbHelper.readRows(rs, (col: (name: string) => ValueGetter) => {
      const c: EasSubjectColor = new EasSubjectColor();
      c.id = col('id').str();
      c.color = col('color').num();
      return c;
    });
  }

  /** Save the subject color; propagate failures so the editor cannot report a false success. */
  async saveCourseColor(id: string, timetableId: string, color: number): Promise<void> {
    if (id.length === 0 || timetableId.length === 0) {
      throw new Error('Missing course identity');
    }
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      await this.recordHistory(tx, timetableId, '课程改色前', {
        changed: (before: TimetableSnapshot) => before.subjects.some((s: EasTermSubject) => s.id === id && s.color !== color)
      });
      const changed = await tx.update({ 'color': color },
        new relationalStore.RdbPredicates('subject').equalTo('id', id).equalTo('timetableId', timetableId));
      if (changed !== 1) throw new Error('Course no longer exists');
    });
  }

  /** 整张课表一次提交。若确认期间课程被删除或改色，回滚整批。 */
  async recolorSubjects(timetableId: string, subjects: EasTermSubject[]): Promise<void> {
    if (!timetableId || subjects.length === 0) return;
    const colors = EasTermSubject.rearrange(subjects.map((s: EasTermSubject): number => s.color));
    await this.writeTransaction(async (transaction: relationalStore.Transaction) => {
      await this.recordHistory(transaction, timetableId, '批量改色前');
      for (let i = 0; i < subjects.length; i++) {
        const subject = subjects[i];
        const predicate = new relationalStore.RdbPredicates('subject').equalTo('timetableId', timetableId)
          .equalTo('id', subject.id).equalTo('color', subject.color);
        if (await transaction.update({ 'color': colors[i] }, predicate) !== 1) {
          throw new Error('Course changed during recoloring');
        }
      }
    });
  }

  async changeSubjectColor(id: string, color: number): Promise<void> {
    await this.upd({ 'color': color },
      new relationalStore.RdbPredicates('subject').equalTo('id', id));
  }

  // ------------------------------------------------------------------
  // events
  // ------------------------------------------------------------------

  /** Skill confirmation: compare and write inside one transaction; never resurrect a deleted course. */
  async commitSkillEvent(event: EasEventItem, before: string): Promise<void> {
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      const current = RdbHelper.firstRow(await transaction.query(
        new relationalStore.RdbPredicates('events').equalTo('id', event.id)), RdbHelper.eventMapper, true);
      if (current !== undefined && current.name === event.name && current.from === event.from &&
        current.to === event.to && current.place === event.place && current.type === event.type &&
        current.timetableId === event.timetableId && current.subjectId === event.subjectId) return;
      if (before.length > 0 && (current === undefined || JSON.stringify(current) !== before)) {
        throw new Error('课程已被修改或删除，请重新查询后操作');
      }
      if (before.length === 0 && current !== undefined) throw new Error('日程编号已存在');
      const table = await transaction.query(new relationalStore.RdbPredicates('timetable').equalTo('id', event.timetableId));
      try {
        if (event.timetableId.length > 0) {
          if (!table.goToFirstRow()) throw new Error('目标课表已删除');
          if (event.from < table.getLong(table.getColumnIndex('startTime'))) throw new Error('日期早于目标课表的开学日期');
        }
      }
      finally { table.close(); }
      if (event.type === EasEventType.CLASS) await this.recordHistory(transaction, event.timetableId, '课程修改前');
      await RdbHelper.upsertRow(transaction, 'events', RdbHelper.eventValues(event), 'id', event.id);
      await RdbHelper.coverEvent(transaction, event);
    });
  }

  async saveEvent(e: EasEventItem): Promise<void> {
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      if (e.type === EasEventType.CLASS) await this.recordHistory(transaction, e.timetableId, '添加课程前');
      await RdbHelper.upsertRow(transaction, 'events', RdbHelper.eventValues(e), 'id', e.id);
      await RdbHelper.coverEvent(transaction, e);
    });
  }

  /** 同一课表、同一开考时间、同门课。地点或结束时间变动不应生成第二场考试。 */
  static sameExamSitting(a: EasEventItem, b: EasEventItem): boolean {
    if (a.type !== EasEventType.EXAM || b.type !== EasEventType.EXAM || a.timetableId !== b.timetableId ||
      Math.abs(a.from - b.from) >= 60000) return false;
    if (a.subjectId && b.subjectId) return a.subjectId === b.subjectId;
    return normalizedCourseName(a.name.normalize('NFKC')) === normalizedCourseName(b.name.normalize('NFKC'));
  }

  /** OCR 预览和用户确认之间可能已同步教务，必须在同一事务内重新核对。 */
  async addRecognizedExam(exam: EasEventItem): Promise<void> {
    if (exam.type !== EasEventType.EXAM || exam.examSource || !exam.timetableId || !exam.name.trim() ||
      exam.name.length > 120 || exam.place.length > 120 || !Number.isSafeInteger(exam.from) ||
      !Number.isSafeInteger(exam.to) || exam.from >= exam.to || exam.to <= Date.now() ||
      LearningTaskRules.dayStart(exam.from) !== LearningTaskRules.dayStart(exam.to)) {
      throw new Error('请核对考试名称、日期和时间');
    }
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const table = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable')
        .equalTo('id', exam.timetableId)), RdbHelper.timetableMapper, true);
      if (!table || exam.from < table.startTime) throw new Error('请检查所选课表和日期');
      if (exam.subjectId) {
        const subject = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('subject')
          .equalTo('timetableId', exam.timetableId).equalTo('id', exam.subjectId)), RdbHelper.subjectMapper, true);
        if (!subject || subject.name.trim() !== exam.name.trim()) throw new Error('课程已变化，请重新选择');
      }
      const existing = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('events')
        .equalTo('timetableId', exam.timetableId).equalTo('type', EasEventType.EXAM)), RdbHelper.eventMapper, true);
      if (existing.some(event => RdbHelper.sameExamSitting(event, exam))) throw new Error('这场考试已在考试列表中');
      if (await tx.insert('events', RdbHelper.eventValues(exam)) < 0) throw new Error('考试保存失败');
      await RdbHelper.coverEvent(tx, exam);
    });
  }

  /** Publish a school exam query as one change, preserving identities on unambiguous reschedules. */
  async syncExamEvents(timetableId: string, source: string, exams: EasEventItem[], pendingKeys: string[],
    complete: boolean): Promise<void> {
    if (source.length === 0 || exams.some((exam: EasEventItem): boolean =>
      exam.type !== EasEventType.EXAM || exam.timetableId !== timetableId || !exam.examSource.startsWith(source))) {
      throw new Error('考试来源或目标课表无效');
    }
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const table = RdbHelper.firstRow(await tx.query(
        new relationalStore.RdbPredicates('timetable').equalTo('id', timetableId)), RdbHelper.timetableMapper, true);
      if (table === undefined) throw new Error('目标课表已删除');
      const saved = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('events')
        .equalTo('timetableId', timetableId).equalTo('type', EasEventType.EXAM)), RdbHelper.eventMapper, true);
      const available = new Map<string, EasEventItem>();
      const legacyKeys = new Map<string, string>();
      const local: EasEventItem[] = [];
      for (const event of saved) {
        if (event.examSource.startsWith(source)) available.set(event.id, event);
        if (event.examSource.length > 0) continue;
        local.push(event);
        // Older imports used the exam type as the teacher and the default import color.
        if (event.teacher.length === 0 || event.color !== 0xFFB24B63 || event.subjectId.length > 0 ||
          event.fromNumber !== 0 || event.lastNumber !== 0 || event.from < table.startTime) continue;
        legacyKeys.set(event.id, source + JSON.stringify([event.name.trim(), event.teacher]));
        available.set(event.id, event);
      }
      const pending = new Set<string>(pendingKeys);
      const seen = new Set<string>();
      const incoming = exams.filter((exam: EasEventItem): boolean => {
        const key: string = JSON.stringify([exam.examSource, exam.from]);
        if (seen.has(key)) return false;
        seen.add(key);
        return true;
      });
      // Match unchanged start times first so one moved sitting cannot take another sitting's ID.
      const matches = new Map<string, EasEventItem>();
      for (const exam of incoming) {
        const candidates = Array.from(available.values());
        const match = candidates.find((event: EasEventItem): boolean =>
          event.examSource === exam.examSource && event.from === exam.from) ??
          candidates.find((event: EasEventItem): boolean =>
            legacyKeys.get(event.id) === exam.examSource && event.from === exam.from);
        if (match === undefined) continue;
        matches.set(exam.id, match);
        available.delete(match.id);
      }
      let latest: EasEventItem | undefined = undefined;
      for (const exam of incoming) {
        let previous: EasEventItem | undefined = matches.get(exam.id);
        if (previous === undefined && !pending.has(exam.examSource)) {
          const moved = Array.from(available.values()).filter((event: EasEventItem): boolean =>
            (legacyKeys.get(event.id) ?? event.examSource) === exam.examSource);
          const unique = incoming.filter((item: EasEventItem): boolean =>
            item.examSource === exam.examSource && !matches.has(item.id)).length === 1;
          if (moved.length === 1 && unique) {
            previous = moved[0];
            available.delete(previous.id);
          }
        }
        if (previous === undefined && local.some((event: EasEventItem): boolean =>
          !legacyKeys.has(event.id) && RdbHelper.sameExamSitting(event, exam))) {
          continue;
        }
        if (previous === undefined) {
          if (await tx.insert('events', RdbHelper.eventValues(exam)) < 0) throw new Error('考试保存失败');
        } else if (previous.from !== exam.from || previous.to !== exam.to ||
          previous.place !== exam.place || previous.examSource !== exam.examSource) {
          const values: relationalStore.ValuesBucket = {
            fromTime: exam.from, toTime: exam.to, place: exam.place, examSource: exam.examSource
          };
          const pred = new relationalStore.RdbPredicates('events').equalTo('id', previous.id);
          if (await tx.update(values, pred) !== 1) throw new Error('考试更新失败');
        }
        if (latest === undefined || exam.to > latest.to) latest = exam;
      }
      if (complete) {
        const removed = Array.from(available.values()).filter((event: EasEventItem): boolean =>
          event.examSource.length > 0 && !pending.has(event.examSource)).map((event: EasEventItem): string => event.id);
        if (removed.length > 0 &&
          await tx.delete(new relationalStore.RdbPredicates('events').in('id', removed)) !== removed.length) {
          throw new Error('旧考试清理失败');
        }
      }
      if (latest !== undefined) await RdbHelper.coverEvent(tx, latest);
    });
  }

  /** Extend the term to the week of an event saved after it, so the week grid can still reach the event. */
  private static async coverEvent(transaction: relationalStore.Transaction, event: EasEventItem): Promise<void> {
    const table: relationalStore.ResultSet = await transaction.query(
      new relationalStore.RdbPredicates('timetable').equalTo('id', event.timetableId), ['endTime']);
    let endTime: number = -1;
    try {
      if (table.goToFirstRow()) endTime = table.getLong(table.getColumnIndex('endTime'));
    } finally { table.close(); }
    if (endTime >= 0 && event.to > endTime) {
      await transaction.update({ endTime: CourseDateSelection.weekEnd(event.to) },
        new relationalStore.RdbPredicates('timetable').equalTo('id', event.timetableId));
    }
  }

  /** Fields that a user edit or a school update can change on one occurrence. */
  private static occurrenceChanged(before: EasEventItem, current: EasEventItem): boolean {
    return current.type !== before.type || current.subjectId !== before.subjectId ||
      current.from !== before.from || current.to !== before.to || current.name !== before.name ||
      current.place !== before.place || current.teacher !== before.teacher || current.color !== before.color ||
      current.fromNumber !== before.fromNumber || current.lastNumber !== before.lastNumber;
  }

  /** Save all selected course occurrences together; failures leave no partial course behind. */
  async saveCourseOccurrences(subject: EasTermSubject, events: EasEventItem[], newSubject: boolean): Promise<void> {
    if (events.length === 0 || events.some((event: EasEventItem): boolean =>
      event.type !== EasEventType.CLASS || event.subjectId !== subject.id ||
      event.timetableId !== subject.timetableId || event.to <= event.from)) {
      throw new Error('Invalid course occurrences');
    }
    const transaction: relationalStore.Transaction = await this.s().createTransaction();
    try {
      const table: relationalStore.ResultSet = await transaction.query(
        new relationalStore.RdbPredicates('timetable').equalTo('id', subject.timetableId), ['startTime', 'endTime']);
      let currentEnd: number = 0;
      let currentStart: number = 0;
      try {
        if (!table.goToFirstRow()) throw new Error('Timetable no longer exists');
        currentStart = table.getLong(table.getColumnIndex('startTime'));
        currentEnd = table.getLong(table.getColumnIndex('endTime'));
      } finally { table.close(); }
      if (events.some((event: EasEventItem): boolean => event.from < EasTimetable.mondayMsOf(currentStart))) {
        throw new Error('Course predates timetable');
      }
      await this.recordHistory(transaction, subject.timetableId, '添加课程前');
      if (newSubject) await transaction.insert('subject', RdbHelper.subjectValues(subject));
      for (const event of events) {
        await transaction.insert('events', RdbHelper.eventValues(event));
      }
      const lastEnd: number = events.reduce((end: number, event: EasEventItem): number => Math.max(end, event.to), currentEnd);
      if (lastEnd > currentEnd) {
        const updated: number = await transaction.update({ 'endTime': CourseDateSelection.weekEnd(lastEnd) },
          new relationalStore.RdbPredicates('timetable').equalTo('id', subject.timetableId));
        if (updated !== 1) throw new Error('Timetable update failed');
      }
      await transaction.commit();
    } catch (error) {
      try { await transaction.rollback(); } catch (_) {}
      throw new Error('课程未保存，请重试');
    }
    ScheduleChangeSignal.notify();
  }

  /** Exam colors belong to individual events, never to their linked course. */
  async saveExamColor(id: string, timetableId: string, color: number): Promise<void> {
    if (id.length === 0 || timetableId.length === 0) {
      throw new Error('Missing exam identity');
    }
    const changed: number = await this.s().update({ 'color': color },
      new relationalStore.RdbPredicates('events').equalTo('id', id)
        .equalTo('timetableId', timetableId).equalTo('type', EasEventType.EXAM));
    if (changed !== 1) {
      throw new Error('Exam no longer exists');
    }
  }

  /** Atomic reschedule, cancellation and undo, guarded by the original occurrence snapshot. */
  async replaceCourseOccurrences(before: EasEventItem[], after: EasEventItem[], timetableId: string): Promise<void> {
    if (timetableId.length === 0 || (before.length === 0 && after.length === 0)) throw new Error('Missing course identity');
    const all: EasEventItem[] = before.concat(after);
    if (all.some((item: EasEventItem): boolean => item.type !== EasEventType.CLASS ||
      item.timetableId !== timetableId || item.id.length === 0)) throw new Error('Invalid course scope');
    if (new Set(before.map((item: EasEventItem): string => item.id)).size !== before.length ||
      new Set(after.map((item: EasEventItem): string => item.id)).size !== after.length) throw new Error('Duplicate occurrence');
    await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
      const tables: relationalStore.ResultSet = await transaction.query(
        new relationalStore.RdbPredicates('timetable').equalTo('id', timetableId), ['startTime', 'endTime']);
      let termStart: number = 0;
      let endTime: number = 0;
      try {
        if (!tables.goToFirstRow()) throw new Error('Timetable no longer exists');
        termStart = EasTimetable.mondayMsOf(tables.getLong(tables.getColumnIndex('startTime')));
        endTime = tables.getLong(tables.getColumnIndex('endTime'));
      } finally { tables.close(); }
      // Check the complete snapshot before any write, including undo. Reject concurrent edits.
      for (const item of before) {
        const rows: relationalStore.ResultSet = await transaction.query(
          new relationalStore.RdbPredicates('events').equalTo('id', item.id).equalTo('timetableId', timetableId));
        const current: EasEventItem | undefined = RdbHelper.firstRow(rows, RdbHelper.eventMapper);
        if (current === undefined || RdbHelper.occurrenceChanged(item, current)) {
          throw new Error('Course changed; refresh before editing');
        }
      }
      await this.recordHistory(transaction, timetableId, '课程修改前');
      for (const item of before) {
        if (!after.some((next: EasEventItem): boolean => next.id === item.id)) {
          await transaction.delete(new relationalStore.RdbPredicates('events')
            .equalTo('id', item.id).equalTo('timetableId', timetableId));
        }
      }
      for (const item of after) {
        if (item.to <= item.from) throw new Error('Invalid course time');
        // Week views start at the first teaching week, so an earlier occurrence would vanish.
        if (item.from < termStart && !before.some((previous: EasEventItem): boolean =>
          previous.id === item.id && previous.from === item.from)) throw new Error('Course predates timetable');
        const existing: boolean = before.some((previous: EasEventItem): boolean => previous.id === item.id);
        if (existing) {
          const values: relationalStore.ValuesBucket = RdbHelper.eventValues(item);
          if (await transaction.update(values, new relationalStore.RdbPredicates('events')
            .equalTo('id', item.id).equalTo('timetableId', timetableId)) !== 1) throw new Error('Course update failed');
        } else {
          const subjects: relationalStore.ResultSet = await transaction.query(
            new relationalStore.RdbPredicates('subject').equalTo('id', item.subjectId).equalTo('timetableId', timetableId), ['id']);
          try { if (!subjects.goToFirstRow()) throw new Error('Subject no longer exists'); } finally { subjects.close(); }
          const duplicates: relationalStore.ResultSet = await transaction.query(
            new relationalStore.RdbPredicates('events').equalTo('id', item.id), ['id']);
          try { if (duplicates.goToFirstRow()) throw new Error('Occurrence already exists'); } finally { duplicates.close(); }
          if (await transaction.insert('events', RdbHelper.eventValues(item)) < 0) throw new Error('Course restore failed');
        }
      }
      let lastEnd: number = endTime;
      for (const item of after) lastEnd = Math.max(lastEnd, item.to);
      if (lastEnd > endTime) await transaction.update({ endTime: CourseDateSelection.weekEnd(lastEnd) },
        new relationalStore.RdbPredicates('timetable').equalTo('id', timetableId));
    });
  }

  /** Edit in place: failed writes must not remove or recreate an existing event. */
  async updateEvent(e: EasEventItem): Promise<void> {
    try {
      await this.writeTransaction(async (transaction: relationalStore.Transaction): Promise<void> => {
        if (e.type === EasEventType.CLASS) await this.recordHistory(transaction, e.timetableId, '课程修改前');
        const count: number = await transaction.update(RdbHelper.eventValues(e),
          new relationalStore.RdbPredicates('events').equalTo('id', e.id));
        if (count !== 1) {
          throw new Error('Event no longer exists');
        }
        await RdbHelper.coverEvent(transaction, e);
      });
    } catch (e) {
      hilog.error(DOMAIN, TAG, 'update event failed %{public}s', String(e));
      throw new Error(String(e));
    }
  }

  private static eventValues(e: EasEventItem): relationalStore.ValuesBucket {
    return {
      'id': e.id,
      'type': e.type.toString(),
      'name': e.name,
      'place': e.place,
      'teacher': e.teacher,
      'subjectId': e.subjectId,
      'timetableId': e.timetableId,
      'fromTime': e.from,
      'toTime': e.to,
      'fromNumber': e.fromNumber,
      'lastNumber': e.lastNumber,
      'createdAt': e.createdAt,
      'color': e.type === EasEventType.EXAM ? e.color : 0,
      'examSource': e.type === EasEventType.EXAM ? (e.examSource ?? '') : '',
      'personalReminderMinutes': e.type === EasEventType.OTHER ? (e.personalReminderMinutes ?? -1) : -1
    };
  }

  /** 区间内事件（对应 getEventsDuringSync：from/to 四向包含）。 */
  async getEventsDuring(fromT: number, toT: number): Promise<EasEventItem[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('events');
    pred.greaterThanOrEqualTo('fromTime', fromT).lessThanOrEqualTo('fromTime', toT)
      .greaterThanOrEqualTo('toTime', fromT).lessThanOrEqualTo('toTime', toT);
    pred.orderByAsc('fromTime');
    return RdbHelper.readRows(await this.qry(pred), RdbHelper.eventMapper);
  }

  /** from >= fromT，升序取前 limit 条（对应 getEventsAfter）。 */
  async getEventsAfter(fromT: number, limit: number): Promise<EasEventItem[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('events');
    pred.greaterThanOrEqualTo('fromTime', fromT);
    pred.orderByAsc('fromTime');
    pred.limitAs(limit);
    return RdbHelper.readRows(await this.qry(pred), RdbHelper.eventMapper);
  }

  async getUpcomingExams(now: number): Promise<EasEventItem[]> {
    const predicate = new relationalStore.RdbPredicates('events').equalTo('type', EasEventType.EXAM)
      .greaterThan('toTime', now);
    return RdbHelper.readRows(await this.s().query(predicate), RdbHelper.eventMapper, true);
  }

  async getUpcomingPersonalReminders(now: number): Promise<EasEventItem[]> {
    const predicate = new relationalStore.RdbPredicates('events').equalTo('type', EasEventType.OTHER)
      .greaterThan('fromTime', now).orderByAsc('fromTime');
    return RdbHelper.readRows(await this.s().query(predicate), RdbHelper.eventMapper, true)
      .filter(event => event.id.startsWith('library-booking-notify-') || (event.personalReminderMinutes ?? -1) > 0);
  }

  /** 自习邀请和识别草稿只能新增私人日程。在写入时复查课表与时段，避免重复点击或并发改课。 */
  async addPersonalEvent(event: EasEventItem, studyCode: string = ''): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      await RdbHelper.insertPersonalEvent(tx, event, studyCode);
    });
  }

  private static async insertPersonalEvent(tx: relationalStore.Transaction, event: EasEventItem,
    studyCode: string, operation?: StudyOperation): Promise<void> {
    if (event.type !== EasEventType.OTHER || !event.timetableId || !event.name.trim() ||
      !Number.isSafeInteger(event.from) || !Number.isSafeInteger(event.to) || event.from >= event.to ||
      event.to <= Date.now()) throw new Error('请选择有效的日程时间');
    const table = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable')
      .equalTo('id', event.timetableId)), RdbHelper.timetableMapper, true);
    if (!table || event.from < table.startTime ||
      (studyCode && (studyCode !== table.code || event.from > table.endTime))) {
      throw new Error('请检查所选课表和日期');
    }
    const study = operation?.kind === 'create_study';
    const gap = study ? STUDY_BUFFER : 0;
    const predicate = new relationalStore.RdbPredicates('events').greaterThan('toTime', event.from - gap);
    if (operation) {
      // 小艺确认可能晚于预览。按原时段复核课表、独立事项和复习计划，不替用户换时间。
      if (operation.schedule?.termStart !== table.startTime || operation.schedule?.tableCode !== table.code ||
        event.id !== 'study-event-' + operation.id || event.subjectId || event.name.length > 120 || event.place.length > 120 ||
        event.from <= Date.now() || (study && event.to > table.endTime) ||
        LearningTaskRules.dayStart(event.from) !== LearningTaskRules.dayStart(event.to)) {
        throw new Error('课表或日程时间已变化，请重新发起');
      }
      predicate.in('timetableId', [table.id, '']);
    } else predicate.equalTo('timetableId', table.id);
    let rows = RdbHelper.readRows(await tx.query(predicate), RdbHelper.eventMapper, true);
    if (operation) {
      const tasks = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('learning_task')
        .equalTo('kind', LearningTaskKind.REVIEW).equalTo('completedAt', 0).greaterThan('dueAt', event.from - gap)),
        RdbHelper.learningTaskMapper, true);
      rows = StudyScheduleDraft.busy(rows, tasks, table.id);
    }
    const conflict = StudyScheduleDraft.conflict(rows, event, gap);
    if (conflict) throw new Error('与“' + conflict.name + '”' +
      (conflict.from < event.to && conflict.to > event.from ? '时间重叠' : '间隔不足 10 分钟'));
    if (await tx.insert('events', RdbHelper.eventValues(event)) < 0) throw new Error('添加日程失败');
    await RdbHelper.coverEvent(tx, event);
  }

  /** 某课表全部事件（对应 getEventsOfTimetableSync）。 */
  async getEventsOfTimetable(timetableId: string, strict: boolean = false): Promise<EasEventItem[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('events');
    pred.equalTo('timetableId', timetableId);
    pred.orderByAsc('fromTime');
    return RdbHelper.readRows(await (strict ? this.s().query(pred) : this.qry(pred)), RdbHelper.eventMapper, strict);
  }

  async getTimelineEvents(ids: string[], strict: boolean = false): Promise<EasEventItem[]> {
    if (!ids.length) return [];
    const pred = new relationalStore.RdbPredicates('events').in('timetableId', ids).orderByAsc('fromTime');
    return RdbHelper.readRows(await (strict ? this.s().query(pred) : this.qry(pred)), RdbHelper.eventMapper, strict);
  }

  async getTimelineSubjects(ids: string[]): Promise<EasTermSubject[]> {
    if (!ids.length) return [];
    return this.readSubjects(new relationalStore.RdbPredicates('subject').in('timetableId', ids));
  }

  async getClassesOfSubject(subjectId: string): Promise<EasEventItem[]> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('events');
    pred.equalTo('subjectId', subjectId);
    pred.orderByAsc('fromTime');
    return RdbHelper.readRows(await this.qry(pred), RdbHelper.eventMapper);
  }

  /** 删除某课表的课程类事件（对应 deleteCourseFromTimetable）。 */
  async deleteCourseFromTimetable(timetableId: string): Promise<void> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('events');
    pred.equalTo('timetableId', timetableId);
    pred.in('type', [EasEventType.CLASS.toString(), EasEventType.EXAM.toString()]);
    await this.del(pred);
  }

  /** 单条事件读取。 */
  async getEventById(id: string, strict: boolean = false): Promise<EasEventItem | undefined> {
    const pred: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('events');
    pred.equalTo('id', id);
    return RdbHelper.firstRow(await this.qry(pred), RdbHelper.eventMapper, strict);
  }

  /** 删除单条事件。 */
  async deleteEvent(id: string, expected?: EasEventItem): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const pred = new relationalStore.RdbPredicates('events').equalTo('id', id);
      const event = RdbHelper.firstRow(await tx.query(pred), RdbHelper.eventMapper, true);
      if (expected && (!event || expected.id !== id || expected.timetableId !== event.timetableId ||
        expected.type !== event.type || expected.name !== event.name || expected.place !== event.place ||
        expected.teacher !== event.teacher || expected.subjectId !== event.subjectId ||
        (expected.personalReminderMinutes ?? -1) !== (event.personalReminderMinutes ?? -1) ||
        expected.from !== event.from || expected.to !== event.to)) throw new Error('日程已变更，请刷新后重试');
      if (event?.type === EasEventType.CLASS) await this.recordHistory(tx, event.timetableId, '删除课次前');
      await tx.delete(pred);
    });
  }

  /** Remove only the occurrences represented by one timetable card, never its subject or exams. */
  async deleteClassOccurrences(ids: string[], timetableId: string): Promise<void> {
    if (ids.length === 0 || ids.some((id: string): boolean => id.length === 0) || timetableId.length === 0) {
      throw new Error('Missing class occurrence identity');
    }
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      await this.recordHistory(tx, timetableId, '删除课次前');
      const removed = await tx.delete(new relationalStore.RdbPredicates('events')
        .equalTo('timetableId', timetableId).equalTo('type', EasEventType.CLASS).in('id', ids));
      if (removed === 0) throw new Error('Class occurrence no longer exists');
    });
  }

  /** 删除某科目全部课程事件。 */
  async deleteEventsOfSubject(subjectId: string): Promise<void> {
    await this.del(new relationalStore.RdbPredicates('events').equalTo('subjectId', subjectId));
  }

  /** 原子删除一门课程及其课时；关联考试由考试管理独立维护。 */
  async deleteCourseWithClasses(subjectId: string, timetableId: string): Promise<void> {
    if (subjectId.length === 0 || timetableId.length === 0) {
      throw new Error('Missing course identity');
    }
    const transaction: relationalStore.Transaction = await this.s().createTransaction();
    try {
      await this.recordHistory(transaction, timetableId, '删除课程前');
      const removed: number = await transaction.delete(new relationalStore.RdbPredicates('subject')
        .equalTo('id', subjectId).equalTo('timetableId', timetableId));
      if (removed !== 1) {
        throw new Error('Course no longer exists');
      }
      await transaction.delete(new relationalStore.RdbPredicates('events')
        .equalTo('subjectId', subjectId).equalTo('timetableId', timetableId)
        .equalTo('type', EasEventType.CLASS));
      await transaction.commit();
      ScheduleChangeSignal.notify();
    } catch (e) {
      try {
        await transaction.rollback();
      } catch (rollbackError) {
        hilog.error(DOMAIN, TAG, 'rollback course delete failed %{public}s', String(rollbackError));
      }
      hilog.error(DOMAIN, TAG, 'delete course failed %{public}s', String(e));
      throw new Error(String(e));
    }
  }

  /** 删除科目。 */
  async deleteSubject(id: string): Promise<void> {
    await this.del(new relationalStore.RdbPredicates('subject').equalTo('id', id));
  }

  /** 删除某课表全部事件（对应 deleteEventsFromTimetablesSync 单表实现）。 */
  async deleteEventsOfTimetable(timetableId: string): Promise<void> {
    await this.del(new relationalStore.RdbPredicates('events').equalTo('timetableId', timetableId));
  }

  // ------------------------------------------------------------------
  // 私有：行 → 模型
  // ------------------------------------------------------------------

  async getHomeworkBoards(): Promise<HomeworkBoard[]> {
    const records: string[] = RdbHelper.readRows(await this.s().query(new relationalStore.RdbPredicates('homework_platform')),
      (col: (name: string) => ValueGetter): string => col('body').str(), true);
    const boards: HomeworkBoard[] = [];
    for (const record of records) {
      const board = HomeworkBoard.decode(record);
      if (board) boards.push(board);
    }
    return boards;
  }

  async storeHomeworkBoard(board: HomeworkBoard): Promise<void> {
    await this.storeHomeworkBoards([board]);
  }

  // 多个平台的收起或恢复作为一条 SQL 提交，避免部分成功或重复触发提醒和卡片刷新。
  async storeHomeworkBoards(boards: HomeworkBoard[]): Promise<void> {
    if (!boards.length) return;
    const values: string[] = [];
    for (const board of boards) values.push(board.platform, JSON.stringify(board));
    await this.s().executeSql('INSERT OR REPLACE INTO homework_platform (platform, body) VALUES ' +
      boards.map(() => '(?, ?)').join(', '), values);
    ScheduleChangeSignal.notify();
  }

  async removeHomeworkBoard(platform: string): Promise<void> {
    await this.del(new relationalStore.RdbPredicates('homework_platform').equalTo('platform', platform));
  }

  async getLearningTasks(includePlatforms: boolean = false): Promise<LearningTask[]> {
    const local = RdbHelper.readRows(await this.s().query(new relationalStore.RdbPredicates('learning_task')),
      RdbHelper.learningTaskMapper, true);
    if (!includePlatforms) return local;
    return local.concat(HomeworkBoard.tasks(await this.getHomeworkBoards()));
  }

  async getPendingLearningTasks(): Promise<LearningTask[]> {
    const predicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('learning_task')
      .equalTo('completedAt', 0).orderByAsc('rowid');
    const local = RdbHelper.readRows(await this.s().query(predicate), RdbHelper.learningTaskMapper, true);
    return local.concat(HomeworkBoard.tasks(await this.getHomeworkBoards()));
  }

  private static studyOperationMapper(col: (name: string) => ValueGetter): StudyOperation {
    return JSON.parse(col('body').str()) as StudyOperation;
  }

  async getStudyOperation(id: string, byRequestKey: boolean = false): Promise<StudyOperation | undefined> {
    const operation: StudyOperation | undefined = RdbHelper.firstRow(await this.s().query(
      new relationalStore.RdbPredicates('assistant_study_operation').equalTo(byRequestKey ? 'requestKey' : 'id', id)),
      RdbHelper.studyOperationMapper, true);
    if (operation !== undefined && studyOperationExpired(operation, Date.now())) operation.status = 'expired';
    return operation;
  }

  async prepareStudyOperation(operation: StudyOperation): Promise<StudyOperation> {
    let result: StudyOperation = operation;
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const previous: StudyOperation | undefined = RdbHelper.firstRow(await tx.query(
        new relationalStore.RdbPredicates('assistant_study_operation').equalTo('requestKey', operation.requestKey)),
        RdbHelper.studyOperationMapper, true);
      if (previous !== undefined) {
        if (previous.signature !== operation.signature) throw new Error('requestKey 已用于其他操作，请重新发起');
        result = previous;
        if (studyOperationExpired(result, Date.now())) result.status = 'expired';
        return;
      }
      // Model retries sometimes invent a new key. Reuse an identical unconfirmed draft instead of making another.
      const drafts: StudyOperation[] = RdbHelper.readRows(await tx.query(
        new relationalStore.RdbPredicates('assistant_study_operation')), RdbHelper.studyOperationMapper, true);
      const same: StudyOperation | undefined = drafts.find((item: StudyOperation): boolean =>
        item.status === 'pending' && !studyOperationExpired(item, Date.now()) && item.signature === operation.signature &&
        sameStudyOperationTarget(item, operation));
      if (same !== undefined) { result = same; return; }
      if (drafts.filter(item => item.status === 'pending' && !studyOperationExpired(item, Date.now())).length >= 64) {
        throw new Error('待确认操作过多，请先处理已有操作');
      }
      if (await tx.insert('assistant_study_operation', { id: operation.id, requestKey: operation.requestKey,
        body: JSON.stringify(operation) }) < 0) throw new Error('无法保存操作草稿');
    });
    return result;
  }

  /** Course, subject and receipt share the transaction; never overwrite an edited or deleted course. */
  private async commitStudyCourse(tx: relationalStore.Transaction, operation: StudyOperation): Promise<void> {
    const subject: EasTermSubject = operation.course.subject;
    const event: EasEventItem = operation.course.event;
    const table: EasTimetable | undefined = RdbHelper.firstRow(await tx.query(
      new relationalStore.RdbPredicates('timetable').equalTo('id', event.timetableId)), RdbHelper.timetableMapper, true);
    if (table === undefined) throw new Error('课表已被删除，请重新选择课表');
    const message: string = studyCourseValidation(operation.course, table);
    if (message.length > 0) throw new Error(message);
    const events: EasEventItem[] = RdbHelper.readRows(await tx.query(
      new relationalStore.RdbPredicates('events').equalTo('timetableId', table.id)), RdbHelper.eventMapper, true);
    if (events.some(item => sameStudyCourse(item, event))) throw new Error('相同课程安排已存在，请查看课表');
    const subjects: EasTermSubject[] = RdbHelper.readRows(await tx.query(
      new relationalStore.RdbPredicates('subject').equalTo('timetableId', table.id)), RdbHelper.subjectMapper, true);
    await this.recordHistory(tx, table.id, '添加课程前');
    if (operation.course.newSubject) {
      if (subjects.some(item => normalizedCourseName(item.name) === normalizedCourseName(subject.name))) {
        throw new Error('已存在同名课程，请重新发起以关联最新课程');
      }
      if (await tx.insert('subject', RdbHelper.subjectValues(subject)) < 0) throw new Error('课程保存失败');
    } else {
      const current: EasTermSubject | undefined = subjects.find(item => item.id === subject.id);
      if (current === undefined || current.name !== subject.name || current.code !== subject.code) {
        throw new Error('关联课程已被修改或删除，请重新发起');
      }
    }
    if (await tx.insert('events', RdbHelper.eventValues(event)) < 0) throw new Error('课程安排保存失败');
    if (event.to > table.endTime && await tx.update({ endTime: CourseDateSelection.weekEnd(event.to) },
      new relationalStore.RdbPredicates('timetable').equalTo('id', table.id)) !== 1) {
      throw new Error('课表教学周更新失败');
    }
  }

  /** Business writes and operation receipt commit together; a retry cannot duplicate a confirmed operation. */
  async finishStudyOperation(id: string, confirm: boolean): Promise<StudyOperation> {
    let result: StudyOperation | undefined = undefined;
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const predicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('assistant_study_operation').equalTo('id', id);
      const operation: StudyOperation | undefined = RdbHelper.firstRow(await tx.query(predicate), RdbHelper.studyOperationMapper, true);
      if (operation === undefined) throw new Error('操作不存在或已清理');
      result = operation;
      if (operation.status !== 'pending') return;
      if (studyOperationExpired(operation, Date.now())) throw new Error('操作已过期，请重新发起');
      if (confirm && operation.kind === 'create_course') {
        await this.commitStudyCourse(tx, operation);
        operation.status = 'saved';
      } else if (confirm && (operation.kind === 'create_schedule' || operation.kind === 'create_study')) {
        if (!operation.schedule) throw new Error('日程草稿缺失，请重新发起');
        await RdbHelper.insertPersonalEvent(tx, operation.schedule.event, '', operation);
        operation.status = 'saved';
      } else if (confirm) {
        const task: LearningTask = LearningTaskRules.copy(operation.task);
        if (task.kind !== LearningTaskKind.HOMEWORK) throw new Error('此操作仅支持课程作业');
        const message: string = operation.kind === 'create' ? LearningTaskRules.validation(task) : LearningTaskRules.storedValidation(task);
        if (message.length > 0) throw new Error(message);
        const taskPredicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('learning_task').equalTo('id', task.id);
        const previous: LearningTask | undefined = RdbHelper.firstRow(await tx.query(taskPredicate), RdbHelper.learningTaskMapper, true);
        if (operation.kind === 'create') {
          if (previous !== undefined) throw new Error('作业标识已存在，请重新查询');
          const table: EasTimetable | undefined = RdbHelper.firstRow(await tx.query(
            new relationalStore.RdbPredicates('timetable').equalTo('id', task.timetableId)), RdbHelper.timetableMapper, true);
          const subject: EasTermSubject | undefined = RdbHelper.firstRow(await tx.query(
            new relationalStore.RdbPredicates('subject').equalTo('id', task.subjectId).equalTo('timetableId', task.timetableId)),
            RdbHelper.subjectMapper, true);
          if (table === undefined || subject === undefined || subject.name !== task.courseName || subject.code !== task.courseCode) {
            throw new Error('关联课程已变化，请重新查询后添加');
          }
          if (task.dueAt > 0 && LearningTaskRules.deadline(task) < Date.now()) throw new Error('截止时间已过，请重新发起');
          if (task.remindAt > 0 && task.remindAt <= Date.now()) throw new Error('提醒时间已过，请重新发起');
          // Prevent an identical homework already saved manually or through another confirmation.
          const tasks: LearningTask[] = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('learning_task')
            .equalTo('timetableId', task.timetableId).equalTo('subjectId', task.subjectId)), RdbHelper.learningTaskMapper, true);
          if (tasks.some(item => item.kind === task.kind && item.title === task.title && item.note === task.note &&
            item.dueAt === task.dueAt && item.allDay === task.allDay && item.remindAt === task.remindAt)) {
            throw new Error('相同作业已存在，请查询已有作业');
          }
          task.updatedAt = Date.now();
          if (await tx.insert('learning_task', RdbHelper.learningTaskValues(task)) < 0) throw new Error('作业保存失败');
        } else if (operation.kind === 'complete') {
          if (previous === undefined || previous.updatedAt !== task.updatedAt || previous.completedAt > 0) {
            throw new Error('作业已被修改、完成或删除，请重新查询');
          }
          task.completedAt = Date.now();
          task.notifiedAt = previous.notifiedAt;
          task.updatedAt = Math.max(Date.now(), previous.updatedAt + 1);
          if (await tx.update(RdbHelper.learningTaskValues(task), taskPredicate) !== 1) throw new Error('作业状态保存失败');
        } else throw new Error('不支持此操作');
        operation.task = task;
        operation.status = 'saved';
      } else operation.status = 'cancelled';
      if (await tx.update({ body: JSON.stringify(operation) }, predicate) !== 1) throw new Error('操作状态保存失败');
    });
    if (result === undefined) throw new Error('操作未完成');
    return result;
  }

  async getLearningContext(): Promise<LearningContext> {
    const tx: relationalStore.Transaction = await this.s().createTransaction();
    try {
      const context: LearningContext = new LearningContext();
      context.timetables = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('timetable')),
        RdbHelper.timetableMapper, true);
      context.subjects = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('subject')),
        RdbHelper.subjectMapper, true);
      context.events = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('events')),
        RdbHelper.eventMapper, true);
      await tx.commit();
      return context;
    } catch (error) { await tx.rollback(); throw error as Error; }
  }

  /** Preserve completion and notification state when saving an editor opened before a reminder fired. */
  async saveLearningTask(task: LearningTask, isNew: boolean): Promise<void> {
    const message: string = LearningTaskRules.validation(task);
    if (message.length > 0) throw new Error(message);
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const predicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('learning_task').equalTo('id', task.id);
      const previous: LearningTask | undefined = RdbHelper.firstRow(await tx.query(predicate), RdbHelper.learningTaskMapper, true);
      if (isNew ? previous !== undefined : previous === undefined) throw new Error('待办不存在或已被删除，请重新打开');
      if (previous !== undefined && previous.updatedAt !== task.updatedAt) throw new Error('待办已变化，请重新打开后编辑');
      const next: LearningTask = LearningTaskRules.copy(task);
      // Recheck associations in the write transaction: a picker snapshot can outlive a course/exam.
      if (next.kind !== LearningTaskKind.OTHER &&
        (isNew || previous?.kind !== next.kind || previous?.timetableId !== next.timetableId ||
        (next.kind === LearningTaskKind.HOMEWORK ? previous?.subjectId !== next.subjectId : previous?.examId !== next.examId))) {
        const timetable: EasTimetable | undefined = RdbHelper.firstRow(await tx.query(
          new relationalStore.RdbPredicates('timetable').equalTo('id', next.timetableId)), RdbHelper.timetableMapper, true);
        if (timetable === undefined) throw new Error('课表已变化，请重新选择');
        if (next.kind === LearningTaskKind.HOMEWORK) {
          const subject: EasTermSubject | undefined = RdbHelper.firstRow(await tx.query(
            new relationalStore.RdbPredicates('subject').equalTo('id', next.subjectId)
              .equalTo('timetableId', next.timetableId)), RdbHelper.subjectMapper, true);
          if (subject === undefined) throw new Error('课程已变化，请重新选择');
          next.courseName = subject.name; next.courseCode = subject.code;
        } else {
          const exam: EasEventItem | undefined = RdbHelper.firstRow(await tx.query(
            new relationalStore.RdbPredicates('events').equalTo('id', next.examId)
              .equalTo('timetableId', next.timetableId).equalTo('type', EasEventType.EXAM)), RdbHelper.eventMapper, true);
          if (exam === undefined) throw new Error('考试已变化，请重新选择');
          next.examName = exam.name; next.examAt = exam.from;
        }
      }
      next.title = next.title.trim();
      next.note = next.note.trim();
      next.completedAt = previous?.completedAt ?? 0;
      next.notifiedAt = previous !== undefined && previous.remindAt === task.remindAt ? previous.notifiedAt : 0;
      next.updatedAt = Math.max(Date.now(), (previous?.updatedAt ?? 0) + 1);
      if (isNew) {
        if (await tx.insert('learning_task', RdbHelper.learningTaskValues(next)) < 0) throw new Error('待办保存失败');
      } else if (await tx.update(RdbHelper.learningTaskValues(next), predicate) !== 1) throw new Error('待办保存失败');
    });
  }

  async saveExamReviewPlan(preview: ExamReviewPlan, remind: boolean): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const table = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('timetable')
        .equalTo('id', preview.timetableId)), RdbHelper.timetableMapper, true);
      if (!table) throw new Error('课表已变化，请重新安排');
      const events = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('events')
        .equalTo('timetableId', table.id)), RdbHelper.eventMapper, true);
      const exam = events.find(item => item.id === preview.examId && item.type === EasEventType.EXAM);
      if (!exam) throw new Error('考试已变化，请重新安排');
      const tasks = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('learning_task')
        .equalTo('timetableId', table.id).equalTo('kind', LearningTaskKind.REVIEW)), RdbHelper.learningTaskMapper, true);
      const fresh = ExamReviewPlan.build(table, exam, events, tasks, Date.now(), preview.days, preview.count, preview.minutes);
      const rows = fresh.confirm(preview, remind);
      for (const task of rows) {
        if (LearningTaskRules.validation(task) || task.dueAt - task.reviewMinutes * 60000 <= Date.now() ||
          await tx.insert('learning_task', RdbHelper.learningTaskValues(task)) < 0) throw new Error('复习计划未保存，请重试');
      }
    });
  }

  async setLearningTaskCompleted(id: string, completed: boolean): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const predicate: relationalStore.RdbPredicates = new relationalStore.RdbPredicates('learning_task').equalTo('id', id);
      const task: LearningTask | undefined = RdbHelper.firstRow(await tx.query(predicate), RdbHelper.learningTaskMapper, true);
      if (task === undefined) throw new Error('待办不存在或已被删除');
      if (await tx.update({ completedAt: completed ? Date.now() : 0,
        updatedAt: Math.max(Date.now(), task.updatedAt + 1) }, predicate) !== 1) throw new Error('待办保存失败');
    });
  }

  async deleteLearningTask(id: string): Promise<void> {
    if (await this.s().delete(new relationalStore.RdbPredicates('learning_task').equalTo('id', id)) !== 1) {
      throw new Error('待办不存在或已被删除');
    }
    ScheduleChangeSignal.notify();
  }

  async markLearningTaskNotified(id: string, remindAt: number): Promise<void> {
    await this.s().update({ notifiedAt: remindAt }, new relationalStore.RdbPredicates('learning_task')
      .equalTo('id', id).equalTo('remindAt', remindAt).equalTo('completedAt', 0));
  }

  async shiftLearningTasksForExam(examId: string, expectedFrom: number): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      const exam: EasEventItem | undefined = RdbHelper.firstRow(await tx.query(new relationalStore.RdbPredicates('events')
        .equalTo('id', examId).equalTo('type', EasEventType.EXAM)), RdbHelper.eventMapper, true);
      if (exam === undefined || exam.from !== expectedFrom) throw new Error('考试已变化，请重新打开');
      const tasks: LearningTask[] = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('learning_task')
        .equalTo('examId', examId).equalTo('timetableId', exam.timetableId).equalTo('completedAt', 0)), RdbHelper.learningTaskMapper, true);
      for (const task of tasks) {
        if (task.examAt === 0 || task.examAt === exam.from) continue;
        const next: LearningTask = LearningTaskRules.shifted(task, exam);
        if (LearningTaskRules.validation(next).length > 0) throw new Error('调整后的日期无效，请逐项编辑');
        next.updatedAt = Math.max(Date.now(), task.updatedAt + 1);
        if (await tx.update(RdbHelper.learningTaskValues(next), new relationalStore.RdbPredicates('learning_task')
          .equalTo('id', task.id)) !== 1) throw new Error('复习任务已变化，请刷新后重试');
      }
    });
  }

  private static learningTaskValues(task: LearningTask): relationalStore.ValuesBucket {
    return {
      id: task.id, kind: task.kind, title: task.title, note: task.note,
      timetableId: task.timetableId, subjectId: task.subjectId, courseName: task.courseName, courseCode: task.courseCode,
      examId: task.examId, examName: task.examName, examAt: task.examAt, dueAt: task.dueAt,
      reviewMinutes: task.reviewMinutes ?? 0,
      allDay: task.allDay ? 1 : 0, completedAt: task.completedAt, remindAt: task.remindAt,
      notifiedAt: task.notifiedAt, showInToday: task.showInToday === false ? 0 : 1,
      createdAt: task.createdAt, updatedAt: task.updatedAt
    };
  }

  private static learningTaskMapper(col: (name: string) => ValueGetter): LearningTask {
    const task: LearningTask = new LearningTask();
    task.id = col('id').str();
    task.kind = col('kind').str() as LearningTaskKind;
    task.title = col('title').str();
    task.note = col('note').str();
    task.timetableId = col('timetableId').str();
    task.subjectId = col('subjectId').str();
    task.courseName = col('courseName').str();
    task.courseCode = col('courseCode').str();
    task.examId = col('examId').str();
    task.examName = col('examName').str();
    task.examAt = col('examAt').num();
    task.reviewMinutes = col('reviewMinutes').num();
    task.dueAt = col('dueAt').num();
    task.allDay = col('allDay').num() !== 0;
    task.completedAt = col('completedAt').num();
    task.remindAt = col('remindAt').num();
    task.notifiedAt = col('notifiedAt').num();
    task.showInToday = col('showInToday').num() !== 0;
    task.createdAt = col('createdAt').num();
    task.updatedAt = col('updatedAt').num();
    if (LearningTaskRules.storedValidation(task).length > 0) throw new Error('Invalid learning task');
    return task;
  }

  /** A single database snapshot: read failures must never become an apparently empty backup. */
  async createBackupSnapshot(tasks?: LearningTask[]): Promise<TimetableBackup[]> {
    const tx = await this.s().createTransaction();
    try {
      const tables = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('timetable')
        .orderByDesc('startTime')), RdbHelper.timetableMapper, true);
      const result: TimetableBackup[] = [];
      for (const table of tables) {
        const item = new TimetableBackup();
        item.timetable = table;
        item.subjects = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('subject')
          .equalTo('timetableId', table.id)), RdbHelper.subjectMapper, true);
        item.events = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('events')
          .equalTo('timetableId', table.id)), RdbHelper.eventMapper, true);
        item.importBase = RdbHelper.readRows(await tx.query(new relationalStore.RdbPredicates('import_base')
          .equalTo('timetableId', table.id)), RdbHelper.importBaseMapper, true);
        result.push(item);
      }
      const taskRows: LearningTask[] = tasks === undefined ? [] : RdbHelper.readRows(await tx.query(
        new relationalStore.RdbPredicates('learning_task')), RdbHelper.learningTaskMapper, true);
      await tx.commit();
      if (tasks !== undefined) tasks.push(...taskRows);
      return result;
    } catch (error) {
      await tx.rollback();
      throw error as Error;
    }
  }

  /** New IDs only. The receipt distinguishes committed restores from interrupted settings writes. */
  async restoreBackup(items: TimetableBackup[], receipt: string, applySettings: () => Promise<void>,
    tasks: LearningTask[] = []): Promise<void> {
    await this.writeTransaction(async (tx: relationalStore.Transaction): Promise<void> => {
      for (const item of items) {
        if (await tx.insert('timetable', RdbHelper.timetableValues(item.timetable)) < 0) throw new Error('Restore failed');
        await RdbHelper.bindOwner(tx, item.timetable, await this.historyOwner?.(item.timetable.code) ?? '');
        for (const subject of item.subjects) {
          if (await tx.insert('subject', RdbHelper.subjectValues(subject)) < 0) throw new Error('Restore failed');
        }
        for (const event of item.events) {
          if (await tx.insert('events', RdbHelper.eventValues(event)) < 0) throw new Error('Restore failed');
        }
        await RdbHelper.replaceImportBase(tx, item.timetable.id, item.importBase);
      }
      for (const task of tasks) {
        if (LearningTaskRules.storedValidation(task).length > 0 ||
          await tx.insert('learning_task', RdbHelper.learningTaskValues(task)) < 0) throw new Error('Restore failed');
      }
      if (await tx.insert('backup_restore_receipt', { 'id': receipt }) < 0) throw new Error('Restore failed');
      await applySettings();
    });
  }

  async hasBackupReceipt(id: string): Promise<boolean> {
    const rows = RdbHelper.readRows(await this.s().query(new relationalStore.RdbPredicates('backup_restore_receipt')
      .equalTo('id', id)), (col: (name: string) => ValueGetter): string => col('id').str(), true);
    return rows.length === 1;
  }

  private static timetableMapper(col: (name: string) => ValueGetter): EasTimetable {
    const t: EasTimetable = new EasTimetable();
    t.id = col('id').str();
    t.name = col('name').str();
    t.code = col('code').str();
    t.timelineCampus = col('timelineCampus').str();
    t.startTime = col('startTime').num();
    t.endTime = col('endTime').num();
    t.createdAt = col('createdAt').num();
    t.scheduleStructure = EasTimetable.decodeStructure(col('scheduleStructure').str());
    return t;
  }

  private static subjectMapper(col: (name: string) => ValueGetter): EasTermSubject {
    const s: EasTermSubject = new EasTermSubject();
    s.id = col('id').str();
    s.timetableId = col('timetableId').str();
    s.name = col('name').str();
    s.type = RdbHelper.subjectTypeOf(col('type').str());
    s.field = col('field').str();
    s.credit = col('credit').numD();
    s.school = col('school').str();
    s.countInSPA = col('countInSPA').num() !== 0;
    s.code = col('code').str();
    s.key = col('key').str();
    s.createdAt = col('createdAt').num();
    s.color = col('color').num();
    return s;
  }

  private static eventMapper(col: (name: string) => ValueGetter): EasEventItem {
    const e: EasEventItem = new EasEventItem();
    e.id = col('id').str();
    e.type = RdbHelper.eventTypeOf(col('type').str());
    e.name = col('name').str();
    e.place = col('place').str();
    if (e.type === EasEventType.CLASS) {
      // Also clean placeholders in courses imported by earlier app versions.
      e.place = normalizeHtmlSpaces(e.place);
    }
    e.teacher = col('teacher').str();
    e.subjectId = col('subjectId').str();
    e.timetableId = col('timetableId').str();
    e.from = col('fromTime').num();
    e.to = col('toTime').num();
    e.fromNumber = col('fromNumber').num();
    e.lastNumber = col('lastNumber').num();
    e.createdAt = col('createdAt').num();
    e.color = col('color').num();
    e.examSource = col('examSource').str();
    if (e.type === EasEventType.OTHER) {
      const lead = col('personalReminderMinutes').num();
      if (lead > 0) e.personalReminderMinutes = lead;
    }
    return e;
  }

  private static eventTypeOf(s: string): EasEventType {
    if (s === 'EXAM') {
      return EasEventType.EXAM;
    }
    if (s === 'OTHER') {
      return EasEventType.OTHER;
    }
    if (s === 'TAG') {
      return EasEventType.TAG;
    }
    return EasEventType.CLASS;
  }

  private static subjectTypeOf(s: string): EasSubjectType {
    if (s === 'COM_B') {
      return EasSubjectType.COM_B;
    }
    if (s === 'OPT_A') {
      return EasSubjectType.OPT_A;
    }
    if (s === 'OPT_B') {
      return EasSubjectType.OPT_B;
    }
    if (s === 'MOOC') {
      return EasSubjectType.MOOC;
    }
    if (s === 'TAG') {
      return EasSubjectType.TAG;
    }
    return EasSubjectType.COM_A;
  }

  private static readRows<T>(rs: relationalStore.ResultSet | null,
    mapper: (col: (name: string) => ValueGetter) => T, strict: boolean = false): T[] {
    const out: T[] = [];
    if (rs === null || rs === undefined) {
      if (strict) throw new Error('Database read failed');
      return out;
    }
    try {
      while (rs.goToNextRow()) {
        const col = (name: string): ValueGetter => {
          return new ValueGetter(rs, name, strict);
        };
        out.push(mapper(col));
      }
    } catch (e) {
      if (strict) throw new Error('Database row read failed');
    } finally {
      try {
        rs.close();
      } catch (e) {
        if (strict) throw new Error('Database close failed');
      }
    }
    return out;
  }

  private static firstRow<T>(rs: relationalStore.ResultSet | null,
    mapper: (col: (name: string) => ValueGetter) => T, strict: boolean = false): T | undefined {
    if (rs === null || rs === undefined) {
      if (strict) throw new Error('Database read failed');
      return undefined;
    }
    try {
      if (rs.goToNextRow()) {
        const col = (name: string): ValueGetter => {
          return new ValueGetter(rs, name, strict);
        };
        return mapper(col);
      }
      return undefined;
    } catch (e) {
      if (strict) throw new Error('Database row read failed');
      return undefined;
    } finally {
      try {
        rs.close();
      } catch (e) {
        if (strict) throw new Error('Database close failed');
      }
    }
  }
}

/** ResultSet 单元格安全读取器。 */
class ValueGetter {
  private rs: relationalStore.ResultSet;
  private name: string;
  private strict: boolean;

  constructor(rs: relationalStore.ResultSet, name: string, strict: boolean = false) {
    this.rs = rs;
    this.name = name;
    this.strict = strict;
  }

  str(): string {
    try {
      const idx: number = this.rs.getColumnIndex(this.name);
      const v = this.rs.getString(idx);
      return v === undefined || v === null ? '' : v;
    } catch (e) {
      if (this.strict) throw new Error('Database column read failed');
      return '';
    }
  }

  num(): number {
    try {
      const idx: number = this.rs.getColumnIndex(this.name);
      const v = this.rs.getLong(idx);
      return v === undefined || v === null ? 0 : Number(v);
    } catch (e) {
      if (this.strict) throw new Error('Database column read failed');
      return 0;
    }
  }

  /** 小数（REAL 列用 getDouble）。 */
  numD(): number {
    try {
      const idx: number = this.rs.getColumnIndex(this.name);
      const v = this.rs.getDouble(idx);
      return v === undefined || v === null ? 0 : Number(v);
    } catch (e) {
      if (this.strict) throw new Error('Database column read failed');
      return 0;
    }
  }
}

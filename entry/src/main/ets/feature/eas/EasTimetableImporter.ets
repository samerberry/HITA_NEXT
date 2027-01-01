/** Imports a legacy EAS timetable into the local timetable database. */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { RdbHelper, TermMove } from '../../common/db/RdbHelper';
import {
  EasEventItem,
  EasEventType,
  EasImportBaseEntry,
  EasSubjectType,
  EasTermSubject,
  EasTimePeriodInDay,
  EasTimetable,
  WEIHAI_PHYSICS_FIELD,
  newId
} from '../../common/model/timetable/TimetableModels';
import { EasCampus, EasSession } from './EasSession';
import { BenbuGcourseBridgeNeededError, BenbuGraduateData, isBenbuGraduate } from './data/BenbuGraduateData';
import { DemoAccount } from './demo/DemoAccount';
import { DemoTimetableData } from './demo/DemoTimetableData';
import { EasSessionStore } from './EasSessionStore';
import { EasDataProvider, LegacyCatalogFetch } from './EasDataProvider';
import { isWeihaiGraduate } from './data/WeihaiGraduateTimetable';
import { BenbuExperimentParser } from './data/BenbuExperimentParser';
import { ShenzhenSelectionPreview } from './data/ShenzhenSelectionPreview';
import { EasCourseItem, EasTermItem } from './model/EasModels';
import { EasApiClient } from './EasApiClient';
import { EasUserMessages } from './EasUserMessages';
import { EasLegacyCourseCatalogParser, LegacyCourseAttributes } from './data/EasLegacyCourseCatalogParser';
import { TimetableChangeGroup, TimetableConflict, TimetableMergePlan, TimetableUpdateDiff } from '../timetable/data/TimetableUpdateDiff';
import { TimetableUpdateStore } from '../timetable/data/TimetableUpdateStore';
import { TimetableHistoryAccount } from '../timetable/data/TimetableHistoryAccount';

const DOMAIN: number = 0x0000;
const TAG: string = 'HitaEasImport';

/** 一次导入将要写入的完整内容；写库前即可用于比较。 */
export class EasImportPlan {
  owner: string = '';
  timetable: EasTimetable = new EasTimetable();
  subjects: EasTermSubject[] = [];
  events: EasEventItem[] = [];
  replaceCourses: boolean = false;
}

/** 教务端相对上次导入的变化，以及合并到本地课表的改动，等待用户确认。 */
export class EasTimetableUpdate {
  timetable: EasTimetable = new EasTimetable();
  plan: EasImportPlan = new EasImportPlan();
  merge: TimetableMergePlan = new TimetableMergePlan();
  /** 新增课程用到、本地还没有的科目。 */
  newSubjects: EasTermSubject[] = [];
  changes: TimetableChangeGroup[] = [];
  conflicts: TimetableConflict[] = [];
  reviewReason: string = '';
  fingerprint: string = '';

  /** 调课含有删除旧时段的操作，也由用户确认。 */
  canAutoApply(): boolean {
    return this.changes.length > 0 && !this.conflicts.length && !this.merge.deletes.length &&
      !this.reviewReason && !!this.plan.owner && !this.timetable.code.startsWith('DEMO:');
  }
}

/** 重新导入时要问用户的两件事；不传时按"保留用户修改、不整体重建"处理。 */
export interface EasReimportConfirm {
  /** 返回同意采用教务值的字段组，其余保留本地值。 */
  updateEdited: (conflicts: TimetableConflict[]) => Promise<string[]>;
  /** 分不清用户改过哪些课时，按教务课表重建全部课程吗？ */
  replaceAll: (reason: string) => Promise<boolean>;
}

enum EasReimportOutcome {
  /** 本地还没有课程，按首次导入直接写入。 */
  FRESH = 'FRESH',
  MERGED = 'MERGED',
  EDITS_UPDATED = 'EDITS_UPDATED',
  REPLACED = 'REPLACED',
  CANCELLED = 'CANCELLED',
  NEEDS_CONFIRM = 'NEEDS_CONFIRM'
}

export class EasImportResult {
  success: boolean = false;
  /** 用户在确认框里取消了整体重建，不算失败。 */
  cancelled: boolean = false;
  /** 本部研究生 gcourse 遇到 VPN 浏览器校验时置为 true，由导入页自动展开网页直采通道。 */
  needsWebBridge: boolean = false;
  message: string = '';
  timetable: EasTimetable | undefined = undefined;
  term: EasTermItem | undefined = undefined;
  courseCount: number = 0;
  eventCount: number = 0;
}

export class EasTermStartResult {
  startTime: number = 0;
  fromSaved: boolean = false;
}

export class EasTimetableImporter {
  /**
   * 导入当前学期。传入参数时复用同一条链路导入指定学期，并使用页面编辑后的
   * 开学日期和节次结构。这让“导入课表”页面和首页快捷导入共享完全相同的
   * 会话、解析与本地写库逻辑。
   */
  static async importCurrent(context: common.Context, selectedTerm?: EasTermItem,
    startTimeMs?: number, scheduleOverride?: EasTimePeriodInDay[], studentType?: string,
    confirm?: EasReimportConfirm, targetTimetableId?: string, interactive: boolean = true): Promise<EasImportResult> {
    const result: EasImportResult = new EasImportResult();
    try {
      await EasSessionStore.getInstance().init(context);
      const rdb: RdbHelper = RdbHelper.getInstance();
      await rdb.init(context);
      const session: EasSession | undefined = await EasSessionStore.getInstance().loadPreferred();
      if (session === undefined) {
        result.message = '请先登录统一身份认证';
        return result;
      }
      if (studentType !== undefined && studentType.length > 0) {
        session.setStudentType(studentType);
      }
      const provider: EasDataProvider = new EasDataProvider(new EasApiClient(interactive));
      hilog.info(DOMAIN, TAG, 'loading terms campus=%{public}s', session.campus.toString());
      const terms: EasTermItem[] = await provider.getAllTerms(session);
      if (terms.length === 0) {
        result.message = '未找到可导入的学期';
        return result;
      }
      let term: EasTermItem = terms[0];
      if (selectedTerm !== undefined) {
        let found: boolean = false;
        for (let i: number = 0; i < terms.length; i++) {
          if (terms[i].equalsKey(selectedTerm)) {
            term = terms[i];
            found = true;
            break;
          }
        }
        if (!found) {
          result.message = '所选学期已不可用，请重新选择';
          return result;
        }
      } else {
        for (let i: number = 0; i < terms.length; i++) {
          if (terms[i].isCurrent) {
            term = terms[i];
            break;
          }
        }
      }
      result.term = term;
      let target: EasTimetable | undefined = undefined;
      if (targetTimetableId !== undefined && targetTimetableId.length > 0) {
        target = await rdb.getTimetableById(targetTimetableId, true);
        const code: string = EasTimetableImporter.timetableCode(session, term);
        if (target === undefined) {
          result.message = '要合并的课表已不存在';
          return result;
        }
        if (target.code === code) {
          // 已经关联这个学期，按普通的重新导入处理。
          target = undefined;
        } else if (EasTimetableImporter.isEasTimetable(target)) {
          result.message = '当前课表已关联其他教务学期，不能合并';
          return result;
        } else {
          const owner: EasTimetable | undefined = await rdb.getTimetableByEasCode(code, true);
          if (owner !== undefined) {
            result.message = '这个学期已有教务课表“' + owner.name + '”，请直接重新导入';
            return result;
          }
        }
      }
      const start: EasTermStartResult = startTimeMs === undefined ?
        await EasTimetableImporter.loadStartDate(rdb, provider, session, term) : new EasTermStartResult();
      if (startTimeMs !== undefined && Number.isFinite(startTimeMs) && startTimeMs > 0) {
        start.startTime = EasTimetable.mondayMsOf(startTimeMs);
      }
      if (!Number.isFinite(start.startTime) || start.startTime <= 0) {
        result.message = '未能获取开学日期，请在导入课表中手动选择';
        return result;
      }
      const courses: EasCourseItem[] = await EasTimetableImporter.fetchCourses(provider, session, term);
      result.courseCount = courses.length;
      if (courses.length === 0) {
        result.message = session.campus === EasCampus.SHENZHEN && !session.demoMode &&
          ShenzhenSelectionPreview.canPreview(start.startTime) ?
          '课表为空，未导入。可在“更多”里的“选课”查看已选课程' : '课表为空，未导入';
        return result;
      }
      let schedule: EasTimePeriodInDay[] = scheduleOverride !== undefined && scheduleOverride.length > 0 ?
        scheduleOverride : EasTimetableImporter.scheduleStructure(session.campus);
      if ((scheduleOverride === undefined || scheduleOverride.length === 0) && isBenbuGraduate(session)) {
        schedule = BenbuGraduateData.schedule();
      } else if ((scheduleOverride === undefined || scheduleOverride.length === 0) && isWeihaiGraduate(session)) {
        schedule = await provider.getWeihaiGraduateSchedule(session, term);
      } else if ((scheduleOverride === undefined || scheduleOverride.length === 0) &&
        (session.demoMode || session.campus === EasCampus.SHENZHEN)) {
        try {
          const remoteSchedule: EasTimePeriodInDay[] = await provider.getShenzhenScheduleStructure(session, term);
          if (remoteSchedule.length > 0) {
            schedule = remoteSchedule;
          }
        } catch (e) {
          hilog.warn(DOMAIN, TAG, 'using fallback Shenzhen schedule %{public}s', String(e));
        }
      }
      const plan: EasImportPlan = await EasTimetableImporter.buildImport(rdb, session, term, courses, schedule,
        start.startTime, target);
      let outcome: EasReimportOutcome | undefined = undefined;
      let overlay: TimetableMergePlan | undefined = undefined;
      if (target !== undefined) {
        overlay = await EasTimetableImporter.overlay(rdb, plan);
      } else if (plan.replaceCourses) {
        outcome = await EasTimetableImporter.reimport(rdb, plan, confirm, provider.importWarnings.length > 0);
        if (outcome === EasReimportOutcome.CANCELLED) {
          result.cancelled = true;
          result.message = '已取消导入';
          return result;
        }
        if (outcome === EasReimportOutcome.NEEDS_CONFIRM) {
          result.message = '这个学期已经导入过，请在“导入课表”里重新导入';
          return result;
        }
      } else {
        await EasTimetableImporter.savePlan(rdb, plan);
      }
      const timetable: EasTimetable = plan.timetable;
      result.timetable = timetable;
      const readback: EasEventItem[] = await rdb.getEventsOfTimetable(timetable.id, true);
      result.eventCount = readback.length;
      hilog.info(DOMAIN, TAG, 'RDB readback timetable=%{public}s subjects/events=%{public}d',
        timetable.id, readback.length);
      if (readback.length === 0) {
        result.message = '课表保存失败，请重试';
        return result;
      }
      // 刚导入的教务版本不需要再提醒更新。
      await EasTimetableImporter.rememberRemote(context, timetable.id, plan.events);
      result.success = true;
      result.message = '已导入 ' + readback.length.toString() + ' 个课次';
      if (overlay !== undefined) {
        result.message = '已合并到“' + timetable.name + '”：更新 ' + overlay.updates.length.toString() + ' 个、新增 ' +
          overlay.inserts.length.toString() + ' 个课次，之后随教务课表更新';
      } else if (outcome === EasReimportOutcome.MERGED) {
        result.message = '已重新导入，保留了你添加、修改和翘掉的课';
      } else if (outcome === EasReimportOutcome.EDITS_UPDATED) {
        result.message = '已重新导入并更新所选项目';
      } else if (outcome === EasReimportOutcome.REPLACED) {
        result.message = '已重新导入 ' + readback.length.toString() + ' 个课次';
      }
      if (start.fromSaved) {
        result.message += '，开学日期沿用本地设置，请核对';
      }
      if (provider.importWarnings.length > 0) {
        result.message += '；' + provider.importWarnings.join('；');
      }
      return result;
    } catch (e) {
      if (e instanceof BenbuGcourseBridgeNeededError) {
        result.needsWebBridge = true;
        result.message = e.message;
        return result;
      }
      const text: string = e instanceof Error ? e.message : String(e);
      hilog.error(DOMAIN, TAG, 'import failed %{public}s', text);
      result.message = EasUserMessages.fromError(text, '导入课表失败，请稍后重试');
      return result;
    }
  }

  /**
   * 本部研究生网页直采通道：将 ArkWeb 在已认证 gcourse 上下文中解析出的课程复用统一入库管线写入 RDB。
   */
  static async importBenbuGraduateWebCourses(context: common.Context, session: EasSession, term: EasTermItem,
    courses: EasCourseItem[], startTimeMs: number, scheduleOverride?: EasTimePeriodInDay[],
    confirm?: EasReimportConfirm, targetTimetableId?: string): Promise<EasImportResult> {
    const result: EasImportResult = new EasImportResult();
    result.term = term;
    try {
      await EasSessionStore.getInstance().init(context);
      const rdb: RdbHelper = RdbHelper.getInstance();
      await rdb.init(context);
      result.courseCount = courses.length;
      if (courses.length === 0) {
        result.message = '课表为空，未导入';
        return result;
      }
      let target: EasTimetable | undefined = undefined;
      if (targetTimetableId !== undefined && targetTimetableId.length > 0) {
        target = await rdb.getTimetableById(targetTimetableId, true);
        const code: string = EasTimetableImporter.timetableCode(session, term);
        if (target === undefined) {
          result.message = '要合并的课表已不存在';
          return result;
        }
        if (target.code === code) {
          target = undefined;
        } else if (EasTimetableImporter.isEasTimetable(target)) {
          result.message = '当前课表已关联其他教务学期，不能合并';
          return result;
        } else {
          const owner: EasTimetable | undefined = await rdb.getTimetableByEasCode(code, true);
          if (owner !== undefined) {
            result.message = '这个学期已有教务课表“' + owner.name + '”，请直接重新导入';
            return result;
          }
        }
      }
      const startTime: number = Number.isFinite(startTimeMs) && startTimeMs > 0 ?
        EasTimetable.mondayMsOf(startTimeMs) : EasTimetable.mondayMsOf(Date.now());
      const schedule: EasTimePeriodInDay[] = scheduleOverride !== undefined && scheduleOverride.length > 0 ?
        scheduleOverride : BenbuGraduateData.schedule();
      const plan: EasImportPlan = await EasTimetableImporter.buildImport(rdb, session, term, courses, schedule,
        startTime, target);
      let outcome: EasReimportOutcome | undefined = undefined;
      let overlay: TimetableMergePlan | undefined = undefined;
      if (target !== undefined) {
        overlay = await EasTimetableImporter.overlay(rdb, plan);
      } else if (plan.replaceCourses) {
        outcome = await EasTimetableImporter.reimport(rdb, plan, confirm);
        if (outcome === EasReimportOutcome.CANCELLED) {
          result.cancelled = true;
          result.message = '已取消导入';
          return result;
        }
        if (outcome === EasReimportOutcome.NEEDS_CONFIRM) {
          result.message = '这个学期已经导入过，请在“导入课表”里重新导入';
          return result;
        }
      } else {
        await EasTimetableImporter.savePlan(rdb, plan);
      }
      const timetable: EasTimetable = plan.timetable;
      result.timetable = timetable;
      const readback: EasEventItem[] = await rdb.getEventsOfTimetable(timetable.id, true);
      result.eventCount = readback.length;
      if (readback.length === 0) {
        result.message = '课表保存失败，请重试';
        return result;
      }
      await EasTimetableImporter.rememberRemote(context, timetable.id, plan.events);
      result.success = true;
      result.message = '已通过网页通道导入 ' + readback.length.toString() + ' 个课次';
      if (overlay !== undefined) {
        result.message = '已合并到“' + timetable.name + '”：更新 ' + overlay.updates.length.toString() + ' 个、新增 ' +
          overlay.inserts.length.toString() + ' 个课次';
      } else if (outcome === EasReimportOutcome.MERGED) {
        result.message = '已重新导入，保留了你添加、修改和翘掉的课';
      } else if (outcome === EasReimportOutcome.EDITS_UPDATED) {
        result.message = '已重新导入并更新所选项目';
      } else if (outcome === EasReimportOutcome.REPLACED) {
        result.message = '已重新导入 ' + readback.length.toString() + ' 个课次';
      }
      return result;
    } catch (e) {
      const text: string = e instanceof Error ? e.message : String(e);
      hilog.error(DOMAIN, TAG, 'web import failed %{public}s', text);
      result.message = EasUserMessages.fromError(text, '导入课表失败，请稍后重试');
      return result;
    }
  }

  /**
   * 读取教务端该学期的最新课表并与本地课表比较。沿用本地课表的开学日期和
   * 节次结构。主动检查可以再次查看之前选择“暂不更新”的版本。
   * minIntervalMs 大于 0 时，距上次实际检查这张课表不足该时长就跳过（跨重启有效）。
   */
  static async checkForUpdate(context: common.Context, timetable: EasTimetable,
    minIntervalMs: number = 0, manual: boolean = false): Promise<EasTimetableUpdate | undefined> {
    const source: string[] | undefined = EasTimetableImporter.sourceOf(timetable);
    if (source === undefined) {
      return undefined;
    }
    await EasSessionStore.getInstance().init(context);
    const campus: EasCampus = source[0] === EasCampus.BENBU.toString() ? EasCampus.BENBU :
      source[0] === EasCampus.WEIHAI.toString() ? EasCampus.WEIHAI : EasCampus.SHENZHEN;
    const isLocal: boolean = timetable.code.startsWith('DEMO:');
    const storeSession: EasSessionStore = EasSessionStore.getInstance();
    const session: EasSession | undefined = isLocal ? await storeSession.loadPreferred() : await storeSession.load(campus);
    if (session === undefined || !session.isLogin() || session.loginExpired ||
      ((isBenbuGraduate(session) || isWeihaiGraduate(session)) !== (source[2] === '2')) ||
      DemoAccount.isSession(session) !== isLocal) {
      if (manual) throw new Error('请登录此课表对应的教务账号');
      return undefined;
    }
    const store: TimetableUpdateStore = TimetableUpdateStore.getInstance();
    await store.init(context);
    const now: number = Date.now();
    const elapsed: number = now - await store.loadCheckedAt(timetable.id);
    // 时钟被往回调过时上次时间在未来，视为已到期，不能因此长期不检查。
    if (minIntervalMs > 0 && elapsed >= 0 && elapsed < minIntervalMs) {
      return undefined;
    }
    // 联网前记下时间：网络失败也算一次检查，避免反复请求。
    await store.saveCheckedAt(timetable.id, now);
    const rdb: RdbHelper = RdbHelper.getInstance();
    await rdb.init(context);
    const provider: EasDataProvider = new EasDataProvider(new EasApiClient(minIntervalMs === 0));
    const terms: EasTermItem[] = await provider.getAllTerms(session);
    const term: EasTermItem | undefined = terms.find((item: EasTermItem): boolean => item.getCode() === source[1]);
    if (term === undefined) {
      if (manual) throw new Error('未获取到学期列表');
      return undefined;
    }
    const courses: EasCourseItem[] = await EasTimetableImporter.fetchCourses(provider, session, term);
    if (courses.length === 0) {
      // 教务暂时返回空课表时不提议清空本地课程。
      if (manual) throw new Error('课表未完整读取，已保留原课表');
      return undefined;
    }
    if (provider.importWarnings.length > 0) {
      // 实验课等补充课表没取全时不比较，免得把没取到的课当成教务取消。
      if (manual) throw new Error('课表未完整读取，已保留原课表');
      return undefined;
    }
    const plan: EasImportPlan = await EasTimetableImporter.buildImport(rdb, session, term, courses,
      timetable.scheduleStructure, timetable.startTime);
    if (!plan.replaceCourses || plan.timetable.id !== timetable.id) {
      if (manual) throw new Error('请切换至此课表的教务账号');
      return undefined;
    }
    const fingerprint: string = TimetableUpdateDiff.fingerprint(plan.events);
    const recorded: EasImportBaseEntry[] = await rdb.getImportBase(timetable.id);
    if (recorded.length === 0) {
      // 旧版本导入的课表还没有基准：以教务现状为基准且不提醒，免得把用户的修改当成教务变化。
      // 先于“已提醒版本”判断，否则版本没变时永远记不下基准，之后的真实变化会被吞掉。
      await rdb.saveImportBase(timetable.id, TimetableUpdateDiff.baseOf(plan.events), plan.owner);
      await store.saveSeen(timetable.id, fingerprint);
      hilog.info(DOMAIN, TAG, 'timetable update base initialized term=%{public}s', term.getCode());
      return undefined;
    }
    if (!manual && await store.loadSeen(timetable.id) === fingerprint) {
      return undefined;
    }
    const local: EasEventItem[] = await rdb.getEventsOfTimetable(timetable.id, true);
    const base = TimetableUpdateDiff.baseMap(recorded);
    const merge = TimetableUpdateDiff.merge(plan.timetable.startTime, local, base, plan.events);
    if (merge.ambiguous) {
      if (manual) throw new Error('存在同名同时段的重复课次，请先在课表中核对');
      return undefined;
    }
    const conflicts = TimetableUpdateDiff.conflicts(plan.timetable.startTime, local, base, plan.events);
    hilog.info(DOMAIN, TAG, 'timetable update check term=%{public}s changes=%{public}d',
      term.getCode(), merge.changes.length);
    if (merge.changes.length === 0 && conflicts.length === 0) {
      // 无可应用的变化，例如教务只修改了本地已删除课次的地点。
      await rdb.saveImportBase(timetable.id, merge.base, plan.owner);
      await store.saveSeen(timetable.id, fingerprint);
      return undefined;
    }
    const existing: Set<string> = new Set<string>((await rdb.getSubjectsOfTimetable(timetable.id, true))
      .map((subject: EasTermSubject): string => subject.id));
    const update: EasTimetableUpdate = new EasTimetableUpdate();
    update.timetable = timetable;
    update.plan = plan;
    update.merge = merge;
    update.newSubjects = plan.subjects.filter((subject: EasTermSubject): boolean => !existing.has(subject.id) &&
      merge.inserts.some((event: EasEventItem): boolean => event.subjectId === subject.id));
    update.changes = merge.changes;
    update.conflicts = conflicts;
    update.reviewReason = EasTimetableImporter.reviewReason(merge, local, recorded, courses, plan.subjects);
    update.fingerprint = fingerprint;
    return update;
  }

  /** 身份不明确、原有信息缺失或占用已有安排时不能静默写入。 */
  private static reviewReason(merge: TimetableMergePlan, local: EasEventItem[], previous: EasImportBaseEntry[],
    courses: EasCourseItem[], subjects: EasTermSubject[]): string {
    const changed = new Set<string>(merge.inserts.concat(merge.updates).map((row: EasEventItem): string => row.name));
    const codes = new Map<string, string>();
    const sources: (EasTermSubject | EasCourseItem)[] = [
      ...subjects.filter((item: EasTermSubject): boolean => item.field !== WEIHAI_PHYSICS_FIELD), ...courses
    ];
    for (const item of sources) {
      if (!changed.has(item.name) || !item.code.trim()) continue;
      const code = item.code.trim().toUpperCase();
      if (codes.has(item.name) && codes.get(item.name) !== code) return '“' + item.name + '”有多个课号，请核对课次';
      codes.set(item.name, code);
    }
    for (const updated of merge.updates) {
      const before = merge.local.find((row: EasEventItem): boolean => row.id === updated.id);
      if (before && ((before.place.trim() && !updated.place.trim()) || (before.teacher.trim() && !updated.teacher.trim()))) {
        return '“' + updated.name + '”的教务地点或教师信息变为空白，请核对';
      }
    }
    if (!merge.inserts.length) return '';
    const removed = new Set<string>(merge.deletes.map((row: EasEventItem): string => row.id));
    const occupied = local.filter((row: EasEventItem): boolean => row.type !== EasEventType.TAG && !removed.has(row.id));
    for (const added of merge.inserts) {
      const other = occupied.find((row: EasEventItem): boolean => row.from < added.to && added.from < row.to);
      if (other) return '“' + added.name + '”与“' + other.name + '”时间重叠';
      occupied.push(added);
    }
    // 本地曾移走或删掉的课次如果在教务改了时段，也不能当成纯新增直接导入。
    const next = TimetableUpdateDiff.baseMap(merge.base);
    const addedNames = new Set<string>(merge.inserts.map((row: EasEventItem): string => row.name));
    if (!merge.deletes.length && previous.some((row: EasImportBaseEntry): boolean =>
      addedNames.has(row.name) && !next.has(TimetableUpdateDiff.slotKey(row.name, row.from, row.to)))) {
      return '同名课程的上课时间有变化，请核对新增时段';
    }
    return '';
  }

  /** 已勾选的字段与普通变化共用一次事务、同一份更新前历史。 */
  static async applyUpdate(context: common.Context, update: EasTimetableUpdate, selected: string[] = []): Promise<void> {
    const rdb: RdbHelper = RdbHelper.getInstance();
    await rdb.init(context);
    const edits = TimetableUpdateDiff.resolveConflicts(update.conflicts, selected);
    await rdb.applyTimetableMerge(update.timetable.id, update.newSubjects, update.merge.inserts,
      update.merge.updates.concat(edits.updates), update.merge.deletes.concat(edits.deletes),
      update.merge.base, update.merge.local, undefined,
      { owner: update.plan.owner, expectedTable: update.timetable, requireFreeTime: update.canAutoApply() });
    await EasTimetableImporter.rememberRemote(context, update.timetable.id, update.plan.events);
  }

  /** 应用时发现课表在检查之后被改过：这份变化清单已作废，应重新检查。 */
  static isStaleUpdate(error: Error): boolean {
    return error.message.indexOf(RdbHelper.STALE_MERGE) >= 0;
  }

  /** 用户选择暂不更新：同一教务版本不再提醒。 */
  static async dismissUpdate(context: common.Context, update: EasTimetableUpdate): Promise<void> {
    const store: TimetableUpdateStore = TimetableUpdateStore.getInstance();
    await store.init(context);
    await store.saveSeen(update.timetable.id, update.fingerprint);
  }

  /** 演示课表有独立 DEMO 前缀；真实教务课表仍使用“校区:学期代码”。 */
  static isEasTimetable(timetable: EasTimetable): boolean {
    return EasTimetableImporter.sourceOf(timetable) !== undefined;
  }

  private static sourceOf(timetable: EasTimetable): string[] | undefined {
    const code: string = timetable.code.startsWith('DEMO:') ? timetable.code.substring(5) : timetable.code;
    const separator: number = code.indexOf(':');
    if (separator <= 0 || separator === code.length - 1) {
      return undefined;
    }
    const campus: string = code.substring(0, separator);
    const termCode: string = code.substring(separator + 1);
    if ((campus === EasCampus.WEIHAI.toString() || campus === EasCampus.BENBU.toString()) &&
      termCode.startsWith('GRAD:') && termCode.length > 5) {
      return [campus, termCode.substring(5), '2'];
    }
    if (campus !== EasCampus.SHENZHEN.toString() && campus !== EasCampus.BENBU.toString() &&
      campus !== EasCampus.WEIHAI.toString()) {
      return undefined;
    }
    return [campus, termCode];
  }

  static timetableCode(session: EasSession, term: EasTermItem): string {
    if (DemoAccount.isSession(session)) return DemoTimetableData.CODE;
    if (isBenbuGraduate(session) || isWeihaiGraduate(session)) return session.campus.toString() + ':GRAD:' + term.getCode();
    return session.campus.toString() + ':' + term.getCode();
  }

  private static async rememberRemote(context: common.Context, timetableId: string,
    events: EasEventItem[]): Promise<void> {
    const store: TimetableUpdateStore = TimetableUpdateStore.getInstance();
    await store.init(context);
    await store.saveSeen(timetableId, TimetableUpdateDiff.fingerprint(events));
  }

  /** 课表课程；旧校区再按课程名补全性质、考核方式与学分。 */
  private static async fetchCourses(provider: EasDataProvider, session: EasSession,
    term: EasTermItem): Promise<EasCourseItem[]> {
    const courses: EasCourseItem[] = await provider.getTimetableOfTerm(session, term);
    if (courses.length > 0 && !session.demoMode && session.campus !== EasCampus.SHENZHEN &&
      !isWeihaiGraduate(session) && !isBenbuGraduate(session)) {
      const fetched: LegacyCatalogFetch = await provider.getLegacyCourseAttributes(session, term);
      const matched: number = EasTimetableImporter.applyLegacyAttributes(courses, fetched.rows, term);
      hilog.info(DOMAIN, TAG, 'course attributes %{public}s matched=%{public}d/%{public}d',
        fetched.diag, matched, courses.length);
    }
    return courses;
  }

  /**
   * 重新导入已有学期：和更新检查一样三方合并，只改用户没动过的课，用户添加和翘掉的课不变；用户改过、
   * 又和教务不同的课由 confirm 决定是否换成教务版本。分不清用户改动时（没有导入基准，或节次时间变了），
   * 只有 confirm 同意才按教务课表整体重建。
   */
  private static async reimport(rdb: RdbHelper, plan: EasImportPlan,
    confirm?: EasReimportConfirm, incomplete: boolean = false): Promise<EasReimportOutcome> {
    const id: string = plan.timetable.id;
    const saved: EasTimetable | undefined = await rdb.getTimetableById(id, true);
    const classes = (await rdb.getEventsOfTimetable(id, true)).filter((event: EasEventItem): boolean =>
      event.type === EasEventType.CLASS);
    const recorded: EasImportBaseEntry[] = await rdb.getImportBase(id);
    // 有导入基准时，空课表也可能是用户主动删除了所有课次。
    if (!classes.length && !recorded.length) {
      await EasTimetableImporter.savePlan(rdb, plan, classes);
      return EasReimportOutcome.FRESH;
    }
    const reason: string = recorded.length === 0 ? '这张课表是旧版本导入的，分不清哪些课你改过。' :
      saved === undefined || !EasTimetableImporter.sameSchedule(saved.scheduleStructure,
        plan.timetable.scheduleStructure) ? '节次时间和这张课表不一样。' : '';
    if (reason.length > 0) {
      if (incomplete) throw new Error('课表未完整读取，已停止重建课表');
      if (confirm === undefined) {
        return EasReimportOutcome.NEEDS_CONFIRM;
      }
      if (!await confirm.replaceAll(reason + '继续会按教务课表重建全部课程，你添加、修改和翘掉的课都会恢复成教务版本。')) {
        return EasReimportOutcome.CANCELLED;
      }
      await EasTimetableImporter.savePlan(rdb, plan, classes);
      return EasReimportOutcome.REPLACED;
    }
    const current: EasTimetable = saved as EasTimetable;
    let move: TermMove | undefined = undefined;
    if (current.startTime !== plan.timetable.startTime) {
      if (incomplete) throw new Error('课表未完整读取，已停止重建课表');
      // 只在内存中平移课程和基准。确认后一次写入，失败不会留下只改了日期的中间版本。
      move = { previousStart: current.startTime, previousEnd: current.endTime, nextStart: plan.timetable.startTime };
      const delta = move.nextStart - EasTimetable.mondayMsOf(move.previousStart);
      const labs = new Set<string>();
      if (current.code.startsWith('WEIHAI:')) {
        for (const subject of await rdb.getSubjectsOfTimetable(id, true)) {
          if (subject.field === WEIHAI_PHYSICS_FIELD) labs.add(subject.id);
        }
      }
      for (const event of classes) {
        if (labs.has(event.subjectId)) continue;
        event.from += delta;
        event.to += delta;
      }
      for (const row of recorded) {
        row.from += delta;
        row.to += delta;
      }
    }
    const base: Map<string, string> = TimetableUpdateDiff.baseMap(recorded);
    const local = classes;
    const merge: TimetableMergePlan = TimetableUpdateDiff.merge(plan.timetable.startTime, local, base, plan.events);
    if (merge.ambiguous) throw new Error('存在同名同时段的重复课次，请先在课表中核对');
    if (incomplete) {
      // 补充课表暂时缺失时保留原课次及其基准，待下次完整同步再判断退课。
      merge.deletes = [];
      const received = TimetableUpdateDiff.baseMap(merge.base);
      for (const entry of recorded) {
        if (!received.has(TimetableUpdateDiff.slotKey(entry.name, entry.from, entry.to))) merge.base.push(entry);
      }
    }
    const conflicts = TimetableUpdateDiff.conflicts(plan.timetable.startTime, local, base, plan.events, true);
    let outcome: EasReimportOutcome = EasReimportOutcome.MERGED;
    if (conflicts.length && confirm) {
      const edits = TimetableUpdateDiff.resolveConflicts(conflicts, await confirm.updateEdited(conflicts));
      if (edits.updates.length) {
        merge.updates = merge.updates.concat(edits.updates);
        outcome = EasReimportOutcome.EDITS_UPDATED;
      }
    }
    const existing: Set<string> = new Set<string>((await rdb.getSubjectsOfTimetable(id, true))
      .map((subject: EasTermSubject): string => subject.id));
    const newSubjects: EasTermSubject[] = plan.subjects.filter((subject: EasTermSubject): boolean =>
      !existing.has(subject.id) && merge.inserts.some((event: EasEventItem): boolean => event.subjectId === subject.id));
    await rdb.applyTimetableMerge(id, newSubjects, merge.inserts, merge.updates, merge.deletes, merge.base,
      merge.local, undefined, { owner: plan.owner, reimport: true, move: move });
    return outcome;
  }

  /**
   * 把教务课表合并进手建或 ICS 导入的课表，并把它关联到这个学期：同名同时间的课换成教务版本，其余教务课新增，
   * 本地其他课和日程不动。ICS 导入时占位的科目类型按教务分类修正。
   */
  private static async overlay(rdb: RdbHelper, plan: EasImportPlan): Promise<TimetableMergePlan> {
    const id: string = plan.timetable.id;
    const local: EasEventItem[] = await rdb.getEventsOfTimetable(id, true);
    const merge: TimetableMergePlan = TimetableUpdateDiff.overlay(local, plan.events);
    const saved: Map<string, EasTermSubject> = new Map<string, EasTermSubject>();
    for (const subject of await rdb.getSubjectsOfTimetable(id, true)) {
      saved.set(subject.id, subject);
    }
    const subjects: EasTermSubject[] = plan.subjects.filter((subject: EasTermSubject): boolean => {
      const before: EasTermSubject | undefined = saved.get(subject.id);
      if (before === undefined) {
        return merge.inserts.some((event: EasEventItem): boolean => event.subjectId === subject.id);
      }
      return before.field === 'ics' && (before.type !== subject.type || before.credit !== subject.credit);
    });
    await rdb.applyTimetableMerge(id, subjects, merge.inserts, merge.updates, [], merge.base, merge.local,
      plan.timetable, { owner: plan.owner, reimport: true });
    return merge;
  }

  private static async saveCourses(rdb: RdbHelper, session: EasSession, term: EasTermItem,
    courses: EasCourseItem[], schedule: EasTimePeriodInDay[], startTimeMs: number): Promise<EasImportPlan> {
    const plan: EasImportPlan = await EasTimetableImporter.buildImport(rdb, session, term, courses, schedule,
      startTimeMs);
    await EasTimetableImporter.savePlan(rdb, plan);
    return plan;
  }

  /** 按教务课表写入；已有课表时替换全部课程。 */
  private static async savePlan(rdb: RdbHelper, plan: EasImportPlan, expectedLocal?: EasEventItem[]): Promise<void> {
    await rdb.saveImportedTimetable(plan.timetable, plan.subjects, plan.events, plan.replaceCourses,
      TimetableUpdateDiff.baseOf(plan.events), expectedLocal, plan.owner);
  }

  private static sameSchedule(a: EasTimePeriodInDay[], b: EasTimePeriodInDay[]): boolean {
    return a.length === b.length && a.every((period: EasTimePeriodInDay, index: number): boolean =>
      period.from.compareTo(b[index].from) === 0 && period.to.compareTo(b[index].to) === 0);
  }

  private static async buildImport(rdb: RdbHelper, session: EasSession, term: EasTermItem,
    courses: EasCourseItem[], schedule: EasTimePeriodInDay[], startTimeMs: number,
    target?: EasTimetable): Promise<EasImportPlan> {
    const code: string = EasTimetableImporter.timetableCode(session, term);
    let timetable: EasTimetable | undefined = target !== undefined ? target : await rdb.getTimetableByEasCode(code, true);
    const replaceCourses: boolean = timetable !== undefined;
    if (timetable === undefined) {
      timetable = new EasTimetable();
    }
    timetable.code = code;
    if (target === undefined) {
      // 合并到已有课表时保留用户起的名字。
      timetable.name = term.name;
    }
    timetable.startTime = EasTimetable.mondayMsOf(startTimeMs);
    let maxWeek: number = 1;
    for (let i = 0; i < courses.length; i++) {
      for (let j = 0; j < courses[i].weekNumbers.length; j++) {
        const week = courses[i].weekNumbers[j];
        if (Number.isInteger(week) && week > 0) maxWeek = Math.max(maxWeek, week);
      }
    }
    timetable.endTime = timetable.startTime + maxWeek * 7 * 24 * 60 * 60 * 1000 - 1;
    timetable.createdAt = Date.now();
    timetable.scheduleStructure = EasTimetable.completeBenbuSchedule(code, schedule) ??
      (schedule.length > 0 ? schedule : EasTimetableImporter.scheduleStructure(session.campus));
    const subjects: EasTermSubject[] = await rdb.getSubjectsOfTimetable(timetable.id, true);
    let validCourseCount: number = 0;
    let savedEventCount: number = 0;
    // 教务会把多位教师/多个教室同时段授课的同一门课拆成多条，同名同时段只保留一个课次。
    const eventByKey: Map<string, EasEventItem> = new Map<string, EasEventItem>();
    for (let i: number = 0; i < courses.length; i++) {
      const course: EasCourseItem = courses[i];
      const startMinutes: number = BenbuExperimentParser.timeMinutes(course.startTime);
      const endMinutes: number = BenbuExperimentParser.timeMinutes(course.endTime);
      const freeTime: boolean = startMinutes >= 0 && endMinutes > startMinutes;
      const dated: boolean = course.scheduledDate.length > 0;
      const scheduledMs: number = BenbuExperimentParser.dateMs(course.scheduledDate);
      if (!Number.isInteger(course.dayOfWeek) || course.dayOfWeek < 1 || course.dayOfWeek > 7 ||
        (dated && (!freeTime || !Number.isFinite(scheduledMs))) ||
        (!freeTime && (!Number.isInteger(course.beginSection) || course.beginSection < 1 ||
        !Number.isInteger(course.sectionCount) || course.sectionCount < 1 ||
        course.beginSection + course.sectionCount - 1 > timetable.scheduleStructure.length))) {
        hilog.warn(DOMAIN, TAG, 'skip invalid course name=%{public}s day=%{public}d section=%{public}d count=%{public}d',
          course.name, course.dayOfWeek, course.beginSection, course.sectionCount);
        continue;
      }
      validCourseCount++;
      let subject: EasTermSubject | undefined = undefined;
      for (let j: number = 0; j < subjects.length; j++) {
        if (subjects[j].field !== WEIHAI_PHYSICS_FIELD && subjects[j].name === course.name) {
          subject = subjects[j];
          break;
        }
      }
      if (subject === undefined) {
        subject = new EasTermSubject();
        subject.color = EasTermSubject.nextColor(subjects.map((s: EasTermSubject): number => s.color));
        subject.timetableId = timetable.id;
        subject.name = course.name;
        subject.code = course.code;
        subject.type = EasTimetableImporter.subjectTypeForCourse(course);
        subject.credit = course.credit > 0 ? course.credit : 0;
        subjects.push(subject);
      } else if (EasTimetableImporter.hasSubjectTypeHint(course)) {
        // 旧版本导入器曾把所有新科目默认写成 COM_A（必修·考试）。
        // 重新导入时，仅在教务返回了明确分类时修正已有科目，避免用不完整
        // 的课表数据覆盖用户手动调整过的类型。
        const inferredType: EasSubjectType = EasTimetableImporter.subjectTypeForCourse(course);
        const nextCredit: number = course.credit > 0 ? course.credit : subject.credit;
        if (subject.type !== inferredType || subject.credit !== nextCredit) {
          subject.type = inferredType;
          subject.credit = nextCredit;
        }
      }
      const weeks: number[] = dated ? [1] : course.weekNumbers;
      if (!weeks.length) throw new Error('课程排课信息不完整，已停止导入');
      for (let w: number = 0; w < weeks.length; w++) {
        const week: number = weeks[w];
        if (!Number.isInteger(week) || week < 1 || week > maxWeek) {
          throw new Error('课程排课信息不完整，已停止导入');
        }
        let timestamps: number[];
        if (freeTime) {
          const date: Date = new Date(dated ? scheduledMs : timetable.startTime);
          if (!dated) date.setDate(date.getDate() + (week - 1) * 7 + course.dayOfWeek - 1);
          date.setHours(0, startMinutes, 0, 0);
          const from: number = date.getTime();
          date.setHours(0, endMinutes, 0, 0);
          timestamps = [from, date.getTime()];
        } else {
          timestamps = timetable.getTimestamps(week, course.dayOfWeek,
            course.beginSection, course.beginSection + course.sectionCount - 1);
        }
        const key: string = course.name + '|' + timestamps[0].toString() + '|' + timestamps[1].toString();
        const duplicate: EasEventItem | undefined = eventByKey.get(key);
        if (duplicate !== undefined) {
          duplicate.teacher = EasTimetableImporter.joinDistinct(duplicate.teacher, course.teacher);
          duplicate.place = EasTimetableImporter.joinDistinct(duplicate.place, course.classroom);
          continue;
        }
        const event: EasEventItem = new EasEventItem();
        event.id = newId();
        event.type = EasEventType.CLASS;
        event.name = course.name;
        event.place = course.classroom;
        event.teacher = course.teacher;
        event.subjectId = subject.id;
        event.timetableId = timetable.id;
        event.from = timestamps[0];
        event.to = timestamps[1];
        const preserveSections: boolean = DemoAccount.isSession(session) && course.beginSection > 0 &&
          course.sectionCount > 0;
        event.fromNumber = freeTime && !preserveSections ? -1 : course.beginSection;
        event.lastNumber = freeTime && !preserveSections ? -1 : course.beginSection + course.sectionCount - 1;
        eventByKey.set(key, event);
        savedEventCount++;
      }
    }
    hilog.info(DOMAIN, TAG, 'import plan courses=%{public}d valid=%{public}d events=%{public}d',
      courses.length, validCourseCount, savedEventCount);
    if (courses.length > 0 && validCourseCount === 0) {
      throw new Error('课表已获取，但课程节次无法解析');
    }
    if (validCourseCount !== courses.length) throw new Error('课程排课信息不完整，已停止导入');
    if (validCourseCount > 0 && savedEventCount === 0) {
      throw new Error('课表已解析，但本地没有写入任何课次');
    }
    const allEvents: EasEventItem[] = Array.from(eventByKey.values());
    let lastEnd: number = 0;
    for (const event of allEvents) {
      if (Number.isFinite(event.to) && event.from >= timetable.startTime && event.to > event.from) {
        lastEnd = Math.max(lastEnd, event.to);
      }
    }
    if (lastEnd > 0) {
      const end: Date = new Date(EasTimetable.mondayMsOf(lastEnd));
      end.setDate(end.getDate() + 7);
      timetable.endTime = end.getTime() - 1;
    }
    const plan: EasImportPlan = new EasImportPlan();
    if (TimetableHistoryAccount.isSchool(code)) plan.owner = await TimetableHistoryAccount.key(session);
    plan.timetable = timetable;
    plan.subjects = subjects;
    plan.events = allEvents;
    plan.replaceCourses = replaceCourses;
    return plan;
  }

  /**
   * 将教务课程的性质/选课类别/考核方式映射为 Android 同源的科目类型。
   * 规则优先使用明确的“考查/非考试/否”，避免把考查课误判为考试课。
   */
  private static subjectTypeForCourse(course: EasCourseItem): EasSubjectType {
    const property: string = EasTimetableImporter.normalizeTypeText(course.courseProperty);
    const category: string = EasTimetableImporter.normalizeTypeText(course.courseCategory);
    const selection: string = EasTimetableImporter.normalizeTypeText(course.selectionCategory);
    const assess: string = EasTimetableImporter.normalizeTypeText(course.assessMethod);
    const all: string = property + '|' + category + '|' + selection;

    if (/(?:MOOC|慕课|在线开放课程|网络课程)/i.test(all)) {
      return EasSubjectType.MOOC;
    }

    const assessLower: string = assess.toLowerCase();
    const isAssessment: boolean = assess.length > 0 &&
      (/非考试|考查|考察|不考试|否/.test(assess) ||
        assessLower === 'false' || assessLower === 'no' || assessLower === '0');
    const isExam: boolean = assess.length > 0 && !isAssessment &&
      (/考试|考试课|是/.test(assess) ||
        assessLower === 'true' || assessLower === 'yes' || assessLower === '1');

    // 课程性质优先决定必修/选修；考核方式只影响必修课的 A/B。
    if (/必修|共同必修|核心必修/.test(property)) {
      return isAssessment ? EasSubjectType.COM_B : EasSubjectType.COM_A;
    }
    if (/限选|专选|指定选修/.test(property + '|' + selection) ||
      /(^|\|)xx(?:[-_]|$)/i.test(selection)) {
      return EasSubjectType.OPT_A;
    }
    if (/任选|任意选修|公共选修|通识选修/.test(property + '|' + selection) ||
      /(^|\|)rx(?:[-_]|$)/i.test(selection)) {
      return EasSubjectType.OPT_B;
    }
    if (/选修/.test(property + '|' + selection)) {
      return EasSubjectType.OPT_B;
    }

    // 有些接口只返回考核方式，不返回课程性质；明确的考查课仍应识别为
    // COM_B，考试课则保留兼容性的 COM_A 默认值。
    if (isAssessment) {
      return EasSubjectType.COM_B;
    }
    if (isExam) {
      return EasSubjectType.COM_A;
    }
    return EasSubjectType.COM_A;
  }

  /**
   * 用执行计划/期末成绩表按课程名补全课表课程的性质、考核方式与学分。
   * 本学期的行优先；同一优先级内“是否考试课”互相矛盾时不采用（多专业同名课）。
   */
  private static applyLegacyAttributes(courses: EasCourseItem[], attributes: LegacyCourseAttributes[],
    term: EasTermItem): number {
    if (attributes.length === 0) {
      return 0;
    }
    const byName: Map<string, LegacyCourseAttributes> = new Map<string, LegacyCourseAttributes>();
    const conflicted: Set<string> = new Set<string>();
    const termMatchedNames: Set<string> = new Set<string>();
    for (let pass: number = 0; pass < 2; pass++) {
      const wantTermMatch: boolean = pass === 0;
      for (let i: number = 0; i < attributes.length; i++) {
        const row: LegacyCourseAttributes = attributes[i];
        if (EasLegacyCourseCatalogParser.matchesTerm(row.termText, term) !== wantTermMatch) {
          continue;
        }
        const key: string = EasLegacyCourseCatalogParser.nameKey(row.name);
        if (!wantTermMatch && termMatchedNames.has(key)) {
          continue;
        }
        if (wantTermMatch) {
          termMatchedNames.add(key);
        }
        const existing: LegacyCourseAttributes | undefined = byName.get(key);
        if (existing === undefined) {
          byName.set(key, row);
          continue;
        }
        const a: string = EasTimetableImporter.normalizeTypeText(existing.assessMethod);
        const b: string = EasTimetableImporter.normalizeTypeText(row.assessMethod);
        if (a.length === 0 && b.length > 0) {
          byName.set(key, row);
        } else if (a.length > 0 && b.length > 0 && a !== b) {
          conflicted.add(key);
        }
      }
    }
    let matched: number = 0;
    const unmatched: EasCourseItem[] = [];
    for (let i: number = 0; i < courses.length; i++) {
      const course: EasCourseItem = courses[i];
      const row: LegacyCourseAttributes | undefined =
        byName.get(EasLegacyCourseCatalogParser.nameKey(course.name));
      if (row === undefined) {
        unmatched.push(course);
        continue;
      }
      matched++;
      EasTimetableImporter.fillCourseFromRow(course, row, conflicted.has(
        EasLegacyCourseCatalogParser.nameKey(course.name)));
    }
    // 前缀兜底：教务表里的课名常带后缀（“体育Ⅲ（三）”vs“体育Ⅲ”“管理会计（双语）”vs
    // “管理会计”）。仅当这门课与某一行在两个方向上都唯一对应时才采用，避免“体育”吸走多门课。
    if (unmatched.length > 0) {
      const fallback = (course: EasCourseItem): LegacyCourseAttributes | undefined => {
        const courseKey: string = EasLegacyCourseCatalogParser.nameKey(course.name);
        if (courseKey.length < 2) {
          return undefined;
        }
        const candidates: LegacyCourseAttributes[] = [];
        const seenKeys: Set<string> = new Set<string>();
        for (let i: number = 0; i < attributes.length; i++) {
          const rowKey: string = EasLegacyCourseCatalogParser.nameKey(attributes[i].name);
          if (seenKeys.has(rowKey) || rowKey.length < 2) {
            continue;
          }
          const related: boolean = rowKey.length < courseKey.length && courseKey.startsWith(rowKey) ||
            rowKey.length > courseKey.length && rowKey.startsWith(courseKey);
          if (related) {
            candidates.push(attributes[i]);
            seenKeys.add(rowKey);
          }
        }
        if (candidates.length === 0) {
          return undefined;
        }
        // 多个变体（管理会计/管理会计（双语）/管理会计学…）时，只有本学期开课的那条
        // 才是当前上的课；过滤后仍不唯一则放弃，交给手动修正。
        const termRows: LegacyCourseAttributes[] = candidates.filter((row: LegacyCourseAttributes): boolean =>
          EasLegacyCourseCatalogParser.matchesTerm(row.termText, term));
        if (termRows.length === 1) {
          return termRows[0];
        }
        return candidates.length === 1 ? candidates[0] : undefined;
      };
      for (let i: number = 0; i < unmatched.length; i++) {
        const row: LegacyCourseAttributes | undefined = fallback(unmatched[i]);
        if (row === undefined) {
          continue;
        }
        matched++;
        EasTimetableImporter.fillCourseFromRow(unmatched[i], row, false);
      }
    }
    hilog.info(DOMAIN, TAG, 'legacy attributes matched=%{public}d/%{public}d conflicts=%{public}d',
      matched, courses.length, conflicted.size);
    return matched;
  }

  private static fillCourseFromRow(course: EasCourseItem, row: LegacyCourseAttributes, conflicted: boolean): void {
    if (course.courseProperty.trim().length === 0) {
      course.courseProperty = row.property;
    }
    if (course.courseCategory.trim().length === 0) {
      course.courseCategory = row.category;
    }
    if (course.assessMethod.trim().length === 0 && !conflicted) {
      course.assessMethod = row.assessMethod;
    }
    if (course.credit <= 0 && row.credit > 0) {
      course.credit = row.credit;
    }
    if (course.code.trim().length === 0) {
      course.code = row.code;
    }
  }

  private static joinDistinct(current: string, extra: string): string {
    const value: string = extra.trim();
    if (value.length === 0 || current.split('/').indexOf(value) >= 0) {
      return current;
    }
    return current.length > 0 ? current + '/' + value : value;
  }

  private static hasSubjectTypeHint(course: EasCourseItem): boolean {
    return course.courseProperty.trim().length > 0 ||
      course.courseCategory.trim().length > 0 ||
      course.assessMethod.trim().length > 0 ||
      course.selectionCategory.trim().length > 0;
  }

  private static normalizeTypeText(value: string): string {
    return value.replace(/[\s\u00a0：:，,;；（）()]/g, '').trim();
  }

  /** 默认作息结构，供导入页显示和编辑时使用。 */
  static scheduleStructure(campus: EasCampus = EasCampus.BENBU): EasTimePeriodInDay[] {
    if (campus === EasCampus.WEIHAI) {
      return EasTimetable.getWeihaiTimeStructure();
    }
    if (campus === EasCampus.SHENZHEN) {
      return EasTimetable.getDefaultTimeStructure();
    }
    return EasTimetable.getBenbuTimeStructure();
  }

  /** Preserve a saved date only when the calendar is unavailable, and report that fallback. */
  static async loadStartDate(rdb: RdbHelper, provider: EasDataProvider, session: EasSession,
    term: EasTermItem): Promise<EasTermStartResult> {
    const out: EasTermStartResult = new EasTermStartResult();
    const remote: number | undefined = await provider.getStartDate(session, term);
    if (remote !== undefined && Number.isFinite(remote) && remote > 0) {
      out.startTime = EasTimetable.mondayMsOf(remote);
      return out;
    }
    const saved: EasTimetable | undefined = await rdb.getTimetableByEasCode(
      EasTimetableImporter.timetableCode(session, term));
    if (saved !== undefined && Number.isFinite(saved.startTime) && saved.startTime > 0) {
      const monday: number = EasTimetable.mondayMsOf(saved.startTime);
      if (monday === EasTimetableImporter.legacyAutumnStart(term)) {
        // 早期版本推算出的默认值，不是校历日期；沿用会让错误日期一直留下去，改由用户手动选择。
        hilog.warn(DOMAIN, TAG, 'ignore legacy autumn start term=%{public}s', term.getCode());
        return out;
      }
      out.startTime = monday;
      out.fromSaved = true;
    }
    return out;
  }

  /**
   * 0.1.0 版在没有校历时把秋季学期开学日推算成 9 月第二个周一（2026 年为 9 月 14 日）。
   * 只对秋季学期（学期代码 1）返回该日期，其他学期返回 0。
   */
  static legacyAutumnStart(term: EasTermItem): number {
    const years: RegExpExecArray | null = /^(\d{4})-\d{4}$/.exec(term.yearCode);
    if (years === null || Number(term.termCode) !== 1) {
      return 0;
    }
    const date: Date = new Date(Number(years[1]), 8, 1, 0, 0, 0, 0);
    const firstDay: number = date.getDay() === 0 ? 7 : date.getDay();
    date.setDate(1 + ((8 - firstDay) % 7) + 7);
    return date.getTime();
  }
}

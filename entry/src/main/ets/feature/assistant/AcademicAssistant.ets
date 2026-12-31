import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { CreditGoalStore } from '../credit/CreditGoalStore';
import { CreditService, creditErrorMessage } from '../credit/CreditService';
import { aggregateLocalCredits, creditTypeName } from '../credit/LocalCreditData';
import { WeihaiPlanService, WeihaiStudyPlan } from '../credit/WeihaiStudyPlan';
import { EasApiClient } from '../eas/EasApiClient';
import { EasDataProvider } from '../eas/EasDataProvider';
import { EasCampus, EasSession } from '../eas/EasSession';
import { EasSessionStore } from '../eas/EasSessionStore';
import { ScoreService } from '../eas/ScoreService';
import { ScoreTestType, scoreErrorMessage } from '../eas/data/ScoreData';
import { ScoreHistory } from '../eas/data/ScoreHistory';
import { EasTermItem } from '../eas/model/EasModels';
import { TimetableHistoryAccount } from '../timetable/data/TimetableHistoryAccount';
import { TimetableSelectionStore } from '../timetable/data/TimetableSelectionStore';

type AcademicRecord = Record<string, Object>;

function normalized(value: string): string {
  return value.normalize('NFKC').replace(/\s/g, '').toLowerCase();
}

function pageNumber(value: Object | undefined, fallback: number): number {
  if (value === undefined || value === null || value === '') return fallback;
  if (typeof value === 'string' && /^\d+$/.test(value)) return Number(value);
  return typeof value === 'number' ? value : -1;
}

function invalid(message: string): AcademicRecord {
  return { 'status': 'invalid_params', 'message': message };
}

function unavailable(message: string): AcademicRecord {
  return { 'status': 'unavailable', 'message': message };
}

function loginRequired(): AcademicRecord {
  return { 'status': 'login_required', 'message': '请在 HITA 的“更多”中重新登录教务后再查询' };
}

class AcademicPage {
  scope: string;
  term: string = '';
  records: AcademicRecord[] = [];
  summary: AcademicRecord = {};
  notices: string[] = [];

  constructor(scope: string) {
    this.scope = scope;
  }

  result(action: string, session: EasSession, offset: number, limit: number): AcademicRecord {
    const records = this.records.slice(offset, offset + limit);
    const next = offset + records.length;
    const campus = session.campus === EasCampus.SHENZHEN ? '深圳' : session.campus === EasCampus.BENBU ? '本部' : '威海';
    return { 'status': 'success', 'action': action, 'campus': campus, 'scope': this.scope, 'term': this.term,
      'summary': this.summary, 'notices': this.notices, 'records': records, 'total': this.records.length,
      'returned': records.length, 'hasMore': next < this.records.length, 'nextOffset': next < this.records.length ? next : -1 };
  }
}

/** 仅投影用户所问的成绩或学分。不要向助手返回教务响应、身份、登录凭据或学分查询上下文。 */
export class AcademicAssistant {
  static async query(context: common.Context, params: AcademicRecord): Promise<AcademicRecord> {
    const action = params['action'];
    if (action !== 'grades' && action !== 'credits') return invalid('请选择成绩或学分查询');
    for (const key of ['keyword', 'status', 'term']) {
      const value = params[key];
      if (value !== undefined && value !== null && (typeof value !== 'string' || value.trim().length > 120)) {
        return invalid('请检查查询条件');
      }
    }
    const keyword = normalized(String(params['keyword'] ?? ''));
    const status = normalized(String(params['status'] ?? ''));
    const term = normalized(String(params['term'] ?? ''));
    const offset = pageNumber(params['offset'], 0);
    const limit = pageNumber(params['limit'], 10);
    if (!Number.isSafeInteger(offset) || offset < 0 || offset > 1000000 ||
      !Number.isSafeInteger(limit) || limit < 1 || limit > 50) return invalid('分页范围无效');
    if (status && (action !== 'grades' || (status !== 'midterm' && status !== 'final'))) {
      return invalid('仅成绩支持期末或期中筛选');
    }
    const store = EasSessionStore.getInstance();
    try {
      await store.init(context);
      const session = await store.loadPreferred();
      if (!session || !session.isLogin() || session.loginExpired) return loginRequired();
      const local = session.demoMode || session.campus === EasCampus.BENBU ||
        (session.campus === EasCampus.WEIHAI && session.getStudentType() !== '1');
      const current = ['', 'current', '本学期', '当前学期', '这学期'].includes(term);
      let page: AcademicPage | AcademicRecord;
      if (action === 'grades') {
        if (session.demoMode) return unavailable('演示账号没有真实教务成绩');
        if (status === 'midterm' && session.campus !== EasCampus.SHENZHEN && session.getStudentType() === '2') {
          return unavailable('当前研究生教务不单独提供期中成绩');
        }
        const selected = await AcademicAssistant.resolveTerm(session, current ? '' : term);
        if (!selected) return unavailable('教务学期列表中未找到该学期，请指定年份和季节');
        page = await AcademicAssistant.grades(session, selected, status === 'midterm', keyword);
      } else if (!local && session.campus === EasCampus.SHENZHEN) {
        // 深圳选课学期可能已提前切换，未指定学期时以学分接口返回的当前学期为准。
        const selected = current ? undefined : await AcademicAssistant.resolveTerm(session, term);
        if (!current && !selected) return unavailable('教务学期列表中未找到该学期，请指定年份和季节');
        page = await AcademicAssistant.shenzhen(session, selected, keyword);
      } else {
        if (!current) return invalid('当前校区不支持按历史学期查询学分进度');
        page = local ? await AcademicAssistant.local(context, session, keyword) :
          await AcademicAssistant.weihai(context, session, keyword);
      }
      // 请求期间切换教务账号或校区时丢弃旧结果，不读取或覆盖成绩变动提醒的基线。
      const latest = await store.loadPreferred();
      if (!latest || latest.loginExpired || !latest.isLogin()) return loginRequired();
      if (latest.campus !== session.campus || latest.sessionGeneration !== session.sessionGeneration ||
        latest.stuId !== session.stuId || latest.username !== session.username ||
        latest.getStudentType() !== session.getStudentType() || latest.demoMode !== session.demoMode) {
        return unavailable('教务账号已变化，请重新查询');
      }
      return page instanceof AcademicPage ? page.result(String(action), session, offset, limit) : page;
    } catch (error) {
      const detail = error instanceof Error ? error.message : '';
      const message = action === 'grades' ? scoreErrorMessage(detail) : creditErrorMessage(detail);
      if (/会话已过期|登录已过期|会话已失效|请先在/.test(message)) return loginRequired();
      return unavailable(message);
    }
  }

  private static async resolveTerm(session: EasSession, value: string): Promise<EasTermItem | undefined> {
    // 深圳选课系统常在期末提前切换至下学期，成绩需要按教学学期查。
    const provider = new EasDataProvider(new EasApiClient(false));
    const terms = session.campus === EasCampus.SHENZHEN ? await provider.getShenzhenTeachingTerms(session) :
      await provider.getAllTerms(session);
    if (!terms.length) throw new Error('未获取到学期列表');
    const current = terms.find(item => item.isCurrent) ?? terms[0];
    if (!value) return current;
    if (['上学期', '上一学期', 'previous', 'last'].includes(value)) {
      const ordered = ScoreHistory.terms(terms);
      const index = ordered.findIndex(item => item.equalsKey(current));
      return index > 0 ? ordered[index - 1] : undefined;
    }
    const label = value.replace(/年?([春夏秋冬])季?(学期)?$/, '$1');
    return terms.find(item => normalized(item.name) === value || item.getCode() === value ||
      ScoreHistory.label(item) === label);
  }

  private static async grades(session: EasSession, term: EasTermItem, midterm: boolean,
    keyword: string): Promise<AcademicPage | AcademicRecord> {
    const graduate = session.campus !== EasCampus.SHENZHEN && session.getStudentType() === '2';
    const type = graduate ? ScoreTestType.ALL : midterm ? ScoreTestType.MIDTERM : ScoreTestType.NORMAL;
    const result = await new ScoreService().query(session, term, type, false);
    if (graduate && result.summaryMessage.includes('未区分学期')) {
      return unavailable('教务未区分成绩学期，请在 HITA 的成绩管理中查看全部学期');
    }
    const page = new AcademicPage(graduate ? '研究生成绩' : midterm ? '期中成绩' : '期末成绩');
    page.term = term.name || ScoreHistory.label(term) || term.getCode();
    for (const item of result.items) {
      if (keyword && !normalized(item.courseName).includes(keyword) && !normalized(item.courseCode).includes(keyword)) continue;
      page.records.push({ 'courseName': item.courseName, 'courseCode': item.courseCode, 'score': item.displayScore() });
    }
    return page;
  }

  private static async shenzhen(session: EasSession, term: EasTermItem | undefined,
    keyword: string): Promise<AcademicPage | AcademicRecord> {
    const progress = await new CreditService(new EasApiClient(false)).query(session, term);
    const page = new AcademicPage('教务培养方案累计学分，分类与课组可能重叠');
    page.term = term?.name || progress.term;
    if (progress.completed !== undefined) page.summary['completed'] = progress.completed;
    if (progress.required !== undefined) page.summary['required'] = progress.required;
    if (progress.remaining !== undefined) page.summary['remaining'] = progress.remaining;
    if (progress.completed === undefined) page.notices.push('教务未返回累计已修学分');
    for (const item of progress.categories) {
      const name = [item.name, item.direction, item.language, item.nature].filter(v => !!v).join(' · ');
      if (!normalized(name).includes(keyword)) continue;
      const row: AcademicRecord = { 'category': name, 'required': item.required };
      if (item.remainingKnown) {
        row['completed'] = item.completed;
        row['remaining'] = item.remaining;
      }
      page.records.push(row);
    }
    // 课组只反映现在的进度，不能用于历史学期。
    if (progress.currentTerm === progress.term) {
      for (const group of progress.groups) {
        if (!group.name || group.name === '无' || !normalized(group.name).includes(keyword)) continue;
        const row: AcademicRecord = { 'group': group.name };
        if (group.required !== undefined) row['required'] = group.required;
        if (group.creditsKnown) row['completed'] = group.completed;
        if (group.requiredCourses !== undefined) row['requiredCourses'] = group.requiredCourses;
        if (group.countKnown) row['completedCourses'] = group.completedCourses;
        page.records.push(row);
      }
    }
    if (progress.notices.length) page.notices.push('部分教务信息未能读取，缺失项不能当作零');
    if (!page.records.length && !Object.keys(page.summary).length) return unavailable('未获取到相应学分进度');
    return page;
  }

  private static async weihai(context: common.Context, session: EasSession,
    keyword: string): Promise<AcademicPage | AcademicRecord> {
    let plan: WeihaiStudyPlan = await new WeihaiPlanService().query(session, () => true);
    const page = new AcademicPage('培养方案累计学分，按已匹配学分估算缺口，不代表毕业审核结果');
    let target = plan.target;
    if (!target || (plan.scoresReady && plan.outside.length)) {
      const goals = new CreditGoalStore();
      try {
        await goals.init(context);
        if (!target && session.sessionGeneration > 0) {
          target = await goals.planTarget(session.sessionGeneration.toString() + ':' + plan.profileKey);
        }
        if (plan.scoresReady && plan.outside.length) {
          const key = CreditGoalStore.claimKey(await TimetableHistoryAccount.key(session), plan.profileKey);
          plan = plan.withClaims(await goals.loadClaims(key));
        }
      } catch (_) {
        page.notices.push('本机目标或手动关联未完整读取');
      }
    }
    if (target) page.summary[plan.target ? 'required' : 'manualTarget'] = target;
    if (plan.scoresReady) {
      page.summary['earned'] = plan.earned;
      page.summary['matched'] = plan.matched;
      if (target) page.summary['estimatedRemaining'] = Math.max(0, Number((target - plan.matched).toFixed(2)));
      if (plan.applied.length) page.notices.push('方案匹配包含本机手动关联');
      if (plan.outside.length) page.notices.push('部分已通过课程尚未匹配培养方案');
      for (const category of plan.categories) {
        if (normalized(category).includes(keyword)) page.records.push({ 'earnedText': category });
      }
    } else {
      page.notices.push('期末成绩暂不可用，无法计算已获学分');
    }
    plan.groupTargets.forEach((required: number, group: string) => {
      if (required <= 0 || !normalized(group).includes(keyword)) return;
      const row: AcademicRecord = { 'group': group, 'required': required };
      if (plan.scoresReady) row['matched'] = plan.groupCredits.get(group) ?? 0;
      page.records.push(row);
    });
    if (!target) page.notices.push('暂未读取到明确的毕业学分目标');
    if (!plan.scoresReady && !target && !page.records.length) return unavailable('未获取到完整的期末成绩和毕业学分要求');
    return page;
  }

  private static async local(context: common.Context, session: EasSession, keyword: string): Promise<AcademicPage | AcademicRecord> {
    const db = RdbHelper.getInstance();
    await db.init(context);
    const selected = await TimetableSelectionStore.loadForQuery(context);
    if (!selected) return unavailable('请先在 HITA 选择课表以统计本地课程学分');
    // 快照与课表所属账号在同一事务中核对，避免把旧账号或其他学期一并统计。
    const snapshot = (await db.getTimetableHistory(selected)).current;
    const code = snapshot.timetable.code;
    if ((TimetableHistoryAccount.isSchool(code) && !code.startsWith(session.campus + ':')) ||
      session.demoMode !== code.startsWith('DEMO:') || await TimetableSelectionStore.loadForQuery(context) !== selected) {
      return unavailable('请先在 HITA 选择与教务账号对应的课表');
    }
    const local = aggregateLocalCredits(snapshot.subjects, new Map<string, number>());
    if (!local.count) return unavailable('当前课表没有可统计学分的课程');
    const page = new AcademicPage('当前课表预计学分，仅统计选课，不代表已获学分或毕业进度');
    page.summary['scheduled'] = local.credits;
    for (const item of local.categories) {
      const name = creditTypeName(item.type);
      if (normalized(name).includes(keyword)) page.records.push({ 'category': name, 'scheduled': item.credits });
    }
    return page;
  }
}

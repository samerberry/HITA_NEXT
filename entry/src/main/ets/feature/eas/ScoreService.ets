import { EasLegacyCourseCatalogParser as Catalog } from './data/EasLegacyCourseCatalogParser';
import { academicPages } from './data/WeihaiAcademic';
import { EasCampus, EasSession } from './EasSession';
import { BenbuGraduateData, isBenbuGraduate } from './data/BenbuGraduateData';
import { WeihaiGraduateRecords } from './data/WeihaiGraduateRecords';
import { isWeihaiGraduate } from './data/WeihaiGraduateTimetable';
import { DemoAccount } from './demo/DemoAccount';
import { EasApiClient, EasApiClientOptions, EasApiResponse, EasHttpMethod } from './EasApiClient';
import { EasCourseScoreItem, EasTermItem } from './model/EasModels';
import { EasCampusUrls, easWebLoginConfigFor } from './webLogin/EasWebLoginConfig';
import { isExpiredEasResponse } from './EasSessionStatus';
import { parseShenzhenWebScores } from './data/ShenzhenWebScores';
import { ScoreTestType, OfficialScoreSummary, legacyScoreRequest, parseLegacyScores,
  parseOfficialLegacySummary, parseOfficialShenzhenSummary } from './data/ScoreData';

export class ScoreQueryResult {
  items: EasCourseScoreItem[] = [];
  // 威海默认页可能已完整返回全学期成绩，供本次页面内的范围筛选和趋势复用。
  transcript?: EasCourseScoreItem[];
  summary: OfficialScoreSummary = new OfficialScoreSummary();
  summaryMessage: string = '';
}

interface ShenzhenScoreBody {
  xn: string;
  xq: string;
  kcmc: string | null;
  pylx: string;
  current: number;
  pageSize: number;
  cxbj?: string;
  xscjlb?: string | null;
  sffx?: string | null;
}

export class ScoreService {
  private api: EasApiClient = new EasApiClient();

  async weihaiTranscript(session: EasSession, term: EasTermItem, type: ScoreTestType,
    active: () => boolean = () => true, onTranscript?: (items: EasCourseScoreItem[]) => void): Promise<EasCourseScoreItem[]> {
    if (session.campus !== EasCampus.WEIHAI || session.getStudentType() !== '1' || DemoAccount.isSession(session)) {
      throw new Error('仅支持威海本科教务');
    }
    const spec = legacyScoreRequest(session.campus, term, type);
    if (!active()) throw new Error('成绩查询已取消');
    const first = type === ScoreTestType.RETAKE ? undefined : await this.request(session, spec.path);
    const filters = Catalog.parseFormFields(first?.body ?? '', type === ScoreTestType.CREDIT ? 'pageXnxqks' : 'pageXnxq');
    // On the Weihai portal a default GET can contain marks which disappear on filtered POSTs.
    const available = first ? parseLegacyScores(first.body, term, false, type === ScoreTestType.CREDIT, true) : undefined;
    const useFirst = !!available?.length && !!filters && !filters.get('pageXnxq') && !filters.get('pageXnxqks') &&
      !filters.get('pageXnxqjs') && !filters.get('pageKcmc') && !filters.get('pageBkcxbj') && !filters.get('pageSfjg');
    const fields = useFirst && filters ? filters : spec.fields;
    const pages = await academicPages(spec.path, fields, async (path: string, body: string): Promise<string> => {
      if (!active()) throw new Error('成绩查询已取消');
      return (await this.request(session, path, body)).body;
    }, useFirst ? first?.body : undefined);
    const items: EasCourseScoreItem[] = [];
    for (const page of pages) {
      const rows = parseLegacyScores(page, term, !useFirst && !!term.getCode(), type === ScoreTestType.CREDIT, true);
      if (!rows || (pages.length > 1 && !rows.length)) throw new Error('未识别到成绩表，请确认教务登录状态后重试');
      items.push(...rows);
    }
    if (!useFirst || !term.getCode()) return items;
    onTranscript?.(items);
    return items.filter((item: EasCourseScoreItem) => {
      if (Catalog.matchesTerm(item.termName, term)) return true;
      const short = /^(\d{4})年?([秋春夏冬])/.exec(item.termName.trim());
      if (!short) return false;
      const index = '秋春夏冬'.indexOf(short[2]);
      return term.termCode === String(index + 1) &&
        short[1] === (index === 0 ? term.yearCode.slice(0, 4) : term.yearCode.slice(-4));
    });
  }

  async query(session: EasSession, term: EasTermItem, type: ScoreTestType,
    includeSummary: boolean = true): Promise<ScoreQueryResult> {
    if (DemoAccount.isSession(session)) return new ScoreQueryResult();
    const result = new ScoreQueryResult();
    if (isWeihaiGraduate(session)) {
      result.items = await new WeihaiGraduateRecords(this.api).grades(session, term);
      result.summaryMessage = '教务未提供官方统计';
      return result;
    }
    if (isBenbuGraduate(session)) {
      const grades = await new BenbuGraduateData(this.api).grades(session, term);
      result.items = grades.items;
      result.summaryMessage = BenbuGraduateData.isAllTermsOption(term) ? '已显示全部已公布研究生成绩' :
        (grades.includesAllTerms ? '教务成绩表未区分学期，已显示全部成绩' : '教务未提供官方统计');
      return result;
    }
    if (session.campus === EasCampus.SHENZHEN) {
      const midterm = type === ScoreTestType.MIDTERM;
      const body: ShenzhenScoreBody = {
        xn: term.yearCode, xq: term.termCode, kcmc: midterm ? '' : null,
        pylx: session.getStudentType(), current: 1, pageSize: 1000
      };
      if (!midterm) { body.cxbj = '-1'; body.xscjlb = null; body.sffx = null; }
      const response = await this.request(session, midterm ? '/cjgl/grcjcx/qzcjcx' : '/cjgl/grcjcx/grcjcx', JSON.stringify(body));
      const parsed = parseShenzhenWebScores(response.body, term);
      if (parsed === undefined || (parsed.code !== 0 && parsed.code !== 200)) throw new Error('成绩响应解析失败，请稍后重试');
      // An arbitrary successful JSON object must not become an empty transcript.
      const root = JSON.parse(response.body) as Record<string, Object>;
      const content = root['content'] as Record<string, Object>;
      if (!content || !Array.isArray(content['list'])) throw new Error('教务未返回有效成绩列表，请稍后重试');
      result.items = parsed.list;
    } else if (session.campus === EasCampus.WEIHAI) {
      result.items = await this.weihaiTranscript(session, term, type, () => true,
        (items: EasCourseScoreItem[]) => { result.transcript = items; });
    } else {
      const spec = legacyScoreRequest(session.campus, term, type);
      const pairs: string[] = [];
      spec.fields.forEach((value: string, key: string) => pairs.push(encodeURIComponent(key) + '=' + encodeURIComponent(value)));
      const response = await this.request(session, spec.path, pairs.join('&'));
      const items = parseLegacyScores(response.body, term);
      if (items === undefined) throw new Error('未识别到成绩表，请确认教务登录状态后重试');
      result.items = items;
    }
    if (!includeSummary || (type === ScoreTestType.MIDTERM && session.campus === EasCampus.WEIHAI)) return result;
    try {
      if (session.campus === EasCampus.SHENZHEN) {
        const response = await this.request(session, '/cjgl/grcjcx/getgpa', JSON.stringify({
          xn: term.yearCode, xq: term.termCode, pylx: session.getStudentType()
        }));
        result.summary = parseOfficialShenzhenSummary(response.body);
      } else {
        const response = await this.request(session, '/xfj/queryListXfj');
        result.summary = parseOfficialLegacySummary(response.body);
      }
      if (!result.summary.available()) result.summaryMessage = '教务未提供官方统计';
    } catch (_) {
      result.summaryMessage = '成绩已获取，官方统计暂不可用，可稍后刷新重试';
    }
    return result;
  }

  private async request(session: EasSession, path: string, body?: string): Promise<EasApiResponse> {
    const options = new EasApiClientOptions();
    options.method = body === undefined ? EasHttpMethod.GET : EasHttpMethod.POST;
    options.body = body ?? '';
    options.useCache = false;
    options.timeoutMs = 20000;
    const shenzhen = session.campus === EasCampus.SHENZHEN;
    options.extraHeaders.set('Content-Type', shenzhen ? 'application/json;charset=UTF-8' : 'application/x-www-form-urlencoded;charset=UTF-8');
    options.extraHeaders.set('Accept', shenzhen ? 'application/json' : 'text/html');
    if (shenzhen) {
      options.shenzhenReadOnly = true;
      options.extraHeaders.set('RoleCode', '01');
      options.extraHeaders.set('X-Requested-With', 'XMLHttpRequest');
      options.extraHeaders.set('Referer', EasApiClient.joinUrl(session.webBaseUrl, '/cjgl/grcjcx'));
    } else if (session.campus === EasCampus.WEIHAI) {
      options.extraHeaders.set('Origin', EasCampusUrls.WEIHAI_BASE);
      options.extraHeaders.set('Referer', EasApiClient.joinUrl(EasCampusUrls.WEIHAI_EAS_PREFIX, path));
    }
    const response = await this.api.request(session, easWebLoginConfigFor(session.campus, session.getStudentType()), path, options);
    if (isExpiredEasResponse(response)) throw new Error('教务会话已过期，请在“更多”的教务账号中重新登录');
    if (response.statusCode < 200 || response.statusCode >= 300) throw new Error('成绩查询失败，请检查网络或稍后重试');
    return response;
  }
}

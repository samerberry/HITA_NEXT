import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasTimePeriodInDay } from '../../../common/model/timetable/TimetableModels';
import { BenbuExperimentService } from '../BenbuExperimentService';
import { EasApiClient, EasApiClientOptions, EasApiResponse, EasHttpMethod, EasUserAgentFallback } from '../EasApiClient';
import { EasCampus, EasSession } from '../EasSession';
import { EasSessionStore } from '../EasSessionStore';
import { benbuGraduateRedirectEvidence, expiredEvidence, isBenbuGcourseNoAuthPage, isExpiredEasResponse } from '../EasSessionStatus';
import { EasCourseItem, EasCourseScoreItem, EasTermItem } from '../model/EasModels';
import { easWebLoginConfigFor, EasCampusUrls } from '../webLogin/EasWebLoginConfig';
import { EasLegacyTimetableParser } from './EasLegacyTimetableParser';
import { parseLegacyScores } from './ScoreData';

const COURSE_ORIGIN: string = EasCampusUrls.GRADUATE_COURSE_BASE;
const TIMETABLE_ENTRY: string = '/yjsgl/outInterface/grkb';
const GRADE_ENTRY: string = '/yjsgl/outInterface/cjcx';
const GRADE_PAGE: string = '/xscjb/queryXscjbByXh';
const PROFILE: string = '/yjsgl/common/getXsJbxx?sf_request_type=ajax';
const COURSE_TIMETABLE_CURRENT: string = '/kbgl/queryXsckcb';
const COURSE_TIMETABLE_HISTORY: string = '/kbgl/queryXsckcbyy';
const COURSE_TIMETABLE_REFERER: string = '/kbgl/queryxskbxsy';
const TAG: string = 'HitaBenbuGrad';
const DOMAIN: number = 0x0000;
const DAYS: string[] = ['MON', 'TUES', 'WED', 'THUR', 'FRI', 'SAT', 'SUN'];
const SEASONS: string[] = ['秋', '春', '夏', '冬'];
const ORDINALS: string[] = ['一', '二', '三', '四'];
const APP_SCOPED_COOKIES: Set<string> = new Set<string>([
  'jsessionid', 'session', 'phpsessid', 'asp.net_sessionid', 'route', 'serverid'
]);

type BenbuRow = Record<string, Object>;

class GcourseAuthBounce extends Error {
  readonly url: string;
  readonly response: EasApiResponse;

  constructor(url: string, response: EasApiResponse) {
    super('教务会话已失效，请重新登录');
    this.url = url;
    this.response = response;
  }
}

export class BenbuGcourseBridgeNeededError extends Error {
  constructor(message: string = '需要通过网页通道完成课程系统 VPN 验证') {
    super(message);
    this.name = 'BenbuGcourseBridgeNeededError';
  }
}

export function isBenbuGraduate(session: EasSession): boolean {
  return session.campus === EasCampus.BENBU && session.getStudentType() === '2';
}

export class BenbuGraduateScores {
  items: EasCourseScoreItem[] = [];
  includesAllTerms: boolean = false;
}

export class BenbuGraduateData {
  static readonly ALL_TERM_CODE: string = 'ALL';
  static readonly PROFILE_PATH: string = PROFILE;
  static readonly TIMETABLE_ENTRY: string = TIMETABLE_ENTRY;
  static readonly GRADE_ENTRY: string = GRADE_ENTRY;
  static readonly GRADE_PAGE: string = GRADE_PAGE;
  static readonly COURSE_TIMETABLE_CURRENT: string = COURSE_TIMETABLE_CURRENT;
  static readonly COURSE_TIMETABLE_HISTORY: string = COURSE_TIMETABLE_HISTORY;
  private readonly api: EasApiClient;

  constructor(api: EasApiClient) {
    this.api = api;
  }

  async verify(session: EasSession, timeoutMs: number): Promise<EasApiResponse> {
    return this.portal(session, PROFILE, EasHttpMethod.POST, timeoutMs);
  }

  /** 登录收尾直接实测本部研究生个人基本信息接口，并合并响应 Set-Cookie。 */
  static async verifyLogin(cookies: Map<string, string>, timeoutMs: number = 10000): Promise<EasApiResponse> {
    const headers: Map<string, string> = BenbuGraduateData.portalHeaders(true);
    const cookieHeader: string = EasSession.buildCookieHeader(cookies);
    if (cookieHeader.length > 0) headers.set('Cookie', cookieHeader);
    const response: EasApiResponse = await EasApiClient.doHttp(EasCampusUrls.GRADUATE_BASE + PROFILE,
      EasHttpMethod.POST, headers, '', timeoutMs, false, false);
    if (BenbuGraduateData.studentId(response).length > 0 && response.cookies.length > 0) {
      BenbuExperimentService.mergeCookies(cookies, response.cookies);
    }
    return response;
  }

  /** 提取除应用会话外的全部 VPN 网关凭据（sdp_user_token、TWFID 等），避免跨子系统丢失网关授权。 */
  static extractGatewayCookies(source: Map<string, string>): Map<string, string> {
    const out: Map<string, string> = new Map<string, string>();
    source.forEach((value: string, key: string) => {
      if (EasSession.isNotBlank(key) && EasSession.isNotBlank(value) &&
        !APP_SCOPED_COOKIES.has(key.trim().toLowerCase())) {
        out.set(key, value);
      }
    });
    return out;
  }

  static studentId(response: EasApiResponse): string {
    try {
      const root = JSON.parse(response.body) as BenbuRow;
      const module = root['module'] as BenbuRow;
      const identity = module['data'] as BenbuRow;
      const studentId: string = String(identity['XH'] ?? '').trim();
      return root['isSuccess'] === true && /^[A-Za-z0-9-]{4,32}$/.test(studentId) ? studentId : '';
    } catch (_) {
      return '';
    }
  }

  static async verifiedWebStudent(session: EasSession, browser: Map<string, string>): Promise<string> {
    if (!isBenbuGraduate(session) || session.demoMode || !EasSession.cookieValue(browser, 'JSESSIONID')) return '';
    try {
      const expected = session.stuId.trim() ||
        BenbuGraduateData.studentId(await BenbuGraduateData.verifyLogin(EasSession.copyMap(session.webCookies)));
      if (!expected) return '';
      const actual = BenbuGraduateData.studentId(await BenbuGraduateData.verifyLogin(browser));
      return actual === expected ? expected : '';
    } catch (_) {
      return '';
    }
  }

  static studentName(response: EasApiResponse): string {
    try {
      const root = JSON.parse(response.body) as BenbuRow;
      const module = root['module'] as BenbuRow;
      const identity = module['data'] as BenbuRow;
      return root['isSuccess'] === true ? String(identity['XM'] ?? '').trim() : '';
    } catch (_) {
      return '';
    }
  }

  async terms(session: EasSession): Promise<EasTermItem[]> {
    const response: EasApiResponse = await this.portal(session, '/yjsgl/common/getSemester', EasHttpMethod.POST);
    BenbuGraduateData.expectPortalSession(response);
    const terms: EasTermItem[] = response.statusCode === 200 ? BenbuGraduateData.parseTerms(response.body) : [];
    if (terms.length === 1) {
      terms[0].isCurrent = true;
    }
    if (terms.length > 1 && terms.some((term: EasTermItem): boolean => term.isCurrent)) return terms;
    // 若门户未返回学期，先核验 yjsgl 会话真伪，避免把“会话已过期”误报成“未获取到学期”
    if (terms.length === 0) {
      const profileCheck: EasApiResponse = await this.verify(session, 10000);
      if (BenbuGraduateData.isAuthFailure(profileCheck) || BenbuGraduateData.studentId(profileCheck).length === 0) {
        throw new Error('教务会话已失效，请重新登录');
      }
    }
    try {
      const page: string = await this.loadTimetableEntryHtml(session);
      const options: EasTermItem[] = EasLegacyTimetableParser.parseTermsBySelect(page, 'xnxq');
      if (options.length > 0) {
        const officialCurrent: EasTermItem | undefined = terms.find((term: EasTermItem): boolean => term.isCurrent);
        for (const option of options) {
          if (officialCurrent !== undefined) option.isCurrent = officialCurrent.equalsKey(option);
        }
        for (const term of terms) {
          if (!options.some((item: EasTermItem): boolean => term.equalsKey(item))) options.push(term);
        }
        if (options.length === 1) options[0].isCurrent = true;
        return options;
      }
    } catch (error) {
      // 门户已返回有效当前学期时，不因 gcourse 临时受限或 VPN 校验跳转阻断学期加载。
      if (terms.length > 0) return terms;
      throw error instanceof Error ? error : new Error(String(error));
    }
    if (terms.length > 0) return terms;
    throw new Error('未获取到本部研究生学期');
  }

  /** 当门户与 gcourse 受 VPN 网页校验临时阻断时，构造近 3 个常用学期供网页通道同步使用。 */
  static fallbackTerms(): EasTermItem[] {
    const now: Date = new Date();
    const y: number = now.getFullYear();
    const m: number = now.getMonth() + 1;
    const makeTerm = (yearStart: number, code: string, isCurrent: boolean): EasTermItem => {
      const t: EasTermItem = new EasTermItem();
      t.yearCode = yearStart.toString() + '-' + (yearStart + 1).toString();
      t.yearName = t.yearCode + '学年';
      t.termCode = code;
      t.termName = SEASONS[Number(code) - 1] + '季学期';
      t.isCurrent = isCurrent;
      return t;
    };
    if (m >= 8) {
      return [makeTerm(y, '1', true), makeTerm(y - 1, '2', false), makeTerm(y - 1, '1', false)];
    }
    if (m >= 2) {
      return [makeTerm(y - 1, '2', true), makeTerm(y - 1, '1', false), makeTerm(y, '1', false)];
    }
    return [makeTerm(y - 1, '1', true), makeTerm(y - 1, '2', false), makeTerm(y - 2, '2', false)];
  }

  static allTermsOption(): EasTermItem {
    const t: EasTermItem = new EasTermItem();
    t.yearCode = BenbuGraduateData.ALL_TERM_CODE;
    t.yearName = '全部学期';
    t.termCode = '';
    t.termName = '';
    t.isCurrent = true;
    return t;
  }

  static isAllTermsOption(term: EasTermItem | undefined): boolean {
    return term !== undefined && term.yearCode === BenbuGraduateData.ALL_TERM_CODE;
  }

  async courses(session: EasSession, term: EasTermItem): Promise<EasCourseItem[]> {
    const id: string = await this.identity(session);
    const primaryPath: string = BenbuGraduateData.timetablePath(id, term, term.isCurrent);
    const fallbackPath: string = BenbuGraduateData.timetablePath(id, term, !term.isCurrent);

    for (let attempt: number = 0; attempt < 2; attempt++) {
      // 路径 A：优先复用登录/上次桥接缓存的 gcourse 会话直接拉取课表，零跨主机跳转
      if (BenbuGraduateData.hasGcourseSession(session)) {
        const warm: Map<string, string> = BenbuGraduateData.warmGcourseCookies(session);
        const direct: EasApiResponse = await this.coursePageRaw(primaryPath, warm, COURSE_TIMETABLE_REFERER);
        if (direct.statusCode >= 200 && direct.statusCode < 300 && !BenbuGraduateData.isAuthFailure(direct)) {
          try {
            const parsed: EasCourseItem[] = BenbuGraduateData.parseTimetable(direct.body);
            if (parsed.length > 0) return parsed;
            const alt: EasApiResponse = await this.coursePageRaw(fallbackPath, warm, COURSE_TIMETABLE_REFERER);
            if (alt.statusCode >= 200 && alt.statusCode < 300 && !BenbuGraduateData.isAuthFailure(alt)) {
              try {
                const altParsed: EasCourseItem[] = BenbuGraduateData.parseTimetable(alt.body);
                if (altParsed.length > 0) return altParsed;
              } catch (_) {}
            }
            return parsed;
          } catch (_) {
            // 返回非预期页时回退到重新桥接
          }
        }
      }
      // 路径 B：保留全部 VPN 网关凭据从 yjsgl 桥接至 gcourse
      const cookies: Map<string, string> = new Map<string, string>();
      try {
        await this.bridge(session, TIMETABLE_ENTRY, cookies);
        const body: string = await this.coursePage(primaryPath, cookies, COURSE_TIMETABLE_REFERER);
        await this.persistGcourseCookies(session, cookies);
        const parsed: EasCourseItem[] = BenbuGraduateData.parseTimetable(body);
        if (parsed.length > 0) return parsed;
        try {
          const altBody: string = await this.coursePage(fallbackPath, cookies, COURSE_TIMETABLE_REFERER);
          const altParsed: EasCourseItem[] = BenbuGraduateData.parseTimetable(altBody);
          if (altParsed.length > 0) return altParsed;
        } catch (_) {}
        return parsed;
      } catch (error) {
        if (error instanceof GcourseAuthBounce) {
          if (attempt === 0 && await this.trySilentRenewal(session, 'gcourse timetable bridge')) {
            continue;
          }
          await this.handleGcourseBounce(session, error);
        }
        throw error instanceof Error ? error : new Error(String(error));
      }
    }
    throw new Error('本部研究生课程系统连接失败，请稍后重试');
  }

  private static timetablePath(studentId: string, term: EasTermItem, current: boolean): string {
    return (current ? COURSE_TIMETABLE_CURRENT : COURSE_TIMETABLE_HISTORY) +
      '?xh=' + encodeURIComponent(studentId) +
      '&xnxq=' + encodeURIComponent(term.getCode()) + (current ? '&ys=1' : '');
  }

  async grades(session: EasSession, term: EasTermItem): Promise<BenbuGraduateScores> {
    const id: string = await this.identity(session);
    const query: string = '?xh=' + encodeURIComponent(id);
    let items: EasCourseScoreItem[] | undefined = undefined;

    for (let attempt: number = 0; attempt < 2 && items === undefined; attempt++) {
      // 路径 A：优先复用已打通的 gcourse 会话直接读取成绩页
      if (BenbuGraduateData.hasGcourseSession(session)) {
        const warm: Map<string, string> = BenbuGraduateData.warmGcourseCookies(session);
        const direct: EasApiResponse = await this.coursePageRaw(GRADE_PAGE + query, warm, GRADE_PAGE);
        if (direct.statusCode >= 200 && direct.statusCode < 300 && !BenbuGraduateData.isAuthFailure(direct)) {
          const parsed: EasCourseScoreItem[] | undefined = parseLegacyScores(direct.body, term, false);
          if (parsed !== undefined) {
            items = parsed;
            break;
          }
        }
      }
      // 路径 B：从 yjsgl/outInterface/cjcx 桥接进入成绩系统
      const cookies: Map<string, string> = new Map<string, string>();
      try {
        const entry: string = await this.bridge(session, GRADE_ENTRY + query, cookies);
        items = parseLegacyScores(entry, term, false);
        if (items === undefined) {
          items = parseLegacyScores(await this.coursePage(GRADE_PAGE + query, cookies, GRADE_PAGE), term, false);
        }
        if (items !== undefined) {
          await this.persistGcourseCookies(session, cookies);
        }
        break;
      } catch (error) {
        if (error instanceof GcourseAuthBounce) {
          if (attempt === 0 && await this.trySilentRenewal(session, 'gcourse grades bridge')) {
            continue;
          }
          await this.handleGcourseBounce(session, error);
        }
        throw error instanceof Error ? error : new Error(String(error));
      }
    }

    if (items === undefined) throw new BenbuGcourseBridgeNeededError('课程系统需要通过网页通道同步凭据');
    return BenbuGraduateData.filterScoresForTerm(items, term);
  }

  static filterScoresForTerm(items: EasCourseScoreItem[], term: EasTermItem): BenbuGraduateScores {
    const result: BenbuGraduateScores = new BenbuGraduateScores();
    if (items.length === 0) return result;
    if (BenbuGraduateData.isAllTermsOption(term)) {
      result.includesAllTerms = true;
      const published: EasCourseScoreItem[] = items.filter((item: EasCourseScoreItem): boolean =>
        item.finalScoresText.trim().length > 0 || item.termName.trim().length > 0);
      result.items = published.length > 0 ? published : items;
      return result;
    }
    if (items.every((item: EasCourseScoreItem): boolean => item.termName.trim().length === 0)) {
      result.includesAllTerms = true;
      result.items = items;
      return result;
    }
    let recognizedTerms: number = 0;
    let unrecognizedNonEmpty: number = 0;
    for (const item of items) {
      const rawTerm: string = item.termName.trim();
      // 未出分/在修课程常见空成绩学期单元格，跳过而不阻断整张成绩单展示。
      if (rawTerm.length === 0) continue;
      const code: string = BenbuGraduateData.gradeTerm(rawTerm);
      if (code.length === 0) {
        unrecognizedNonEmpty++;
        continue;
      }
      recognizedTerms++;
      if (BenbuGraduateData.matchesTerm(code, term)) {
        result.items.push(item);
      }
    }
    if (recognizedTerms === 0 && unrecognizedNonEmpty > 0) {
      throw new Error('本部研究生成绩缺少可识别的学期，请到研究生系统核对');
    }
    return result;
  }

  static matchesTerm(code: string, term: EasTermItem): boolean {
    if (code === term.getCode()) return true;
    // Compact numeric codes use the academic start year. Calendar labels are expanded in gradeTerm.
    return code === term.yearCode.substring(0, 4) + term.termCode;
  }

  static gradeTerm(label: string): string {
    const trimmed: string = label.trim();
    if (trimmed.length === 0) return '';
    // 兼容“获得成绩时间”列中的日期格式（如 2026-01-15 / 2026.06 / 2026/09/01）
    const dateMatch: RegExpExecArray | null = /^(\d{4})[-./](\d{1,2})(?:[-./]\d{1,2})?$/.exec(trimmed);
    if (dateMatch !== null) {
      const yearNum: number = Number(dateMatch[1]);
      const monthNum: number = Number(dateMatch[2]);
      if (monthNum >= 9 && monthNum <= 12) return yearNum.toString() + '-' + (yearNum + 1).toString() + '1';
      if (monthNum === 1) return (yearNum - 1).toString() + '-' + yearNum.toString() + '1';
      if (monthNum >= 2 && monthNum <= 6) return (yearNum - 1).toString() + '-' + yearNum.toString() + '2';
      if (monthNum === 7 || monthNum === 8) return (yearNum - 1).toString() + '-' + yearNum.toString() + '3';
    }
    const value: string = trimmed.replace(/[\s学年期]/g, '').replace(/[—－–]/g, '-')
      .replace(/^(\d{4}-\d{4})[(（]([1-4])[)）]$/, '$1$2')
      .replace(/^(\d{4}-\d{4})-([1-4])$/, '$1$2')
      .replace(/^(\d{4})-([1-4])$/, '$1$2')
      .replace(/^(\d{4})(?=\d{4}[1-4]$)/, '$1-').replace(/寒/g, '冬');
    const code: RegExpExecArray | null = /^(\d{4}(?:-\d{4})?)([1-4])$/.exec(value);
    if (code !== null) return code[1] + code[2];
    const year: RegExpExecArray | null = /^(\d{4}(?:-\d{4})?)/.exec(value);
    if (year === null) return '';
    const season: number = SEASONS.findIndex((name: string): boolean => value.includes(name));
    const ordinal: number = ORDINALS.findIndex((name: string): boolean => value.includes('第' + name));
    const term: number = season >= 0 ? season : ordinal;
    if (year[1].length === 4 && season >= 0) {
      const start = Number(year[1]) - (season === 0 ? 0 : 1);
      return String(start) + '-' + String(start + 1) + String(season + 1);
    }
    return term < 0 ? '' : year[1] + (term + 1).toString();
  }

  private async loadTimetableEntryHtml(session: EasSession): Promise<string> {
    for (let attempt: number = 0; attempt < 2; attempt++) {
      if (BenbuGraduateData.hasGcourseSession(session)) {
        const warm: Map<string, string> = BenbuGraduateData.warmGcourseCookies(session);
        const direct: EasApiResponse = await this.coursePageRaw(COURSE_TIMETABLE_REFERER, warm, COURSE_TIMETABLE_REFERER);
        if (direct.statusCode >= 200 && direct.statusCode < 300 && !BenbuGraduateData.isAuthFailure(direct) &&
          EasLegacyTimetableParser.parseTermsBySelect(direct.body, 'xnxq').length > 0) {
          return direct.body;
        }
      }
      const cookies: Map<string, string> = new Map<string, string>();
      try {
        const html: string = await this.bridge(session, TIMETABLE_ENTRY, cookies);
        await this.persistGcourseCookies(session, cookies);
        return html;
      } catch (error) {
        if (error instanceof GcourseAuthBounce) {
          if (attempt === 0 && await this.trySilentRenewal(session, 'gcourse terms bridge')) {
            continue;
          }
          await this.handleGcourseBounce(session, error);
        }
        throw error instanceof Error ? error : new Error(String(error));
      }
    }
    throw new Error('本部研究生课程系统连接失败，请稍后重试');
  }

  /**
   * 跨子系统桥接 gcourse 受阻时，若为 VPN 校验跳转或 yjsgl 主会话本身依然有效，
   * 交给前端 ArkWeb 网页通道完成桥接，绝不误把有效的 yjsgl 账号标成已过期。
   */
  private async handleGcourseBounce(session: EasSession, error: GcourseAuthBounce): Promise<never> {
    if (BenbuGraduateData.isVpnVerifyFailure(error.response)) {
      throw new BenbuGcourseBridgeNeededError('需要通过网页通道完成课程系统 VPN 验证');
    }
    try {
      const check: EasApiResponse = await this.verify(session, 8000);
      if (!BenbuGraduateData.isAuthFailure(check) && BenbuGraduateData.studentId(check).length > 0) {
        throw new BenbuGcourseBridgeNeededError('课程系统需要通过网页通道同步凭据');
      }
    } catch (verifyErr) {
      if (verifyErr instanceof BenbuGcourseBridgeNeededError) {
        throw verifyErr;
      }
    }
    await EasApiClient.recordAuthFailure(session, error.url, error.response);
    throw new Error('教务会话已失效，请重新登录');
  }

  private async identity(session: EasSession): Promise<string> {
    const response: EasApiResponse = await this.verify(session, 20000);
    BenbuGraduateData.expectPortalOk(response);
    const id: string = BenbuGraduateData.studentId(response);
    if (id.length === 0) throw new Error('未获取到本部研究生账号信息，请重新登录');
    return id;
  }

  private async portal(session: EasSession, path: string, method: EasHttpMethod,
    timeoutMs: number = 20000): Promise<EasApiResponse> {
    const options: EasApiClientOptions = new EasApiClientOptions();
    options.method = method;
    options.timeoutMs = timeoutMs;
    options.useCache = false;
    options.followRedirects = false;
    options.extraHeaders = BenbuGraduateData.portalHeaders(method === EasHttpMethod.POST);
    const resp: EasApiResponse = await this.api.request(session,
      easWebLoginConfigFor(session.campus, session.getStudentType()), path, options);
    if (resp.cookies && resp.cookies.length > 0 && !BenbuGraduateData.isAuthFailure(resp)) {
      BenbuExperimentService.mergeCookies(session.webCookies, resp.cookies);
    }
    return resp;
  }

  private async bridge(session: EasSession, entry: string, cookies: Map<string, string>): Promise<string> {
    let response: EasApiResponse = await this.portal(session, entry, EasHttpMethod.GET);
    let base: string = EasCampusUrls.GRADUATE_BASE;
    let currentUrl: string = EasCampusUrls.GRADUATE_BASE + entry;
    // 隔离 yjsgl 与 gcourse 的应用 JSESSIONID，同时保留全部 VPN 网关凭据（sdp_user_token、TWFID 等）
    BenbuGraduateData.extractGatewayCookies(session.gcourseCookies).forEach((value: string, key: string) => {
      cookies.set(key, value);
    });
    BenbuGraduateData.extractGatewayCookies(session.webCookies).forEach((value: string, key: string) => {
      cookies.set(key, value);
    });
    const deadline: number = Date.now() + 20000;
    for (let i: number = 0; i < 8; i++) {
      if (i === 0) {
        if (BenbuGraduateData.isVpnVerifyFailure(response)) {
          throw new GcourseAuthBounce(currentUrl, response);
        }
        BenbuGraduateData.expectPortalSession(response);
      } else if (BenbuGraduateData.isAuthFailure(response)) {
        throw new GcourseAuthBounce(currentUrl, response);
      }
      if (response.statusCode < 300 || response.statusCode >= 400) {
        if (i === 0) {
          BenbuGraduateData.expectPortalOk(response);
        } else {
          BenbuGraduateData.expectCourseStatus(response);
        }
        if (base !== COURSE_ORIGIN) {
          const jsTarget: string = BenbuGraduateData.extractHtmlRedirect(response.body);
          if (jsTarget.startsWith(COURSE_ORIGIN + '/')) {
            base = COURSE_ORIGIN;
            currentUrl = jsTarget;
            const remaining: number = deadline - Date.now();
            if (remaining <= 0) break;
            const headers: Map<string, string> = BenbuGraduateData.headers(false);
            headers.set('Cookie', EasSession.buildCookieHeader(cookies));
            response = await EasApiClient.doHttp(jsTarget, EasHttpMethod.GET, headers, '', remaining, false, false);
            BenbuExperimentService.mergeCookies(cookies, response.cookies);
            continue;
          }
          throw new Error('本部研究生课程系统连接失败，请稍后重试');
        }
        if (isBenbuGcourseNoAuthPage(response)) {
          throw new GcourseAuthBounce(currentUrl, response);
        }
        return response.body;
      }
      const location: string = BenbuGraduateData.secureBridgeLocation(response.location);
      if (!location) break;
      let destination: string = '';
      if (location === COURSE_ORIGIN || location.startsWith(COURSE_ORIGIN + '/')) {
        base = COURSE_ORIGIN;
        destination = location === COURSE_ORIGIN ? COURSE_ORIGIN + '/' : location;
      } else if (location === EasCampusUrls.GRADUATE_BASE || location.startsWith(EasCampusUrls.GRADUATE_BASE + '/')) {
        base = EasCampusUrls.GRADUATE_BASE;
        destination = location === EasCampusUrls.GRADUATE_BASE ? EasCampusUrls.GRADUATE_BASE + '/' : location;
      } else if (/^\/(?![\/\\])/.test(location)) {
        destination = base + location;
      } else if (!/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(location) && !location.startsWith('//')) {
        destination = base + '/' + location;
      } else {
        break;
      }
      const remaining: number = deadline - Date.now();
      if (remaining <= 0) break;
      currentUrl = destination;
      const isCourseHop: boolean = base === COURSE_ORIGIN;
      const hopCookies: Map<string, string> = isCourseHop ? cookies : session.webCookies;
      const headers: Map<string, string> = isCourseHop ?
        BenbuGraduateData.headers(false) : BenbuGraduateData.portalHeaders(false);
      headers.set('Cookie', EasSession.buildCookieHeader(hopCookies));
      response = await EasApiClient.doHttp(destination, EasHttpMethod.GET, headers, '', remaining, false, false);
      if (isCourseHop) {
        BenbuExperimentService.mergeCookies(cookies, response.cookies);
      } else if (response.cookies.length > 0 && !BenbuGraduateData.isAuthFailure(response)) {
        BenbuExperimentService.mergeCookies(session.webCookies, response.cookies);
      }
    }
    throw new Error('本部研究生课程系统连接失败，请稍后重试');
  }

  private async coursePageRaw(path: string, cookies: Map<string, string>, referer: string): Promise<EasApiResponse> {
    const headers: Map<string, string> = BenbuGraduateData.headers(path.startsWith('/kbgl/'));
    headers.set('Referer', COURSE_ORIGIN + referer);
    headers.set('Cookie', EasSession.buildCookieHeader(cookies));
    const response: EasApiResponse = await EasApiClient.doHttp(COURSE_ORIGIN + path, EasHttpMethod.GET,
      headers, '', 20000, false, false);
    if (response.cookies.length > 0) {
      BenbuExperimentService.mergeCookies(cookies, response.cookies);
    }
    return response;
  }

  private async coursePage(path: string, cookies: Map<string, string>, referer: string): Promise<string> {
    const response: EasApiResponse = await this.coursePageRaw(path, cookies, referer);
    if (BenbuGraduateData.isAuthFailure(response)) {
      throw new GcourseAuthBounce(COURSE_ORIGIN + path, response);
    }
    BenbuGraduateData.expectCourseStatus(response);
    return response.body;
  }

  private async trySilentRenewal(session: EasSession, reason: string): Promise<boolean> {
    try {
      return await this.api.tryRelogin(session, reason);
    } catch (_) {
      return false;
    }
  }

  private async persistGcourseCookies(session: EasSession, cookies: Map<string, string>): Promise<void> {
    if (!EasSession.isNotBlank(EasSession.cookieValue(cookies, 'JSESSIONID'))) return;
    session.gcourseCookies = EasSession.copyMap(cookies);
    try {
      await EasSessionStore.getInstance().updateGcourseCookies(session);
    } catch (_) {
    }
  }

  private static hasGcourseSession(session: EasSession): boolean {
    return EasSession.isNotBlank(EasSession.cookieValue(session.gcourseCookies, 'JSESSIONID'));
  }

  private static warmGcourseCookies(session: EasSession): Map<string, string> {
    const merged: Map<string, string> = EasSession.copyMap(session.gcourseCookies);
    BenbuGraduateData.extractGatewayCookies(session.webCookies).forEach((value: string, key: string) => {
      if (!merged.has(key) || !EasSession.isNotBlank(merged.get(key))) {
        merged.set(key, value);
      }
    });
    return merged;
  }

  // 旧门户模板可能仍含 HTTP 地址。先校验固定应用源，保留路径与一次性参数，只通过 HTTPS 发送。
  private static secureBridgeLocation(raw: string): string {
    const location = raw.trim();
    if (/[\\\x00-\x20]/.test(location)) return '';
    if (!/^http:\/\//i.test(location)) return location;
    const upgraded = 'https:' + location.substring(5);
    return upgraded === COURSE_ORIGIN || upgraded.startsWith(COURSE_ORIGIN + '/') ||
      upgraded === EasCampusUrls.GRADUATE_BASE || upgraded.startsWith(EasCampusUrls.GRADUATE_BASE + '/') ? upgraded : '';
  }

  private static extractHtmlRedirect(html: string): string {
    const jsLoc: RegExpExecArray | null =
      /(?:window\.)?location(?:\.href)?\s*=\s*["'](https?:\/\/gcourse-hit-edu-cn\.vpn\.hit\.edu\.cn:1080\/[^"']+)["']/i.exec(html);
    if (jsLoc !== null) return BenbuGraduateData.secureBridgeLocation(jsLoc[1]);
    const jsCall: RegExpExecArray | null =
      /(?:location\.(?:replace|assign)|window\.open)\s*\(\s*["'](https?:\/\/gcourse-hit-edu-cn\.vpn\.hit\.edu\.cn:1080\/[^"']+)["']/i.exec(html);
    if (jsCall !== null) return BenbuGraduateData.secureBridgeLocation(jsCall[1]);
    const formAction: RegExpExecArray | null =
      /<form\b[^>]*action\s*=\s*["'](https?:\/\/gcourse-hit-edu-cn\.vpn\.hit\.edu\.cn:1080\/[^"']+)["']/i.exec(html);
    if (formAction !== null) return BenbuGraduateData.secureBridgeLocation(formAction[1]);
    const meta: RegExpExecArray | null =
      /<meta\b[^>]*content\s*=\s*["'][^"']*url\s*=\s*(https?:\/\/gcourse-hit-edu-cn\.vpn\.hit\.edu\.cn:1080\/[^"';\s]+)/i.exec(html);
    return meta !== null ? BenbuGraduateData.secureBridgeLocation(meta[1]) : '';
  }

  private static portalHeaders(ajaxPost: boolean): Map<string, string> {
    const headers: Map<string, string> = BenbuGraduateData.headers(ajaxPost);
    headers.set('Origin', EasCampusUrls.GRADUATE_BASE);
    headers.set('Referer', EasCampusUrls.GRADUATE_BASE + '/xs/index');
    if (ajaxPost) {
      headers.set('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
    }
    return headers;
  }

  private static headers(ajax: boolean): Map<string, string> {
    const headers: Map<string, string> = new Map<string, string>();
    headers.set('User-Agent', EasUserAgentFallback.value);
    headers.set('Accept', ajax ? 'application/json, text/plain, */*' : 'text/html,application/xhtml+xml,*/*');
    if (ajax) headers.set('X-Requested-With', 'XMLHttpRequest');
    return headers;
  }

  private static isAuthFailure(response: EasApiResponse): boolean {
    return benbuGraduateRedirectEvidence(response).length > 0 || isExpiredEasResponse(response);
  }

  /** 判断是否为深信服 VPN 主机校验引导（需交给 ArkWeb 浏览器通道，而非整套 yjsgl 账号失效）。 */
  static isVpnVerifyFailure(response: EasApiResponse): boolean {
    const redirectEv: string = benbuGraduateRedirectEvidence(response);
    if (redirectEv === 'vpn-verify-redirect') {
      return true;
    }
    const ev: string = expiredEvidence(response);
    return ev === 'vpn-verify-redirect' || ev === 'vpn-shortcut-bootstrap';
  }

  private static expectPortalSession(response: EasApiResponse): void {
    if (BenbuGraduateData.isAuthFailure(response)) {
      throw new Error('教务会话已失效，请重新登录');
    }
  }

  private static expectPortalOk(response: EasApiResponse): void {
    BenbuGraduateData.expectPortalSession(response);
    BenbuGraduateData.expectCourseStatus(response);
  }

  private static expectCourseStatus(response: EasApiResponse): void {
    if (response.statusCode === 0) throw new Error('本部研究生教务连接失败，请检查网络');
    if (response.statusCode < 200 || response.statusCode >= 300) throw new Error('本部研究生教务暂时无法提供查询');
  }

  static parseTerms(body: string): EasTermItem[] {
    const terms: Map<string, EasTermItem> = new Map<string, EasTermItem>();
    try {
      BenbuGraduateData.collectTerms(JSON.parse(body) as Object, terms, 0);
    } catch (_) {
      return [];
    }
    return Array.from(terms.values()).sort((a: EasTermItem, b: EasTermItem): number =>
      a.isCurrent === b.isCurrent ? b.getCode().localeCompare(a.getCode()) : a.isCurrent ? -1 : 1);
  }

  private static collectTerms(value: Object, out: Map<string, EasTermItem>, depth: number): void {
    if (!value || typeof value !== 'object' || depth > 6) return;
    if (Array.isArray(value)) {
      for (const row of value as Object[]) BenbuGraduateData.collectTerms(row, out, depth + 1);
      return;
    }
    const obj = value as BenbuRow;
    if (obj['isSuccess'] === false) return;
    const values: Object[] = Object.values(obj);
    const code: string = String(values.find((field: Object): boolean => /^\d{4}-\d{4}[1-4]$/.test(String(field))) ?? '');
    if (code.length > 0) {
      const term: EasTermItem = new EasTermItem();
      term.yearCode = code.substring(0, 9);
      term.yearName = term.yearCode + '学年';
      term.termCode = code.substring(9);
      term.termName = SEASONS[Number(term.termCode) - 1] + '季学期';
      const current: string = String(obj['current'] ?? obj['isCurrent'] ?? '').toLowerCase();
      term.isCurrent = current === 'true' || current === '1' ||
        values.some((field: Object): boolean => field === true ||
          (typeof field === 'string' && /当前|本学期/.test(String(field))));
      if (!out.has(code) || term.isCurrent) out.set(code, term);
    }
    for (const row of values) BenbuGraduateData.collectTerms(row, out, depth + 1);
  }

  static schedule(): EasTimePeriodInDay[] {
    const times: number[][] = [
      [8, 0, 8, 50], [8, 55, 9, 45], [10, 0, 10, 50], [10, 55, 11, 45],
      [14, 0, 14, 50], [14, 55, 15, 45], [16, 0, 16, 50], [16, 55, 17, 45],
      [18, 45, 19, 35], [19, 40, 20, 30], [20, 45, 21, 35], [21, 40, 22, 30]
    ];
    return times.map((time: number[]): EasTimePeriodInDay => EasTimePeriodInDay.ofHour(time[0], time[1], time[2], time[3]));
  }

  static parseTimetable(body: string): EasCourseItem[] {
    let raw: Object;
    try {
      raw = JSON.parse(body) as Object;
    } catch (_) {
      throw BenbuGraduateData.invalidTimetable();
    }
    const rows: Object[] | undefined = BenbuGraduateData.extractTimetableRows(raw, 0);
    if (rows === undefined) throw BenbuGraduateData.invalidTimetable();
    const result: EasCourseItem[] = [];
    const seen: Set<string> = new Set<string>();
    let recognizedPeriodRows: number = 0;
    let nonEmptyLines: number = 0;

    for (const row of rows as BenbuRow[]) {
      if (!row || typeof row !== 'object') continue;
      const period: number[] = BenbuGraduateData.parsePeriodSafe(String(row['JCMC'] ?? row['jcmc'] ?? ''));
      if (period.length !== 2) {
        // 跳过备注行、实践说明行、空表头行等非标准节次行，避免误伤整张课表
        continue;
      }
      recognizedPeriodRows++;
      for (let day: number = 0; day < DAYS.length; day++) {
        const cell: string = String(row[DAYS[day]] ?? row[DAYS[day].toLowerCase()] ?? '');
        if (cell.trim().length === 0) continue;
        const rawLines: string[] = cell.split(/<br\s*\/?>/gi);
        const cleanedLines: string[] = [];
        for (const rawLine of rawLines) {
          const content: string = EasLegacyTimetableParser.decodeHtml(rawLine.replace(/<[^>]*>/g, ''))
            .replace(/\u00a0/g, ' ')
            .trim()
            .replace(/【/g, '[')
            .replace(/】/g, ']');
          if (content.length === 0 || /^(?:-|—|无|暂无|null|undefined)$/i.test(content)) continue;
          // 某些课程被 <br> 拆成两行（上行课名/教师，下行直接以周次括号开头），自动合并回一行
          if (cleanedLines.length > 0 && !BenbuGraduateData.hasWeekBracket(cleanedLines[cleanedLines.length - 1]) &&
            BenbuGraduateData.startsWithWeekBracket(content)) {
            cleanedLines[cleanedLines.length - 1] = cleanedLines[cleanedLines.length - 1] + ' ' + content;
          } else {
            cleanedLines.push(content);
          }
        }
        for (const line of cleanedLines) {
          if (/^(?:备注|说明|注)\s*[:：]/.test(line)) continue;
          nonEmptyLines++;
          const outcome: BenbuLineParseOutcome = BenbuGraduateData.meetings(line, day + 1, period);
          if (outcome.disjointPeriod) {
            // A partial import could delete existing courses during synchronization.
            throw BenbuGraduateData.invalidTimetable();
          }
          for (const item of outcome.items) {
            const key: string = item.name + '|' + item.dayOfWeek.toString() + '|' + item.beginSection.toString() +
              '|' + item.sectionCount.toString() + '|' + item.weeks + '|' + item.classroom;
            if (!seen.has(key)) {
              seen.add(key);
              result.push(item);
            }
          }
        }
      }
    }
    if (rows.length > 0 && recognizedPeriodRows === 0) {
      throw BenbuGraduateData.invalidTimetable();
    }
    if (nonEmptyLines > 0 && result.length === 0) {
      hilog.warn(DOMAIN, TAG, 'Benbu timetable parsed 0 courses from %{public}d non-empty lines', nonEmptyLines);
      throw BenbuGraduateData.invalidTimetable();
    }
    return result;
  }

  private static extractTimetableRows(value: Object, depth: number): Object[] | undefined {
    if (!value || typeof value !== 'object' || depth > 3) return undefined;
    if (Array.isArray(value)) return value as Object[];
    const obj: BenbuRow = value as BenbuRow;
    const keys: string[] = ['data', 'rows', 'content', 'result', 'list'];
    for (let i: number = 0; i < keys.length; i++) {
      const nested: Object | undefined = obj[keys[i]];
      if (nested !== undefined && nested !== null) {
        const found: Object[] | undefined = BenbuGraduateData.extractTimetableRows(nested, depth + 1);
        if (found !== undefined) return found;
      }
    }
    return undefined;
  }

  /** 匹配周次片段，兼容 [1-16周]、[1-5周(单)]、[第1-8周] 以及 [1-16]周 / [1-16]单周 等形态。 */
  private static readonly WEEK_TOKEN_RE: RegExp =
    /\[([^\[\]]*周[^\[\]]*)\]|\[((?:第\s*)?\d{1,2}(?:[-~至到,，、\s]+\d{1,2})*(?:\s*(?:单|双))?)\]\s*(?:(单|双)?周(?:\s*[（(](单|双)[）)])?)/g;

  private static hasWeekBracket(text: string): boolean {
    BenbuGraduateData.WEEK_TOKEN_RE.lastIndex = 0;
    return BenbuGraduateData.WEEK_TOKEN_RE.test(text);
  }

  private static startsWithWeekBracket(text: string): boolean {
    const trimmed: string = text.trim();
    if (!trimmed.startsWith('[')) return false;
    BenbuGraduateData.WEEK_TOKEN_RE.lastIndex = 0;
    const m: RegExpExecArray | null = BenbuGraduateData.WEEK_TOKEN_RE.exec(trimmed);
    return m !== null && m.index === 0;
  }

  private static meetings(lineInput: string, day: number, period: number[]): BenbuLineParseOutcome {
    const out: BenbuLineParseOutcome = new BenbuLineParseOutcome();
    let line: string = lineInput.trim();
    let effectivePeriod: number[] = [period[0], period[1]];

    // 兼容末尾节次标记：[5,6]节、[5-6节]、[第5-6节] 等
    const clock: RegExpExecArray | null =
      /\[(?:第\s*)?(\d+(?:\s*[-,，]\s*\d+)?)\s*节?\](?:\s*节)?\s*[^\[\]◇周]*$/.exec(line);
    if (clock !== null) {
      const displayed: number[] = BenbuGraduateData.parsePeriodSafe(clock[1]);
      if (displayed.length === 2) {
        const overlaps: boolean = displayed[0] <= period[1] && displayed[1] >= period[0];
        if (!overlaps) {
          // 显式节次与所在行完全不相交（如第1-2节行出现[5,6]节），标记冲突
          if (line.includes('◇')) {
            out.disjointPeriod = true;
            return out;
          }
        } else {
          effectivePeriod = displayed;
          line = line.substring(0, clock.index).trim();
        }
      }
    }

    // 定位第一个真正的周次括号，避免被课名里的【必修】、[英文]等方括号干扰
    BenbuGraduateData.WEEK_TOKEN_RE.lastIndex = 0;
    const firstWeekMatch: RegExpExecArray | null = BenbuGraduateData.WEEK_TOKEN_RE.exec(line);
    if (firstWeekMatch === null || firstWeekMatch.index <= 0) {
      return out;
    }

    const headRaw: string = line.substring(0, firstWeekMatch.index).trim();
    const headParts: string[] = headRaw.split('◇')
      .map((s: string): string => s.trim())
      .filter((s: string): boolean => s.length > 0);
    if (headParts.length === 0) {
      return out;
    }
    const name: string = headParts[0].replace(/^\[[^\]]*\]\s*/, '').trim() || headParts[0];
    let teacher: string = headParts.length > 1 ? headParts[headParts.length - 1] : '';

    const tailRaw: string = line.substring(firstWeekMatch.index);
    const tailParts: string[] = tailRaw.split('◇');
    const scheduleBody: string = tailParts[0];
    let sharedRoom: string = '';
    if (tailParts.length > 1) {
      const trailingNonEmpty: string[] = tailParts.slice(1)
        .map((s: string): string => s.trim())
        .filter((s: string): boolean => s.length > 0);
      if (trailingNonEmpty.length > 0) {
        sharedRoom = trailingNonEmpty[0];
      }
    }

    // 提取所有周次片段及其后的教室/教师文本
    const tokens: BenbuWeekToken[] = [];
    BenbuGraduateData.WEEK_TOKEN_RE.lastIndex = 0;
    let m: RegExpExecArray | null = BenbuGraduateData.WEEK_TOKEN_RE.exec(scheduleBody);
    while (m !== null) {
      const innerWeek: string = m[1] !== undefined ? m[1] :
        ((m[2] ?? '') + (m[3] ?? m[4] ?? '') + '周');
      const token: BenbuWeekToken = new BenbuWeekToken();
      token.spec = innerWeek;
      token.start = m.index;
      token.end = m.index + m[0].length;
      tokens.push(token);
      m = BenbuGraduateData.WEEK_TOKEN_RE.exec(scheduleBody);
    }
    if (tokens.length === 0) {
      return out;
    }

    for (let i: number = 0; i < tokens.length; i++) {
      const nextStart: number = i + 1 < tokens.length ? tokens[i + 1].start : scheduleBody.length;
      const remaining: string = scheduleBody.substring(tokens[i].end, nextStart).trim();
      const last: boolean = i + 1 >= tokens.length;
      let divider: number = -1;
      if (!last) {
        divider = Math.max(
          remaining.lastIndexOf('，'),
          remaining.lastIndexOf(','),
          remaining.lastIndexOf('；'),
          remaining.lastIndexOf(';')
        );
      }
      let location: string = (divider >= 0 ? remaining.substring(0, divider) : remaining).trim() || sharedRoom;
      let courseProperty: string = '';

      // 剥离末尾的元信息括号（如 [教师丙，必修]、[1-2节] 等）
      while (true) {
        const meta: RegExpExecArray | null = /^(.*?)\[([^\[\]]+)\]\s*$/.exec(location);
        if (meta === null) break;
        const bracketContent: string = meta[2].trim();
        const maybePeriod: number[] = BenbuGraduateData.parsePeriodSafe(bracketContent);
        if (maybePeriod.length === 2 && /节/.test(bracketContent)) {
          location = meta[1].trim();
          continue;
        }
        let consumed: boolean = false;
        const fields: string[] = bracketContent.split(/[,，、]/);
        for (const rawField of fields) {
          const field: string = rawField.trim();
          if (field.length === 0) continue;
          if (/必修|选修|限选|任选|学位|公共|专业|核心|基础/.test(field)) {
            courseProperty = field;
            consumed = true;
          } else if (last && teacher.length === 0 && !/\d/.test(field) && field.length <= 16) {
            teacher = field;
            consumed = true;
          }
        }
        if (consumed) {
          location = meta[1].trim();
        } else {
          break;
        }
      }

      const weeks: number[] = BenbuGraduateData.parseWeeksSafe(tokens[i].spec);
      if (weeks.length > 0) {
        const item: EasCourseItem = new EasCourseItem();
        item.name = name;
        item.rawName = name;
        item.teacher = teacher.replace(/^[，,；;\s]+|[，,；;\s]+$/g, '');
        item.classroom = location.replace(/^[，,；;◇\s]+|[，,；;◇\s]+$/g, '');
        item.courseProperty = courseProperty;
        item.weekNumbers = weeks;
        item.weeks = weeks.join(',');
        item.dayOfWeek = day;
        item.beginSection = effectivePeriod[0];
        item.sectionCount = effectivePeriod[1] - effectivePeriod[0] + 1;
        out.items.push(item);
      }
      if (divider >= 0) {
        const nextTeacher: string = remaining.substring(divider + 1).trim();
        if (nextTeacher.length > 0) {
          teacher = nextTeacher;
        }
      }
    }
    return out;
  }

  private static parseWeeksSafe(value: string): number[] {
    const raw: string = value.replace(/\s/g, '');
    if (raw.length === 0) return [];
    const globalOdd: boolean = raw.includes('单') && !raw.includes('双');
    const globalEven: boolean = raw.includes('双') && !raw.includes('单');
    const segments: string[] = raw.split(/[,，、]/);
    const weekSet: Set<number> = new Set<number>();
    for (const seg of segments) {
      if (seg.trim().length === 0) continue;
      const segOdd: boolean = seg.includes('单') || (!seg.includes('双') && globalOdd);
      const segEven: boolean = seg.includes('双') || (!seg.includes('单') && globalEven);
      const cleaned: string = seg.replace(/[第单双周()（）]/g, '');
      const range: RegExpExecArray | null = /^(\d{1,2})(?:[-~～至到](\d{1,2}))?$/.exec(cleaned);
      if (range === null) continue;
      const start: number = Number(range[1]);
      const end: number = range[2] !== undefined ? Number(range[2]) : start;
      if (start < 1 || end < start || end > 34) continue;
      for (let w: number = start; w <= end; w++) {
        if (segOdd && w % 2 === 0) continue;
        if (segEven && w % 2 !== 0) continue;
        weekSet.add(w);
      }
    }
    return Array.from(weekSet.values()).sort((a: number, b: number): number => a - b);
  }

  private static parsePeriodSafe(value: string): number[] {
    const cleaned: string = value
      .replace(/<[^>]*>/g, ' ')
      .replace(/\d{1,2}\s*[:：]\s*\d{2}(?:\s*[-~～]\s*\d{1,2}\s*[:：]\s*\d{2})?/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
    const match: RegExpExecArray | null = /^(?:第\s*)?(\d+)(?:\s*[-,，、~～至到]\s*(\d+))?\s*节?$/.exec(cleaned);
    if (match === null) return [];
    const first: number = Number(match[1] ?? '0');
    const last: number = Number(match[2] ?? first);
    if (first < 1 || last < first || last > 12) return [];
    return [first, last];
  }

  private static invalidTimetable(): Error {
    return new Error('本部研究生教务返回了无法识别的课表，请到研究生系统核对');
  }
}

class BenbuWeekToken {
  spec: string = '';
  start: number = 0;
  end: number = 0;
}

class BenbuLineParseOutcome {
  items: EasCourseItem[] = [];
  disjointPeriod: boolean = false;
}

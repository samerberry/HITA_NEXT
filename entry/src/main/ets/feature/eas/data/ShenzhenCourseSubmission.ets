import { EasApiClient, EasApiClientOptions, EasApiResponse, EasHttpMethod } from '../EasApiClient';
import { EasCampus, EasSession } from '../EasSession';
import { EasSessionStore } from '../EasSessionStore';
import { expiredEvidence } from '../EasSessionStatus';
import { sameShenzhenSession } from '../ShenzhenCookies';
import { EasAccess } from '../auth/EasAccess';
import { EasTermItem } from '../model/EasModels';
import { easWebLoginConfigFor, shenzhenTeachingBase } from '../webLogin/EasWebLoginConfig';
import { ShenzhenCourseCatalog } from './ShenzhenCourseCatalog';
import { parseShenzhenSelection, ShenzhenSelectedCourse, ShenzhenSelectionAvailability,
  ShenzhenWebTerm } from './ShenzhenWebTimetableParser';

const SELECTED_PATH: string = '/Xsxk/queryYxkc';
const SUBMIT_PATH: string = '/Xsxk/addGouwuche';
const UNKNOWN: string = '未收到明确的选课回执，请先刷新已选课程，避免重复提交';
const CHANGED: string = '选课信息或教务账号已变化，请重新查询';

export class ShenzhenSubmissionResult {
  status: string;
  message: string;

  constructor(status: string, message: string) {
    this.status = status;
    this.message = message;
  }
}

function object(value: Object | undefined): Record<string, Object> | undefined {
  if (value && typeof value === 'object' && !Array.isArray(value)) return value as Record<string, Object>;
  return undefined;
}

function text(value: Object | undefined): string {
  if (typeof value !== 'string' && typeof value !== 'number') return '';
  const result = String(value).trim();
  return result === 'null' || result === 'undefined' ? '' : result;
}

export function selectionTerm(term: EasTermItem): string {
  return term instanceof ShenzhenWebTerm && term.selectionCode ? term.selectionCode : term.getCode();
}

// 深圳教务的无时区日期使用北京时间。无可辨认日期时由教务系统裁定。
function selectionTime(value: string, end: boolean): number {
  const parts = /^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?$/.exec(value);
  if (!parts) return NaN;
  const day = Date.UTC(Number(parts[1]), Number(parts[2]) - 1, Number(parts[3]));
  if (Number(parts[2]) < 1 || Number(parts[2]) > 12 || new Date(day).getUTCDate() !== Number(parts[3])) return NaN;
  const hour = Number(parts[4] || '0');
  const minute = Number(parts[5] || '0');
  const second = Number(parts[6] || '0');
  if (hour > 23 || minute > 59 || second > 59) return NaN;
  const extra = !parts[4] && end ? 86400000 - 1 : 0;
  return day + ((hour - 8) * 3600 + minute * 60 + second) * 1000 + extra;
}

function options(session: EasSession, role: string, fields: Record<string, string>, read: boolean): EasApiClientOptions {
  const result = new EasApiClientOptions();
  result.method = EasHttpMethod.POST;
  result.shenzhenReadOnly = read;
  result.followRedirects = false;
  result.useCache = false;
  result.body = Object.keys(fields).map((key: string): string => key + '=' + encodeURIComponent(fields[key])).join('&');
  result.extraHeaders.set('Accept', 'application/json, text/javascript, */*; q=0.01');
  result.extraHeaders.set('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
  result.extraHeaders.set('RoleCode', role);
  result.extraHeaders.set('X-Requested-With', 'XMLHttpRequest');
  result.extraHeaders.set('Origin', session.webBaseUrl);
  result.extraHeaders.set('Referer', session.webBaseUrl + '/Xsxk/query/1');
  return result;
}

function readResponse(response: EasApiResponse): Record<string, Object> {
  if (response.statusCode !== 200 || expiredEvidence(response)) throw new Error('教务查询失败');
  const root = object(JSON.parse(response.body) as Object);
  if (!root || root['success'] === false || !['', '200', '0'].includes(text(root['code']))) {
    throw new Error('教务查询失败');
  }
  const payload = object(root['content']) ?? object(root['data']) ?? root;
  if (payload['success'] === false || text(payload['jg']) === '-1') throw new Error('教务查询失败');
  return root;
}

function studentRole(response: EasApiResponse, account: string): string {
  const root = readResponse(response);
  const user = object(root['content']) ?? object(root['data']) ?? root;
  if (text(user['yhdm'] ?? user['YHDM'] ?? user['username'] ?? user['xh'] ?? user['XH']) !== account) return '';
  const codes = user['rolecode'] ?? user['roleCode'];
  const roles = Array.isArray(codes) ? (codes as Object[]).map((code: Object): string => text(code)) :
    text(codes).split(/[,，]/).map((code: string): string => code.trim());
  if (roles.includes('00')) return '00';
  const role = roles[0] || '01';
  return /^\d{2}$/.test(role) && role !== '03' && role !== '06' ? role : '';
}

function selectionFields(term: EasTermItem, mode: string, type: string): Record<string, string> {
  return {
    'cxsfmt': '0', 'p_pylx': type, 'mxpylx': type, 'p_xn': term.yearCode, 'p_xq': term.termCode,
    'p_xnxq': selectionTerm(term), 'p_xkfsdm': mode, 'p_sfxsgwckb': '1', 'p_sfhlctkc': '0', 'p_sfhllrlkc': '0',
    'p_gjz': '', 'p_xiaoqu': '', 'p_kkyx': '', 'p_kclb': '', 'p_kkxnxq': '', 'p_kxsj_xqj': '',
    'p_kxsj_ksjc': '', 'p_kxsj_jsjc': '', 'p_kcdm_js': '', 'p_kcdm_cxrw': '', 'p_kc_gjz': '',
    'p_xzcxtjz_nj': '', 'p_xzcxtjz_yx': '', 'p_xzcxtjz_zy': '', 'p_xzcxtjz_zyfx': '', 'p_xzcxtjz_bj': '',
    'p_skyy': ''
  };
}

/** 目标学期和教务当前学期可能不同。当前学期只能取自刚刚读取的选课页面。 */
function prepareForm(root: Record<string, Object>, fields: Record<string, string>, requestId: string): boolean {
  const payload = object(root['content']) ?? object(root['data']) ?? root;
  const page = object(payload['xsxkPage']) ?? object(root['xsxkPage']);
  if (!page) return false;
  const rule = object(payload['xkgzszOne']) ?? object(page['xkgzszOne']);
  const get = (key: string): string => text(rule?.['p_' + key] ?? page['p_' + key]) || text(rule?.[key] ?? page[key]);
  const year = get('dqxn');
  const term = get('dqxq');
  if (!year || !term || (get('xkfsdm') && get('xkfsdm') !== fields['p_xkfsdm']) ||
    (get('xn') && get('xn') !== fields['p_xn']) || (get('xq') && get('xq') !== fields['p_xq'])) return false;
  for (const key of ['p_chaxunxh', 'p_skjs', 'p_xkxs', 'p_dyc', 'p_chaxunxkfsdm']) fields[key] = '';
  fields['p_dqxn'] = year;
  fields['p_dqxq'] = term;
  fields['p_dqxnxq'] = get('dqxnxq') || year + term;
  fields['p_sfgldjr'] = get('sfgldjr') || '0';
  fields['p_sfhlctkc'] = get('sfhlctkc') || '0';
  fields['p_sfhllrlkc'] = get('sfhllrlkc') || '0';
  fields['p_sfredis'] = '0';
  fields['p_sfsyxkgwc'] = '0';
  fields['p_xktjz'] = 'rwtjzyx';
  fields['p_id'] = requestId;
  fields['pageNum'] = '1';
  fields['pageSize'] = '18';
  return true;
}

/** 有效业务回执优先于 HTTP 状态。不能只凭 200、外层 code、成功字样或 HTML 判定选中。 */
function receipt(response: EasApiResponse): ShenzhenSubmissionResult {
  const unknown = new ShenzhenSubmissionResult('unknown', UNKNOWN);
  if (!response.statusCode || (response.statusCode >= 300 && response.statusCode < 400) ||
    expiredEvidence(response)) return unknown;
  const root = object(JSON.parse(response.body) as Object);
  if (!root) return unknown;
  const content = object(root['content']);
  const code = text(content?.['jg']) || text(root['jg']);
  if (code !== '1' && code !== '-1') return unknown;
  if (text(root['jg']) && text(root['jg']) !== code) return unknown;
  if (code === '1' && (root['success'] === false || content?.['success'] === false)) return unknown;
  const message = text(content?.['message']) || text(root['msg']) || text(root['msg_en']) ||
    text(root['message']) || text(root['content']);
  const clean = /<[^>]*>|https?:\/\/|(?:cookie|token|sessionid)\s*[:=]/i.test(message) ?
    '' : message.replace(/\s+/g, ' ').slice(0, 180);
  return code === '1' ? new ShenzhenSubmissionResult('accepted', clean || '教务已受理，请核对已选课程') :
    new ShenzhenSubmissionResult('rejected', clean || '教务未通过本次选课');
}

export class ShenzhenCourseSubmission {
  private static busy: boolean = false;

  static closed(course: ShenzhenSelectionAvailability): boolean {
    const now = Date.now();
    return (course.allowsSelection ?? course.isGloballyOpen) === false ||
      now < selectionTime(course.startsAt, false) || now > selectionTime(course.endsAt, true);
  }

  /** 仅在前台确认后调用。未发包为 blocked，发包后未取得可靠回执为 unknown，均不自动补发。 */
  static async submit(session: EasSession, term: EasTermItem, course: ShenzhenSelectedCourse,
    active: () => boolean): Promise<ShenzhenSubmissionResult> {
    const blocked = (reason: string): ShenzhenSubmissionResult => new ShenzhenSubmissionResult('blocked', reason);
    if (ShenzhenCourseSubmission.busy) return blocked('正在提交选课，请勿重复操作');
    if (session.campus !== EasCampus.SHENZHEN || session.demoMode || !session.stuId.trim() ||
      session.sessionGeneration <= 0 || !session.webBaseUrl || shenzhenTeachingBase(session.webBaseUrl) !== session.webBaseUrl) {
      return blocked('请先登录深圳教务');
    }
    const mode = text(course.selectionModeID);
    const row = text(course.selectionRequestID);
    const task = text(course.key);
    if (!mode || mode.toLowerCase() === 'yixuan' || !row || !task || !term.yearCode.trim() || !term.termCode.trim()) {
      return blocked('请从当前学期的可选课程中选择教学班');
    }
    if (ShenzhenCourseSubmission.closed(course)) return blocked('当前不在选课开放时间内');
    const access = EasAccess.capture(EasCampus.SHENZHEN);
    const account = session.stuId;
    const type = session.getStudentType();
    const fields = selectionFields(term, mode, type);
    const current = (): boolean => access() && active() && session.campus === EasCampus.SHENZHEN &&
      !session.demoMode && session.stuId === account && session.getStudentType() === type &&
      fields['p_xn'] === term.yearCode && fields['p_xq'] === term.termCode && fields['p_xnxq'] === selectionTerm(term) &&
      row === course.selectionRequestID && mode === course.selectionModeID && task === course.key;
    let dispatched = false;
    ShenzhenCourseSubmission.busy = true;
    try {
      if (!current()) return blocked(CHANGED);
      const cfg = easWebLoginConfigFor(session.campus, type);
      const api = new EasApiClient();
      const role = studentRole(await api.request(session, cfg, '/user/me', options(session, '01', {}, true)), account);
      if (!role || !current()) return blocked(CHANGED);
      const generation = session.sessionGeneration;
      const query = options(session, role, fields, true);
      query.body += '&p_kcdm_cxrw_zckc=&p_sfmxzj=0';
      const response = await api.request(session, cfg, SELECTED_PATH, query);
      if (!current() || generation !== session.sessionGeneration) return blocked(CHANGED);
      const root = readResponse(response);
      if (!prepareForm(root, fields, row)) return blocked('未能核对教务选课信息，请刷新后重试');
      const availability = ShenzhenCourseCatalog.availability(response.body, mode);
      if (ShenzhenCourseSubmission.closed(availability)) return blocked('当前不在选课开放时间内');
      const selected = parseShenzhenSelection(response.body);
      if (selected.some((item: ShenzhenSelectedCourse) => item.key === task)) return blocked('该教学班已经选中');
      const latest = await EasSessionStore.getInstance().loadPreferred();
      if (!latest || !sameShenzhenSession(session, latest) || latest.loginExpired || !current()) return blocked(CHANGED);
      const write = options(session, role, fields, false);
      write.authorizeShenzhenWrite = (): boolean => {
        if (dispatched || !current() || !sameShenzhenSession(session, latest) || session.loginExpired ||
          generation !== session.sessionGeneration || ShenzhenCourseSubmission.closed(availability)) return false;
        dispatched = true;
        return true;
      };
      return receipt(await new EasApiClient(false).request(session, cfg, SUBMIT_PATH, write));
    } catch (_) {
      if (dispatched) return new ShenzhenSubmissionResult('unknown', UNKNOWN);
      return blocked(session.loginExpired ? '请重新登录深圳教务' : '未能核对教务信息，未发送选课请求');
    } finally {
      ShenzhenCourseSubmission.busy = false;
    }
  }
}

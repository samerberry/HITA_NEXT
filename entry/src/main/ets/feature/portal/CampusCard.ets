import { EasApiClient, EasHttpMethod } from '../eas/EasApiClient';
import { asset } from '@kit.AssetStoreKit';
import { buffer, util } from '@kit.ArkTS';

const PORTAL_API = 'https://dxcdp.hitsz.edu.cn/portal-api/';
export const CARD_LOGIN = 'https://ids.hit.edu.cn/authserver/login?service=' +
  encodeURIComponent('https://dxcdp.hitsz.edu.cn:443/portal-api/login_cas');
export const CARD_LOGIN_REQUIRED = '门户登录已失效，请重新登录';
export const CARD_NETWORK_ERROR = '连接门户失败或超时，请检查校园网或 aTrust 连接后重试';
export const CARD_REFRESH_FAILED = '校园卡刷新失败，请稍后重试';
export const CARD_ACCOUNT_MISMATCH = '门户账号与当前教务账号不一致，请切换账号';

export interface CardBalance {
  amount: string;
  status: string;
  processedAt: string;
}

// The portal SPA accepts the one-time callback in either the query or hash route.
export function portalCallback(target: string): string {
  if (!/^https:\/\/dxcdp\.hitsz\.edu\.cn(?::443)?\/portal(?:\/|[?#])/i.test(target)) return '';
  const match = /[?&#]t=([^&#\s]+)/.exec(target);
  if (!match) return '';
  try {
    return decodeURIComponent(match[1]);
  } catch (_) {
    return '';
  }
}

export interface BillRow {
  effectdate?: string | number;
  tranamt?: string | number;
  tranname?: string;
  mercname?: string;
}

interface BillPage {
  rows?: BillRow[];
  total?: number | string;
}

export interface HistoryPage {
  rows: BillRow[];
  total: number;
}

export const HISTORY_PAGE_SIZE = 20;

interface PortalResponse extends BillPage {
  code: number | string;
  msg?: string;
  data?: Object;
}

async function portalRequest(path: string, token: string, timeoutMs: number = 15000): Promise<PortalResponse> {
  const headers = new Map<string, string>();
  headers.set('Accept', 'application/json, text/plain, */*');
  headers.set('Referer', 'https://dxcdp.hitsz.edu.cn/portal/');
  headers.set('Cache-Control', 'no-cache, no-store');
  if (token) headers.set('token', token);
  const response = await EasApiClient.requestFirstHop(PORTAL_API + path, EasHttpMethod.GET, headers, '', timeoutMs);
  if (response.statusCode === 0) throw new Error(CARD_NETWORK_ERROR);
  if (response.statusCode === 401 || (response.statusCode >= 300 && response.statusCode < 400 &&
    /^https:\/\/ids\.hit\.edu\.cn(?::443)?\/authserver\/login(?:[/?#]|$)/i.test(response.location ?? ''))) {
    throw new Error(CARD_LOGIN_REQUIRED);
  }
  if (response.statusCode !== 200) throw new Error('综合信息门户暂时无法访问（HTTP ' + response.statusCode + '）');
  let result: PortalResponse;
  try {
    result = JSON.parse(response.body) as PortalResponse;
  } catch (_) {
    throw new Error('门户未返回有效数据，请稍后重试');
  }
  const code = String(result?.code ?? '');
  if (code !== '0' && code !== '200') {
    const expired = /未登录|请(?:先|重新)登录|(?:登录|会话|令牌|token|session)(?:状态)?\s*(?:已)?(?:失效|过期|无效)|(?:token|session)\s+(?:has\s+)?(?:expired|invalid)|invalid\s+token/i;
    if (code === '401' || (code === '500' && expired.test(result?.msg ?? ''))) {
      throw new Error(CARD_LOGIN_REQUIRED);
    }
    if (path.startsWith('index/getBillDetailList')) {
      throw new Error('消费明细查询失败' + (/^\d{1,5}$/.test(code) ? '（' + code + '）' : '，请刷新校园卡'));
    }
    throw new Error('综合信息门户暂未返回校园卡数据，请重试');
  }
  return result;
}

async function portalGet(path: string, token: string = ''): Promise<Object> {
  const result = await portalRequest(path, token);
  if (result.data === undefined || result.data === null) throw new Error('门户暂未返回校园卡数据');
  return result.data;
}

function matchesCardAccount(sno: string, studentId: string): boolean {
  if (sno === studentId) return true;
  // Shenzhen cards prefix a 9- or 10-digit student ID with threes to reach 12 digits.
  return /^\d{9,10}$/.test(studentId) && sno === studentId.padStart(12, '3');
}

export function parseCardBalance(data: Record<string, Object>, studentId: string): CardBalance {
  const account = studentId.trim();
  if (account && data['sno'] && !matchesCardAccount(String(data['sno']).trim(), account)) {
    throw new Error(CARD_ACCOUNT_MISMATCH);
  }
  const raw = String(data['cardbalance'] ?? '').trim();
  if (!/^-?\d+$/.test(raw) || !Number.isSafeInteger(Number(raw))) throw new Error('未获取到有效余额');
  return {
    amount: (Number(raw) / 100).toFixed(2),
    status: typeof data['flagname'] === 'string' ? String(data['flagname']).trim() : '',
    processedAt: typeof data['procdatetime'] === 'string' ? String(data['procdatetime']).trim() : ''
  };
}

export interface ShenzhenSpending {
  yesterday: string;
  week: string;
  month: string;
}

export interface ShenzhenBills {
  daily: number[];
  summary: ShenzhenSpending;
  latestDay: string;
}

interface RecentBills {
  studentId: string;
  sessionGeneration: number;
  processedAt: string;
  requestedAt: number;
  bills: ShenzhenBills;
}

function billAsset(): asset.AssetMap {
  const attrs: asset.AssetMap = new Map();
  attrs.set(asset.Tag.ALIAS, new util.TextEncoder().encodeInto('hita.shenzhen.bills.v1'));
  return attrs;
}

// One device-only aggregate, never the portal token, balance or transaction list.
async function saveBills(value: RecentBills): Promise<void> {
  try {
    const attrs = billAsset();
    attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
    attrs.set(asset.Tag.SYNC_TYPE, asset.SyncType.NEVER);
    attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
    attrs.set(asset.Tag.SECRET, new util.TextEncoder().encodeInto(JSON.stringify(value)));
    await asset.add(attrs);
  } catch (_) {
    // The in-memory copy remains usable when secure storage is unavailable.
  }
}

async function readBills(): Promise<RecentBills | undefined> {
  try {
    const query = billAsset();
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
    const records = await asset.query(query);
    const data = records[0]?.get(asset.Tag.SECRET) as Uint8Array;
    const saved = JSON.parse(buffer.from(data).toString('utf-8')) as RecentBills;
    const bills = saved.bills;
    if (!Number.isSafeInteger(saved.requestedAt) || !Array.isArray(bills.daily) || bills.daily.length !== 7 ||
      !bills.daily.every((cents: number) => Number.isSafeInteger(cents) && cents >= 0) ||
      typeof bills.latestDay !== 'string' ||
      ![bills.summary.yesterday, bills.summary.week, bills.summary.month].every((s: string) => /^\d+\.\d{2}$/.test(s))) {
      return undefined;
    }
    return saved;
  } catch (_) {
    return undefined;
  }
}

// getCountYkt uses yuan. Missing periods must not look like zero spending.
function spendingYuan(value: Object | undefined): string {
  if (typeof value !== 'string' && typeof value !== 'number') return '';
  const text = String(value).trim().replace(/^−/, '-');
  if (!/^[￥¥]?\s*[+-]?(?:\d{1,9}|\d{1,3}(?:,\d{3}){1,2})(?:\.\d{1,2}0*)?\s*元?$/.test(text)) return '';
  return Math.abs(Number(text.replace(/[￥¥,\s元]/g, ''))).toFixed(2);
}

export function parseShenzhenSpending(data: Record<string, Object>): ShenzhenSpending {
  const yesterday = spendingYuan(data['yesterdayAmount']);
  const week = spendingYuan(data['weekAmount']);
  const month = spendingYuan(data['monthAmount']);
  if (!yesterday && !week && !month) throw new Error('门户暂未返回消费汇总');
  return { yesterday: yesterday, week: week, month: month };
}

export function shanghaiTime(timestamp: number): string {
  return new Date(timestamp + 28800000).toISOString().slice(0, 19).replace(/-/g, '/').replace('T', ' ');
}

export function billDay(value: string | number): string {
  const text = String(value).trim();
  if (/^\d{10}$|^\d{13}$/.test(text)) {
    return shanghaiTime(Number(text) * (text.length === 10 ? 1000 : 1)).slice(0, 10);
  }
  const match = /^(\d{4})[-/.年](\d{1,2})[-/.月](\d{1,2})/.exec(text) ??
    /^(\d{4})(\d{2})(\d{2})/.exec(text);
  if (!match) throw new Error('无法识别消费日期');
  const day = match[1] + '/' + match[2].padStart(2, '0') + '/' + match[3].padStart(2, '0');
  const utc = Date.UTC(Number(match[1]), Number(match[2]) - 1, Number(match[3]));
  if (shanghaiTime(utc).slice(0, 10) !== day) throw new Error('无法识别消费日期');
  return day;
}

// A newer balance posting is evidence of a missing day, not a purchase amount.
export function todayBillsPending(processedAt: string, latestDay: string, now: number): boolean {
  const today = shanghaiTime(now).slice(0, 10);
  if (!processedAt || latestDay >= today) return false;
  try {
    return billDay(processedAt) === today;
  } catch (_) {
    return false;
  }
}

function billCents(row: BillRow): number {
  const label = (row.tranname ?? '') + ' ' + (row.mercname ?? '');
  if (/充值|圈存|补助|补贴|转入|退款|退费|冲正|冲销|存款|撤销|返还/.test(label)) return 0;
  const raw = String(row.tranamt ?? '').trim().replace(/^−/, '-');
  if (!/^[+-]?\d{1,10}(?:\.0+)?$/.test(raw)) throw new Error('无法识别消费金额');
  return Math.abs(Number(raw));
}

const SUMMARY = 'index/getBillSummaryBySno';
const TOKEN_LIFETIME = 10 * 60 * 60 * 1000;

class CardGrant {
  token: string;
  summary: PortalResponse;
  issuedAt: number = Date.now();

  constructor(token: string, summary: PortalResponse) {
    this.token = token;
    this.summary = summary;
  }
}

// One memory-only grant for the current Shenzhen teaching identity. No page or Web controller is retained.
class CardSession {
  private static shared: CardSession | undefined = undefined;
  private key: string;
  private student: string;
  private grant: CardGrant | undefined = undefined;
  private pending: Promise<CardGrant> | undefined = undefined;
  private active: boolean = true;
  private acquire: () => Promise<string>;
  private current: (student: string, generation: number) => Promise<boolean>;
  private generation: number;

  constructor(student: string, generation: number, acquire: () => Promise<string>,
    current: (student: string, generation: number) => Promise<boolean>) {
    this.student = student;
    this.generation = generation;
    this.key = student + ':' + generation;
    this.acquire = acquire;
    this.current = current;
  }

  static attach(student: string, generation: number, acquire: () => Promise<string>,
    current: (student: string, generation: number) => Promise<boolean>, isolated: boolean): CardSession {
    const old = CardSession.shared;
    if (!isolated && old && old.key === student + ':' + generation) return old;
    if (old) {
      old.active = false;
      old.grant = undefined;
    }
    const session = new CardSession(student, generation, acquire, current);
    CardSession.shared = isolated ? undefined : session;
    return session;
  }

  private async check(): Promise<void> {
    if (!await this.current(this.student, this.generation) || !this.active) {
      this.grant = undefined;
      throw new Error('校园卡账号已变化，请重新打开');
    }
  }

  private async exchange(ticket: string): Promise<CardGrant> {
    const code = ticket || await this.acquire();
    if (!code) throw new Error(CARD_REFRESH_FAILED);
    await this.check();
    const token = await portalGet('ssologin?t=' + encodeURIComponent(code));
    if (typeof token !== 'string' || !token.trim()) throw new Error(CARD_REFRESH_FAILED);
    await this.check();
    const summary = await portalRequest(SUMMARY, token.trim());
    this.verify(summary);
    await this.check();
    const grant = new CardGrant(token.trim(), summary);
    this.grant = grant;
    return grant;
  }

  private verify(summary: PortalResponse): void {
    const data = summary.data as Record<string, Object>;
    if (!data || !data['sno']) throw new Error('无法确认校园卡账号，请稍后重试');
    parseCardBalance(data, this.student);
  }

  private async resolve(ticket: string): Promise<CardGrant> {
    if (this.pending) return this.pending;
    const task = this.exchange(ticket);
    this.pending = task;
    try {
      return await task;
    } finally {
      if (this.pending === task) this.pending = undefined;
    }
  }

  async read(path: string, timeout: number, ticket: string): Promise<PortalResponse> {
    await this.check();
    const cached = this.grant;
    const age = cached ? Date.now() - cached.issuedAt : -1;
    if (ticket || age < 0 || age >= TOKEN_LIFETIME) this.grant = undefined;
    for (let attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) await this.check();
      const existing = this.grant;
      const grant = existing ?? await this.resolve(attempt === 0 ? ticket : '');
      if (!existing) {
        await this.check();
        if (path === SUMMARY) return grant.summary;
      }
      try {
        const response = await portalRequest(path, grant.token, timeout);
        await this.check();
        if (path === SUMMARY) {
          try {
            this.verify(response);
          } catch (error) {
            if (this.grant === grant) this.grant = undefined;
            throw error as Error;
          }
        }
        return response;
      } catch (error) {
        if ((error as Error).message !== CARD_LOGIN_REQUIRED) throw error as Error;
        if (this.grant === grant) this.grant = undefined;
        if (attempt > 0) throw error as Error;
      }
    }
    throw new Error(CARD_LOGIN_REQUIRED);
  }
}

export class CampusCardClient {
  private token: string = '';
  private session: CardSession | undefined = undefined;
  private ticket: string = '';

  bind(student: string, generation: number, acquire: () => Promise<string>,
    current: (student: string, generation: number) => Promise<boolean>, isolated: boolean): void {
    this.session = CardSession.attach(student, generation, acquire, current, isolated);
  }

  private async request(path: string, timeout: number = 15000): Promise<PortalResponse> {
    if (!this.session) return portalRequest(path, this.token, timeout);
    const ticket = this.ticket;
    this.ticket = '';
    return this.session.read(path, timeout, ticket);
  }

  private async data(path: string): Promise<Object> {
    const response = await this.request(path);
    if (response.data === undefined || response.data === null) throw new Error('门户暂未返回校园卡数据');
    return response.data;
  }

  private verifiedId: string = '';
  private sessionGeneration: number = 0;
  private processedAt: string = '';
  private static recent: RecentBills | undefined = undefined;
  private static pending: Map<string, Promise<PortalResponse>> = new Map();

  async login(ticket: string): Promise<void> {
    this.verifiedId = '';
    this.token = '';
    if (this.session) {
      this.ticket = ticket;
      return;
    }
    const value = await portalGet('ssologin?t=' + encodeURIComponent(ticket));
    if (typeof value !== 'string' || !value.trim()) throw new Error('门户登录失败，请重试');
    this.token = value.trim();
  }

  async spending(): Promise<ShenzhenSpending> {
    if (!this.token && !this.session) throw new Error('请先登录综合信息门户');
    const data = await this.data('index/getCountYkt');
    return parseShenzhenSpending(data as Record<string, Object>);
  }

  get canKeepHistory(): boolean {
    return !!this.verifiedId && this.sessionGeneration > 0;
  }

  async historyPage(page: number, since: number, until: number): Promise<HistoryPage> {
    if ((!this.token && !this.session) || !this.canKeepHistory) throw new Error('请先确认校园卡账号');
    const path = 'index/getBillDetailList?status=1&pageNum=' + page + '&pageSize=' + HISTORY_PAGE_SIZE +
      (since > 0 ? '&beginTime=' + encodeURIComponent(shanghaiTime(since)) : '') +
      '&endTime=' + encodeURIComponent(shanghaiTime(until));
    const reply = await this.billPage(path, shanghaiTime(until).slice(0, 10), 60000);
    const data: BillPage = reply.rows === undefined && reply.data ? reply.data as BillPage : reply;
    const rows = data.rows ?? (String(data.total) === '0' ? [] : undefined);
    const total = Number(data.total);
    if (!Array.isArray(rows) || !/^\d+$/.test(String(data.total)) || !Number.isSafeInteger(total) ||
      rows.length > HISTORY_PAGE_SIZE || total < rows.length) throw new Error('门户未返回完整的交易明细');
    return { rows: rows, total: total };
  }

  cachedBills(now: number, freshOnly: boolean = false): ShenzhenBills | undefined {
    const recent = CampusCardClient.recent;
    if (!recent || !this.verifiedId || recent.studentId !== this.verifiedId ||
      recent.sessionGeneration !== this.sessionGeneration || now < recent.requestedAt ||
      shanghaiTime(now).slice(0, 10) !== shanghaiTime(recent.requestedAt).slice(0, 10)) return undefined;
    if (freshOnly && (!this.processedAt || recent.processedAt !== this.processedAt ||
      now - recent.requestedAt > 60000)) return undefined;
    return recent.bills;
  }

  cachedTime(now: number): string {
    const recent = CampusCardClient.recent;
    return recent && this.cachedBills(now) ? shanghaiTime(recent.requestedAt).slice(11, 16) : '';
  }

  // Reopening the card while the first page is in flight should not restart the slow query.
  private async billPage(path: string, today: string, timeout: number): Promise<PortalResponse> {
    if (!this.verifiedId || !this.sessionGeneration) return this.request(path, timeout);
    const key = this.verifiedId + ':' + this.sessionGeneration + ':' + this.processedAt + ':' + today + ':' + path;
    const running = CampusCardClient.pending.get(key);
    if (running) return running;
    const request = this.request(path, timeout);
    CampusCardClient.pending.set(key, request);
    try {
      return await request;
    } finally {
      CampusCardClient.pending.delete(key);
    }
  }

  async trend(now: number, active: () => boolean): Promise<ShenzhenBills> {
    if (!this.token && !this.session) throw new Error('请先登录综合信息门户');
    const days: string[] = [];
    for (let i = 6; i >= 0; i--) days.push(shanghaiTime(now - i * 86400000).slice(0, 10));
    const local = new Date(now + 28800000);
    const monday = days[6 - (local.getUTCDay() + 6) % 7];
    const month = days[6].slice(0, 8) + '01';
    const start = days[0] < month ? days[0] : month;
    const amounts: number[] = [0, 0, 0, 0, 0, 0, 0];
    let weekCents = 0;
    let monthCents = 0;
    let seen = 0;
    let total = -1;
    // As on the portal's default view, request recent rows without a server-side date filter.
    const pageSize = 100;
    let latestDay = '';
    let previousDay = '';
    let newestFirst = true;
    const deadline = Date.now() + 90000;
    for (let page = 1; page <= 25 && active(); page++) {
      const remaining = deadline - Date.now();
      if (remaining <= 0) throw new Error('消费明细查询超时，请稍后重试');
      const response = await this.billPage('index/getBillDetailList?status=1&pageNum=' + page +
        '&pageSize=' + pageSize, days[6], Math.min(remaining, 60000));
      if (!active()) throw new Error('消费明细查询已取消');
      const data: BillPage = response.rows === undefined && response.data ? response.data as BillPage : response;
      const rows = data.rows ?? (String(data.total) === '0' ? [] : undefined);
      if (!Array.isArray(rows)) throw new Error('消费明细查询未返回流水列表');
      const size = data.total === undefined ? -1 : Number(data.total);
      if (page === 1) total = size;
      if (size !== total || (size !== -1 && (!Number.isSafeInteger(size) || size < seen + rows.length))) break;
      for (const row of rows) {
        const day = billDay(row.effectdate ?? '');
        if (day <= days[6] && day > latestDay) latestDay = day;
        if (previousDay && day > previousDay) newestFirst = false;
        previousDay = day;
        if (day > days[6] || day < start) continue;
        const cents = billCents(row);
        if (day >= month) monthCents += cents;
        if (day >= monday) weekCents += cents;
        const index = days.indexOf(day);
        if (index >= 0) amounts[index] += cents;
      }
      seen += rows.length;
      const covered = newestFirst && seen > 1 && previousDay < start;
      if (covered || seen === total || (total === -1 && rows.length < pageSize)) {
        const bills: ShenzhenBills = { daily: amounts, latestDay: latestDay, summary: { yesterday: (amounts[5] / 100).toFixed(2),
          week: (weekCents / 100).toFixed(2), month: (monthCents / 100).toFixed(2) } };
        if (this.verifiedId) {
          CampusCardClient.recent = { studentId: this.verifiedId, sessionGeneration: this.sessionGeneration,
            processedAt: this.processedAt, requestedAt: now, bills: bills };
          if (this.sessionGeneration > 0) void saveBills(CampusCardClient.recent);
        }
        return bills;
      }
      if (!rows.length) break;
    }
    throw new Error('消费明细不完整');
  }

  async balance(studentId: string, sessionGeneration: number = 0): Promise<CardBalance> {
    this.verifiedId = '';
    if (!this.token && !this.session) throw new Error('请先登录综合信息门户');
    const stored = !CampusCardClient.recent && sessionGeneration > 0 ? readBills() : undefined;
    const data = await this.data(SUMMARY);
    const record = data as Record<string, Object>;
    const balance = parseCardBalance(record, studentId);
    if (record['sno']) this.verifiedId = studentId.trim();
    this.sessionGeneration = sessionGeneration;
    this.processedAt = balance.processedAt;
    if (stored) {
      const saved = await stored;
      if (!CampusCardClient.recent && saved?.studentId === this.verifiedId && saved.sessionGeneration === sessionGeneration) {
        CampusCardClient.recent = saved;
      }
    }
    return balance;
  }
}

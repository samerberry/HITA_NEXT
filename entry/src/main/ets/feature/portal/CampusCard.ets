import { EasApiClient, EasHttpMethod } from '../eas/EasApiClient';

const PORTAL_API = 'https://dxcdp.hitsz.edu.cn/portal-api/';
export const CARD_LOGIN = 'https://ids.hit.edu.cn/authserver/login?service=' +
  encodeURIComponent('https://dxcdp.hitsz.edu.cn:443/portal-api/login_cas');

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

interface BillRow {
  effectdate?: string;
  tranamt?: string | number;
  tranname?: string;
  mercname?: string;
}

interface PortalResponse {
  rows?: BillRow[];
  total?: number;
  code: number | string;
  data?: Object;
}

async function portalRequest(path: string, token: string): Promise<PortalResponse> {
  const headers = new Map<string, string>();
  headers.set('Accept', 'application/json');
  if (token) headers.set('token', token);
  const response = await EasApiClient.requestFirstHop(PORTAL_API + path, EasHttpMethod.GET, headers, '', 15000);
  if (response.statusCode === 0) throw new Error('连接综合信息门户超时，请检查网络后重试');
  if (response.statusCode !== 200) throw new Error('综合信息门户暂时无法访问，请重新登录');
  let result: PortalResponse;
  try {
    result = JSON.parse(response.body) as PortalResponse;
  } catch (_) {
    throw new Error('门户未返回有效数据，请重新登录');
  }
  if (!result || (String(result.code) !== '0' && String(result.code) !== '200')) {
    throw new Error('门户登录已失效或暂无校园卡信息，请重新登录');
  }
  return result;
}

async function portalGet(path: string, token: string = ''): Promise<Object> {
  const result = await portalRequest(path, token);
  if (result.data === undefined || result.data === null) throw new Error('门户暂未返回校园卡数据');
  return result.data;
}

export function parseCardBalance(data: Record<string, Object>, studentId: string): CardBalance {
  if (studentId && data['sno'] && String(data['sno']).trim() !== studentId) {
    throw new Error('门户账号与当前教务账号不一致，请切换账号');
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

// getCountYkt uses yuan. Missing periods must not look like zero spending.
function spendingYuan(value: Object | undefined): string {
  if (typeof value !== 'string' && typeof value !== 'number') return '';
  const text = String(value).trim();
  if (!/^[￥¥]?\s*(?:\d{1,9}|\d{1,3}(?:,\d{3}){1,2})(?:\.\d{1,2})?\s*元?$/.test(text)) return '';
  return Number(text.replace(/[￥¥,\s元]/g, '')).toFixed(2);
}

export function parseShenzhenSpending(data: Record<string, Object>): ShenzhenSpending {
  const yesterday = spendingYuan(data['yesterdayAmount']);
  const week = spendingYuan(data['weekAmount']);
  const month = spendingYuan(data['monthAmount']);
  if (!yesterday && !week && !month) throw new Error('门户暂未返回消费汇总');
  return { yesterday: yesterday, week: week, month: month };
}

function shanghaiTime(timestamp: number): string {
  return new Date(timestamp + 28800000).toISOString().slice(0, 19).replace(/-/g, '/').replace('T', ' ');
}

function billDay(value: string): string {
  const match = /^(\d{4})[-/]?(\d{2})[-/]?(\d{2})/.exec(value.trim());
  if (!match) throw new Error('无法识别消费日期');
  return match[1] + match[2] + match[3];
}

// Only keep the portal session for the lifetime of the card page.
export class CampusCardClient {
  private token: string = '';

  async login(ticket: string): Promise<void> {
    const value = await portalGet('ssologin?t=' + encodeURIComponent(ticket));
    if (typeof value !== 'string' || !value.trim()) throw new Error('门户登录失败，请重试');
    this.token = value.trim();
  }

  async spending(): Promise<ShenzhenSpending> {
    if (!this.token) throw new Error('请先登录综合信息门户');
    const data = await portalGet('index/getCountYkt', this.token);
    return parseShenzhenSpending(data as Record<string, Object>);
  }

  async trend(now: number, active: () => boolean): Promise<number[]> {
    if (!this.token) throw new Error('请先登录综合信息门户');
    const days: string[] = [];
    for (let i = 6; i >= 0; i--) days.push(billDay(shanghaiTime(now - i * 86400000)));
    const start = shanghaiTime(now - 6 * 86400000).slice(0, 10) + ' 00:00:00';
    const range = '&beginTime=' + encodeURIComponent(start) + '&endTime=' + encodeURIComponent(shanghaiTime(now));
    const amounts: number[] = [0, 0, 0, 0, 0, 0, 0];
    let seen = 0;
    let total = -1;
    for (let page = 1; page <= 25 && active(); page++) {
      const response = await portalRequest('index/getBillDetailList?status=4&pageNum=' + page +
        '&pageSize=20' + range, this.token);
      const rows = response.rows;
      if (!Array.isArray(rows)) {
        if (page === 1 && response.total === 0) return amounts;
        break;
      }
      const size = response.total === undefined ? -1 : Number(response.total);
      if (page === 1) total = size;
      if (size !== total || (size !== -1 && (!Number.isSafeInteger(size) || size < seen + rows.length))) break;
      for (const row of rows) {
        const index = days.indexOf(billDay(row.effectdate ?? ''));
        if (index < 0) continue;
        const raw = String(row.tranamt ?? '').trim();
        if (!/^[+-]?\d{1,10}(?:\.0+)?$/.test(raw)) throw new Error('无法识别消费金额');
        const cents = Number(raw);
        const label = (row.tranname ?? '') + ' ' + (row.mercname ?? '');
        if (cents >= 0 && /充值|圈存|补助|补贴|转入|退款|冲正|存款/.test(label)) continue;
        amounts[index] += Math.abs(cents);
      }
      seen += rows.length;
      if (seen === total || (total === -1 && rows.length < 20)) return amounts;
      if (!rows.length) break;
    }
    throw new Error('消费明细不完整');
  }

  async balance(studentId: string): Promise<CardBalance> {
    const data = await portalGet('index/getBillSummaryBySno', this.token);
    return parseCardBalance(data as Record<string, Object>, studentId);
  }
}

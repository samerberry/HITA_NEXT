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

interface PortalResponse {
  code: number | string;
  data?: Object;
}

async function portalGet(path: string, token: string = ''): Promise<Object> {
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
  if (!result || (String(result.code) !== '0' && String(result.code) !== '200') ||
    result.data === undefined || result.data === null) {
    throw new Error('门户登录已失效或暂无校园卡信息，请重新登录');
  }
  return result.data;
}

function matchesCardAccount(sno: string, studentId: string): boolean {
  if (sno === studentId) return true;
  // Shenzhen issues 12-digit card numbers: 33 + 10-digit ID or 333 + 9-digit ID.
  return /^\d{9,10}$/.test(studentId) && sno === studentId.padStart(12, '3');
}

export function parseCardBalance(data: Record<string, Object>, studentId: string): CardBalance {
  const account = studentId.trim();
  if (account && data['sno'] && !matchesCardAccount(String(data['sno']).trim(), account)) {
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

// Only keep the portal session for the lifetime of the card page.
export class CampusCardClient {
  private token: string = '';

  async login(ticket: string): Promise<void> {
    const value = await portalGet('ssologin?t=' + encodeURIComponent(ticket));
    if (typeof value !== 'string' || !value.trim()) throw new Error('门户登录失败，请重试');
    this.token = value.trim();
  }

  async balance(studentId: string): Promise<CardBalance> {
    const data = await portalGet('index/getBillSummaryBySno', this.token);
    return parseCardBalance(data as Record<string, Object>, studentId);
  }
}

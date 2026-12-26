import { EasApiClient, EasApiResponse, EasHttpMethod } from '../EasApiClient';
import { EasSession } from '../EasSession';
import { expiredEvidence } from '../EasSessionStatus';
import { EasCampusUrls, EasUserAgent, shenzhenTeachingBase } from './EasWebLoginConfig';
import { isBlank } from './EasWebLoginProbe';

function jsonRecord(response: EasApiResponse): Record<string, Object> | undefined {
  if (response.statusCode < 200 || response.statusCode >= 300 || !response.body.trim().startsWith('{')) {
    return undefined;
  }
  try {
    return JSON.parse(response.body) as Record<string, Object>;
  } catch (_) {
    return undefined;
  }
}

function objectPayload(record: Record<string, Object>): Record<string, Object> {
  const payload: Object | undefined = record['content'] ?? record['data'];
  return payload !== null && typeof payload === 'object' && !Array.isArray(payload) ?
    payload as Record<string, Object> : record;
}

function field(record: Record<string, Object>, keys: string[]): string {
  for (const key of keys) {
    const value: Object | undefined = record[key];
    if (typeof value === 'string' || typeof value === 'number') {
      const text: string = String(value).trim();
      if (text.length > 0) return text;
    }
  }
  return '';
}

function successCode(record: Record<string, Object>): boolean {
  const code: string = field(record, ['code']);
  return (record['code'] === undefined || code === '0' || code === '200') && record['success'] !== false;
}

export function acceptsShenzhenCookies(base: string, cookies: Map<string, string>): boolean {
  return base === EasCampusUrls.SHENZHEN_DIRECT_BASE ?
    EasSession.hasShenzhenWebSessionCookies(cookies) :
    base === EasCampusUrls.SHENZHEN_PROXY_BASE && !isBlank(cookies.get('SESSION'));
}

export interface ShenzhenProfile {
  account: string;
  name: string;
}

function profileName(payload: Record<string, Object>, account: string): string {
  for (const key of ['xm', 'XM', 'yhmc', 'YHMC', 'xsxm', 'XSXM', 'realName', 'studentName', 'name']) {
    const raw = payload[key];
    if (typeof raw !== 'string') continue;
    const name = raw.trim();
    if (name && name !== account && !/^(?:null|undefined|\d+)$/i.test(name)) return name;
  }
  return '';
}

/** An account and a real current term must be readable over the same teaching route. */
export async function verifyShenzhenWebSession(base: string, cookies: Map<string, string>,
  timeoutMs: number = 20000): Promise<ShenzhenProfile | undefined> {
  if (base.length === 0 || shenzhenTeachingBase(base) !== base || !acceptsShenzhenCookies(base, cookies)) return undefined;
  const deadline: number = Date.now() + timeoutMs;
  const headers: Map<string, string> = new Map<string, string>();
  headers.set('Cookie', EasSession.buildCookieHeader(cookies));
  headers.set('User-Agent', EasUserAgent.SHENZHEN_DESKTOP);
  headers.set('Accept', 'application/json, text/plain, */*');
  headers.set('Origin', base);
  headers.set('Accept-Language', 'zh-CN,zh;q=0.9');
  headers.set('Referer', base + '/authentication/main');
  headers.set('X-Requested-With', 'XMLHttpRequest');
  headers.set('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
  let user: EasApiResponse = await EasApiClient.doHttp(base + '/user/me', EasHttpMethod.POST,
    headers, '', timeoutMs, false, false);
  let record: Record<string, Object> | undefined = jsonRecord(user);
  let remaining: number = deadline - Date.now();
  if (record !== undefined && !successCode(record) && remaining > 0 &&
    /role|角色/i.test(field(record, ['msg', 'message']))) {
    headers.set('RoleCode', '01');
    user = await EasApiClient.doHttp(base + '/user/me', EasHttpMethod.POST, headers, '', remaining, false, false);
    record = jsonRecord(user);
  }
  if (record === undefined || !successCode(record) || expiredEvidence(user).length > 0) return undefined;
  const payload: Record<string, Object> = objectPayload(record);
  const account: string = field(payload, ['yhdm', 'YHDM', 'username', 'XH', 'xh']);
  remaining = deadline - Date.now();
  if (account.length === 0 || remaining <= 0) return undefined;
  const rawRoles: Object | undefined = payload['rolecode'];
  const roles: string[] = Array.isArray(rawRoles) ? (rawRoles as string[]).map((role: string) => String(role).trim()) :
    field(payload, ['rolecode']).split(/[,，]/).map((role: string) => role.trim());
  headers.set('RoleCode', roles.includes('01') ? '01' : (roles[0] || '01'));
  const term: EasApiResponse = await EasApiClient.doHttp(base + '/component/querydangqianxnxq', EasHttpMethod.POST,
    headers, '', remaining, false, false);
  const termRecord: Record<string, Object> | undefined = jsonRecord(term);
  if (termRecord === undefined || !successCode(termRecord) || expiredEvidence(term).length > 0) return undefined;
  const termPayload: Record<string, Object> = objectPayload(termRecord);
  const hasTerm: boolean = field(termPayload, ['XNXQ', 'xnxq']).length > 0 ||
    (field(termPayload, ['XN', 'xn']).length > 0 && field(termPayload, ['XQ', 'xq']).length > 0);
  if (!hasTerm) return undefined;
  return { account: account, name: profileName(payload, account) };
}

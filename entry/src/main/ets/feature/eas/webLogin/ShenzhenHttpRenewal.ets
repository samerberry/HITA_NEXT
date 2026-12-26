import { url } from '@kit.ArkTS';
import { EasApiClient, EasApiResponse, EasHttpMethod } from '../EasApiClient';
import { EasCampus, EasSession } from '../EasSession';
import { expiredEvidence } from '../EasSessionStatus';
import { EasCampusUrls, EasUserAgent, secureShenzhenDirectUrl, shenzhenTeachingBase } from './EasWebLoginConfig';
import { EasWebLoginController } from './EasWebLoginController';
import { isCredentialPromptPage, isMfaPage, isShenzhenTeachingPage, parseCookiesHeader } from './EasWebLoginProbe';
import { verifyShenzhenWebSession } from './ShenzhenWebSession';

const HTTP_RENEWAL_TIMEOUT_MS: number = 7000;
const MAX_HOPS: number = 7;

export class RenewalCookie {
  readonly name: string;
  readonly value: string;
  readonly path: string;

  constructor(name: string, value: string, path: string) {
    this.name = name;
    this.value = value;
    this.path = path;
  }
}

export function rememberCookies(jar: Map<string, RenewalCookie[]>, source: url.URL, header: string): void {
  const cookies: RenewalCookie[] = jar.get(source.origin) ?? [];
  for (const line of header.split('\n')) {
    const parts: string[] = line.trim().split(';');
    const entry: string = parts[0];
    const equals: number = entry.indexOf('=');
    if (equals <= 0) continue;
    const name: string = entry.substring(0, equals).trim();
    const pathAttribute: string | undefined = parts.find((part: string) => /^\s*path=\//i.test(part));
    const defaultPath: string = source.pathname.substring(0, source.pathname.lastIndexOf('/')) || '/';
    const path: string = pathAttribute === undefined ? defaultPath : pathAttribute.trim().substring(5);
    const maxAge: string | undefined = parts.find((part: string) => /^\s*max-age=/i.test(part));
    const expires: string | undefined = parts.find((part: string) => /^\s*expires=/i.test(part));
    const deleted: boolean = maxAge !== undefined ? Number(maxAge.trim().substring(8)) <= 0 :
      expires !== undefined && Date.parse(expires.trim().substring(8)) <= Date.now();
    const value: string = deleted ? '' : entry.substring(equals + 1).trim();
    const index: number = cookies.findIndex((cookie: RenewalCookie) => cookie.name === name && cookie.path === path);
    if (index >= 0) cookies.splice(index, 1);
    cookies.push(new RenewalCookie(name, value, path));
  }
  jar.set(source.origin, cookies);
}

export async function cookiesFor(target: url.URL, jar: Map<string, RenewalCookie[]>): Promise<Map<string, string>> {
  const cookies: Map<string, string> = parseCookiesHeader(await EasWebLoginController.tryFetchCookie(target.toString()));
  const issued: RenewalCookie[] = jar.get(target.origin) ?? [];
  for (const cookie of issued) {
    const prefix: string = cookie.path.endsWith('/') ? cookie.path : cookie.path + '/';
    if (target.pathname === cookie.path || target.pathname.startsWith(prefix)) {
      if (cookie.value.length > 0) cookies.set(cookie.name, cookie.value);
      else cookies.delete(cookie.name);
    }
  }
  return cookies;
}

/** Follow existing school SSO cookies over HTTPS, without submitting any credentials. */
export async function tryRenewShenzhenHttp(previous: EasSession, base: string = previous.webBaseUrl,
  onInteraction: () => void = () => {}): Promise<EasSession | undefined> {
  if (previous.campus !== EasCampus.SHENZHEN || base.length === 0 ||
    shenzhenTeachingBase(base) !== base || previous.stuId.length === 0) return undefined;
  const allowed: string[] = base === EasCampusUrls.SHENZHEN_DIRECT_BASE ? [base, 'https://ids.hit.edu.cn'] :
    [base, 'https://trust.hitsz.edu.cn', 'https://ids-hit-edu-cn-s.hitsz.edu.cn'];
  const jar: Map<string, RenewalCookie[]> = new Map<string, RenewalCookie[]>();
  const deadline: number = Date.now() + HTTP_RENEWAL_TIMEOUT_MS;
  try {
    let target: url.URL = url.URL.parseURL(base + '/cas');
    for (let hop: number = 0; hop < MAX_HOPS; hop++) {
      if (!allowed.includes(target.origin) || target.username.length > 0 ||
        target.password.length > 0) return undefined;
      if (isMfaPage(target.toString())) {
        onInteraction();
        return undefined;
      }
      const cookies: Map<string, string> = await cookiesFor(target, jar);
      const remaining: number = deadline - Date.now();
      if (remaining <= 0) return undefined;
      const headers: Map<string, string> = new Map<string, string>();
      headers.set('User-Agent', EasUserAgent.SHENZHEN_DESKTOP);
      const cookieHeader: string = EasSession.buildCookieHeader(cookies);
      if (cookieHeader.length > 0) headers.set('Cookie', cookieHeader);
      const response: EasApiResponse = await EasApiClient.requestFirstHop(target.toString(), EasHttpMethod.GET,
        headers, '', remaining);
      rememberCookies(jar, target, response.cookies);
      if (response.statusCode >= 300 && response.statusCode < 400 && response.location.length > 0) {
        const next: url.URL = url.URL.parseURL(response.location.trim(), target);
        target = url.URL.parseURL(secureShenzhenDirectUrl(next.toString()));
        continue;
      }
      if (response.statusCode !== 200 || target.origin !== base || !isShenzhenTeachingPage(target.toString())) {
        if (response.statusCode === 200 && target.origin !== base &&
          (isCredentialPromptPage(target.toString()) || expiredEvidence(response).startsWith('login-form'))) {
          onInteraction();
        }
        return undefined;
      }
      const userUrl: url.URL = url.URL.parseURL(base + '/user/me');
      const termUrl: url.URL = url.URL.parseURL(base + '/component/querydangqianxnxq');
      const scoped: Map<string, string>[] = await Promise.all([cookiesFor(userUrl, jar), cookiesFor(termUrl, jar)]);
      scoped[0].forEach((value: string, key: string) => {
        if (scoped[1].get(key) !== value) scoped[0].delete(key);
      });
      const verifyBudget: number = deadline - Date.now();
      if (verifyBudget <= 0) return undefined;
      const profile = await verifyShenzhenWebSession(base, scoped[0], verifyBudget);
      if (!profile || profile.account !== previous.stuId) return undefined;
      const renewed: EasSession = new EasSession();
      renewed.campus = EasCampus.SHENZHEN;
      renewed.stuId = profile.account;
      renewed.name = profile.name;
      renewed.stutype = previous.stutype;
      renewed.webBaseUrl = base;
      renewed.webCookies = scoped[0];
      return renewed;
    }
  } catch (_) {
    // ArkWeb remains available for pages that require JavaScript or additional verification.
  }
  return undefined;
}

import { url } from '@kit.ArkTS';
import { EasApiClient, EasHttpMethod } from '../eas/EasApiClient';
import { EasCampus, EasSession } from '../eas/EasSession';
import { EasSessionStore } from '../eas/EasSessionStore';
import { cookiesFor, rememberCookies, RenewalCookie } from '../eas/webLogin/ShenzhenHttpRenewal';
import { CARD_LOGIN, portalCallback } from './CampusCard';

export async function currentCardAccount(student: string, generation: number): Promise<boolean> {
  const session = await EasSessionStore.getInstance().load(EasCampus.SHENZHEN);
  return !!session && !session.demoMode && !session.loginExpired && session.stuId.trim() === student &&
    session.sessionGeneration === generation;
}

// Follow only the portal's own CAS chain. Never submit forms or pass teaching cookies to the portal.
export async function silentCardTicket(): Promise<string> {
  const deadline = Date.now() + 7000;
  const jar = new Map<string, RenewalCookie[]>();
  try {
    let target = url.URL.parseURL(CARD_LOGIN);
    for (let hop = 0; hop < 10; hop++) {
      if (target.username || target.password) return '';
      const auth = target.origin === 'https://ids.hit.edu.cn' && target.pathname === '/authserver/login';
      const portal = target.origin === 'https://dxcdp.hitsz.edu.cn' && target.pathname === '/portal-api/login_cas';
      if (!auth && !portal) return '';
      const cookies = await cookiesFor(target, jar);
      if (auth && cookies.size === 0) return '';
      const headers = new Map<string, string>();
      const cookie = EasSession.buildCookieHeader(cookies);
      if (cookie) headers.set('Cookie', cookie);
      const remaining = deadline - Date.now();
      if (remaining <= 0) return '';
      const response = await EasApiClient.requestFirstHop(target.toString(), EasHttpMethod.GET, headers, '', remaining);
      if (response.statusCode < 300 || response.statusCode >= 400 || !response.location) return '';
      rememberCookies(jar, target, response.cookies);
      target = url.URL.parseURL(response.location, target);
      const ticket = portalCallback(target.toString());
      if (ticket) return ticket;
    }
  } catch (_) {
    // ArkWeb handles interactive authentication and unsupported navigation.
  }
  return '';
}

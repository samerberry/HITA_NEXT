import { url } from '@kit.ArkTS';
import { webview } from '@kit.ArkWeb';
import { connection } from '@kit.NetworkKit';
import { EasApiClient, EasApiResponse, EasHttpMethod } from '../eas/EasApiClient';
import { EasCampus, EasSession } from '../eas/EasSession';
import { expiredEvidence, isShenzhenGatewayLoginRedirect } from '../eas/EasSessionStatus';
import { EasSessionStore } from '../eas/EasSessionStore';
import { EasUserAgent } from '../eas/webLogin/EasWebLoginConfig';
import { cookiesFor, rememberCookies, RenewalCookie } from '../eas/webLogin/ShenzhenHttpRenewal';
import { CARD_IDS, CARD_LOGIN, CARD_LOGIN_REQUIRED, CARD_NETWORK_ERROR, CARD_PORTAL, CARD_VPN_IDS,
  CARD_VPN_LOGIN, CARD_VPN_NETWORK_ERROR, CARD_VPN_PORTAL, CARD_VPN_REQUIRED, CardGateway, portalCallback } from './CampusCard';

const CARD_PROBE_MS = 1500;

// Default-network handovers can emit lost, available and validated in quick succession.
export function watchCardNetwork(changed: () => void): () => void {
  let timer = -1;
  let stopped = false;
  const schedule = (): void => {
    if (stopped) return;
    clearTimeout(timer);
    timer = setTimeout(() => {
      if (!stopped) changed();
    }, 500);
  };
  try {
    const watcher = connection.createNetConnection();
    let netId = connection.getDefaultNetSync().netId;
    let validated: boolean | undefined = undefined;
    watcher.on('netAvailable', (net: connection.NetHandle) => {
      if (net.netId === netId) return;
      netId = net.netId;
      validated = undefined;
      schedule();
    });
    watcher.on('netLost', (net: connection.NetHandle) => {
      if (net.netId !== netId) return;
      netId = -1;
      validated = undefined;
      schedule();
    });
    watcher.on('netCapabilitiesChange', (info: connection.NetCapabilityInfo) => {
      if (info.netHandle.netId !== netId) return;
      const ready = info.netCap.networkCap?.includes(connection.NetCap.NET_CAPABILITY_VALIDATED) ?? false;
      if (ready && validated === false) schedule();
      validated = ready;
    });
    watcher.register(() => {});
    return () => {
      stopped = true;
      clearTimeout(timer);
      try {
        watcher.unregister(() => {});
      } catch (_) {}
    };
  } catch (_) {
    // Foreground and explicit refresh still check the portal if network callbacks are unavailable.
    return () => {};
  }
}

function isCardPortalEntry(response: EasApiResponse): boolean {
  if (response.statusCode === 200) {
    return /<title\b[^>]*>[^<]*综合信息门户[^<]*<\/title>/i.test(response.body);
  }
  if (response.statusCode < 300 || response.statusCode >= 400 || !response.location?.trim()) return false;
  try {
    const target = url.URL.parseURL(response.location.trim(), CARD_PORTAL + '/portal/');
    if (target.username || target.password) return false;
    return (target.origin === CARD_IDS && target.pathname === '/authserver/login') ||
      (target.origin === CARD_PORTAL && ['/portal', '/portal/', '/portal/index.html', '/portal-api/login_cas'].includes(target.pathname));
  } catch (_) {
    return false;
  }
}

// Check the actual card portal, without login cookies, tokens or following redirects.
export async function canReachCardPortal(): Promise<boolean> {
  let timer = -1;
  try {
    const headers = new Map<string, string>();
    headers.set('Cache-Control', 'no-cache, no-store');
    const timeout = new Promise<boolean>((resolve) => {
      timer = setTimeout(() => resolve(false), CARD_PROBE_MS);
    });
    return await Promise.race([
      EasApiClient.requestFirstHop(CARD_PORTAL + '/portal/', EasHttpMethod.GET, headers, '', CARD_PROBE_MS)
        .then(isCardPortalEntry),
      timeout
    ]);
  } catch (_) {
    return false;
  } finally {
    clearTimeout(timer);
  }
}

export async function currentCardAccount(student: string, generation: number): Promise<boolean> {
  const session = await EasSessionStore.getInstance().load(EasCampus.SHENZHEN);
  return !!session && !session.demoMode && !session.loginExpired && session.stuId.trim() === student &&
    session.sessionGeneration === generation;
}

// CAS can send an absolute Location with the original service host instead of the gateway host.
export function cardVPNTarget(raw: string): string {
  if (/^https:\/\/dxcdp\.hitsz\.edu\.cn(?::443)?\/(?:portal-api\/login_cas|portal)(?:[/?#]|$)/i.test(raw)) {
    return raw.replace(/^https:\/\/dxcdp\.hitsz\.edu\.cn(?::443)?/i, CARD_VPN_PORTAL);
  }
  if (/^https:\/\/ids\.hit\.edu\.cn(?::443)?\/authserver\//i.test(raw)) {
    return raw.replace(/^https:\/\/ids\.hit\.edu\.cn(?::443)?/i, CARD_VPN_IDS);
  }
  return raw;
}

export class ShenzhenCardWebVPN implements CardGateway {
  private jar = new Map<string, RenewalCookie[]>();
  private incognito: boolean;

  constructor(incognito: boolean = false) {
    this.incognito = incognito;
  }

  reset(): void {
    this.jar = new Map<string, RenewalCookie[]>();
  }

  private async privateCookie(target: string): Promise<string> {
    let timer = -1;
    try {
      const timeout = new Promise<string>((resolve) => {
        timer = setTimeout(() => resolve(''), 3000);
      });
      return await Promise.race([webview.WebCookieManager.fetchCookie(target, true), timeout]);
    } catch (_) {
      return '';
    } finally {
      clearTimeout(timer);
    }
  }

  async request(target: string, headers: Map<string, string>, timeoutMs: number): Promise<EasApiResponse> {
    const dest = url.URL.parseURL(target);
    const portal = dest.origin === CARD_VPN_PORTAL && dest.pathname.startsWith('/portal-api/');
    const auth = dest.origin === CARD_VPN_IDS && dest.pathname === '/authserver/login' && !headers.has('token');
    if (dest.username || dest.password || (!portal && !auth)) throw new Error(CARD_VPN_NETWORK_ERROR);
    const jar = this.jar;
    const deadline = Date.now() + timeoutMs;
    // Ask ArkWeb for this exact destination. Never copy the teaching system's SESSION to the portal.
    const cookie = this.incognito ? await this.privateCookie(target) :
      EasSession.buildCookieHeader(await cookiesFor(dest, jar));
    if (cookie) headers.set('Cookie', cookie);
    headers.set('User-Agent', EasUserAgent.SHENZHEN_DESKTOP);
    const remaining = deadline - Date.now();
    if (remaining <= 0) throw new Error(CARD_VPN_NETWORK_ERROR);
    const response = await EasApiClient.requestFirstHop(target, EasHttpMethod.GET, headers, '', remaining);
    if (!response.statusCode) throw new Error(CARD_VPN_NETWORK_ERROR);
    if (isShenzhenGatewayLoginRedirect(response) ||
      (response.statusCode >= 300 && response.statusCode < 400 &&
        /^https:\/\/trust\.hitsz\.edu\.cn(?::443)?\/portal(?:\/|[?#]|$)/i.test(response.location))) {
      throw new Error(CARD_VPN_REQUIRED);
    }
    if (response.statusCode === 200 && response.body.trim().startsWith('<')) {
      const evidence = expiredEvidence(response);
      if (evidence.startsWith('login-form:') || evidence.startsWith('login-redirect:') ||
        evidence === 'vpn-shortcut-bootstrap') throw new Error(CARD_VPN_REQUIRED);
    }
    if (!this.incognito && response.cookies) rememberCookies(jar, dest, response.cookies);
    return response;
  }
}

// Follow only the portal's own CAS chain. Never submit forms or pass teaching cookies to the portal.
export async function silentCardTicket(gateway?: CardGateway): Promise<string> {
  const deadline = Date.now() + 7000;
  const jar = new Map<string, RenewalCookie[]>();
  try {
    let target = url.URL.parseURL(gateway ? CARD_VPN_LOGIN : CARD_LOGIN);
    for (let hop = 0; hop < 10; hop++) {
      if (target.username || target.password) return '';
      const ids = target.origin === (gateway ? CARD_VPN_IDS : CARD_IDS);
      if (ids && target.pathname.startsWith('/authserver/reauthcheck/')) throw new Error(CARD_LOGIN_REQUIRED);
      const auth = ids && target.pathname === '/authserver/login';
      const portal = target.origin === (gateway ? CARD_VPN_PORTAL : CARD_PORTAL) && target.pathname === '/portal-api/login_cas';
      if (!auth && !portal) return '';
      const headers = new Map<string, string>();
      if (!gateway) {
        const cookie = EasSession.buildCookieHeader(await cookiesFor(target, jar));
        if (cookie) headers.set('Cookie', cookie);
      }
      const remaining = deadline - Date.now();
      if (remaining <= 0) throw new Error(gateway ? CARD_VPN_NETWORK_ERROR : CARD_NETWORK_ERROR);
      const response = gateway ? await gateway.request(target.toString(), headers, remaining) :
        await EasApiClient.requestFirstHop(target.toString(), EasHttpMethod.GET, headers, '', remaining);
      if (response.statusCode === 0) throw new Error(CARD_NETWORK_ERROR);
      // An empty cookie jar or an unexpected page is not proof that CAS needs user input.
      if (response.statusCode === 401 || (auth && response.statusCode === 200 &&
        expiredEvidence(response).startsWith('login-form:'))) throw new Error(CARD_LOGIN_REQUIRED);
      if (response.statusCode < 300 || response.statusCode >= 400 || !response.location) return '';
      if (!gateway) rememberCookies(jar, target, response.cookies);
      const next = url.URL.parseURL(response.location, target);
      target = gateway ? url.URL.parseURL(cardVPNTarget(next.toString())) : next;
      const ticket = portalCallback(target.toString(), !!gateway);
      if (ticket) return ticket;
    }
  } catch (error) {
    const message = (error as Error).message;
    if (message === CARD_LOGIN_REQUIRED || message === CARD_NETWORK_ERROR ||
      message === CARD_VPN_REQUIRED || message === CARD_VPN_NETWORK_ERROR) throw error as Error;
    // Unknown redirects and transport errors must not open the login Web view.
  }
  return '';
}

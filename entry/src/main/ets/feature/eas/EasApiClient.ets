/**
 * EasApiClient.ets — 教务数据 HTTP 客户端：Cookie 注入与会话失效判定。
 *
 * 校区数据端点形态：
 *  - 深圳：JSON（ParsedShenzhenWebScores: code/msg/content.list[] …）
 *  - 威海：webvpn 编码前缀下的端点（kjscx/queryJxlListBySjid、cjcx/queryQmcj …），带 JSESSIONID
 *  - 本部：vpn 代理域名 + CAS 会话（HIT / JSESSIONID）
 * 请求路径由 EasDataProvider 配置。
 */
import { http } from '@kit.NetworkKit';
import { url as netUrl } from '@kit.ArkTS';
import { rcp } from '@kit.RemoteCommunicationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { EasCampusConfig, EasCampusUrls, EasUserAgent, isWeihaiDirect, shenzhenTeachingBase,
  weihaiDataBaseUrl } from './webLogin/EasWebLoginConfig';
import { EasCampus, EasSession } from './EasSession';
import { sameShenzhenSession, shenzhenCookiesFor, shenzhenUpdates, validShenzhenPayload } from './ShenzhenCookies';
import { EasAccess } from './auth/EasAccess';
import { EasSessionStore } from './EasSessionStore';
import { benbuGraduateRedirectEvidence, describeExpiredEvidence, EasSessionResponse, expiredEvidence,
  isShenzhenGatewayLoginRedirect, isShenzhenTeachingLoginRedirect } from './EasSessionStatus';

const TAG: string = 'HitaEasApi';
const DOMAIN: number = 0x0000;

function isBenbuGraduateUrl(url: string): boolean {
  return url.startsWith(EasCampusUrls.GRADUATE_BASE + '/') ||
    url.startsWith(EasCampusUrls.GRADUATE_COURSE_BASE + '/');
}

function benbuGatewayOrigin(url: string): string {
  if (!url.startsWith('https://')) return '';
  const origins: string[] = [EasCampusUrls.JWTS_BASE, EasCampusUrls.GRADUATE_BASE, EasCampusUrls.GRADUATE_COURSE_BASE,
    EasCampusUrls.BENBU_BASE, EasCampusUrls.SJJX_BASE, EasCampusUrls.EELABINFO_URL, 'https://vpn.hit.edu.cn'];
  return origins.find((origin: string) => url === origin || url.startsWith(origin + '/')) ?? '';
}

export enum EasHttpMethod {
  GET = 'GET',
  POST = 'POST'
}

export class EasApiResponse implements EasSessionResponse {
  statusCode: number = 0;
  body: string = '';
  cookies: string = '';
  location: string = '';
  shenzhenBase?: string;
  weihaiDirect?: boolean;
  benbuTeaching?: boolean;
}

export class EasApiClientOptions {
  method: EasHttpMethod = EasHttpMethod.GET;
  /** POST body（JSON 字符串或表单串）。 */
  body: string = '';
  /** 追加请求头。 */
  extraHeaders: Map<string, string> = new Map<string, string>();
  /** 超时 ms。 */
  timeoutMs: number = 20000;
  /** Session probes must reach the server rather than reuse a cached business page. */
  useCache: boolean = true;
  /** 是否跟随重定向（http 模块默认跟随，保留开关以便抓包期关闭）。 */
  followRedirects: boolean = true;
  shenzhenReadOnly: boolean = false;
  /** 非幂等请求在等待会话读取期间可能被用户取消，发包前做最后一次同步校验。 */
  authorizeShenzhenWrite?: () => boolean;
  weihaiRefererPath: string = '';
}

/**
 * 失效重登回调：返回 true 表示已把新一代会话凭据写回传入的 session（调用方重试一次），
 * false 表示放弃，由调用方标记过期。对应 sessionGeneration +1 的重登协议。
 */
export type EasReloginHandler = (session: EasSession, reason: string, active?: () => boolean) => Promise<boolean>;

export class EasApiClient {
  private static shenzhenOrder: number = 0;
  private readonly interactive: boolean;

  constructor(interactive: boolean = true) {
    this.interactive = interactive;
  }
  /** 应用启动后由静默续期服务注册；未注册时认证失效直接标记过期。 */
  private static defaultReloginHandler: EasReloginHandler | undefined = undefined;
  private reloginHandler: EasReloginHandler | undefined = undefined;

  static setDefaultReloginHandler(handler: EasReloginHandler | undefined): void {
    EasApiClient.defaultReloginHandler = handler;
  }

  setReloginHandler(handler: EasReloginHandler): void {
    this.reloginHandler = handler;
  }

  /**
   * 发起数据请求：合并校区 Cookie 到请求头，遇到明确的认证失效响应
   * 先尝试重登并重试一次，仍失效才标记过期。
   */
  async request(session: EasSession, cfg: EasCampusConfig, path: string,
    options: EasApiClientOptions): Promise<EasApiResponse> {
    // Demo data is supplied by local providers. Never send this session to a school endpoint.
    if (session.demoMode) throw new Error('暂无数据');
    const sz = session.campus === EasCampus.SHENZHEN;
    const active = sz ? EasAccess.capture(session.campus) : undefined;
    const relogin: EasReloginHandler | undefined = !sz || this.interactive ?
      this.reloginHandler ?? EasApiClient.defaultReloginHandler : undefined;
    // 已知过期时先走续期，仍然只允许一次续期和一次新会话请求。
    const canRetry = !sz || options.method === EasHttpMethod.GET || options.shenzhenReadOnly;
    if (sz && session.sessionGeneration > 0) {
      const stored = await EasSessionStore.getInstance().load(session.campus);
      if (session.stuId && (!stored || stored.demoMode || stored.stuId !== session.stuId ||
        stored.getStudentType() !== session.getStudentType())) throw new Error('深圳教务账号已变化');
      if (stored && (sameShenzhenSession(stored, session) ||
        (session.stuId && stored.sessionGeneration > session.sessionGeneration))) session.adoptWebLogin(stored);
    }
    const preflight: boolean = (session.campus === EasCampus.WEIHAI && session.loginExpired) ||
      (sz && (session.loginExpired || (session.stuId.length > 0 &&
        !EasSession.hasShenzhenWebSessionCookies(shenzhenCookiesFor(session, '/')))));
    if (preflight && (relogin === undefined || !await relogin(session, 'stored session expired', active))) {
      throw new Error('教务会话已失效，请重新登录');
    }
    const attempts: number = canRetry || preflight ? 2 : 1;
    for (let i = preflight ? 1 : 0; i < attempts; i++) {
      // 续期可能改变线路，地址和请求头都使用当前会话。
      const generation: number = session.sessionGeneration;
      const base: string = this.dataBaseUrl(session, cfg);
      const weihai: boolean = session.campus === EasCampus.WEIHAI;
      const directWeihai: boolean = weihai && isWeihaiDirect(base);
      const requestPath: string = directWeihai ? path.replace(/\?vpn-12-o1-jwts\.hitwh\.edu\.cn$/, '') : path;
      const url: string = EasApiClient.joinUrl(base, requestPath);
      if (session.campus === EasCampus.BENBU && benbuGatewayOrigin(url) !== base) {
        throw new Error('本部教务地址无效');
      }
      const header: Map<string, string> = new Map<string, string>();
      options.extraHeaders.forEach((value: string, key: string) => {
        header.set(key, value);
      });
      if (weihai) {
        header.set('Origin', directWeihai ? base : EasCampusUrls.WEIHAI_BASE);
        const referer: string = options.weihaiRefererPath || requestPath;
        header.set('Referer', EasApiClient.joinUrl(base, referer));
      }
      const expected = sz && session.sessionGeneration > 0 && session.stuId ?
        EasSession.decode(session.encode()) : undefined;
      const order = sz ? ++EasApiClient.shenzhenOrder : 0;
      let sourcePath = url.substring(base.length).split('?')[0];
      if (sz) {
        if (shenzhenTeachingBase(url) !== base) throw new Error('深圳教务地址无效');
        if (header.has('Origin')) header.set('Origin', base);
        const referer = header.get('Referer') ?? '';
        const oldBase = shenzhenTeachingBase(referer);
        if (oldBase) header.set('Referer', base + referer.substring(oldBase.length));
        header.delete('Cookie');
      }
      const cookieHeader: string = EasSession.buildCookieHeader(sz ?
        shenzhenCookiesFor(session, sourcePath) : session.webCookies);
      if (cookieHeader.length > 0) {
        header.set('Cookie', cookieHeader);
      }
      if (!header.has('User-Agent')) {
        header.set('User-Agent', this.userAgentFor(session, cfg));
      }
      // Keep the endpoint-specific Accept header.  Weihai returns HTML pages
      // for terms and the timetable; overriding it with JSON makes WebVPN
      // occasionally return the login shell instead of the business page.
      if (!header.has('Accept')) {
        header.set('Accept', 'application/json, text/plain, */*');
      }
      if (options.body.length > 0) {
        if (!header.has('Content-Type')) {
          header.set('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
        }
      }
      // 重登后的重试不能读缓存，否则可能拿回刚才那张失效页，把新会话又标成过期。
      const useCache: boolean = options.useCache && i === 0;
      // 深圳的登录重定向必须在首跳识别，携带教务 Cookie 的请求只继续跟随同源跳转。
      const gatewayChecked: boolean = session.campus === EasCampus.SHENZHEN;
      if (options.authorizeShenzhenWrite && (!gatewayChecked || canRetry || !options.authorizeShenzhenWrite())) {
        throw new Error('本次教务操作已取消');
      }
      let resp: EasApiResponse = await EasApiClient.doHttp(url, options.method, header, options.body,
        options.timeoutMs, useCache, options.followRedirects && !gatewayChecked && !directWeihai);
      if (gatewayChecked && resp.statusCode >= 300 && resp.statusCode < 400) {
        const gatewayLogin: boolean = isShenzhenGatewayLoginRedirect(resp) ||
          isShenzhenTeachingLoginRedirect(resp, base);
        hilog.info(DOMAIN, TAG, 'Shenzhen redirect status=%{public}d gatewayLogin=%{public}s target=%{public}s',
          resp.statusCode, String(gatewayLogin), EasApiClient.redirectTarget(resp.location));
        const target: string = /^\/(?![\/\\])/.test(resp.location) ? base + resp.location : resp.location;
        if (canRetry && !gatewayLogin && options.followRedirects && shenzhenTeachingBase(target) === base) {
          sourcePath = target.substring(base.length).split('?')[0];
          header.delete('Cookie');
          const scoped = EasSession.buildCookieHeader(shenzhenCookiesFor(session, sourcePath));
          if (scoped) header.set('Cookie', scoped);
          const switchToGet: boolean = resp.statusCode === 303 ||
            ((resp.statusCode === 301 || resp.statusCode === 302) && options.method === EasHttpMethod.POST);
          resp = await EasApiClient.doHttp(target, switchToGet ? EasHttpMethod.GET : options.method,
            header, switchToGet ? '' : options.body, options.timeoutMs, useCache, false);
        }
      }
      if (directWeihai) resp.weihaiDirect = true;
      if (base === EasCampusUrls.JWTS_BASE) resp.benbuTeaching = true;
      if (gatewayChecked) resp.shenzhenBase = base;
      const rawEvidence: string = (isBenbuGraduateUrl(url) ? benbuGraduateRedirectEvidence(resp) : '') ||
        expiredEvidence(resp);
      const deferToBridge: boolean = isBenbuGraduateUrl(url) && path.indexOf('/yjsgl/outInterface/') >= 0 &&
        (rawEvidence === 'vpn-verify-redirect' || rawEvidence === 'vpn-shortcut-bootstrap');
      const evidence: string = deferToBridge ? '' : rawEvidence;
      if (expected) {
        const latest = await EasSessionStore.getInstance().load(EasCampus.SHENZHEN);
        if (!latest || !sameShenzhenSession(expected, latest)) {
          if (latest && !latest.demoMode && latest.stuId === expected.stuId &&
            latest.getStudentType() === expected.getStudentType() && !latest.loginExpired && i + 1 < attempts) {
            session.adoptWebLogin(latest);
            continue;
          }
          throw new Error('深圳教务会话已变化');
        }
        // Another read already rotated the rejected cookie. Try that value before starting SSO.
        if (evidence && i + 1 < attempts && cookieHeader !==
          EasSession.buildCookieHeader(shenzhenCookiesFor(latest, url.substring(base.length).split('?')[0]))) {
          session.adoptWebLogin(latest);
          continue;
        }
      }
      if (sz && generation === session.sessionGeneration && i === 0 && canRetry &&
        resp.statusCode === 0 && session.stuId && relogin && await relogin(session, 'route unavailable', active)) continue;
      if (sz && generation === session.sessionGeneration && !evidence && resp.statusCode === 200 &&
        resp.cookies && expected && expected.webBaseUrl === base && validShenzhenPayload(resp.body)) {
        const updates = shenzhenUpdates(base, sourcePath, resp.cookies);
        if (updates.length > 0) {
          try {
            await EasSessionStore.getInstance().rotateShenzhen(expected, updates, order);
            if (sameShenzhenSession(session, expected)) session.adoptWebLogin(expected);
          } catch (_) {
            hilog.warn(DOMAIN, TAG, 'Shenzhen cookie persistence failed');
          }
        }
      }
      if (evidence.length > 0) {
        hilog.info(DOMAIN, TAG, 'Auth failure campus=%{public}s path=%{public}s status=%{public}d attempt=%{public}d evidence=%{public}s',
          session.campus.toString(), EasApiClient.redirectTarget(path), resp.statusCode, i, evidence);
        // 并发查询可能共用同一对象。迟到的旧响应不能再次续期或标记新会话。
        if ((weihai || sz) && generation !== session.sessionGeneration) {
          if (i + 1 < attempts && !session.loginExpired) continue;
          return resp;
        }
        if (relogin !== undefined && i + 1 < attempts && await relogin(session, 'session invalid', active)) {
          continue; // 重登成功后用新凭据重试一次
        }
        hilog.warn(DOMAIN, TAG, 'Marking session expired campus=%{public}s path=%{public}s evidence=%{public}s',
          session.campus.toString(), EasApiClient.redirectTarget(path), evidence);
        if ((weihai || sz) && generation !== session.sessionGeneration) return resp;
        if (weihai) session.loginExpired = true;
        if (expected) {
          await EasSessionStore.getInstance().markExpired(expected,
            describeExpiredEvidence(evidence) + '（' + EasApiClient.redirectTarget(path) + '）');
          return resp;
        }
        await EasSessionStore.getInstance().markExpired(session,
          describeExpiredEvidence(evidence) + '（' + EasApiClient.redirectTarget(path) + '）');
      }
      return resp;
    }
    return new EasApiResponse(); // 理论不可达
  }

  /** 允许跨子系统桥接流程（如本部研究生 gcourse）在遇到 VPN/认证跳转时复用静默续期。 */
  async tryRelogin(session: EasSession, reason: string): Promise<boolean> {
    if (session.demoMode) return false;
    const relogin: EasReloginHandler | undefined = this.reloginHandler ?? EasApiClient.defaultReloginHandler;
    if (relogin === undefined) return false;
    return await relogin(session, reason);
  }

  /** Record authentication failures discovered on multi-hop course bridge requests that bypass request(). */
  static async recordAuthFailure(session: EasSession, url: string, resp: EasApiResponse): Promise<void> {
    const evidence: string = (isBenbuGraduateUrl(url) ? benbuGraduateRedirectEvidence(resp) : '') ||
      expiredEvidence(resp);
    if (evidence.length === 0) return;
    const rawPath: string = url.replace(/^https?:\/\/[^\/]+/, '') || '/';
    const target: string = EasApiClient.redirectTarget(rawPath);
    hilog.warn(DOMAIN, TAG, 'Marking session expired campus=%{public}s path=%{public}s evidence=%{public}s',
      session.campus.toString(), target, evidence);
    await EasSessionStore.getInstance().markExpired(session,
      describeExpiredEvidence(evidence) + '（' + target + '）');
  }

  /** 威海按培养层次及已登录线路访问；历史威海本科会话默认走 WebVPN。 */
  private dataBaseUrl(session: EasSession, cfg: EasCampusConfig): string {
    if (session.campus === EasCampus.SHENZHEN) {
      return session.webBaseUrl === EasCampusUrls.SHENZHEN_DIRECT_BASE ?
        EasCampusUrls.SHENZHEN_DIRECT_BASE : EasCampusUrls.SHENZHEN_PROXY_BASE;
    }
    if (session.campus.toString() === 'WEIHAI') {
      return weihaiDataBaseUrl(session);
    }
    if (session.getStudentType() === '2') {
      return EasCampusUrls.GRADUATE_BASE;
    }
    return EasCampusUrls.JWTS_BASE;
  }

  private userAgentFor(session: EasSession, cfg: EasCampusConfig): string {
    // Android EASWebSource 对新版深圳 Web 接口固定使用桌面 UA；旧校区
    // 沿用移动 UA 以兼容旧教务页面。
    if (session.campus.toString() === 'SHENZHEN') {
      return EasUserAgent.SHENZHEN_DESKTOP;
    }
    return EasUserAgentFallback.value;
  }

  /** 只记录重定向目标的主机和路径，不记录可能带票据的查询串。 */
  private static redirectTarget(location: string): string {
    const end: number = location.search(/[?#]/);
    return end >= 0 ? location.substring(0, end) : location;
  }

  static joinUrl(base: string, path: string): string {
    if (path.length === 0) {
      return base;
    }
    if (path.indexOf('http://') === 0 || path.indexOf('https://') === 0) {
      return path;
    }
    return base.replace(/\/+$/, '') + '/' + path.replace(/^\/+/, '');
  }

  static async doHttp(url: string, method: EasHttpMethod, header: Map<string, string>, body: string,
    timeoutMs: number, useCache: boolean = true, followRedirects: boolean = true): Promise<EasApiResponse> {
    if (/^http:\/\/(?:[\w-]+\.)?i?vpn\.hit\.edu\.cn(?::\d+)?(?:[/?#]|$)/i.test(url)) return new EasApiResponse();
    const benbuOrigin = benbuGatewayOrigin(url);
    if (benbuOrigin) {
      return EasApiClient.requestBenbu(benbuOrigin, url, method, header, body, timeoutMs, useCache, followRedirects);
    }
    // 威海的校园网探测、登录校验和后续查询统一沿用 NetworkKit。
    if (!followRedirects && shenzhenTeachingBase(url).length > 0) {
      const firstHopHeaders: Map<string, string> = new Map<string, string>(header);
      if (!useCache) firstHopHeaders.set('Cache-Control', 'no-cache, no-store');
      return EasApiClient.requestFirstHop(url, method, firstHopHeaders, body, timeoutMs);
    }
    const httpRequest: http.HttpRequest = http.createHttp();
    const opts: http.HttpRequestOptions = {
      method: method === EasHttpMethod.POST ? http.RequestMethod.POST : http.RequestMethod.GET,
      header: EasApiClient.headerToObject(header),
      connectTimeout: timeoutMs,
      readTimeout: timeoutMs,
      usingCache: useCache,
      expectDataType: http.HttpDataType.STRING
    };
    if (body.length > 0) {
      opts.extraData = body;
    }
    if (!followRedirects) opts.maxRedirects = 0;
    try {
      const resp: http.HttpResponse = await httpRequest.request(url, opts);
      const out: EasApiResponse = new EasApiResponse();
      out.statusCode = resp.responseCode;
      out.body = resp.result === undefined ? '' : String(resp.result);
      out.cookies = resp.cookies || EasApiClient.responseHeader(resp.header, 'set-cookie');
      out.location = EasApiClient.responseHeader(resp.header, 'location');
      return out;
    } catch (e) {
      const out: EasApiResponse = new EasApiResponse();
      out.statusCode = 0;
      out.body = '';
      return out;
    } finally {
      httpRequest.destroy();
    }
  }

  // 只允许同一 HTTPS 应用内跳转。跨系统 SSO 由研究生和实验桥接分别处理各自的 Cookie。
  private static async requestBenbu(origin: string, url: string, method: EasHttpMethod, header: Map<string, string>,
    body: string, timeoutMs: number, useCache: boolean, followRedirects: boolean): Promise<EasApiResponse> {
    const headers = new Map<string, string>(header);
    if (!useCache) headers.set('Cache-Control', 'no-cache, no-store');
    const deadline = Date.now() + timeoutMs;
    for (let hop = 0; hop < 6; hop++) {
      const remaining = deadline - Date.now();
      if (remaining <= 0) break;
      const response = await EasApiClient.requestFirstHop(url, method, headers, body, remaining);
      const location = response.location?.trim() ?? '';
      if (!followRedirects || ![301, 302, 303, 307, 308].includes(response.statusCode) ||
        !location || /[\\\x00-\x20]/.test(location) ||
        (isBenbuGraduateUrl(url) && benbuGraduateRedirectEvidence(response))) return response;
      try {
        const target = netUrl.URL.parseURL(location, url);
        if (target.origin !== origin || target.username || target.password) return response;
        url = target.toString();
      } catch (_) {
        return response;
      }
      if (response.statusCode === 303 || ((response.statusCode === 301 || response.statusCode === 302) &&
        method === EasHttpMethod.POST)) {
        method = EasHttpMethod.GET;
        body = '';
        headers.delete('Content-Type');
      }
    }
    return new EasApiResponse();
  }

  // Network Kit reports a redirect-limit error if maxRedirects is zero. Use the actual first response here.
  static async requestFirstHop(url: string, method: EasHttpMethod, header: Map<string, string>, body: string,
    timeoutMs: number): Promise<EasApiResponse> {
    const out: EasApiResponse = new EasApiResponse();
    if (!url.startsWith('https://')) return out;
    let session: rcp.Session | undefined;
    try {
      const connectMs: number = shenzhenTeachingBase(url).length > 0 ? Math.min(timeoutMs, 3000) : timeoutMs;
      session = rcp.createSession({
        requestConfiguration: { transfer: { autoRedirect: false, timeout: { connectMs, transferMs: timeoutMs } } }
      });
      const headers: rcp.RequestHeaders = EasApiClient.headerToObject(header);
      const resp: rcp.Response = await session.fetch(new rcp.Request(url, method, headers,
        body.length > 0 || (method === EasHttpMethod.POST &&
          (shenzhenTeachingBase(url).length > 0 || benbuGatewayOrigin(url).length > 0)) ? body : undefined));
      out.statusCode = resp.statusCode;
      out.body = resp.toString() ?? '';
      out.cookies = EasApiClient.responseHeader(resp.headers, 'set-cookie');
      out.location = EasApiClient.responseHeader(resp.headers, 'location');
    } catch (error) {
      if (isBenbuGraduateUrl(url)) {
        const code: number = (error as BusinessError)?.code ?? 0;
        hilog.warn(DOMAIN, TAG, 'Benbu graduate first hop failed method=%{public}s host=%{public}s code=%{public}d',
          method, url.split('/')[2], code);
      }
    } finally {
      session?.close();
    }
    return out;
  }

  private static responseHeader(header: Object, name: string): string {
    if (header === undefined || header === null) return '';
    const fields: Record<string, string | string[]> = header as Record<string, string | string[]>;
    for (const key of Object.keys(fields)) {
      if (key.toLowerCase() !== name) continue;
      const value: string | string[] = fields[key];
      return Array.isArray(value) ? (value as string[]).join('\n') : (value ?? '');
    }
    return '';
  }

  private static headerToObject(header: Map<string, string>): Record<string, string> {
    const o: Record<string, string> = {};
    header.forEach((value: string, key: string) => {
      o[key] = value;
    });
    return o;
  }
}

/** UA 回退常量（避免与 config 循环依赖的临时归属，后续并入 EasWebLoginConfig）。 */
export class EasUserAgentFallback {
  static readonly value: string =
    // Android's legacy Weihai/Benbu source deliberately uses a desktop UA;
    // the old EAS renders a different mobile shell that the HTML parser cannot
    // use for terms and timetable pages.
    'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15';
}

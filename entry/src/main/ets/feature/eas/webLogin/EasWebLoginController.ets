/**
 * EasWebLoginController.ets — ArkWeb 网页登录状态机。
 *
 * 1:1 对齐 Android HITA (WebViewLoginActivity.kt, ShenzhenWebAutoLogin.kt, WebLoginSuccessPolicy.kt)：
 *  1. 页面推进完全由 ArkWeb 生命周期事件（onPageBegin / onPageEnd）驱动，杜绝定时器打断网络加载。
 *  2. 深圳校区：
 *     - 初始为桌面 UA，进入 CAS 自动切回移动 UA（保留真实系统 UA，不留空）；
 *     - 自动执行 aTrust shortcut forceWeb 模式；
 *     - 注入视口修正 CSS/JS（aTrust 门户、深圳教务桌面视图、MFA 视口）；
 *     - 自动执行 ShenzhenWebAutoLogin 点击脚本（自动点击“统一身份认证登录”/培养层次）。
 *  3. Cookie 采集与收尾：仅在检测到已认证成功页或进入目标教务系统时启动轮询收尾。
 */
import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { http } from '@kit.NetworkKit';
import { EasCampus, EasSession } from '../EasSession';
import {
  EasCampusConfig,
  EasCampusUrls,
  easWebLoginConfigFor,
  EasUserAgent,
  isWeihaiDirect,
  shenzhenTeachingBase
} from './EasWebLoginConfig';
import {
  hasRequiredCookiesFor,
  hasWeihaiVpnTicket,
  hostOf,
  isAuthenticationPage,
  isBenbuEasPage,
  isConnectedBenbuVpnPage,
  isCurrentBenbuDocument,
  isBlank,
  isJwtsPage,
  isIvpnRedirectPage,
  isMfaPage,
  isPortalHomePage,
  isShenzhenTeachingPage,
  isShenzhenProxyJwPage,
  isSuccessPageFor,
  isTrustPortalPage,
  logUrl,
  parseCookiesHeader,
  pathOf,
  reauthenticationUrl
} from './EasWebLoginProbe';
import { EasApiClient, EasApiResponse, EasHttpMethod } from '../EasApiClient';
import { acceptsShenzhenCookies, verifyShenzhenWebSession } from './ShenzhenWebSession';
import { BenbuGraduateData } from '../data/BenbuGraduateData';
import { EasLegacyTimetableParser } from '../data/EasLegacyTimetableParser';

const TAG: string = 'HitaLogin';
const DOMAIN: number = 0x0000;

/** 状态机阶段 */
export enum EasLoginPhase {
  IDLE = 'IDLE',
  LOADING = 'LOADING',
  SUCCESS_PROBE = 'SUCCESS_PROBE',
  DONE = 'DONE',
  ERROR = 'ERROR'
}

const COOKIE_RETRY_COUNT_MAX: number = 30;
const COOKIE_RETRY_DELAY_MS: number = 500;
const EELAB_NAV_TIMEOUT_MS: number = 10000;
const SJJX_NAV_TIMEOUT_MS: number = 4000;
const GCOURSE_NAV_TIMEOUT_MS: number = 4500;
const GCOURSE_POLL_INTERVAL_MS: number = 400;
const EXPERIMENT_TOTAL_TIMEOUT_MS: number = 8000;
const EELAB_USER_AGENT: string =
  'Mozilla/5.0 (Linux; Android 16; sdk_gphone64_arm64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.6998.135 Mobile Safari/537.36';

export class EasWebLoginController {
  // —— UI 回调 ——
  onPhaseChanged: (phase: string, detail: string) => void = () => {};
  onProgress: (percent: number) => void = () => {};
  onError: (message: string) => void = () => {};
  onFinished: (session: EasSession) => void = () => {};

  private webController: webview.WebviewController | undefined = undefined;
  private cfg: EasCampusConfig | undefined = undefined;
  private phase: EasLoginPhase = EasLoginPhase.IDLE;
  private finished: boolean = false;
  private loginGeneration: number = 0;
  private navigationGeneration: number = 0;
  private completing: boolean = false;
  private weihaiExchangeAttempts: number = 0;
  private benbuVerificationAttempts: number = 0;

  // —— 会话状态 ——
  private session: EasSession = new EasSession();
  private lastUrl: string = '';
  private mobileUa: string = EasUserAgent.ANDROID_MOBILE_REF;
  private desktopCas: boolean = false;
  private shenzhenDesktopUaApplied: boolean = false;
  private weihaiGraduateDesktopUaApplied: boolean = false;
  private shenzhenReauthenticationStarted: boolean = false;
  private shenzhenForceWebModeApplied: boolean = false;
  private autoOpeningJwts: boolean = false;
  private benbuVpnResumed: boolean = false;
  private portalOpenAttempts: number = 0;

  // —— 深圳校区自动点击推进 ——
  private shenzhenAutoAdvanceGeneration: number = 0;
  private shenzhenAutoAdvanceScheduledGeneration: number = -1;
  private shenzhenUnifiedLoginClicked: boolean = false;
  private shenzhenRoleSelectionClicked: boolean = false;

  // —— Cookie 轮询 ——
  private cookieRetryCount: number = 0;
  private cookiePollingGeneration: number = 0;
  private cookiePollingActive: boolean = false;

  // —— BENBU 本科 sjjx（实验教学）桥接流程 ——
  private navigatingToSjjx: boolean = false;
  private sjjxFetching: boolean = false;
  private sjjxFetchTimer: number = -1;
  private sjjxTimeoutTimer: number = -1;
  private pendingSjjxCookies: Map<string, string> = new Map<string, string>();
  private experimentTimeoutTimer: number = -1;

  // —— BENBU 研究生 gcourse（课程与成绩系统）预桥接流程 ——
  private navigatingToGcourse: boolean = false;
  private gcourseFetching: boolean = false;
  private gcourseFetchTimer: number = -1;
  private gcoursePollTimer: number = -1;
  private gcourseTimeoutTimer: number = -1;
  private pendingGcourseCookies: Map<string, string> = new Map<string, string>();
  private verifiedLandingUrl: string = '';

  // —— BENBU 本科 EELAB token 流程 ——
  private navigatingToEelab: boolean = false;
  private eelabTokenFetching: boolean = false;
  private collectedEasCookies: Map<string, string> = new Map<string, string>();
  private eelabTimeoutTimer: number = -1;
  private eelabFetchTimer: number = -1;

  attachWeb(controller: webview.WebviewController): void {
    this.webController = controller;
  }

  start(campusCode: string, studentType: string, config?: EasCampusConfig, desktopCas: boolean = false): void {
    this.desktopCas = desktopCas;
    this.stop();
    const campus: EasCampus = EasWebLoginController.campusOfCode(campusCode);
    this.cfg = config ?? easWebLoginConfigFor(campus, studentType);
    this.finished = false;
    this.cookieRetryCount = 0;
    this.weihaiExchangeAttempts = 0;
    this.benbuVerificationAttempts = 0;
    this.cookiePollingActive = false;
    this.cookiePollingGeneration++;
    this.shenzhenDesktopUaApplied = false;
    this.shenzhenReauthenticationStarted = false;
    this.shenzhenForceWebModeApplied = false;
    this.shenzhenUnifiedLoginClicked = false;
    this.shenzhenRoleSelectionClicked = false;
    this.shenzhenAutoAdvanceScheduledGeneration = -1;
    this.autoOpeningJwts = false;
    this.benbuVpnResumed = false;
    this.portalOpenAttempts = 0;
    this.pendingSjjxCookies = new Map<string, string>();
    this.pendingGcourseCookies = new Map<string, string>();
    this.verifiedLandingUrl = '';
    this.navigatingToEelab = false;
    this.eelabTokenFetching = false;
    this.eelabFetchTimer = -1;
    this.collectedEasCookies = new Map<string, string>();
    this.lastUrl = '';
    this.session = new EasSession();
    this.session.campus = campus;
    this.session.setStudentType(this.cfg.studentType);
    this.setError('');
    this.setPhase(EasLoginPhase.LOADING, '正在进入 ' + this.cfg.displayName + ' 统一认证…');
    this.setProgress(10);

    const wc: webview.WebviewController | undefined = this.webController;
    if (wc === undefined) {
      hilog.error(DOMAIN, TAG, 'Web controller not attached');
      return;
    }

    EasWebLoginController.applyItpBypass();

    // Android 登录流程不会在 WebView 开始导航后清理 Cookie。ArkWeb 的 Web 组件
    // 可能在 controller attached 前已经开始加载，清理会打断 CAS 的跳转链。

    // 记录系统默认 UA
    try {
      const defaultUa: string = wc.getUserAgent();
      if (!isBlank(defaultUa)) {
        this.mobileUa = defaultUa;
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to get default user agent: %{public}s', String(e));
    }

    if (campus === EasCampus.SHENZHEN) {
      // 对齐 Android: setupWebView 对 SHENZHEN 初始即设置桌面 UA
      try {
        wc.setCustomUserAgent(EasUserAgent.SHENZHEN_DESKTOP);
        this.shenzhenDesktopUaApplied = true;
        hilog.info(DOMAIN, TAG, 'Shenzhen desktop UA applied');
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'Failed to set desktop UA: %{public}s', String(e));
      }
    } else {
      this.setWeihaiGraduateUserAgent(this.cfg.loginUrl);
    }
  }

  stop(): void {
    this.finished = true;
    this.loginGeneration++;
    this.navigationGeneration++;
    this.shenzhenAutoAdvanceGeneration++;
    this.completing = false;
    this.cookiePollingGeneration++;
    this.cookiePollingActive = false;
    this.stopSjjxBridge();
    this.stopGcourseBridge();
    this.navigatingToEelab = false;
    if (this.experimentTimeoutTimer >= 0) {
      clearTimeout(this.experimentTimeoutTimer);
      this.experimentTimeoutTimer = -1;
    }
    if (this.eelabFetchTimer >= 0) {
      clearTimeout(this.eelabFetchTimer);
      this.eelabFetchTimer = -1;
    }
    if (this.eelabTimeoutTimer >= 0) {
      clearTimeout(this.eelabTimeoutTimer);
      this.eelabTimeoutTimer = -1;
    }
    this.phase = EasLoginPhase.IDLE;
  }

  // ------------------------------------------------------------------
  // ArkWeb 生命周期回调（纯事件驱动）
  // ------------------------------------------------------------------

  notifyPageBegin(url: string): void {
    if (this.finished) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'notifyPageBegin: %{public}s', logUrl(url));
    this.lastUrl = url;
    // 实验系统是主教务验证成功后的可选补充，不再要求用户完成第二次认证。
    if ((this.navigatingToSjjx || this.navigatingToEelab) &&
      (isAuthenticationPage(url) || isMfaPage(url) || isIvpnRedirectPage(url, EasCampus.BENBU))) {
      this.finish(this.collectedEasCookies, url, '');
      return;
    }
    // 本部研究生预桥接 gcourse 时允许 VPN 网关中转（ivpn verify/shortcut），仅在被打回 CAS/MFA 时结束预桥接；
    // 一旦进入 gcourse 业务页（非 /to-welcome），无需苦等所有慢速子资源触发 onPageEnd，立即准备采集 Cookie 收尾！
    if (this.navigatingToGcourse) {
      if (isAuthenticationPage(url) || isMfaPage(url)) {
        this.stopGcourseBridge();
        this.finish(this.collectedEasCookies, this.verifiedLandingUrl || url, '');
        return;
      }
      this.advanceGcourseIfReady(url);
      return;
    }
    this.navigationGeneration++;
    this.completing = false;
    this.stopCookiePolling();
    if (this.cfg !== undefined && this.cfg.campus === EasCampus.BENBU) {
      this.benbuVerificationAttempts = 0;
    }
    this.shenzhenAutoAdvanceGeneration++;

    if (isAuthenticationPage(url) || isMfaPage(url) ||
      (this.cfg !== undefined && (isIvpnRedirectPage(url, this.cfg.campus) ||
        isPortalHomePage(url, this.cfg.campus, this.cfg.studentType)))) {
      this.autoOpeningJwts = false;
    }

    if (this.cfg !== undefined && this.cfg.campus === EasCampus.SHENZHEN) {
      if (this.switchShenzhenUserAgentForNavigation(url)) {
        return;
      }
    }
    this.setWeihaiGraduateUserAgent(url);
  }

  async notifyPageEnd(url: string): Promise<void> {
    if (this.finished || this.cfg === undefined) {
      return;
    }
    hilog.info(DOMAIN, TAG, 'notifyPageEnd: %{public}s', logUrl(url));
    this.lastUrl = url;
    const generation: number = this.navigationGeneration;
    const loginGeneration: number = this.loginGeneration;
    const wc: webview.WebviewController | undefined = this.webController;
    if (wc === undefined) {
      return;
    }

    // 1. 本部本科 sjjx 桥接中转处理
    if (this.navigatingToSjjx) {
      this.advanceSjjxIfReady();
      return;
    }

    // 1.5 本部研究生 gcourse 预桥接中转处理
    if (this.navigatingToGcourse) {
      if (isAuthenticationPage(url) || isMfaPage(url)) {
        this.stopGcourseBridge();
        this.finish(this.collectedEasCookies, this.verifiedLandingUrl || url, '');
        return;
      }
      this.advanceGcourseIfReady(url);
      return;
    }

    // 2. 本部本科 EELAB 流程中转处理
    if (this.navigatingToEelab) {
      this.advanceEelabIfReady();
      return;
    }
    if (this.completing) {
      return;
    }

    // Authentication, code delivery and verification stay in the school page.
    // Do not apply desktop EAS helpers or probe old cookies on these forms.
    if (isAuthenticationPage(url) || isMfaPage(url)) {
      if (this.cfg.campus === EasCampus.SHENZHEN && isMfaPage(url)) {
        this.applyMfaViewportFix(wc);
      }
      return;
    }

    // 2. 深圳校区专属推进（forceWeb、过期重认证、视口修正、自动点击）
    if (this.cfg.campus === EasCampus.SHENZHEN) {
      // 2.1 aTrust shortcut forceWeb 模式注入（对齐 Android applyShenzhenForceWebMode）
      if (!this.shenzhenForceWebModeApplied &&
        hostOf(url) === 'trust.hitsz.edu.cn' &&
        pathOf(url).toLowerCase().indexOf('/portal/shortcut.html') >= 0) {
        this.shenzhenForceWebModeApplied = true;
        hilog.info(DOMAIN, TAG, 'Injecting aTrust forceWeb mode...');
        EasWebLoginController.runJs(wc, EasWebLoginController.FORCE_WEB_MODE_SCRIPT).then(() => {
          if (!this.finished && generation === this.navigationGeneration) {
            wc.loadUrl(url);
          }
        }).catch(() => {
          if (!this.finished && generation === this.navigationGeneration) {
            wc.loadUrl(url);
          }
        });
        return;
      }

      // 2.2 会话过期重定向（对齐 Android redirectExpiredShenzhenSession）
      if (!this.shenzhenReauthenticationStarted) {
        const redirectCas: string = reauthenticationUrl(url, EasCampusUrls.SHENZHEN_DIRECT_BASE,
          EasCampusUrls.SHENZHEN_PROXY_BASE);
        if (redirectCas.length > 0) {
          this.shenzhenReauthenticationStarted = true;
          hilog.info(DOMAIN, TAG, 'Redirecting expired Shenzhen session to CAS: %{public}s', logUrl(redirectCas));
          wc.loadUrl(redirectCas);
          return;
        }
      }

      // 2.3 视口尺寸适配（对齐 Android applyWorkarounds）
      if (isTrustPortalPage(url)) {
        this.applyTrustPortalViewportFix(wc);
      } else if (shenzhenTeachingBase(url).length > 0) {
        this.applyShenzhenJwDesktopViewportFix(wc);
        this.scheduleShenzhenAutoAdvance(wc, url);
      }
    }

    // 不在普通 page-end 上仅凭 Cookie 直接收尾。Android 端只在明确成功页
    // 或已经进入目标教务系统后通过轮询收尾，避免 CAS 中间页提前返回。

    // 威海 WebVPN 在校园网内可能把浏览器送回直连教务。仅信任配置中的确切源，
    // 先切换探测域，再从当前线路读取会话，不能把网关凭据带给直连站点。
    if (this.cfg.campus === EasCampus.WEIHAI && this.cfg.studentType === '1') {
      const direct: boolean = url.startsWith(EasCampusUrls.WEIHAI_DIRECT_BASE + '/');
      const vpn: boolean = url.startsWith(EasCampusUrls.WEIHAI_EAS_PREFIX + '/');
      if ((direct || vpn) && direct !== isWeihaiDirect(this.cfg.dataBaseUrl)) {
        this.cfg = easWebLoginConfigFor(EasCampus.WEIHAI, '1', direct);
        hilog.info(DOMAIN, TAG, 'Weihai teaching landing direct=%{public}s', String(direct));
      }
      // loginCAS 既可能短暂停留，也可能直接呈现教务首页。等待跳转稳定后仍需验证真实学期。
      if (direct && /^\/loginCAS(?:[;/]|$)/i.test(pathOf(url))) {
        await new Promise<void>((resolve) => { setTimeout(() => resolve(), 800); });
        if (this.finished || generation !== this.navigationGeneration || loginGeneration !== this.loginGeneration) return;
      }
    }

    // 3. 通用页面判定（门户首页、认证成功、目标系统打开）
    if (isPortalHomePage(url, this.cfg.campus, this.cfg.studentType)) {
      hilog.info(DOMAIN, TAG, 'Portal home detected, auto opening JWTS: %{public}s', logUrl(url));
      this.setPhase(EasLoginPhase.LOADING, this.cfg.studentType === '2' ?
        '正在进入研究生系统…' : '正在进入教务系统…');
      this.autoOpenJwts(wc);
      return;
    }
    if (this.cfg.campus === EasCampus.BENBU && !isBenbuEasPage(url, this.cfg.studentType)) {
      this.stopCookiePolling();
      if (!this.benbuVpnResumed && isConnectedBenbuVpnPage(url)) {
        this.benbuVpnResumed = true;
        this.autoOpeningJwts = false;
        this.autoOpenJwts(wc);
      }
      return;
    }

    const cookies: Map<string, string> = await this.collectCookies(url);
    if (this.finished || generation !== this.navigationGeneration || loginGeneration !== this.loginGeneration) {
      return;
    }
    if (this.cfg.campus === EasCampus.BENBU && this.cfg.studentType === '2') {
      hilog.info(DOMAIN, TAG, 'Benbu grad notifyPageEnd url=%{public}s keys=%{public}s isEas=%{public}s',
        logUrl(url), EasWebLoginController.cookieKeys(cookies), String(isBenbuEasPage(url, '2')));
    }
    if (this.cfg.campus === EasCampus.BENBU && this.cfg.studentType !== '2' &&
      isBenbuEasPage(url, this.cfg.studentType)) {
      if (!isBlank(cookies.get('JSESSIONID'))) {
        this.verifyBenbuCookies(cookies, url);
      } else {
        this.startCookiePolling();
      }
      return;
    }
    if (this.cfg.campus === EasCampus.BENBU && this.cfg.studentType === '2' &&
      isBenbuEasPage(url, '2')) {
      const path: string = pathOf(url);
      const gradReady: boolean = path.indexOf('/xs/index') >= 0 ||
        (path.length > 1 && path.indexOf('login') < 0 && path.indexOf('logout') < 0);
      if (gradReady && (!isBlank(cookies.get('JSESSIONID')) || hasRequiredCookiesFor(cookies, url, this.cfg.campus, '2'))) {
        this.stopCookiePolling();
        this.handleSuccessPage(url, cookies);
        return;
      }
      this.startCookiePolling();
      return;
    }
    if (this.cfg.campus === EasCampus.WEIHAI && this.isWeihaiTeachingPage(url)) {
      this.autoOpeningJwts = false;
      if (this.canVerifyWeihaiSession(url, cookies)) {
        this.handleSuccessPage(url, cookies);
      } else {
        this.startCookiePolling();
      }
      return;
    }
    if (this.cfg.campus === EasCampus.SHENZHEN) {
      if (isShenzhenTeachingPage(url) && pathOf(url) !== '/') {
        this.autoOpeningJwts = false;
        if (acceptsShenzhenCookies(shenzhenTeachingBase(url), cookies)) {
          this.handleSuccessPage(url, cookies);
        } else if (pathOf(url).includes('student_index')) {
          this.startCookiePolling();
        }
      }
      return;
    }
    if (this.cfg.campus !== EasCampus.WEIHAI && isSuccessPageFor(url, cookies, this.cfg.campus, this.cfg.studentType) &&
      hasRequiredCookiesFor(cookies, url, this.cfg.campus, this.cfg.studentType)) {
      hilog.info(DOMAIN, TAG, 'Success page detected: %{public}s', logUrl(url));
      this.stopCookiePolling();
      this.handleSuccessPage(url, cookies);
      return;
    }

    if (this.autoOpeningJwts) {
      const isTargetHost: boolean = hostOf(url).indexOf('jwts') >= 0 ||
        (this.cfg.campus === EasCampus.BENBU && this.cfg.studentType === '2' && hostOf(url).indexOf('yjsgl') >= 0) ||
        (this.cfg.campus === EasCampus.WEIHAI && (url.indexOf('/http/') >= 0 || hostOf(url) === 'webvpn.hitwh.edu.cn'));
      if (isTargetHost) {
        this.autoOpeningJwts = false;
        hilog.info(DOMAIN, TAG, 'Target domain reached via auto-open, starting cookie polling');
        this.startCookiePolling();
      }
    }

    // 针对各校区教务系统页面，开启 Cookie 轮询
    // 注意：不在认证/登录页面上启动轮询
    if ((this.cfg.campus === EasCampus.BENBU && isBenbuEasPage(url, this.cfg.studentType)) ||
      isJwtsPage(url, this.cfg.campus, this.cfg.studentType)) {
      hilog.info(DOMAIN, TAG, 'JWTS login page detected, starting cookie polling');
      this.startCookiePolling();
      return;
    }
  }

  notifyProgress(percent: number): void {
    this.setProgress(percent);
  }

  /** 主教务已验证，正在补取可选的实验/课程系统会话；这时遇到登录页或加载失败只结束补取，不算登录失败。 */
  inOptionalSteps(): boolean {
    return !this.finished && (this.navigatingToSjjx || this.navigatingToEelab || this.navigatingToGcourse);
  }

  /** 是否正处于教务会话校验或可选桥接推进中（用于登录页展示状态条）。 */
  isVerifying(): boolean {
    return !this.finished && (this.phase === EasLoginPhase.SUCCESS_PROBE || this.inOptionalSteps());
  }

  notifyLoadError(message: string, isMainFrame: boolean = false): boolean {
    hilog.warn(DOMAIN, TAG, 'notifyLoadError: %{public}s', message);
    if (!this.finished && isMainFrame && (this.navigatingToSjjx || this.navigatingToEelab || this.navigatingToGcourse)) {
      const targetUrl: string = this.navigatingToGcourse ? (this.verifiedLandingUrl || this.lastUrl) : this.lastUrl;
      this.stopGcourseBridge();
      this.finish(this.collectedEasCookies, targetUrl, '');
      return true;
    }
    return false;
  }

  // ------------------------------------------------------------------
  // 深圳校区 User-Agent 切换（对齐 Android switchShenzhenUserAgentForNavigation）
  // ------------------------------------------------------------------

  private switchShenzhenUserAgentForNavigation(url: string): boolean {
    const wc: webview.WebviewController | undefined = this.webController;
    if (wc === undefined || this.cfg === undefined || this.cfg.campus !== EasCampus.SHENZHEN) {
      return false;
    }
    const host: string = hostOf(url);
    const proxyHost: string = hostOf(EasCampusUrls.SHENZHEN_PROXY_BASE);
    const needsDesktopUserAgent: boolean =
      host === proxyHost || host === hostOf(EasCampusUrls.SHENZHEN_DIRECT_BASE) || host === 'trust.hitsz.edu.cn' ||
      (this.desktopCas && (host === 'ids.hit.edu.cn' || host === 'ids-hit-edu-cn-s.hitsz.edu.cn'));
    const generation: number = this.navigationGeneration;

    if (!needsDesktopUserAgent && this.shenzhenDesktopUaApplied) {
      this.shenzhenDesktopUaApplied = false;
      try {
        wc.setCustomUserAgent(this.mobileUa);
        // ArkWeb 在 onPageBegin 中立即 loadUrl 会取消当前重定向；异步提交与 Android post 一致。
        setTimeout(() => {
          if (!this.finished && generation === this.navigationGeneration && this.webController !== undefined) {
            try {
              this.webController.loadUrl(url);
            } catch (e) {}
          }
        }, 0);
        hilog.info(DOMAIN, TAG, 'Switching Shenzhen navigation back to mobile UA (host=%{public}s)', host);
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'Failed to switch to mobile UA: %{public}s', String(e));
      }
      return true;
    }

    if (needsDesktopUserAgent && !this.shenzhenDesktopUaApplied) {
      this.shenzhenDesktopUaApplied = true;
      try {
        wc.setCustomUserAgent(EasUserAgent.SHENZHEN_DESKTOP);
        setTimeout(() => {
          if (!this.finished && generation === this.navigationGeneration && this.webController !== undefined) {
            try {
              this.webController.loadUrl(url);
            } catch (e) {}
          }
        }, 0);
        hilog.info(DOMAIN, TAG, 'Switching Shenzhen navigation to desktop UA (host=%{public}s)', host);
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'Failed to switch to desktop UA: %{public}s', String(e));
      }
      return true;
    }

    return false;
  }

  private setWeihaiGraduateUserAgent(url: string): void {
    const cfg: EasCampusConfig | undefined = this.cfg;
    const web: webview.WebviewController | undefined = this.webController;
    if (cfg === undefined || web === undefined || cfg.campus !== EasCampus.WEIHAI || cfg.studentType !== '2') return;
    const needsDesktop: boolean = (url === cfg.dataBaseUrl || url.startsWith(cfg.dataBaseUrl + '/')) &&
      !pathOf(url).toLowerCase().includes('/authserver/');
    if (this.weihaiGraduateDesktopUaApplied === needsDesktop) return;
    try {
      web.setCustomUserAgent(needsDesktop ? EasUserAgent.SHENZHEN_DESKTOP : this.mobileUa);
      this.weihaiGraduateDesktopUaApplied = needsDesktop;
    } catch (_) {
      hilog.warn(DOMAIN, TAG, 'Unable to set Weihai graduate web user agent');
    }
  }

  // ------------------------------------------------------------------
  // 深圳校区自动点击脚本（对齐 Android scheduleShenzhenAutoAdvance）
  // ------------------------------------------------------------------

  private scheduleShenzhenAutoAdvance(wc: webview.WebviewController, url: string): void {
    if (this.finished || this.cfg === undefined || this.cfg.campus !== EasCampus.SHENZHEN) {
      return;
    }
    const generation: number = this.shenzhenAutoAdvanceGeneration;
    if (this.shenzhenAutoAdvanceScheduledGeneration === generation) {
      return;
    }
    this.shenzhenAutoAdvanceScheduledGeneration = generation;

    const attempt = (index: number): void => {
      if (this.finished || generation !== this.shenzhenAutoAdvanceGeneration) {
        return;
      }
      const allowUnified: boolean = !this.shenzhenUnifiedLoginClicked;
      const allowRole: boolean = !this.shenzhenRoleSelectionClicked;
      if (!allowUnified && !allowRole) {
        return;
      }

      const script: string = EasWebLoginController.buildShenzhenClickScript(
        this.cfg ? this.cfg.studentType : '1',
        allowUnified,
        allowRole
      );

      EasWebLoginController.runJs(wc, script).then((raw: string) => {
        if (this.finished || generation !== this.shenzhenAutoAdvanceGeneration) {
          return;
        }
        try {
          let parsed: Object = JSON.parse(raw) as Object;
          if (typeof parsed === 'string') {
            // runJavaScript can hand back the script's JSON text still quoted as a string.
            parsed = JSON.parse(parsed as string) as Object;
          }
          const res: Record<string, Object> = parsed as Record<string, Object>;
          if (res['clicked'] === true) {
            const action: string = String(res['action']);
            if (action === 'unified-login') {
              this.shenzhenUnifiedLoginClicked = true;
            } else if (action === 'undergrad-role' || action === 'postgrad-role') {
              this.shenzhenRoleSelectionClicked = true;
            }
            hilog.info(DOMAIN, TAG, 'Shenzhen auto advance clicked: %{public}s', action);
            return;
          }
        } catch (e) {}

        if (index < 12) {
          setTimeout(() => {
            attempt(index + 1);
          }, 300);
        }
      }).catch(() => {
        if (index < 12) {
          setTimeout(() => {
            attempt(index + 1);
          }, 300);
        }
      });
    };

    attempt(0);
  }

  // ------------------------------------------------------------------
  // 页面视口修正脚本（对齐 Android applyWorkarounds）
  // ------------------------------------------------------------------

  private applyTrustPortalViewportFix(wc: webview.WebviewController): void {
    const script: string = `
      (function() {
        var height = Math.round(window.innerHeight || (document.documentElement && document.documentElement.clientHeight) || 0);
        if (height <= 0) return JSON.stringify({ok:false});
        var style = document.getElementById('hita-trust-viewport-fix');
        if (!style) {
          style = document.createElement('style');
          style.id = 'hita-trust-viewport-fix';
          (document.head || document.documentElement).appendChild(style);
        }
        style.textContent =
          'html,body,#app{height:' + height + 'px!important;min-height:' + height + 'px!important;}' +
          '.h-screen,.login{height:' + height + 'px!important;min-height:' + height + 'px!important;}' +
          '.login{width:100%!important;min-width:0!important;overflow-x:hidden!important;}' +
          '.login-head,.login-body{width:100%!important;}' +
          '.login-head__content{width:auto!important;}' +
          '.login-content{left:0!important;right:0!important;width:100%!important;margin-left:0!important;margin-right:0!important;justify-content:center!important;}' +
          '.login-notice{display:none!important;}' +
          '.login-panel{box-sizing:border-box!important;max-width:calc(100vw - 24px)!important;}';
        return JSON.stringify({ok:true, height:height});
      })();
    `;
    EasWebLoginController.runJs(wc, script).catch(() => {});
  }

  private applyShenzhenJwDesktopViewportFix(wc: webview.WebviewController): void {
    const script: string = `
      (function() {
        var desktopWidth = 1200;
        var deviceWidth = Math.round(
          (window.screen && (window.screen.availWidth || window.screen.width)) ||
          (window.visualViewport && window.visualViewport.width) ||
          window.innerWidth || desktopWidth
        );
        var initialScale = Math.min(1, Math.max(0.2, deviceWidth / desktopWidth));
        var content = 'width=' + desktopWidth + ', initial-scale=' + initialScale.toFixed(4) + ', minimum-scale=0.2, maximum-scale=3.0, user-scalable=yes';
        var viewport = document.querySelector('meta[name=viewport]');
        if (!viewport) {
          viewport = document.createElement('meta');
          viewport.name = 'viewport';
          (document.head || document.documentElement).appendChild(viewport);
        }
        if (viewport.content !== content) viewport.content = content;
        var height = Math.round(window.innerHeight || (document.documentElement && document.documentElement.clientHeight) || 0);
        if (height > 0) {
          var style = document.getElementById('hita-shenzhen-jw-viewport-fix');
          if (!style) {
            style = document.createElement('style');
            style.id = 'hita-shenzhen-jw-viewport-fix';
            (document.head || document.documentElement).appendChild(style);
          }
          style.textContent = 'html,body,#app,.towlg_body,.towlg_submain{height:' + height + 'px!important;min-height:' + height + 'px!important;}';
        }
        return JSON.stringify({ok:true});
      })();
    `;
    EasWebLoginController.runJs(wc, script).catch(() => {});
  }

  private applyMfaViewportFix(wc: webview.WebviewController): void {
    const script: string = `
      (function() {
        var height = Math.round(window.innerHeight || (document.documentElement && document.documentElement.clientHeight) || 0);
        if (height <= 0) return JSON.stringify({ok:false});
        var style = document.getElementById('hita-mfa-viewport-fix');
        if (!style) {
          style = document.createElement('style');
          style.id = 'hita-mfa-viewport-fix';
          (document.head || document.documentElement).appendChild(style);
        }
        var centerHeight = Math.max(0, height - 44);
        var whiteBoxHeight = Math.max(0, height - 112);
        style.textContent =
          'html,body{min-height:' + height + 'px!important;}' +
          '.mobile-page-center-box{height:' + centerHeight + 'px!important;}' +
          '.mobile-page-content-box{max-height:' + centerHeight + 'px!important;}' +
          '.mobile-page-white-box{min-height:' + whiteBoxHeight + 'px!important;}';
        return JSON.stringify({ok:true, height:height});
      })();
    `;
    EasWebLoginController.runJs(wc, script).catch(() => {});
  }

  // ------------------------------------------------------------------
  // 成功判定与 Cookie 轮询收尾（对齐 Android handleSuccessPage / checkCookiesAndFinish）
  // ------------------------------------------------------------------

  private autoOpenJwts(wc: webview.WebviewController): void {
    if (this.autoOpeningJwts || this.cfg === undefined) {
      return;
    }
    if (++this.portalOpenAttempts > 3) {
      this.setPhase(EasLoginPhase.ERROR, '认证跳转未完成');
      this.setError('认证反复返回登录入口，请重置网页登录后重试');
      return;
    }
    this.autoOpeningJwts = true;
    hilog.info(DOMAIN, TAG, 'autoOpenJwts: loading %{public}s', this.cfg.jwtsUrl);
    this.setWeihaiGraduateUserAgent(this.cfg.jwtsUrl);
    try {
      wc.loadUrl(this.cfg.jwtsUrl);
    } catch (_) {
      this.autoOpeningJwts = false;
      this.setPhase(EasLoginPhase.ERROR, '无法打开教务页面');
      this.setError('无法打开教务页面，请刷新重试');
    }
  }

  private startCookiePolling(): void {
    if (this.cookiePollingActive) {
      return;
    }
    this.cookiePollingActive = true;
    const generation: number = ++this.cookiePollingGeneration;
    this.cookieRetryCount = 0;
    setTimeout(() => {
      this.checkCookiesAndFinish(generation);
    }, COOKIE_RETRY_DELAY_MS);
  }

  private stopCookiePolling(): void {
    this.cookiePollingActive = false;
    this.cookiePollingGeneration++;
  }

  private async checkCookiesAndFinish(generation: number): Promise<void> {
    if (this.finished || generation !== this.cookiePollingGeneration || this.cfg === undefined) {
      return;
    }
    const url: string = this.lastUrl;
    const navigation: number = this.navigationGeneration;
    const cookies: Map<string, string> = await this.collectCookies(url);
    if (this.finished || generation !== this.cookiePollingGeneration ||
      navigation !== this.navigationGeneration) {
      return;
    }
    if (this.cookieRetryCount === 0 || this.cookieRetryCount % 5 === 0) {
      hilog.info(DOMAIN, TAG, 'Cookie probe retry=%{public}d keys=%{public}s vpn=%{public}s jsession=%{public}s url=%{public}s',
        this.cookieRetryCount, EasWebLoginController.cookieKeys(cookies),
        String(hasWeihaiVpnTicket(cookies)), String(!isBlank(cookies.get('JSESSIONID'))), logUrl(url));
    }

    if (this.canVerifyWeihaiSession(url, cookies)) {
      this.handleSuccessPage(url, cookies);
      return;
    }
    if (this.cfg.campus === EasCampus.BENBU && this.cfg.studentType !== '2' &&
      isBenbuEasPage(url, this.cfg.studentType) && !isBlank(cookies.get('JSESSIONID'))) {
      this.verifyBenbuCookies(cookies, url);
      return;
    }

    if (this.cfg.campus === EasCampus.BENBU && this.cfg.studentType === '2' &&
      isBenbuEasPage(url, '2')) {
      const path: string = pathOf(url);
      const gradReady: boolean = path.indexOf('/xs/index') >= 0 ||
        (path.length > 1 && path.indexOf('login') < 0 && path.indexOf('logout') < 0);
      if (gradReady && (!isBlank(cookies.get('JSESSIONID')) || hasRequiredCookiesFor(cookies, url, this.cfg.campus, '2'))) {
        this.handleSuccessPage(url, cookies);
        return;
      }
    } else if (this.cfg.campus === EasCampus.SHENZHEN) {
      if (acceptsShenzhenCookies(shenzhenTeachingBase(url), cookies) && isShenzhenTeachingPage(url)) {
        this.handleSuccessPage(url, cookies);
        return;
      }
    } else if (this.cfg.campus !== EasCampus.WEIHAI && hasRequiredCookiesFor(cookies, url, this.cfg.campus, this.cfg.studentType) &&
      isSuccessPageFor(url, cookies, this.cfg.campus, this.cfg.studentType)) {
      hilog.info(DOMAIN, TAG, 'Required cookies acquired during polling!');
      this.handleSuccessPage(url, cookies);
      return;
    }


    this.cookieRetryCount++;
    if (this.cookieRetryCount >= COOKIE_RETRY_COUNT_MAX) {
      this.cookiePollingActive = false;
      hilog.warn(DOMAIN, TAG, 'Cookie polling reached retry limit');
      this.setPhase(EasLoginPhase.ERROR, '登录验证超时');
      this.setError('登录验证超时，请确认教务页面已完成登录后重试');
      return;
    }

    setTimeout(() => {
      this.checkCookiesAndFinish(generation);
    }, COOKIE_RETRY_DELAY_MS);
  }

  private handleSuccessPage(url: string, cookies: Map<string, string>): void {
    if (this.finished || this.completing || this.cfg === undefined) {
      return;
    }
    this.completing = true;
    this.stopCookiePolling();

    if (this.cfg.campus === EasCampus.SHENZHEN) {
      this.setPhase(EasLoginPhase.SUCCESS_PROBE, '正在验证深圳教务会话…');
      this.verifyShenzhenCookies(cookies, url, this.loginGeneration, this.navigationGeneration);
      return;
    }

    if (this.cfg.campus === EasCampus.BENBU && this.cfg.studentType !== '2') {
      // 本部本科：先经 jwts 桥接取得 sjjx 实验教学会话，再走 EELAB token
      this.setPhase(EasLoginPhase.SUCCESS_PROBE, '登录成功，正在获取实验教学会话…');
      // 全流程共用时限，跳转、Cookie 读取和 Token 请求均不得延长主登录等待。
      const generation: number = this.loginGeneration;
      this.experimentTimeoutTimer = setTimeout(() => {
        this.experimentTimeoutTimer = -1;
        if (!this.finished && generation === this.loginGeneration) {
          this.finish(this.collectedEasCookies, this.lastUrl, '');
        }
      }, EXPERIMENT_TOTAL_TIMEOUT_MS);
      this.enterSjjxBridgeFlow(cookies);
      return;
    }

    if (this.cfg.campus === EasCampus.WEIHAI) {
      this.setPhase(EasLoginPhase.SUCCESS_PROBE, '登录成功，正在同步威海教务会话…');
      this.weihaiExchangeAttempts++;
      if (this.cfg.studentType !== '2' && !isWeihaiDirect(this.cfg.dataBaseUrl)) {
        this.fetchWeihaiVpnCookies(cookies, url);
      } else {
        this.verifyWeihaiCookies(cookies, url, this.loginGeneration, this.navigationGeneration);
      }
      return;
    }

    this.setPhase(EasLoginPhase.SUCCESS_PROBE, '正在验证本部研究生教务会话…');
    this.verifyBenbuGraduateCookies(cookies, url, this.loginGeneration, this.navigationGeneration);
  }

  private async verifyBenbuGraduateCookies(cookies: Map<string, string>, url: string,
    generation: number, navigation: number): Promise<void> {
    const attempt: number = ++this.benbuVerificationAttempts;
    let timer: number = -1;
    let response: EasApiResponse = new EasApiResponse();
    try {
      const timeout: Promise<EasApiResponse> = new Promise<EasApiResponse>((resolve) => {
        timer = setTimeout(() => resolve(new EasApiResponse()), 10000);
      });
      response = await Promise.race([
        BenbuGraduateData.verifyLogin(cookies, 10000),
        timeout
      ]);
    } catch (_) {
      // A failed verification must leave the login page recoverable.
    } finally {
      if (timer >= 0) clearTimeout(timer);
    }
    if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) return;
    const studentId: string = BenbuGraduateData.studentId(response);
    hilog.info(DOMAIN, TAG, 'Benbu graduate verification attempt=%{public}d status=%{public}d valid=%{public}s',
      attempt, response.statusCode, String(studentId.length > 0));
    if (studentId.length > 0) {
      this.session.stuId = studentId;
      this.session.username = studentId;
      const studentName: string = BenbuGraduateData.studentName(response);
      if (studentName.length > 0) this.session.name = studentName;
      this.setError('');
      // 紧接在同一个已登录的 ArkWeb 中预桥接 gcourse，完成深信服 VPN 主机级握手并保存双会话 Cookie
      this.enterGcourseBridgeFlow(cookies, url);
      return;
    }
    this.completing = false;
    if (attempt < 3) {
      this.startCookiePolling();
      return;
    }
    this.setPhase(EasLoginPhase.ERROR, '本部研究生教务会话验证未完成');
    this.setError('本部研究生教务会话尚未就绪，请确认网页已进入教务后刷新重试');
  }

  private async verifyShenzhenCookies(cookies: Map<string, string>, url: string,
    generation: number, navigation: number): Promise<void> {
    const profile = await verifyShenzhenWebSession(shenzhenTeachingBase(url), cookies);
    if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) return;
    if (profile) {
      this.session.stuId = profile.account;
      this.session.name = profile.name;
      this.finish(cookies, url, '');
      return;
    }
    this.completing = false;
    this.setPhase(EasLoginPhase.ERROR, '深圳教务会话验证未完成');
    this.setError('深圳教务会话尚未就绪。请完成网页中的认证步骤，然后刷新重试');
  }

  /** 本科课表校验通过后，使用同一路由补全账号。资料页不可用不能阻断教务登录。 */
  private async readUndergraduateProfile(base: string, headers: Map<string, string>): Promise<void> {
    const session = this.session;
    const generation = this.loginGeneration;
    const navigation = this.navigationGeneration;
    let timer: number = -1;
    try {
      const timeout = new Promise<EasApiResponse>((resolve) => {
        timer = setTimeout(() => resolve(new EasApiResponse()), 2500);
      });
      const response = await Promise.race([
        EasApiClient.doHttp(base + '/xswhxx/queryXswhxx', EasHttpMethod.GET, headers, '', 2500, false, false),
        timeout
      ]);
      if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration ||
        response.statusCode !== 200) return;
      const profile = EasLegacyTimetableParser.studentProfile(response.body);
      if (!profile || (session.stuId && session.stuId !== profile.studentId)) return;
      if (profile.studentId) session.stuId = profile.studentId;
      if (profile.name) session.name = profile.name;
    } catch (_) {
      // 姓名仅供展示，不记录个人信息页内容。
    } finally {
      if (timer >= 0) clearTimeout(timer);
    }
  }

  private async verifyBenbuCookies(cookies: Map<string, string>, url: string): Promise<void> {
    if (this.finished || this.completing || this.benbuVerificationAttempts >= 3) {
      return;
    }
    this.completing = true;
    this.stopCookiePolling();
    const generation: number = this.loginGeneration;
    const navigation: number = this.navigationGeneration;
    const attempt: number = ++this.benbuVerificationAttempts;
    this.setPhase(EasLoginPhase.SUCCESS_PROBE, '正在验证本部教务会话…');
    const headers: Map<string, string> = new Map<string, string>();
    headers.set('Cookie', EasSession.buildCookieHeader(cookies));
    headers.set('User-Agent', 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15');
    headers.set('Accept', 'text/html,application/xhtml+xml,*/*');
    let timer: number = -1;
    let response: EasApiResponse = new EasApiResponse();
    try {
      const timeout: Promise<EasApiResponse> = new Promise<EasApiResponse>((resolve) => {
        timer = setTimeout(() => resolve(new EasApiResponse()), 10000);
      });
      response = await Promise.race([
        EasApiClient.doHttp(EasCampusUrls.JWTS_BASE + '/kbcx/queryGrkb',
          EasHttpMethod.GET, headers, '', 10000),
        timeout
      ]);
    } catch (e) {
      // A failed verification must leave the login page recoverable.
    } finally {
      if (timer >= 0) {
        clearTimeout(timer);
      }
    }
    if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) {
      return;
    }
    const loginForm: boolean = /<input\b[^>]*\btype\s*=\s*["']?password\b/i.test(response.body);
    const terms: number = response.statusCode === 200 && !loginForm ?
      EasLegacyTimetableParser.parseTerms(response.body).length : 0;
    hilog.info(DOMAIN, TAG, 'Benbu EAS verification attempt=%{public}d status=%{public}d terms=%{public}d jsession=%{public}s hit=%{public}s',
      attempt, response.statusCode, terms, String(!isBlank(cookies.get('JSESSIONID'))),
      String(!isBlank(cookies.get('HIT'))));
    if (terms > 0) {
      await this.readUndergraduateProfile(EasCampusUrls.JWTS_BASE, headers);
      if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) return;
    }
    this.completing = false;
    if (terms > 0) {
      this.setError('');
      this.handleSuccessPage(url, cookies);
    } else if (attempt < 3) {
      this.startCookiePolling();
    } else {
      this.setPhase(EasLoginPhase.ERROR, '本部教务会话验证未完成');
      this.setError('本部教务会话尚未就绪，请确认已进入教务后刷新；仍失败可重置登录');
    }
  }

  private isWeihaiTeachingPage(url: string): boolean {
    if (this.cfg === undefined || this.cfg.campus !== EasCampus.WEIHAI ||
      !(url === this.cfg.dataBaseUrl || url.startsWith(this.cfg.dataBaseUrl + '/')) ||
      isAuthenticationPage(url) || isMfaPage(url)) {
      return false;
    }
    const path: string = pathOf(url).toLowerCase().replace(/\/+$/, '');
    if (this.cfg.studentType === '2') {
      if (isWeihaiDirect(this.cfg.dataBaseUrl)) {
        return path.length > 0 && !/login|logout|\/cas|authserver|\/authentication\/require/.test(path);
      }
      return path.endsWith('/authentication/main') || path.endsWith('/student_index');
    }
    return !isWeihaiDirect(this.cfg.dataBaseUrl) || !/\/(?:login|reauth|logout)(?:[\/;]|$)/i.test(path);
  }

  private canVerifyWeihaiSession(url: string, cookies: Map<string, string>): boolean {
    return this.isWeihaiTeachingPage(url) && this.cfg !== undefined &&
      (isWeihaiDirect(this.cfg.dataBaseUrl) ? !isBlank(cookies.get('JSESSIONID')) : hasWeihaiVpnTicket(cookies));
  }

  private fetchWeihaiVpnCookies(cookies: Map<string, string>, url: string): void {
    const generation: number = this.loginGeneration;
    const navigation: number = this.navigationGeneration;
    const cookieHeader: string = EasSession.buildCookieHeader(cookies);
    hilog.info(DOMAIN, TAG, 'Starting Weihai VPN cookie exchange header=%{public}s',
      EasWebLoginController.cookieKeys(cookies));
    const easHost: string = 'jwts.hitwh.edu.cn';
    const easPath: string = '/loginCAS';
    const apiUrl: string = `https://webvpn.hitwh.edu.cn/wengine-vpn/cookie?method=get&host=${easHost}&scheme=http&path=${easPath}&vpn_timestamp=${Date.now()}`;

    const req: http.HttpRequest = http.createHttp();
    const reqOptions: http.HttpRequestOptions = {
      method: http.RequestMethod.GET,
      header: {
        'Cookie': cookieHeader,
        'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15',
        'Accept': '*/*'
      },
      readTimeout: 10000,
      connectTimeout: 10000,
      expectDataType: http.HttpDataType.STRING
    };

    req.request(apiUrl, reqOptions).then(async (resp: http.HttpResponse) => {
      if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) {
        return;
      }
      try {
        if (resp.responseCode === 200) {
          let raw: string = resp.result === undefined ? '' : String(resp.result);
          if (raw.trim().startsWith('"')) {
            const decoded: Object = JSON.parse(raw) as Object;
            if (typeof decoded === 'string') {
              raw = decoded;
            }
          }
          hilog.info(DOMAIN, TAG, 'Weihai VPN cookie API response length=%{public}d keys=%{public}s',
            raw.length, EasWebLoginController.cookieKeys(parseCookiesHeader(raw)));
          const parts: string[] = raw.split(';');
          for (let i = 0; i < parts.length; i++) {
            const seg: string = parts[i].trim();
            const eq: number = seg.indexOf('=');
            if (eq > 0) {
              const k: string = seg.substring(0, eq).trim();
              const v: string = seg.substring(eq + 1).trim();
              if (k.length > 0 && v.length > 0) {
                if (k === 'JSESSIONID' || k === 'HIT' || k === 'TWFID') {
                  cookies.set(k, v);
                }
              }
            }
          }
        }
      } catch (e) {
        hilog.warn(DOMAIN, TAG, 'Failed to parse Weihai VPN cookie response: %{public}s', String(e));
      }
      // The cookie endpoint is not consistent across WebVPN versions.  If it
      // did not return the inner EAS session, read the browser cookie jar from
      // the concrete timetable URL before finishing the login flow.
      await this.verifyWeihaiCookies(cookies, url, generation, navigation);
    }).catch(async (err: Object) => {
      if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) {
        return;
      }
      hilog.warn(DOMAIN, TAG, 'Weihai VPN cookie API request failed: %{public}s', JSON.stringify(err));
      await this.verifyWeihaiCookies(cookies, url, generation, navigation);
    }).finally(() => {
      req.destroy();
    });
  }

  private async verifyWeihaiCookies(cookies: Map<string, string>, url: string,
    generation: number, navigation: number): Promise<void> {
    const cfg: EasCampusConfig | undefined = this.cfg;
    if (cfg === undefined) return;
    const graduate: boolean = cfg.studentType === '2';
    const direct: boolean = isWeihaiDirect(cfg.dataBaseUrl);
    if (!graduate && !direct) await this.mergeWeihaiBrowserCookies(cookies);
    if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) {
      return;
    }
    // A VPN ticket alone, or an old inner cookie, cannot establish an EAS session.
    const header: Map<string, string> = new Map<string, string>();
    header.set('Cookie', EasSession.buildCookieHeader(cookies));
    header.set('User-Agent', graduate ? EasUserAgent.SHENZHEN_DESKTOP :
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15');
    header.set('Accept', graduate ? 'application/json, */*' : 'text/html,application/xhtml+xml,*/*');
    let path: string = '/kbcx/queryGrkb';
    if (graduate) {
      path = '/user/me' + (direct ? '' : '?vpn-12-o2-yjsgl.hitwh.edu.cn');
      header.set('Referer', cfg.dataBaseUrl + '/authentication/main');
      header.set('RoleCode', '02');
      header.set('X-Requested-With', 'XMLHttpRequest');
      header.set('Content-Type', 'application/x-www-form-urlencoded; charset=UTF-8');
    }
    const response = await EasApiClient.doHttp(cfg.dataBaseUrl + path,
      graduate ? EasHttpMethod.POST : EasHttpMethod.GET, header, '', 10000, false, !graduate && !direct);
    if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) {
      return;
    }
    const verified: boolean = response.statusCode === 200 && (graduate ?
      this.readWeihaiGraduateIdentity(response.body) :
      EasLegacyTimetableParser.parseTermsBySelect(response.body, 'xnxq').length > 0);
    hilog.info(DOMAIN, TAG, 'Weihai EAS verification attempt=%{public}d status=%{public}d studentType=%{public}s verified=%{public}s',
      this.weihaiExchangeAttempts, response.statusCode, cfg.studentType, String(verified));
    if (verified) {
      if (!graduate) {
        await this.readUndergraduateProfile(cfg.dataBaseUrl, header);
        if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) return;
      }
      this.finish(cookies, url, '');
      return;
    }
    this.completing = false;
    if (this.weihaiExchangeAttempts < 3 && response.statusCode !== 401 && response.statusCode !== 403) {
      setTimeout(async () => {
        if (this.finished || generation !== this.loginGeneration || navigation !== this.navigationGeneration) {
          return;
        }
        const latest: Map<string, string> = await this.collectCookies(url);
        if (!this.finished && generation === this.loginGeneration && navigation === this.navigationGeneration &&
          this.canVerifyWeihaiSession(url, latest)) {
          this.handleSuccessPage(url, latest);
        }
      }, 1000);
      return;
    }
    this.setPhase(EasLoginPhase.ERROR, '威海教务会话验证未完成');
    this.setError(direct ? '威海教务会话尚未就绪，请刷新或重新登录' :
      '已连接威海网关，但教务会话尚未就绪，请刷新或重置网页登录后重试');
  }

  private readWeihaiGraduateIdentity(body: string): boolean {
    try {
      const user = JSON.parse(body) as Record<string, Object>;
      const roles = user['rolecode'] as string[];
      const id: string = String(user['yhdm'] ?? '').trim() || String(user['username'] ?? '').trim();
      if (id.length === 0 || String(user['pylx']) !== '2' || String(user['sfxs']) !== '1' ||
        !Array.isArray(roles) || roles.indexOf('02') < 0) return false;
      this.session.stuId = id;
      this.session.name = String(user['xm'] ?? '').trim();
      return true;
    } catch (_) {
      return false;
    }
  }

  private async mergeWeihaiBrowserCookies(cookies: Map<string, string>): Promise<void> {
    const urls: string[] = [
      EasCampusUrls.WEIHAI_EAS_PREFIX + '/kbcx/queryGrkb',
      EasCampusUrls.WEIHAI_EAS_PREFIX + '/reAuth'
    ];
    for (let i = 0; i < urls.length; i++) {
      EasWebLoginController.mergePutIfAbsent(cookies,
        parseCookiesHeader(await EasWebLoginController.tryFetchCookieWithPartitioned(urls[i])));
    }
    hilog.info(DOMAIN, TAG, 'Weihai browser cookie merge keys=%{public}s',
      EasWebLoginController.cookieKeys(cookies));
  }

  private async collectCookies(url: string): Promise<Map<string, string>> {
    const out: Map<string, string> = new Map<string, string>();
    if (this.cfg === undefined) {
      return out;
    }
    if (this.cfg.campus === EasCampus.SHENZHEN) {
      const base: string = shenzhenTeachingBase(url);
      if (base.length === 0) return out;
      // Read the cookies ArkWeb would actually send to the two business endpoints.
      const probes: string[] = [base + '/user/me', base + '/component/querydangqianxnxq'];
      const headers: string[] = await Promise.all(probes.map((probe: string): Promise<string> =>
        EasWebLoginController.tryFetchCookieWithPartitioned(probe)));
      const termCookies: Map<string, string> = parseCookiesHeader(headers[1]);
      parseCookiesHeader(headers[0]).forEach((value: string, key: string) => {
        if (termCookies.get(key) === value) out.set(key, value);
      });
      return out;
    }
    const benbu = this.cfg.campus === EasCampus.BENBU;
    const urls: string[] = [];
    if (benbu) {
      if (!isBenbuEasPage(url, this.cfg.studentType)) return out;
      // 优先使用教务业务路径的 Cookie，门户只补充网关字段，不提供教务会话号。
      urls.push(this.cfg.studentType === '2' ? EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.PROFILE_PATH :
        EasCampusUrls.JWTS_BASE + '/kbcx/queryGrkb');
      if (url !== urls[0]) urls.push(url);
    } else if (url.startsWith('http') && this.isWeihaiTeachingPage(url)) {
      urls.push(url);
    }
    for (let i: number = 0; i < this.cfg.cookieProbeUrls.length; i++) {
      if (urls.indexOf(this.cfg.cookieProbeUrls[i]) < 0) {
        urls.push(this.cfg.cookieProbeUrls[i]);
      }
    }
    const headers: string[] = await Promise.all(urls.map((probe: string): Promise<string> =>
      EasWebLoginController.tryFetchCookieWithPartitioned(probe)));
    for (let i = 0; i < urls.length; i++) {
      const values = parseCookiesHeader(headers[i]);
      if (benbu && urls[i].startsWith(EasCampusUrls.BENBU_BASE + '/')) values.delete('JSESSIONID');
      EasWebLoginController.mergePutIfAbsent(out, values);
    }
    if (!out.has('JSESSIONID') && (this.cfg.campus !== EasCampus.WEIHAI || this.isWeihaiTeachingPage(url))) {
      const fromUrl: string = EasWebLoginController.extractJsessionid(url);
      if (fromUrl.length > 0) {
        out.set('JSESSIONID', fromUrl);
      }
    }
    return out;
  }

  private finish(cookies: Map<string, string>, url: string, eelabToken: string): void {
    if (this.finished || this.cfg === undefined) {
      return;
    }
    this.finished = true;
    this.stop();
    const s: EasSession = this.session;
    s.webCookies = cookies;
    if (this.cfg.campus === EasCampus.WEIHAI) {
      s.webBaseUrl = this.cfg.dataBaseUrl;
    } else if (this.cfg.campus === EasCampus.SHENZHEN) {
      s.webBaseUrl = shenzhenTeachingBase(url);
    }
    if (eelabToken.length > 0) {
      s.electronicExpToken = eelabToken;
    }
    if (this.pendingSjjxCookies.size > 0) {
      s.sjjxCookies = this.pendingSjjxCookies;
    }
    if (this.pendingGcourseCookies.size > 0) {
      s.gcourseCookies = this.pendingGcourseCookies;
    }
    this.setPhase(EasLoginPhase.DONE, '登录成功');
    this.setProgress(100);
    this.onFinished(s);
  }

  // ------------------------------------------------------------------
  // 本部本科 sjjx（实验教学）桥接：jwts /loginsysj/loginSygl → sjjx 会话
  // ------------------------------------------------------------------

  private stopSjjxBridge(): void {
    this.navigatingToSjjx = false;
    this.sjjxFetching = false;
    if (this.sjjxFetchTimer >= 0) {
      clearTimeout(this.sjjxFetchTimer);
      this.sjjxFetchTimer = -1;
    }
    if (this.sjjxTimeoutTimer >= 0) {
      clearTimeout(this.sjjxTimeoutTimer);
      this.sjjxTimeoutTimer = -1;
    }
  }

  private enterSjjxBridgeFlow(cookies: Map<string, string>): void {
    this.collectedEasCookies = cookies;
    const wc: webview.WebviewController | undefined = this.webController;
    if (wc === undefined || this.navigatingToSjjx) {
      this.enterEelabTokenFlow(cookies);
      return;
    }
    this.navigatingToSjjx = true;
    this.collectedEasCookies = cookies;
    this.sjjxTimeoutTimer = setTimeout(() => {
      this.sjjxTimeoutTimer = -1;
      if (this.navigatingToSjjx && !this.finished) {
        this.stopSjjxBridge();
        hilog.warn(DOMAIN, TAG, 'sjjx bridge timeout; continuing without experiment session');
        this.enterEelabTokenFlow(this.collectedEasCookies);
      }
    }, SJJX_NAV_TIMEOUT_MS);
    try {
      wc.loadUrl(EasCampusUrls.JWTS_BASE + '/loginsysj/loginSygl');
      hilog.info(DOMAIN, TAG, 'sjjx bridge navigation started');
    } catch (e) {
      this.stopSjjxBridge();
      this.enterEelabTokenFlow(cookies);
    }
  }

  private async advanceSjjxIfReady(): Promise<void> {
    if (!this.lastUrl.startsWith(EasCampusUrls.SJJX_BASE + '/')) {
      return;
    }
    if (this.sjjxFetching || this.sjjxFetchTimer >= 0) {
      return;
    }
    this.sjjxFetchTimer = setTimeout(() => {
      this.sjjxFetchTimer = -1;
      if (!this.finished && this.navigatingToSjjx && this.lastUrl.startsWith(EasCampusUrls.SJJX_BASE + '/')) {
        this.fetchSjjxCookies();
      }
    }, 1000);
  }

  private async fetchSjjxCookies(): Promise<void> {
    if (this.finished || !this.navigatingToSjjx || this.sjjxFetching) {
      return;
    }
    const generation: number = this.loginGeneration;
    this.sjjxFetching = true;
    try {
      const raw: string = await EasWebLoginController.tryFetchCookie(EasCampusUrls.SJJX_BASE);
      if (this.finished || !this.navigatingToSjjx || generation !== this.loginGeneration) {
        return;
      }
      const cookies: Map<string, string> = parseCookiesHeader(raw);
      hilog.info(DOMAIN, TAG, 'sjjx cookie probe keys=%{public}s', EasWebLoginController.cookieKeys(cookies));
      if (EasSession.isNotBlank(EasSession.cookieValue(cookies, 'JSESSIONID'))) {
        this.pendingSjjxCookies = cookies;
        hilog.info(DOMAIN, TAG, 'sjjx session captured');
      } else {
        hilog.warn(DOMAIN, TAG, 'sjjx session missing JSESSIONID');
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'sjjx cookie probe failed');
    }
    if (this.finished || !this.navigatingToSjjx || generation !== this.loginGeneration) {
      return;
    }
    this.stopSjjxBridge();
    this.enterEelabTokenFlow(this.collectedEasCookies);
  }

  // ------------------------------------------------------------------
  // 本部研究生 gcourse（课程与成绩系统）预桥接：yjsgl /yjsgl/outInterface/grkb → gcourse 会话
  // ------------------------------------------------------------------

  private stopGcourseBridge(): void {
    this.navigatingToGcourse = false;
    this.gcourseFetching = false;
    if (this.gcourseFetchTimer >= 0) {
      clearTimeout(this.gcourseFetchTimer);
      this.gcourseFetchTimer = -1;
    }
    if (this.gcoursePollTimer >= 0) {
      clearTimeout(this.gcoursePollTimer);
      this.gcoursePollTimer = -1;
    }
    if (this.gcourseTimeoutTimer >= 0) {
      clearTimeout(this.gcourseTimeoutTimer);
      this.gcourseTimeoutTimer = -1;
    }
  }

  private enterGcourseBridgeFlow(cookies: Map<string, string>, landingUrl: string): void {
    this.collectedEasCookies = cookies;
    this.verifiedLandingUrl = landingUrl;
    const wc: webview.WebviewController | undefined = this.webController;
    if (wc === undefined || this.navigatingToGcourse) {
      this.finish(cookies, landingUrl, '');
      return;
    }
    this.navigatingToGcourse = true;
    this.setPhase(EasLoginPhase.SUCCESS_PROBE, '登录成功，正在同步研究生课程系统…');
    const generation: number = this.loginGeneration;
    this.gcourseTimeoutTimer = setTimeout(() => {
      this.gcourseTimeoutTimer = -1;
      if (this.navigatingToGcourse && !this.finished && generation === this.loginGeneration) {
        this.stopGcourseBridge();
        hilog.warn(DOMAIN, TAG, 'gcourse bridge timeout; finishing with verified yjsgl session');
        this.finish(this.collectedEasCookies, this.verifiedLandingUrl, '');
      }
    }, GCOURSE_NAV_TIMEOUT_MS);
    this.scheduleGcourseUrlPoll(generation);
    try {
      wc.loadUrl(EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.TIMETABLE_ENTRY);
      hilog.info(DOMAIN, TAG, 'gcourse bridge navigation started');
    } catch (e) {
      this.stopGcourseBridge();
      this.finish(cookies, landingUrl, '');
    }
  }

  private scheduleGcourseUrlPoll(generation: number): void {
    if (this.finished || !this.navigatingToGcourse || generation !== this.loginGeneration) {
      return;
    }
    if (this.gcoursePollTimer >= 0) {
      clearTimeout(this.gcoursePollTimer);
    }
    this.gcoursePollTimer = setTimeout(() => {
      this.gcoursePollTimer = -1;
      if (this.finished || !this.navigatingToGcourse || generation !== this.loginGeneration) {
        return;
      }
      let liveUrl: string = '';
      try {
        liveUrl = this.webController?.getUrl() ?? '';
      } catch (_) {
      }
      if (liveUrl.length > 0) {
        if (isAuthenticationPage(liveUrl) || isMfaPage(liveUrl)) {
          this.stopGcourseBridge();
          this.finish(this.collectedEasCookies, this.verifiedLandingUrl, '');
          return;
        }
        this.advanceGcourseIfReady(liveUrl);
      }
      if (!this.finished && this.navigatingToGcourse && generation === this.loginGeneration) {
        this.scheduleGcourseUrlPoll(generation);
      }
    }, GCOURSE_POLL_INTERVAL_MS);
  }

  private currentGcourseDocument(url: string): boolean {
    try {
      return isCurrentBenbuDocument(this.webController?.getUrl() ?? '', url);
    } catch (_) {
      return false;
    }
  }

  private advanceGcourseIfReady(url: string): void {
    if (!url.startsWith(EasCampusUrls.GRADUATE_COURSE_BASE + '/') && !url.startsWith('https://gcourse.hit.edu.cn/')) {
      return;
    }
    if (pathOf(url).includes('/to-welcome')) {
      // /to-welcome 若停在错误页表示未拿到有效课程系统身份，不把无效 cookie 保存为 gcourse 会话
      return;
    }
    if (this.gcourseFetching || this.gcourseFetchTimer >= 0) {
      return;
    }
    const generation: number = this.loginGeneration;
    this.gcourseFetchTimer = setTimeout(() => {
      this.gcourseFetchTimer = -1;
      if (!this.finished && this.navigatingToGcourse && generation === this.loginGeneration) {
        void this.fetchGcourseCookies(url, false);
      }
    }, 250);
  }

  private async fetchGcourseCookies(currentUrl: string, retried: boolean): Promise<void> {
    if (this.finished || !this.navigatingToGcourse || this.gcourseFetching || !this.currentGcourseDocument(currentUrl)) {
      return;
    }
    const generation: number = this.loginGeneration;
    this.gcourseFetching = true;
    try {
      const probes: string[] = [
        EasCampusUrls.GRADUATE_COURSE_BASE + BenbuGraduateData.COURSE_TIMETABLE_CURRENT,
        currentUrl,
        EasCampusUrls.GRADUATE_COURSE_BASE + '/'
      ];
      const headers: string[] = await Promise.all(probes.map((probe: string): Promise<string> =>
        EasWebLoginController.tryFetchCookieWithPartitioned(probe)));
      if (this.finished || !this.navigatingToGcourse || generation !== this.loginGeneration) {
        return;
      }
      if (!this.currentGcourseDocument(currentUrl)) {
        this.gcourseFetching = false;
        return;
      }
      const merged: Map<string, string> = new Map<string, string>();
      for (let i: number = 0; i < headers.length; i++) {
        EasWebLoginController.mergePutIfAbsent(merged, parseCookiesHeader(headers[i]));
      }
      // 补齐 yjsgl 中的 VPN 网关凭据，同时把 gcourse 握手后刷新出的最新 VPN 网关凭据同步回 yjsgl，绝不互盖 JSESSIONID
      BenbuGraduateData.extractGatewayCookies(merged).forEach((value: string, key: string) => {
        this.collectedEasCookies.set(key, value);
      });
      BenbuGraduateData.extractGatewayCookies(this.collectedEasCookies).forEach((value: string, key: string) => {
        if (!merged.has(key) || isBlank(merged.get(key))) {
          merged.set(key, value);
        }
      });
      hilog.info(DOMAIN, TAG, 'gcourse cookie probe keys=%{public}s', EasWebLoginController.cookieKeys(merged));
      if (EasSession.isNotBlank(EasSession.cookieValue(merged, 'JSESSIONID'))) {
        this.pendingGcourseCookies = merged;
        hilog.info(DOMAIN, TAG, 'gcourse session captured, finishing login');
      } else if (!retried) {
        this.gcourseFetching = false;
        this.gcourseFetchTimer = setTimeout(() => {
          this.gcourseFetchTimer = -1;
          if (!this.finished && this.navigatingToGcourse && generation === this.loginGeneration) {
            void this.fetchGcourseCookies(currentUrl, true);
          }
        }, 350);
        return;
      } else {
        hilog.warn(DOMAIN, TAG, 'gcourse session missing JSESSIONID, finishing with yjsgl');
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'gcourse cookie probe failed');
    }
    if (this.finished || !this.navigatingToGcourse || generation !== this.loginGeneration) {
      return;
    }
    this.stopGcourseBridge();
    this.finish(this.collectedEasCookies, this.verifiedLandingUrl, '');
  }

  // ------------------------------------------------------------------
  // 本部本科 EELAB Token 流程（对齐 Android fetchEelabTokenViaHttp）
  // ------------------------------------------------------------------

  private enterEelabTokenFlow(cookies: Map<string, string>): void {
    const wc: webview.WebviewController | undefined = this.webController;
    if (wc === undefined) {
      this.finish(cookies, this.lastUrl, '');
      return;
    }
    if (this.navigatingToEelab) {
      return;
    }
    this.navigatingToEelab = true;
    this.eelabTokenFetching = false;
    this.collectedEasCookies = cookies;
    this.eelabTimeoutTimer = setTimeout(() => {
      this.eelabTimeoutTimer = -1;
      if (this.navigatingToEelab && !this.finished) {
        this.navigatingToEelab = false;
        this.finish(this.collectedEasCookies, this.lastUrl, '');
      }
    }, EELAB_NAV_TIMEOUT_MS);
    try {
      wc.loadUrl(EasCampusUrls.EELABINFO_URL + '/api/cas/loginSuccess');
    } catch (e) {
      this.navigatingToEelab = false;
      this.finish(this.collectedEasCookies, this.lastUrl, '');
    }
  }

  private async advanceEelabIfReady(): Promise<void> {
    const url: string = this.lastUrl;
    if (!url.startsWith(EasCampusUrls.EELABINFO_URL + '/')) {
      // Android 在离开 EELAB 且尚未开始取 Token 时立即完成登录。
      if (this.eelabFetchTimer >= 0) {
        clearTimeout(this.eelabFetchTimer);
        this.eelabFetchTimer = -1;
      }
      if (!this.eelabTokenFetching) {
        this.navigatingToEelab = false;
        this.finish(this.collectedEasCookies, this.lastUrl, '');
      }
      return;
    }
    if (this.eelabTokenFetching || this.eelabFetchTimer >= 0) {
      return;
    }
    // Android 在 EELAB 页面完成后延迟 1 秒再取 Cookie/Token，避免页面刚跳转
    // 完成时 ArkWeb 尚未把 Set-Cookie 写入 CookieStore。
    this.eelabFetchTimer = setTimeout(() => {
      this.eelabFetchTimer = -1;
      if (!this.finished && this.navigatingToEelab) {
        this.fetchEelabTokenFromPage();
      }
    }, 1000);
  }

  private async fetchEelabTokenFromPage(): Promise<void> {
    const generation: number = this.loginGeneration;
    this.eelabTokenFetching = true;
    const raw: string = await EasWebLoginController.tryFetchCookie(EasCampusUrls.EELABINFO_URL);
    if (this.finished || generation !== this.loginGeneration) {
      return;
    }
    const eelabCookies: Map<string, string> = parseCookiesHeader(raw);
    const hasJs: boolean = eelabCookies.has('JSESSIONID') &&
      (eelabCookies.get('JSESSIONID') as string).trim().length > 0;
    if (!hasJs) {
      this.navigatingToEelab = false;
      this.finish(this.collectedEasCookies, this.lastUrl, '');
      return;
    }
    let token: string = '';
    try {
      token = await this.fetchEelabToken(eelabCookies);
    } catch (_) {
      hilog.warn(DOMAIN, TAG, 'optional electronic experiment token request failed');
    }
    if (this.finished || generation !== this.loginGeneration) {
      return;
    }
    this.navigatingToEelab = false;
    this.finish(this.collectedEasCookies, this.lastUrl, token);
  }

  private async fetchEelabToken(eelabCookies: Map<string, string>): Promise<string> {
    const header: Map<string, string> = new Map<string, string>();
    header.set('User-Agent', EELAB_USER_AGENT);
    header.set('Accept', '*/*');
    header.set('Origin', EasCampusUrls.EELABINFO_URL);
    header.set('Referer', EasCampusUrls.EELABINFO_URL + '/login.html?t=suc');
    header.set('Content-Type', 'application/x-www-form-urlencoded');
    header.set('X-Requested-With', 'XMLHttpRequest');
    header.set('Accept-Language', 'zh-CN,zh-Hans;q=0.9');
    const cookieHeader: string = EasSession.buildCookieHeader(eelabCookies);
    if (cookieHeader.length > 0) {
      header.set('Cookie', cookieHeader);
    }
    const url: string = EasCampusUrls.EELABINFO_URL + '/api/cas/login?sf_request_type=ajax';
    const resp = await EasApiClient.doHttp(url, EasHttpMethod.POST, header, '', 10000);
    if (resp.statusCode !== 200 || resp.body.length === 0) {
      return '';
    }
    try {
      const parsed: Record<string, Object> = JSON.parse(resp.body) as Record<string, Object>;
      if (Number(parsed['code']) !== 0) {
        return '';
      }
      const data: Record<string, Object> = parsed['data'] as Record<string, Object>;
      if (data === undefined || data === null) {
        return '';
      }
      const token: string = data['token'] === undefined || data['token'] === null ? '' :
        String(data['token']);
      return token.length >= 50 ? token : '';
    } catch (e) {
      return '';
    }
  }

  // ------------------------------------------------------------------
  // 状态发布
  // ------------------------------------------------------------------

  private setPhase(phase: EasLoginPhase, detail: string): void {
    this.phase = phase;
    this.onPhaseChanged(phase, detail);
  }

  private setProgress(p: number): void {
    this.onProgress(Math.max(0, Math.min(100, p)));
  }

  private setError(message: string): void {
    this.onError(message === undefined || message === null ? '' : message);
  }

  // ------------------------------------------------------------------
  // 静态工具与脚本
  // ------------------------------------------------------------------

  private static async runJs(controller: webview.WebviewController, script: string): Promise<string> {
    // Portal navigation/viewport helpers must not wait forever on a stalled page.
    return new Promise<string>((resolve) => {
      const timer: number = setTimeout(() => resolve(''), 5000);
      try {
        controller.runJavaScript(script).then((result: string) => {
          clearTimeout(timer);
          resolve(result === undefined || result === null ? '' : result);
        }).catch(() => {
          clearTimeout(timer);
          resolve('');
        });
      } catch (e) {
        clearTimeout(timer);
        resolve('');
      }
    });
  }

  static campusOfCode(code: string): EasCampus {
    if (code === 'BENBU') {
      return EasCampus.BENBU;
    }
    if (code === 'WEIHAI') {
      return EasCampus.WEIHAI;
    }
    return EasCampus.SHENZHEN;
  }

  static applyItpBypass(): void {
    try {
      webview.WebviewController.addIntelligentTrackingPreventionBypassingList([
        'jw.hitsz.edu.cn',
        'jw-hitsz-edu-cn.hitsz.edu.cn',
        'trust.hitsz.edu.cn',
        'authserver.hitsz.edu.cn',
        'ids.hit.edu.cn',
        'hit.edu.cn',
        'vpn.hit.edu.cn',
        'ivpn.hit.edu.cn',
        EasCampusUrls.BENBU_PORTAL_HOST,
        'i-hit-edu-cn.vpn.hit.edu.cn',
        'jwts-hit-edu-cn.vpn.hit.edu.cn',
        'sjjx-hit-edu-cn.vpn.hit.edu.cn',
        'yjsgl-hit-edu-cn.vpn.hit.edu.cn',
        'gcourse-hit-edu-cn.vpn.hit.edu.cn',
        'eelabinfo-hit-edu-cn.vpn.hit.edu.cn',
        'webvpn.hitwh.edu.cn'
      ]);
    } catch (e) {}
  }

  static tryFetchCookie(url: string, partitioned: boolean = false): Promise<string> {
    // Keep slow/corrupt Web cookie storage off the UI thread and bound each probe.
    return new Promise<string>((resolve) => {
      const timer: number = setTimeout(() => resolve(''), 3000);
      try {
        const result: Promise<string> = partitioned ?
          webview.WebCookieManager.fetchCookie(url, false, true) :
          webview.WebCookieManager.fetchCookie(url);
        result.then((value: string) => {
          clearTimeout(timer);
          resolve(value === undefined || value === null ? '' : value);
        }).catch(() => {
          clearTimeout(timer);
          resolve('');
        });
      } catch (e) {
        clearTimeout(timer);
        resolve('');
      }
    });
  }
  static async tryFetchCookieWithPartitioned(url: string): Promise<string> {
    const values: string[] = await Promise.all([
      EasWebLoginController.tryFetchCookie(url),
      EasWebLoginController.tryFetchCookie(url, true)
    ]);
    return values[1].length > 0 && values[1] !== values[0] ?
      values[0] + '; ' + values[1] : values[0];
  }
  static cookieKeys(cookies: Map<string, string>): string {
    const keys: string[] = [];
    cookies.forEach((value: string, key: string) => {
      if (!isBlank(key)) {
        const length: number = value === undefined || value === null ? 0 : value.length;
        keys.push(key + ':' + length.toString());
      }
    });
    return '[' + keys.join(',') + ']';
  }

  static mergePutIfAbsent(dst: Map<string, string>, src: Map<string, string>): void {
    src.forEach((value: string, key: string) => {
      if (!dst.has(key)) {
        dst.set(key, value);
      }
    });
  }

  static extractJsessionid(url: string): string {
    const m1: RegExpExecArray | null = /;jsessionid=([^;&?]*)/i.exec(url);
    if (m1 !== null && m1[1] !== undefined) {
      return m1[1];
    }
    const m2: RegExpExecArray | null = /[?&]jsessionid=([^;&]*)/i.exec(url);
    if (m2 !== null && m2[1] !== undefined) {
      return m2[1];
    }
    return '';
  }

  /** aTrust forceWeb 注入脚本（对齐 Android applyShenzhenForceWebMode） */
  static readonly FORCE_WEB_MODE_SCRIPT: string =
    '(function() {\n' +
    '  try {\n' +
    "    sessionStorage.setItem('forceWeb', 'true');\n" +
    "    var mapKey = '__Prefix_map__';\n" +
    "    var prefixMap = JSON.parse(sessionStorage.getItem(mapKey) || '[]');\n" +
    '    if (!Array.isArray(prefixMap)) prefixMap = [];\n' +
    '    var origin = window.location.origin;\n' +
    '    var entry = prefixMap.find(function(item) { return item && item.addr === origin; });\n' +
    '    if (!entry) {\n' +
    '      var maxPrefix = prefixMap.reduce(function(max, item) {\n' +
    "        var match = item && String(item.pre || '').match(/^\\\\[(\\\\d+)\\\\]$/);\n" +
    '        return match ? Math.max(max, Number(match[1])) : max;\n' +
    '      }, 0);\n' +
    "      entry = {pre: '[' + (maxPrefix + 1) + ']', addr: origin};\n" +
    '      prefixMap.unshift(entry);\n' +
    '    }\n' +
    '    sessionStorage.setItem(mapKey, JSON.stringify(prefixMap));\n' +
    "    sessionStorage.setItem(entry.pre + 'forceWeb', 'true');\n" +
    '    return true;\n' +
    '  } catch (e) {\n' +
    '    return false;\n' +
    '  }\n' +
    '})();';

  /** 深圳教务统一认证与身份点击脚本（对齐 Android ShenzhenWebAutoLogin.buildClickScript） */
  static buildShenzhenClickScript(studentType: string, allowUnifiedLogin: boolean, allowRoleSelection: boolean): string {
    const prefType = studentType === '2' ? '2' : '1';
    return `
      (function() {
        function normalized(value) {
          return String(value || '').replace(/\\s+/g, '');
        }
        function visible(element) {
          if (!element || typeof element.click !== 'function') return false;
          var style = window.getComputedStyle ? window.getComputedStyle(element) : null;
          if (style && (style.display === 'none' || style.visibility === 'hidden')) return false;
          var rect = element.getBoundingClientRect ? element.getBoundingClientRect() : null;
          return !rect || (rect.width > 0 && rect.height > 0);
        }
        function labelOf(element) {
          return normalized(
            element.innerText || element.textContent || element.value ||
            element.getAttribute('aria-label') || element.getAttribute('title') || ''
          );
        }
        function candidates() {
          return Array.prototype.slice.call(document.querySelectorAll(
            'button,a,[role="button"],input[type="button"],input[type="submit"],' +
            '[onclick],[tabindex],div,span,p'
          )).filter(visible);
        }
        function shortestMatch(items, predicate) {
          return items.filter(function(element) {
            return predicate(labelOf(element));
          }).sort(function(left, right) {
            return labelOf(left).length - labelOf(right).length;
          })[0] || null;
        }
        function click(element, action) {
          if (!element) return null;
          element.click();
          return JSON.stringify({clicked:true, action:action, label:labelOf(element)});
        }

        var items = candidates();
        if (${allowUnifiedLogin}) {
          var unified = shortestMatch(items, function(label) {
            return label === '统一身份认证登录' || label === '统一身份认证';
          });
          var unifiedResult = click(unified, 'unified-login');
          if (unifiedResult) return unifiedResult;
        }

        if (${allowRoleSelection}) {
          var pageText = normalized(document.body && document.body.innerText);
          if (pageText.indexOf('本科') >= 0 && pageText.indexOf('研究生') >= 0) {
            var preferred = '${prefType}';
            var role = shortestMatch(items, function(label) {
              if (preferred === '2') {
                return label.indexOf('研究生') >= 0 &&
                  (label.length <= 5 || label.indexOf('登录') >= 0 ||
                    label.indexOf('入口') >= 0 || label.indexOf('教务') >= 0);
              }
              return label.indexOf('本科') >= 0 &&
                (label.length <= 5 || label.indexOf('登录') >= 0 ||
                  label.indexOf('入口') >= 0 || label.indexOf('教务') >= 0);
            });
            var roleResult = click(role, preferred === '2' ? 'postgrad-role' : 'undergrad-role');
            if (roleResult) return roleResult;
          }
        }
        return JSON.stringify({clicked:false, action:'none'});
      })();
    `;
  }
  /** 对齐 Android CookieManager 配置：CAS/WebVPN 会跨站写入认证 Cookie。 */
  static configureWebCookies(): void {
    try {
      webview.WebCookieManager.putAcceptCookieEnabled(true);
      webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true);
      hilog.info(DOMAIN, TAG, 'Web cookies enabled, thirdParty=%{public}s',
        String(webview.WebCookieManager.isThirdPartyCookieAllowed()));
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Failed to configure Web cookies: %{public}s', String(e));
    }
  }
}

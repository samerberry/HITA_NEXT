/**
 * EasSilentLogin.ets — 在隐藏的 Web 组件中执行一次无界面校区登录（静默续期）。
 *
 * 页面推进与 Cookie 采集复用 EasWebLoginController。页面停在统一认证或二次认证，
 * 只有明确授权的前台查询可在受信任的 CAS 页面继续。其他表单一律交给用户。
 */
import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasCas } from '../auth/EasCas';
import { EasCampus, EasSession } from '../EasSession';
import { EasWebLoginController } from './EasWebLoginController';
import { EasCampusConfig, easWebLoginConfigFor, isDirectEasBase, secureBenbuGatewayUrl, secureShenzhenDirectUrl } from './EasWebLoginConfig';
import { ignoresLoginFormDuringRenewal, isConnectedBenbuVpnPage, isCredentialPromptPage,
  isCurrentBenbuDocument } from './EasWebLoginProbe';

const TAG: string = 'HitaSilentLogin';
const DOMAIN: number = 0x0000;

/** 本部本科登录后还要桥接实验教学与电子实验会话，最坏情况超过 30 秒。 */
export const SILENT_LOGIN_TIMEOUT_MS: number = 40000;
const PROMPT_PROBE_INTERVAL_MS: number = 1500;
const CAS_PROBE_INTERVAL_MS: number = 300;
const PROMPT_FOUND: string = 'hita-credential-prompt';

/** 认证门户多为单页应用，表单可能在 onPageEnd 之后才渲染，需要定时复查。 */
const PROMPT_PROBE_SCRIPT: string = `
  (function() {
    var codeField = /captcha|vcode|checkcode|verifycode|verify_code|smscode|sms_code|dynamiccode|验证码|校验码|动态码/i;
    var inputs = document.querySelectorAll('input');
    for (var i = 0; i < inputs.length; i++) {
      var input = inputs[i];
      var style = window.getComputedStyle ? window.getComputedStyle(input) : null;
      if (style && (style.display === 'none' || style.visibility === 'hidden')) continue;
      var rect = input.getBoundingClientRect ? input.getBoundingClientRect() : null;
      if (rect && (rect.width <= 0 || rect.height <= 0)) continue;
      if (String(input.type || '').toLowerCase() === 'password') return '${PROMPT_FOUND}';
      var label = [input.name, input.id, input.placeholder, input.getAttribute('aria-label')].join(' ');
      if (codeField.test(label)) return '${PROMPT_FOUND}';
    }
    return 'none';
  })();
`;

/** 挂载隐藏 Web 组件并返回释放函数。 */
export type EasSilentWebMount = (url: string, controller: webview.WebviewController,
  login: EasSilentLogin) => () => void;

export class EasSilentLogin {
  private readonly startUrl: string;
  private readonly cfg: EasCampusConfig;
  private readonly webController: webview.WebviewController = new webview.WebviewController();
  private readonly loginController: EasWebLoginController = new EasWebLoginController();
  private resolveResult: (session: EasSession | undefined) => void = () => {};
  private release: () => void = () => {};
  requiresInteraction: boolean = false;
  private done: boolean = false;
  private started: boolean = false;
  private probing: boolean = false;
  private pageReady: boolean = false;
  private currentPageUrl: string = '';
  private navigation: number = 0;
  private readonly cas: EasCas | undefined;
  private timeoutTimer: number = -1;
  private probeTimer: number = -1;

  constructor(campus: EasCampus, studentType: string, webBaseUrl: string = '', cas?: EasCas) {
    this.cas = cas;
    this.cfg = easWebLoginConfigFor(campus, studentType, isDirectEasBase(webBaseUrl));
    // 直连教务首页可能只加载应用外壳，复用 SSO 时也从统一认证入口开始。
    this.startUrl = campus === EasCampus.SHENZHEN && isDirectEasBase(webBaseUrl) ?
      this.cfg.dataBaseUrl + '/cas' : this.cfg.loginUrl;
  }

  /** 结果为新的网页登录会话；需要用户介入、出错或超时则为 undefined。 */
  run(mount: EasSilentWebMount): Promise<EasSession | undefined> {
    return new Promise<EasSession | undefined>((resolve) => {
      this.resolveResult = resolve;
      this.loginController.onError = (message: string) => {
        if (message.length > 0) {
          this.fail('login flow error');
        }
      };
      this.loginController.onFinished = (session: EasSession) => {
        this.settle(session, 'renewed');
      };
      EasWebLoginController.configureWebCookies();
      this.timeoutTimer = setTimeout(() => {
        this.timeoutTimer = -1;
        this.fail('timeout');
      }, SILENT_LOGIN_TIMEOUT_MS);
      let release: () => void = () => {};
      try {
        release = mount(this.startUrl, this.webController, this);
      } catch (e) {
        this.fail('web unavailable');
        return;
      }
      if (this.done) {
        EasSilentLogin.releaseLater(release);
      } else {
        this.release = release;
      }
    });
  }

  // ------------------------------------------------------------------
  // 隐藏 Web 组件回调（与 EasLoginPage 的页面事件转发一致）
  // ------------------------------------------------------------------

  attached(): void {
    if (this.done || this.started) {
      return;
    }
    this.started = true;
    this.activate();
    this.currentPageUrl = this.startUrl;
    this.loginController.attachWeb(this.webController);
    this.loginController.start(this.cfg.campus.toString(), this.cfg.studentType, this.cfg, !!this.cas);
    this.schedulePromptProbe();
  }

  pageBegin(url: string): void {
    if (this.done) {
      return;
    }
    this.activate();
    this.navigation++;
    this.currentPageUrl = url;
    this.pageReady = false;
    this.loginController.notifyPageBegin(url);
  }

  /** 主文档的完成和失败都可能迟到。本部只允许同一文档内的 hash 变化。 */
  private liveDocumentUrl(callback: string): string {
    if (!callback) return '';
    try {
      const live = this.webController.getUrl();
      if (this.cfg.campus === EasCampus.BENBU) return isCurrentBenbuDocument(live, callback) ? live : '';
      return live === callback ? live : '';
    } catch (_) {
      return '';
    }
  }

  pageEnd(callback: string): void {
    if (this.done) return;
    const benbu = this.cfg.campus === EasCampus.BENBU;
    const url = benbu ? this.liveDocumentUrl(callback) : callback;
    if (benbu) {
      if (!url || !isCurrentBenbuDocument(this.currentPageUrl, url)) return;
      if (this.pageReady && this.currentPageUrl === url) return;
      this.currentPageUrl = url;
    } else if (url !== this.currentPageUrl) return;
    this.pageReady = true;
    if (isCredentialPromptPage(url) && !this.loginController.inOptionalSteps()) {
      this.prompt(url);
      return;
    }
    this.loginController.notifyPageEnd(url);
    this.probePrompt();
  }

  /** 从最终主框架回调补齐 ArkWeb 未报告的跳转。 */
  loadFinished(callback: string): void {
    if (this.done) return;
    const url = this.liveDocumentUrl(callback);
    if (!url || (url === this.currentPageUrl && this.pageReady)) return;
    if (url !== this.currentPageUrl &&
      !(this.cfg.campus === EasCampus.BENBU && isCurrentBenbuDocument(this.currentPageUrl, url))) {
      this.navigation++;
      this.currentPageUrl = url;
      this.pageReady = false;
      this.loginController.notifyPageBegin(url);
    }
    this.pageEnd(url);
  }

  benbuHttpError(url: string): void {
    if (this.cfg.campus === EasCampus.BENBU) this.mainFrameError('HTTP error', url);
  }

  /** 主框架加载失败时登录无法推进，立即放弃；被新导航取消（UA 切换后重载）的不算。 */
  mainFrameError(errorInfo: string, url: string = ''): void {
    if (this.done || /ABORTED/i.test(errorInfo)) {
      return;
    }
    if (this.cfg.campus === EasCampus.BENBU) {
      if (!this.liveDocumentUrl(url)) return;
      errorInfo = 'Benbu page load failed';
    }
    // 只差可选的实验系统时，控制器会带着已验证的教务会话直接完成。
    if (this.loginController.notifyLoadError(errorInfo, true)) {
      return;
    }
    this.fail('page load failed');
  }

  redirectInsecurePage(url: string, method: string): boolean {
    if (this.cfg.campus !== EasCampus.SHENZHEN && (this.cfg.campus !== EasCampus.BENBU || method !== 'GET')) return false;
    const secure: string = this.cfg.campus === EasCampus.BENBU ? secureBenbuGatewayUrl(url) : secureShenzhenDirectUrl(url);
    if (secure === url) return false;
    this.windowNew(secure);
    return true;
  }

  windowNew(url: string): void {
    if (this.done || url.length === 0) {
      return;
    }
    try {
      this.webController.loadUrl(this.cfg.campus === EasCampus.BENBU ? secureBenbuGatewayUrl(url) : url);
    } catch (e) {}
  }

  // ------------------------------------------------------------------
  // 用户介入检测与收尾
  // ------------------------------------------------------------------

  /** 未挂到页面上的 Web 组件需要显式激活，否则不执行页面脚本。 */
  private activate(): void {
    try {
      this.webController.onActive();
    } catch (e) {}
  }

  private schedulePromptProbe(): void {
    if (this.done) {
      return;
    }
    this.probeTimer = setTimeout(() => {
      this.probeTimer = -1;
      this.probePrompt();
      this.schedulePromptProbe();
    }, this.cas !== undefined ? CAS_PROBE_INTERVAL_MS : PROMPT_PROBE_INTERVAL_MS);
  }

  cancel(): void {
    this.fail('cancelled');
  }

  private prompt(url: string): void {
    if (!this.cas) {
      this.requiresInteraction = true;
      this.fail('sign-in required');
      return;
    }
    if (this.probing || !this.pageReady || this.currentPageUrl !== url) return;
    this.probing = true;
    const navigation: number = this.navigation;
    const live = (): boolean => !this.done && this.pageReady && this.navigation === navigation;
    this.cas.advance(this.webController, url, live).then((proceed: boolean) => {
      this.probing = false;
      if (!proceed && live()) {
        this.requiresInteraction = true;
        this.fail('user interaction required');
      }
    });
  }

  private probePrompt(): void {
    if (this.done || !this.started || this.probing || this.loginController.inOptionalSteps()) {
      return;
    }
    let url: string = '';
    try {
      url = this.webController.getUrl();
    } catch (e) {
      return;
    }
    if (url === undefined || url === null || url.length === 0) {
      return;
    }
    if (this.cfg.campus === EasCampus.BENBU) {
      if (!this.pageReady || !isCurrentBenbuDocument(this.currentPageUrl, url)) return;
      // 网关切换至服务页时可能只有 hash 变化，不会再次触发主框架加载回调。
      if (url !== this.currentPageUrl) {
        this.currentPageUrl = url;
        if (isConnectedBenbuVpnPage(url)) {
          this.loginController.notifyPageEnd(url);
          return;
        }
      }
    }
    if (isCredentialPromptPage(url)) {
      this.prompt(url);
      return;
    }
    if (ignoresLoginFormDuringRenewal(url)) {
      return;
    }
    let probe: Promise<string>;
    try {
      probe = this.webController.runJavaScript(PROMPT_PROBE_SCRIPT);
    } catch (e) {
      return;
    }
    this.probing = true;
    const navigation = this.navigation;
    probe.then((raw: string) => {
      this.probing = false;
      if (this.cfg.campus === EasCampus.BENBU &&
        (this.done || !this.pageReady || navigation !== this.navigation || this.liveDocumentUrl(url) !== url)) return;
      if (!this.done && this.currentPageUrl === url && raw !== undefined && raw !== null && raw.indexOf(PROMPT_FOUND) >= 0) {
        this.requiresInteraction = true;
        this.fail('credential input');
      }
    }).catch(() => {
      this.probing = false;
    });
  }

  private fail(reason: string): void {
    this.settle(undefined, reason);
  }

  private settle(session: EasSession | undefined, reason: string): void {
    if (this.done) {
      return;
    }
    this.done = true;
    if (!session && this.cas?.submitted()) this.requiresInteraction = true;
    hilog.info(DOMAIN, TAG, 'Silent login %{public}s: campus=%{public}s', reason, this.cfg.campus.toString());
    if (this.timeoutTimer >= 0) {
      clearTimeout(this.timeoutTimer);
      this.timeoutTimer = -1;
    }
    if (this.probeTimer >= 0) {
      clearTimeout(this.probeTimer);
      this.probeTimer = -1;
    }
    this.loginController.stop();
    try {
      this.webController.stop();
    } catch (e) {}
    const release: () => void = this.release;
    this.release = () => {};
    EasSilentLogin.releaseLater(release);
    this.resolveResult(session);
  }

  /** 不在 ArkWeb 自身的回调里同步销毁组件。 */
  private static releaseLater(release: () => void): void {
    setTimeout(() => {
      try {
        release();
      } catch (e) {}
    }, 0);
  }
}

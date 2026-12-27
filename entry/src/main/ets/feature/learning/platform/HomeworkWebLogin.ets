import { webview } from '@kit.ArkWeb';
import { BusinessError } from '@kit.BasicServicesKit';
import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { EasWebLoginController } from '../../eas/webLogin/EasWebLoginController';
import { Grader } from './Grader';
import { HomeworkAuth } from './HomeworkTypes';
import { RainClass } from './RainClass';

const TRUST = 'https://trust.hitsz.edu.cn';

// 官网在窄屏仍使用桌面最小宽度。只调整首屏可视区域，不访问或改动校方表单。
const RAIN_VIEWPORT_SCRIPT = `(function() {
    if (location.origin !== 'https://changjiang.yuketang.cn' || window.hitaRainFitted) return;
    window.hitaRainFitted = true;
    let touched = false;
    const center = () => {
      if (touched || !document.body) return;
      const root = document.documentElement;
      const width = Math.min(root.clientWidth, window.visualViewport?.width || window.innerWidth, screen.width);
      if (!width || width > 760) return;
      document.body.style.zoom = String(Math.min(1, width / 460));
      // 保持官网原来的桌面宽度，避免右侧工具栏挤进登录标题。
      const boxes = [document.body];
      let wide = null;
      for (let i = 0; i < boxes.length && i < 32; i++) {
        const box = boxes[i];
        if (box.offsetWidth < 440 || box.offsetHeight < 300) continue;
        if (!wide && box.offsetWidth > 720) wide = box;
        for (const child of box.children) {
          if (child.tagName === 'DIV' || child.tagName === 'MAIN' || child.tagName === 'SECTION') boxes.push(child);
        }
      }
      for (const box of boxes.reverse()) {
        if (box.clientWidth >= 360 && box.scrollWidth > box.clientWidth + 40) {
          box.scrollLeft = (box.scrollWidth - box.clientWidth) / 2;
        }
      }
      const page = document.scrollingElement || root;
      if (page.scrollWidth > width) window.scrollTo((page.scrollWidth - width) / 2, window.scrollY);
      if (wide) {
        wide.style.removeProperty('translate');
        const bounds = wide.getBoundingClientRect();
        const delta = (width - bounds.width) / 2 - bounds.left;
        if (bounds.width > width && Math.abs(delta) > 2) wide.style.translate = (100 * delta / bounds.width) + '%';
      }
    };
    window.addEventListener('touchstart', () => { touched = true; }, {once:true, passive:true});
    center();
    setTimeout(center, 400);
    setTimeout(center, 1200);
  })()`;

/** 统一认证和信任门户只参与跳转，作业平台会话始终从选定入口读取。 */
function allowedNavigation(platform: string, origin: string, url: string): boolean {
  if (/[\s\\\x00-\x1f\x7f]/.test(url)) return false;
  const match = /^https:\/\/([A-Za-z0-9.-]+)(?::443)?(?:[/?#]|$)/.exec(url);
  if (!match) return false;
  const target = 'https://' + match[1].toLowerCase();
  if (platform === 'rain') {
    return origin === RainClass.ORIGIN && (target === origin || target === 'https://www.yuketang.cn');
  }
  if (platform !== 'grader' || !Grader.startUrl(origin)) return false;
  if (target === origin || target === 'https://ids.hit.edu.cn') return true;
  return origin === Grader.GATEWAY && (target === TRUST || target === 'https://ids-hit-edu-cn-s.hitsz.edu.cn');
}

@Component
export struct HomeworkWebLogin {
  @Prop platform: string = 'grader';
  @Prop origin: string = '';
  @Prop busy: boolean = false;
  @Prop errorText: string = '';
  onSession: (auth: HomeworkAuth) => void = () => {};
  onBack: () => void = () => {};
  @State private loading: boolean = true;
  @State private failure: string = '';
  @State private hint: string = '';
  private web: webview.WebviewController = new webview.WebviewController();
  private active: boolean = false;
  private navigation: number = 0;
  private checking: boolean = false;
  private ssoStarted: boolean = false;
  private lastSession: string = '';
  private timer: number = -1;
  private deadline: number = 0;
  private pendingUrl: string = '';

  aboutToAppear(): void {
    this.active = true;
    this.begin(this.entry());
    // 雨课堂可能仅更新当前页面的登录状态，不产生新的主框架导航。
    this.timer = setInterval(() => {
      if (this.loading && Date.now() >= this.deadline) this.fail('登录网页加载超时');
      else if (this.checking && Date.now() >= this.deadline) this.fail('读取登录状态超时');
      else if (!this.loading) void this.read(false);
    }, 1500);
  }

  aboutToDisappear(): void {
    this.stop();
  }

  private stop(): void {
    if (!this.active) return;
    this.active = false;
    this.navigation++;
    this.lastSession = '';
    this.pendingUrl = '';
    clearInterval(this.timer);
    try { this.web.stop(); } catch (_) {}
  }

  private entry(): string {
    return this.platform === 'rain' ? RainClass.LOGIN_URL : Grader.startUrl(this.origin);
  }

  private allowed(url: string): boolean {
    return allowedNavigation(this.platform, this.origin, url);
  }

  private liveUrl(): string {
    try { return this.web.getUrl(); } catch (_) { return ''; }
  }

  private begin(url: string): void {
    if (!this.active || this.failure) return;
    if (!this.allowed(url)) {
      this.fail('无法打开该登录地址');
      return;
    }
    this.navigation++;
    this.pendingUrl = url;
    this.checking = false;
    this.loading = true;
    this.hint = '';
    this.deadline = Date.now() + 35000;
  }

  private end(url: string): void {
    if (!this.active || this.failure || !this.allowed(url)) return;
    const live = this.liveUrl();
    if (live.split('#')[0] !== url.split('#')[0]) return;
    if (this.platform === 'rain' && RainClass.isCandidatePage(this.origin, live)) {
      try { this.web.runJavaScript(RAIN_VIEWPORT_SCRIPT).catch(() => {}); } catch (_) {}
    }
    this.pendingUrl = live;
    this.loading = false;
    void this.read(false);
  }

  private fail(message: string): void {
    if (!this.active || this.failure) return;
    this.failure = message;
    this.navigation++;
    this.loading = false;
    this.checking = false;
    this.hint = '';
    try { this.web.stop(); } catch (_) {}
  }

  private loadError(url: string): void {
    const live = this.liveUrl() || this.pendingUrl;
    if (url && live.split('#')[0] === url.split('#')[0]) this.fail('登录网页加载失败');
  }

  private retry(): void {
    if (!this.active || this.busy) return;
    this.web = new webview.WebviewController();
    this.ssoStarted = false;
    this.failure = '';
    this.begin(this.entry());
  }

  private async read(manual: boolean): Promise<void> {
    if (!this.active || this.busy || this.loading || this.checking || this.failure) return;
    const url = this.liveUrl();
    const rain = this.platform === 'rain';
    const candidate = rain ? RainClass.isCandidatePage(this.origin, url) : Grader.isCandidatePage(this.origin, url);
    if (!this.allowed(url) || !candidate) {
      if (manual) this.hint = '请先在网页完成登录';
      return;
    }
    const navigation = this.navigation;
    this.checking = true;
    this.deadline = Date.now() + 7000;
    let raw = '';
    try {
      // 对应下方的临时窗口，包含该站的分区 Cookie。无需从网页脚本读取任何字段。
      raw = await webview.WebCookieManager.fetchCookie(this.origin + '/', true, true);
    } catch (error) {
      // API 26 也可能用 17100002 表示此站点尚无可用 Cookie。
      if ((error as BusinessError).code !== 17100002) {
        if (manual && this.active && navigation === this.navigation) this.hint = '读取登录状态失败，请重试';
        return;
      }
    } finally {
      if (navigation === this.navigation) this.checking = false;
    }
    if (!this.active || this.busy || navigation !== this.navigation || this.liveUrl() !== url) return;
    const auth = rain ? RainClass.connection(this.origin, raw) : Grader.connection(this.origin, raw);
    if (!auth) {
      // 校外通过门户后还需建立 Grader 业务会话，每次打开网页登录只引导一次。
      if (!rain && this.origin === Grader.GATEWAY && !this.ssoStarted && !/(?:^|;)\s*sessionid=/.test(raw)) {
        this.ssoStarted = true;
        const target = this.origin + '/api/login/sso';
        this.begin(target);
        try { this.web.loadUrl(target); } catch (_) { this.fail('无法打开 Grader 登录页'); }
      } else if (manual) {
        this.hint = '请先在网页完成登录';
      }
      return;
    }
    const session = auth.cookie.split(';').find((field: string): boolean => /^\s*session_?id=/.test(field))?.trim() ?? '';
    if (!session || (!manual && session === this.lastSession)) return;
    this.lastSession = session;
    this.hint = '';
    this.onSession(auth);
  }

  @Builder
  private website(controller: webview.WebviewController) {
    Web({ src: this.entry(), controller: controller, incognitoMode: true })
      .width('100%').layoutWeight(1)
      .fileAccess(false).domStorageAccess(true).javaScriptAccess(true)
      .mixedMode(this.origin === Grader.GATEWAY ? MixedMode.Compatible : MixedMode.None)
      .onConsole(() => true)
      .javaScriptOnDocumentStart([{ script: this.origin === Grader.GATEWAY ?
        "if(location.origin==='https://trust.hitsz.edu.cn' && location.pathname==='/portal/shortcut.html'){" +
          EasWebLoginController.FORCE_WEB_MODE_SCRIPT + '}' : '', scriptRules: [TRUST] }])
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        const url = request.getRequestUrl();
        if (!request.isMainFrame()) return url !== 'about:blank' && !url.startsWith('https://');
        return !this.allowed(url);
      })
      .onLoadIntercept((event) => {
        return !!event && event.data.isMainFrame() && !this.allowed(event.data.getRequestUrl());
      })
      .onPageBegin((event) => { if (event && controller === this.web) this.begin(event.url); })
      .onPageEnd((event) => { if (event && controller === this.web) this.end(event.url); })
      .onLoadFinished((event) => { if (event && controller === this.web) this.end(event.url); })
      .onHttpErrorReceive((event) => {
        if (controller === this.web && event?.request.isMainFrame()) this.loadError(event.request.getRequestUrl());
      })
      .onErrorReceive((event) => {
        if (controller === this.web && event?.request.isMainFrame() && !/ABORTED/i.test(event.error.getErrorInfo())) {
          this.loadError(event.request.getRequestUrl());
        }
      })
      .onRenderExited(() => { if (controller === this.web) this.fail('登录网页已关闭'); })
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.gap }) {
          HeaderBackButton({ onBack: () => { this.stop(); this.onBack(); } })
          Text(this.platform === 'rain' ? '雨课堂' : 'Grader')
            .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          HeaderActionButton({ label: '读取', disabled: this.busy || this.loading || !!this.failure,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => { void this.read(true); } })
        }.height(HitaDesign.headerHeight).width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      if (this.failure) {
        Column({ space: HitaDesign.spaceMd }) {
          Text(this.failure).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
          HitaButton({ label: '重试', fitContent: true, variant: HitaButtonVariant.SECONDARY, disabled: this.busy,
            onTap: () => this.retry() })
        }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
      } else {
        if (this.busy || this.loading) {
          Row({ space: HitaDesign.spaceXs }) {
            LoadingProgress().width(HitaDesign.iconSm).height(HitaDesign.iconSm).color(HitaColors.primary)
            Text(this.busy ? '正在读取作业…' : '正在打开登录网页…')
              .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          }.width('100%').padding({ left: HitaDesign.inset, bottom: HitaDesign.spaceXs })
        } else if (this.errorText || this.hint) {
          Text(this.hint || this.errorText).fontSize(HitaDesign.caption).fontColor(HitaColors.error)
            .width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.spaceXs })
        }
        this.website(this.web)
      }
    }.width('100%').height('100%')
  }
}

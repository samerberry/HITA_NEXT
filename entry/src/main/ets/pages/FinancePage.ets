import { util } from '@kit.ArkTS';
import { webview } from '@kit.ArkWeb';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaListRow, HitaRowAccessory } from '../common/components/HitaListRow';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasCampus } from '../feature/eas/EasSession';
import { EAS_SESSION_REVISION_KEY } from '../feature/eas/EasSessionStore';
import { EasWebLoginController } from '../feature/eas/webLogin/EasWebLoginController';
import { FinanceRecord, FinanceField, parseFinanceGrid, parseTuition } from '../feature/finance/FinanceRecords';
import { FinanceSection, FinanceService, financeSections, acceptsFinancePage, financeReply,
  FINANCE_PAGE_SIZE, TUITION_VPN, TUITION_DIRECT } from '../feature/finance/FinanceServices';

const TRUST: string = 'https://trust.hitsz.edu.cn';

@Entry
@Component
struct FinancePage {
  @StorageProp('hita_status_bar_vp') private top: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') private bottom: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('resetCampus') private accountRevision: number = 0;
  @State private sections: FinanceSection[] = [];
  @State private service: FinanceService = new FinanceService('', '');
  @State private phase: string = 'menu';
  @State private failure: string = '';
  @State private records: FinanceRecord[] = [];
  @State private expanded: number = -1;
  @State private year: number = new Date(Date.now() + 28800000).getUTCFullYear();
  @State private page: number = 1;
  @State private webCreated: boolean = false;
  private currentYear: number = this.year;
  private web: webview.WebviewController = new webview.WebviewController();
  private source: string = '';
  private initialUrl: string = '';
  private reader: string = '';
  private disposed: boolean = false;
  private revision: number = 0;
  private timer: number = -1;
  private deadline: number = -1;
  private list: Scroller = new Scroller();

  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as Record<string, EasCampus>;
    this.sections = financeSections(params?.['campus'] ?? EasCampus.SHENZHEN);
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.stop();
  }

  private stop(): void {
    this.revision++;
    clearTimeout(this.timer);
    clearTimeout(this.deadline);
  }

  private resetCampus(): void {
    this.menu();
    this.webCreated = false;
    this.web = new webview.WebviewController();
  }

  private menu(): void {
    this.stop();
    this.phase = 'menu';
    this.records = [];
    this.service = new FinanceService('', '');
    if (this.webCreated) {
      try {
        this.web.loadUrl('about:blank');
      } catch (_) {
        this.webCreated = false;
        this.web = new webview.WebviewController();
      }
    }
  }

  onBackPress(): boolean {
    if (this.phase === 'menu') return false;
    this.menu();
    return true;
  }

  private open(item: FinanceService): void {
    if (!item.kind) {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/WebBrowserPage',
        params: { url: item.url, title: item.title } }).catch(() => {
        this.getUIContext().getPromptAction().showToast({ message: '暂时无法打开校方页面' });
      });
      return;
    }
    this.service = item;
    this.year = this.currentYear;
    this.source = item.url;
    this.query(1);
  }

  private query(page: number): void {
    this.page = page;
    this.expanded = -1;
    this.records = [];
    this.phase = 'loading';
    this.waitForPage();
    if (!this.webCreated) {
      this.initialUrl = this.source;
      this.webCreated = true;
      return;
    }
    try {
      this.web.loadUrl(this.source);
    } catch (_) {
      this.fail('校方页面加载失败');
    }
  }

  private waitForPage(): void {
    this.stop();
    const id = this.revision;
    this.deadline = setTimeout(() => {
      if (id === this.revision) this.fail('财务系统响应超时，请检查网络后重试');
    }, 25000);
  }

  private fail(text: string): void {
    this.stop();
    this.failure = text;
    this.phase = 'failed';
  }

  private active(): boolean {
    return !this.disposed && (this.phase === 'loading' || this.phase === 'web');
  }

  private begin(url: string): void {
    if (!this.active() || url === 'about:blank') return;
    this.waitForPage();
    this.phase = acceptsFinancePage(url, this.service.kind) ? 'loading' : 'web';
  }

  private end(url: string): void {
    if (!this.active() || url === 'about:blank') return;
    if (!acceptsFinancePage(url, this.service.kind)) {
      this.stop();
      this.phase = 'web';
      return;
    }
    this.waitForPage();
    const id = this.revision;
    this.timer = setTimeout(() => { void this.read(id); }, 250);
  }

  private async read(id: number): Promise<void> {
    if (id !== this.revision || !this.active()) return;
    const kind = this.service.kind;
    try {
      if (!this.reader) {
        const context = this.getUIContext().getHostContext();
        if (!context) return;
        const bytes = await context.resourceManager.getRawFileContent('finance-query.js');
        this.reader = util.TextDecoder.create('utf-8').decodeToString(bytes);
      }
      if (id !== this.revision || !acceptsFinancePage(this.web.getUrl(), kind)) return;
      const args = [id.toString(), JSON.stringify(kind), this.page.toString(), FINANCE_PAGE_SIZE.toString(), this.year.toString()];
      const reply = financeReply(await this.web.runJavaScript(this.reader + '\n(' + args.join(',') + ')'));
      if (id !== this.revision || !this.active()) return;
      if (reply === 'waiting') {
        this.timer = setTimeout(() => { void this.read(id); }, 350);
        return;
      }
      if (reply === 'login') {
        this.stop();
        this.phase = 'web';
        return;
      }
      if (!reply.startsWith('data:')) {
        this.fail(reply === 'denied' ? '校方未授权本次查询' :
          reply === 'expired' ? '财务登录已过期，请重新登录' :
            reply === 'mismatch' ? '财务账号已变化，请重新登录' : '未能读取财务记录，请重试或查看官网');
        return;
      }
      const raw = reply.slice(5);
      this.records = kind === 'tuition' ? parseTuition(raw) : parseFinanceGrid(raw, kind);
      this.stop();
      this.phase = 'records';
    } catch (_) {
      if (id === this.revision) this.fail('未能识别校方返回的记录，请重试或查看官网');
    }
  }

  private webFailure(code: number): void {
    if (!this.active()) return;
    this.fail(code === 403 ? '校方未授权本次查询' : code === 401 ? '财务登录已过期，请重新登录' : '校方页面加载失败，请检查网络');
  }

  @Builder
  private directory() {
    Scroll() {
      Column() {
        ForEach(this.sections, (section: FinanceSection, index: number) => {
          Text(section.title).fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurfaceVariant).width('100%')
            .padding({ top: index > 0 ? HitaDesign.spaceLg : HitaDesign.spaceXs, left: HitaDesign.space2xs, bottom: HitaDesign.spaceXs })
          Column() {
            ForEach(section.items, (item: FinanceService, index: number) => {
              HitaListRow({ title: item.title, showIcon: false, divider: index > 0, onTap: () => this.open(item) })
            }, (item: FinanceService) => item.title)
          }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
        }, (section: FinanceSection) => section.title)
      }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.bottom + HitaDesign.spaceLg })
    }.width('100%').height('100%').align(Alignment.Top)
  }

  @Builder
  private results() {
    Scroll(this.list) {
      Column({ space: HitaDesign.spaceMd }) {
        if (this.service.kind === 'history') {
          Row() {
            HitaButton({ label: '上一年', fitContent: true, disabled: this.year <= 2015,
              variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.controlHeight,
              onTap: () => { this.year--; this.query(1); } })
            Text(this.year.toString() + '年').fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
              .fontColor(HitaColors.onSurface)
            HitaButton({ label: '下一年', fitContent: true, disabled: this.year >= this.currentYear,
              variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.controlHeight,
              onTap: () => { this.year++; this.query(1); } })
          }.width('100%').justifyContent(FlexAlign.SpaceBetween)
        }
        if (this.records.length === 0) {
          Text(this.page === 1 ? '暂无相关记录' : '已无更多记录')
            .fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant).margin({ top: HitaDesign.spaceLg })
        } else {
          Column() {
            ForEach(this.records, (item: FinanceRecord, index: number) => {
              HitaListRow({ title: item.title, subtitle: item.date, detail: item.status, value: item.amount,
                showIcon: false, divider: index > 0, accessory: HitaRowAccessory.DISCLOSURE,
                expanded: this.expanded === index, onTap: () => { this.expanded = this.expanded === index ? -1 : index; } })
              if (this.expanded === index) {
                Column({ space: HitaDesign.spaceXs }) {
                  ForEach(item.details, (field: FinanceField) => {
                    Row({ space: HitaDesign.spaceSm }) {
                      Text(field.label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                      Text(field.value).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
                        .layoutWeight(1).textAlign(TextAlign.End)
                    }.width('100%').alignItems(VerticalAlign.Top)
                  }, (field: FinanceField) => field.label)
                }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.inset })
              }
            }, (item: FinanceRecord, index: number) => item.id + ':' + index)
          }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
        }
        if (this.service.kind !== 'tuition' && (this.page > 1 || this.records.length >= FINANCE_PAGE_SIZE)) {
          Row({ space: HitaDesign.spaceSm }) {
            HitaButton({ label: '上一页', fitContent: true, disabled: this.page === 1, variant: HitaButtonVariant.SECONDARY,
              buttonHeight: HitaDesign.controlHeight, onTap: () => this.query(this.page - 1) })
            Text(this.page.toString()).fontColor(HitaColors.onSurfaceVariant).fontSize(HitaDesign.body)
            HitaButton({ label: '下一页', fitContent: true, disabled: this.records.length < FINANCE_PAGE_SIZE,
              variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.controlHeight, onTap: () => this.query(this.page + 1) })
          }
        }
      }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.bottom + HitaDesign.spaceLg })
    }.width('100%').height('100%').align(Alignment.Top)
  }

  @Builder
  private website(controller: webview.WebviewController) {
    Web({ src: this.initialUrl, controller: controller, incognitoMode: true })
      .width('100%').height('100%').visibility(this.phase === 'web' ? Visibility.Visible : Visibility.Hidden)
      .fileAccess(false).domStorageAccess(true).javaScriptAccess(true).mixedMode(MixedMode.None)
      .onConsole(() => true)
      .javaScriptOnDocumentStart([{ script: "if(location.origin==='https://trust.hitsz.edu.cn' && " +
        "location.pathname==='/portal/shortcut.html'){" + EasWebLoginController.FORCE_WEB_MODE_SCRIPT + '}', scriptRules: [TRUST] }])
      .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
        if (!request.isMainFrame() || controller !== this.web) return false;
        const url = request.getRequestUrl();
        if (url === 'about:blank' || /^https:\/\/(?:[\w-]+\.)*(?:hitsz|hit)\.edu\.cn(?::(?:443|8333))?\//i.test(url)) return false;
        if (this.active()) this.fail('请在校方官网继续操作');
        return true;
      })
      .onPageBegin((event) => { if (this.web === controller && event) this.begin(event.url); })
      .onPageEnd((event) => { if (this.web === controller && event) this.end(event.url); })
      .onHttpErrorReceive((event) => {
        if (this.web === controller && event?.request.isMainFrame()) this.webFailure(event.response.getResponseCode());
      })
      .onErrorReceive((event) => {
        if (this.web === controller && event?.request.isMainFrame() && !/ABORTED/i.test(event.error.getErrorInfo())) {
          this.webFailure(0);
        }
      })
      .onRenderExited(() => { if (this.web === controller) this.webFailure(0); })
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => { if (!this.onBackPress()) this.getUIContext().getRouter().back(); } })
          Text(this.service.title || '财务查询').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.phase !== 'menu') {
            HeaderActionButton({ label: '官网', onTap: () => this.open(new FinanceService(this.service.title, this.source)) })
            if (this.phase === 'records' || this.phase === 'web') {
              HeaderActionButton({ label: '刷新', onTap: () => this.query(this.page) })
            }
          }
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Stack() {
        if (this.webCreated) {
          this.website(this.web)
        }
        if (this.phase === 'menu') {
          this.directory()
        } else if (this.phase === 'loading') {
          LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl)
        } else if (this.phase === 'records') {
          this.results()
        } else if (this.phase === 'failed') {
          Column({ space: HitaDesign.spaceMd }) {
            Text(this.failure).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant).textAlign(TextAlign.Center)
            HitaButton({ label: '重试', fitContent: true, onTap: () => this.query(this.page) })
            if (this.service.kind === 'tuition') {
              HitaButton({ label: this.source === TUITION_DIRECT ? '通过 WebVPN 查询' : '校内直连',
                variant: HitaButtonVariant.SECONDARY, fitContent: true, onTap: () => {
                  this.source = this.source === TUITION_DIRECT ? TUITION_VPN : TUITION_DIRECT;
                  this.query(1);
                } })
            }
          }.padding(HitaDesign.inset)
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%').padding({ top: this.top }).backgroundColor($r('app.color.hita_page'))
  }
}

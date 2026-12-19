import { DEBUG } from 'BuildProfile';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasWebLoginController } from '../feature/eas/webLogin/EasWebLoginController';
import { BenbuSpending, spendingScript, parseSpending, spendingError } from '../feature/portal/BenbuSpending';
import { EasCampus } from '../feature/eas/EasSession';
import { BENBU_PORTAL_HOME, BENBU_CARD_SCRIPT, BENBU_CARD_URL,
  isBenbuHome, isBenbuCardPage, normalizeBalanceReply, parseBenbuCard } from '../feature/portal/BenbuCard';
import { CampusPortal } from '../feature/portal/CampusPortal';
import { webview } from '@kit.ArkWeb';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HitaButton } from '../common/components/HitaButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasSessionStore, EAS_SESSION_REVISION_KEY } from '../feature/eas/EasSessionStore';
import { CARD_LOGIN, CampusCardClient, CardBalance, ShenzhenSpending, portalCallback } from '../feature/portal/CampusCard';

@Entry
@Component
struct CampusCardPage {
  @StorageProp('hita_status_bar_vp') topInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') bottomInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('reset') revision: number = 0;
  @State phase: string = 'loading';
  @State card: CardBalance | undefined = undefined;
  @State errorText: string = '';
  @State privateLogin: boolean = false;
  @State benbu: boolean = false;
  @State balanceHint: string = '';
  @State offerDetail: boolean = false;
  private manualBalance: boolean = false;
  private openedDetail: boolean = false;
  @State shenzhenSpending: ShenzhenSpending | undefined = undefined;
  @State deadline: number = -1;
  @State portalVisible: boolean = false;
  @State trendDays: number[] = [];
  @State trendBusy: boolean = false;
  @State selectedDay: number = 6;
  private trendTime: number = 0;
  private trendRevision: number = 0;
  private readTimer: number = -1;
  private pageRevision: number = 0;
  @State spending: BenbuSpending | undefined = undefined;
  @State spendingMessage: string = '';
  @State spendingBusy: boolean = false;
  private spendingRevision: number = 0;
  private spendingTimer: number = -1;
  private spendingDeadline: number = -1;
  private controller = new webview.WebviewController();
  private client = new CampusCardClient();
  private studentId: string = '';
  private generation: number = 0;

  aboutToAppear(): void {
    this.reset();
  }

  aboutToDisappear(): void {
    this.trendRevision++;
    this.trendDays = [];
    this.stopSpending();
    this.spending = undefined;
    this.shenzhenSpending = undefined;
    this.stopCardRead();
    this.generation++;
    this.client = new CampusCardClient();
    this.card = undefined;
  }

  private async reset(): Promise<void> {
    this.trendRevision++;
    this.trendDays = [];
    this.stopSpending();
    this.spending = undefined;
    this.shenzhenSpending = undefined;
    this.stopCardRead();
    const attempt = ++this.generation;
    this.phase = 'loading';
    this.card = undefined;
    this.client = new CampusCardClient();
    const session = await EasSessionStore.getInstance().loadPreferred();
    if (attempt !== this.generation) return;
    if (!session || !CampusPortal.canUseCampusCard(session)) {
      this.studentId = '';
      this.phase = 'blocked';
      return;
    }

    this.openedDetail = false;
    this.benbu = session.campus === EasCampus.BENBU;
    this.portalVisible = false;
    if (this.benbu) EasWebLoginController.configureWebCookies();
    this.studentId = session.stuId.trim();
    // Use the same Web profile as teaching sign-in. Keep an isolated retry for switching accounts.
    this.controller = new webview.WebviewController();
    this.phase = 'login';
  }

  private stopCardRead(): void {
    this.pageRevision++;
    if (this.deadline !== -1) clearTimeout(this.deadline);
    this.deadline = -1;
    this.balanceHint = '';
    this.offerDetail = false;
    if (this.readTimer !== -1) clearTimeout(this.readTimer);
    this.readTimer = -1;
  }

  private openBenbuDetail(): void {
    this.stopCardRead();
    try {
      this.openedDetail = true;
      this.controller.loadUrl(BENBU_CARD_URL);
    } catch (_) {
      this.errorText = '无法打开校园卡详情，请重新登录门户';
      this.phase = 'failed';
    }
  }

  private startBalanceRead(delay: number, manual: boolean = false): void {
    this.stopCardRead();
    this.manualBalance = manual;

    const revision = this.pageRevision;
    this.readTimer = setTimeout(() => {
      void this.readBenbuCard(revision, 40);
    }, delay);
  }

  private showBalanceError(message: string): void {
    this.stopCardRead();
    this.offerDetail = true;
    if (this.manualBalance) this.balanceHint = message;
  }

  private async readBenbuCard(revision: number, remaining: number): Promise<void> {
    if (revision !== this.pageRevision || !this.benbu || this.phase !== 'login') return;
    let raw: string = '';
    try {
      const url = this.controller.getUrl();
      if (isBenbuHome(url)) {
        if (!this.openedDetail || this.manualBalance) this.openBenbuDetail();
        else this.showBalanceError('门户未能进入校园卡详情，请重试');
        return;
      }
      if (!isBenbuCardPage(url)) {
        if (!/^https:\/\/i\.hit\.edu\.cn(?::443)?\//.test(url)) return;
      } else {
        if (this.deadline === -1) {
          if (this.manualBalance) this.balanceHint = '正在查询校园卡余额…';
          this.deadline = setTimeout(() => {
            if (revision === this.pageRevision) this.showBalanceError('余额查询超时，请重试');
          }, 12000);
        }
        raw = normalizeBalanceReply(await this.controller.runJavaScript(BENBU_CARD_SCRIPT));
        if (revision !== this.pageRevision) return;
        if (!isBenbuCardPage(this.controller.getUrl())) raw = '';
      }
    } catch (_) {
      raw = '';
    }
    if (revision !== this.pageRevision) return;
    try {
      const result = parseBenbuCard(raw, this.studentId);
      if (result) {
        this.stopCardRead();
        this.card = result;
        this.phase = 'ready';
        this.loadSpending();
        return;
      }
    } catch (error) {
      this.stopCardRead();
      this.errorText = (error as Error).message;
      this.phase = 'failed';
      return;
    }
    if (remaining === 0) {
      this.showBalanceError('暂未读到余额，请重试或查看校园卡详情');
      return;
    }
    this.readTimer = setTimeout(() => {
      void this.readBenbuCard(revision, remaining - 1);
    }, 300);
  }

  private stopSpending(): void {
    this.spendingRevision++;
    clearTimeout(this.spendingTimer);
    clearTimeout(this.spendingDeadline);
    this.spendingBusy = false;
  }

  private loadSpending(): void {
    this.trendRevision++;
    this.trendDays = [];
    this.stopSpending();
    this.spending = undefined;
    this.shenzhenSpending = undefined;
    this.trendTime = Date.now();
    this.selectedDay = 6;
    this.spendingMessage = '';
    this.spendingBusy = true;
    const revision = this.spendingRevision;
    if (!this.benbu) {
      void this.loadTrend();
      void this.loadShenzhenSpending(revision);
      return;
    }
    this.spendingDeadline = setTimeout(() => {
      if (revision === this.spendingRevision) {
        this.spendingMessage = '等待门户返回统计结果超时';
        this.stopSpending();
      }
    }, 30000);
    void this.pollSpending(revision);
  }

  private async loadTrend(): Promise<void> {
    const revision = ++this.trendRevision;
    this.trendBusy = true;
    try {
      const amounts = await this.client.trend(this.trendTime, () => revision === this.trendRevision);
      if (revision === this.trendRevision) this.trendDays = amounts;
    } catch (_) {
      if (revision === this.trendRevision) this.trendDays = [];
    } finally {
      if (revision === this.trendRevision) this.trendBusy = false;
    }
  }

  private async loadShenzhenSpending(revision: number): Promise<void> {
    try {
      const result = await this.client.spending();
      if (revision !== this.spendingRevision) return;
      this.shenzhenSpending = result;
    } catch (error) {
      if (revision !== this.spendingRevision) return;
      this.spendingMessage = (error as Error).message || '消费汇总加载失败';
    }
    this.stopSpending();
  }

  private async pollSpending(revision: number): Promise<void> {
    if (revision !== this.spendingRevision) return;
    try {
      const raw = normalizeBalanceReply(await this.controller.runJavaScript(spendingScript(revision)));
      if (revision !== this.spendingRevision) return;
      if (!raw) {
        this.spendingTimer = setTimeout(() => { void this.pollSpending(revision); }, 350);
        return;
      }
      this.spending = parseSpending(raw);
      if (this.spending) this.trendDays = this.spending.daily;
      else this.spendingMessage = spendingError(raw);
    } catch (_) {
      if (revision !== this.spendingRevision) return;
      this.spendingMessage = '门户页面未就绪，请刷新校园卡';
    }
    this.stopSpending();
  }

  private reportPage(stage: string, url: string): void {
    if (!DEBUG || !this.benbu) return;
    const kind = isBenbuHome(url) ? 'home' : isBenbuCardPage(url) ? 'card' :
      /^https:\/\/ids\.hit\.edu\.cn\//i.test(url) ? 'auth' : 'other';
    hilog.info(0, 'HitaCard', '%{public}s %{public}s', stage, kind);
  }

  private handleNavigation(target: string): boolean {
    if (this.benbu) return false;
    const ticket = portalCallback(target);
    if (!ticket) return false;
    if (this.phase === 'login') void this.refresh(ticket);
    return true;
  }

  private async refresh(ticket: string = ''): Promise<void> {
    const attempt = ++this.generation;
    this.stopSpending();
    this.trendRevision++;
    const client = this.client;
    this.phase = 'loading';
    try {
      if (ticket) await client.login(ticket);
      if (attempt !== this.generation) return;
      const result = await client.balance(this.studentId);
      if (attempt !== this.generation) return;
      this.card = result;
      this.phase = 'ready';
      this.loadSpending();
    } catch (error) {
      if (attempt !== this.generation) return;
      this.errorText = (error as Error).message;
      this.phase = 'failed';
    }
  }

  @Builder
  spendValue(label: string, amount: string) {
    Column({ space: HitaDesign.spaceXs }) {
      Text(label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text(amount ? '¥ ' + amount : '—').fontSize(HitaDesign.title).fontWeight(FontWeight.Bold).fontColor(HitaColors.onSurface)
    }.layoutWeight(1).alignItems(HorizontalAlign.Start)
  }

  private dayLabel(index: number): string {
    if (index === 6) return '今天';
    const date = new Date(this.trendTime + 28800000 - (6 - index) * 86400000);
    return (date.getUTCMonth() + 1) + '/' + date.getUTCDate();
  }

  private barHeight(cents: number): number {
    const max = this.trendDays.reduce((a: number, b: number) => Math.max(a, b), 1);
    return cents === 0 ? 2 : Math.max(HitaDesign.space2xs, cents * 96 / max);
  }

  @Builder
  trendChart() {
    Column({ space: HitaDesign.spaceSm }) {
      Row() {
        Text('近七天消费趋势').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface)
        Blank()
        if (this.trendDays.length === 7) {
          Text(this.dayLabel(this.selectedDay) + '  ¥ ' + (this.trendDays[this.selectedDay] / 100).toFixed(2))
            .fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
        }
      }.width('100%')
      if (this.trendBusy) {
        Text('正在加载消费趋势…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      } else if (this.trendDays.length === 7) {
        Row() {
          ForEach(this.trendDays, (cents: number, index: number) => {
            Column({ space: HitaDesign.spaceXs }) {
              Blank()
              Row().width('52%').height(this.barHeight(cents)).borderRadius(HitaDesign.radiusSm)
                .backgroundColor(HitaColors.primary)
                .opacity(this.selectedDay === index ? 1 : 0.35)
              Text(this.dayLabel(index)).fontSize(HitaDesign.caption).maxLines(1)
                .fontColor(this.selectedDay === index ? HitaColors.primary : HitaColors.onSurfaceVariant)
            }.layoutWeight(1).height(136).accessibilityText(this.dayLabel(index) + '消费' + (cents / 100).toFixed(2) + '元')
            .onClick(() => { this.selectedDay = index; })
          }, (cents: number, index: number) => index + '-' + cents)
        }.width('100%')
      } else {
        Row() {
          Text('消费明细暂不可用').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).layoutWeight(1)
          HitaButton({ label: '重试', fitContent: true, onTap: () => { void this.loadTrend(); } })
        }.width('100%')
      }
    }.width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
    .alignItems(HorizontalAlign.Start).padding(HitaDesign.spaceMd)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => this.getUIContext().getRouter().back() })
          Text(this.phase === 'login' ? (this.benbu ? '本部校园门户' : '深圳综合信息门户') : '校园卡')
            .fontSize(HitaDesign.section).fontWeight(FontWeight.Bold)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          if (this.benbu && this.phase === 'login' && !this.portalVisible) {
            HeaderActionButton({ label: '刷新', onTap: () => {
              try {
                this.controller.refresh();
              } catch (_) {
                void this.reset();
              }
            } })
          } else if (this.benbu && this.phase === 'login') {
            if (this.offerDetail && !this.balanceHint) {
              HeaderActionButton({ label: '查看详情', onTap: () => this.openBenbuDetail() })
            }
            HeaderActionButton({ label: '查看余额', onTap: () => this.startBalanceRead(0, true) })
          } else if (this.phase === 'ready') {
            HeaderActionButton({ label: '刷新', onTap: () => {
              if (this.benbu) void this.reset();
              else void this.refresh();
            } })
          }
        }
        .width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      if (this.phase === 'login' || (this.benbu && this.phase === 'ready')) {
        if (this.benbu && this.balanceHint) {
          Row({ space: HitaDesign.spaceSm }) {
            Text(this.balanceHint).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface).layoutWeight(1)
            if (this.deadline === -1) {
              HitaButton({ label: '查看详情', fitContent: true, onTap: () => this.openBenbuDetail() })
            }
          }.width('100%').padding(HitaDesign.inset)
        }
        Web({ src: this.benbu ? BENBU_PORTAL_HOME : CARD_LOGIN, controller: this.controller, incognitoMode: this.privateLogin })
          .visibility(this.phase === 'ready' ? Visibility.None : Visibility.Visible)
          .width('100%').layoutWeight(1).javaScriptAccess(true).domStorageAccess(true)
          .multiWindowAccess(this.benbu)
          .allowWindowOpenMethod(this.benbu)
          .onHttpErrorReceive((event) => {
            if (DEBUG && this.benbu && event) {
              this.reportPage('http-' + event.response.getResponseCode(), event.request.getRequestUrl());
            }
          })
          .onConsole((event) => {
            if (DEBUG && this.benbu && event) {
              const category = /TypeError|ReferenceError|SyntaxError|SecurityError|QuotaExceededError|NetworkError|Failed to fetch|Content Security Policy|CORS|ERR_[A-Z_]+/.exec(event.message.getMessage());
              if (category) hilog.info(0, 'HitaCard', 'web %{public}s', category[0]);
            }
            return true;
          })
          .onWindowNew((event) => {
            if (event) this.reportPage('popup', event.targetUrl ?? '');
            if (!this.benbu || this.phase !== 'login' || !event?.targetUrl) return;
            if (/^https:\/\/(?:ids|i)\.hit\.edu\.cn(?::443)?\//i.test(event.targetUrl)) {
              try {
                this.controller.loadUrl(event.targetUrl);
              } catch (_) {
                this.errorText = '无法打开认证页面，请重新登录门户';
                this.phase = 'failed';
              }
            }
          })
          .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
            return request.isMainFrame() && this.handleNavigation(request.getRequestUrl());
          })
          .onPageBegin((event) => {
            if (this.phase !== 'login') return;
            this.stopCardRead();
            this.portalVisible = false;
            if (event) {
              this.reportPage('begin', event.url);
              if (/^https:\/\/ids\.hit\.edu\.cn\//.test(event.url)) this.openedDetail = false;
            }
            if (event && !this.benbu) this.handleNavigation(event.url);
          })
          .onPageEnd((event) => {
            if (!event || this.phase !== 'login') return;
            if (this.benbu) {
              this.reportPage('end', event.url);
              this.portalVisible = isBenbuHome(event.url) || isBenbuCardPage(event.url);
              if (this.portalVisible) this.startBalanceRead(isBenbuHome(event.url) ? 1500 : 300);
            } else {
              this.handleNavigation(event.url);
            }
          })
          .onErrorReceive((event) => {
            if (this.phase === 'login' && event?.request.isMainFrame()) {
              this.stopCardRead();
              this.errorText = '门户页面加载失败，请检查网络后重试';
              this.phase = 'failed';
            }
          })
      }
      if (this.phase === 'ready' && this.card) {
        Scroll() {
          Column({ space: HitaDesign.spaceMd }) {
            Column({ space: HitaDesign.spaceSm }) {
              Row() {
                Text('校园卡余额（元）').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                Blank()
                Text(this.card.status).fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
              }.width('100%')
              Text('¥ ' + this.card.amount).fontSize(HitaDesign.display)
                .fontWeight(FontWeight.Bold).fontColor(HitaColors.onSurface)
              if (this.card.processedAt) {
                Text('入账时间  ' + this.card.processedAt).fontSize(HitaDesign.caption)
                  .fontColor(HitaColors.onSurfaceVariant)
              }
            }
            .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
            .alignItems(HorizontalAlign.Start).padding(HitaDesign.spaceLg)
            .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
            Column({ space: HitaDesign.spaceSm }) {
              Text('消费统计').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
                .fontColor(HitaColors.onSurface)
              if (this.spendingBusy) {
                Text('正在加载消费统计…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              } else if (this.shenzhenSpending) {
                Row() {
                  this.spendValue('昨日消费', this.shenzhenSpending.yesterday)
                  this.spendValue('本周消费', this.shenzhenSpending.week)
                }.width('100%')
                Row() {
                  this.spendValue('本月消费', this.shenzhenSpending.month)
                }.width('100%')
              } else if (this.spending) {
                if (this.spending.skipped > 0) {
                  Text('仅统计已识别消费，另有 ' + this.spending.skipped + ' 笔未计入')
                    .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                }
                Row() {
                  this.spendValue('今日消费', this.spending.today)
                  this.spendValue('昨日消费', (this.spending.daily[5] / 100).toFixed(2))
                }.width('100%')
                Row() {
                  this.spendValue('本周消费', this.spending.week)
                  this.spendValue('本月消费', this.spending.month)
                }.width('100%')
                Text(this.spending.count === 0 ? '近七天暂无消费' :
                  '近七天共 ' + this.spending.count + ' 笔，合计 ¥ ' + this.spending.total)
                  .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              } else {
                Row() {
                  Text(this.spendingMessage).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                    .layoutWeight(1)
                  HitaButton({ label: '重试', fitContent: true, onTap: () => this.loadSpending() })
                }.width('100%')
              }
            }
            .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
            .alignItems(HorizontalAlign.Start).padding(HitaDesign.spaceLg)
            .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
            if (!this.benbu || this.spending) {
              this.trendChart()
            }
          }.width('100%').padding({ top: HitaDesign.spaceMd, bottom: HitaDesign.spaceLg })
        }.layoutWeight(1).width('100%').align(Alignment.Top)
      } else if (this.phase !== 'login') {
        Column({ space: HitaDesign.spaceMd }) {
          if (this.phase === 'loading') {
            LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
            Text('正在查询校园卡余额…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          } else if (this.phase === 'failed') {
            Text(this.errorText).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
            HitaButton({ label: '重新登录门户', fitContent: true, onTap: () => {
              this.privateLogin = true;
              void this.reset();
            } })
          } else {
            Text('请先登录本部或深圳校区教务').fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
          }
        }.layoutWeight(1).justifyContent(FlexAlign.Center)
      }
    }
    .width('100%').height('100%').backgroundColor($r('app.color.hita_page'))
    .padding({ top: this.topInset, bottom: this.bottomInset })
  }
}

import { WEIHAI_CARD_LOGIN, isWeihaiCardPage, weihaiBalanceScript, weihaiBalanceResult } from '../feature/portal/WeihaiCard';
import { DEBUG } from 'BuildProfile';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { loginAssetResponse } from '../feature/eas/webLogin/LoginAssets';
import { EasWebLoginController } from '../feature/eas/webLogin/EasWebLoginController';
import { EasUserAgent } from '../feature/eas/webLogin/EasWebLoginConfig';
import { isPortalHomePage } from '../feature/eas/webLogin/EasWebLoginProbe';
import { BenbuSpending, spendingScript, parseSpending, spendingError } from '../feature/portal/BenbuSpending';
import { EasCampus } from '../feature/eas/EasSession';
import { BENBU_PORTAL_HOME, BENBU_CARD_SCRIPT, BENBU_CARD_URL,
  isBenbuHome, isBenbuCardPage, normalizeBalanceReply, parseBenbuCard } from '../feature/portal/BenbuCard';
import { CampusPortal } from '../feature/portal/CampusPortal';
import { PortalBrowser } from '../feature/portal/PortalBrowser';
import { webview, WebNetErrorList } from '@kit.ArkWeb';
import { HeaderBackButton, HeaderHomeButton, homeButtonTransition } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HeaderFadeMask } from '../common/components/HeaderFadeMask';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaTag } from '../common/components/HitaTag';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { CompatibleLightModifier } from '../common/theme/CompatibleLightModifier';
import { HeaderFade } from '../common/theme/HeaderFade';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasSessionStore, EAS_SESSION_REVISION_KEY } from '../feature/eas/EasSessionStore';
import { canReachCardPortal, cardVPNTarget, currentCardAccount, ShenzhenCardWebVPN, silentCardTicket,
  watchCardNetwork } from '../feature/portal/ShenzhenCardLogin';
import { CARD_ACCOUNT_MISMATCH, CARD_LOGIN, CARD_LOGIN_REQUIRED, CARD_NETWORK_ERROR, CARD_REFRESH_FAILED, CARD_VPN_LOGIN,
  CARD_VPN_NETWORK_ERROR, CARD_VPN_PORTAL, CARD_VPN_REQUIRED, CampusCardClient,
  CardBalance, ShenzhenBills, ShenzhenSpending, portalCallback, shanghaiTime,
  todayBillsPending } from '../feature/portal/CampusCard';
import { CARD_HALL_BRIDGE, CARD_HALL_ORIGIN, CARD_HALL_SCRIPT, CARD_HALL_URL,
  ShenzhenCardHallSession } from '../feature/portal/ShenzhenCardHall';
import { CardTransaction, HistoryRange, HistoryView, LedgerCheckpoint, ShenzhenLedger } from '../feature/portal/ShenzhenLedger';
import { ShenzhenLedgerStore } from '../feature/portal/ShenzhenLedgerStore';
import { ShenzhenCardHistory } from '../feature/portal/ShenzhenCardHistory';

const CARD_TEXT_INSET: Padding = { left: HitaDesign.spaceLg, right: HitaDesign.spaceLg };

@Entry
@Component
struct CampusCardPage {
  @StorageProp('hita_status_bar_vp') topInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') bottomInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('reset') revision: number = 0;
  private pageScroller: Scroller = new Scroller();
  private browser: PortalBrowser = new PortalBrowser(PortalBrowser.CARD);
  @State fadeOpacity: number = 0;
  @State phase: string = 'loading';
  @State card: CardBalance | undefined = undefined;
  @State errorText: string = '';
  @State portalAction: string = '';
  @State privateLogin: boolean = false;
  @State cardWebVPN: boolean = false;
  private canRetryRoute: boolean = false;
  private stopNetworkWatch?: () => void;
  private pageHidden: boolean = false;
  private routeRevision: number = 0;
  private webModeApplied: boolean = false;
  private resumedPortal: boolean = false;
  @State campus: EasCampus | undefined = undefined;
  @State balanceHint: string = '';
  @State offerDetail: boolean = false;
  private manualBalance: boolean = false;
  private openedDetail: boolean = false;
  @State shenzhenSpending: ShenzhenSpending | undefined = undefined;
  @State deadline: number = -1;
  @State portalVisible: boolean = false;
  @State hallMounted: boolean = false;
  @State hallVisible: boolean = false;
  @State loginAttempt: number = 0;
  @State loginPending: boolean = false;
  private loginTimer: number = -1;
  private loginUrl: string = '';
  private ledger: ShenzhenLedger | undefined = undefined;
  private ledgerStore: ShenzhenLedgerStore | undefined = undefined;
  @State history: HistoryView | undefined = undefined;
  @State localBalance: string = '';
  @State historyError: string = '';
  @State memoryOnly: boolean = false;
  @State trendDays: number[] = [];
  @State trendBusy: boolean = false;
  @State trendMessage: string = '';
  @State balanceBusy: boolean = false;
  @State todayPending: boolean = false;
  @State latestBillDay: string = '';
  @State selectedDay: number = 6;
  private trendTime: number = 0;
  private trendRevision: number = 0;
  private readTimer: number = -1;
  private benbuAuthPage: boolean = false;
  private pageRevision: number = 0;
  @State spending: BenbuSpending | undefined = undefined;
  @State spendingMessage: string = '';
  @State spendingBusy: boolean = false;
  private spendingRevision: number = 0;
  private spendingTimer: number = -1;
  private spendingDeadline: number = -1;
  private controller = new webview.WebviewController();
  private hallController = new webview.WebviewController();
  private hallSession = new ShenzhenCardHallSession(this.hallController);
  private hallOpening: boolean = false;
  private client = new CampusCardClient();
  private studentId: string = '';
  private sessionGeneration: number = 0;
  private generation: number = 0;

  aboutToAppear(): void {
    this.pageHidden = false;
    this.reset();
  }

  onPageShow(): void {
    if (!this.pageHidden) return;
    this.pageHidden = false;
    if (this.campus !== EasCampus.SHENZHEN) return;
    if (this.browser.takeHomeRequest(this.getUIContext())) this.pageScroller.scrollEdge(Edge.Top);
    this.startNetworkWatch();
    void this.recheckCardRoute();
  }

  onPageHide(): void {
    this.pageHidden = true;
    this.stopCardNetwork();
  }

  aboutToDisappear(): void {
    this.onPageHide();
    this.hallSession.dispose();
    this.hallOpening = false;
    this.stopLoginWait();
    this.clearSpending();
    this.stopCardRead();
    this.generation++;
    this.client = new CampusCardClient();
    this.card = undefined;
  }

  private async reset(): Promise<void> {
    if (this.hallMounted || this.hallOpening) {
      this.hallSession.dispose();
      this.hallOpening = false;
      this.hallVisible = false;
      this.hallMounted = false;
      this.hallController = new webview.WebviewController();
      this.hallSession = new ShenzhenCardHallSession(this.hallController);
    }
    this.stopCardNetwork();
    this.stopLoginWait();
    this.clearSpending();
    this.benbuAuthPage = false;
    this.fadeOpacity = 0;
    this.ledger = undefined;
    this.ledgerStore = undefined;
    this.history = undefined;
    this.localBalance = '';
    this.historyError = '';
    this.memoryOnly = false;
    this.errorText = '';
    this.portalAction = '';
    this.loginAttempt = 0;
    this.cardWebVPN = false;
    this.canRetryRoute = false;
    this.campus = undefined;
    this.balanceBusy = false;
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
    this.campus = session.campus;
    if (this.campus === EasCampus.SHENZHEN) this.privateLogin = false;
    this.portalVisible = false;
    EasWebLoginController.configureWebCookies();
    this.studentId = session.stuId.trim();
    this.sessionGeneration = session.sessionGeneration;
    const direct = this.campus === EasCampus.SHENZHEN ? canReachCardPortal() : undefined;
    if (this.studentId && this.sessionGeneration > 0) {
      const ledger = new ShenzhenLedger();
      const store = new ShenzhenLedgerStore(this.studentId, this.sessionGeneration, session.campus);
      try {
        await store.open(this.getUIContext().getHostContext() as common.Context, ledger);
        if (attempt !== this.generation) return;
        this.ledgerStore = store;
      } catch (_) {
        if (attempt !== this.generation) return;
        this.memoryOnly = true;
      }
      this.ledger = ledger;
      if (this.campus === EasCampus.SHENZHEN && ledger.state) {
        this.card = ledger.state.card;
        this.localBalance = shanghaiTime(ledger.state.balanceAt).slice(0, 16);
        this.showLedger();
        this.balanceBusy = true;
        this.phase = 'ready';
      }
    }
    if (this.campus === EasCampus.WEIHAI) {
      const cached = this.ledger?.state;
      if (cached) {
        this.card = cached.card;
        this.localBalance = shanghaiTime(cached.balanceAt).slice(0, 16);
      }
      this.openWeihaiCard(!this.studentId);
      return;
    }
    if (this.campus === EasCampus.BENBU) {
      this.controller = new webview.WebviewController();
      this.showPortal(attempt);
      return;
    }
    if (this.campus !== EasCampus.SHENZHEN) {
      this.phase = 'blocked';
      return;
    }
    const reachable = await direct;
    if (attempt !== this.generation) return;
    this.cardWebVPN = !reachable;
    this.balanceBusy = false;
    this.bindShenzhenCard();
    this.startNetworkWatch();
    if (this.studentId && this.sessionGeneration > 0) {
      await this.refresh('', true);
    } else {
      this.portalAction = '登录门户';
      this.phase = 'ready';
    }
  }

  private bindShenzhenCard(): void {
    const gateway = this.cardWebVPN ? new ShenzhenCardWebVPN(this.privateLogin) : undefined;
    this.client = new CampusCardClient(gateway);
    if (!this.studentId || !this.sessionGeneration) return;
    const isolated = this.privateLogin;
    this.client.bind(this.studentId, this.sessionGeneration, async () => {
      if (isolated) throw new Error(CARD_LOGIN_REQUIRED);
      return silentCardTicket(gateway);
    }, currentCardAccount, isolated);
  }

  private startNetworkWatch(): void {
    if (this.pageHidden || this.stopNetworkWatch || this.campus !== EasCampus.SHENZHEN) return;
    this.stopNetworkWatch = watchCardNetwork(() => { void this.recheckCardRoute(); });
  }

  private stopCardNetwork(): void {
    this.routeRevision++;
    this.stopNetworkWatch?.();
    this.stopNetworkWatch = undefined;
  }

  private async recheckCardRoute(): Promise<void> {
    if (this.pageHidden || this.campus !== EasCampus.SHENZHEN || this.privateLogin ||
      this.phase === 'login' || !this.studentId || !this.sessionGeneration) return;
    const revision = ++this.routeRevision;
    const attempt = this.generation;
    const vpn = !await canReachCardPortal();
    if (revision !== this.routeRevision || attempt !== this.generation) return;
    if (this.cardWebVPN === vpn && !this.errorText && !this.historyError) return;
    this.stopRouteRequests();
    this.selectCardRoute(vpn);
    await this.refresh('', true);
  }

  private selectCardRoute(vpn: boolean): void {
    this.cardWebVPN = vpn;
    this.loginAttempt = 0;
    this.portalAction = '';
    this.errorText = '';
    this.historyError = '';
    this.bindShenzhenCard();
  }

  private stopRouteRequests(): void {
    this.stopSpending();
    this.trendRevision++;
    this.trendBusy = false;
    this.balanceBusy = false;
  }

  // One retry budget covers the balance and all subsequent bill pages. Never replay a CAS ticket.
  private retryCardRoute(message: string): Promise<void> | undefined {
    if (!this.canRetryRoute || (message !== CARD_NETWORK_ERROR && message !== CARD_VPN_NETWORK_ERROR)) return undefined;
    this.canRetryRoute = false;
    this.stopRouteRequests();
    this.selectCardRoute(!this.cardWebVPN);
    return this.refresh('', false, true);
  }

  private reportCardRoute(stage: string): void {
    if (!DEBUG || this.campus !== EasCampus.SHENZHEN) return;
    hilog.info(0, 'HitaCard', 'Shenzhen %{public}s route=%{public}s', stage, this.cardWebVPN ? 'webvpn' : 'direct');
  }

  private openPortalLogin(): void {
    if (this.campus !== EasCampus.SHENZHEN || !this.portalAction || this.balanceBusy ||
      this.spendingBusy || this.trendBusy) return;
    this.stopLoginWait();
    if (this.portalAction === '切换门户账号' && !this.privateLogin) {
      this.privateLogin = true;
      this.bindShenzhenCard();
    }
    this.controller = new webview.WebviewController();
    this.showPortal(++this.generation);
  }

  private offerPortalLogin(message: string): boolean {
    if (this.campus !== EasCampus.SHENZHEN) return false;
    if (message === CARD_VPN_REQUIRED && this.cardWebVPN) this.portalAction = '登录 WebVPN';
    else if (message === CARD_LOGIN_REQUIRED) this.portalAction = '重新登录';
    else if (message === CARD_ACCOUNT_MISMATCH) this.portalAction = '切换门户账号';
    else return false;
    return true;
  }

  private showPortal(attempt: number): void {
    this.phase = 'login';
    if (this.campus === EasCampus.SHENZHEN) {
      this.loginAttempt = attempt;
      this.webModeApplied = false;
      this.resumedPortal = false;
      this.waitForLogin(attempt, this.cardWebVPN ? CARD_VPN_LOGIN : CARD_LOGIN);
    }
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
    if (revision !== this.pageRevision || this.campus !== EasCampus.BENBU || this.phase !== 'login') return;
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

  private clearSpending(): void {
    this.trendRevision++;
    this.trendBusy = false;
    this.trendDays = [];
    this.trendMessage = '';
    this.todayPending = false;
    this.latestBillDay = '';
    this.stopSpending();
    this.spending = undefined;
    this.shenzhenSpending = undefined;
    this.spendingMessage = '';
  }

  private loadSpending(entering: boolean = false): void {
    const now = Date.now();
    if (this.campus === EasCampus.SHENZHEN && this.ledger && this.card && this.client.canKeepHistory) {
      const state = this.ledger.state;
      this.historyError = '';
      this.spendingMessage = '';
      if (entering && state?.complete && !state.until && state.card.processedAt &&
        state.card.processedAt === this.card.processedAt && now >= state.updatedAt && now - state.updatedAt < 60000 &&
        shanghaiTime(now).slice(0, 10) === shanghaiTime(state.updatedAt).slice(0, 10)) {
        this.showLedger();
        return;
      }
      this.ledger.begin(this.card, now);
      this.spendingBusy = true;
      void this.syncLedger(this.ledger, ++this.spendingRevision);
      return;
    }
    // Without an account match only show live aggregates, never persist a ledger.
    this.history = undefined;
    const cached = this.campus === EasCampus.SHENZHEN && this.card ? this.client.cachedBills(now) : undefined;
    const keepSelection = cached && this.trendDays.length === 7;
    this.clearSpending();
    this.trendTime = now;
    if (!keepSelection) this.selectedDay = 6;
    this.spendingBusy = true;
    const revision = this.spendingRevision;
    if (this.campus === EasCampus.SHENZHEN) {
      if (cached) this.showBills(cached);
      if (entering && cached && this.client.cachedBills(now, true)) {
        this.stopSpending();
        return;
      }
      if (cached) this.spendingMessage = '上次查询 ' + this.client.cachedTime(now) + '，正在更新';
      void this.loadTrend();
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

  private showLedger(selection: HistoryView = this.history ?? new HistoryView()): void {
    if (!this.ledger) return;
    this.trendTime = Date.now();
    this.history = this.ledger.query(selection, this.trendTime);
    if (this.campus !== EasCampus.SHENZHEN) return;
    const bills = this.ledger.bills(this.trendTime);
    if (bills) this.showBills(bills);
  }

  private changeHistory(range: HistoryRange, year: number, month: number, page: number): void {
    const selected = new HistoryView();
    selected.range = range;
    selected.year = year;
    selected.month = month;
    selected.page = page;
    this.showLedger(selected);
  }

  private async syncLedger(ledger: ShenzhenLedger, revision: number): Promise<void> {
    const active = (): boolean => revision === this.spendingRevision && ledger === this.ledger;
    try {
      await ledger.sync(this.client, active, async (state: LedgerCheckpoint, rows: CardTransaction[]) => {
        if (!active()) return;
        this.showLedger();
        if (!this.ledgerStore) return;
        try {
          await this.ledgerStore.save(state, rows);
        } catch (_) {
          if (!active()) return;
          this.ledgerStore = undefined;
          this.memoryOnly = true;
        }
      });
      if (active()) this.reportCardRoute('sync-complete');
    } catch (error) {
      if (!active()) return;
      const retry = this.retryCardRoute((error as Error).message);
      if (retry) return retry;
      this.historyError = (error as Error).message || '交易明细同步失败';
      this.offerPortalLogin(this.historyError);
      this.reportCardRoute(this.portalAction ? 'sync-auth-required' : 'sync-failed');
    } finally {
      if (active()) this.stopSpending();
    }
  }

  private showBills(bills: ShenzhenBills): void {
    this.trendDays = bills.daily;
    this.shenzhenSpending = bills.summary;
    this.latestBillDay = bills.latestDay;
    this.todayPending = todayBillsPending(this.card?.processedAt ?? '', bills.latestDay, this.trendTime);
  }

  private async loadTrend(): Promise<void> {
    const revision = ++this.trendRevision;
    this.trendBusy = true;
    try {
      const bills = await this.client.trend(this.trendTime, () => revision === this.trendRevision);
      if (revision !== this.trendRevision) return;
      this.showBills(bills);
      this.spendingMessage = '';
      this.stopSpending();
    } catch (error) {
      if (revision !== this.trendRevision) return;
      const retry = this.retryCardRoute((error as Error).message);
      if (retry) return retry;
      if (this.offerPortalLogin((error as Error).message)) {
        this.errorText = (error as Error).message;
        this.stopSpending();
        return;
      }
      if (this.trendDays.length === 7) {
        this.spendingMessage = '刷新失败，显示上次结果';
        this.stopSpending();
        return;
      }
      this.trendMessage = (error as Error).message || '消费明细暂不可用';
      // getCountYkt can return placeholder zeros even when purchases exist.
      void this.loadShenzhenSpending(this.spendingRevision);
    } finally {
      if (revision === this.trendRevision) this.trendBusy = false;
    }
  }

  private async loadShenzhenSpending(revision: number): Promise<void> {
    try {
      const result = await this.client.spending();
      if (revision !== this.spendingRevision) return;
      if ([result.yesterday, result.week, result.month].some((value: string) => Number(value) > 0)) {
        this.shenzhenSpending = result;
      } else {
        this.spendingMessage = '门户汇总为零，暂时无法核对消费明细';
      }
    } catch (error) {
      if (revision !== this.spendingRevision) return;
      const retry = this.retryCardRoute((error as Error).message);
      if (retry) return retry;
      this.spendingMessage = (error as Error).message || '消费汇总加载失败';
      if (this.offerPortalLogin(this.spendingMessage)) this.errorText = this.spendingMessage;
    }
    this.stopSpending();
  }

  private async pollSpending(revision: number): Promise<void> {
    if (revision !== this.spendingRevision) return;
    try {
      const raw = normalizeBalanceReply(await this.controller.runJavaScript(spendingScript(revision, !!this.ledger)));
      if (revision !== this.spendingRevision) return;
      if (!raw) {
        this.spendingTimer = setTimeout(() => { void this.pollSpending(revision); }, 350);
        return;
      }
      this.spending = parseSpending(raw);
      if (this.spending) {
        this.trendDays = this.spending.daily;
        const ledger = this.ledger;
        if (ledger && this.card && this.spending.rows) {
          this.stopSpending();
          const token = this.spendingRevision;
          try {
            const batch = ledger.mergeMonth(this.card, this.spending.rows, Date.now());
            this.showLedger();
            if (this.ledgerStore && ledger.state) await this.ledgerStore.saveMonth(ledger.state, batch);
          } catch (_) {
            if (token === this.spendingRevision && ledger === this.ledger) {
              this.memoryOnly = true;
              this.historyError = '明细同步失败，请刷新重试';
            }
          }
          return;
        }
      } else {
        this.spendingMessage = spendingError(raw);
        if (this.campus === EasCampus.BENBU && this.ledger?.state) this.showLedger();
      }
    } catch (_) {
      if (revision !== this.spendingRevision) return;
      this.spendingMessage = '门户页面未就绪，请刷新校园卡';
    }
    this.stopSpending();
  }

  private reportPage(stage: string, url: string): void {
    if (!DEBUG || this.campus !== EasCampus.BENBU) return;
    const kind = isBenbuHome(url) ? 'home' : isBenbuCardPage(url) ? 'card' :
      /^https:\/\/ids\.hit\.edu\.cn\//i.test(url) ? 'auth' : 'other';
    hilog.info(0, 'HitaCard', '%{public}s %{public}s', stage, kind);
  }

  private stopLoginWait(): void {
    if (this.loginTimer !== -1) clearTimeout(this.loginTimer);
    this.loginTimer = -1;
    this.loginPending = false;
    this.loginUrl = '';
  }

  private isLoggingIn(attempt: number): boolean {
    return this.phase === 'login' && this.campus === EasCampus.SHENZHEN && attempt === this.generation;
  }

  private waitForLogin(attempt: number, url: string): void {
    if (!this.isLoggingIn(attempt)) return;
    this.loginUrl = url;
    // Redirects share one deadline. Once content is painted, allow unlimited time for user input.
    if (this.loginPending) return;
    this.loginPending = true;
    this.loginTimer = setTimeout(() => {
      if (this.loginPending) this.failLogin(attempt, '门户加载超时，请重试');
    }, 15000);
  }

  private failLogin(attempt: number, message: string): void {
    if (!this.isLoggingIn(attempt)) return;
    this.stopLoginWait();
    this.errorText = message;
    this.phase = this.card || this.portalAction ? 'ready' : 'failed';
  }

  private loginError(attempt: number, url: string, code: number): void {
    if (!this.isLoggingIn(attempt) || code === WebNetErrorList.ERR_ABORTED) return;
    if (this.loginUrl && this.loginUrl !== url) return;
    this.failLogin(attempt, '门户页面加载失败，请检查网络后重试');
  }

  private async openShenzhenCardHall(): Promise<void> {
    if (this.campus !== EasCampus.SHENZHEN || this.hallOpening) return;
    if (!this.hallMounted) {
      this.hallOpening = true;
      const session = this.hallSession;
      await session.prepare(this.studentId, this.sessionGeneration);
      if (!this.hallOpening || session !== this.hallSession) return;
      this.hallOpening = false;
      if (this.pageHidden) return;
      this.hallMounted = true;
    }
    this.hallVisible = true;
  }

  private closeShenzhenCardHall(): void {
    if (!this.hallVisible) return;
    this.hallVisible = false;
  }

  private backShenzhenCardHall(): void {
    if (!this.hallVisible) return;
    try {
      if (this.hallController.accessBackward()) {
        this.hallController.backward();
        return;
      }
    } catch (_) {}
    this.closeShenzhenCardHall();
  }

  onBackPress(): boolean {
    if (!this.hallVisible) return false;
    this.backShenzhenCardHall();
    return true;
  }

  private leavePortalLogin(): void {
    if (this.campus !== EasCampus.SHENZHEN || this.phase !== 'login') return;
    this.generation++;
    this.stopLoginWait();
    this.loginAttempt = 0;
    this.phase = 'ready';
    this.fadeOpacity = 0;
  }

  private handleNavigation(attempt: number, target: string): boolean {
    if (!this.isLoggingIn(attempt)) return false;
    const routed = this.cardWebVPN ? cardVPNTarget(target) : target;
    const ticket = portalCallback(routed, this.cardWebVPN);
    if (!ticket) return false;
    this.stopLoginWait();
    void this.refresh(ticket);
    return true;
  }

  private async gatewayPageReady(attempt: number, target: string): Promise<void> {
    if (!this.cardWebVPN || !this.isLoggingIn(attempt) ||
      !/^https:\/\/trust\.hitsz\.edu\.cn(?::443)?\//i.test(target)) return;
    try {
      if (this.controller.getUrl() !== target) return;
      if (!this.webModeApplied && /^https:\/\/trust\.hitsz\.edu\.cn(?::443)?\/portal\/shortcut\.html(?:[?#]|$)/i.test(target)) {
        this.webModeApplied = true;
        await this.controller.runJavaScript(EasWebLoginController.FORCE_WEB_MODE_SCRIPT);
        if (this.isLoggingIn(attempt) && this.controller.getUrl() === target) this.controller.refresh();
      } else if (!this.resumedPortal && isPortalHomePage(target, EasCampus.SHENZHEN)) {
        // Some WebVPN logins finish on the service list rather than returning to CAS.
        this.resumedPortal = true;
        this.controller.loadUrl(CARD_VPN_LOGIN);
      }
    } catch (_) {
      this.failLogin(attempt, 'WebVPN 页面加载失败，请重试');
    }
  }

  private async refresh(ticket: string = '', entering: boolean = false, retrying: boolean = false): Promise<void> {
    if (this.campus !== EasCampus.SHENZHEN || this.balanceBusy || this.trendBusy || this.spendingBusy) return;
    const attempt = ++this.generation;
    this.canRetryRoute = !retrying && !this.privateLogin && !ticket &&
      !!this.studentId && this.sessionGeneration > 0;
    this.balanceBusy = true;
    this.phase = this.card ? 'ready' : 'loading';
    try {
      if (!entering && this.canRetryRoute) {
        const vpn = !await canReachCardPortal();
        if (attempt !== this.generation) return;
        if (vpn !== this.cardWebVPN) this.selectCardRoute(vpn);
      }
      this.reportCardRoute(retrying ? 'fallback' : entering ? 'auto' : 'refresh');
      const client = this.client;
      if (ticket) await client.login(ticket);
      if (attempt !== this.generation) return;
      const result = await client.balance(this.studentId, this.sessionGeneration);
      if (attempt !== this.generation) return;
      this.card = result;
      this.localBalance = '';
      this.errorText = '';
      this.portalAction = '';
      this.phase = 'ready';
      this.reportCardRoute('balance-ready');
      this.loadSpending(entering || !!ticket);
    } catch (error) {
      if (attempt !== this.generation) return;
      const retry = this.retryCardRoute((error as Error).message);
      if (retry) return retry;
      this.portalAction = '';
      this.errorText = (error as Error).message || CARD_REFRESH_FAILED;
      this.offerPortalLogin(this.errorText);
      this.reportCardRoute(this.portalAction ? 'auth-required' : 'balance-failed');
      this.phase = this.card || this.portalAction ? 'ready' : 'failed';
      if (this.card && this.ledger?.state) {
        this.localBalance = shanghaiTime(this.ledger.state.balanceAt).slice(0, 16);
      }
    } finally {
      if (attempt === this.generation) this.balanceBusy = false;
    }
  }

  private openWeihaiCard(isolated: boolean): void {
    this.stopCardRead();
    this.benbuAuthPage = false;
    this.privateLogin = isolated;
    this.errorText = '';
    this.controller = new webview.WebviewController();
    this.loginAttempt = ++this.generation;
    this.phase = 'login';
    this.waitWeihaiCard();
  }

  private waitWeihaiCard(): void {
    this.stopCardRead();
    this.loginPending = true;
    this.balanceBusy = true;
    const revision = this.pageRevision;
    this.deadline = setTimeout(() => {
      if (revision === this.pageRevision) this.failWeihaiCard('威海缴费平台响应超时，请重试');
    }, 20000);
  }

  private failWeihaiCard(message: string): void {
    this.stopCardRead();
    this.balanceBusy = false;
    this.loginPending = false;
    this.errorText = message;
    this.phase = this.card ? 'ready' : 'failed';
  }

  private refreshWeihaiCard(): void {
    if (this.balanceBusy) return;
    if (this.errorText) {
      this.openWeihaiCard(this.privateLogin);
      return;
    }
    this.phase = 'login';
    this.waitWeihaiCard();
    void this.readWeihaiCard(this.pageRevision);
  }

  private async readWeihaiCard(revision: number): Promise<void> {
    if (revision !== this.pageRevision || this.phase !== 'login' || this.campus !== EasCampus.WEIHAI) return;
    let result: string = 'failed';
    try {
      result = weihaiBalanceResult(await this.controller.runJavaScript(
        weihaiBalanceScript(revision, this.studentId)));
    } catch (_) {}
    if (revision !== this.pageRevision || this.phase !== 'login') return;
    if (result === 'guest') {
      // A single-page login can complete without another navigation event.
      if (this.deadline !== -1) clearTimeout(this.deadline);
      this.deadline = -1;
      this.loginPending = false;
      this.balanceBusy = false;
      this.readTimer = setTimeout(() => { void this.readWeihaiCard(revision); }, 1200);
      return;
    }
    if (result === 'pending' && !this.loginPending) {
      this.waitWeihaiCard();
      void this.readWeihaiCard(this.pageRevision);
      return;
    }
    if (result === 'pending') {
      this.readTimer = setTimeout(() => { void this.readWeihaiCard(revision); }, 500);
      return;
    }
    if (result === 'mismatch' || result === 'auth' || result === 'failed') {
      this.failWeihaiCard(result === 'mismatch' ? '缴费平台账号与威海教务学号不一致，请重新登录' :
        result === 'auth' ? '威海缴费平台登录已失效，请重新登录' : '未获取到有效余额，请重试');
      return;
    }
    this.stopCardRead();
    this.loginPending = false;
    this.balanceBusy = false;
    this.errorText = '';
    this.card = { amount: result, status: '威海校区', processedAt: '' };
    const now = Date.now();
    this.localBalance = shanghaiTime(now).slice(0, 16);
    this.phase = 'ready';
    if (this.ledger && this.ledgerStore) {
      this.ledger.begin(this.card, now);
      const state = this.ledger.state;
      if (state) {
        try {
          await this.ledgerStore.saveMonth(state, []);
        } catch (_) {
          // The verified live balance remains usable without the local cache.
        }
      }
    }
  }

  @Builder
  weihaiPortal(attempt: number) {
    Web({ src: WEIHAI_CARD_LOGIN, controller: this.controller, incognitoMode: this.privateLogin })
      .width('100%').layoutWeight(1).javaScriptAccess(true).domStorageAccess(true)
      .mixedMode(MixedMode.None)
      .visibility(this.phase === 'ready' ? Visibility.None : Visibility.Visible)
      .onControllerAttached(() => {
        if (attempt === this.generation) this.controller.setCustomUserAgent(EasUserAgent.ANDROID_MOBILE_REF);
      })
      .onInterceptRequest((event) => {
        if (attempt !== this.generation || !event || event.request.isMainFrame() ||
          event.request.getRequestMethod() !== 'GET' || !this.benbuAuthPage) return null;
        const revision = this.pageRevision;
        return loginAssetResponse(event.request.getRequestUrl(), () => {
          if (revision === this.pageRevision) this.failWeihaiCard('校方认证脚本加载失败，请重试');
        });
      })
      .onPageBegin((event) => {
        if (attempt !== this.generation || this.phase !== 'login') return;
        this.benbuAuthPage = !!event && /^https:\/\/ids\.hit\.edu\.cn\/authserver\//.test(event.url);
        this.waitWeihaiCard();
      })
      .onPageEnd((event) => {
        if (attempt !== this.generation || this.phase !== 'login' || !event) return;
        if (isWeihaiCardPage(event.url)) {
          this.waitWeihaiCard();
          void this.readWeihaiCard(this.pageRevision);
        } else {
          this.stopCardRead();
          this.loginPending = false;
          this.balanceBusy = false;
        }
      })
      .onErrorReceive((event) => {
        if (attempt === this.generation && this.phase === 'login' && event?.request.isMainFrame()) {
          this.failWeihaiCard('威海缴费平台加载失败，请检查网络后重试');
        }
      })

  }

  @Builder
  shenzhenPortal(attempt: number) {
    Stack() {
      Web({ src: this.cardWebVPN ? CARD_VPN_LOGIN : CARD_LOGIN, controller: this.controller, incognitoMode: this.privateLogin })
        .width('100%').height('100%').javaScriptAccess(true).domStorageAccess(true)
        .onConsole(() => true)
        .onControllerAttached(() => {
          if (this.cardWebVPN && this.isLoggingIn(attempt)) this.controller.setCustomUserAgent(EasUserAgent.SHENZHEN_DESKTOP);
        })
        .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
          if (!request.isMainFrame() || !this.isLoggingIn(attempt)) return false;
          const target = request.getRequestUrl();
          if (this.handleNavigation(attempt, target)) return true;
          if (this.cardWebVPN) {
            const routed = cardVPNTarget(target);
            if (target !== routed && routed.startsWith(CARD_VPN_PORTAL + '/portal-api/login_cas')) {
              this.controller.loadUrl(routed);
              return true;
            }
          }
          return false;
        })
        .onPageBegin((event) => {
          if (event && !this.handleNavigation(attempt, event.url)) this.waitForLogin(attempt, event.url);
        })
        .onPageEnd((event) => {
          if (event && !this.handleNavigation(attempt, event.url)) void this.gatewayPageReady(attempt, event.url);
        })
        .onLoadFinished((event) => {
          if (!event || !this.isLoggingIn(attempt)) return;
          // A hash-only callback can finish without a corresponding onPageEnd.
          try {
            if (this.controller.getUrl() === event.url) this.handleNavigation(attempt, event.url);
          } catch (_) {}
        })
        .onFirstContentfulPaint(() => {
          if (this.isLoggingIn(attempt)) this.stopLoginWait();
        })
        .onErrorReceive((event) => {
          if (event?.request.isMainFrame()) {
            this.loginError(attempt, event.request.getRequestUrl(), event.error.getErrorCode());
          }
        })
        .onHttpErrorReceive((event) => {
          if (event?.request.isMainFrame()) {
            this.loginError(attempt, event.request.getRequestUrl(), event.response.getResponseCode());
          }
        })
        .onRenderExited(() => this.failLogin(attempt, '门户页面加载异常，请重试'))
      if (this.loginPending && !this.card) {
        Column({ space: HitaDesign.spaceMd }) {
          LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
          Text('正在连接综合信息门户…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
        .backgroundColor($r('app.color.hita_page'))
      }
    }.width('100%').layoutWeight(1).visibility(this.phase === 'login' ? Visibility.Visible : Visibility.None)
  }

  private dayLabel(index: number): string {
    if (index === 6) return '今天';
    const date = new Date(this.trendTime + 28800000 - (6 - index) * 86400000);
    return (date.getUTCMonth() + 1) + '/' + date.getUTCDate();
  }

  private dayValue(index: number): string {
    if (index === 6 && this.todayPending) return '待同步';
    return '¥ ' + (this.trendDays[index] / 100).toFixed(2);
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
          Text(this.dayLabel(this.selectedDay) + '  ' + this.dayValue(this.selectedDay))
            .fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
        }
      }.width('100%').padding(CARD_TEXT_INSET)
      if (this.trendBusy && this.trendDays.length !== 7) {
        Text('正在加载消费趋势…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          .margin(CARD_TEXT_INSET)
      } else if (this.trendDays.length === 7) {
        Row() {
          ForEach(this.trendDays, (cents: number, index: number) => {
            Column({ space: HitaDesign.spaceXs }) {
              Blank()
              if (index === 6 && this.todayPending) {
                Text('—').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              } else {
                Row().width('52%').height(this.barHeight(cents)).borderRadius(HitaDesign.radiusSm)
                  .backgroundColor(HitaColors.primary)
                  .opacity(this.selectedDay === index ? 1 : 0.35)
              }
              Text(this.dayLabel(index)).fontSize(HitaDesign.caption).maxLines(1)
                .fontColor(this.selectedDay === index ? HitaColors.primary : HitaColors.onSurfaceVariant)
            }.layoutWeight(1).height(136).accessibilityText(this.dayLabel(index) + '消费' +
              (index === 6 && this.todayPending ? '待同步' : (cents / 100).toFixed(2) + '元'))
            .onClick(() => { this.selectedDay = index; })
          }, (cents: number, index: number) => index + '-' + cents)
        }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      } else {
        Row() {
          Text(this.trendMessage).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).layoutWeight(1)
          HitaButton({ label: '重试', fitContent: true, onTap: () => this.loadSpending() })
        }.width('100%').padding(CARD_TEXT_INSET)
      }
    }.width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
    .alignItems(HorizontalAlign.Start).padding({ top: HitaDesign.spaceMd, bottom: HitaDesign.spaceMd })
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      this.portalBody()
      if ((this.phase === 'ready' && (this.card || this.portalAction)) ||
        (this.card && this.phase === 'login' && this.loginPending)) {
        this.cardContent()
        HeaderFadeMask({ maskOpacity: this.fadeOpacity, headerHeight: HitaDesign.headerHeight })
      }
      if (this.campus === EasCampus.SHENZHEN && this.hallMounted) {
        Web({ src: CARD_HALL_URL, controller: this.hallController })
          .width('100%')
          .height('100%')
          .padding({ top: HitaDesign.headerHeight })
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .onlineImageAccess(true)
          .mixedMode(MixedMode.None)
          .javaScriptProxy({
            object: this.hallSession, name: CARD_HALL_BRIDGE, methodList: ['take', 'record'],
            controller: this.hallController
          })
          .javaScriptOnDocumentStart([{ script: CARD_HALL_SCRIPT, scriptRules: [CARD_HALL_ORIGIN] }])
          // Keep ArkWeb mounted after leaving the hall so its in-memory session,
          // page state and sessionStorage survive the return to the card page.
          .visibility(this.hallVisible ? Visibility.Visible : Visibility.Hidden)
      }
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => {
            if (this.hallVisible) this.backShenzhenCardHall();
            else this.getUIContext().getRouter().back();
          } })
          if (this.hallVisible) {
            HeaderHomeButton({ label: '回到校园卡主页', onHome: () => this.closeShenzhenCardHall() })
              .transition(homeButtonTransition().animation({ duration: 180, curve: Curve.FastOutSlowIn }))
          } else if (this.campus === EasCampus.SHENZHEN && this.phase === 'login' && this.portalAction) {
            HeaderHomeButton({ label: '回到校园卡主页', onHome: () => this.leavePortalLogin() })
              .transition(homeButtonTransition().animation({ duration: 180, curve: Curve.FastOutSlowIn }))
          }
          Text(this.hallVisible ? '一卡通服务大厅' : this.phase === 'login' && !(this.loginPending && this.card) ?
            (this.campus === EasCampus.BENBU ? '本部校园门户' :
              this.campus === EasCampus.WEIHAI ? '威海缴费平台' : '深圳综合信息门户') : '校园卡')
            .fontSize(HitaDesign.section).fontWeight(FontWeight.Bold)
            .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.hallVisible) {
            HeaderActionButton({ label: '刷新', onTap: () => {
              try {
                this.hallController.refresh();
              } catch (_) {}
            } })
          } else if (this.campus === EasCampus.WEIHAI && (this.phase === 'login' || this.phase === 'ready')) {
            HeaderActionButton({ label: this.balanceBusy ? '刷新中' : '刷新', disabled: this.balanceBusy,
              onTap: () => {
                if (this.phase === 'ready') this.refreshWeihaiCard();
                else this.openWeihaiCard(this.privateLogin);
              } })
          } else if (this.campus === EasCampus.SHENZHEN && this.phase === 'login') {
            HeaderActionButton({ label: '刷新', onTap: () => this.openPortalLogin() })
          } else if (this.campus === EasCampus.BENBU && this.phase === 'login' && !this.portalVisible) {
            HeaderActionButton({ label: '刷新', onTap: () => {
              try {
                this.controller.refresh();
              } catch (_) {
                void this.reset();
              }
            } })
          } else if (this.campus === EasCampus.BENBU && this.phase === 'login') {
            if (this.offerDetail && !this.balanceHint) {
              HeaderActionButton({ label: '查看详情', onTap: () => this.openBenbuDetail() })
            }
            HeaderActionButton({ label: '查看余额', onTap: () => this.startBalanceRead(0, true) })
          } else if (this.phase === 'ready' && this.history && this.spendingBusy) {
            HeaderActionButton({ label: '暂停同步', onTap: () => this.stopSpending() })
          } else if (this.phase === 'ready') {
            HeaderActionButton({ label: this.campus === EasCampus.SHENZHEN &&
              (this.balanceBusy || this.spendingBusy) ? '刷新中' : '刷新',
              disabled: this.campus === EasCampus.SHENZHEN && (this.balanceBusy || this.spendingBusy), onTap: () => {
              if (this.campus === EasCampus.BENBU) void this.reset();
              else void this.refresh();
            } })
          }
        }
        .width('100%').height(HitaDesign.headerHeight)
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
        .hitTestBehavior(HitTestMode.Transparent)
        .attributeModifier(new CompatibleLightModifier(0, true, true))
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.hita_page'))
    .padding({ top: this.topInset })
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
  }

  @Builder
  portalBody() {
    Column() {
      // Keep the private ArkWeb cookie store alive only while this isolated card session is in use.
      if (this.campus === EasCampus.SHENZHEN && (this.phase === 'login' ||
        (this.privateLogin && this.cardWebVPN && this.loginAttempt > 0))) {
        // Even two resets in the same frame must bind a new Web controller and callbacks.
        ForEach([this.loginAttempt], (attempt: number) => {
          this.shenzhenPortal(attempt)
        }, (attempt: number) => attempt.toString())
      } else if (this.campus === EasCampus.WEIHAI && (this.phase === 'login' || this.phase === 'ready')) {
        ForEach([this.loginAttempt], (attempt: number) => {
          this.weihaiPortal(attempt)
        }, (attempt: number) => attempt.toString())
      } else if (this.campus === EasCampus.BENBU && (this.phase === 'login' || this.phase === 'ready')) {
        if (this.balanceHint) {
          Row({ space: HitaDesign.spaceSm }) {
            Text(this.balanceHint).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface).layoutWeight(1)
            if (this.deadline === -1) {
              HitaButton({ label: '查看详情', fitContent: true, onTap: () => this.openBenbuDetail() })
            }
          }.width('100%').padding(HitaDesign.inset)
        }
        Web({ src: BENBU_PORTAL_HOME, controller: this.controller, incognitoMode: this.privateLogin })
          .visibility(this.phase === 'ready' ? Visibility.None : Visibility.Visible)
          .width('100%').layoutWeight(1).javaScriptAccess(true).domStorageAccess(true)
          .multiWindowAccess(this.campus === EasCampus.BENBU)
          .allowWindowOpenMethod(this.campus === EasCampus.BENBU)
          .onInterceptRequest((event) => {
            if (this.campus !== EasCampus.BENBU || !this.benbuAuthPage || this.phase !== 'login' || !event ||
              event.request.isMainFrame() || event.request.getRequestMethod() !== 'GET') return null;
            const revision = this.pageRevision;
            return loginAssetResponse(event.request.getRequestUrl(), () => {
              if (revision !== this.pageRevision || this.phase !== 'login' || !this.benbuAuthPage) return;
              this.errorText = '校方认证脚本加载失败，请重试或切换网络';
              this.phase = 'failed';
            });
          })
          .onHttpErrorReceive((event) => {
            if (DEBUG && this.campus === EasCampus.BENBU && event) {
              this.reportPage('http-' + event.response.getResponseCode(), event.request.getRequestUrl());
            }
          })
          .onConsole((event) => {
            if (DEBUG && this.campus === EasCampus.BENBU && event) {
              const category = /TypeError|ReferenceError|SyntaxError|SecurityError|QuotaExceededError|NetworkError|Failed to fetch|Content Security Policy|CORS|ERR_[A-Z_]+/.exec(event.message.getMessage());
              if (category) hilog.info(0, 'HitaCard', 'web %{public}s', category[0]);
            }
            return true;
          })
          .onWindowNew((event) => {
            if (event) this.reportPage('popup', event.targetUrl ?? '');
            if (this.campus !== EasCampus.BENBU || this.phase !== 'login' || !event?.targetUrl) return;
            if (/^https:\/\/(?:ids|i)\.hit\.edu\.cn(?::443)?\//i.test(event.targetUrl)) {
              try {
                this.controller.loadUrl(event.targetUrl);
              } catch (_) {
                this.errorText = '无法打开认证页面，请重新登录门户';
                this.phase = 'failed';
              }
            }
          })
          .onPageBegin((event) => {
            if (this.phase !== 'login') return;
            this.stopCardRead();
            this.portalVisible = false;
            this.benbuAuthPage = !!event && /^https:\/\/ids\.hit\.edu\.cn\/authserver\//.test(event.url);
            if (event) {
              this.reportPage('begin', event.url);
              if (/^https:\/\/ids\.hit\.edu\.cn\//.test(event.url)) this.openedDetail = false;
            }
          })
          .onPageEnd((event) => {
            if (!event || this.phase !== 'login') return;
            if (this.campus === EasCampus.BENBU) {
              this.reportPage('end', event.url);
              this.portalVisible = isBenbuHome(event.url) || isBenbuCardPage(event.url);
              if (this.portalVisible) this.startBalanceRead(isBenbuHome(event.url) ? 1500 : 300);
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
      if (this.phase !== 'ready' && this.phase !== 'login') {
        Column({ space: HitaDesign.spaceMd }) {
          if (this.phase === 'loading') {
            LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
            Text('正在查询校园卡余额…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          } else if (this.phase === 'failed') {
            Text(this.errorText).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
            if (this.campus === EasCampus.SHENZHEN) {
              HitaButton({ label: '重试', fitContent: true, onTap: () => { void this.refresh(); } })
            } else if (this.campus === EasCampus.WEIHAI) {
              HitaButton({ label: '重试', fitContent: true, onTap: () => this.openWeihaiCard(this.privateLogin) })
              HitaButton({ label: '重新登录', fitContent: true, variant: HitaButtonVariant.SECONDARY,
                onTap: () => this.openWeihaiCard(true) })
            } else {
              HitaButton({ label: '重新登录门户', fitContent: true, onTap: () => {
                this.privateLogin = true;
                void this.reset();
              } })
            }
          } else {
            Text('请先登录教务系统').fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
          }
        }.layoutWeight(1).justifyContent(FlexAlign.Center).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
    }
    .width('100%').height('100%')
    .padding({ top: HitaDesign.headerHeight, bottom: this.bottomInset })
  }

  @Builder
  cardContent() {
    if (this.card || this.portalAction) {
        Scroll(this.pageScroller) {
          Column({ space: HitaDesign.spaceMd }) {
            Column({ space: HitaDesign.spaceSm }) {
              Row() {
                Text('校园卡余额（元）').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                Blank()
                if (this.campus === EasCampus.BENBU && this.card) {
                  Text(this.card.status).fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
                } else if (this.card && this.card.status) {
                  HitaTag({ text: this.card.status })
                }
              }.width('100%')
              Text(this.card ? '¥ ' + this.card.amount : '—').fontSize(HitaDesign.display)
                .fontWeight(FontWeight.Bold).fontColor(HitaColors.onSurface)
              if (this.card && this.card.processedAt) {
                Text('入账时间  ' + this.card.processedAt).fontSize(HitaDesign.caption)
                  .fontColor(HitaColors.onSurfaceVariant)
              }
              if (this.localBalance) {
                Text('上次查询  ' + this.localBalance + (this.loginPending || this.balanceBusy ? '，正在刷新' : ''))
                  .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              }
              if (this.history && this.history.progress) {
                Text(this.history.progress + (this.spendingBusy ? '，同步中' : '，未完成'))
                  .fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
              }
              if (this.memoryOnly && this.history) {
                Text('本地账本不可用，明细仅本次可见').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              }
              if (this.errorText || this.historyError) {
                Text(this.errorText || this.historyError).fontSize(HitaDesign.caption).fontColor(HitaColors.error)
              }
            }
            .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
            .alignItems(HorizontalAlign.Start).padding(HitaDesign.spaceLg)
            .backgroundColor(this.campus === EasCampus.BENBU ? $r('app.color.hita_surface') : HitaColors.selected)
            .borderRadius(HitaDesign.heroRadius)
            if (this.campus === EasCampus.SHENZHEN && this.portalAction) {
              HitaButton({ label: this.portalAction, disabled: this.loginPending || this.balanceBusy ||
                this.spendingBusy || this.trendBusy, onTap: () => this.openPortalLogin() })
                .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
            }
            if (this.campus === EasCampus.WEIHAI) {
              if (this.errorText) {
                HitaButton({ label: '重新登录威海缴费平台', variant: HitaButtonVariant.SECONDARY,
                  onTap: () => this.openWeihaiCard(true) })
                  .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
              }
            } else {
              this.spendingSummary()
            }
            if ((this.campus === EasCampus.SHENZHEN &&
              ((!this.history && !this.portalAction) || this.trendDays.length === 7)) || this.spending) {
              this.trendChart()
            }
            if (this.campus === EasCampus.SHENZHEN) {
              HitaButton({ label: '一卡通服务大厅', variant: HitaButtonVariant.SECONDARY,
                onTap: () => { void this.openShenzhenCardHall(); } })
                .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
            }
            if (this.history) {
              if (this.campus === EasCampus.BENBU) {
                Text('本部每次同步近一个月的消费，按年和全部仅汇总本地已同步记录。')
                  .width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
                  .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              }
              ShenzhenCardHistory({ view: this.history, onChange: (range: HistoryRange, year: number,
                month: number, page: number) => this.changeHistory(range, year, month, page) })
            }
          }.width('100%').padding({ top: HitaDesign.headerHeight + HitaDesign.spaceMd,
            bottom: this.bottomInset + HitaDesign.spaceLg })
        }.height('100%').width('100%').align(Alignment.Top).backgroundColor($r('app.color.hita_page'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .onDidScroll(() => {
          this.fadeOpacity = HeaderFade.opacity(this.pageScroller.currentOffset().yOffset);
        })
    }
  }

  @Builder
  spendingSummary() {
    Column({ space: HitaDesign.spaceSm }) {
      Text(this.history && !this.history.complete && this.shenzhenSpending ? '消费统计（已同步部分）' : '消费统计')
        .fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
        .fontColor(HitaColors.onSurface)
      if (this.spendingBusy && !this.shenzhenSpending) {
        Text('正在加载消费统计…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      } else if (this.shenzhenSpending) {
        Row() {
          SpendingCell({ label: '昨日消费', amount: this.shenzhenSpending.yesterday }).layoutWeight(1)
          SpendingCell({ label: '本周消费', amount: this.shenzhenSpending.week }).layoutWeight(1)
          SpendingCell({ label: '本月消费', amount: this.shenzhenSpending.month }).layoutWeight(1)
        }.width('100%')
        if (this.todayPending) {
          Text((this.latestBillDay ? '最新流水 ' + this.latestBillDay.slice(5) + '，' : '') + '今日明细待同步')
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
        if (this.spendingMessage) {
          Text(this.spendingMessage).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
      } else if (this.campus === EasCampus.SHENZHEN && (this.history || this.portalAction)) {
        Text('交易明细尚未同步').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      } else if (this.spending) {
        if (this.spending.skipped > 0) {
          Text('仅统计已识别消费，另有 ' + this.spending.skipped + ' 笔未计入')
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
        Row() {
          SpendingCell({ label: '今日消费', amount: this.spending.today }).layoutWeight(1)
          SpendingCell({ label: '昨日消费', amount: (this.spending.daily[5] / 100).toFixed(2) }).layoutWeight(1)
        }.width('100%')
        Row() {
          SpendingCell({ label: '本周消费', amount: this.spending.week }).layoutWeight(1)
          SpendingCell({ label: '本月消费', amount: this.spending.month }).layoutWeight(1)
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
  }
}

@Component
struct SpendingCell {
  @Prop label: string = '';
  @Prop amount: string = '';

  build() {
    Column({ space: HitaDesign.spaceXs }) {
      Text(this.label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text(this.amount ? '¥ ' + this.amount : '—').fontSize(HitaDesign.title)
        .minFontSize(HitaDesign.label).maxFontSize(HitaDesign.title).maxLines(1)
        .fontWeight(FontWeight.Bold).fontColor(HitaColors.onSurface)
    }.alignItems(HorizontalAlign.Start)
  }
}

import { BenbuGraduateBridge } from '../feature/eas/webLogin/BenbuGraduateBridge';
import { HitaDesign } from '../common/theme/HitaDesign';
import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HeaderFadeMask } from '../common/components/HeaderFadeMask';
import { HeaderFade } from '../common/theme/HeaderFade';
import { CompatibleLightModifier } from '../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../common/theme/CompatibleSheetMaterial';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasCampus, EasSession } from '../feature/eas/EasSession';
import { DemoAccount } from '../feature/eas/demo/DemoAccount';
import { EasSessionStore } from '../feature/eas/EasSessionStore';
import { EasDataProvider } from '../feature/eas/EasDataProvider';
import { EasApiClient } from '../feature/eas/EasApiClient';
import { EasCourseScoreItem, EasTermItem } from '../feature/eas/model/EasModels';
import { ScoreQueryResult, ScoreService } from '../feature/eas/ScoreService';
import { AcademicChange, AcademicChanges } from '../feature/eas/data/AcademicChanges';
import { AcademicChangeStore } from '../feature/eas/AcademicChangeStore';
import { AcademicChangesCard } from '../feature/eas/AcademicChangesCard';
import { ScoreDistribution, ScoreTrend } from '../feature/eas/data/ScoreAnalysis';
import { ScoreHistory } from '../feature/eas/data/ScoreHistory';
import { ScoreDistributionCard, ScoreTrendCard, scoreBandColor } from '../feature/eas/ScoreCharts';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { BenbuGcourseBridgeNeededError, BenbuGraduateData, BenbuGraduateScores, isBenbuGraduate } from '../feature/eas/data/BenbuGraduateData';
import { EasCampusUrls, EasUserAgent } from '../feature/eas/webLogin/EasWebLoginConfig';
import { EasWebLoginController } from '../feature/eas/webLogin/EasWebLoginController';
import { hostOf, pathOf } from '../feature/eas/webLogin/EasWebLoginProbe';
import { ScoreTestType, OfficialScoreSummary, LocalScoreStatistics, localScoreStatistics,
  parseLegacyScores, scoreErrorMessage } from '../feature/eas/data/ScoreData';

const CAMPUSES: EasCampus[] = [EasCampus.SHENZHEN, EasCampus.BENBU, EasCampus.WEIHAI];
const CAMPUS_NAMES: string[] = ['深圳', '本部', '威海'];
const TYPES: ScoreTestType[] = [ScoreTestType.NORMAL, ScoreTestType.MIDTERM, ScoreTestType.ALL, ScoreTestType.RETAKE, ScoreTestType.CREDIT];
const TYPE_NAMES: string[] = ['期末', '期中', '全部', '重修', '学分绩'];
const HEADER_HEIGHT: number = 60;

@Entry
@Component
export struct ScorePage {
  @Prop presentedAsSheet: boolean = false;
  onClose: () => void = () => {};
  @State campusIndex: number = 0;
  @State demoMode: boolean = false;
  @State termIndex: number = 0;
  @State typeIndex: number = 0;
  @State graduateScores: boolean = false;
  @State benbuGraduateSession: boolean = false;
  @State webBridgeActive: boolean = false;
  @State webHint: string = '';
  @State webInitialUrl: string = '';
  @State webCurrentUrl: string = '';
  @State terms: EasTermItem[] = [];
  @State private rangeTerms: EasTermItem[] = [];
  @State private crossTerm: boolean = false;
  @State private rangeStart: number = 0;
  @State private rangeEnd: number = 0;
  @State private courseQuery: string = '';
  @State private historyHint: string = '';
  @State private canRetryHistory: boolean = false;
  @State private currentQuery: string = '';
  private history: ScoreHistory = new ScoreHistory();
  private historyCache: Map<string, EasCourseScoreItem[]> = new Map<string, EasCourseScoreItem[]>();
  private singleResult?: ScoreQueryResult;
  private singleType: number = -1;
  private singleChanges: AcademicChange[] = [];
  @State scores: EasCourseScoreItem[] = [];
  @State private scoreChanges: AcademicChange[] = [];
  @State summary: OfficialScoreSummary = new OfficialScoreSummary();
  @State statistics: LocalScoreStatistics = new LocalScoreStatistics();
  @State private viewIndex: number = 0;
  @State private distribution: ScoreDistribution = new ScoreDistribution();
  @State private selectedBand: number = -1;
  @State private trend: ScoreTrend | undefined = undefined;
  @State private trendLoading: boolean = false;
  private trendGeneration: number = 0;
  @State loading: boolean = true;
  @State queried: boolean = false;
  @State errorText: string = '';
  @State summaryMessage: string = '';
  @State fadeOpacity: number = 0;
  @StorageProp('hita_status_bar_vp') statusBarInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  private session: EasSession | undefined = undefined;
  private generation: number = 0;
  private initialized: boolean = false;
  private sheetLoadStarted: boolean = false;
  private service: ScoreService = new ScoreService();
  private pageScroller: Scroller = new Scroller();
  private webCtrl: webview.WebviewController | undefined = undefined;
  private webGeneration: number = 0;
  private webAttempt: number = 0;
  private webTimeout: number = -1;
  private webProbe: number = -1;
  private benbuCachedAllScores: EasCourseScoreItem[] | undefined = undefined;

  async aboutToAppear(): Promise<void> {
    if (this.presentedAsSheet && !this.sheetLoadStarted) await this.onPageShow();
  }

  async onPageShow(): Promise<void> {
    if (this.presentedAsSheet) {
      if (this.sheetLoadStarted) return;
      this.sheetLoadStarted = true;
    }
    const generation = ++this.generation;
    this.resetResult();
    this.loading = true;
    const store = EasSessionStore.getInstance();
    await store.init(this.getUIContext().getHostContext() as common.Context);
    const preferred = await store.loadPreferred();
    if (generation !== this.generation) return;
    this.demoMode = DemoAccount.isSession(preferred);
    if (!this.initialized || this.demoMode) {
      if (preferred !== undefined) this.campusIndex = CAMPUSES.indexOf(preferred.campus);
      this.initialized = true;
    }
    if (generation === this.generation) await this.loadTerms();
  }

  onPageHide(): void {
    this.generation++;
    this.sheetLoadStarted = false;
    this.closeWebBridge();
    this.clearHistory();
  }

  aboutToDisappear(): void { this.onPageHide(); }

  private closeWebBridge(message: string = ''): void {
    this.webGeneration++;
    this.webBridgeActive = false;
    clearTimeout(this.webTimeout);
    clearTimeout(this.webProbe);
    this.webTimeout = -1;
    this.webProbe = -1;
    if (message.length > 0) {
      this.errorText = message;
    }
  }

  private resetResult(): void {
    this.resetCharts();
    this.currentQuery = '';
    this.historyHint = '';
    this.canRetryHistory = false;
    this.scoreChanges = [];
    this.scores = []; this.summary = new OfficialScoreSummary();
    this.statistics = new LocalScoreStatistics();
    this.errorText = ''; this.summaryMessage = ''; this.queried = false;
    this.fadeOpacity = 0;
  }

  private resetCharts(): void {
    this.trendGeneration++;
    this.trendLoading = false;
    this.trend = undefined;
    this.distribution = new ScoreDistribution();
    this.selectedBand = -1;
  }

  private updateCharts(): void {
    const type = TYPES[this.typeIndex];
    if (type === ScoreTestType.CREDIT || this.demoMode || (this.viewIndex === 2 && !ScoreTrend.available(type))) {
      this.viewIndex = 0;
    }
    if (type !== ScoreTestType.CREDIT) this.distribution = new ScoreDistribution(this.scores);
    if (this.viewIndex === 2 && !this.crossTerm) void this.loadTrend();
  }

  private selectView(index: number): void {
    if (index === this.viewIndex) return;
    this.trendGeneration++;
    this.trendLoading = false;
    this.selectedBand = -1;
    this.viewIndex = index;
    if (index === 2 && !this.crossTerm && !this.trend) void this.loadTrend();
  }

  private shownScores(): EasCourseScoreItem[] {
    if (this.viewIndex !== 1 || this.selectedBand < 0) return this.scores;
    return this.scores.filter((item: EasCourseScoreItem) => ScoreDistribution.band(item) === this.selectedBand);
  }

  private clearHistory(): void {
    this.historyCache.clear();
    this.history = new ScoreHistory();
    this.singleResult = undefined;
    this.singleChanges = [];
    this.rangeTerms = [];
    this.crossTerm = false;
    this.courseQuery = '';
  }

  private toggleRange(): void {
    if (this.demoMode || this.rangeTerms.length < 2) return;
    this.crossTerm = !this.crossTerm;
    this.courseQuery = '';
    if (this.crossTerm) {
      // 返回原学期时保留官方统计和刚出现的成绩变动，避免重复查询覆盖提示。
      if (this.queried) {
        const result = new ScoreQueryResult();
        result.items = this.scores;
        result.summary = this.summary;
        result.summaryMessage = this.summaryMessage;
        this.singleResult = result;
        this.singleType = this.typeIndex;
        this.singleChanges = this.scoreChanges;
      }
      const selected = this.terms[this.termIndex];
      const end = this.rangeTerms.findIndex(term => term.equalsKey(selected));
      this.rangeEnd = end >= 0 ? Math.max(1, end) : this.rangeTerms.length - 1;
      // 默认覆盖所选学期及之前五学期。整张成绩单已在手时可直接筛选全部。
      this.rangeStart = selected.name === '全部学期' ? 0 : Math.max(0, this.rangeEnd - 5);
    } else if (this.singleResult && this.singleType === this.typeIndex) {
      this.generation++;
      this.resetResult();
      this.scoreChanges = this.singleChanges;
      this.showSingle(this.singleResult);
      this.loading = false;
      return;
    }
    void this.queryReal();
  }

  private rangeOptions(): SelectOption[] {
    return this.rangeTerms.slice().reverse().map((term: EasTermItem): SelectOption => ({ value: ScoreHistory.label(term) }));
  }

  // 下拉列表按最近学期优先展示，查询和趋势仍按时间正序排列。
  private reverseTermIndex(index: number): number {
    return this.rangeTerms.length - 1 - index;
  }

  private changeRange(index: number, start: boolean): void {
    if (index < 0 || index >= this.rangeTerms.length || !this.crossTerm ||
      index === (start ? this.rangeStart : this.rangeEnd)) return;
    if (start) {
      this.rangeStart = index;
      this.rangeEnd = Math.max(index, this.rangeEnd);
    } else {
      this.rangeEnd = index;
      this.rangeStart = Math.min(index, this.rangeStart);
    }
    void this.queryReal();
  }

  private async historyRows(session: EasSession, term: EasTermItem, type: ScoreTestType,
    active: () => boolean): Promise<EasCourseScoreItem[]> {
    if (this.benbuGraduateSession && this.benbuCachedAllScores !== undefined) return this.benbuCachedAllScores;
    const key = type + ':' + term.getCode();
    const cached = this.historyCache.get(key);
    if (cached !== undefined) return cached;
    const rows = session.campus === EasCampus.WEIHAI && !this.graduateScores ?
      await this.service.weihaiTranscript(session, term, type, active) :
      (await this.service.query(session, term, type, false)).items;
    if (active()) this.historyCache.set(key, rows);
    return rows;
  }

  private filterHistory(keyword: string): void {
    this.courseQuery = keyword;
    const type = TYPES[this.typeIndex];
    const filtered = this.history.filter(keyword, type);
    this.scores = filtered.items;
    this.statistics = localScoreStatistics(this.scores, ScoreTrend.available(type));
    this.selectedBand = -1;
    this.trend = filtered.trend;
    this.updateCharts();
  }

  private async queryHistory(session: EasSession, generation: number): Promise<void> {
    const type = TYPES[this.typeIndex];
    const terms = this.rangeTerms.slice(this.rangeStart, this.rangeEnd + 1);
    const all = this.terms.find(term => term.name === '全部学期' && !term.termCode);
    const active = (): boolean => generation === this.generation && session === this.session &&
      this.crossTerm && type === TYPES[this.typeIndex];
    let count = 0;
    const history = await ScoreHistory.load(terms, all, (term: EasTermItem): Promise<EasCourseScoreItem[]> => {
      this.currentQuery = all ? '正在读取全部成绩…' :
        '正在读取 ' + ScoreHistory.label(term) + '（' + (++count) + '/' + terms.length + '）';
      return this.historyRows(session, term, type, active);
    }, active);
    if (!active()) return;
    if (history.error) {
      this.errorText = history.error;
      return;
    }
    this.history = history;
    this.canRetryHistory = history.missing.length > 0;
    if (this.canRetryHistory) {
      this.historyHint = history.missing.join('、') + ' 读取失败，仅统计已读取的成绩';
    } else if (history.unassigned) {
      this.historyHint = history.unassigned + ' 条记录未标明学期，可在“全部学期”查看';
    }
    this.filterHistory(this.courseQuery);
    this.queried = true;
  }

  private async loadTrend(): Promise<void> {
    const session = this.session;
    const term = this.terms[this.termIndex];
    const type = TYPES[this.typeIndex];
    if (!session || !term || this.demoMode || !ScoreTrend.available(type)) return;
    const generation = this.generation;
    const request = ++this.trendGeneration;
    const active = (): boolean => request === this.trendGeneration && generation === this.generation &&
      this.session === session && this.viewIndex === 2;
    this.trendLoading = true;
    this.trend = undefined;
    try {
      const trend = await ScoreTrend.load(this.terms, term, type, this.scores,
        (other: EasTermItem): Promise<EasCourseScoreItem[]> => this.historyRows(session, other, type, active), active);
      if (active()) this.trend = trend;
    } catch (e) {
      if (active()) {
        const trend = new ScoreTrend();
        trend.error = scoreErrorMessage(e instanceof Error ? e.message : '');
        this.trend = trend;
      }
    } finally {
      if (active()) this.trendLoading = false;
    }
  }

  private async loadTerms(): Promise<void> {
    const generation = ++this.generation;
    const oldSession = this.session;
    const start = this.rangeTerms[this.rangeStart];
    const end = this.rangeTerms[this.rangeEnd];
    const range = this.crossTerm;
    const keyword = this.courseQuery;
    this.clearHistory();
    const keepAll = this.terms[this.termIndex]?.name === '全部学期';
    const oldCode = this.terms[this.termIndex]?.getCode() ?? '';
    this.resetResult(); this.loading = true; this.terms = []; this.graduateScores = false;
    this.benbuCachedAllScores = undefined;
    this.benbuGraduateSession = false;
    try {
      const session = await EasSessionStore.getInstance().load(CAMPUSES[this.campusIndex]);
      if (generation !== this.generation) return;
      this.session = session;
      if (session === undefined || !session.isLogin()) {
        throw new Error('请先在“更多 → 教务账号”登录' + CAMPUS_NAMES[this.campusIndex] + '教务');
      }
      this.graduateScores = session.campus !== EasCampus.SHENZHEN && session.getStudentType() === '2';
      this.benbuGraduateSession = isBenbuGraduate(session);
      if (this.graduateScores) this.typeIndex = TYPES.indexOf(ScoreTestType.ALL);
      const fetchedTerms = await new EasDataProvider(new EasApiClient()).getAllTerms(session);
      if (generation !== this.generation) return;
      if (fetchedTerms.length === 0) throw new Error('未获取到学期列表，请稍后重试');
      const terms: EasTermItem[] = this.benbuGraduateSession ?
        [BenbuGraduateData.allTermsOption(), ...fetchedTerms] : fetchedTerms;
      if (session.campus === EasCampus.WEIHAI && !this.graduateScores && !this.demoMode) {
        const all = new EasTermItem();
        all.yearName = '全部学期';
        this.terms = terms.concat(all);
      } else {
        this.terms = terms;
      }
      const oldIndex = this.terms.findIndex((term: EasTermItem) => term.getCode() === oldCode &&
        (oldCode.length > 0 || keepAll));
      const currentIndex = terms.findIndex((term: EasTermItem) => term.isCurrent);
      this.termIndex = oldIndex >= 0 ? oldIndex : (this.benbuGraduateSession ? 0 : Math.max(0, currentIndex));
      this.rangeTerms = ScoreHistory.terms(this.terms);
      if (range && oldSession && oldSession.campus === session.campus &&
        oldSession.getStudentType() === session.getStudentType() &&
        oldSession.sessionGeneration === session.sessionGeneration &&
        oldSession.stuId === session.stuId && oldSession.username === session.username && !this.demoMode) {
        this.rangeStart = this.rangeTerms.findIndex(term => term.equalsKey(start));
        this.rangeEnd = this.rangeTerms.findIndex(term => term.equalsKey(end));
        this.crossTerm = this.rangeTerms.length > 1 && this.rangeStart >= 0 && this.rangeEnd >= this.rangeStart;
        if (this.crossTerm) this.courseQuery = keyword;
      }
      await this.queryReal();
    } catch (error) {
      if (generation !== this.generation) return;
      if (this.benbuGraduateSession && error instanceof BenbuGcourseBridgeNeededError) {
        this.terms = [BenbuGraduateData.allTermsOption(), ...BenbuGraduateData.fallbackTerms()];
        this.rangeTerms = ScoreHistory.terms(this.terms);
        this.termIndex = 0;
        await this.openBenbuGradeWebBridge('正在通过校内 VPN 网页通道读取研究生成绩…');
        return;
      }
      this.errorText = scoreErrorMessage(error instanceof Error ? error.message : '');
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private showSingle(result: ScoreQueryResult): void {
    this.scores = result.items;
    this.summary = result.summary;
    this.statistics = localScoreStatistics(result.items, ScoreTrend.available(TYPES[this.typeIndex]));
    this.summaryMessage = result.summaryMessage;
    this.queried = true;
    this.updateCharts();
  }

  private async queryReal(): Promise<void> {
    const session = this.session;
    const term = this.terms[this.termIndex];
    if (session === undefined || term === undefined) { await this.loadTerms(); return; }
    const generation = ++this.generation;
    this.resetResult(); this.loading = true;
    if (!this.crossTerm && this.benbuGraduateSession && this.benbuCachedAllScores !== undefined) {
      this.applyBenbuGradeItems(this.benbuCachedAllScores, term, false);
      this.loading = false;
      return;
    }
    if (!this.crossTerm) {
      this.singleResult = undefined;
      this.singleChanges = [];
    }
    try {
      if (this.crossTerm) {
        await this.queryHistory(session, generation);
        return;
      }
      const result = await this.service.query(session, term, TYPES[this.typeIndex]);
      if (generation !== this.generation || this.session !== session) return;
      const key = TYPES[this.typeIndex] + ':';
      this.historyCache.set(key + term.getCode(), result.items);
      if (result.transcript !== undefined) this.historyCache.set(key, result.transcript);
      this.showSingle(result);
      await this.recordScores(session, term, generation);
    } catch (error) {
      if (generation !== this.generation) return;
      if (this.benbuGraduateSession && error instanceof BenbuGcourseBridgeNeededError) {
        await this.openBenbuGradeWebBridge('正在通过校内 VPN 网页通道读取研究生成绩…');
        return;
      }
      this.errorText = scoreErrorMessage(error instanceof Error ? error.message : '');
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async recordScores(session: EasSession, term: EasTermItem, generation: number): Promise<void> {
    if (this.demoMode || (!session.stuId && !session.username)) return;
    const type = TYPES[this.typeIndex];
    const allTerms = term.name === '全部学期';
    // 本部研究生的网页可能只提供不分学期的全量表，不可覆盖单学期的比较基线。
    if (this.benbuGraduateSession && !allTerms && this.scores.length > 0 &&
      this.scores.every(item => !item.termName.trim())) return;
    const active = (): boolean => this.generation === generation && this.session === session &&
      this.terms[this.termIndex] === term && TYPES[this.typeIndex] === type;
    const changes = await AcademicChangeStore.record(this.getUIContext().getHostContext() as common.Context,
      session, term, type, AcademicChanges.scores(this.scores, allTerms), active);
    if (active()) this.scoreChanges = changes;
  }

  private applyBenbuGradeItems(items: EasCourseScoreItem[], term: EasTermItem, fromWeb: boolean): void {
    this.resetCharts();
    this.scoreChanges = [];
    this.errorText = '';
    try {
      const filtered: BenbuGraduateScores = BenbuGraduateData.filterScoresForTerm(items, term);
      this.scores = filtered.items;
      this.summary = new OfficialScoreSummary();
      this.statistics = localScoreStatistics(filtered.items, true);
      if (BenbuGraduateData.isAllTermsOption(this.terms[this.termIndex])) {
        this.summaryMessage = fromWeb ? '已通过网页通道同步全部研究生成绩' : '已显示全部已公布研究生成绩';
      } else {
        this.summaryMessage = filtered.includesAllTerms ? '教务成绩表未区分学期，已显示全部成绩' :
          (fromWeb ? '已通过网页通道同步研究生成绩' : '教务未提供官方统计');
      }
      this.queried = true;
      if (fromWeb && this.session) void this.recordScores(this.session, term, this.generation);
    } catch (e) {
      this.scores = [];
      this.summary = new OfficialScoreSummary();
      this.statistics = localScoreStatistics([], true);
      this.summaryMessage = '无法识别成绩学期，请切换到全部学期查看';
      this.queried = true;
    }
    this.updateCharts();
  }

  private async openBenbuGradeWebBridge(initialHint: string): Promise<void> {
    const session: EasSession | undefined = this.session;
    if (session === undefined || !isBenbuGraduate(session) || DemoAccount.isSession(session)) {
      return;
    }
    if (this.terms.length === 0) {
      this.terms = [BenbuGraduateData.allTermsOption(), ...BenbuGraduateData.fallbackTerms()];
      this.rangeTerms = ScoreHistory.terms(this.terms);
      this.termIndex = 0;
    }
    EasWebLoginController.applyItpBypass();
    const generation = this.generation;
    await this.seedBenbuWebCookiesIfEmpty(session);
    if (generation !== this.generation || this.session !== session) return;
    this.loading = false;
    this.errorText = '';
    this.webGeneration++;
    this.webCtrl = new webview.WebviewController();
    this.webAttempt = 0;
    this.webInitialUrl = this.benbuGradeBridgeUrl(session);
    this.webCurrentUrl = this.webInitialUrl;
    this.webHint = initialHint;
    this.webBridgeActive = true;
    clearTimeout(this.webTimeout);
    this.webTimeout = setTimeout(() => {
      this.closeWebBridge('网页通道等待超时，请点击“重新查询”或“网页通道读取成绩”重试');
    }, 120000);
  }

  private benbuGradeBridgeUrl(session: EasSession): string {
    const xh: string = (session.stuId || session.username || '').trim();
    if (xh.length >= 4) {
      return EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.GRADE_ENTRY + '?xh=' + encodeURIComponent(xh);
    }
    return EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.GRADE_ENTRY;
  }

  private async seedBenbuWebCookiesIfEmpty(session: EasSession): Promise<void> {
    try {
      webview.WebCookieManager.putAcceptCookieEnabled(true);
      webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true);
      const existingYjsgl: string = await webview.WebCookieManager.fetchCookie(
        EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.PROFILE_PATH
      );
      if (!existingYjsgl || existingYjsgl.trim().length === 0) {
        session.webCookies.forEach((value: string, key: string) => {
          try {
            const cookiePath: string = key.toLowerCase() === 'jsessionid' ? '/yjsgl' : '/';
            webview.WebCookieManager.configCookieSync(
              EasCampusUrls.GRADUATE_BASE + '/', key + '=' + value + '; Path=' + cookiePath
            );
          } catch (_) {
          }
        });
      }
      const existingGcourse: string = await webview.WebCookieManager.fetchCookie(
        EasCampusUrls.GRADUATE_COURSE_BASE + BenbuGraduateData.GRADE_PAGE
      );
      if ((!existingGcourse || existingGcourse.trim().length === 0) && session.gcourseCookies.size > 0) {
        session.gcourseCookies.forEach((value: string, key: string) => {
          try {
            webview.WebCookieManager.configCookieSync(EasCampusUrls.GRADUATE_COURSE_BASE + '/', key + '=' + value + '; Path=/');
          } catch (_) {
          }
        });
      }
      await webview.WebCookieManager.saveCookieAsync();
    } catch (_) {
    }
  }

  private async handleBenbuGradeWebPageEnd(url: string): Promise<void> {
    const session: EasSession | undefined = this.session;
    if (!this.webBridgeActive || session === undefined) {
      return;
    }
    this.webCurrentUrl = url;
    clearTimeout(this.webProbe);
    const generation: number = this.webGeneration;
    const attempt: number = ++this.webAttempt;
    const path: string = pathOf(url);
    if (path.includes('/authserver/login') || path.includes('/authserver/reauthcheck/')) {
      this.webHint = '需要完成哈工大统一身份认证，登录后将自动读取成绩';
      return;
    }
    if (path.includes('/to-welcome')) {
      this.webHint = '课程系统返回未登录/无权限页（/to-welcome）：请返回并到“更多 → 教务账号”重新登录';
      return;
    }
    const host: string = hostOf(url);
    if (host !== hostOf(EasCampusUrls.GRADUATE_BASE) && host !== hostOf(EasCampusUrls.GRADUATE_COURSE_BASE)) {
      this.webHint = '正在完成校内 VPN 跳转，若出现登录页请完成认证…';
      return;
    }
    this.webHint = '已进入研究生系统，正在提取成绩表…';
    await this.probeBenbuGrades(session, generation, attempt, 0, false);
  }

  private async probeBenbuGrades(session: EasSession, generation: number, attempt: number,
    retry: number, manual: boolean): Promise<void> {
    if (generation !== this.webGeneration || attempt !== this.webAttempt) {
      return;
    }
    const term: EasTermItem = this.terms[this.termIndex] ?? BenbuGraduateData.fallbackTerms()[0];
    const xh: string = (session.stuId || session.username || '').trim();
    const endpoint: string = xh.length >= 4 ?
      BenbuGraduateData.GRADE_PAGE + '?xh=' + encodeURIComponent(xh) :
      BenbuGraduateData.GRADE_PAGE;
    const gcourseHost: string = JSON.stringify(EasCampusUrls.GRADUATE_COURSE_BASE);
    const script: string =
      '(function(){' +
      '  var chunks = [];' +
      '  function collect(doc, depth){' +
      '    if(!doc || depth > 3) return;' +
      '    try { if(doc.location.origin === ' + JSON.stringify(EasCampusUrls.GRADUATE_COURSE_BASE) +
      ' && doc.documentElement) chunks.push(doc.documentElement.outerHTML); } catch(e){}' +
      '    try {' +
      '      var frames = doc.querySelectorAll("iframe, frame");' +
      '      for(var i=0;i<frames.length;i++){' +
      '        try { collect(frames[i].contentDocument, depth + 1); } catch(e){}' +
      '      }' +
      '    } catch(e){}' +
      '  }' +
      '  if(location.origin === ' + gcourseHost + ' && !window.__hitaGradGradeRequested){' +
      '    window.__hitaGradGradeRequested = true;' +
      '    try {' +
      '      fetch(' + JSON.stringify(endpoint) + ', { credentials: "same-origin" })' +
      '        .then(function(r){ return r.ok ? r.text() : ""; })' +
      '        .then(function(t){ window.__hitaGradGradeHtml = t; })' +
      '        .catch(function(){ window.__hitaGradGradeRequested = false; });' +
      '    } catch(e){ window.__hitaGradGradeRequested = false; }' +
      '  }' +
      '  if(window.__hitaGradGradeHtml) chunks.push(window.__hitaGradGradeHtml);' +
      '  collect(document, 0);' +
      '  return chunks.join("\\n<!--FRAME-->\\n");' +
      '})()';

    let items: EasCourseScoreItem[] | undefined = undefined;
    let htmlCombined: string = '';
    const wc: webview.WebviewController | undefined = this.webCtrl;
    if (wc === undefined) return;
    try {
      const raw: string = await wc.runJavaScript(script);
      htmlCombined = raw.startsWith('"') ? JSON.parse(raw) as string : raw;
      if (htmlCombined.includes('没有参与研究生教学工作')) {
        this.webHint = '课程系统提示“没有参与研究生教学工作”：会话已失效或系统维护中，请重新登录教务';
        return;
      }
      items = parseLegacyScores(htmlCombined, term, false);
    } catch (_) {
    }
    if (generation !== this.webGeneration || attempt !== this.webAttempt) {
      return;
    }

    if (items === undefined || (items.length === 0 && retry < 6 && !manual)) {
      if (!manual && retry < 8) {
        this.webProbe = setTimeout(() => {
          void this.probeBenbuGrades(session, generation, attempt, retry + 1, false);
        }, 1000);
      } else {
        this.webHint = '暂未自动识别到成绩表：若页面已显示成绩，可点击右上角“立即读取”';
      }
      return;
    }

    const active = (): boolean => this.webBridgeActive && generation === this.webGeneration &&
      attempt === this.webAttempt && session === this.session;
    const verified = await BenbuGraduateBridge.accept(session, endpoint, active);
    if (!active()) return;
    if (!verified) {
      this.webHint = '无法确认网页账号与当前教务账号一致，请重新登录后再试';
      return;
    }
    this.closeWebBridge();
    this.benbuCachedAllScores = items;
    if (this.crossTerm) {
      await this.queryReal();
      return;
    }
    this.applyBenbuGradeItems(items, term, true);
  }

  private triggerManualGradeRead(): void {
    const session: EasSession | undefined = this.session;
    if (!this.webBridgeActive || session === undefined) {
      return;
    }
    clearTimeout(this.webProbe);
    const generation: number = this.webGeneration;
    const attempt: number = ++this.webAttempt;
    this.webHint = '正在读取当前网页中的成绩表…';
    void this.probeBenbuGrades(session, generation, attempt, 8, true);
  }

  private async details(item: EasCourseScoreItem): Promise<void> {
    try {
      await this.getUIContext().getPromptAction().showDialog({
        title: item.courseName,
        message: (TYPES[this.typeIndex] === ScoreTestType.CREDIT ? '学分绩：' : '成绩：') + item.displayScore() + '\n课程代码：' + (item.courseCode || '—') +
          '\n学分：' + item.credits + '\n学时：' + item.hours + '\n学期：' + item.termName +
          '\n课程性质：' + (item.courseProperty || '—') + '\n课程类别：' + (item.courseCategory || '—') +
          '\n考核方式：' + (item.assessMethod || '—') + '\n开课单位：' + (item.schoolName || '—'),
        buttons: [{ text: '知道了', color: $r('app.color.hita_primary') }]
      });
    } catch (_) {
      // 退出成绩页时对话框可能已被系统关闭。
    }
  }

  private number(value: number): string { return value < 0 ? '—' : Number(value.toFixed(2)).toString(); }

  private openTeachingEvaluation(): void {
    if (this.demoMode || this.webBridgeActive) return;
    const ui = this.getUIContext();
    const router = ui.getRouter();
    const campus = CAMPUSES[this.campusIndex];
    const studentType = this.session?.campus === campus ? this.session.getStudentType() : '1';
    if (this.presentedAsSheet) this.onClose();
    router.pushUrl({ url: 'pages/TeachingEvaluationPage', params: { campus: campus, studentType: studentType } })
      .catch(() => { ui.getPromptAction().showToast({ message: '暂时无法打开教学评价' }); });
  }

  @Builder
  metric(label: string, value: string) {
    Column({ space: HitaDesign.space2xs }) {
      Text(value || '—').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text'))
      Text(label).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
    }.layoutWeight(1).alignItems(HorizontalAlign.Center)
  }

  @Builder
  statisticsCard() {
    if (TYPES[this.typeIndex] !== ScoreTestType.MIDTERM && this.summary.available()) {
      Column({ space: HitaDesign.spaceSm }) {
        Text(this.summary.scope).fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text'))
        Row() {
          this.metric('学分绩', this.summary.weightedAverage)
          this.metric('GPA', this.summary.gpa)
          this.metric('排名', this.summary.rank ? this.summary.rank + (this.summary.total ? '/' + this.summary.total : '') : '')
        }.width('100%')
        if (this.summary.earnedCredits || this.summary.passedCourses) {
          Text('获得学分 ' + (this.summary.earnedCredits || '—') + ' · 通过课程 ' + (this.summary.passedCourses || '—'))
            .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
        }
        if (this.summary.allCourseWeightedAverage || this.summary.allPassedCourseGpa) {
          Text('全部课程学分绩 ' + (this.summary.allCourseWeightedAverage || '—') +
            ' · 全部及格课程 GPA ' + (this.summary.allPassedCourseGpa || '—'))
            .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
        }
      }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
    }
    if (TYPES[this.typeIndex] !== ScoreTestType.MIDTERM && this.summaryMessage) {
      Text(this.summaryMessage).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).width('100%')
    }
    Column({ space: 12 }) {
      Text(this.crossTerm ? '所选成绩 · ' + this.statistics.count + ' 条' : '当前列表统计 · ' + this.statistics.count + ' 门')
        .fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.hita_text')).width('100%')
      if (TYPES[this.typeIndex] !== ScoreTestType.MIDTERM && TYPES[this.typeIndex] !== ScoreTestType.CREDIT) {
        Row() {
          this.metric('通过', this.statistics.passed.toString())
          this.metric('未通过', this.statistics.failed.toString())
          this.metric('待定 / 未识别', this.statistics.pending.toString())
        }.width('100%')
        Row() {
          this.metric('平均分', this.number(this.statistics.average))
          this.metric('学分加权均分', this.number(this.statistics.weightedAverage))
        }.width('100%')
      }
      Text('学分合计 ' + this.number(this.statistics.credits) + (TYPES[this.typeIndex] === ScoreTestType.MIDTERM ||
        TYPES[this.typeIndex] === ScoreTestType.CREDIT ? '' :
        ' · 通过学分 ' + this.number(this.statistics.passedCredits)))
        .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).width('100%')
      if (TYPES[this.typeIndex] !== ScoreTestType.MIDTERM && TYPES[this.typeIndex] !== ScoreTestType.CREDIT) {
        Text(this.crossTerm ? '均分仅统计百分制成绩，重修按次计入' : '均分仅统计百分制成绩')
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).width('100%')
      }
    }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
  }

  @Builder
  private rangeSelector(start: boolean) {
    Select(this.rangeOptions())
      .selected(this.reverseTermIndex(start ? this.rangeStart : this.rangeEnd))
      .value(ScoreHistory.label(this.rangeTerms[start ? this.rangeStart : this.rangeEnd]))
      .font({ size: HitaDesign.caption })
      .accessibilityText(start ? '起始学期' : '结束学期')
      .onSelect((index: number) => this.changeRange(this.reverseTermIndex(index), start))
      .layoutWeight(1)
  }

  @Builder
  private queryFilters() {
    Column() {
      Row({ space: 12 }) {
        Select(CAMPUS_NAMES.map((name: string): SelectOption => ({ value: name })))
          .selected(this.campusIndex).value(CAMPUS_NAMES[this.campusIndex]).layoutWeight(1)
          .enabled(!this.demoMode)
          .onSelect((index: number) => {
            if (this.demoMode || index === this.campusIndex) return;
            this.campusIndex = index; this.typeIndex = 0; this.viewIndex = 0; this.terms = []; this.loadTerms();
          })
        if (!this.graduateScores) {
          Select(TYPE_NAMES.slice(0, this.campusIndex === 0 ? 2 : (CAMPUSES[this.campusIndex] === EasCampus.WEIHAI ? 5 : 4)).map((name: string): SelectOption => ({ value: name })))
            .selected(this.typeIndex).value(TYPE_NAMES[this.typeIndex]).layoutWeight(1).enabled(this.terms.length > 0)
            .onSelect((index: number) => {
              if (this.typeIndex === index) return;
              this.typeIndex = index;
              void this.queryReal();
            })
        }
      }.width('100%').padding({ top: 8, bottom: 8 })
      Row({ space: HitaDesign.spaceXs }) {
        if (this.crossTerm && this.rangeTerms.length > 1) {
          this.rangeSelector(true)
          Text('至').fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
          this.rangeSelector(false)
        } else {
          Select(this.terms.map((term: EasTermItem): SelectOption => ({ value: term.name })))
            .selected(this.termIndex).value(this.terms[this.termIndex]?.name ?? '学期').enabled(this.terms.length > 0)
            .onSelect((index: number) => {
              if (this.termIndex === index) return;
              this.termIndex = index;
              void this.queryReal();
            })
            .layoutWeight(1)
        }
        if (this.rangeTerms.length > 1 && !this.demoMode) {
          HitaButton({ label: this.crossTerm ? '按学期' : '跨学期', buttonHeight: HitaDesign.compactControlHeight,
            disabled: this.loading && !this.crossTerm, fitContent: true,
            variant: HitaButtonVariant.SECONDARY, onTap: () => this.toggleRange() })
        }
      }.width('100%').margin({ bottom: HitaDesign.spaceSm })
      if (this.crossTerm && this.queried) {
        Search({ value: this.courseQuery, placeholder: '搜索课程名称或课号' })
          .width('100%').height(HitaDesign.minTouchTarget)
          .backgroundColor($r('app.color.hita_surface')).fontColor($r('app.color.hita_text'))
          .onChange((value: string) => { this.filterHistory(value); })
        if (this.historyHint) {
          Row({ space: HitaDesign.spaceXs }) {
            Text(this.historyHint).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).layoutWeight(1)
            if (this.canRetryHistory) {
              HitaButton({ label: '重试', buttonHeight: HitaDesign.compactControlHeight, fitContent: true,
                onTap: () => { void this.queryReal(); } })
            }
          }.width('100%').margin({ top: HitaDesign.spaceXs })
        }
      }
    }.width('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.webBridgeActive && this.webCtrl !== undefined && this.webInitialUrl.length > 0) {
        Column() {
          Blank().height(HEADER_HEIGHT);
          Column({ space: HitaDesign.space2xs }) {
            Text(this.webHint)
              .fontSize(HitaDesign.caption)
              .fontColor($r('app.color.hita_primary'))
              .width('100%');
            if (this.webCurrentUrl.length > 0) {
              Text(hostOf(this.webCurrentUrl))
                .fontSize(HitaDesign.label)
                .fontColor($r('app.color.hita_text_secondary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .width('100%');
            }
          }
          .width('100%')
          .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.spaceXs, bottom: HitaDesign.spaceXs })
          .backgroundColor($r('app.color.hita_selected_e8f3fd'));
          Web({ src: this.webInitialUrl, controller: this.webCtrl })
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .databaseAccess(true)
            .mixedMode(MixedMode.All)
            .multiWindowAccess(true)
            .allowWindowOpenMethod(true)
            .onControllerAttached(() => {
              try {
                this.webCtrl?.setCustomUserAgent(EasUserAgent.SHENZHEN_DESKTOP);
              } catch (_) {
              }
            })
            .onWindowNew((event) => {
              if (event && event.targetUrl && event.targetUrl.length > 0) {
                try {
                  this.webCtrl?.loadUrl(event.targetUrl);
                } catch (_) {
                }
              }
            })
            .onPageEnd((event) => {
              void this.handleBenbuGradeWebPageEnd(event?.url ?? '');
            })
            .onLoadFinished((event) => {
              if (event && event.url && event.url !== this.webCurrentUrl) {
                void this.handleBenbuGradeWebPageEnd(event.url);
              }
            })
            .width('100%')
            .layoutWeight(1);
        }
        .width('100%')
        .height('100%');
      } else if (this.loading || this.errorText) {
        Column() {
          this.queryFilters()
          if (this.loading) {
            Column({ space: 12 }) {
              LoadingProgress().width(40).height(40)
              Text(this.currentQuery || '正在查询成绩…').fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
            }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
          } else if (this.errorText) {
            Column({ space: HitaDesign.spaceMd }) {
              Text(this.errorText).fontSize(HitaDesign.body).fontColor($r('app.color.hita_text')).textAlign(TextAlign.Center)
              HitaButton({ label: '重新查询', buttonHeight: HitaDesign.controlHeight, fitContent: true,
                onTap: () => this.loadTerms() })
              if (this.benbuGraduateSession) {
                HitaButton({ label: '网页通道读取成绩', buttonHeight: HitaDesign.controlHeight, fitContent: true,
                  onTap: () => { void this.openBenbuGradeWebBridge('正在通过校内 VPN 网页通道读取研究生成绩…'); } })
              }
            }.width('100%').layoutWeight(1).padding(28).justifyContent(FlexAlign.Center)
          }
        }.width('100%').height('100%')
          .padding({ left: 16, right: 16, top: HEADER_HEIGHT, bottom: 16 + this.navBarInset })
      } else if (this.queried) {
        Scroll(this.pageScroller) {
          Column({ space: 12 }) {
            this.queryFilters()
            if (!this.demoMode && TYPES[this.typeIndex] !== ScoreTestType.CREDIT) {
              CourseModeSegment({
                labels: TYPES[this.typeIndex] === ScoreTestType.MIDTERM ? ['成绩', '分布'] : ['成绩', '分布', '趋势'],
                selectedIndex: this.viewIndex, onSelect: (index: number) => this.selectView(index)
              }).width('100%')
            }
            if (this.viewIndex === 0) {
              if (this.scoreChanges.length > 0) {
                AcademicChangesCard({ changes: this.scoreChanges,
                  onOpen: (index: number) => { if (this.scores[index]) void this.details(this.scores[index]); } })
              }
              this.statisticsCard()
            } else if (this.viewIndex === 1) {
              ScoreDistributionCard({
                distribution: this.distribution, selected: this.selectedBand, midterm: TYPES[this.typeIndex] === ScoreTestType.MIDTERM,
                onSelect: (index: number) => { this.selectedBand = this.selectedBand === index ? -1 : index; }
              })
            } else if (this.trendLoading) {
              LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color($r('app.color.hita_primary'))
              Text('正在读取各学期成绩…').fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
            } else if (this.trend) {
              ScoreTrendCard({ trend: this.trend, onRetry: () => { void this.loadTrend(); } })
            }
            if (this.viewIndex !== 2) {
              if (this.scores.length === 0) {
                Text(this.crossTerm && this.courseQuery.trim() ? '所选学期没有匹配的课程' : '所选学期及成绩类型暂无成绩')
                  .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).margin(HitaDesign.spaceLg)
              }
              ForEach(this.shownScores(), (item: EasCourseScoreItem) => {
                Column({ space: 8 }) {
                  Row({ space: 12 }) {
                    Text(item.courseName).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text')).layoutWeight(1)
                    Text(item.displayScore()).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
                      .fontColor(TYPES[this.typeIndex] === ScoreTestType.CREDIT || TYPES[this.typeIndex] === ScoreTestType.MIDTERM ?
                        $r('app.color.hita_primary') :
                        scoreBandColor(ScoreDistribution.band(item)))
                  }.width('100%')
                  Text([this.crossTerm || this.terms[this.termIndex]?.name === '全部学期' ? item.termName : '',
                    item.courseCode, item.courseProperty, item.credits + ' 学分'].filter((v: string) => v.length > 0).join(' · '))
                    .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).width('100%')
                }.width('100%').padding(16).borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
                  .onClick(() => this.details(item))
              })
            }
          }.width('100%').padding({ left: 16, right: 16, top: HEADER_HEIGHT, bottom: 16 + this.navBarInset })
        }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Off)
          .onDidScroll(() => {
            this.fadeOpacity = HeaderFade.opacity(this.pageScroller.currentOffset().yOffset);
          })
      }

      HeaderFadeMask({ maskOpacity: this.fadeOpacity, headerHeight: HEADER_HEIGHT })

      ImmersiveHeader({ barHeight: HEADER_HEIGHT, materialEnabled: !this.presentedAsSheet ||
        CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceXs }) {
          HeaderBackButton({ onBack: () => {
            if (this.webBridgeActive) this.closeWebBridge();
            else if (this.presentedAsSheet) this.onClose();
            else this.getUIContext().getRouter().back();
          } })
          Text(this.webBridgeActive ? '网页通道读取成绩' : '成绩与统计').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text'))
            .minFontSize(HitaDesign.body).maxFontSize(HitaDesign.title)
            .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.webBridgeActive) {
            HeaderActionButton({ label: '立即读取', disabled: false,
              materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(),
              onTap: () => this.triggerManualGradeRead() })
          } else {
            HeaderActionButton({ label: '教学评价', disabled: this.demoMode,
              materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(),
              onTap: () => this.openTeachingEvaluation() })
            HeaderActionButton({ label: '刷新', disabled: this.loading,
              materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(),
              onTap: () => this.loadTerms() })
          }
        }.width('100%').height(HEADER_HEIGHT).padding({ left: 16, right: 16 })
          .alignItems(VerticalAlign.Center).hitTestBehavior(HitTestMode.Transparent)
      }
    }.width('100%').height('100%')
      .padding({ top: this.presentedAsSheet ? 0 : this.statusBarInset })
      .backgroundColor(this.presentedAsSheet ? CompatibleSheetMaterial.bodyColor($r('app.color.hita_page')) :
        $r('app.color.hita_page'))
      .attributeModifier(new CompatibleLightModifier(24, this.presentedAsSheet &&
        CompatibleSheetMaterial.isEnabled(), true))
  }
}

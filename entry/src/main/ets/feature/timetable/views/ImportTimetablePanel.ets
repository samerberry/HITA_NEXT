import { BenbuGraduateBridge } from '../../eas/webLogin/BenbuGraduateBridge';
import { HitaDesign } from '../../../common/theme/HitaDesign';
/** Android-style timetable import configuration page. */
import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HitaButton } from '../../../common/components/HitaButton';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { CompatibleMaterialModifier } from '../../../common/theme/CompatibleMaterialModifier';
import { HeaderFadeMask } from '../../../common/components/HeaderFadeMask';
import { HeaderFade } from '../../../common/theme/HeaderFade';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../../../common/theme/StatusBarInset';
import { CompatibleLightModifier } from '../../../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { EasApiClient } from '../../eas/EasApiClient';
import { EasCampus, EasSession } from '../../eas/EasSession';
import { EasSessionStore } from '../../eas/EasSessionStore';
import { EasDataProvider } from '../../eas/EasDataProvider';
import { ShenzhenSelectionPreview } from '../../eas/data/ShenzhenSelectionPreview';
import { isWeihaiGraduate } from '../../eas/data/WeihaiGraduateTimetable';
import { BenbuGcourseBridgeNeededError, BenbuGraduateData, isBenbuGraduate } from '../../eas/data/BenbuGraduateData';
import { EasCampusUrls, EasUserAgent } from '../../eas/webLogin/EasWebLoginConfig';
import { EasWebLoginController } from '../../eas/webLogin/EasWebLoginController';
import { hostOf, pathOf } from '../../eas/webLogin/EasWebLoginProbe';
import { EasUserMessages } from '../../eas/EasUserMessages';
import { EasImportResult, EasReimportConfirm, EasTermStartResult, EasTimetableImporter } from '../../eas/EasTimetableImporter';
import { TimetableConflict } from '../data/TimetableUpdateDiff';
import { TimetableUpdateDialog } from './TimetableUpdateDialog';
import { ShenzhenSelectionPanel } from './ShenzhenSelectionPanel';
import { WeihaiPhysicsPanel } from './WeihaiPhysicsPanel';
import { EasCourseItem, EasTermItem } from '../../eas/model/EasModels';
import { EasTimeInDay, EasTimePeriodInDay, EasTimetable } from '../../../common/model/timetable/TimetableModels';
import { TimetableSelectionStore } from '../data/TimetableSelectionStore';
import { HitaColors } from '../../../common/theme/HitaColors';

const HEADER_HEIGHT: number = 64;
const PERIOD_BADGE_SIZE: number = 32;
const PAGE_BG: ResourceColor = $r('app.color.hita_page');
const PAGE_BG_RGB: string = '245,246,248';
const CARD_BG: ResourceColor = $r('app.color.hita_surface');
const TEXT_PRIMARY: ResourceColor = $r('app.color.hita_text');
const TEXT_SECONDARY: ResourceColor = $r('app.color.hita_text_secondary');

interface ImportTermOption {
  term: EasTermItem;
  label: string;
  order: number;
}

function importTermOption(term: EasTermItem): ImportTermOption {
  const years = /^(\d{4})(?:\s*[-－]\s*(\d{4}))?$/.exec(term.yearCode.trim());
  const season = /[春夏秋冬寒]/.exec(term.termName)?.[0] ?? ['', '秋', '春', '夏', '冬'][Number(term.termCode)];
  if (!years || !season) return { term, label: term.name || term.getCode(), order: 0 };
  // 秋季属于学年起始年，春夏属于次年。显示和排序按实际年份，查询仍使用教务原始学期。
  const year = season === '秋' ? years[1] : years[2] || years[1];
  const label = year + '年' + (season === '寒' ? '寒假' : season + '季');
  return { term, label, order: Number(year) * 10 + '寒冬春夏秋'.indexOf(season) };
}

@Component
export struct ImportTimetablePanel {
  @Prop presentedAsSheet: boolean = false;
  @Prop visible: boolean = true;
  @Prop timetableId: string = '';
  onBackReady: (handler: () => boolean) => void = () => {};
  onBusy: (busy: boolean) => void = () => {};
  onClose: () => void = () => {};
  onImported: () => void = () => {};
  onSynced: () => void = () => {};
  @State private subview: string = '';
  private selectionBack: (() => boolean) | undefined = undefined;
  private simulationHint: EasTermItem | undefined = undefined;
  @State terms: EasTermItem[] = [];
  @State selectedTermIndex: number = -1;
  @State startTime: number = 0;
  @State detailsLoading: boolean = false;
  @State dateNotice: string = '';
  @State schedule: EasTimePeriodInDay[] = [];
  @State loading: boolean = true;
  @State importing: boolean = false;
  @State message: string = '';
  @State error: string = '';
  @State fadeOpacity: number = 0;
  /** 当前课表是手建或 ICS 导入时，可把教务课表合并进去并让它随教务更新。 */
  @State mergeTarget: EasTimetable | undefined = undefined;
  @State mergeIntoCurrent: boolean = false;
  @State isBenbuGradSession: boolean = false;
  @State webBridgeActive: boolean = false;
  @State webBridgeHint: string = '正在通过校内 VPN 网页通道连接研究生课程系统…';
  @StorageProp('hita_status_bar_vp') statusBarInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  @State private session: EasSession | undefined = undefined;
  private pageScroller: Scroller = new Scroller();
  private detailsGeneration: number = 0;
  private webCtrl: webview.WebviewController | undefined = undefined;
  private webFetchDone: boolean = false;
  private webGeneration: number = 0;
  private webAttempt: number = 0;
  private webProbeTimer: number = -1;
  private webTimeoutTimer: number = -1;
  private webCurrentUrl: string = '';

  async aboutToAppear(): Promise<void> {
    this.onBackReady(() => this.handleBack());
    await this.load();
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.error = '';
    this.session = undefined;
    const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
    await EasSessionStore.getInstance().init(ctx);
    const campus: EasCampus | undefined = await EasSessionStore.getInstance().loadLastCampus();
    let session = campus !== undefined ? await EasSessionStore.getInstance().load(campus) :
      await EasSessionStore.getInstance().loadPreferred();
    if (session === undefined || !session.isLogin()) {
      session = await EasSessionStore.getInstance().loadPreferred();
    }
    if (session === undefined || !session.isLogin()) {
      this.loading = false;
      this.isBenbuGradSession = false;
      this.error = '请先登录教务系统';
      return;
    }
    this.isBenbuGradSession = isBenbuGraduate(session);
    try {
      await this.loadMergeTarget(ctx);
      // 实验平台独立于教务学期接口，即使学期加载失败也可直接打开。
      this.session = session;
      const provider: EasDataProvider = new EasDataProvider(new EasApiClient());
      this.terms = await provider.getAllTerms(session);
      this.selectedTermIndex = 0;
      for (let i: number = 0; i < this.terms.length; i++) {
        if (this.terms[i].isCurrent) {
          this.selectedTermIndex = i;
          break;
        }
      }
      await this.loadTermDetails();
    } catch (e) {
      if (this.isBenbuGradSession && e instanceof BenbuGcourseBridgeNeededError) {
        this.terms = BenbuGraduateData.fallbackTerms();
        this.selectedTermIndex = 0;
        await this.loadTermDetails();
        this.message = '已就绪：若直连受 VPN 校验限制，将自动启用网页通道同步课表';
      } else {
        this.error = EasUserMessages.fromError(e instanceof Error ? e.message : String(e),
          '无法加载课表信息，请稍后重试');
      }
    } finally {
      this.loading = false;
    }
  }

  private async loadMergeTarget(ctx: common.Context): Promise<void> {
    try {
      await TimetableSelectionStore.getInstance().init(ctx);
      const id: string = await TimetableSelectionStore.getInstance().load();
      // 独立路由没有首页传入的当前课表，复用这里读取的本地选择。
      if (!this.presentedAsSheet) this.timetableId = id;
      if (id.length === 0) {
        return;
      }
      const rdb: RdbHelper = RdbHelper.getInstance();
      await rdb.init(ctx);
      const current: EasTimetable | undefined = await rdb.getTimetableById(id);
      if (current !== undefined && !EasTimetableImporter.isEasTimetable(current)) {
        this.mergeTarget = current;
      }
    } catch (_) {
      // 读不到当前课表时只提供新建导入。
    }
  }

  private closeTimer: number = -1;
  private editedDialog: CustomDialogController | undefined = undefined;

  aboutToDisappear(): void {
    this.detailsGeneration++;
    this.closeBenbuWebBridge();
    if (this.closeTimer >= 0) {
      clearTimeout(this.closeTimer);
      this.closeTimer = -1;
    }
  }

  private closeBenbuWebBridge(errorMessage: string = ''): void {
    this.webGeneration++;
    this.webBridgeActive = false;
    if (this.webProbeTimer >= 0) {
      clearTimeout(this.webProbeTimer);
      this.webProbeTimer = -1;
    }
    if (this.webTimeoutTimer >= 0) {
      clearTimeout(this.webTimeoutTimer);
      this.webTimeoutTimer = -1;
    }
    if (errorMessage.length > 0) {
      this.error = errorMessage;
    }
  }

  private async loadTermDetails(): Promise<void> {
    const generation: number = ++this.detailsGeneration;
    const term: EasTermItem | undefined = this.selectedTerm();
    const session: EasSession | undefined = this.session;
    this.startTime = 0;
    this.dateNotice = '';
    this.error = '';
    this.message = '';
    if (term === undefined || session === undefined) {
      this.detailsLoading = false;
      return;
    }
    this.detailsLoading = true;
    this.schedule = ImportTimetablePanel.defaultSchedule(session.campus);
    try {
      const rdb: RdbHelper = RdbHelper.getInstance();
      await rdb.init(this.getUIContext().getHostContext() as common.Context);
      const provider: EasDataProvider = new EasDataProvider(new EasApiClient());
      const start: EasTermStartResult = await EasTimetableImporter.loadStartDate(rdb, provider, session, term);
      let schedule: EasTimePeriodInDay[] = ImportTimetablePanel.defaultSchedule(session.campus);
      if (isBenbuGraduate(session)) {
        schedule = BenbuGraduateData.schedule();
      } else if (isWeihaiGraduate(session)) {
        schedule = await provider.getWeihaiGraduateSchedule(session, term);
      } else if (session.demoMode || session.campus === EasCampus.SHENZHEN) {
        try {
          const remote: EasTimePeriodInDay[] = await provider.getShenzhenScheduleStructure(session, term);
          if (remote.length > 0) {
            schedule = remote;
          }
        } catch (e) {
          // The optional bell schedule does not invalidate the calendar date.
        }
      }
      if (generation !== this.detailsGeneration) {
        return;
      }
      this.startTime = start.startTime;
      this.schedule = schedule;
      this.dateNotice = start.fromSaved ? '校历暂不可用，已保留本地日期，请核对' :
        start.startTime > 0 ? '' : '未获取到开学日期，请手动选择';
    } catch (e) {
      if (generation === this.detailsGeneration) {
        this.error = EasUserMessages.fromError(e instanceof Error ? e.message : String(e),
          '无法读取教务校历，请稍后重试或手动选择日期');
      }
    } finally {
      if (generation === this.detailsGeneration) {
        this.detailsLoading = false;
      }
    }
  }

  private selectedTerm(): EasTermItem | undefined {
    if (this.selectedTermIndex < 0 || this.selectedTermIndex >= this.terms.length) {
      return undefined;
    }
    return this.terms[this.selectedTermIndex];
  }

  private canImportExperiments(): boolean {
    const session = this.session;
    return session?.campus === EasCampus.WEIHAI && !session.demoMode && session.getStudentType() === '1';
  }

  private canPreviewSelection(): boolean {
    const session = this.session;
    return session?.campus === EasCampus.SHENZHEN && !session.demoMode && !this.loading && !this.detailsLoading &&
      this.selectedTerm() !== undefined && ShenzhenSelectionPreview.canPreview(this.startTime);
  }

  private canSimulateSelection(): boolean {
    return this.session?.campus === EasCampus.SHENZHEN && !this.session.demoMode && !this.canPreviewSelection();
  }

  private openSubview(): void {
    if (!this.visible || this.importing || this.closeTimer >= 0 || this.subview) return;
    if (this.canImportExperiments()) this.subview = 'experiments';
    else if (this.canPreviewSelection()) this.subview = 'selection';
    else if (this.canSimulateSelection()) {
      this.simulationHint = this.loading ? undefined : this.selectedTerm();
      this.subview = 'simulation';
    }
  }

  private setBusy(busy: boolean): void {
    if (this.importing === busy) return;
    this.importing = busy;
    this.onBusy(busy);
  }

  private handleBack(): boolean {
    if (!this.visible || this.importing) return true;
    if (this.subview) {
      if (this.selectionBack?.()) return true;
      this.selectionBack = undefined;
      this.subview = '';
      return true;
    }
    if (this.webBridgeActive) {
      this.closeBenbuWebBridge();
      return true;
    }
    return false;
  }

  private selectedTermLabel(): string {
    const current = this.selectedTerm();
    return current ? importTermOption(current).label : '未选择学期';
  }

  private chooseTerm(): void {
    if (this.terms.length === 0 || this.importing) {
      return;
    }
    const options = this.terms.map(importTermOption)
      .sort((a: ImportTermOption, b: ImportTermOption): number => b.order - a.order);
    const current = this.selectedTerm();
    this.getUIContext().showTextPickerDialog({
      range: options.map((option: ImportTermOption): string => option.label),
      selected: Math.max(0, options.findIndex((option: ImportTermOption): boolean => option.term.equalsKey(current))),
      canLoop: false,
      onAccept: async (result: TextPickerResult) => {
        if (typeof result.index !== 'number' || !options[result.index]) return;
        const chosen = options[result.index].term;
        const index = this.terms.findIndex((term: EasTermItem): boolean => term.equalsKey(chosen));
        if (index < 0) return;
        this.selectedTermIndex = index;
        await this.loadTermDetails();
      }
    });
  }

  private chooseStartDate(): void {
    if (this.detailsLoading || this.importing) {
      return;
    }
    const generation: number = this.detailsGeneration;
    this.getUIContext().showDatePickerDialog({
      selected: this.startTime > 0 ? new Date(this.startTime) : new Date(),
      onDateAccept: (date: Date) => {
        if (generation !== this.detailsGeneration || this.importing) {
          return;
        }
        this.startTime = EasTimetable.mondayMsOf(date.getTime());
        this.dateNotice = '';
        this.error = '';
      }
    });
  }

  private editPeriod(index: number): void {
    if (this.detailsLoading || this.importing || index < 0 || index >= this.schedule.length) {
      return;
    }
    const period: EasTimePeriodInDay = this.schedule[index];
    this.getUIContext().getPromptAction().showActionMenu({
      title: '第 ' + (index + 1).toString() + ' 节',
      buttons: [
        { text: '调整开始时间', color: HitaColors.primary },
        { text: '调整结束时间', color: HitaColors.primary },
        { text: '恢复默认时间', color: HitaColors.primary }
      ]
    }).then((result) => {
      if (result.index === 0) {
        this.pickPeriodTime(index, true);
      } else if (result.index === 1) {
        this.pickPeriodTime(index, false);
      } else if (result.index === 2) {
        const defaults: EasTimePeriodInDay[] = this.session === undefined ?
          EasTimetable.getDefaultTimeStructure() : ImportTimetablePanel.defaultSchedule(this.session.campus);
        if (index < defaults.length) {
          const next: EasTimePeriodInDay[] = this.schedule.slice();
          next[index] = defaults[index].clone();
          this.schedule = next;
        }
      }
    }).catch(() => {
    });
  }

  private pickPeriodTime(index: number, from: boolean): void {
    const current: EasTimeInDay = from ? this.schedule[index].from : this.schedule[index].to;
    const selected: Date = new Date(2000, 0, 1, current.hour, current.minute, 0, 0);
    this.getUIContext().showTimePickerDialog({
      selected: selected,
      useMilitaryTime: true,
      onAccept: (value: TimePickerResult) => {
        const existing: EasTimePeriodInDay = this.schedule[index];
        const nextFrom: EasTimeInDay = from ? new EasTimeInDay(value.hour, value.minute) : existing.from;
        const nextTo: EasTimeInDay = from ? existing.to : new EasTimeInDay(value.hour, value.minute);
        if (nextTo.compareTo(nextFrom) <= 0) {
          this.getUIContext().getPromptAction().showToast({ message: '结束时间必须晚于开始时间' });
          return;
        }
        const next: EasTimePeriodInDay[] = this.schedule.slice();
        next[index] = new EasTimePeriodInDay(nextFrom, nextTo);
        this.schedule = next;
      }
    });
  }

  private async import(): Promise<void> {
    if (this.importing || this.detailsLoading ||
      this.selectedTerm() === undefined || this.session === undefined) {
      return;
    }
    if (this.startTime <= 0) {
      this.dateNotice = '请先选择第一教学周的日期';
      this.chooseStartDate();
      return;
    }
    this.setBusy(true);
    this.message = '';
    this.error = '';
    try {
      const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
      const confirm: EasReimportConfirm = {
        updateEdited: (conflicts: TimetableConflict[]): Promise<string[]> => this.askUpdateEdited(conflicts),
        replaceAll: (reason: string): Promise<boolean> => this.askReplaceAll(reason)
      };
      const result: EasImportResult = await EasTimetableImporter.importCurrent(ctx,
        this.selectedTerm() as EasTermItem, this.startTime, this.schedule, undefined, confirm,
        this.mergeIntoCurrent && this.mergeTarget !== undefined ? this.mergeTarget.id : undefined);
      if (result.success && result.timetable !== undefined) {
        await TimetableSelectionStore.getInstance().init(ctx);
        await TimetableSelectionStore.getInstance().save(result.timetable.id);
        this.message = result.message;
        this.getUIContext().getPromptAction().showToast({ message: result.message });
        this.onImported();
        // Cleared when the panel goes away first, so it can never close another page or sheet.
        this.closeTimer = setTimeout(() => {
          this.closeTimer = -1;
          this.close();
        }, 500);
      } else if (result.needsWebBridge && this.isBenbuGradSession) {
        this.setBusy(false);
        await this.openBenbuWebBridge();
        return;
      } else if (!result.cancelled) {
        this.error = result.message.length > 0 ? result.message : '导入课表失败';
      }
    } catch (e) {
      if (e instanceof BenbuGcourseBridgeNeededError && this.isBenbuGradSession) {
        this.setBusy(false);
        await this.openBenbuWebBridge();
        return;
      }
      this.error = EasUserMessages.fromError(e instanceof Error ? e.message : String(e),
        '导入课表失败，请稍后重试');
    } finally {
      this.setBusy(false);
      if (this.visible && this.error.length > 0) {
        try { this.getUIContext().getPromptAction().showToast({ message: this.error }); } catch (_) {}
      }
    }
  }

  private async openBenbuWebBridge(): Promise<void> {
    const session: EasSession | undefined = this.session;
    if (session === undefined || !isBenbuGraduate(session)) {
      return;
    }
    if (this.terms.length === 0) {
      this.terms = BenbuGraduateData.fallbackTerms();
      this.selectedTermIndex = 0;
    }
    if (this.startTime <= 0) {
      const sel: EasTermItem | undefined = this.selectedTerm();
      this.startTime = ImportTimetablePanel.defaultBenbuGradTermStart(sel);
    }
    EasWebLoginController.applyItpBypass();
    await this.seedBenbuWebCookiesIfEmpty(session);
    this.webFetchDone = false;
    this.error = '';
    this.webGeneration++;
    this.webAttempt = 0;
    this.webCurrentUrl = EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.TIMETABLE_ENTRY;
    this.webCtrl = new webview.WebviewController();
    this.webBridgeHint = '正在通过校内 VPN 网页通道打通研究生课程系统…';
    this.webBridgeActive = true;
    if (this.webTimeoutTimer >= 0) {
      clearTimeout(this.webTimeoutTimer);
    }
    this.webTimeoutTimer = setTimeout(() => {
      this.webTimeoutTimer = -1;
      this.closeBenbuWebBridge('网页通道等待超时，请重试或重新登录教务');
    }, 120000);
  }

  private static defaultBenbuGradTermStart(term: EasTermItem | undefined): number {
    if (term !== undefined && /^\d{4}-\d{4}$/.test(term.yearCode)) {
      const startYear: number = Number(term.yearCode.substring(0, 4));
      if (term.termCode === '1') {
        return EasTimetable.mondayMsOf(new Date(startYear, 8, 1).getTime());
      }
      if (term.termCode === '2') {
        return EasTimetable.mondayMsOf(new Date(startYear + 1, 2, 1).getTime());
      }
      if (term.termCode === '3') {
        return EasTimetable.mondayMsOf(new Date(startYear + 1, 6, 1).getTime());
      }
    }
    return EasTimetable.mondayMsOf(Date.now());
  }

  private async seedBenbuWebCookiesIfEmpty(session: EasSession): Promise<void> {
    try {
      webview.WebCookieManager.putAcceptCookieEnabled(true);
      webview.WebCookieManager.putAcceptThirdPartyCookieEnabled(true);
      const existingYjsglScoped: string = await webview.WebCookieManager.fetchCookie(
        EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.PROFILE_PATH
      );
      if (!existingYjsglScoped || existingYjsglScoped.trim().length === 0) {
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
        EasCampusUrls.GRADUATE_COURSE_BASE + BenbuGraduateData.COURSE_TIMETABLE_CURRENT
      );
      if ((!existingGcourse || existingGcourse.trim().length === 0) && session.gcourseCookies.size > 0) {
        session.gcourseCookies.forEach((value: string, key: string) => {
          try {
            webview.WebCookieManager.configCookieSync(
              EasCampusUrls.GRADUATE_COURSE_BASE + '/', key + '=' + value + '; Path=/'
            );
          } catch (_) {
          }
        });
      }
      await webview.WebCookieManager.saveCookieAsync();
    } catch (_) {
    }
  }

  private async handleBenbuWebPageEnd(url: string): Promise<void> {
    if (!this.webBridgeActive || this.webFetchDone || url.length === 0) {
      return;
    }
    this.webCurrentUrl = url;
    if (this.webProbeTimer >= 0) {
      clearTimeout(this.webProbeTimer);
      this.webProbeTimer = -1;
    }
    const generation: number = this.webGeneration;
    const attempt: number = ++this.webAttempt;
    const host: string = hostOf(url);
    const path: string = pathOf(url);
    if (path.includes('/authserver/login') || path.includes('/authserver/reauthcheck/')) {
      this.webBridgeHint = 'VPN / 统一认证需要验证，请在下方网页完成登录后自动继续';
      return;
    }
    if (host === hostOf(EasCampusUrls.GRADUATE_COURSE_BASE)) {
      if (path.includes('/to-welcome')) {
        this.webBridgeHint = '正在完成课程系统身份交接；若长期停留此页请返回重新登录教务';
        return;
      }
      this.webBridgeHint = '已进入研究生课程系统，正在直接读取个人课表…';
      await this.extractBenbuTimetableFromWebView(generation, attempt, 0, false);
    } else if (host === hostOf(EasCampusUrls.GRADUATE_BASE)) {
      this.webBridgeHint = '正在从研究生管理系统跳转至课程系统…';
    } else {
      this.webBridgeHint = '正在完成校内 VPN 跳转，若出现登录页请完成认证…';
    }
  }

  private triggerManualTimetableRead(): void {
    if (!this.webBridgeActive || this.webFetchDone) {
      return;
    }
    if (this.webProbeTimer >= 0) {
      clearTimeout(this.webProbeTimer);
      this.webProbeTimer = -1;
    }
    const generation: number = this.webGeneration;
    const attempt: number = ++this.webAttempt;
    let liveUrl: string = this.webCurrentUrl;
    try {
      const u: string = this.webCtrl?.getUrl() ?? '';
      if (u.length > 0) liveUrl = u;
    } catch (_) {
    }
    if (hostOf(liveUrl) !== hostOf(EasCampusUrls.GRADUATE_COURSE_BASE)) {
      this.webBridgeHint = '尚未进入课程系统，正在重新打开课表入口…';
      try {
        this.webCtrl?.loadUrl(EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.TIMETABLE_ENTRY);
      } catch (_) {
      }
      return;
    }
    this.webBridgeHint = '正在读取当前网页中的研究生课表…';
    void this.extractBenbuTimetableFromWebView(generation, attempt, 8, true);
  }

  private async extractBenbuTimetableFromWebView(generation: number, attempt: number,
    retry: number, manual: boolean): Promise<void> {
    const term: EasTermItem | undefined = this.selectedTerm();
    const session: EasSession | undefined = this.session;
    const wc: webview.WebviewController | undefined = this.webCtrl;
    if (term === undefined || session === undefined || wc === undefined || this.webFetchDone ||
      generation !== this.webGeneration || attempt !== this.webAttempt) {
      return;
    }
    let xh: string = (session.stuId || session.username || '').trim();
    if (xh.length < 4) {
      try {
        const resp = await BenbuGraduateData.verifyLogin(session.webCookies, 10000);
        xh = BenbuGraduateData.studentId(resp);
        if (xh.length >= 4) {
          session.stuId = xh;
        }
      } catch (_) {
      }
    }
    if (xh.length < 4) {
      this.webBridgeHint = '未读取到研究生学号，请返回重新登录教务后再试';
      return;
    }

    const primaryEndpoint: string = (term.isCurrent ? BenbuGraduateData.COURSE_TIMETABLE_CURRENT :
      BenbuGraduateData.COURSE_TIMETABLE_HISTORY) + '?xh=' + encodeURIComponent(xh) +
      '&xnxq=' + encodeURIComponent(term.getCode()) + (term.isCurrent ? '&ys=1' : '');
    const secondaryEndpoint: string = (term.isCurrent ? BenbuGraduateData.COURSE_TIMETABLE_HISTORY :
      BenbuGraduateData.COURSE_TIMETABLE_CURRENT) + '?xh=' + encodeURIComponent(xh) +
      '&xnxq=' + encodeURIComponent(term.getCode()) + (term.isCurrent ? '' : '&ys=1');
    const gcourseHost: string = JSON.stringify(EasCampusUrls.GRADUATE_COURSE_BASE);
    const script: string =
      '(function(){' +
      '  if(location.origin !== ' + gcourseHost + '){' +
      '    return JSON.stringify({ status: 0, hostMismatch: true, body: "" });' +
      '  }' +
      '  function fetchSync(ep){' +
      '    try {' +
      '      var xhr = new XMLHttpRequest();' +
      '      xhr.open("GET", ep, false);' +
      '      xhr.setRequestHeader("X-Requested-With", "XMLHttpRequest");' +
      '      xhr.setRequestHeader("Accept", "application/json, text/plain, */*");' +
      '      xhr.send(null);' +
      '      return { status: xhr.status, body: xhr.responseText || "" };' +
      '    } catch(e){ return { status: 0, body: "" }; }' +
      '  }' +
      '  var r1 = fetchSync(' + JSON.stringify(primaryEndpoint) + ');' +
      '  if(r1.status === 200 && r1.body.trim().length > 2) return JSON.stringify(r1);' +
      '  var r2 = fetchSync(' + JSON.stringify(secondaryEndpoint) + ');' +
      '  return JSON.stringify(r2.status === 200 && r2.body.trim().length > 2 ? r2 : r1);' +
      '})()';

    let parseError: string = '';
    try {
      const rawResult: string = await wc.runJavaScript(script);
      if (generation !== this.webGeneration || attempt !== this.webAttempt || this.webFetchDone) {
        return;
      }
      let decoded: Object = JSON.parse(rawResult) as Object;
      if (typeof decoded === 'string') {
        decoded = JSON.parse(decoded as string) as Object;
      }
      const obj: Record<string, Object> = decoded as Record<string, Object>;
      const status: number = Number(obj['status'] ?? 0);
      const body: string = String(obj['body'] ?? '');
      if (status === 200 && body.trim().length > 2) {
        let saving: boolean = false;
        try {
          const courses: EasCourseItem[] = BenbuGraduateData.parseTimetable(body);
          const active = (): boolean => generation === this.webGeneration && attempt === this.webAttempt &&
            !this.webFetchDone && this.session === session;
          const verified = await BenbuGraduateBridge.accept(session, primaryEndpoint, active);
          if (!active()) return;
          if (!verified) {
            this.webBridgeHint = '无法确认网页账号与当前教务账号一致，请重新登录后再试';
            return;
          }
          this.webFetchDone = true;
          this.closeBenbuWebBridge();
          saving = true;
          this.setBusy(true);
          const ctx: common.Context = this.getUIContext().getHostContext() as common.Context;
          const confirm: EasReimportConfirm = {
            updateEdited: (conflicts: TimetableConflict[]): Promise<string[]> => this.askUpdateEdited(conflicts),
            replaceAll: (reason: string): Promise<boolean> => this.askReplaceAll(reason)
          };
          const result: EasImportResult = await EasTimetableImporter.importBenbuGraduateWebCourses(
            ctx, session, term, courses, this.startTime, this.schedule, confirm,
            this.mergeIntoCurrent && this.mergeTarget !== undefined ? this.mergeTarget.id : undefined
          );
          if (result.success && result.timetable !== undefined) {
            await TimetableSelectionStore.getInstance().init(ctx);
            await TimetableSelectionStore.getInstance().save(result.timetable.id);
            this.message = result.message;
            this.getUIContext().getPromptAction().showToast({ message: result.message });
            this.onImported();
            this.closeTimer = setTimeout(() => {
              this.closeTimer = -1;
              this.close();
            }, 500);
          } else if (!result.cancelled) {
            this.error = result.message.length > 0 ? result.message : '导入课表失败';
          }
          return;
        } catch (err) {
          parseError = err instanceof Error ? err.message : '';
        } finally {
          if (saving) this.setBusy(false);
        }
      }
    } catch (_) {
    }

    if (generation !== this.webGeneration || attempt !== this.webAttempt || this.webFetchDone) {
      return;
    }
    if (!manual && retry < 8) {
      this.webBridgeHint = '正在等待课程系统会话就绪（第 ' + (retry + 1).toString() + ' 次探测）…';
      this.webProbeTimer = setTimeout(() => {
        this.webProbeTimer = -1;
        void this.extractBenbuTimetableFromWebView(generation, attempt, retry + 1, false);
      }, 1000);
    } else if (parseError.length > 0) {
      this.webBridgeHint = parseError + '（可切换学期或点击右上角“立即读取”重试）';
    } else {
      this.webBridgeHint = '暂未读取到课表数据：请确认页面已登录课表页后点击右上角“立即读取”';
    }
  }

  /** 与自动检查共用逐项核对界面，返回键关闭时保留本地改动。 */
  private askUpdateEdited(conflicts: TimetableConflict[]): Promise<string[]> {
    return new Promise<string[]>((resolve) => {
      let settled: boolean = false;
      const finish = (value: string[]): void => {
        if (!settled) {
          settled = true;
          resolve(value);
        }
      };
      this.editedDialog = new CustomDialogController({
        builder: TimetableUpdateDialog({
          conflicts: conflicts,
          title: '核对本地修改',
          applyLabel: '采用所选',
          busyLabel: '处理中',
          dismissLabel: '保留本地',
          onApply: async (selected: string[]) => {
            finish(selected);
          },
          onDismiss: async () => {
            finish([]);
          }
        }),
        cancel: () => {
          finish([]);
        },
        customStyle: true,
        autoCancel: false,
        alignment: DialogAlignment.Center
      });
      this.editedDialog.open();
    });
  }

  private askReplaceAll(reason: string): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      this.getUIContext().showAlertDialog({
        title: '重新导入',
        message: reason,
        primaryButton: { value: '取消', action: () => { resolve(false); } },
        secondaryButton: { value: '仍要导入', action: () => { resolve(true); } },
        cancel: () => { resolve(false); }
      });
    });
  }

  private close(): void {
    if (this.presentedAsSheet) {
      this.onClose();
    } else {
      this.getUIContext().getRouter().back();
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.subview === 'experiments') {
        WeihaiPhysicsPanel({
          visible: this.visible,
          timetableId: this.timetableId,
          onBusy: (busy: boolean) => this.setBusy(busy),
          onClose: () => { this.handleBack(); },
          onSynced: () => this.onSynced()
        }).width('100%').height('100%');
      } else if (this.subview === 'simulation') {
        ShenzhenSelectionPanel({
          simulationOnly: true, visible: this.visible, timetableId: this.timetableId,
          selectedTerm: this.simulationHint,
          onBackReady: (handler: () => boolean) => { this.selectionBack = handler; },
          onClose: () => { this.handleBack(); }
        }).width('100%').height('100%');
      } else if (this.subview === 'selection') {
        ShenzhenSelectionPanel({
          onBackReady: (handler: () => boolean) => { this.selectionBack = handler; },
          visible: this.visible,
          timetableId: this.timetableId,
          selectedTerm: this.selectedTerm(),
          selectedStartTime: this.startTime,
          selectedSchedule: this.schedule,
          onBusy: (busy: boolean) => this.setBusy(busy),
          onClose: () => { this.handleBack(); },
          onSynced: () => this.onSynced()
        }).width('100%').height('100%');
      } else {
        this.importForm();
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: this.presentedAsSheet ? 0 : this.statusBarInset })
    .backgroundColor(this.presentedAsSheet ? CompatibleSheetMaterial.bodyColor(PAGE_BG) : PAGE_BG);
  }

  @Builder
  private importForm() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.webBridgeActive && this.webCtrl !== undefined) {
        Column() {
          Blank().height(HEADER_HEIGHT);
          Text(this.webBridgeHint)
            .fontSize(HitaDesign.caption)
            .fontColor(HitaColors.primary)
            .width('100%')
            .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.spaceXs, bottom: HitaDesign.spaceXs })
            .backgroundColor($r('app.color.hita_selected_e8f3fd'));
          Web({ src: EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.TIMETABLE_ENTRY, controller: this.webCtrl })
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
              void this.handleBenbuWebPageEnd(event?.url ?? '');
            })
            .onLoadFinished((event) => {
              if (event && event.url && event.url !== this.webCurrentUrl) {
                void this.handleBenbuWebPageEnd(event.url);
              }
            })
            .width('100%')
            .layoutWeight(1);
        }
        .width('100%')
        .height('100%');
      } else if (this.loading) {
        LoadingProgress()
          .width(32)
          .height(32)
          .color(HitaColors.primary)
          .margin({ top: HEADER_HEIGHT + 80 });
      } else if (this.error.length > 0 && this.terms.length === 0) {
        Column({ space: HitaDesign.spaceMd }) {
          Text(this.error)
            .fontSize(HitaDesign.body)
            .fontColor(TEXT_PRIMARY)
            .textAlign(TextAlign.Center);
          HitaButton({
            label: '重试',
            buttonHeight: HitaDesign.controlHeight,
            fitContent: true,
            onTap: () => { void this.load(); }
          });
          if (this.isBenbuGradSession) {
            HitaButton({
              label: '使用网页通道直接同步',
              buttonHeight: HitaDesign.controlHeight,
              fitContent: true,
              onTap: () => { void this.openBenbuWebBridge(); }
            });
          }
        }
        .width('100%')
        .height('100%')
        .padding(28)
        .justifyContent(FlexAlign.Center);
      } else {
        Scroll(this.pageScroller) {
          Column({ space: 12 }) {
            Blank().height(HEADER_HEIGHT);
            this.termCard();
            if (this.error.length > 0) {
              Text(this.error)
                .fontSize(HitaDesign.label)
                .fontColor($r('app.color.hita_error_c23b4a'))
                .width('100%');
            }
            if (this.message.length > 0) {
              Text(this.message)
                .fontSize(HitaDesign.label)
                .fontColor($r('app.color.hita_success'))
                .width('100%');
            }
            if (this.mergeTarget !== undefined) {
              this.mergeCard();
            }
            this.dateCard();
            if (this.isBenbuGradSession) {
              HitaButton({
                label: '使用网页通道直接同步（VPN 校验兜底）',
                buttonHeight: HitaDesign.controlHeight,
                disabled: this.importing || this.detailsLoading || this.selectedTerm() === undefined,
                onTap: () => { void this.openBenbuWebBridge(); }
              });
            }
            this.scheduleCard();
            Blank().height(this.presentedAsSheet ? this.navBarInset + 20 : 36);
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 20 });
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .onDidScroll(() => {
          this.fadeOpacity = HeaderFade.opacity(this.pageScroller.currentOffset().yOffset);
        });
      }

      HeaderFadeMask({
        maskOpacity: this.fadeOpacity,
        rgb: PAGE_BG_RGB,
        headerHeight: HEADER_HEIGHT
      })

      ImmersiveHeader({ barHeight: HEADER_HEIGHT, materialEnabled: !this.presentedAsSheet ||
        CompatibleSheetMaterial.isEnabled() }) {
        Row() {
          HeaderBackButton({
            onBack: () => {
              if (!this.handleBack()) this.close();
            }
          })
            .margin({ right: 12 });
          Text(this.webBridgeActive ? '网页通道同步课表' : '导入课表')
            .fontSize(HitaDesign.title)
            .minFontSize(HitaDesign.body).maxFontSize(HitaDesign.title)
            .fontWeight(FontWeight.Medium)
            .fontColor(TEXT_PRIMARY)
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis });
          if (this.webBridgeActive) {
            HeaderActionButton({
              label: '立即读取',
              disabled: false,
              materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(),
              onTap: () => { this.triggerManualTimetableRead(); }
            })
              .margin({ left: HitaDesign.spaceXs });
          } else {
            if (this.canImportExperiments()) {
              HeaderActionButton({ label: '导入实验', disabled: this.importing,
                materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(),
                onTap: () => this.openSubview() })
                .margin({ left: HitaDesign.spaceXs });
            } else if (this.canPreviewSelection()) {
              HeaderActionButton({ label: '选课预览', disabled: this.importing,
                materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(),
                onTap: () => this.openSubview() })
                .margin({ left: HitaDesign.spaceXs });
            } else if (this.canSimulateSelection()) {
              HeaderActionButton({ label: '选课模拟', disabled: this.importing,
                materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(),
                onTap: () => this.openSubview() })
                .margin({ left: HitaDesign.spaceXs });
            }
            HeaderActionButton({ label: this.importing ? '导入中' : this.detailsLoading ? '读取中' : '导入',
              disabled: this.importing || this.loading || this.detailsLoading ||
                this.selectedTerm() === undefined,
              materialEnabled: !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled(), onTap: () => this.import() })
              .margin({ left: HitaDesign.spaceXs });
          }
        }
        .width('100%')
        .height(HEADER_HEIGHT)
        .padding({ left: 16, right: 16 })
        .alignItems(VerticalAlign.Center)
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
    .attributeModifier(new CompatibleLightModifier(24, this.presentedAsSheet &&
      CompatibleSheetMaterial.isEnabled(), true));
  }

  @Builder
  private termCard() {
    Column() {
      Text('导入学期')
        .fontSize(HitaDesign.caption)
        .fontColor(TEXT_SECONDARY)
        .width('100%');
      Row() {
        Text(this.selectedTermLabel())
          .fontSize(HitaDesign.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT_PRIMARY)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1);
        SymbolGlyph($r('sys.symbol.chevron_right'))
          .fontSize(HitaDesign.iconXs)
          .fontColor([TEXT_SECONDARY])
          .width(16).height(24).flexShrink(0)
          .accessibilityLevel('no');
      }
      .width('100%')
      .constraintSize({ minHeight: HitaDesign.controlHeight })
      .margin({ top: HitaDesign.spaceSm })
      .onClick(() => this.chooseTerm());
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .backgroundColor(CARD_BG)
    .borderRadius(HitaDesign.cardRadius);
  }

  @Builder
  private mergeCard() {
    Row({ space: HitaDesign.gap }) {
      Column({ space: HitaDesign.space2xs }) {
        Text('合并到当前课表')
          .fontSize(HitaDesign.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT_PRIMARY);
        Text('“' + (this.mergeTarget as EasTimetable).name + '”里同名同时间的课换成教务版本，其余课程保留，之后随教务课表更新')
          .fontSize(HitaDesign.caption)
          .fontColor(TEXT_SECONDARY);
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start);
      Toggle({ type: ToggleType.Switch, isOn: this.mergeIntoCurrent })
        .selectedColor(HitaColors.primary)
        .margin(0)
        .enabled(!this.importing)
        .accessibilityText('合并到当前课表')
        .onChange((enabled: boolean) => { this.mergeIntoCurrent = enabled; });
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .backgroundColor(CARD_BG)
    .borderRadius(HitaDesign.cardRadius)
    .alignItems(VerticalAlign.Center);
  }

  @Builder
  private dateCard() {
    Row() {
      Column() {
        Text('开学日期 · 第一教学周周一')
          .fontSize(HitaDesign.caption)
          .fontColor(TEXT_SECONDARY);
        Text(this.detailsLoading ? '读取校历中' : this.startTime > 0 ?
          ImportTimetablePanel.dateText(this.startTime) : '请选择日期')
          .fontSize(HitaDesign.section)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT_PRIMARY)
          .margin({ top: 8 });
        if (this.dateNotice.length > 0) {
          Text(this.dateNotice)
            .fontSize(HitaDesign.label)
            .fontColor($r('app.color.hita_warning'))
            .margin({ top: 4 });
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start);
      SymbolGlyph($r('sys.symbol.calendar'))
        .fontSize(HitaDesign.iconMd)
        .fontColor([HitaColors.primary]);
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .backgroundColor(CARD_BG)
    .borderRadius(HitaDesign.cardRadius)
    .onClick(() => this.chooseStartDate());
  }

  @Builder
  private scheduleCard() {
    Column() {
      Row() {
        Text('每日节次')
          .fontSize(HitaDesign.section)
          .fontWeight(FontWeight.Medium)
          .fontColor(TEXT_PRIMARY)
          .layoutWeight(1);
        Text(this.schedule.length.toString() + ' 节')
          .fontSize(HitaDesign.caption)
          .fontColor(TEXT_SECONDARY);
      }
      .width('100%');
      Text('点击任意一节可修改开始或结束时间')
        .fontSize(HitaDesign.caption)
        .fontColor(TEXT_SECONDARY)
        .width('100%')
        .margin({ top: HitaDesign.space2xs, bottom: HitaDesign.spaceSm });
      Column() {
        ForEach(this.schedule, (period: EasTimePeriodInDay, index: number) => {
          Row() {
            Stack() {
              Text((index + 1).toString())
                .fontSize(HitaDesign.caption)
                .fontWeight(FontWeight.Medium)
                .fontColor(HitaColors.primary);
            }
            .width(PERIOD_BADGE_SIZE)
            .height(PERIOD_BADGE_SIZE)
            .borderRadius(PERIOD_BADGE_SIZE / 2)
            .backgroundColor($r('app.color.hita_selected_e8f3fd'))
            .alignContent(Alignment.Center);
            Column() {
              Text('第 ' + (index + 1).toString() + ' 节')
                .fontSize(HitaDesign.body)
                .fontColor(TEXT_PRIMARY);
              Text(period.from.toString() + ' - ' + period.to.toString())
                .fontSize(HitaDesign.caption)
                .fontColor(TEXT_SECONDARY)
                .margin({ top: 4 });
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            .margin({ left: 12 });
            SymbolGlyph($r('sys.symbol.chevron_right'))
              .fontSize(HitaDesign.iconXs)
              .fontColor([$r('app.color.hita_text_hint_a3adbb')])
              .width(16).height(24).flexShrink(0)
              .accessibilityLevel('no');
          }
          .width('100%')
          .height(58)
          .alignItems(VerticalAlign.Center)
          .onClick(() => this.editPeriod(index));
          if (index < this.schedule.length - 1) {
            Divider()
              .strokeWidth(1)
              .color($r('app.color.hita_divider_eef1f5'))
              .margin({ left: PERIOD_BADGE_SIZE + HitaDesign.spaceSm });
          }
        }, (period: EasTimePeriodInDay, index: number) => index.toString() + period.toString());
      }
      .width('100%');
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .backgroundColor(CARD_BG)
    .borderRadius(HitaDesign.cardRadius);
  }

  private static dateText(timestamp: number): string {
    const d: Date = new Date(timestamp);
    return d.getFullYear().toString() + '年' + (d.getMonth() + 1).toString() + '月' + d.getDate().toString() + '日';
  }

  private static defaultSchedule(campus: EasCampus): EasTimePeriodInDay[] {
    return EasTimetableImporter.scheduleStructure(campus);
  }
}


import { common } from '@kit.AbilityKit';
import { webview } from '@kit.ArkWeb';
import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { HitaListRow } from '../../../common/components/HitaListRow';
import { HitaTag, HitaTagTone } from '../../../common/components/HitaTag';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasTimetable } from '../../../common/model/timetable/TimetableModels';
import { CompatibleLightModifier } from '../../../common/theme/CompatibleLightModifier';
import { CompatiblePickerMaterial } from '../../../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK } from '../../../common/theme/StatusBarInset';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { EasCampus } from '../../eas/EasSession';
import { EAS_SESSION_REVISION_KEY, EasSessionStore } from '../../eas/EasSessionStore';
import { PhysicsPreviewRow, WeihaiPhysicsImport, WeihaiPhysicsPlan } from '../../eas/data/WeihaiPhysicsImport';
import { WeihaiPhysicsLesson, WeihaiPhysicsResult } from '../../eas/data/WeihaiPhysicsParser';
import { WeihaiPhysicsPortal } from '../../eas/data/WeihaiPhysicsPortal';
import { WeihaiPhysicsReader } from '../../eas/data/WeihaiPhysicsReader';
import { EasUserAgent } from '../../eas/webLogin/EasWebLoginConfig';
import { loginAssetResponse } from '../../eas/webLogin/LoginAssets';
import { TimetableHistoryAccount } from '../data/TimetableHistoryAccount';

@Component
struct PhysicsWebsite {
  privateLogin: boolean = false;
  @Prop platform: string = '';
  onSelect: (name: string) => void = () => {};
  @State private centers: string[] = [];
  onResult: (result: WeihaiPhysicsResult, error: string) => void = () => {};
  @State private loggingIn: boolean = false;
  private web = new webview.WebviewController();
  private portal?: WeihaiPhysicsPortal;

  aboutToAppear(): void {
    this.portal = new WeihaiPhysicsPortal(this.web, true, (visible: boolean) => {
      this.loggingIn = visible;
    }, this.onResult, this.platform, (names: string[]) => { this.centers = names; });
  }

  aboutToDisappear(): void {
    this.portal?.stop();
    this.portal = undefined;
  }

  build() {
    Stack() {
      Web({ src: WeihaiPhysicsReader.LOGIN,
        controller: this.web, incognitoMode: this.privateLogin })
        .visibility(this.loggingIn ? Visibility.Visible : Visibility.Hidden)
        .width('100%').height('100%').javaScriptAccess(true).domStorageAccess(true)
        .mixedMode(MixedMode.None).fileAccess(false)
        .onConsole(() => true)
        .onControllerAttached(() => { this.web.setCustomUserAgent(EasUserAgent.ANDROID_MOBILE_REF); })
        .javaScriptOnDocumentStart([{ script: WeihaiPhysicsReader.script('install', ''),
          scriptRules: ['http://openlab.hitwh.edu.cn', 'https://openlab.hitwh.edu.cn'] }])
        .onOverrideUrlLoading((request: WebResourceRequest): boolean => {
          if (!request.isMainFrame() || WeihaiPhysicsPortal.allowed(request.getRequestUrl())) return false;
          this.portal?.failed();
          return true;
        })
        .onInterceptRequest((event) => {
          if (!this.loggingIn || !event || event.request.isMainFrame() ||
            event.request.getRequestMethod() !== 'GET') return null;
          return loginAssetResponse(event.request.getRequestUrl(), () => {
            if (this.loggingIn) this.portal?.failed();
          });
        })
        .onPageBegin((event) => { if (event) this.portal?.begin(event.url); })
        .onPageEnd((event) => { if (event) this.portal?.end(event.url); })
        .onErrorReceive((event) => {
          if (event?.request.isMainFrame()) this.portal?.failed(0, event.request.getRequestUrl());
        })
        .onHttpErrorReceive((event) => {
          if (event?.request.isMainFrame()) {
            this.portal?.failed(event.response.getResponseCode(), event.request.getRequestUrl());
          }
        })
        .onRenderExited(() => { this.portal?.failed(); })
      if (this.centers.length) {
        Scroll() {
          Column() {
            ForEach(this.centers, (name: string, index: number) => {
              HitaListRow({ title: name.replace(/教学中心$/, ''), showIcon: false,
                divider: index > 0, onTap: () => {
                  if (this.portal?.choose(name)) this.onSelect(name);
                } })
            }, (name: string) => name)
          }.width('100%').padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs })
          .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
          .borderRadius(HitaDesign.cardRadius)
        }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto)
      } else if (!this.loggingIn) {
        Column({ space: HitaDesign.spaceMd }) {
          LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
          Text(this.platform ? '正在读取实验安排…' : '正在读取实验平台…')
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }.width('100%').height('100%').justifyContent(FlexAlign.Center)
      }
    }.width('100%').height('100%')
  }
}

@Component
export struct WeihaiPhysicsPanel {
  @Prop timetableId: string = '';
  @Prop visible: boolean = true;
  onClose: () => void = () => {};
  onBusy: (busy: boolean) => void = () => {};
  onSynced: () => void = () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('sessionChanged') revision: number = 0;
  @State private phase: string = 'loading';
  @State private platform: string = '';
  @State private error: string = '';
  @State private saving: boolean = false;
  @State private plan: WeihaiPhysicsPlan = new WeihaiPhysicsPlan();
  private generation: number = 0;
  private privateLogin: boolean = false;
  private owner: string = '';
  private targets: EasTimetable[] = [];
  private lessons: WeihaiPhysicsLesson[] = [];

  aboutToAppear(): void {
    void this.start(false);
  }

  aboutToDisappear(): void {
    this.generation++;
    this.onBusy(false);
  }

  private sessionChanged(): void {
    this.generation++;
    this.onClose();
  }

  private active(request: number): boolean {
    return request === this.generation && this.visible;
  }

  private fail(message: string): void {
    this.error = message;
    this.phase = 'error';
  }

  private async start(login: boolean): Promise<void> {
    if (this.saving) return;
    const request = ++this.generation;
    this.phase = 'loading';
    this.owner = '';
    this.privateLogin = login;
    this.lessons = [];
    this.targets = [];
    this.plan = new WeihaiPhysicsPlan();
    try {
      const ctx = this.getUIContext().getHostContext() as common.Context;
      const db = RdbHelper.getInstance();
      await db.init(ctx);
      const session = await EasSessionStore.getInstance().loadPreferred();
      if (!this.active(request)) return;
      if (!session || session.demoMode || session.campus !== EasCampus.WEIHAI || session.getStudentType() !== '1') {
        this.fail('请先登录威海本科教务');
        return;
      }
      const owner = await TimetableHistoryAccount.key(session);
      const tables = WeihaiPhysicsImport.tables(await db.getTimetables(true));
      if (!this.active(request)) return;
      if (!owner || !tables.length) {
        this.fail(!owner ? '未能确认教务账号，请重新登录教务' : '请先导入威海教务课表');
        return;
      }
      this.owner = owner;
      this.phase = 'web';
    } catch (_) {
      if (this.active(request)) this.fail('读取本地课表失败，请重试');
    }
  }

  private async received(request: number, result: WeihaiPhysicsResult, error: string): Promise<void> {
    if (!this.active(request) || this.phase !== 'web') return;
    if (error || !result.lessons.length) {
      this.fail(error || '本学期暂无已选实验');
      return;
    }
    this.phase = 'loading';
    try {
      const tables = await RdbHelper.getInstance().getTimetables(true);
      if (!this.active(request)) return;
      this.lessons = result.lessons;
      this.targets = WeihaiPhysicsImport.targets(tables, this.lessons);
      if (!this.targets.length) {
        this.fail('未找到实验日期对应的威海课表，请先导入该学期课表');
        return;
      }
      const selected = this.targets.find((t: EasTimetable) => t.id === this.timetableId) ?? this.targets[0];
      await this.preview(selected.id);
    } catch (_) {
      if (this.active(request)) this.fail('读取本地课表失败，请重试');
    }
  }

  private async preview(id: string): Promise<void> {
    const request = ++this.generation;
    this.phase = 'loading';
    try {
      const plan = await WeihaiPhysicsImport.prepare(RdbHelper.getInstance(), id, this.lessons, this.owner,
        this.platform.replace(/教学中心$/, ''));
      if (!this.active(request)) return;
      this.plan = plan;
      this.phase = 'preview';
    } catch (_) {
      if (this.active(request)) this.fail('课表已变化，请刷新重试');
    }
  }

  private chooseTable(): void {
    if (this.saving || this.targets.length < 2) return;
    const request = this.generation;
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: this.targets.map((t: EasTimetable) => t.name),
      selected: this.targets.findIndex((t: EasTimetable) => t.id === this.plan.table.id), canLoop: false,
      onAccept: (result: TextPickerResult) => {
        if (this.active(request) && typeof result.index === 'number' && this.targets[result.index]) {
          void this.preview(this.targets[result.index].id);
        }
      }
    }, true));
  }

  private async save(): Promise<void> {
    if (!this.visible || this.saving || this.phase !== 'preview' || !this.count()) return;
    const request = this.generation;
    this.saving = true;
    this.onBusy(true);
    try {
      await WeihaiPhysicsImport.apply(RdbHelper.getInstance(), this.plan, () => this.active(request));
    } catch (error) {
      if (this.active(request)) {
        const message = (error as Error).message;
        this.fail(message === RdbHelper.HISTORY_SCOPE ? message :
          message === RdbHelper.STALE_MERGE ? '课表或账号已变化，请刷新后重新确认' : '实验导入失败，请重试');
      }
      return;
    } finally {
      this.saving = false;
      this.onBusy(false);
    }
    this.onSynced();
    if (!this.active(request)) return;
    this.onClose();
    try {
      this.getUIContext().getPromptAction().showToast({ message: '已同步 ' + this.count().toString() + ' 次实验' });
    } catch (_) {}
  }

  private count(): number {
    return this.plan.inserts.length + this.plan.updates.length;
  }

  @Builder
  private header() {
    ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
      Row({ space: HitaDesign.gap }) {
        HeaderBackButton({ onBack: () => { if (!this.saving) this.onClose(); } })
        Text(this.platform ? this.platform.replace(/教学中心$/, '') : '导入实验')
          .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.platform) {
          HeaderActionButton({ label: '切换', disabled: this.saving, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { this.platform = ''; void this.start(this.privateLogin); } })
        } else if (this.phase === 'web') {
          HeaderActionButton({ label: '重新登录', disabled: this.saving, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { void this.start(true); } })
        }
        if (this.phase !== 'loading') {
          HeaderActionButton({ label: '刷新', disabled: this.saving, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { void this.start(this.privateLogin); } })
        }
      }.width('100%').height(HitaDesign.minTouchTarget)
    }
  }

  @Builder
  private website(request: number) {
    PhysicsWebsite({ privateLogin: this.privateLogin, platform: this.platform,
      onSelect: (name: string) => {
        if (this.active(request) && this.phase === 'web') this.platform = name;
      }, onResult: (result: WeihaiPhysicsResult, error: string) => {
      void this.received(request, result, error);
    } }).width('100%').layoutWeight(1)
  }

  @Builder
  private lesson(item: PhysicsPreviewRow) {
    Column({ space: HitaDesign.spaceXs }) {
      Row({ space: HitaDesign.spaceSm }) {
        Text(item.lesson.name).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1)
        HitaTag({ text: item.action, tone: item.action === '新增' || item.action === '更新' ?
          HitaTagTone.BRAND : HitaTagTone.NEUTRAL })
      }.width('100%')
      Text(item.lesson.date + '   ' + EasTimeTools.printTime(item.lesson.from) + '–' +
        EasTimeTools.printTime(item.lesson.to) + (item.lesson.estimated ? '（预计）' : ''))
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text(item.lesson.place).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      if (item.conflict) {
        Text('与“' + item.conflict + '”时间重叠').fontSize(HitaDesign.caption).fontColor($r('app.color.hita_warning'))
      }
    }.alignItems(HorizontalAlign.Start).width('100%').padding(HitaDesign.inset)
    .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface'))).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private review() {
    Row({ space: HitaDesign.gap }) {
      Text(this.plan.table.name).fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
        .fontColor(HitaColors.onSurface).layoutWeight(1)
      if (this.targets.length > 1) {
        HeaderActionButton({ label: '切换', disabled: this.saving, onTap: () => this.chooseTable() })
      }
    }.width('100%')
    if (this.plan.skipped) {
      Text('已跳过其他学期的 ' + this.plan.skipped.toString() + ' 次实验').fontSize(HitaDesign.caption)
        .fontColor(HitaColors.onSurfaceVariant).width('100%')
    }
    List({ space: HitaDesign.spaceSm }) {
      ForEach(this.plan.rows, (item: PhysicsPreviewRow) => {
        ListItem() { this.lesson(item) }
      }, (item: PhysicsPreviewRow, index: number) => this.plan.table.id + '-' + index.toString())
    }.width('100%').layoutWeight(1)
    HitaButton({ label: this.saving ? '导入中…' : this.count() ? '导入 ' + this.count().toString() + ' 次实验' :
      '没有需要导入的实验', disabled: this.saving || !this.count(), onTap: () => { void this.save(); } })
  }

  build() {
    Column({ space: HitaDesign.inset }) {
      this.header()
      if (this.phase === 'web') {
        ForEach([this.generation], (request: number) => {
          this.website(request);
        }, (request: number) => request.toString())
      } else if (this.phase === 'preview') {
        this.review();
      } else if (this.phase === 'loading') {
        LoadingProgress().width(HitaDesign.iconXl).layoutWeight(1).color(HitaColors.primary)
      } else {
        Column({ space: HitaDesign.spaceMd }) {
          Text(this.error).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant).textAlign(TextAlign.Center)
          if (this.owner) {
            HitaButton({ label: '重新登录实验平台', fitContent: true, variant: HitaButtonVariant.SECONDARY,
              onTap: () => { void this.start(true); } })
          }
        }.layoutWeight(1).width('100%').justifyContent(FlexAlign.Center)
      }
    }.width('100%').height('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
    .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.navBarInset })
    .attributeModifier(new CompatibleLightModifier(HitaDesign.heroRadius, CompatibleSheetMaterial.isEnabled(), true))
  }
}

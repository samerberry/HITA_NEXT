import { liveViewManager } from '@kit.LiveViewKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { pushService } from '@kit.PushKit';
import { common, wantAgent } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { CompatibleMaterialModifier } from '../common/theme/CompatibleMaterialModifier';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { ClassReminderStore } from '../feature/timetable/data/ClassReminderStore';
import { LivePhase as Phase, TimetableLiveCard } from '../feature/timetable/data/TimetableLiveCard';

interface PreviewParams { leadMinutes?: number; }
enum Surface { Capsule, Card, Detail }
const SAMPLE_CLASSROOM = '正心楼 301 教室（东侧入口）';
const CLASS_START_MINUTE = 8 * 60;
const CLASS_END_MINUTE = CLASS_START_MINUTE + 45;
const MINUTE_MS = 60_000;
const PREVIEW_CAPSULE_MAX_WIDTH: number = 248;

function clockText(minutes: number): string {
  return Math.floor(minutes / 60).toString().padStart(2, '0') + ':' + (minutes % 60).toString().padStart(2, '0');
}

@Entry
@Component
struct CourseLivePreviewPage {
  @StorageProp('hita_status_bar_vp') statusInset: number = STATUS_BAR_INSET_FALLBACK;
  @State private stage: Phase = Phase.Before;
  @State private surface: Surface = Surface.Capsule;
  @State private lead: number = 15;
  @State private remainingMs: number = 15 * MINUTE_MS;
  @State private cutoutWidth: number = 0;
  @State private busy: boolean = false;
  @State private systemActive: boolean = false;
  @State private feedback: string = '';
  @State private showDeviceSetup: boolean = false;
  @State private gettingToken: boolean = false;
  @State private tokenFeedback: string = '';
  private sequence: number = 0;
  private closing: boolean = false;
  private classStartsAt: number = 0;
  private minuteTimer: number = -1;
  private readonly liveId: number = 18764012;

  aboutToAppear(): void {
    void this.readCutoutWidth();
    const params = this.getUIContext().getRouter().getParams() as PreviewParams;
    if (params && params.leadMinutes !== undefined && ClassReminderStore.validLeadMinutes(params.leadMinutes)) {
      this.lead = params.leadMinutes;
    }
    this.classStartsAt = Date.now() + this.lead * MINUTE_MS;
    this.refreshCountdown();
  }

  private async readCutoutWidth(): Promise<void> {
    try {
      const screen = display.getDefaultDisplaySync();
      const info = await screen.getCutoutInfo();
      const center = screen.width / 2;
      let halfWidth = 0;
      for (const rect of info.boundingRects) {
        if (rect.top > screen.densityPixels * this.statusInset || rect.width <= 0) continue;
        if (rect.left < screen.width / 4 || rect.left + rect.width > screen.width * 3 / 4) continue;
        halfWidth = Math.max(halfWidth, center - rect.left, rect.left + rect.width - center);
      }
      this.cutoutWidth = Math.ceil(halfWidth * 2 / screen.densityPixels);
    } catch (_) {
      this.cutoutWidth = 0;
    }
  }

  aboutToDisappear(): void {
    this.closing = true;
    this.clearMinuteTimer();
    if (this.systemActive && !this.busy) void this.publish(Phase.After);
  }

  onPageShow(): void {
    if (this.classStartsAt > 0) this.refreshCountdown();
  }

  private clearMinuteTimer(): void {
    clearTimeout(this.minuteTimer);
    this.minuteTimer = -1;
  }

  private refreshCountdown(): void {
    this.clearMinuteTimer();
    if (this.closing || this.stage === Phase.After) return;
    if (this.busy) {
      this.minuteTimer = setTimeout(() => this.refreshCountdown(), 1000);
      return;
    }
    const now = Date.now();
    const end = this.classStartsAt + (CLASS_END_MINUTE - CLASS_START_MINUTE) * MINUTE_MS;
    if (now >= end) {
      this.select(Phase.After);
      return;
    }
    const stage = now < this.classStartsAt ? Phase.Before : Phase.During;
    const remaining = (stage === Phase.Before ? this.classStartsAt : end) - now;
    const changed = this.stage !== stage || Math.ceil(this.remainingMs / MINUTE_MS) !== Math.ceil(remaining / MINUTE_MS);
    this.stage = stage;
    this.remainingMs = remaining;
    if (changed && this.systemActive) void this.publish(stage);
    const unit = stage === Phase.Before ? 1000 : MINUTE_MS;
    this.minuteTimer = setTimeout(() => this.refreshCountdown(), (remaining - 1) % unit + 1);
  }

  private time(): string {
    const minutes = Math.ceil(this.remainingMs / MINUTE_MS);
    if (this.stage === Phase.Before) return clockText(CLASS_START_MINUTE - minutes);
    if (this.stage === Phase.During) return clockText(CLASS_END_MINUTE - minutes);
    return clockText(CLASS_END_MINUTE);
  }

  private card(stage: Phase, remaining: number = this.remainingMs): TimetableLiveCard {
    return new TimetableLiveCard(stage, false, '高等数学', SAMPLE_CLASSROOM,
      clockText(CLASS_START_MINUTE), clockText(CLASS_END_MINUTE), remaining);
  }

  private async publish(stage: Phase): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    this.showDeviceSetup = false;
    this.tokenFeedback = '';
    try {
      const ending = stage === Phase.After;
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      const action = await wantAgent.getWantAgent({
        wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name }],
        operationType: wantAgent.OperationType.START_ABILITY, requestCode: this.liveId,
        wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
      });
      const end = this.classStartsAt + (CLASS_END_MINUTE - CLASS_START_MINUTE) * MINUTE_MS;
      const remaining = (stage === Phase.Before ? this.classStartsAt : end) - Date.now();
      const payload = this.card(stage, remaining).liveView(context, action, this.liveId);
      payload.sequence = ++this.sequence;
      let result: liveViewManager.LiveViewResult;
      if (ending) {
        result = await liveViewManager.stopLiveView(payload);
      } else if (this.systemActive) {
        result = await liveViewManager.updateLiveView(payload);
      } else {
        try {
          result = await liveViewManager.startLiveView(payload);
        } catch (error) {
          if ((error as BusinessError).code !== 1003500006) throw error as Error;
          // A previous instance of the demo may still be in the system status bar.
          const active = await liveViewManager.getActiveLiveView(this.liveId);
          const version = active.sequence ?? 0;
          if (version >= 0 && version < 2147483647) this.sequence = Math.max(this.sequence, version);
          payload.sequence = ++this.sequence;
          result = await liveViewManager.updateLiveView(payload);
        }
      }
      this.systemActive = !ending;
      this.feedback = result.resultCode !== 0 ? '系统返回展示结果 ' + result.resultCode.toString() :
        (ending ? '系统实况窗已结束。' : '系统实况窗已显示，可在通知中心查看。');
    } catch (error) {
      const code = (error as BusinessError).code;
      console.warn('CourseLivePreview: ' + String(code) + ' ' + (error as BusinessError).message);
      if (code === 1003500005) {
        const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
        this.showDeviceSetup = context.applicationInfo.debug;
        this.feedback = this.showDeviceSetup ?
          '这台设备的实况窗权益尚未生效（1003500005）。请在开发者中心「推送服务 → 配置 → 实况窗 → 调测设备管理」添加本机 Push Token，满 24 小时后重试。' :
          '系统尚未放行课程提醒的实况窗权益（1003500005）。';
      }
      else if (code === 1003500004) this.feedback = '此设备上的应用实况窗开关已关闭。';
      else if (code === 401) this.feedback = '系统未接受这节课的实况窗参数（401）。';
      else this.feedback = '系统实况窗未能完成操作（' + String(code) + '）。';
    } finally {
      this.busy = false;
      if (this.closing && this.systemActive && stage !== Phase.After) void this.publish(Phase.After);
    }
  }

  private async copyDeviceToken(): Promise<void> {
    if (this.gettingToken || !this.showDeviceSetup) return;
    this.gettingToken = true;
    this.tokenFeedback = '';
    try {
      const token = await pushService.getToken();
      if (!token) {
        this.tokenFeedback = '推送服务没有返回本机 Token，请检查项目是否已开通推送服务。';
        return;
      }
      await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, token));
      this.tokenFeedback = '本机 Push Token 已复制，可粘贴到调测设备管理。';
    } catch (error) {
      this.tokenFeedback = '未能复制 Push Token（' + String((error as BusinessError).code) +
        '）。请确认项目已开通推送服务并检查网络。';
    } finally {
      this.gettingToken = false;
    }
  }

  private select(stage: Phase): void {
    if (this.busy || stage === this.stage) return;
    this.stage = stage;
    this.clearMinuteTimer();
    if (stage !== Phase.After) {
      this.classStartsAt = Date.now() + (stage === Phase.Before ? this.lead * MINUTE_MS : 0);
      this.remainingMs = (stage === Phase.Before ? this.lead : CLASS_END_MINUTE - CLASS_START_MINUTE) * MINUTE_MS;
      this.refreshCountdown();
    }
    if (this.surface === Surface.Detail) this.surface = Surface.Card;
    if (this.systemActive) void this.publish(stage);
  }

  @Builder
  previewSurface() {
    if (this.stage === Phase.After) {
      Text('本节课已结束，实况窗已收起。').fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant);
    } else if (this.surface === Surface.Capsule) {
      Row() {
        Row({ space: HitaDesign.space2xs }) {
          Image($r('app.media.app_icon')).width(HitaDesign.iconMd).height(HitaDesign.iconMd)
            .borderRadius(HitaDesign.radiusMd);
          Text(this.card(this.stage).capsuleTitle).fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
            .minFontSize(HitaDesign.label).maxFontSize(HitaDesign.caption)
            .maxLines(1).layoutWeight(1).fontColor(HitaColors.onPrimary);
        }.layoutWeight(1);
        Blank().width(Math.max(HitaDesign.spaceXs, this.cutoutWidth)).flexShrink(0);
        if (this.stage === Phase.Before) {
          Text(this.card(this.stage).capsuleContent).fontSize(HitaDesign.caption).fontColor(HitaColors.onPrimary)
            .maxLines(1).layoutWeight(1).textAlign(TextAlign.Center).textOverflow({ overflow: TextOverflow.MARQUEE })
            .marqueeOptions({ start: true, loop: 2 });
        } else {
          Text(this.card(this.stage).capsuleContent).fontSize(HitaDesign.caption).fontColor(HitaColors.onPrimary)
            .minFontSize(HitaDesign.label).maxFontSize(HitaDesign.caption)
            .maxLines(1).layoutWeight(1).textAlign(TextAlign.Center);
        }
      }.width('100%').constraintSize({ maxWidth: PREVIEW_CAPSULE_MAX_WIDTH })
      .padding({ left: HitaDesign.spaceXs, right: HitaDesign.spaceXs, top: HitaDesign.space2xs,
        bottom: HitaDesign.space2xs }).borderRadius(HitaDesign.heroRadius).backgroundColor(HitaColors.liveCapsule)
      .accessibilityText(this.card(this.stage).capsuleTitle + '，' + this.card(this.stage).capsuleContent + '，展开卡片')
      .onClick(() => { this.surface = Surface.Card; });
    } else if (this.surface === Surface.Card) {
      Row({ space: HitaDesign.spaceSm }) {
        Image($r('app.media.app_icon')).width(HitaDesign.listIconSize).height(HitaDesign.listIconSize)
          .borderRadius(HitaDesign.radiusLg);
        Column({ space: HitaDesign.space2xs }) {
          Text(this.card(this.stage).title).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor(HitaColors.onSurface);
          Text(this.card(this.stage).subtitle).fontSize(HitaDesign.caption).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).fontColor(HitaColors.onSurfaceVariant);
        }.layoutWeight(1).alignItems(HorizontalAlign.Start);
      }.width('100%').padding(HitaDesign.inset).backgroundColor($r('app.color.hita_surface'))
      .borderRadius(HitaDesign.cardRadius).onClick(() => { this.surface = Surface.Detail; });
    } else {
      Column({ space: HitaDesign.spaceXs }) {
        Text('高等数学').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface);
        Text(SAMPLE_CLASSROOM + ' · ' + clockText(CLASS_START_MINUTE) + '–' + clockText(CLASS_END_MINUTE))
          .fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant);
      }.width('100%').alignItems(HorizontalAlign.Start);
    }
  }

  @Builder
  stageButton(label: string, stage: Phase) {
    HitaButton({ label: label, disabled: this.busy, buttonHeight: HitaDesign.controlHeight,
      variant: this.stage === stage ? HitaButtonVariant.PRIMARY : HitaButtonVariant.SECONDARY,
      onTap: (): void => this.select(stage) }).layoutWeight(1);
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: (): void => this.getUIContext().getRouter().back() });
          Text('课程实况窗预览').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(CompatibleMaterialModifier.foreground(HitaColors.onSurface));
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset });
      }
      Scroll() {
        Column({ space: HitaDesign.spaceMd }) {
          Column({ space: HitaDesign.spaceMd }) {
            Text(this.surface === Surface.Capsule ? '状态栏胶囊' : (this.surface === Surface.Card ? '实况卡片' : '课程详情'))
              .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant);
            Text(this.time()).fontSize(HitaDesign.display).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface);
            this.previewSurface();
          }.width('100%').padding(HitaDesign.spaceLg).backgroundColor(HitaColors.selected).borderRadius(HitaDesign.heroRadius);
          if (this.stage !== Phase.After && this.surface !== Surface.Capsule) {
            HitaButton({ label: this.surface === Surface.Detail ? '返回实况卡片' : '收起为胶囊',
              variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.controlHeight,
              onTap: (): void => { this.surface = this.surface === Surface.Detail ? Surface.Card : Surface.Capsule; } });
          }
          Text('预览示例课程').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface);
          Row({ space: HitaDesign.spaceXs }) {
            this.stageButton('即将上课', Phase.Before);
            this.stageButton('上课中', Phase.During);
            this.stageButton('已下课', Phase.After);
          }.width('100%');
          HitaButton({ label: this.systemActive ? '结束系统实况窗' : '在系统实况窗中演示',
            variant: HitaButtonVariant.NEUTRAL, disabled: this.busy || (!this.systemActive && this.stage === Phase.After),
            onTap: (): void => { void this.publish(this.systemActive ? Phase.After : this.stage); } });
          if (this.feedback.length > 0) {
            Text(this.feedback).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant);
          }
          if (this.showDeviceSetup) {
            HitaButton({ label: '复制本机 Push Token', variant: HitaButtonVariant.SECONDARY,
              disabled: this.gettingToken || this.busy, onTap: (): void => { void this.copyDeviceToken(); } });
            if (this.tokenFeedback) {
              Text(this.tokenFeedback).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant);
            }
          }
        }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth }).alignItems(HorizontalAlign.Start)
        .padding(HitaDesign.inset);
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Off);
    }.width('100%').height('100%').padding({ top: this.statusInset }).backgroundColor($r('app.color.hita_page'));
  }
}

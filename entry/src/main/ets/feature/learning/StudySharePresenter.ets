import { common, Want } from '@kit.AbilityKit';
import { ComponentContent, UIContext } from '@kit.ArkUI';
import { HitaButton } from '../../common/components/HitaButton';
import { SheetContent } from '../../common/components/SheetContent';
import { RdbHelper } from '../../common/db/RdbHelper';
import { LearningContext, LearningTask } from '../../common/model/learning/LearningTask';
import { CompatibleLightModifier } from '../../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { LearningTaskEditor } from './LearningTaskEditor';
import { StudyShareReader } from './StudyShareReader';

class ShareSession {
  want?: Want;
  busy: boolean = false;
  eventChanged: boolean = false;
  close: () => void = () => {};
}

@Component
struct ShareStudyBody {
  session: ShareSession = new ShareSession();
  private active: boolean = false;
  private initial: LearningTask = new LearningTask();
  private text: string = '';
  private error: string = '';
  @State data: LearningContext | undefined = undefined;
  @State failed: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    if (this.session.want) {
      const want = this.session.want;
      this.session.want = undefined;
      void this.prepare(want);
    }
  }

  aboutToDisappear(): void {
    this.active = false;
  }

  private async prepare(want: Want): Promise<void> {
    try {
      const text = await StudyShareReader.read(want);
      if (!this.active) return;
      this.text = text;
    } catch (error) {
      if (!this.active) return;
      this.error = (error as Error).message || '无法读取分享内容，请重新分享';
    }
    try {
      const db = RdbHelper.getInstance();
      await db.init(this.getUIContext().getHostContext() as common.Context);
      if (!this.active) return;
      const data = await db.getLearningContext();
      if (this.active) this.data = data;
    } catch (_) {
      if (this.active) this.failed = true;
    }
  }

  build() {
    if (this.data) {
      LearningTaskEditor({
        initialTask: this.initial, isNew: true, data: this.data,
        sharedText: this.text, sharedError: this.error,
        onBusyChanged: (busy: boolean) => { this.session.busy = busy; },
        onEventChanged: () => { this.session.eventChanged = true; },
        onSaved: () => { this.session.close(); },
        onCancel: () => { this.session.close(); }
      }).width('100%').height('100%')
    } else {
      Column({ space: HitaDesign.gap }) {
        if (!this.failed) {
          LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
        }
        Text(this.failed ? '暂时无法读取学习数据，请稍后重试' : '正在识别…')
          .fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
        HitaButton({ label: '关闭', fitContent: true, onTap: () => { this.session.close(); } })
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
  }
}

@Builder
function sharedStudySheet(session: ShareSession) {
  SheetContent({ fillHeight: true }) {
    ShareStudyBody({ session: session }).width('100%').height('100%')
      .attributeModifier(new CompatibleLightModifier(HitaDesign.radiusXl, CompatibleSheetMaterial.isEnabled(), true))
  }
}

// 独立弹层不切换路由，保留分享前打开的页面和编辑草稿。分享内容只在本次窗口中存活。
export class StudySharePresenter {
  private ui?: UIContext;
  private visible: boolean = false;
  private content?: ComponentContent<ShareSession>;
  private pending?: Want;

  receive(want: Want): boolean {
    if (!StudyShareReader.accepts(want)) return false;
    if (this.pending) {
      this.notify('还有一条分享等待处理，请稍后重新分享');
      return true;
    }
    this.pending = want;
    if (this.content) this.notify('关闭当前预览后将打开新的分享');
    this.present();
    return true;
  }

  attach(ui: UIContext): void {
    this.ui = ui;
    this.present();
  }

  foreground(visible: boolean): void {
    this.visible = visible;
    this.present();
  }

  detach(): void {
    this.ui = undefined;
    this.pending = undefined;
    this.release();
  }

  private notify(message: string): void {
    try { this.ui?.getPromptAction().showToast({ message: message }); } catch (_) {}
  }

  private present(): void {
    if (!this.ui || !this.visible || this.content || !this.pending) return;
    const ui = this.ui;
    const session = new ShareSession();
    session.want = this.pending;
    this.pending = undefined;
    try {
      const content = new ComponentContent<ShareSession>(ui, wrapBuilder<[ShareSession]>(sharedStudySheet), session);
      this.content = content;
      session.close = () => {
        if (this.content !== content) return;
        ui.closeBindSheet(content).catch(() => { this.notify('请下滑关闭预览'); });
      };
      ui.openBindSheet(content, CompatibleSheetMaterial.options({
        height: SheetSize.LARGE, dragBar: true, showClose: false, preferType: SheetType.BOTTOM,
        backgroundColor: $r('app.color.hita_page'), maskColor: $r('app.color.hita_sheet_mask'),
        shouldDismiss: (dismiss: SheetDismiss) => { if (!session.busy) dismiss.dismiss(); },
        onDisappear: () => {
          if (this.content !== content) return;
          this.release();
          if (session.eventChanged) AppStorage.setOrCreate('hita_share_event_revision', Date.now());
          this.present();
        }
      })).catch(() => {
        if (this.content !== content) return;
        this.release();
        this.notify('无法打开预览，请重新分享');
        this.present();
      });
    } catch (_) {
      this.release();
      this.notify('无法打开预览，请重新分享');
    }
  }

  private release(): void {
    const content = this.content;
    this.content = undefined;
    content?.dispose();
  }
}

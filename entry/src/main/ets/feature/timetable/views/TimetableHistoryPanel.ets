import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { HitaListRow } from '../../../common/components/HitaListRow';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { SheetContent } from '../../../common/components/SheetContent';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { CompatibleLightModifier } from '../../../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK } from '../../../common/theme/StatusBarInset';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { EAS_SESSION_REVISION_KEY } from '../../eas/EasSessionStore';
import {
  TimetableHistory, TimetableHistoryDiff, TimetableHistoryList, TimetableHistoryVersion, TimetableSnapshot
} from '../data/TimetableHistory';
import { TimetableHistoryPreview } from './TimetableHistoryPreview';

/** Keep one sheet open through list, comparison and read-only preview. */
@Component
export struct TimetableHistoryPanel {
  @Prop timetableId: string = '';
  @Prop disabled: boolean = false;
  onRestored: () => Promise<void> = async () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('sessionChanged') revision: number = 0;
  @State private visible: boolean = false;
  @State private busy: boolean = false;
  @State private loading: boolean = false;
  @State private error: string = '';
  @State private selected: TimetableHistoryVersion | undefined = undefined;
  @State private preview: boolean = false;
  private generation: number = 0;
  // Only replace snapshots after a complete read. They are immutable while the list is visible.
  private history: TimetableHistoryList = new TimetableHistoryList();
  private diff: TimetableHistoryDiff = new TimetableHistoryDiff();

  private sessionChanged(): void {
    this.generation++;
    this.visible = false;
  }

  aboutToDisappear(): void {
    this.generation++;
  }

  private reset(): void {
    this.generation++;
    this.visible = false;
    this.preview = false;
    this.selected = undefined;
    this.history = new TimetableHistoryList();
    this.diff = new TimetableHistoryDiff();
    this.busy = false;
  }

  private async load(): Promise<void> {
    const request = ++this.generation;
    this.busy = false;
    this.loading = true;
    this.error = '';
    this.selected = undefined;
    this.preview = false;
    try {
      const history = await RdbHelper.getInstance().getTimetableHistory(this.timetableId);
      if (request === this.generation && this.visible) this.history = history;
    } catch (error) {
      if (request !== this.generation || !this.visible) return;
      this.error = (error as Error).message === RdbHelper.HISTORY_SCOPE ?
        RdbHelper.HISTORY_SCOPE : '读取历史版本失败';
    } finally {
      if (request === this.generation) this.loading = false;
    }
  }

  private select(version: TimetableHistoryVersion): void {
    this.diff = version.unreadable ? new TimetableHistoryDiff() :
      TimetableHistory.diff(this.history.current, version.snapshot);
    this.selected = version;
  }

  private toast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: message });
    } catch (_) {
      // A disappearing page cannot report feedback. A committed write remains successful.
    }
  }

  private async confirm(restore: boolean): Promise<void> {
    const version = this.selected;
    if (!version || this.busy || !this.visible || (restore && (version.unreadable || !this.diff.changed))) return;
    const request = this.generation;
    const prompt = this.getUIContext().getPromptAction();
    this.busy = true;
    let confirmed = false;
    try {
      const date = this.timestamp(version.createdAt);
      const choice = await prompt.showDialog({
        title: restore ? '恢复此版本？' : '删除此版本？',
        message: restore ? '将恢复到 ' + date + '。当前版本会自动保存，考试和私人日程保持不变。' :
          '将永久删除 ' + date + ' 的历史版本，当前课表保持不变。',
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') },
          { text: restore ? '恢复' : '删除', color: restore ? HitaColors.primary : HitaColors.error }]
      });
      if (choice.index !== 1 || request !== this.generation || !this.visible || this.selected?.id !== version.id) return;
      confirmed = true;
      const db = RdbHelper.getInstance();
      if (restore) {
        await db.restoreTimetableHistory(this.timetableId, version.id, this.history.expectedCurrent);
        let message = '课表已恢复';
        try {
          await this.onRestored();
        } catch (_) {
          message = '课表已恢复，请重新打开课表详情';
        }
        if (request !== this.generation) return;
        this.visible = false;
        this.toast(message);
      } else {
        await db.deleteTimetableHistory(this.timetableId, version.id);
        if (request !== this.generation) return;
        this.toast('历史版本已删除');
        await this.load();
      }
    } catch (error) {
      if (!confirmed || request !== this.generation) return;
      const reason = (error as Error).message;
      if (reason === RdbHelper.STALE_MERGE || reason === RdbHelper.HISTORY_SCOPE) {
        this.toast(reason === RdbHelper.HISTORY_SCOPE ? reason : '课表已更新，请重新确认');
        await this.load();
      } else {
        this.toast(restore ? '恢复失败，请重试' : '删除失败，请重试');
      }
    } finally {
      if (request === this.generation) this.busy = false;
    }
  }

  private timestamp(ms: number): string {
    return EasTimeTools.printDate(ms) + ' ' + EasTimeTools.printTime(ms);
  }

  private counts(snapshot: TimetableSnapshot): string {
    return snapshot.subjects.length.toString() + ' 门课程 · ' + snapshot.events.length.toString() + ' 课次';
  }

  private summary(): string {
    const parts: string[] = [];
    if (this.diff.addedCourses) parts.push('新增 ' + this.diff.addedCourses.toString() + ' 门');
    if (this.diff.removedCourses) parts.push('删除 ' + this.diff.removedCourses.toString() + ' 门');
    if (this.diff.addedClasses) parts.push('新增 ' + this.diff.addedClasses.toString() + ' 课次');
    if (this.diff.removedClasses) parts.push('删除 ' + this.diff.removedClasses.toString() + ' 课次');
    if (this.diff.timeChanges) parts.push('时间调整 ' + this.diff.timeChanges.toString() + ' 次');
    if (this.diff.placeChanges) parts.push('教室变更 ' + this.diff.placeChanges.toString() + ' 次');
    return parts.join(' · ');
  }

  @Builder
  private header() {
    ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
      Row({ space: HitaDesign.gap }) {
        HeaderBackButton({ onBack: () => {
          if (this.busy) return;
          if (this.selected) this.selected = undefined;
          else this.visible = false;
        } })
        Text(this.selected ? '版本详情' : '历史版本').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1)
        if (this.selected) {
          HeaderActionButton({ label: '删除', disabled: this.busy, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { void this.confirm(false); } })
        }
      }.width('100%').height(HitaDesign.minTouchTarget)
    }
  }

  @Builder
  private versions() {
    List({ space: HitaDesign.gap }) {
      ListItem() {
        HitaListRow({ title: '当前版本', subtitle: this.counts(this.history.current),
          symbol: $r('sys.symbol.calendar'), onTap: () => { this.preview = true; } })
      }
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
      .borderRadius(HitaDesign.cardRadius)
      if (this.history.versions.length === 0) {
        ListItem() {
          Text('修改课表后，之前的版本会保存在这里').fontSize(HitaDesign.caption)
            .fontColor(HitaColors.onSurfaceVariant).width('100%').textAlign(TextAlign.Center)
            .margin({ top: HitaDesign.sectionGap })
        }
      } else {
        ListItem() {
          Column() {
            ForEach(this.history.versions, (version: TimetableHistoryVersion, index: number) => {
              HitaListRow({ title: this.timestamp(version.createdAt), subtitle: version.reason,
                detail: version.unreadable ? '版本数据不完整' : this.counts(version.snapshot),
                divider: index > 0, symbol: $r('sys.symbol.clock'),
                onTap: () => this.select(version) })
            }, (version: TimetableHistoryVersion) => version.id)
          }.width('100%').backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
          .borderRadius(HitaDesign.cardRadius)
        }
      }
    }.width('100%').layoutWeight(1).contentEndOffset(this.navBarInset)
  }

  @Builder
  private details(version: TimetableHistoryVersion) {
    List({ space: HitaDesign.gap }) {
      ListItem() {
        Column({ space: HitaDesign.space2xs }) {
          Text(this.timestamp(version.createdAt) + ' · ' + version.reason)
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).width('100%')
          HitaListRow({ title: '查看当时课表', subtitle: this.counts(version.snapshot),
            symbol: $r('sys.symbol.calendar'), disabled: this.busy, onTap: () => { this.preview = true; } })
            .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
            .borderRadius(HitaDesign.cardRadius)
        }.width('100%')
      }
      ListItem() {
        Column({ space: HitaDesign.spaceXs }) {
          Text(this.diff.changed ? '恢复后的变化' : '与当前版本相同')
            .fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          if (this.summary().length > 0) {
            Text(this.summary()).fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
      ForEach(this.diff.details, (line: string) => {
        ListItem() {
          Text(line).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).width('100%')
        }
      }, (line: string, index: number) => index.toString() + line)
    }.width('100%').layoutWeight(1)
    HitaButton({ label: '恢复此版本', disabled: this.busy || !this.diff.changed,
      onTap: () => { void this.confirm(true); } }).margin({ bottom: this.navBarInset })
  }

  @Builder
  private content() {
    SheetContent({ fillHeight: true }) {
      if (this.preview && !this.selected?.unreadable) {
        TimetableHistoryPreview({
          snapshot: this.selected?.snapshot ?? this.history.current,
          title: this.selected ? '当时课表' : '当前课表',
          onBack: () => { this.preview = false; }
        })
      } else {
        Column({ space: HitaDesign.inset }) {
          this.header()
          if (this.loading || this.error) {
            Column({ space: HitaDesign.gap }) {
              if (this.loading) {
                LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
              } else {
                Text(this.error).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
                if (this.error !== RdbHelper.HISTORY_SCOPE) {
                  HitaButton({ label: '重试', fitContent: true, variant: HitaButtonVariant.SECONDARY,
                    onTap: () => { void this.load(); } })
                }
              }
            }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
          } else if (this.selected?.unreadable) {
            Text('此版本数据不完整，无法预览或恢复').fontSize(HitaDesign.body)
              .fontColor(HitaColors.onSurfaceVariant).layoutWeight(1).textAlign(TextAlign.Center)
          } else if (this.selected) {
            this.details(this.selected as TimetableHistoryVersion)
          } else {
            this.versions()
          }
        }.height('100%').width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
        .attributeModifier(new CompatibleLightModifier(HitaDesign.heroRadius, CompatibleSheetMaterial.isEnabled(), true))
      }
    }
  }

  build() {
    HeaderActionButton({ label: '历史版本', disabled: this.disabled || this.visible,
      onTap: () => {
        this.visible = true;
        void this.load();
      } })
      .bindSheet($$this.visible, this.content(), CompatibleSheetMaterial.options({
        height: '78%', dragBar: true, showClose: false, preferType: SheetType.BOTTOM,
        maskColor: $r('app.color.hita_sheet_mask'), backgroundColor: $r('app.color.hita_surface_soft'),
        shouldDismiss: (dismiss: SheetDismiss) => { if (!this.busy) dismiss.dismiss(); },
        onWillDisappear: () => { this.visible = false; },
        onDisappear: () => { this.reset(); }
      }))
  }
}

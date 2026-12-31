import { HitaDesign } from '../../../common/theme/HitaDesign';
import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { TimetableChangeGroup, TimetableChangeKind, TimetableConflict, TimetableUpdateDiff } from '../data/TimetableUpdateDiff';

/** Line height of a 16 fp course name; the 14 fp change label shares it so both sit on one baseline row. */
const KIND_LINE_HEIGHT: number = 22;

/** 教务课表的变化清单：逐条列出，由用户决定是否以教务课表为准更新。 */
@CustomDialog
export struct TimetableUpdateDialog {
  controller: CustomDialogController;
  changes: TimetableChangeGroup[] = [];
  conflicts: TimetableConflict[] = [];
  reviewReason: string = '';
  title: string = '教务课表有更新';
  applyLabel: string = '更新';
  busyLabel: string = '更新中';
  dismissLabel: string = '暂不更新';
  onApply: (selected: string[]) => Promise<void> = async () => {};
  onDismiss: () => Promise<void> = async () => {};
  @State selected: string[] = [];
  @State busy: boolean = false;
  @State errorText: string = '';

  private async apply(): Promise<void> {
    if (this.busy || (!this.changes.length && !this.selected.length)) return;
    this.busy = true;
    this.errorText = '';
    try {
      await this.onApply(this.selected.slice());
      this.controller.close();
    } catch (_) {
      this.errorText = '课表更新失败，请稍后重试';
    } finally {
      this.busy = false;
    }
  }

  private async dismiss(): Promise<void> {
    if (this.busy) return;
    this.busy = true;
    try {
      await this.onDismiss();
    } catch (_) {
      // 记录失败只会让同一变化下次再提醒一次。
    } finally {
      this.busy = false;
    }
    this.controller.close();
  }

  private kindColor(kind: TimetableChangeKind): ResourceColor {
    if (kind === TimetableChangeKind.REMOVED) {
      return $r('app.color.hita_error');
    }
    if (kind === TimetableChangeKind.ADDED) {
      return $r('app.color.hita_primary');
    }
    return $r('app.color.hita_link');
  }

  private choose(id: string, checked: boolean): void {
    if (this.busy || checked === this.selected.includes(id)) return;
    this.selected = checked ? this.selected.concat([id]) : this.selected.filter((key: string): boolean => key !== id);
  }

  private summary(): string {
    const changes = this.changes.length ? this.changes.length.toString() + ' 处常规变更' : '';
    const conflicts = this.conflicts.length ? this.conflicts.length.toString() + ' 项待核对' : '';
    return [changes, conflicts].filter((item: string): boolean => !!item).join(' · ');
  }

  @Builder
  conflictRow(item: TimetableConflict) {
    Row({ space: HitaDesign.spaceXs }) {
      Column({ space: HitaDesign.space2xs }) {
        Text(TimetableUpdateDiff.displayName(item.name) + ' · ' + item.field)
          .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text'))
        Text(TimetableUpdateDiff.weeksText(item.weeks) + ' ' + item.slot)
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
        Text('本地  ' + item.localText)
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
        Text('教务  ' + item.remoteText)
          .fontSize(HitaDesign.caption).fontColor(item.removed ? $r('app.color.hita_error') : $r('app.color.hita_primary'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => this.choose(item.id, !this.selected.includes(item.id)))
      Checkbox()
        .select(this.selected.includes(item.id))
        .enabled(!this.busy)
        .accessibilityText((item.removed ? '同意移除' : '采用教务' + item.field) + ' ' + item.name + ' ' +
          TimetableUpdateDiff.weeksText(item.weeks) + ' ' + item.slot)
        .onChange((checked: boolean) => this.choose(item.id, checked))
    }
    .width('100%')
    .padding(HitaDesign.spaceSm)
    .borderRadius(HitaDesign.radiusMd)
    .backgroundColor($r('app.color.hita_control'))
  }

  build() {
    Column() {
      this.panel()
    }
    .width('100%')
    .padding({ left: 16, right: 16 })
  }

  @Builder
  panel() {
    Column({ space: HitaDesign.spaceMd }) {
      Column({ space: HitaDesign.space2xs }) {
        Text(this.title).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.hita_text')).width('100%')
        Text(this.summary()).fontSize(HitaDesign.caption)
          .fontColor($r('app.color.hita_text_secondary')).width('100%')
      }
      Scroll() {
        Column({ space: HitaDesign.spaceSm }) {
          if (this.reviewReason) {
            Text(this.reviewReason).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_error')).width('100%')
          }
          if (this.conflicts.length) {
            Text('勾选采用教务信息，未勾选保留本地修改')
              .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).width('100%')
            ForEach(this.conflicts, (item: TimetableConflict) => {
              this.conflictRow(item)
            }, (item: TimetableConflict): string => item.id)
            if (this.changes.length) {
              Text('一并更新').fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.hita_text')).width('100%')
            }
          }
          ForEach(this.changes, (change: TimetableChangeGroup) => {
            Row({ space: HitaDesign.spaceSm }) {
              Text(TimetableUpdateDiff.kindLabel(change.kind)).fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
                .fontColor(this.kindColor(change.kind)).lineHeight(KIND_LINE_HEIGHT)
              Column({ space: HitaDesign.space2xs }) {
                Text(TimetableUpdateDiff.displayName(change.name)).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
                  .lineHeight(KIND_LINE_HEIGHT)
                  .fontColor($r('app.color.hita_text')).width('100%')
                Text(TimetableUpdateDiff.detailText(change)).fontSize(HitaDesign.caption)
                  .fontColor($r('app.color.hita_text_secondary')).width('100%')
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .alignItems(VerticalAlign.Top)
            .accessibilityText(TimetableUpdateDiff.describe(change))
          }, (change: TimetableChangeGroup, index: number): string => index.toString() + TimetableUpdateDiff.describe(change))
        }
        .width('100%')
      }
      .width('100%')
      .constraintSize({ maxHeight: 340 })
      .scrollBar(BarState.Auto)
      if (this.errorText.length > 0) {
        Text(this.errorText)
          .fontSize(HitaDesign.caption)
          .fontColor($r('app.color.hita_error'))
          .width('100%')
      }
      Row({ space: HitaDesign.gap }) {
        HitaButton({ label: this.dismissLabel, variant: HitaButtonVariant.NEUTRAL, buttonHeight: HitaDesign.minTouchTarget,
          disabled: this.busy, onTap: () => { void this.dismiss(); } })
          .width(0)
          .layoutWeight(1)
        HitaButton({ label: this.busy ? this.busyLabel : this.applyLabel, variant: HitaButtonVariant.PRIMARY,
          buttonHeight: HitaDesign.minTouchTarget,
          disabled: this.busy || (!this.changes.length && !this.selected.length), onTap: () => { void this.apply(); } })
          .width(0)
          .layoutWeight(1)
      }.width('100%')
    }.width('100%').padding(HitaDesign.spaceLg).backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }
}

import { HitaButtonVariant } from '../../common/components/HitaButton';
import { FriendSheetButton } from './FriendSheetButton';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HitaColors } from '../../common/theme/HitaColors';
import { CompatibleLightModifier } from '../../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { FriendSlot } from './FriendSchedule';

const DAYS: string[] = ['一', '二', '三', '四', '五', '六', '日'];

export function friendDate(ms: number, year: boolean = false): string {
  const d = new Date(ms + 28800000);
  return (year ? d.getUTCFullYear() + '/' : '') + (d.getUTCMonth() + 1) + '/' + d.getUTCDate();
}

export function friendTime(ms: number): string {
  const d = new Date(ms + 28800000);
  return d.getUTCHours().toString().padStart(2, '0') + ':' + d.getUTCMinutes().toString().padStart(2, '0');
}

@Component
export struct FriendWeekGrid {
  @Prop slots: FriendSlot[] = [];
  @Prop week: number = 1;
  @Prop weeks: number = 1;
  @Prop revision: number = 0;
  @Prop single: boolean = false;
  onDay: (ms: number) => void = () => {};
  onFree: (from: number, revision: number) => void = () => {};
  onWeek: (value: number) => void = () => {};

  private readonly lightEnabled: boolean = CompatibleSheetMaterial.isEnabled();

  private row(period: number): FriendSlot[] {
    return this.slots.filter((slot: FriendSlot) => slot.period === period);
  }

  private label(slot: FriendSlot): string {
    if (slot.unknown.length > 0) return '—';
    if (slot.busy.length > 0) return this.single ? '忙' : slot.busy.length + '人';
    return '空';
  }

  private heading(slot: FriendSlot): string {
    return friendDate(slot.from) + ' 周' + DAYS[slot.day - 1] + '  ' + friendTime(slot.from) + '–' + friendTime(slot.to);
  }

  private chooseWeek(): void {
    if (this.weeks <= 1 || !this.slots.length) return;
    const labels: string[] = [];
    for (let i = 1; i <= this.weeks; i++) {
      const monday = this.slots[0].from + (i - this.week) * 604800000;
      labels.push('第 ' + i + ' 周  ·  ' + friendDate(monday) + ' – ' + friendDate(monday + 518400000));
    }
    this.getUIContext().showTextPickerDialog({
      range: labels, selected: this.week - 1, canLoop: false,
      onAccept: (result: TextPickerResult) => {
        if (typeof result.index === 'number') this.onWeek(result.index + 1);
      }
    });
  }

  private showDetail(slot: FriendSlot): void {
    if (!this.single && !slot.busy.length && !slot.unknown.length) {
      this.onFree(slot.from, this.revision);
      return;
    }
    const lines: string[] = [];
    if (slot.unknown.length) lines.push('超出课表日期　' + slot.unknown.join('、'));
    const hidden = slot.busy.filter((name: string) => !slot.details.some((line: string) => line.startsWith(name + ' · ')));
    if (hidden.length) lines.push('有安排　' + hidden.join('、'));
    if (slot.details.length) lines.push(slot.details.join('\n'));
    if (!lines.length) lines.push('该时段课表内没有课。');
    this.getUIContext().showAlertDialog({ title: this.heading(slot), message: lines.join('\n\n'),
      confirm: { value: '知道了', action: () => {} } });
  }

  @Builder
  cell(slot: FriendSlot) {
    Text(this.label(slot))
      .fontSize(HitaDesign.label).fontWeight(FontWeight.Medium).textAlign(TextAlign.Center)
      .fontColor(slot.unknown.length ? HitaColors.onSurfaceVariant :
        slot.busy.length ? HitaColors.primary : $r('app.color.hita_success'))
      .backgroundColor(slot.unknown.length ? $r('app.color.hita_surface_soft') :
        slot.busy.length ? HitaColors.selected : $r('app.color.hita_success_surface'))
      .borderRadius(HitaDesign.radiusSm)
      .height(HitaDesign.controlHeight).layoutWeight(1).maxLines(1)
      .accessibilityText(this.heading(slot) + (slot.unknown.length ? '，数据不全' :
        slot.busy.length ? '，' + slot.busy.length + ' 人有课' : this.single ? '，空闲' : '，共同空闲，查询空教室'))
      .attributeModifier(new CompatibleLightModifier(HitaDesign.radiusSm, this.lightEnabled))
      .onClick(() => this.showDetail(slot))
  }

  build() {
    Column({ space: HitaDesign.space2xs }) {
      ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: this.lightEnabled }) {
        Row() {
          FriendSheetButton({ label: '上周', fitContent: true, buttonHeight: HitaDesign.compactControlHeight,
            disabled: this.week <= 1, variant: HitaButtonVariant.NEUTRAL,
            onTap: () => this.onWeek(this.week - 1) })
          Column({ space: HitaDesign.space2xs }) {
            Row({ space: HitaDesign.space2xs }) {
              Text('第 ' + this.week + ' 周').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
                .fontColor(HitaColors.onSurface)
              if (this.weeks > 1) {
                SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(HitaDesign.iconXs)
                  .fontColor([HitaColors.onSurfaceVariant])
              }
            }
            if (this.slots.length > 0) {
              Text(friendDate(this.slots[0].from) + ' – ' + friendDate(this.slots[this.slots.length - 1].from))
                .fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
            }
          }.layoutWeight(1)
          .attributeModifier(new CompatibleLightModifier(HitaDesign.radiusMd, this.lightEnabled && this.weeks > 1))
          .onClick(() => this.chooseWeek()).accessibilityText('选择周次，第' + this.week + '周')
          FriendSheetButton({ label: '下周', fitContent: true, buttonHeight: HitaDesign.compactControlHeight,
            disabled: this.week >= this.weeks, variant: HitaButtonVariant.NEUTRAL,
            onTap: () => this.onWeek(this.week + 1) })
        }.width('100%')
      }
      Row({ space: HitaDesign.space2xs }) {
        Text('节次').fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
          .width(HitaDesign.controlHeight).textAlign(TextAlign.Center)
        ForEach(this.row(1), (day: FriendSlot) => {
          Column({ space: HitaDesign.space2xs }) {
            Text(DAYS[day.day - 1]).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
            Text(friendDate(day.from)).fontSize(HitaDesign.dockLabel).fontColor(HitaColors.onSurfaceVariant)
              .maxLines(1)
          }.layoutWeight(1)
          .attributeModifier(new CompatibleLightModifier(HitaDesign.radiusSm,
            this.lightEnabled && this.single && !day.unknown.length))
          .onClick(() => {
            if (this.single && !day.unknown.length) this.onDay(day.from);
          })
        }, (day: FriendSlot) => day.from.toString())
      }.width('100%').margin({ top: HitaDesign.spaceXs, bottom: HitaDesign.space2xs })
      ForEach(this.slots.slice(0, this.slots.length / 7), (period: FriendSlot) => {
        Row({ space: HitaDesign.space2xs }) {
          Column({ space: HitaDesign.space2xs }) {
            Text(period.period.toString()).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
            Text(friendTime(period.from)).fontSize(HitaDesign.dockLabel).fontColor(HitaColors.onSurfaceVariant)
          }.width(HitaDesign.controlHeight)
          ForEach(this.row(period.period), (item: FriendSlot) => {
            this.cell(item)
          }, (item: FriendSlot) => item.from.toString())
        }.width('100%')
      }, (period: FriendSlot) => this.revision + '/' + period.from)
    }
    .width('100%').padding(HitaDesign.spaceSm)
    .borderRadius(HitaDesign.cardRadius).backgroundColor($r('app.color.hita_surface'))
  }
}

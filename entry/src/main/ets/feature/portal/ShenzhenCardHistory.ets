import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CourseModeSegment } from '../timetable/views/CourseModeSegment';
import { shanghaiTime } from './CampusCard';
import { CardTransaction, HistoryRange, HistoryView } from './ShenzhenLedger';

@Component
export struct ShenzhenCardHistory {
  @Prop view: HistoryView = new HistoryView();
  onChange: (range: HistoryRange, year: number, month: number, page: number) => void = () => {};
  private months: number[] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12];
  private entryOffset: number = HitaDesign.spaceLg;

  private selectRange(range: HistoryRange): void {
    if (range === this.view.range || range < HistoryRange.MONTH || range > HistoryRange.ALL) return;
    this.entryOffset = range > this.view.range ? HitaDesign.spaceLg : -HitaDesign.spaceLg;
    this.getUIContext().animateTo({ duration: 220, curve: Curve.FastOutSlowIn }, () => {
      this.onChange(range, this.view.year, this.view.month, 1);
    });
  }

  @Builder
  pagination() {
    Row({ space: HitaDesign.spaceXs }) {
      HitaButton({ label: '上一页', buttonHeight: HitaDesign.controlHeight, fitContent: true,
        variant: HitaButtonVariant.SECONDARY, disabled: this.view.page <= 1,
        onTap: () => this.onChange(this.view.range, this.view.year, this.view.month, this.view.page - 1) })
      Text(this.view.page + ' / ' + this.view.pages).fontSize(HitaDesign.caption)
        .fontColor(HitaColors.onSurfaceVariant).layoutWeight(1).textAlign(TextAlign.Center)
      HitaButton({ label: '下一页', buttonHeight: HitaDesign.controlHeight, fitContent: true,
        variant: HitaButtonVariant.SECONDARY, disabled: this.view.page >= this.view.pages,
        onTap: () => this.onChange(this.view.range, this.view.year, this.view.month, this.view.page + 1) })
    }.width('100%')
  }

  @Builder
  record(row: CardTransaction) {
    Row({ space: HitaDesign.spaceSm }) {
      Column({ space: HitaDesign.space2xs }) {
        Text(row.merchant || row.type || '校园卡交易').fontSize(HitaDesign.body)
          .fontColor(HitaColors.onSurface).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(shanghaiTime(row.time) + (row.merchant && row.type ? '  ' + row.type : ''))
          .fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      Text((row.cents > 0 ? '+' : row.cents < 0 ? '-' : '') + '¥ ' + (Math.abs(row.cents) / 100).toFixed(2))
        .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
        .fontColor(row.cents > 0 ? $r('app.color.hita_success') : HitaColors.onSurface)
    }.width('100%').constraintSize({ minHeight: HitaDesign.rowMinHeight })
  }

  @Builder
  rangeContent(range: HistoryRange) {
    Column({ space: HitaDesign.spaceSm }) {
      if (range !== HistoryRange.ALL) {
        Row({ space: HitaDesign.spaceXs }) {
          Select(this.view.years.map((year: number): SelectOption => ({ value: year + '年' })))
            .value(this.view.year + '年').selected(this.view.years.indexOf(this.view.year)).layoutWeight(1)
            .onSelect((index: number) => this.onChange(this.view.range, this.view.years[index], this.view.month, 1))
          if (range === HistoryRange.MONTH) {
            Select(this.months.map((month: number): SelectOption => ({ value: month + '月' })))
              .value(this.view.month + '月').selected(this.view.month - 1).layoutWeight(1)
              .onSelect((index: number) => this.onChange(this.view.range, this.view.year, index + 1, 1))
          }
        }.width('100%')
      }
      if (this.view.amount) {
        Row() {
          Text(this.view.complete ? '消费合计' : '已同步消费').fontSize(HitaDesign.caption)
            .fontColor(HitaColors.onSurfaceVariant)
          Blank()
          Text('¥ ' + this.view.amount).fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface)
        }.width('100%')
      }
      if (this.view.pages > 1) {
        this.pagination()
      }
      if (!this.view.rows.length) {
        Text(this.view.complete ? '该时段暂无交易' : '该时段暂无已同步记录')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      } else {
        Column() {
          ForEach(this.view.rows, (item: CardTransaction) => {
            Divider().color(HitaColors.divider).strokeWidth(HitaDesign.hairline)
            this.record(item)
          }, (item: CardTransaction) => item.id)
        }.width('100%')
      }
      if (this.view.pages > 1) {
        this.pagination()
      }
      if (this.view.updated) {
        Text('上次同步  ' + this.view.updated).fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
    .transition(TransitionEffect.asymmetric(
      TransitionEffect.translate({ x: this.entryOffset }).combine(TransitionEffect.OPACITY),
      TransitionEffect.OPACITY))
  }

  build() {
    Column({ space: HitaDesign.spaceSm }) {
      Row() {
        Text('交易明细').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
        Blank()
        Text('共 ' + this.view.count + ' 笔').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }.width('100%')
      CourseModeSegment({ labels: ['按月', '按年', '全部'], selectedIndex: this.view.range,
        onSelect: (index: number) => this.selectRange(index) })
      Stack({ alignContent: Alignment.TopStart }) {
        ForEach([this.view.range], (range: HistoryRange) => {
          this.rangeContent(range)
        }, (range: HistoryRange) => range.toString())
      }.width('100%').clip(true)
    }.width('92%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
    .alignItems(HorizontalAlign.Start).padding(HitaDesign.spaceLg)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.heroRadius)
  }
}

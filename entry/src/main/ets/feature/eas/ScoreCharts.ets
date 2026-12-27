import { HitaButton } from '../../common/components/HitaButton';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { ScoreBand, ScoreDistribution, ScoreTermPoint, ScoreTrend } from './data/ScoreAnalysis';

export function scoreBandColor(index: number): ResourceColor {
  if (index === 0) return HitaColors.error;
  if (index === 1) return $r('app.color.hita_warning');
  if (index === 2) return HitaColors.primary;
  if (index === 3) return $r('app.color.hita_success');
  return HitaColors.onSurfaceVariant;
}

@Component
export struct ScoreDistributionCard {
  @Prop distribution: ScoreDistribution = new ScoreDistribution();
  @Prop midterm: boolean = false;
  @Prop selected: number = -1;
  onSelect: (index: number) => void = () => {};

  build() {
    Column({ space: HitaDesign.spaceXs }) {
      Row() {
        Text(this.midterm ? '期中原始分分布' : '课程成绩分布').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1)
        Text('计入 ' + this.distribution.counted.toString() + ' 门')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }.width('100%')
      if (this.distribution.counted > 0) {
        ForEach(this.distribution.bands, (band: ScoreBand, index: number) => {
          Row({ space: HitaDesign.spaceXs }) {
            Text(band.label).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
              .width(HitaDesign.rowMinHeight)
            Progress({ value: band.count, total: this.distribution.counted, type: ProgressType.Linear })
              .color(this.midterm ? HitaColors.primary : scoreBandColor(index)).backgroundColor(HitaColors.control)
              .style({ strokeWidth: HitaDesign.spaceXs }).layoutWeight(1)
            Text(band.count.toString() + ' 门').fontSize(HitaDesign.caption)
              .fontColor(HitaColors.onSurface).width(HitaDesign.rowMinHeight).textAlign(TextAlign.End)
            Text(Math.round(band.count * 100 / this.distribution.counted).toString() + '%')
              .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              .width(HitaDesign.minTouchTarget).textAlign(TextAlign.End)
          }.width('100%').constraintSize({ minHeight: HitaDesign.minTouchTarget })
          .padding({ left: HitaDesign.spaceXs, right: HitaDesign.spaceXs })
          .backgroundColor(this.selected === index ? HitaColors.selected : Color.Transparent)
          .borderRadius(HitaDesign.radiusMd)
          .accessibilityGroup(true).accessibilityText(band.label + ' 分，' + band.count.toString() + ' 门')
          .accessibilitySelected(this.selected === index)
          .enabled(band.count > 0).onClick(() => this.onSelect(index))
        })
      }
      if (this.distribution.excluded) {
        Text(this.distribution.excluded.toString() + ' 门成绩不在 0–100 分范围内或无数值，未计入')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
    }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }
}

const PLOT_HEIGHT: number = 120;
const DOT_SIZE: number = 8;

@Component
export struct ScoreTrendCard {
  @Prop trend: ScoreTrend = new ScoreTrend();
  onRetry: () => void = () => {};
  @State private weighted: boolean = false;
  @State private plotWidth: number = 0;

  private points(): ScoreTermPoint[] {
    return this.trend.points.filter((point: ScoreTermPoint) => point.value(this.weighted) >= 0);
  }

  private lowerBound(): number {
    let minimum: number = 100;
    for (const point of this.points()) minimum = Math.min(minimum, point.value(this.weighted));
    return Math.min(80, Math.max(0, Math.floor((minimum - 2) / 10) * 10));
  }

  private x(index: number): number {
    const span = Math.max(0, this.plotWidth - DOT_SIZE);
    return DOT_SIZE / 2 + span * index / Math.max(1, this.points().length - 1);
  }

  private y(point: ScoreTermPoint): number {
    return (100 - point.value(this.weighted)) * PLOT_HEIGHT / (100 - this.lowerBound());
  }

  private delta(index: number): string {
    if (index === 0) return '—';
    const points = this.points();
    const diff = points[index].value(this.weighted) - points[index - 1].value(this.weighted);
    return Math.abs(diff) < 0.005 ? '持平' : (diff > 0 ? '+' : '') + diff.toFixed(2);
  }

  @Builder
  private graph() {
    Row({ space: HitaDesign.spaceSm }) {
      Column() {
        Text('100').fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
        Text(String((100 + this.lowerBound()) / 2)).fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
        Text(String(this.lowerBound())).fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
      }.height(PLOT_HEIGHT + HitaDesign.spaceMd).justifyContent(FlexAlign.SpaceBetween).alignItems(HorizontalAlign.End)
      Stack({ alignContent: Alignment.TopStart }) {
        Column() {
          Divider().color(HitaColors.divider)
          Divider().color(HitaColors.divider)
          Divider().color(HitaColors.divider)
        }.width('100%').height(PLOT_HEIGHT).justifyContent(FlexAlign.SpaceBetween)
        if (this.plotWidth > DOT_SIZE) {
          ForEach(this.points(), (point: ScoreTermPoint, index: number) => {
            if (index > 0) {
              Line().width('100%').height(PLOT_HEIGHT)
                .startPoint([this.x(index - 1), this.y(this.points()[index - 1])])
                .endPoint([this.x(index), this.y(point)])
                .stroke(HitaColors.primary).strokeWidth(2)
            }
            Circle().width(DOT_SIZE).height(DOT_SIZE).fill(HitaColors.primary)
              .position({ x: this.x(index) - DOT_SIZE / 2, y: this.y(point) - DOT_SIZE / 2 })
          })
        }
      }.layoutWeight(1).height(PLOT_HEIGHT).onAreaChange((_old: Area, next: Area) => {
        this.plotWidth = Number(next.width);
      })
    }.width('100%').accessibilityLevel('no-hide-descendants')
    Row() {
      Text(this.points()[0].label).fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
      Blank()
      Text(this.points()[this.points().length - 1].label).fontSize(HitaDesign.label)
        .fontColor(HitaColors.onSurfaceVariant)
    }.width('100%').padding({ left: HitaDesign.spaceXl })
  }

  @Builder
  private termRows() {
    Row() {
      Text('学期').layoutWeight(1).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text('计入').layoutWeight(1).textAlign(TextAlign.End)
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text(this.weighted ? '加权均分' : '平均分').layoutWeight(1).textAlign(TextAlign.End)
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text('变化').layoutWeight(1).textAlign(TextAlign.End)
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    }.width('100%')
    ForEach(this.points(), (point: ScoreTermPoint, index: number) => {
      Row() {
        Text(point.label).layoutWeight(1).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
        Text(this.weighted ? Number(point.stats.numericCredits.toFixed(2)) + ' 学分' :
          point.stats.numericCount + ' 门').layoutWeight(1).textAlign(TextAlign.End)
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        Text(point.value(this.weighted).toFixed(2)).layoutWeight(1).textAlign(TextAlign.End)
          .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.primary)
        Text(this.delta(index)).layoutWeight(1).textAlign(TextAlign.End)
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }.width('100%').accessibilityGroup(true)
    })
  }

  build() {
    Column({ space: HitaDesign.spaceSm }) {
      Row({ space: HitaDesign.spaceXs }) {
        Text('学期趋势').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1)
        Select([{ value: '平均分' }, { value: '学分加权均分' }])
          .selected(this.weighted ? 1 : 0).value(this.weighted ? '学分加权均分' : '平均分')
          .onSelect((index: number) => { this.weighted = index === 1; })
      }.width('100%')
      if (this.points().length > 1) {
        this.graph()
      } else if (!this.trend.error) {
        Text(this.points().length ? '仅 1 个学期有可比较的成绩' :
          (this.weighted ? '暂无含学分的百分制成绩' : '暂无可按学期统计的百分制成绩'))
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      if (this.points().length) {
        this.termRows()
      }
      if (this.trend.limited) {
        Text('统计所选学期及之前 5 个学期').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      if (this.trend.noScores || this.points().length < this.trend.points.length) {
        Text('已略过没有可计入成绩的学期').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      if (this.trend.unassigned) {
        Text(this.trend.unassigned + ' 门成绩缺少可识别的学期，未计入趋势')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      if (this.trend.error || this.trend.missingTerms) {
        Text(this.trend.error || this.trend.missingTerms + ' 个学期读取失败，当前仅展示已读取的成绩')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        HitaButton({ label: '重试', fitContent: true, buttonHeight: HitaDesign.controlHeight, onTap: this.onRetry })
      }
    }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }
}

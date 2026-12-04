import { WidgetEventSurface } from '../../feature/widget/WidgetEventSurface';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { WeekCalendar, WeekCalendarHeader, WidgetDateStrip } from '../../feature/widget/WeekCalendar';
import { WeekItem, WidgetWeek } from '../../feature/widget/WidgetWeek';

const SMALL_FORM: number = 2;
const COMPACT_FORM: number = 3;


@Component
export struct WeekCardFace {
  @Prop highlight: boolean = false;
  @Prop dimension: number = 4;
  @Prop week: WidgetWeek = new WidgetWeek();
  @Prop selectedDay: number = 0;
  @Prop hasBackground: boolean = false;
  selectDay: (index: number) => void = (): void => {};
  openItem: (id: string) => void = (): void => {};

  @Builder
  notice() {
    Text(this.week.message || '当天没有课程或考试')
      .fontSize(HitaDesign.caption)
      .fontColor($r('app.color.hita_text_secondary'))
      .textAlign(TextAlign.Center)
      .width('100%').layoutWeight(1)
  }

  @Builder
  compactRow(item: WeekItem) {
    Stack() {
      WidgetEventSurface({ highlight: this.highlight, radius: HitaDesign.radiusSm })
      Row({ space: 8 }) {
        Text(WidgetWeek.clock(item.start)).fontSize(HitaDesign.label)
          .fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text_secondary'))
        Text((item.exam ? '考试 · ' : '') + item.name).layoutWeight(1)
          .fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
          .fontColor(item.exam ? $r('app.color.hita_error') : $r('app.color.hita_text'))
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.dimension !== SMALL_FORM && item.place) {
          Text(item.place).constraintSize({ maxWidth: '28%' }).fontSize(HitaDesign.label)
            .fontColor($r('app.color.hita_text_secondary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.width('100%').constraintSize({ minHeight: 28 })
        .padding({ left: HitaDesign.spaceXs, right: HitaDesign.spaceXs })
    }.width('100%').height(HitaDesign.spaceXl).onClick((): void => this.openItem(item.id))
  }

  @Builder
  dayAgenda() {
    List({ space: HitaDesign.space2xs }) {
      ForEach(this.week.days[this.selectedDay]?.items ?? [], (item: WeekItem) => {
        ListItem() { this.compactRow(item) }
      }, (item: WeekItem): string => JSON.stringify(item))
    }.width('100%').layoutWeight(1).scrollBar(BarState.Auto)
    .padding({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm })
  }

  build() {
    Column() {
      if (this.dimension !== COMPACT_FORM && this.dimension !== SMALL_FORM) {
        WeekCalendar({ highlight: this.highlight, hasBackground: this.hasBackground, week: this.week, selectedDay: this.selectedDay,
          selectDay: (index: number): void => { this.selectDay(index); },
          openItem: (id: string): void => this.openItem(id) })
      } else {
        Column({ space: HitaDesign.space2xs }) {
          Row() {
            WeekCalendarHeader({ small: this.dimension === SMALL_FORM, termLabel: WidgetWeek.termLabel(this.week.days[this.selectedDay]) })
          }.width('100%').padding({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm })
          Row() {
            WidgetDateStrip({ compact: true, week: this.week, selectedDay: this.selectedDay,
              selectDay: (index: number): void => this.selectDay(index) })
          }.width('100%').padding({ left: HitaDesign.spaceXs, right: HitaDesign.spaceXs })
          if (!this.week.message && this.week.days[this.selectedDay]?.items.length) {
            this.dayAgenda()
          } else {
            this.notice()
          }
        }.width('100%').height('100%').padding({ top: HitaDesign.spaceXs, bottom: HitaDesign.spaceXs })
      }
    }.width('100%').height('100%')
  }
}

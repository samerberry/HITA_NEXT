import { HeaderFadeMask } from '../../../common/components/HeaderFadeMask';
import { DAY_MILLIS, EasEventItem, EasTimetable, WEEK_MILLIS } from '../../../common/model/timetable/TimetableModels';
import { HeaderFade } from '../../../common/theme/HeaderFade';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { TimetableDisplayOptions } from '../data/TimetableDisplayOptions';
import { TimetableCardMaterials } from './TimetableCardMaterials';
import { usesPhoneTimetable } from './TimetableScreenLayout';
import {
  DOW_NAMES, drawTimetableWeek, eventsOfWeek, TIMETABLE_GUTTER_WIDTH, TIMETABLE_HEADER_HEIGHT,
  TimetableAxis, TimetableCardLayer, TimetableCardSurface
} from './TimetableWeekDraw';

/** Read-only input shared by selection and saved timetable previews. */
export interface WeekGridPreview {
  table: EasTimetable;
  events: EasEventItem[];
  hasCalendar: boolean;
}

/** 每个滑动页有独立的绘图上下文和命中区域，预览不接入课表编辑操作。 */
@Component
export struct SelectionWeekGrid {
  preview: WeekGridPreview = { table: new EasTimetable(), events: [], hasCalendar: false };
  week: number = 1;
  @Prop bottomInset: number = 0;
  onDetail: (courseKey: string, eventIds: string[]) => void = () => {};
  @StorageProp('hita_appearance_dark') @Watch('redraw') dark: boolean = false;
  @State private gridHeight: number = 0;
  @State private viewportHeight: number = 0;
  @State private fadeOpacity: number = 0;
  @State private cards: TimetableCardSurface[] = [];
  private scroller: Scroller = new Scroller();
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private axis: TimetableAxis = new TimetableAxis();
  private events: EasEventItem[] = [];
  private ready: boolean = false;

  aboutToAppear(): void {
    this.events = eventsOfWeek(this.preview.table, this.preview.events, this.week);
    this.axis = TimetableAxis.forEvents(this.preview.table, this.events);
    this.gridHeight = this.axis.canvasHeight(0, true);
  }

  private redraw(): void {
    if (!this.ready || this.canvas.width <= 0 || this.canvas.height <= 0) return;
    const layer = new TimetableCardLayer();
    drawTimetableWeek(this.canvas, this.canvas.width, this.canvas.height, this.preview.table, this.events,
      this.week, false, this.axis.hourHeight(this.canvas.height), 0, false, false, '', this.dark, layer,
      new TimetableDisplayOptions(), undefined, false, false, this.axis);
    this.cards = layer.surfaces;
  }

  private openCard(card: TimetableCardSurface | undefined): void {
    if (!card) return;
    const event = this.events.find((item: EasEventItem): boolean => item.id === card.eventIds[0]);
    if (event) this.onDetail(event.subjectId, card.eventIds);
  }

  private date(day: number): Date {
    return new Date(this.preview.table.startTime + (this.week - 1) * WEEK_MILLIS + day * DAY_MILLIS);
  }

  private blurStops(): FractionStop[] {
    const end = TIMETABLE_HEADER_HEIGHT / Math.max(this.viewportHeight, TIMETABLE_HEADER_HEIGHT + 1);
    return [[1, 0], [0.84, end * 0.25], [0.5, end * 0.5], [0.16, end * 0.75], [0, end], [0, 1]];
  }

  @Builder
  private dateHeader() {
    Row() {
      Text(this.preview.hasCalendar ? (this.date(0).getMonth() + 1).toString() + '月' : '')
        .fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
        .width(TIMETABLE_GUTTER_WIDTH).textAlign(TextAlign.Center)
      ForEach(DOW_NAMES, (name: string, day: number) => {
        Column({ space: HitaDesign.space2xs }) {
          Text(name).fontSize(HitaDesign.label).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          if (this.preview.hasCalendar) {
            Text(this.date(day).getDate().toString()).fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
          }
        }.layoutWeight(1)
      }, (name: string) => name)
    }.height(TIMETABLE_HEADER_HEIGHT).width('100%').hitTestBehavior(HitTestMode.None)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Scroll(this.scroller) {
        Column() {
          Blank().height(TIMETABLE_HEADER_HEIGHT)
          Stack({ alignContent: Alignment.TopStart }) {
            Canvas(this.canvas)
              .width('100%').height('100%').backgroundColor(Color.Transparent).hitTestBehavior(HitTestMode.None)
              .onReady(() => {
                this.ready = true;
                this.redraw();
              })
            TimetableCardMaterials({
              cards: this.cards, contentHeight: this.gridHeight,
              onCardClick: (key: string) => this.openCard(this.cards.find((c: TimetableCardSurface) => c.key === key))
            })
          }.width('100%').height(this.gridHeight)
          Blank().height(this.bottomInset)
        }.width('100%')
      }
      .width('100%').height('100%').backgroundColor(Color.Transparent).scrollBar(BarState.Off)
      .linearGradientBlur(20, { direction: GradientDirection.Bottom, fractionStops: this.blurStops() })
      .onAreaChange((_old: Area, area: Area) => {
        this.viewportHeight = Number(area.height);
        const viewport = this.viewportHeight - TIMETABLE_HEADER_HEIGHT - this.bottomInset;
        if (viewport > 0) this.gridHeight = this.axis.canvasHeight(viewport, usesPhoneTimetable() || viewport < 480);
      })
      .onDidScroll(() => {
        this.fadeOpacity = HeaderFade.opacity(this.scroller.currentOffset().yOffset);
      })
      HeaderFadeMask({ maskOpacity: this.fadeOpacity, headerHeight: TIMETABLE_HEADER_HEIGHT })
      this.dateHeader()
    }.width('100%').height('100%')
  }
}

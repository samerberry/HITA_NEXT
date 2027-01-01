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
  gridEvents?: EasEventItem[];
  hasCalendar: boolean;
}

interface MarkedCourseCard {
  surface: TimetableCardSurface;
  title: string;
  pending: boolean;
  conflict: boolean;
}

// 重叠分栏时至少容纳一列汉字。
const NARROW_TITLE_SIZE: number = 8;

/** 每个滑动页有独立的绘图上下文和命中区域，预览不接入课表编辑操作。 */
@Component
export struct SelectionWeekGrid {
  preview: WeekGridPreview = { table: new EasTimetable(), events: [], hasCalendar: false };
  week: number = 1;
  @Prop bottomInset: number = 0;
  @Prop @Watch('redraw') pendingKeys: string[] = [];
  @Prop @Watch('redraw') conflictKeys: string[] = [];
  onDetail: (courseKey: string, eventIds: string[]) => void = () => {};
  @StorageProp('hita_appearance_dark') @Watch('redraw') dark: boolean = false;
  @State private gridHeight: number = 0;
  @State private viewportHeight: number = 0;
  @State private fadeOpacity: number = 0;
  @State private cards: TimetableCardSurface[] = [];
  @State private marked: MarkedCourseCard[] = [];
  private scroller: Scroller = new Scroller();
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private axis: TimetableAxis = new TimetableAxis();
  private events: EasEventItem[] = [];
  private ready: boolean = false;

  aboutToAppear(): void {
    this.events = eventsOfWeek(this.preview.table, this.preview.gridEvents ?? this.preview.events, this.week);
    this.axis = TimetableAxis.forEvents(this.preview.table, this.events);
    this.gridHeight = this.axis.canvasHeight(0, true);
  }

  private markedTitle(event: EasEventItem, conflict: boolean): string {
    if (!conflict) return event.name;
    const sameName = this.events.filter((other: EasEventItem) => other.subjectId !== event.subjectId &&
      other.name === event.name && event.from < other.to && other.from < event.to);
    if (!sameName.length) return event.name;
    // 同名课次重叠时，窄列仅显示可区分两班的信息，完整课程名仍可点开查看。
    if (event.teacher && sameName.every(other => other.teacher !== event.teacher)) return event.teacher;
    if (event.place && sameName.every(other => other.place !== event.place)) return event.place;
    return event.name;
  }

  private redraw(): void {
    if (!this.ready || this.canvas.width <= 0 || this.canvas.height <= 0) return;
    const layer = new TimetableCardLayer();
    drawTimetableWeek(this.canvas, this.canvas.width, this.canvas.height, this.preview.table, this.events,
      this.week, false, this.axis.hourHeight(this.canvas.height), 0, false, false, '', this.dark, layer,
      new TimetableDisplayOptions(), undefined, false, false, this.axis);
    if (!this.pendingKeys.length && !this.conflictKeys.length) {
      this.cards = layer.surfaces;
      this.marked = [];
      return;
    }
    // 冲突名单覆盖整个学期，只标记本周确实与其他教学班重叠的课次。
    const byId = new Map<string, EasEventItem>();
    const overlaps = new Set<string>();
    for (const event of this.events) {
      byId.set(event.id, event);
      if (this.conflictKeys.includes(event.subjectId) && this.events.some((other: EasEventItem) =>
        other.subjectId !== event.subjectId && event.from < other.to && other.from < event.to)) {
        overlaps.add(event.id);
      }
    }
    const regular: TimetableCardSurface[] = [];
    const marked: MarkedCourseCard[] = [];
    for (const card of layer.surfaces) {
      const event = byId.get(card.eventIds[0]);
      const pending = !!event && this.pendingKeys.includes(event.subjectId);
      // 连堂合并后，冲突可能只发生在后半节。
      const conflict = card.eventIds.some((id: string) => overlaps.has(id));
      if (event && (pending || conflict)) {
        marked.push({ surface: card, title: this.markedTitle(event, conflict), pending: pending, conflict: conflict });
      } else {
        regular.push(card);
      }
    }
    this.cards = regular;
    this.marked = marked;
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
  private markedCard(item: MarkedCourseCard) {
    Column() {
      Text(item.title)
        .width('100%').layoutWeight(1).textAlign(TextAlign.Center).wordBreak(WordBreak.BREAK_ALL)
        .fontWeight(FontWeight.Medium).minFontSize(NARROW_TITLE_SIZE).maxFontSize(HitaDesign.label)
        .maxLines(item.surface.width < HitaDesign.spaceLg ? 6 : 3).textOverflow({ overflow: TextOverflow.Ellipsis })
        .fontColor(item.pending ? HitaColors.onSurface : HitaColors.onPrimary)
      if (item.surface.place && item.surface.width >= HitaDesign.spaceXl && item.surface.height >= HitaDesign.minTouchTarget) {
        Text(item.surface.place.text)
          .fontSize(HitaDesign.dockLabel).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .fontColor(item.pending ? HitaColors.onSurface : HitaColors.onPrimary)
      }
    }
    .width(item.surface.width).height(item.surface.height)
    .position({ x: item.surface.left, y: item.surface.top })
    .backgroundColor(item.pending ? (item.conflict ? HitaColors.errorSurface : HitaColors.selected) :
      $r('app.color.hita_error_fill'))
    .border({ width: item.conflict ? 1.5 : 1, radius: item.surface.radius,
      color: item.conflict ? HitaColors.error : HitaColors.primary,
      style: item.pending ? BorderStyle.Dashed : BorderStyle.Solid })
    .clip(true)
    .accessibilityText((item.pending ? '预选' : '已选') + ' ' + item.title + (item.conflict ? '，时间冲突' : ''))
    .onClick(() => this.openCard(item.surface))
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
            ForEach(this.marked, (item: MarkedCourseCard) => {
              this.markedCard(item)
            }, (item: MarkedCourseCard) => item.surface.renderKey() + ':' + item.title + ':' +
              item.pending.toString() + ':' + item.conflict.toString())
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

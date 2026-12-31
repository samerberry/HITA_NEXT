import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { CourseSideLinks } from './CourseSideLinks';
import { timetableBlockColor } from './TimetableWeekDraw';

// Bind the text as a prop: a by-value @Builder argument keeps the first selected lesson.
@Component
struct PaneDetail {
  symbol: Resource = $r('sys.symbol.calendar');
  @Prop value: string = '';

  build() {
    Row({ space: HitaDesign.spaceXs }) {
      SymbolGlyph(this.symbol)
        .fontSize(HitaDesign.iconSm)
        .fontColor([HitaColors.onSurfaceVariant])
        .width(HitaDesign.iconMd)
        .flexShrink(0)
      Text(this.value)
        .fontSize(HitaDesign.caption)
        .fontColor(HitaColors.onSurface)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
  }
}

@Component
export struct TimetableCoursePane {
  @Prop @Watch('onEventChanged') event: EasEventItem = new EasEventItem();
  @Prop endTime: number = 0;
  @Prop creaseTop: number = 0;
  @Prop creaseHeight: number = 0;
  @Prop periodText: string = '';
  @Prop dateText: string = '';
  @Prop progressText: string = '';
  @Prop revision: number = 0;
  onMore: (event: EasEventItem) => void = () => {};
  onTasks: (event: EasEventItem, subjectId: string, taskId: string) => void = () => {};
  onResources: (event: EasEventItem) => void = () => {};
  private scroller: Scroller = new Scroller();
  private currentId: string = '';

  aboutToAppear(): void {
    this.currentId = this.event.id;
  }

  private onEventChanged(): void {
    if (this.currentId === this.event.id) return;
    this.currentId = this.event.id;
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 });
  }

  @Builder
  private summary() {
    Column({ space: this.creaseHeight > 0 ? HitaDesign.spaceXs : HitaDesign.spaceSm }) {
      Row({ space: HitaDesign.spaceXs }) {
        Column()
          .width(HitaDesign.space2xs)
          .height(HitaDesign.spaceLg)
          .borderRadius(HitaDesign.radiusSm)
          .backgroundColor(timetableBlockColor(this.event.color))
        Text(this.event.name && this.event.name !== 'NULL' ? this.event.name : '未命名课程')
          .fontSize(HitaDesign.section)
          .fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface)
          .layoutWeight(1)
      }
      .width('100%')
      PaneDetail({ symbol: $r('sys.symbol.calendar'), value: this.dateText })
      PaneDetail({ symbol: $r('sys.symbol.clock'), value: EasTimeTools.printTime(this.event.from) + ' – ' +
        EasTimeTools.printTime(this.endTime) +
        (this.event.type === EasEventType.CLASS && this.event.fromNumber > 0 ? '  ' + this.periodText : '') })
      PaneDetail({ symbol: $r('sys.symbol.pin'), value: this.event.place.trim() ||
        (this.event.type === EasEventType.EXAM ? '考场待定' : '教室待定') })
      if (this.event.type === EasEventType.CLASS) {
        if (this.event.teacher.trim() && this.event.teacher.trim() !== 'NULL') {
          PaneDetail({ symbol: $r('sys.symbol.person_crop_circle_fill'), value: this.event.teacher.trim() })
        }
        PaneDetail({ symbol: $r('sys.symbol.repeat_1'), value: this.progressText })
      } else if (this.event.examSource && this.event.teacher.trim()) {
        PaneDetail({ symbol: $r('sys.symbol.checkmark'), value: this.event.teacher.trim() })
      }
    }
    .width('100%')
    .padding(HitaDesign.inset)
    .backgroundColor($r('app.color.hita_surface'))
    .borderRadius(HitaDesign.cardRadius)
  }

  build() {
    Column() {
      Row() {
        Text(this.event.type === EasEventType.EXAM ? '考试详情' : '课程详情')
          .fontSize(HitaDesign.section)
          .fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface)
          .layoutWeight(1)
        Button({ type: ButtonType.Circle }) {
          SymbolGlyph($r('sys.symbol.ellipsis_circle'))
            .fontSize(HitaDesign.iconLg)
            .fontColor([HitaColors.primary])
        }
        .width(HitaDesign.minTouchTarget)
        .height(HitaDesign.minTouchTarget)
        .backgroundColor(Color.Transparent)
        .accessibilityText(this.event.type === EasEventType.EXAM ? '更多考试操作' : '更多课程操作')
        .onClick(() => this.onMore(this.event))
      }
      .width('100%')
      .height(HitaDesign.headerHeight)
      .padding({ left: HitaDesign.space2xs })
      if (this.creaseHeight > 0) {
        Scroll() {
          this.summary()
        }
        .width('100%')
        .height(Math.max(0, this.creaseTop - HitaDesign.headerHeight))
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        Blank().height(this.creaseHeight).flexGrow(0).flexShrink(0)
      }
      Scroll(this.scroller) {
        Column({ space: HitaDesign.spaceMd }) {
          if (this.creaseHeight === 0) {
            this.summary()
          }
          CourseSideLinks({
            event: this.event, revision: this.revision,
            onTasks: (subjectId: string, taskId: string) => this.onTasks(this.event, subjectId, taskId),
            onResources: () => this.onResources(this.event)
          })
        }
        .width('100%')
        .padding({ bottom: HitaDesign.inset })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}

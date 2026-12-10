import { NextClassView } from '../../feature/widget/NextClassModel';
import { WidgetBrand } from '../../feature/widget/WidgetBrand';
import { AgendaRow, AgendaView, WidgetTab } from '../../feature/widget/WidgetAgenda';
import { WidgetDayAgenda } from '../../feature/widget/WidgetDayAgenda';
import { WidgetWeek } from '../../feature/widget/WidgetWeek';
import { HitaDesign } from '../../common/theme/HitaDesign';

const MARQUEE_STEP: number = 2.5;
const COMPACT_COUNTDOWN_SIZE: number = 32;
const COMPACT_RING_DIAMETER: number = 48;
const SMALL_FORM: number = 2;
const WIDE_FORM: number = 3;
const LARGE_FORM: number = 4;
// Space below the visible 后下课 glyphs inside the compact caption's 14 vp line.
const COMPACT_CAPTION_BOTTOM_INSET: number = 2.5;

const CAPTION_GAP: number = 2;
const METADATA_GAP: number = 6;
const COMPACT_INFO_GAP: number = 3;

@Component
export struct StudyCardFace {
  @Prop highlight: boolean = false;
  @Prop course: NextClassView = new NextClassView();
  @Prop todaySchedule: WidgetWeek = new WidgetWeek();
  @Prop agenda: AgendaView = new AgendaView();
  @Prop courseOnly: boolean = false;
  @Prop dimension: number = SMALL_FORM;
  @Prop activeTab: WidgetTab = WidgetTab.COURSE;
  selectTab: (tab: WidgetTab) => void = (): void => {};
  openApp: (id?: string) => void = (): void => {};

  @Builder
  tab(label: string, page: WidgetTab) {
    Text(label)
      .fontSize(HitaDesign.dockLabel)
      .fontWeight(this.activeTab === page ? FontWeight.Bold : FontWeight.Medium)
      .fontColor(this.activeTab === page ? $r('app.color.widget_accent') : $r('app.color.widget_muted'))
      .backgroundColor(this.activeTab === page ? $r('app.color.widget_selected') : Color.Transparent)
      .borderRadius(HitaDesign.radiusSm)
      .textAlign(TextAlign.Center)
      .maxLines(1)
      .layoutWeight(1)
      .height('100%')
      .onClick((): void => {
        this.selectTab(page);
      })
  }

  @Builder
  tabHeader() {
    Row({ space: HitaDesign.space2xs }) {
      this.tab('课程', WidgetTab.COURSE)
      this.tab('考试', WidgetTab.EXAM)
      this.tab('待办', WidgetTab.TASK)
    }
    .width('100%')
    .height(24)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  cardHeader() {
    Row() {
      WidgetBrand({ showName: this.courseOnly || this.dimension !== SMALL_FORM })
      if (!this.courseOnly) {
        if (this.dimension !== SMALL_FORM) {
          Row() { this.tabHeader() }.layoutWeight(1).margin({ left: HitaDesign.spaceSm })
        } else {
          Row() {
            Row() { this.tabHeader() }.width('100%').constraintSize({ maxWidth: 112 })
          }.layoutWeight(1).margin({ left: HitaDesign.spaceXs }).justifyContent(FlexAlign.End)
        }
      }
    }
    .width('100%')
    .justifyContent(!this.courseOnly && this.dimension === SMALL_FORM ? FlexAlign.SpaceBetween : FlexAlign.Start)
  }

  @Builder
  countdownHero(compact: boolean) {
    Column({ space: CAPTION_GAP }) {
      Row({ space: HitaDesign.space2xs }) {
        if (compact && this.course.hours.length > 2) {
          Marquee({ src: this.course.countdown, start: true, step: MARQUEE_STEP })
            .fontSize(COMPACT_COUNTDOWN_SIZE)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.widget_ink'))
            .align(Alignment.Start)
            .layoutWeight(1)
            .height('100%')
            .accessibilityText(this.course.countdown)
        } else {
          Text() {
            if (this.course.hours) {
              Span(this.course.hours)
              Span('时').fontSize(compact ? HitaDesign.label : HitaDesign.caption)
            }
            if (this.course.minutes) {
              Span(this.course.minutes)
              Span('分').fontSize(compact ? HitaDesign.label : HitaDesign.caption)
            }
            if (!this.course.hasCourse) {
              Span(this.course.countdown)
            }
          }
            .fontSize(compact ? COMPACT_COUNTDOWN_SIZE : 40)
            .maxFontSize(compact ? COMPACT_COUNTDOWN_SIZE : 40)
            .minFontSize(HitaDesign.label)
            .maxLines(1)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.widget_ink'))
            .align(Alignment.Start)
            .layoutWeight(1)
            .height('100%')
            .accessibilityText(this.course.countdown)
        }
      }
      .width('100%').height(compact ? 36 : 48).alignItems(VerticalAlign.Center)
      Text(this.course.countdownUnit)
        .maxFontSize(HitaDesign.dockLabel)
        .minFontSize(9)
        .maxLines(1)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.widget_muted'))
        .align(Alignment.Start)
        .width('100%')
        .height(14)
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  progressRing(compact: boolean) {
    Stack({ alignContent: Alignment.Center }) {
      Progress({ value: this.course.progressPercent, total: 100, type: ProgressType.Ring })
        .width('100%').height('100%')
        .color($r('app.color.hita_widget_accent'))
        .backgroundColor($r('app.color.widget_ring_track'))
      Text(Math.floor(this.course.progressPercent).toString() + '%')
        .fontSize(HitaDesign.label)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.widget_ink'))
        .maxLines(1)
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .width(compact ? COMPACT_RING_DIAMETER : 52)
    .height(compact ? COMPACT_RING_DIAMETER : 52)
    .margin({ bottom: compact ? COMPACT_CAPTION_BOTTOM_INSET : 0 })
    .flexShrink(0)
  }

  // Builder string arguments are passed by value and never re-render, so the row reads the
  // course fields from state itself; otherwise place/teacher stay on the first course shown.
  @Builder
  metadataRow(icon: Resource, isTeacher: boolean, compact: boolean) {
    Row({ space: compact ? HitaDesign.space2xs : METADATA_GAP }) {
      SymbolGlyph(icon)
        .fontSize(compact ? 11 : 13)
        .fontColor([$r('app.color.widget_muted')])
        .width(compact ? 14 : 17)
        .height(compact ? 14 : 18)
      Marquee({ src: isTeacher ? this.course.teacher : this.course.place, start: true, step: MARQUEE_STEP })
        .fontSize(compact ? 10 : 12)
        .allowScale(true)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.widget_muted'))
        .align(Alignment.Start)
        .layoutWeight(1)
    }
    .width('100%')
    .height(compact ? 14 : 18)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  courseInfo(compact: boolean) {
    Column({ space: compact ? COMPACT_INFO_GAP : HitaDesign.space2xs }) {
      Row({ space: compact ? HitaDesign.space2xs : METADATA_GAP }) {
        SymbolGlyph($r('sys.symbol.calendar'))
          .fontSize(compact ? 12 : 14)
          .fontColor([$r('app.color.widget_muted')])
          .width(compact ? 14 : 17)
          .height(compact ? 18 : 20)
        Marquee({ src: this.course.title, start: true, step: MARQUEE_STEP })
          .fontSize(compact ? 14 : 16)
          .allowScale(true)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.widget_ink'))
          .align(Alignment.Start)
          .layoutWeight(1)
      }
      .width('100%')
      .height(compact ? 18 : 20)
      .alignItems(VerticalAlign.Center)
      if (this.course.hasCourse) {
        if (compact) {
          Row({ space: METADATA_GAP }) {
            Column() {
              this.metadataRow($r('sys.symbol.pin'), false, true)
            }
            .layoutWeight(1)
            Column() {
              this.metadataRow($r('sys.symbol.person_crop_circle_fill'), true, true)
            }
            .layoutWeight(1)
          }
          .width('100%')
          .alignItems(VerticalAlign.Center)
        } else {
          this.metadataRow($r('sys.symbol.pin'), false, false)
          this.metadataRow($r('sys.symbol.person_crop_circle_fill'), true, false)
        }
        Row({ space: compact ? HitaDesign.space2xs : METADATA_GAP }) {
          SymbolGlyph($r('sys.symbol.clock'))
            .fontSize(compact ? 11 : 13)
            .fontColor([$r('app.color.widget_muted')])
            .width(compact ? 14 : 17)
            .height(compact ? 14 : 16)
          Marquee({ src: this.course.timeLabel, start: true, step: MARQUEE_STEP })
            .fontSize(compact ? 10 : 11)
            .allowScale(true)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.widget_muted'))
            .align(Alignment.Start)
            .layoutWeight(1)
        }
        .width('100%')
        .height(compact ? 14 : 16)
        .alignItems(VerticalAlign.Center)
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  coursePage() {
    Column() {
      if (this.dimension === WIDE_FORM) {
        Row({ space: HitaDesign.spaceXs }) {
          Column() { this.countdownHero(false) }.layoutWeight(this.course.hours && this.course.minutes ? 1.65 : 1)
          if (this.course.isOngoing) {
            this.progressRing(false)
          }
          Column() { this.courseInfo(false) }.layoutWeight(1.2)
        }
        .width('100%')
      } else {
        Row({ space: HitaDesign.space2xs }) {
          Column() { this.countdownHero(true) }.layoutWeight(1)
          if (this.course.isOngoing) { this.progressRing(true) }
        }
        .width('100%')
        .alignItems(VerticalAlign.Bottom)
        this.courseInfo(true)
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(this.dimension === WIDE_FORM ? FlexAlign.Center : FlexAlign.SpaceAround)
    .onClick((): void => this.openApp())
  }

  @Builder
  todayPage() {
    if (this.todaySchedule.days.length) {
      if (this.dimension === LARGE_FORM) {
        Row() {
          Text('今日课表').fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.widget_ink'))
          Text(WidgetWeek.shortDate(this.todaySchedule.days[this.todaySchedule.today].date))
            .fontSize(HitaDesign.label).fontColor($r('app.color.widget_muted'))
        }
        .width('100%').justifyContent(FlexAlign.SpaceBetween)
        .padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs,
          left: HitaDesign.spaceXs, right: HitaDesign.spaceXs })
        .backgroundColor($r('app.color.widget_event_glass')).borderRadius(HitaDesign.radiusMd)
      }
      WidgetDayAgenda({ day: this.todaySchedule.days[this.todaySchedule.today],
        highlight: this.highlight, message: this.todaySchedule.stale ? '正在更新今日课表' : this.todaySchedule.message,
        emptyLabel: '今天没有课程或考试', compact: this.dimension !== LARGE_FORM,
        openItem: (id: string): void => this.openApp(id) })
    }
  }

  @Builder
  agendaList() {
    List({ space: HitaDesign.space2xs }) {
      ForEach(this.agenda.rows, (row: AgendaRow) => {
        ListItem() {
          Column({ space: HitaDesign.space2xs }) {
            Text(row.title)
              .fontSize(HitaDesign.caption)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.widget_ink'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text((this.activeTab === WidgetTab.EXAM ? row.status + ' · ' :
              row.status === '已逾期' ? '逾期 · ' : '') + row.when)
              .fontSize(HitaDesign.dockLabel)
              .fontColor(this.activeTab === WidgetTab.EXAM || row.status === '已逾期' ?
                $r('app.color.widget_exam') : $r('app.color.widget_task'))
              .maxLines(1)
            if (this.dimension !== SMALL_FORM) {
              Text(row.detail)
                .fontSize(HitaDesign.dockLabel)
                .fontColor($r('app.color.widget_muted'))
                .maxLines(1)
            }
          }
          .padding({ top: HitaDesign.space2xs, bottom: HitaDesign.space2xs, right: HitaDesign.spaceXs })
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .onClick((): void => this.openApp(row.id))
        }
      }, (row: AgendaRow): string => JSON.stringify(row))
    }
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Auto)
    .divider({ strokeWidth: HitaDesign.hairline, color: $r('app.color.widget_selected') })
  }

  @Builder
  agendaPage() {
    Row({ space: HitaDesign.spaceSm }) {
      if (this.agenda.rows.length === 0) {
        Column({ space: HitaDesign.space2xs }) {
          Text(this.agenda.message)
            .fontSize(HitaDesign.caption)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.widget_ink'))
          Text(this.agenda.hint)
            .fontSize(HitaDesign.dockLabel)
            .fontColor($r('app.color.widget_muted'))
        }
        .alignItems(HorizontalAlign.Start)
        .onClick((): void => this.openApp())
      } else {
        ForEach(this.agenda.rows.slice(0, this.dimension === SMALL_FORM ? 1 : 2), (row: AgendaRow) => {
          Column({ space: HitaDesign.space2xs }) {
            Text(row.status)
              .fontSize(HitaDesign.dockLabel)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.widget_exam'))
            Marquee({ src: row.title, start: true, step: MARQUEE_STEP })
              .fontSize(HitaDesign.body)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.widget_ink'))
              .width('100%')
              .align(Alignment.Start)
            Text(row.when)
              .maxFontSize(HitaDesign.label)
              .minFontSize(9)
              .maxLines(1)
              .width('100%')
              .height(HitaDesign.spaceMd)
              .fontColor($r('app.color.widget_muted'))
            Marquee({ src: row.detail, start: true, step: MARQUEE_STEP })
              .fontSize(HitaDesign.dockLabel)
              .fontColor($r('app.color.widget_muted'))
              .width('100%')
              .align(Alignment.Start)
          }
          .alignItems(HorizontalAlign.Start)
          .justifyContent(FlexAlign.Center)
          .height('100%')
          .layoutWeight(1)
          .onClick((): void => this.openApp(row.id))
        }, (row: AgendaRow): string => JSON.stringify(row))
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  build() {
    Column({ space: HitaDesign.space2xs }) {
      this.cardHeader()
      if (this.activeTab === WidgetTab.COURSE) {
        if (this.courseOnly) {
          this.coursePage()
        } else {
          this.todayPage()
        }
      } else if (this.agenda.rows.length > 0 && (this.activeTab === WidgetTab.TASK || this.dimension === LARGE_FORM)) {
        this.agendaList()
      } else {
        this.agendaPage()
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: HitaDesign.spaceSm, right: HitaDesign.spaceSm,
      top: HitaDesign.spaceXs, bottom: HitaDesign.spaceXs })
    .width('100%')
    .height('100%')
  }
}

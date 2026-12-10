import { WeekCardFace } from './WeekCardFace';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { WidgetWeek } from '../../feature/widget/WidgetWeek';

const storage = new LocalStorage();
const COMPACT_FORM: number = 3;

@Entry(storage)
@Component
struct WeekTimetableCard {
  @LocalStorageProp('formDimension') @Watch('changeDimension') dimension: number = 4;
  @LocalStorageProp('weekJson') @Watch('updateWeek') weekJson: string = '';
  @LocalStorageProp('hasTimetable') @Watch('updateWeek') hasTimetable: boolean = false;
  @LocalStorageProp('dataState') @Watch('updateWeek') dataState: string = 'loading';
  @LocalStorageProp('widgetHighlight') highlight: boolean = false;
  @LocalStorageProp('bgCompact') bgCompact: string = '';
  @LocalStorageProp('bgWide') bgWide: string = '';
  @LocalStorageProp('bgTall') bgTall: string = '';
  @State week: WidgetWeek = new WidgetWeek();
  @State selectedDay: number = 0;
  private lastDay: number = -1;
  private requestedWeek: number = -1;
  private ticker: TextTimerController = new TextTimerController();

  aboutToAppear(): void {
    this.updateWeek();
  }

  private updateWeek(): void {
    const now = Date.now();
    const day = WidgetWeek.dayOffset(now, 0);
    const week = WidgetWeek.view(this.weekJson, this.hasTimetable, this.dataState, now, this.dimension !== COMPACT_FORM);
    if (day !== this.lastDay) this.selectedDay = week.today;
    this.lastDay = day;
    this.week = week;
    const monday = WidgetWeek.monday(now);
    if (week.stale && this.requestedWeek !== monday) {
      this.requestedWeek = monday;
      postCardAction(this, { action: 'message', params: { refresh: 'week' } });
    }
  }

  private changeDimension(): void {
    this.lastDay = -1;
    this.updateWeek();
  }

  private openItem(id: string): void {
    postCardAction(this, { action: 'router', abilityName: 'EntryAbility', params: { hitaReminderEventId: id } });
  }

  private backgroundSource(): string {
    const name = this.dimension === COMPACT_FORM ? this.bgWide :
      (this.dimension === 7 && this.bgTall ? this.bgTall : this.bgCompact);
    return name ? 'memory://' + name : '';
  }

  build() {
    Stack() {
      if (this.backgroundSource()) {
        Column().width('100%').height('100%').backgroundColor($r('app.color.widget_image_scrim'))
          .hitTestBehavior(HitTestMode.None)
      }
      WeekCardFace({ highlight: this.highlight, dimension: this.dimension, week: this.week, selectedDay: this.selectedDay,
        hasBackground: !!this.backgroundSource(), selectDay: (index: number): void => { this.selectedDay = index; },
        openItem: (id: string): void => this.openItem(id) })
      TextTimer({ isCountDown: false, controller: this.ticker }).format('mm')
        .width(12).height(12).fontSize(HitaDesign.dockLabel).opacity(0.01).position({ x: 0, y: 0 })
        .accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
        .onAppear((): void => { this.ticker.start(); })
        .onTimer((): void => {
          const now = Date.now();
          if (now >= this.week.nextChange || this.lastDay !== WidgetWeek.dayOffset(now, 0)) this.updateWeek();
        })
    }
    .width('100%').height('100%')
    .backgroundColor($r('app.color.hita_surface'))
    .backgroundImage(this.backgroundSource()).backgroundImageSize(ImageSize.Cover).backgroundImagePosition(Alignment.Center)
    .borderRadius(HitaDesign.cardRadius).clip(true)
    .onAppear((): void => this.updateWeek())
  }
}

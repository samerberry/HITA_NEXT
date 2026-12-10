import { HitaDesign } from '../../common/theme/HitaDesign';
import { StudyCardFace } from './StudyCardFace';
import { NextClassModel, NextClassView } from '../../feature/widget/NextClassModel';
import { AgendaView, WidgetAgenda, WidgetTab } from '../../feature/widget/WidgetAgenda';
import { WidgetWeek } from '../../feature/widget/WidgetWeek';

const storage: LocalStorage = new LocalStorage();
@Entry(storage)
@Component
struct NextClassCard {
  @LocalStorageProp('scheduleJson') @Watch('refreshDisplay') scheduleJson: string = '[]';
  @LocalStorageProp('weekJson') @Watch('refreshDisplay') weekJson: string = '';
  @LocalStorageProp('examJson') @Watch('refreshDisplay') examJson: string = '';
  @LocalStorageProp('taskJson') @Watch('refreshDisplay') taskJson: string = '';
  @LocalStorageProp('hasTimetable') @Watch('refreshDisplay') hasTimetable: boolean = false;
  @LocalStorageProp('dataState') @Watch('refreshDisplay') dataState: string = 'loading';
  @LocalStorageProp('formDimension') dimension: number = 2;
  @LocalStorageProp('courseOnly') @Watch('refreshDisplay') courseOnly: boolean = false;
  // Images are baked at each card's aspect ratio; an empty name keeps the themed surface.
  @LocalStorageProp('widgetHighlight') highlight: boolean = false;
  @LocalStorageProp('bgCompact') bgCompact: string = '';
  @LocalStorageProp('bgWide') bgWide: string = '';
  @State course: NextClassView = new NextClassView();
  @State activeTab: WidgetTab = WidgetTab.COURSE;
  @State agenda: AgendaView = new AgendaView();
  @State todaySchedule: WidgetWeek = new WidgetWeek();
  // TextTimer never runs on its own: without start() onTimer is never dispatched.
  private ticker: TextTimerController = new TextTimerController();
  private requestedWeek: number = -1;

  aboutToAppear(): void {
    this.refreshDisplay();
  }

  private startTicker(): void {
    this.ticker.reset();
    this.ticker.start();
  }

  private onTick(elapsedTime: number): void {
    const nextChange = this.activeTab === WidgetTab.COURSE ? this.todaySchedule.nextChange : this.agenda.nextChange;
    if (this.courseOnly || Date.now() >= nextChange) this.refreshDisplay();
    // A count-up timer is not meant to run for days on a launcher; restart it periodically.
    if (elapsedTime >= 43200) this.startTicker();
  }

  private refreshDisplay(): void {
    const now = Date.now();
    if (this.activeTab !== WidgetTab.COURSE) {
      this.agenda = WidgetAgenda.view(this.activeTab, this.activeTab === WidgetTab.EXAM ? this.examJson : this.taskJson,
        this.dataState === 'loading', now);
      return;
    }
    if (!this.courseOnly) {
      this.refreshToday(now);
      return;
    }
    this.course = NextClassModel.view(this.scheduleJson, this.hasTimetable, this.dataState, now);
  }

  private refreshToday(now: number): void {
    // An existing card from before the update may still have only the countdown data.
    const needsWeek = !this.weekJson && this.hasTimetable && this.dataState === 'ready';
    this.todaySchedule = WidgetWeek.view(this.weekJson, this.hasTimetable, needsWeek ? 'loading' : this.dataState,
      now, true);
    const monday = WidgetWeek.monday(now);
    if ((needsWeek || this.todaySchedule.stale) && this.requestedWeek !== monday) {
      this.requestedWeek = monday;
      postCardAction(this, { action: 'message', params: { refresh: 'week' } });
    }
  }

  private backgroundSource(): string {
    const name: string = this.dimension === 3 ? this.bgWide : this.bgCompact;
    return name.length > 0 ? 'memory://' + name : '';
  }

  private openApp(id: string = ''): void {
    const params: Record<string, string> = {};
    if (id) params[this.activeTab === WidgetTab.TASK ? 'hitaLearningTaskId' : 'hitaReminderEventId'] = id;
    postCardAction(this, {
      action: 'router',
      abilityName: 'EntryAbility',
      params: params
    });
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.backgroundSource()) {
        Column()
          .width('100%').height('100%')
          .backgroundColor($r('app.color.widget_image_scrim'))
          .hitTestBehavior(HitTestMode.None)
      }
      StudyCardFace({ course: this.course, highlight: this.highlight, todaySchedule: this.todaySchedule, agenda: this.agenda,
        dimension: this.dimension, courseOnly: this.courseOnly, activeTab: this.activeTab,
        selectTab: (page: WidgetTab): void => {
          this.activeTab = page;
          this.refreshDisplay();
        },
        openApp: (id?: string): void => this.openApp(id) })
      // The second ticker for the progress ring. It must keep a real render area and
      // non-zero opacity, otherwise the form engine treats it as invisible and stops it.
      TextTimer({ isCountDown: false, controller: this.ticker })
        .format('ss')
        .fontSize(8)
        .fontColor('#01000001')
        .width(12)
        .height(12)
        .position({ x: 0, y: 0 })
        .hitTestBehavior(HitTestMode.None)
        .onAppear((): void => this.startTicker())
        .onTimer((_utc: number, elapsedTime: number): void => this.onTick(elapsedTime))
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.widget_background'))
    // The framing is already baked to this card's ratio: Cover only absorbs launcher rounding.
    .backgroundImage(this.backgroundSource())
    .backgroundImageSize(ImageSize.Cover)
    .backgroundImagePosition(Alignment.Center)
    // A single opaque surface and clip share the same outline. No inset backplate.
    .borderRadius(HitaDesign.cardRadius)
    .clip(true)
    .onAppear((): void => this.refreshDisplay())
  }
}

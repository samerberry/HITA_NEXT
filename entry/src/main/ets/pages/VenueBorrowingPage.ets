import { common } from '@kit.AbilityKit';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaListRow } from '../common/components/HitaListRow';
import { HitaColors } from '../common/theme/HitaColors';
import { HitaDesign } from '../common/theme/HitaDesign';
import { STATUS_BAR_INSET_FALLBACK, NAV_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasCampus } from '../feature/eas/EasSession';
import { EasSessionStore } from '../feature/eas/EasSessionStore';
import { EasTermItem } from '../feature/eas/model/EasModels';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { VenueCalendar, VenueRecord, VenueRoom, VenueSlot, venueDate, venueMessage } from '../feature/venue/VenueData';
import { VenueService, venuePortal } from '../feature/venue/VenueService';
import { VenueApplication } from '../feature/venue/VenueApplication';

const CAPACITIES: number[] = [0, 20, 30, 50, 80, 100, 150, 200];

@Entry
@Component
struct VenueBorrowingPage {
  @StorageProp('hita_status_bar_vp') top: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') bottom: number = NAV_BAR_INSET_FALLBACK;
  @State private campus: EasCampus = EasCampus.SHENZHEN;
  @State private terms: EasTermItem[] = [];
  @State private index: number = 0;
  @State private calendar: VenueCalendar = new VenueCalendar();
  @State private date: string = venueDate();
  @State private first: number = 0;
  @State private last: number = 1;
  @State private loading: boolean = true;
  @State private message: string = '';
  @State private tab: number = 0;
  @State private applying: boolean = false;
  @State private sending: boolean = false;
  @State private rooms: VenueRoom[] = [];
  @State private records: VenueRecord[] = [];
  @State private keyword: string = '';
  @State private building: string = '';
  @State private category: string = '';
  @State private seats: number = 0;
  @State private media: boolean = false;
  @State private partial: boolean = false;
  @State private count: number = 40;
  @State private notice: string = '';
  @State private slot: VenueSlot | undefined = undefined;
  private service?: VenueService;
  private base: string = '';
  private generation: number = 0;
  private scroller: Scroller = new Scroller();

  aboutToAppear(): void {
    void this.load();
  }

  aboutToDisappear(): void {
    this.generation++;
  }

  onBackPress(): boolean {
    if (!this.applying) return false;
    if (!this.sending) this.endApplication('');
    return true;
  }

  private back(): void {
    if (!this.onBackPress()) this.getUIContext().getRouter().back();
  }

  private open(url: string, title: string = '场地借用'): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/WebBrowserPage', params: { url: url, title: title } })
      .catch(() => this.getUIContext().getPromptAction().showToast({ message: '暂时无法打开校方网页' }));
  }

  private async load(): Promise<void> {
    const generation = ++this.generation;
    this.loading = true;
    this.message = '';
    this.slot = undefined;
    this.terms = [];
    this.service = undefined;
    try {
      const store = EasSessionStore.getInstance();
      await store.init(this.getUIContext().getHostContext() as common.Context);
      const session = await store.loadPreferred();
      if (generation !== this.generation) return;
      if (!session) {
        this.message = '请先登录教务系统';
        return;
      }
      this.campus = session.campus;
      if (this.campus !== EasCampus.SHENZHEN) return;
      this.base = session.webBaseUrl;
      if (session.demoMode) {
        this.message = '当前为本地演示，请登录深圳教务后查询';
        return;
      }
      this.service = new VenueService(session);
      const terms = await this.service.terms();
      if (generation !== this.generation) return;
      this.terms = terms;
      await this.changeTerm(Math.max(0, terms.findIndex(t => t.isCurrent)));
    } catch (error) {
      if (generation === this.generation) this.message = venueMessage(error);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async changeTerm(index: number): Promise<void> {
    const term = this.terms[index];
    if (!this.service || !term) return;
    const generation = ++this.generation;
    this.index = index;
    this.message = '';
    this.loading = true;
    this.calendar = new VenueCalendar();
    this.slot = undefined;
    this.notice = '';
    try {
      const calendar = await this.service.calendar(term);
      if (generation !== this.generation) return;
      this.calendar = calendar;
      this.first = 0;
      this.last = Math.min(calendar.periods.length - 1, 1);
      const today = venueDate();
      this.date = calendar.start && calendar.start > today ? calendar.start :
        calendar.end && calendar.end < today ? calendar.end : today;
      await this.refresh();
    } catch (error) {
      if (generation === this.generation) this.message = venueMessage(error);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async refresh(): Promise<void> {
    const service = this.service;
    const term = this.terms[this.index];
    if (!service || !term || this.applying) return;
    const generation = ++this.generation;
    this.loading = true;
    this.message = '';
    this.slot = undefined;
    this.rooms = [];
    this.records = [];
    this.count = 40;
    try {
      if (this.tab === 1) {
        const items = await service.records(term);
        if (generation === this.generation) this.records = items;
        return;
      }
      const periods = this.calendar.periods;
      if (!periods.length) {
        await this.changeTerm(this.index);
        return;
      }
      if (!this.calendar.includes(this.date)) {
        this.message = '所选日期不在该学期内，请调整日期';
        return;
      }
      const slot = new VenueSlot(term.yearCode, term.termCode, this.date, periods[this.first].section, periods[this.last].section);
      const result = await service.search(slot, () => generation === this.generation);
      if (generation !== this.generation) return;
      this.slot = slot;
      this.rooms = result.rooms;
      this.partial = result.hasMore;
      this.building = '';
      this.category = '';
    } catch (error) {
      if (generation === this.generation) this.message = venueMessage(error);
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private endApplication(notice: string): void {
    this.applying = false;
    this.sending = false;
    this.scroller.scrollEdge(Edge.Top);
    if (notice) {
      this.notice = notice;
      this.tab = 1;
      void this.refresh();
    }
  }

  private pick(labels: string[], current: number, change: (index: number) => void): void {
    if (labels.length < 2) return;
    this.getUIContext().showTextPickerDialog({
      range: labels, selected: Math.max(0, current), canLoop: false,
      onAccept: (result: TextPickerResult) => {
        if (typeof result.index === 'number' && result.index !== current) change(result.index);
      }
    });
  }

  private chooseDay(): void {
    this.getUIContext().showDatePickerDialog({
      selected: new Date(this.date + 'T12:00:00'),
      onDateAccept: (d: Date) => {
        this.date = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate())).toISOString().slice(0, 10);
        void this.refresh();
      }
    });
  }

  private beginApplication(): void {
    if (!this.slot || !this.calendar.open || this.loading || this.applying) return;
    const first = this.calendar.start > venueDate(1) ? this.calendar.start : venueDate(1);
    const last = this.calendar.end && this.calendar.end < venueDate(28) ? this.calendar.end : venueDate(28);
    if (first > last) {
      this.notice = '该学期暂无可申请日期，请切换学期';
      return;
    }
    if (this.date < first || this.date > last) {
      const generation = this.generation;
      this.getUIContext().showDatePickerDialog({
        start: new Date(first + 'T00:00:00'), end: new Date(last + 'T23:59:59'), selected: new Date(first + 'T12:00:00'),
        onDateAccept: async (day: Date) => {
          if (generation !== this.generation) return;
          this.date = new Date(Date.UTC(day.getFullYear(), day.getMonth(), day.getDate())).toISOString().slice(0, 10);
          await this.refresh();
          if (this.generation === generation + 1 && this.slot && this.date >= first && this.date <= last) {
            this.beginApplication();
          }
        }
      });
      return;
    }
    this.applying = true;
    this.scroller.scrollEdge(Edge.Top);
  }

  private choosePeriod(first: boolean): void {
    this.pick(this.calendar.periods.map(p => '第' + p.section + '节' + (p.start ? ' ' + p.start + '–' + p.end : '')),
      first ? this.first : this.last, (index: number) => {
        this.first = first ? index : Math.min(this.first, index);
        this.last = first ? Math.max(this.last, index) : index;
        void this.refresh();
      });
  }

  private chooseFilter(building: boolean): void {
    const options = [''].concat(Array.from(new Set<string>(
      this.rooms.map(r => building ? r.building : r.category).filter((s: string) => !!s))));
    this.pick(options.map(s => s || (building ? '全部楼栋' : '全部类型')), options.indexOf(building ? this.building : this.category),
      (i: number) => {
        this.count = 40;
        if (building) this.building = options[i];
        else this.category = options[i];
      });
  }

  private visible(): VenueRoom[] {
    return this.rooms.filter(room => room.matches(this.building, this.category, this.seats, this.media, this.keyword));
  }

  @Builder
  private selector(value: string, action: () => void) {
    Row({ space: HitaDesign.space2xs }) {
      Text(value).fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(HitaDesign.iconXs).fontColor([HitaColors.primary])
    }.height(HitaDesign.minTouchTarget).layoutWeight(1).justifyContent(FlexAlign.Center).onClick(action)
  }

  @Builder
  private controls() {
    CourseModeSegment({ labels: ['查询场地', '我的申请'], selectedIndex: this.tab, onSelect: (index: number) => {
      if (index === this.tab) return;
      this.tab = index;
      this.notice = '';
      void this.refresh();
    } })
    Column() {
      Row() {
        this.selector(this.terms[this.index].name, () => {
          this.pick(this.terms.map(t => t.name), this.index, (i: number) => { void this.changeTerm(i); });
        })
        if (!this.tab && this.calendar.periods.length) {
          this.selector(this.date, () => this.chooseDay())
        }
      }.width('100%')
      if (!this.tab && this.calendar.periods.length) {
        Divider().color(HitaColors.divider).strokeWidth(HitaDesign.hairline)
        Row() {
          this.selector('第' + this.calendar.periods[this.first].section + '节 ' + this.calendar.periods[this.first].start,
            () => this.choosePeriod(true))
          Text('至').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          this.selector('第' + this.calendar.periods[this.last].section + '节 ' + this.calendar.periods[this.last].end,
            () => this.choosePeriod(false))
        }.width('100%')
      }
    }.padding({ left: HitaDesign.spaceXs, right: HitaDesign.spaceXs }).width('100%')
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private roomResults() {
    if (this.calendar.open) {
      HitaButton({ label: '新建借用申请', onTap: () => this.beginApplication() })
    } else {
      Text('本学期暂未开放借用申请').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
    }
    if (this.rooms.length) {
      Column() {
        Search({ value: this.keyword, placeholder: '搜索楼栋、教室或类型' })
          .height(HitaDesign.minTouchTarget).fontColor(HitaColors.onSurface)
          .onChange((v: string) => { this.keyword = v; this.count = 40; })
          .onSubmit(() => this.getUIContext().getFocusController().clearFocus())
        Row() {
          this.selector(this.building || '楼栋', () => this.chooseFilter(true))
          this.selector(this.category || '类型', () => this.chooseFilter(false))
          this.selector(this.seats ? this.seats + ' 座起' : '座位', () => {
            this.pick(CAPACITIES.map(n => n ? '至少 ' + n + ' 座' : '不限座位'), CAPACITIES.indexOf(this.seats),
              (i: number) => { this.seats = CAPACITIES[i]; this.count = 40; });
          })
        }.width('100%')
        Row() {
          Text('共 ' + this.visible().length + ' 间' + (this.partial ? '（部分数据）' : ''))
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).layoutWeight(1)
          Text('仅多媒体').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
          Toggle({ type: ToggleType.Switch, isOn: this.media }).selectedColor(HitaColors.primaryFill)
            .onChange((v: boolean) => { this.media = v; this.count = 40; })
        }.height(HitaDesign.minTouchTarget).width('100%')
      }.padding(HitaDesign.gap).backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }
    if (!this.visible().length) {
      Text(this.rooms.length ? '没有符合筛选条件的场地' : '该时段暂无可借场地')
        .fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
    } else {
      Column() {
        ForEach(this.visible().slice(0, this.count), (room: VenueRoom, index: number) => {
          if (index) {
            Divider().color(HitaColors.divider).strokeWidth(HitaDesign.hairline)
          }
          Column({ space: HitaDesign.space2xs }) {
            Text(room.name).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
            if (room.details()) {
              Text(room.details()).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
            }
          }.width('100%').alignItems(HorizontalAlign.Start).padding({ top: HitaDesign.gap, bottom: HitaDesign.gap })
        }, (room: VenueRoom) => room.code + room.name + room.details())
      }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
      if (this.visible().length > this.count) {
        HitaButton({ label: '加载更多', variant: HitaButtonVariant.SECONDARY, onTap: () => { this.count += 40; } })
      }
    }
  }

  @Builder
  private applications() {
    if (!this.records.length) {
      Text('该学期暂无借用申请').fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
    }
    ForEach(this.records, (record: VenueRecord) => {
      Column({ space: HitaDesign.spaceXs }) {
        Text(record.status).fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
        Text(record.purpose || '场地借用').fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
        if (record.time) {
          Text(record.time).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
      }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
      .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
    }, (record: VenueRecord) => record.id + record.status + record.time)
  }

  @Builder
  private official() {
    Column() {
      if (this.campus === EasCampus.BENBU) {
        HitaListRow({ showIcon: false, title: '教室使用申请', subtitle: '本部本科生院办理指南',
          onTap: () => this.open('https://hituc.hit.edu.cn/17856/list.htm', '教室使用申请') })
        HitaListRow({ showIcon: false, title: '资源预约系统', subtitle: '会议室、讨论室等场地', divider: true,
          onTap: () => this.open(venuePortal(this.campus), '资源预约系统') })
      } else {
        HitaListRow({ showIcon: false, title: '威海场地预约', onTap: () => this.open(venuePortal(this.campus)) })
        HitaListRow({ showIcon: false, title: '威海教务系统', divider: true,
          onTap: () => this.open('http://jwts.hitwh.edu.cn/', '威海教务系统') })
      }
    }.width('100%').backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
        Row({ space: HitaDesign.gap }) {
          HeaderBackButton({ onBack: () => this.back() })
          Text(this.applying ? '新建申请' : '场地借用').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
          if (!this.applying && this.campus === EasCampus.SHENZHEN) {
            HeaderActionButton({ label: '校方网页', onTap: () => this.open(venuePortal(this.campus, this.base)) })
          }
        }.width('100%').height(HitaDesign.headerHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Scroll(this.scroller) {
        Column({ space: HitaDesign.gap }) {
          if (this.campus !== EasCampus.SHENZHEN) {
            this.official()
          } else if (this.applying && this.service && this.slot) {
            VenueApplication({ service: this.service, slot: this.slot, open: this.calendar.open,
              onSending: (v: boolean) => { this.sending = v; }, onFinish: (v: string) => this.endApplication(v) })
          } else {
            if (this.terms.length) {
              this.controls()
            }
            if (this.notice) {
              Text(this.notice).fontSize(HitaDesign.body).fontColor(HitaColors.primary)
            }
            if (this.loading) {
              LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl)
            } else if (this.message) {
              Text(this.message).fontSize(HitaDesign.body).fontColor(HitaColors.onSurfaceVariant)
              if (this.message.includes('登录')) {
                HitaButton({ label: '教务认证', onTap: () => {
                  this.getUIContext().getRouter().pushUrl({ url: 'pages/Home', params: { 'openSession': '1' } });
                } })
              }
              HitaButton({ label: '重新加载', variant: HitaButtonVariant.SECONDARY,
                onTap: () => { if (this.terms.length) void this.refresh(); else void this.load(); } })
            } else if (this.tab === 1) {
              this.applications()
            } else if (this.slot) {
              this.roomResults()
            }
          }
        }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.bottom + HitaDesign.spaceLg })
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Auto)
    }.width('100%').height('100%').padding({ top: this.top }).backgroundColor($r('app.color.hita_page'))
  }
}

import { common } from '@kit.AbilityKit';
import { PersonalReminderPicker } from '../timetable/ui/PersonalReminderPicker';
import { HitaButtonVariant } from '../../common/components/HitaButton';
import { HeaderActionButton } from '../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../common/components/HeaderBackButton';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HitaListRow, HitaRowAccessory } from '../../common/components/HitaListRow';
import { HitaTag, HitaTagTone } from '../../common/components/HitaTag';
import { HitaColors } from '../../common/theme/HitaColors';
import { FriendSheetButton } from './FriendSheetButton';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CompatibleLightModifier } from '../../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { NAV_BAR_INSET_FALLBACK } from '../../common/theme/StatusBarInset';
import { RdbHelper } from '../../common/db/RdbHelper';
import { EasEventItem, EasEventType, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { TimetableSelectionStore } from '../timetable/data/TimetableSelectionStore';
import { TimetableResolver } from '../timetable/data/TimetableResolver';
import { ClassroomTarget } from '../eas/classroom/ClassroomWindow';
import { EmptyClassroomPage } from '../../pages/EmptyClassroomPage';
import { FriendBook, FriendRecord } from './FriendBook';
import { FriendCodec, SharedTimetable } from './FriendCodec';
import { FriendSchedule, FriendSlot } from './FriendSchedule';
import { FriendShare } from './FriendShare';
import { FriendWeekGrid, friendDate, friendTime } from './FriendWeekGrid';

enum View {
  Compare, Tables, Share, Preview, Import, Confirm, Detail, Rename
}

const SURFACE: Resource = $r('app.color.hita_surface');
const PAGE: Resource = $r('app.color.hita_page');

@Component
export struct FriendTimetablePanel {
  @Prop @Watch('syncKnock') visible: boolean = false;
  @Prop defaultNickname: string = '同学';
  onClose: () => void = () => {};
  onBackReady: (handler: () => boolean) => void = () => {};
  @StorageProp('hita_nav_bar_vp') private bottomInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp('hita_app_foreground') @Watch('syncKnock') private foreground: boolean = false;
  @State private screen: View = View.Compare;
  @State private working: boolean = true;
  @State private loadError: boolean = false;
  @State private tableError: string = '';
  @State private tables: EasTimetable[] = [];
  @State private selected: EasTimetable | undefined = undefined;
  @State private friends: FriendRecord[] = [];
  @State private checked: string[] = [];
  @State private detail: FriendRecord | undefined = undefined;
  @State private slots: FriendSlot[] = [];
  @State private revision: number = 0;
  @State private range: FriendSlot[] = [];
  @State private endIndex: number = 0;
  @State private roomTarget: ClassroomTarget | undefined = undefined;
  @State private studyPlace: string = '';
  @State private studyReminderMinutes: number = -1;
  private roomCheckedAt: number = 0;
  @State private studyEvent: EasEventItem | undefined = undefined;
  @State private studySaving: boolean = false;
  private rangeRevision: number = -1;
  private personal: EasEventItem[] = [];
  @State private week: number = 1;
  @State private weeks: number = 1;
  @State private freeCount: number = 0;
  @State private participantCount: number = 0;
  @State private message: string = '';
  @State private alias: string = '';
  @State private candidate: FriendRecord | undefined = undefined;
  @State private nickname: string = '同学';
  @State private full: boolean = false;
  @State private token: string = '';
  private book: FriendBook | undefined = undefined;
  private own: SharedTimetable | undefined = undefined;
  private compareWeek: number = 1;
  private returnTo: View = View.Compare;
  private disposed: boolean = false;
  private sender: FriendShare = new FriendShare();
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.disposed = false;
    this.onBackReady((): boolean => this.handleBack());
    void this.load();
  }

  aboutToDisappear(): void {
    this.disposed = true;
    this.sender.disable();
  }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private toast(message: string): void {
    if (!this.disposed) this.getUIContext().getPromptAction().showToast({ message: message });
  }

  private syncKnock(): void {
    this.sender.disable();
    if (!this.visible || this.disposed || !this.foreground || this.screen !== View.Preview || !this.token) return;
    this.sender.enable(this.context(), this.token, () => this.toast('碰一碰发送失败，请点“分享”重试'));
  }

  private go(view: View): void {
    if (this.disposed) return;
    if (view !== View.Preview) {
      this.sender.disable();
      this.token = '';
    }
    if (view === View.Share && this.screen === View.Compare) {
      this.nickname = this.defaultNickname;
    }
    this.screen = view;
    if (view === View.Preview) this.syncKnock();
    this.scroll.scrollTo({ xOffset: 0, yOffset: 0 });
  }

  private handleBack(): boolean {
    if (this.studySaving) return true;
    if (this.roomTarget) {
      this.roomTarget = undefined;
      return true;
    }
    if (this.range.length) {
      if (this.studyEvent) this.changeWeek(this.week);
      else this.clearRange();
      return true;
    }
    if (this.working && this.screen !== View.Compare) return true;
    if (this.screen === View.Compare) return false;
    if (this.screen === View.Tables) this.go(this.returnTo);
    else if (this.screen === View.Preview) this.go(View.Share);
    else if (this.screen === View.Confirm) {
      this.candidate = undefined;
      this.go(View.Import);
    } else if ((this.screen === View.Import || this.screen === View.Rename) && this.detail) {
      this.message = '';
      this.go(View.Detail);
    } else this.home();
    return true;
  }

  private home(): void {
    this.message = '';
    this.alias = '';
    this.candidate = undefined;
    this.detail = undefined;
    this.full = false;
    this.changeWeek(this.compareWeek);
    this.go(View.Compare);
  }

  private async load(): Promise<void> {
    this.working = true;
    this.loadError = false;
    try {
      const ctx = this.context();
      const book = new FriendBook(ctx.filesDir);
      this.friends = await book.load();
      this.book = book;
      this.checked = this.friends.map((r: FriendRecord) => r.table.shareId);
      const db = RdbHelper.getInstance();
      await db.init(ctx);
      this.tables = await db.getTimetables(true);
      const active = await TimetableSelectionStore.loadForQuery(ctx);
      const display = this.tables.find((t: EasTimetable) => t.id === active) ||
        await TimetableResolver.getForDisplay(db, true) || this.tables[0];
      if (display) await this.selectTable(display);
      else this.tableError = '先添加自己的课表即可分享和对比，也可以直接导入好友课表。';
    } catch (_) {
      this.loadError = true;
    } finally {
      this.working = false;
    }
  }

  private async readEvents(table: EasTimetable): Promise<EasEventItem[]> {
    const db = RdbHelper.getInstance();
    const current = await db.getTimetableById(table.id, true);
    if (!current || current.startTime !== table.startTime || current.endTime !== table.endTime) {
      throw new Error('课表已变更，请重新打开好友课表');
    }
    return db.getEventsOfTimetable(table.id, true);
  }

  private async selectTable(table: EasTimetable): Promise<void> {
    this.working = true;
    this.selected = table;
    this.tableError = '';
    this.own = undefined;
    try {
      const events = await this.readEvents(table);
      this.personal = events.filter(event => event.type === EasEventType.OTHER);
      this.own = FriendSchedule.share(table, events, '我', true);
      this.compareWeek = FriendSchedule.weekOf(this.own, Date.now());
    } catch (error) {
      this.tableError = error instanceof Error && /[\u4e00-\u9fa5]/.test(error.message) ?
        error.message : '读取课表失败，请重新选择';
    } finally {
      this.working = false;
    }
    this.changeWeek(this.compareWeek);
    if (this.screen === View.Tables) this.go(this.returnTo);
  }

  private clearRange(): void {
    this.roomTarget = undefined;
    this.studyPlace = '';
    this.studyReminderMinutes = -1;
    this.roomCheckedAt = 0;
    this.studyEvent = undefined;
    this.rangeRevision = -1;
    this.range = [];
    this.endIndex = 0;
  }

  private chooseRange(from: number, revision: number): void {
    if (!this.visible || this.disposed || this.working || this.screen !== View.Compare ||
      this.range.length || !this.selected || this.detail || revision !== this.revision) return;
    const available = FriendSchedule.consecutive(this.slots, from);
    if (!available.length) return;
    this.rangeRevision = revision;
    this.endIndex = 0;
    this.range = available;
  }

  private queryRooms(): void {
    if (this.disposed || !this.visible || this.working || this.roomTarget || !this.selected ||
      this.screen !== View.Compare || this.detail || !this.range.length || this.revision !== this.rangeRevision) return;
    const from = this.range[0].from;
    const last = FriendSchedule.consecutive(this.slots, from)[this.endIndex];
    if (!last || last.to !== this.range[this.endIndex]?.to) return;
    this.roomTarget = new ClassroomTarget(from, last.to, this.selected.id);
  }

  private async arrangeStudy(): Promise<void> {
    const table = this.selected;
    const first = this.range[0];
    const last = this.range[this.endIndex];
    if (this.disposed || !this.visible || this.studySaving || !first || !last || !table ||
      this.revision !== this.rangeRevision || this.roomTarget || this.studyEvent) return;
    if (last.to <= Date.now()) { this.toast('请选择尚未结束的时段'); return; }
    if (this.studyReminderMinutes > 0 && first.from - this.studyReminderMinutes * 60000 <= Date.now()) {
      this.toast('请选择未来的提醒时间或关闭提醒'); return;
    }
    const event = new EasEventItem();
    event.type = EasEventType.OTHER;
    event.timetableId = table.id;
    event.name = '一起自习';
    event.place = this.studyPlace.trim();
    event.personalReminderMinutes = this.studyReminderMinutes;
    event.from = first.from;
    event.to = last.to;
    this.studySaving = true;
    try {
      const rows = await this.readEvents(table);
      if (this.disposed || !this.visible) return;
      this.personal = rows.filter(row => row.type === EasEventType.OTHER);
      const existing = rows.find(row => row.type === EasEventType.OTHER && row.name === event.name &&
        row.from === event.from && row.to === event.to && row.place === event.place);
      if (existing) { this.studyEvent = existing; this.toast('这场自习已在课表中'); return; }
      const conflict = rows.find(row => row.type !== EasEventType.TAG && row.from < event.to && row.to > event.from);
      if (conflict) { this.toast('与“' + conflict.name + '”时间重叠'); return; }
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '添加自习日程？',
        message: table.name + '\n' + friendDate(event.from, true) + ' ' + friendTime(event.from) + ' – ' +
          friendTime(event.to) + (event.place ? '\n' + event.place : '') + this.roomCheckText(),
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '添加', color: HitaColors.primary }]
      });
      if (choice.index !== 1 || this.disposed || !this.visible) return;
      await RdbHelper.getInstance().addPersonalEvent(event);
      if (!this.disposed) {
        this.personal.push(event);
        this.studyEvent = event;
      }
    } catch (error) {
      this.toast(error instanceof Error && /[\u4e00-\u9fa5]/.test(error.message) ?
        error.message : '未能添加自习，请稍后重试');
    } finally {
      this.studySaving = false;
    }
  }

  private roomCheckText(): string {
    return this.roomCheckedAt ? '\n空教室查询于 ' + friendDate(this.roomCheckedAt) + ' ' +
      friendTime(this.roomCheckedAt) + '，未预约' : '';
  }

  private async shareStudy(): Promise<void> {
    const event = this.studyEvent;
    if (!event || this.disposed || !this.visible || this.studySaving) return;
    const text = '一起自习 ' + friendDate(event.from, true) + ' ' + friendTime(event.from) + '–' +
      friendTime(event.to) + (event.place ? ' 地点：' + event.place : '') + this.roomCheckText();
    if (!await FriendShare.invite(this.context(), text)) this.toast('无法打开分享面板，请稍后重试');
  }

  private changeWeek(value: number): void {
    this.clearRange();
    const base = this.detail?.table || this.own;
    const others = this.detail ? [] : this.friends.filter((r: FriendRecord) =>
      this.checked.includes(r.table.shareId)).map((r: FriendRecord) => r.table);
    this.participantCount = 1 + others.length;
    this.weeks = base ? FriendSchedule.weekCount(base) : 1;
    this.week = Math.min(this.weeks, Math.max(1, value));
    if (!this.detail) this.compareWeek = this.week;
    this.slots = base && (this.detail || others.length) ?
      FriendSchedule.week(base, others, this.week, this.detail ? [] : this.personal) : [];
    this.freeCount = this.slots.filter((slot: FriendSlot) => slot.free).length;
    this.revision++;
  }

  private toggle(id: string): void {
    this.checked = this.checked.includes(id) ? this.checked.filter((s: string) => s !== id) : this.checked.concat(id);
    this.changeWeek(this.week);
  }

  private async createToken(): Promise<void> {
    if (this.working || !this.selected) return;
    this.working = true;
    try {
      const table = this.selected;
      const events = await this.readEvents(table);
      const snapshot = FriendSchedule.share(table, events, this.nickname, this.full);
      const encoded = await FriendCodec.encode(snapshot);
      if (this.disposed || this.screen !== View.Share) return;
      this.token = encoded;
      this.go(View.Preview);
    } catch (error) {
      this.toast(error instanceof Error && /[\u4e00-\u9fa5]/.test(error.message) ?
        error.message : '生成口令失败，请重试');
    } finally {
      this.working = false;
    }
  }

  private async send(): Promise<void> {
    if (!this.token || this.screen !== View.Preview) return;
    if (!await FriendShare.show(this.context(), this.token)) this.toast('无法打开分享面板，请稍后重试');
  }

  private async readToken(file: boolean): Promise<void> {
    if (this.working) return;
    this.working = true;
    try {
      const input = file ? await FriendShare.pickToken(this.context()) : this.message;
      if (!input || this.disposed) return;
      const token = FriendCodec.extract(input);
      const table = await FriendCodec.decode(token);
      if (this.disposed) return;
      if (this.friends.some((r: FriendRecord) => r.table.shareId === table.shareId &&
        r.table.shareId !== this.detail?.table.shareId)) {
        this.toast('已添加过这份口令，可从好友详情更新');
        return;
      }
      this.alias = this.detail?.table.nickname || table.nickname;
      this.candidate = new FriendRecord(table, token, Date.now());
      this.go(View.Confirm);
    } catch (error) {
      this.toast(error instanceof Error && /[\u4e00-\u9fa5]/.test(error.message) ?
        error.message : '读取失败，请检查课表口令');
    } finally {
      this.working = false;
    }
  }

  private async saveFriend(): Promise<void> {
    const item = this.screen === View.Rename ? this.detail : this.candidate;
    if (this.working || !item || !this.book) return;
    const oldId = this.detail?.table.shareId || '';
    const name = this.alias.trim();
    try {
      FriendBook.check(this.friends, item, name, oldId);
    } catch (error) {
      this.toast((error as Error).message);
      return;
    }
    this.working = true;
    try {
      // Decode a fresh copy so failed writes never change the current comparison.
      const table = await FriendCodec.decode(item.token);
      table.nickname = name;
      const record = new FriendRecord(table, item.token, item.imported);
      const next = this.friends.filter((r: FriendRecord) => r.table.shareId !== oldId);
      next.unshift(record);
      await this.book.save(next);
      this.friends = next;
      const selected = this.checked.filter((id: string) => id !== oldId);
      if (!oldId || this.checked.includes(oldId)) selected.unshift(table.shareId);
      this.checked = selected;
      this.home();
      this.toast(oldId ? '好友课表已更新' : '已添加好友课表');
    } catch (_) { this.toast('保存失败，请重新打开好友课表再试'); }
    finally { this.working = false; }
  }

  private async removeFriend(): Promise<void> {
    if (!this.detail || !this.book || this.working) return;
    const target = this.detail.table;
    try {
      const answer = await this.getUIContext().getPromptAction().showDialog({
        title: '移除好友课表', message: '从本机移除“' + target.nickname + '”的课表？',
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '移除', color: HitaColors.error }]
      });
      if (answer.index !== 1 || this.disposed || this.detail?.table.shareId !== target.shareId) return;
    } catch (_) { return; }
    this.working = true;
    try {
      const next = this.friends.filter((r: FriendRecord) => r.table.shareId !== target.shareId);
      await this.book.save(next);
      this.friends = next;
      this.checked = this.checked.filter((id: string) => id !== target.shareId);
      this.home();
    } catch (_) { this.toast('移除失败，请重新打开好友课表再试'); }
    finally { this.working = false; }
  }

  private heading(): string {
    switch (this.screen) {
      case View.Compare: return '好友课表';
      case View.Tables: return '选择我的课表';
      case View.Share: return '分享我的课表';
      case View.Preview: return '分享口令';
      case View.Import: return this.detail ? '更新好友课表' : '添加好友课表';
      case View.Confirm: return '确认导入';
      case View.Rename: return '修改备注';
      case View.Detail: return this.detail?.table.nickname || '课表详情';
    }
  }

  private static dates(start: number, end: number): string {
    return friendDate(start, true) + ' – ' + friendDate(end, true);
  }

  private static range(table: SharedTimetable): string {
    return FriendTimetablePanel.dates(table.startMillis, table.endMillis);
  }

  @Builder
  note(text: string) {
    Text(text).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      .width('100%').textAlign(TextAlign.Start)
  }

  @Builder
  section(title: string) {
    Text(title).fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
      .width('100%').margin({ top: HitaDesign.spaceXs })
  }

  @Builder
  ownRow() {
    Column() {
      HitaListRow({ title: this.selected?.name || '我的课表',
        subtitle: this.selected ? FriendTimetablePanel.dates(this.selected.startTime, this.selected.endTime) : '暂无本地课表',
        symbol: $r('sys.symbol.calendar'), value: this.tables.length > 1 ? '切换' : '',
        disabled: this.tables.length === 0 || (this.tables.length === 1 && !this.tableError) || this.working,
        onTap: () => {
          this.returnTo = this.screen;
          this.go(View.Tables);
        } })
    }.width('100%').backgroundColor(SURFACE).borderRadius(HitaDesign.cardRadius)
    if (this.tableError) {
      this.note(this.tableError)
    }
  }

  @Builder
  tablePicker() {
    this.note('只切换用于分享和对比的课表，首页仍显示原课表。')
    Column() {
      ForEach(this.tables, (table: EasTimetable, i: number) => {
        HitaListRow({ title: table.name, subtitle: FriendTimetablePanel.dates(table.startTime, table.endTime),
          symbol: $r('sys.symbol.calendar'), value: this.selected?.id === table.id ? '当前' : '',
          divider: i > 0, disabled: this.working, onTap: () => { void this.selectTable(table); } })
      }, (table: EasTimetable) => table.id)
    }.width('100%').backgroundColor(SURFACE).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  weekGrid() {
    FriendWeekGrid({ slots: this.slots, revision: this.revision, week: this.week, weeks: this.weeks, single: this.screen === View.Detail,
      onWeek: (value: number) => this.changeWeek(value), onDay: (ms: number) => this.showDay(ms),
      onFree: (from: number, revision: number) => this.chooseRange(from, revision) })
  }

  @Builder
  compareView() {
    this.ownRow()
    if (this.friends.length === 0) {
      Column({ space: HitaDesign.spaceSm }) {
        Row({ space: HitaDesign.spaceSm }) {
          SymbolGlyph($r('sys.symbol.person_2_fill')).fontSize(HitaDesign.iconLg).fontColor([HitaColors.primary])
          Text('一起找空课').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
        }.width('100%')
        FriendSheetButton({ label: '添加好友课表', onTap: () => this.go(View.Import) })
        if (this.selected && !this.tableError) {
          FriendSheetButton({ label: '分享我的课表', variant: HitaButtonVariant.SECONDARY,
            onTap: () => this.go(View.Share) })
        }
      }.width('100%').padding(HitaDesign.spaceMd).backgroundColor(SURFACE).borderRadius(HitaDesign.cardRadius)
    } else {
      Row() {
        Text('共同空闲').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1)
        if (this.slots.length) {
          HitaTag({ text: this.participantCount + ' 人 · 共 ' + this.freeCount + ' 节空闲', tone: HitaTagTone.SUCCESS })
        }
      }.width('100%').margin({ top: HitaDesign.spaceXs })
      ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceXs }) {
          Scroll() {
            Row({ space: HitaDesign.spaceXs }) {
              ForEach(this.friends, (record: FriendRecord) => {
                FriendSheetButton({ label: record.table.nickname, fitContent: true, buttonHeight: HitaDesign.controlHeight,
                  variant: this.checked.includes(record.table.shareId) ? HitaButtonVariant.PRIMARY : HitaButtonVariant.NEUTRAL,
                  onTap: () => this.toggle(record.table.shareId) })
                  .accessibilityText(record.table.nickname + (this.checked.includes(record.table.shareId) ? '，已选' : '，未选'))
              }, (record: FriendRecord) => record.table.shareId + '/' + record.table.nickname)
            }
          }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).layoutWeight(1).align(Alignment.Start)
          FriendSheetButton({ label: '添加好友', fitContent: true, buttonHeight: HitaDesign.controlHeight,
            variant: HitaButtonVariant.SECONDARY, onTap: () => this.go(View.Import) })
        }.width('100%')
      }
      if (this.slots.length) {
        this.weekGrid()
      }
      this.section('好友列表')
      Column() {
        ForEach(this.friends, (record: FriendRecord, i: number) => {
          HitaListRow({ title: record.table.nickname, symbol: $r('sys.symbol.person_crop_circle_fill'),
            subtitle: FriendTimetablePanel.range(record.table), divider: i > 0,
            value: record.table.mode === 'full' ? '完整课表' : '仅忙闲',
            onTap: () => {
              this.detail = record;
              this.changeWeek(FriendSchedule.weekOf(record.table, Date.now()));
              this.go(View.Detail);
            } })
        }, (record: FriendRecord) => record.table.shareId + '/' + record.table.nickname)
      }.width('100%').backgroundColor(SURFACE).borderRadius(HitaDesign.cardRadius)
    }
  }

  @Builder
  shareOptions() {
    this.ownRow()
    this.section('本次分享昵称')
    TextInput({ text: this.nickname, placeholder: '填写分享昵称' })
      .cancelButton({ style: this.nickname.length > 0 ? CancelButtonStyle.CONSTANT : CancelButtonStyle.INVISIBLE })
      .fontSize(HitaDesign.body).maxLength(40).backgroundColor(SURFACE).fontColor(HitaColors.onSurface)
      .borderRadius(HitaDesign.fieldRadius).onChange((value: string) => { this.nickname = value; })
    this.section('分享范围')
    Column() {
      HitaListRow({ title: '完整课表', subtitle: this.full ? '包含课程和考试名称、时间、地点' : '仅分享忙闲时间',
        symbol: $r('sys.symbol.doc_plaintext'), accessory: HitaRowAccessory.SWITCH, checked: this.full,
        onToggle: (value: boolean) => { this.full = value; } })
    }.width('100%').backgroundColor(SURFACE).borderRadius(HitaDesign.cardRadius)
    FriendSheetButton({ label: this.working ? '正在生成…' : '生成课表口令',
      disabled: this.working || !this.nickname.trim() || !!this.tableError || !this.selected,
      onTap: () => { void this.createToken(); } }).margin({ top: HitaDesign.spaceSm })
  }

  @Builder
  sharePreview() {
    Column({ space: HitaDesign.spaceSm }) {
      Row({ space: HitaDesign.spaceSm }) {
        Text(this.nickname.trim()).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        HitaTag({ text: this.full ? '完整课表' : '仅忙闲', tone: this.full ? HitaTagTone.EXAM : HitaTagTone.BRAND })
      }.width('100%')
      if (this.selected) {
        Text(FriendTimetablePanel.dates(this.selected.startTime, this.selected.endTime))
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      Text(this.full ? '含课程和考试名称、时间及地点' : '对方只能看到忙闲，无法查看课程名称和地点')
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).textAlign(TextAlign.Center)
      Text(this.token.substring(0, 20) + '…' + this.token.slice(-6))
        .fontFamily('monospace').fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
        .maxLines(1).padding(HitaDesign.spaceSm).backgroundColor(PAGE).borderRadius(HitaDesign.radiusMd)
    }.width('100%').backgroundColor(SURFACE).padding(HitaDesign.spaceLg).borderRadius(HitaDesign.heroRadius)
    FriendSheetButton({ label: '分享', onTap: () => { void this.send(); } })
  }

  @Builder
  importView() {
    this.section('粘贴课表口令')
    TextArea({ text: this.message, placeholder: '粘贴含 HITA1: 的好友消息' })
      .backgroundColor(SURFACE).fontColor(HitaColors.onSurface).fontSize(HitaDesign.body)
      .borderRadius(HitaDesign.cardRadius).height(152).maxLength(131072).padding(HitaDesign.inset)
      .onChange((value: string) => { this.message = value; })
    FriendSheetButton({ label: this.working ? '正在读取…' : '预览课表', disabled: this.working || !this.message.trim(),
      onTap: () => { void this.readToken(false); } })
    FriendSheetButton({ label: '从文本文件导入', variant: HitaButtonVariant.SECONDARY, disabled: this.working,
      onTap: () => { void this.readToken(true); } })
    if (!this.detail) {
      this.note('支持 HITA NEXT 和安卓版 HITA 的 HITA1 口令。')
    }
  }

  @Builder
  aliasForm() {
    if (this.candidate) {
      Column({ space: HitaDesign.spaceXs }) {
        Text(this.candidate.table.nickname).fontSize(HitaDesign.section).fontColor(HitaColors.onSurface)
          .fontWeight(FontWeight.Medium).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        this.note(FriendTimetablePanel.range(this.candidate.table))
        HitaTag({ text: (this.candidate.table.mode === 'full' ? '完整课表' : '仅忙闲') +
          ' · ' + this.candidate.table.occurrences.length + ' 个时段' })
      }.alignItems(HorizontalAlign.Start).width('100%').padding(HitaDesign.inset)
      .backgroundColor(SURFACE).borderRadius(HitaDesign.cardRadius)
    }
    this.section('好友备注')
    TextInput({ text: this.alias, placeholder: '输入方便辨认的名称' })
      .fontSize(HitaDesign.body).maxLength(40).backgroundColor(SURFACE).fontColor(HitaColors.onSurface)
      .borderRadius(HitaDesign.fieldRadius).onChange((value: string) => { this.alias = value; })
    FriendSheetButton({ label: this.screen === View.Rename ? '保存备注' : this.detail ? '确认替换' : '添加到好友列表',
      disabled: this.working || !this.alias.trim(), onTap: () => { void this.saveFriend(); } })
  }

  private showDay(ms: number): void {
    if (!this.detail) return;
    const table = this.detail.table;
    const date = friendDate(ms, true);
    const lines: string[] = [];
    for (const event of table.occurrences) {
      if (friendDate(event.startMillis, true) !== date && friendDate(event.endMillis - 1, true) !== date) continue;
      const from = event.startMillis;
      const to = event.endMillis;
      const label = table.mode === 'full' ? table.courses[event.courseIndex] + (event.place ? ' · ' + event.place : '') : '忙碌';
      lines.push((friendDate(from, true) !== date ? '前一天 ' : '') + friendTime(from) + '–' +
        (friendDate(to, true) !== date ? '次日 ' : '') + friendTime(to) + '  ' + label);
      if (lines.length === 48) {
        lines.push('仅显示前 48 条安排');
        break;
      }
    }
    this.getUIContext().showAlertDialog({ title: date, message: lines.join('\n\n') || '当天课表没有安排',
      confirm: { value: '知道了', action: () => {} } });
  }

  @Builder
  detailView() {
    if (this.detail) {
      ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row() {
          HitaTag({ text: this.detail.table.mode === 'full' ? '完整课表' : '仅忙闲' })
          Text('更新于 ' + friendDate(this.detail.imported, true)).fontSize(HitaDesign.caption)
            .fontColor(HitaColors.onSurfaceVariant).margin({ left: HitaDesign.spaceXs }).layoutWeight(1)
          FriendSheetButton({ label: '改备注', variant: HitaButtonVariant.SECONDARY, fitContent: true,
            buttonHeight: HitaDesign.compactControlHeight, onTap: () => {
              this.alias = this.detail?.table.nickname || '';
              this.go(View.Rename);
            } })
        }.width('100%')
      }
      this.note(FriendTimetablePanel.range(this.detail.table))
      this.weekGrid()
      FriendSheetButton({ label: '用新口令更新', onTap: () => this.go(View.Import) })
      FriendSheetButton({ label: '移除好友课表', variant: HitaButtonVariant.DANGER, disabled: this.working,
        onTap: () => { void this.removeFriend(); } })
    }
  }

  @Builder
  rangePicker() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => { this.handleBack(); } })
          Text('共同空闲').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1)
        }.width('100%').height(HitaDesign.headerHeight)
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Scroll() {
        Column({ space: HitaDesign.spaceMd }) {
          Column({ space: HitaDesign.spaceXs }) {
            Row() {
              Text(friendDate(this.range[0].from, true) + '  周' + '一二三四五六日'.charAt(this.range[0].day - 1))
                .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).layoutWeight(1)
              HitaTag({ text: this.participantCount + ' 人空闲', tone: HitaTagTone.SUCCESS })
            }.width('100%')
            Text(friendTime(this.range[0].from) + ' – ' + friendTime(this.range[this.endIndex].to))
              .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
            Text('第 ' + this.range[0].period + (this.endIndex ? '–' + this.range[this.endIndex].period : '') + ' 节')
              .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
          .backgroundColor(SURFACE).borderRadius(HitaDesign.cardRadius)
          if (this.range.length > 1 && !this.studyEvent) {
            Column({ space: HitaDesign.spaceXs }) {
              this.section('结束节次')
              ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
                Scroll() {
                  Row({ space: HitaDesign.spaceXs }) {
                    ForEach(this.range, (slot: FriendSlot, index: number) => {
                      FriendSheetButton({ label: '第 ' + slot.period + ' 节', fitContent: true,
                        buttonHeight: HitaDesign.controlHeight, variant: index === this.endIndex ?
                          HitaButtonVariant.PRIMARY : HitaButtonVariant.NEUTRAL,
                        disabled: this.studySaving, onTap: () => {
                          if (this.endIndex !== index) { this.studyPlace = ''; this.roomCheckedAt = 0; }
                          this.endIndex = index;
                        } })
                        .accessibilityText('至第' + slot.period + '节' + (index === this.endIndex ? '，已选' : ''))
                    }, (slot: FriendSlot) => slot.from.toString())
                  }
                }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%').align(Alignment.Start)
              }
            }.width('100%')
          }
          if (this.studyEvent) {
            this.note('已加入“' + (this.selected?.name ?? '课表') + '”' +
              (this.studyEvent.place ? ' · ' + this.studyEvent.place : ''))
            FriendSheetButton({ label: '分享自习邀请', onTap: () => { void this.shareStudy(); } })
          } else {
            Row({ space: HitaDesign.spaceXs }) {
              TextInput({ text: this.studyPlace, placeholder: '自习地点（选填）' }).maxLength(80)
                .fontSize(HitaDesign.body).fontColor(HitaColors.onSurface).backgroundColor(SURFACE)
                .borderRadius(HitaDesign.fieldRadius).height(HitaDesign.buttonHeight).layoutWeight(1)
                .enabled(!this.studySaving).onChange(value => {
                  if (value !== this.studyPlace) this.roomCheckedAt = 0;
                  this.studyPlace = value;
                })
              FriendSheetButton({ label: '查询空教室', variant: HitaButtonVariant.SECONDARY, fitContent: true,
                disabled: this.studySaving, onTap: () => this.queryRooms() })
            }.width('100%')
            PersonalReminderPicker({ minutes: this.studyReminderMinutes,
              onChange: (value: number) => { this.studyReminderMinutes = value; } })
            FriendSheetButton({ label: '发起自习', disabled: this.studySaving,
              onTap: () => { void this.arrangeStudy(); } })
          }
        }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.spaceXs,
          bottom: this.bottomInset + HitaDesign.spaceLg })
      }.align(Alignment.Top).layoutWeight(1).width('100%').scrollBar(BarState.Off)
    }.width('100%').height('100%')
    .visibility(this.roomTarget ? Visibility.Hidden : Visibility.Visible)
  }

  @Builder
  panelContent() {
    Column() {
      ImmersiveHeader({ barHeight: HitaDesign.headerHeight, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceSm }) {
          HeaderBackButton({ onBack: () => {
            if (!this.handleBack()) this.onClose();
          } })
          Text(this.heading()).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.screen === View.Compare && this.friends.length > 0 && this.selected) {
            HeaderActionButton({ label: '分享', disabled: this.working, materialEnabled: CompatibleSheetMaterial.isEnabled(),
              onTap: () => this.go(View.Share) })
          }
        }.width('100%').height(HitaDesign.headerHeight)
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Scroll(this.scroll) {
        Column({ space: HitaDesign.gap }) {
          if (this.loadError) {
            this.note('读取课表失败，已保留本机数据。请稍后重试。')
            FriendSheetButton({ label: '重新读取', onTap: () => { void this.load(); } })
          } else if (this.working && this.screen === View.Compare) {
            LoadingProgress().width(HitaDesign.controlHeight).height(HitaDesign.controlHeight)
          } else if (this.screen === View.Compare) {
            this.compareView()
          } else if (this.screen === View.Tables) {
            this.tablePicker()
          } else if (this.screen === View.Share) {
            this.shareOptions()
          } else if (this.screen === View.Preview) {
            this.sharePreview()
          } else if (this.screen === View.Import) {
            this.importView()
          } else if (this.screen === View.Confirm || this.screen === View.Rename) {
            this.aliasForm()
          } else {
            this.detailView()
          }
        }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.spaceXs,
          bottom: this.bottomInset + HitaDesign.spaceLg })
      }.align(Alignment.Top).layoutWeight(1).width('100%').scrollBar(BarState.Off)
    }.width('100%').height('100%')
    .visibility(this.range.length ? Visibility.Hidden : Visibility.Visible)
  }

  build() {
    // 保留比较页与节次选择器，返回时沿用原有滚动位置、参与人和周次。
    Stack() {
      this.panelContent()
      if (this.range.length) {
        this.rangePicker()
      }
      if (this.roomTarget) {
        EmptyClassroomPage({ presentedAsSheet: true, target: this.roomTarget,
          onChooseRoom: (place: string, checkedAt: number) => {
            if (!this.roomTarget || this.rangeRevision !== this.revision || this.disposed) return;
            this.studyPlace = place;
            this.roomCheckedAt = checkedAt;
            this.roomTarget = undefined;
          },
          onClose: () => { this.roomTarget = undefined; } })
      }
    }.width('100%').height('100%').backgroundColor(CompatibleSheetMaterial.bodyColor(PAGE))
    .attributeModifier(new CompatibleLightModifier(HitaDesign.radiusXl, CompatibleSheetMaterial.isEnabled(), true))
  }
}

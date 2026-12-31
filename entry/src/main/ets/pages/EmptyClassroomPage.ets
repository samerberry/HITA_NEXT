import { HitaDesign } from '../common/theme/HitaDesign';
import { SheetContent } from '../common/components/SheetContent';
import { common } from '@kit.AbilityKit';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HitaButton } from '../common/components/HitaButton';
import { HitaTag, HitaTagTone } from '../common/components/HitaTag';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { CompatibleMaterialModifier } from '../common/theme/CompatibleMaterialModifier';
import { CompatibleLightModifier } from '../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../common/theme/CompatibleSheetMaterial';
import { STATUS_BAR_INSET_FALLBACK, NAV_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { RdbHelper } from '../common/db/RdbHelper';
import { DAY_MILLIS, WEEK_MILLIS, EasTimePeriodInDay, EasTimetable } from '../common/model/timetable/TimetableModels';
import { EasTimeTools } from '../common/util/EasTimeTools';
import { EasApiClient } from '../feature/eas/EasApiClient';
import { EasCampus, EasSession } from '../feature/eas/EasSession';
import { EasSessionStore } from '../feature/eas/EasSessionStore';
import { EasDataProvider } from '../feature/eas/EasDataProvider';
import { EasTimetableImporter } from '../feature/eas/EasTimetableImporter';
import { EasTermItem } from '../feature/eas/model/EasModels';
import { EasUserMessages } from '../feature/eas/EasUserMessages';
import { DemoAccount } from '../feature/eas/demo/DemoAccount';
import { ClassroomAvailability, ClassroomBuilding, ClassroomQueryError, ClassroomRoom } from '../feature/eas/classroom/EmptyClassroomData';
import { ClassroomOpening, ClassroomTarget, ClassroomWindow } from '../feature/eas/classroom/ClassroomWindow';
import { ClassroomBuildingPreference } from '../feature/eas/classroom/ClassroomBuildingPreference';
import { EmptyClassroomService } from '../feature/eas/classroom/EmptyClassroomService';
import { isBenbuGraduate } from '../feature/eas/data/BenbuGraduateData';
import { EasCampusUrls } from '../feature/eas/webLogin/EasWebLoginConfig';
import { isWeihaiGraduate } from '../feature/eas/data/WeihaiGraduateTimetable';
import { ClassroomScheduleRow, EmptyClassroomDisplay } from '../feature/eas/classroom/EmptyClassroomDisplay';
import { ClassroomSnapshot, EmptyClassroomCache } from '../feature/eas/classroom/EmptyClassroomCache';

const DAYS: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
const TEXT: ResourceColor = $r('app.color.hita_text');
const SECONDARY: ResourceColor = $r('app.color.hita_text_secondary');
const PRIMARY: ResourceColor = $r('app.color.hita_primary');
const MINUTE: number = 60000;

class DurationOption {
  title: string;
  minutes: number;
  periods: number;

  constructor(title: string, minutes: number = 0, periods: number = 0) {
    this.title = title;
    this.minutes = minutes;
    this.periods = periods;
  }
}

const DURATIONS: DurationOption[] = [
  new DurationOption('全部教室'), new DurationOption('仅看空闲'),
  new DurationOption('至少30分钟', 30), new DurationOption('至少1小时', 60),
  new DurationOption('至少90分钟', 90), new DurationOption('至少2小时', 120),
  new DurationOption('连续2整节', 0, 2), new DurationOption('连续3整节', 0, 3),
  new DurationOption('连续4整节', 0, 4)
];

class ClassroomStudy {
  type: string = 'OTHER';
  timetableId: string = '';
  studyCode: string = '';
  studyPlace: string = '';
  studyFrom: number = 0;
  studyTo: number = 0;
}

@Entry
@Component
export struct EmptyClassroomPage {
  // Both inputs stay fixed for the life of this query. Each selection mounts a new instance.
  presentedAsSheet: boolean = false;
  target: ClassroomTarget | undefined = undefined;
  onChooseRoom?: (place: string, checkedAt: number) => void;
  private checkedAt: number = 0;
  private chosenRoom: string = '';
  private pendingStudy: ClassroomStudy | undefined = undefined;
  private weekTable: EasTimetable | undefined = undefined;
  private weeklyRooms: ClassroomRoom[] = [];
  private openings: Map<string, ClassroomOpening> = new Map<string, ClassroomOpening>();
  private clockTimer: number = -1;
  @State private browseDay: number = EasTimeTools.currentDOW();
  @State private browsePeriod: number = 1;
  @State private durationIndex: number = 0;
  @State private browseFrom: number = 0;
  @State private detailOpening: ClassroomOpening = new ClassroomOpening();
  onClose: () => void = () => {};
  @State private slot: ClassroomWindow | undefined = undefined;
  @State private manualWeek: boolean = false;
  @State private emptyMessage: string = '';
  @State private campusLabel: string = '';
  @State terms: EasTermItem[] = [];
  @State buildings: ClassroomBuilding[] = [];
  @State termIndex: number = 0;
  @State buildingIndex: number = 0;
  @State selectedWeek: number = 1;
  @State rooms: ClassroomRoom[] = [];
  @State resultVersion: number = 0;
  @State schedule: EasTimePeriodInDay[] = [];
  @State loading: boolean = true;
  @State querying: boolean = false;
  @State queried: boolean = false;
  @State loginNeeded: boolean = false;
  @State localTestData: boolean = false;
  @State useSchoolRoomPage: boolean = false;
  @State error: string = '';
  @State cachedAt: number = 0;
  @State sheetVisible: boolean = false;
  @State detailRoom: ClassroomRoom = new ClassroomRoom();
  @State detailDay: number = EasTimeTools.currentDOW();
  @State detailRows: ClassroomScheduleRow[] = [];
  @StorageProp('hita_status_bar_vp') statusBarInset: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  private session: EasSession | undefined = undefined;
  private cache: EmptyClassroomCache = new EmptyClassroomCache();
  private generation: number = 0;
  private returningFromLogin: boolean = false;
  private sheetLoadStarted: boolean = false;

  async aboutToAppear(): Promise<void> {
    if (this.presentedAsSheet && !this.sheetLoadStarted) await this.onPageShow();
  }

  async onPageShow(): Promise<void> {
    if (this.presentedAsSheet) {
      if (this.sheetLoadStarted) return;
      this.sheetLoadStarted = true;
    }
    await this.loadOptions(this.returningFromLogin);
    this.returningFromLogin = false;
  }

  onPageHide(): void {
    this.generation++;
    this.stopClock();
    this.pendingStudy = undefined;
    this.sheetLoadStarted = false;
    this.sheetVisible = false;
  }

  aboutToDisappear(): void {
    this.onPageHide();
  }

  private clearResults(): void {
    this.generation++;
    this.weeklyRooms = [];
    this.openings.clear();
    this.pendingStudy = undefined;
    this.rooms = [];
    this.emptyMessage = '';
    this.queried = false;
    this.querying = false;
    this.cachedAt = 0;
    this.sheetVisible = false;
    this.error = '';
  }

  private showFailure(error: Object): void {
    if (error instanceof ClassroomQueryError) {
      this.error = error.message;
      this.loginNeeded = error.kind === 'AUTH';
    } else {
      const message: string = error instanceof Error ? error.message : String(error);
      this.error = EasUserMessages.fromError(message, '无法加载教务数据，请稍后重试');
      this.loginNeeded = /登录|会话/.test(this.error);
    }
  }

  private async loadOptions(preserveSelection: boolean = false): Promise<void> {
    const previousSession: EasSession | undefined = this.session;
    const previousTerm: string = this.terms[this.termIndex]?.getCode() || '';
    const previousBuilding: string = this.buildings[this.buildingIndex]?.key() || '';
    const previousWeek: number = this.selectedWeek;
    const previousDay = this.browseDay;
    const previousPeriod = this.browsePeriod;
    this.clearResults();
    const generation: number = this.generation;
    this.loading = true;
    this.loginNeeded = false;
    this.terms = [];
    this.buildings = [];
    this.schedule = [];
    this.weekTable = undefined;
    this.session = undefined;
    this.slot = undefined;
    this.manualWeek = false;
    this.campusLabel = '';
    if (this.target) this.selectedWeek = 0;
    this.localTestData = false;
    this.useSchoolRoomPage = false;
    try {
      const context: common.Context = this.getUIContext().getHostContext() as common.Context;
      const store: EasSessionStore = EasSessionStore.getInstance();
      await store.init(context);
      const session: EasSession | undefined = await store.loadPreferred();
      if (generation !== this.generation) { return; }
      if (session === undefined) { throw new ClassroomQueryError('AUTH', '请先登录教务系统'); }
      this.useSchoolRoomPage = isBenbuGraduate(session) && !DemoAccount.isSession(session);
      if (this.useSchoolRoomPage) return;
      EmptyClassroomService.assertSession(session);
      this.session = session;
      this.campusLabel = session.campus === EasCampus.SHENZHEN ? '深圳' :
        session.campus === EasCampus.WEIHAI ? '威海' : '本部';
      this.localTestData = DemoAccount.isSession(session);
      await this.cache.init(context);
      const provider: EasDataProvider = new EasDataProvider(new EasApiClient());
      const terms: EasTermItem[] = await provider.getAllTerms(session);
      if (generation !== this.generation) { return; }
      // A friend can be looking at an earlier semester or a week in the next calendar year.
      const options = this.target ? terms : EmptyClassroomDisplay.currentYearTerms(terms);
      const preferredTerm = this.target ? await this.targetTerm(context, session, this.target, terms) : -1;
      if (generation !== this.generation) return;
      const buildings: ClassroomBuilding[] = await new EmptyClassroomService(new EasApiClient()).getBuildings(session);
      if (generation !== this.generation) { return; }
      this.terms = options;
      this.buildings = buildings;
      if (this.terms.length === 0 || buildings.length === 0) {
        this.error = this.terms.length === 0 ? '教务系统未返回可查询的学期' : '教务系统未返回可查询的教学楼';
        return;
      }
      const keep: boolean = preserveSelection && previousSession !== undefined &&
        previousSession.campus === session.campus &&
        previousSession.getStudentType() === session.getStudentType() &&
        DemoAccount.isSession(previousSession) === DemoAccount.isSession(session) &&
        (previousSession.stuId || previousSession.username) === (session.stuId || session.username);
      const previousIndex: number = keep ? this.terms.findIndex((term: EasTermItem): boolean =>
        term.getCode() === previousTerm) : -1;
      const savedBuilding = this.target ? await ClassroomBuildingPreference.load(context, session, buildings) : 0;
      if (generation !== this.generation) return;
      this.termIndex = previousIndex >= 0 ? previousIndex : preferredTerm >= 0 ? preferredTerm :
        Math.max(0, this.terms.findIndex((term: EasTermItem): boolean => term.isCurrent));
      const retainedBuilding = keep ? buildings.findIndex((building: ClassroomBuilding): boolean =>
        building.key() === previousBuilding) : -1;
      this.buildingIndex = retainedBuilding >= 0 ? retainedBuilding : savedBuilding;
      await this.loadTermContext(generation);
      if (generation !== this.generation) { return; }
      if (!this.target && keep && previousIndex >= 0) {
        this.selectedWeek = previousWeek;
        this.browseDay = previousDay;
        this.browsePeriod = previousPeriod <= this.schedule.length ? previousPeriod : 1;
        this.updateStart();
      }
      this.loading = false;
      await this.query();
    } catch (e) {
      if (generation === this.generation) { this.showFailure(e as Object); }
    } finally {
      if (generation === this.generation) { this.loading = false; }
    }
  }

  private async targetTerm(context: common.Context, session: EasSession, target: ClassroomTarget,
    terms: EasTermItem[]): Promise<number> {
    const db = RdbHelper.getInstance();
    await db.init(context);
    const tables = await db.getTimetables(true);
    const source = tables.find((table: EasTimetable) => table.id === target.timetableId);
    if (!source || !ClassroomWindow.coversDates(target, source.startTime, source.endTime)) {
      throw new ClassroomQueryError('STALE', '课表已变更，请重新选择共同空闲时段');
    }
    // Prefer the selected timetable, even for a non-current term. Never infer a school code from a friend's data.
    const codes = terms.map((term: EasTermItem) => EasTimetableImporter.timetableCode(session, term));
    const exact = codes.indexOf(source.code);
    if (exact >= 0) return exact;
    // Local, ICS and other-campus tables may use a different first week.
    const matching = tables.find((table: EasTimetable) => codes.includes(table.code) &&
      ClassroomWindow.coversDates(target, table.startTime, table.endTime));
    return matching ? codes.indexOf(matching.code) : -1;
  }

  private async loadTermContext(generation: number): Promise<void> {
    const session: EasSession | undefined = this.session;
    const term: EasTermItem | undefined = this.terms[this.termIndex];
    if (session === undefined || term === undefined) { return; }
    this.slot = undefined;
    this.manualWeek = false;
    this.weekTable = undefined;
    const target = this.target;
    if (target) {
      this.selectedWeek = 0;
      this.schedule = [];
      this.loginNeeded = false;
    }
    let week: number = target ? 0 : 1;
    let hasCalendar = false;
    const provider = new EasDataProvider(new EasApiClient());
    try {
      const rdb: RdbHelper = RdbHelper.getInstance();
      await rdb.init(this.getUIContext().getHostContext() as common.Context);
      if (generation !== this.generation) return;
      if (target) {
        const calendar = await EasTimetableImporter.loadStartDate(rdb, provider, session, term);
        if (calendar.startTime > 0) {
          // Calendar parsers represent a civil date at device-local midnight. HITA1 uses Beijing time.
          const monday = new Date(calendar.startTime);
          const beijing = Date.UTC(monday.getFullYear(), monday.getMonth(), monday.getDate()) - 8 * 3600000;
          week = ClassroomWindow.week(target.from, beijing);
          hasCalendar = true;
        }
      } else {
        const code = EasTimetableImporter.timetableCode(session, term);
        const saved: EasTimetable | undefined = await rdb.getTimetableByEasCode(code);
        if (generation !== this.generation) return;
        if (saved && saved.id && saved.code === code) this.weekTable = saved;
        week = saved === undefined ? 1 : Math.max(1, saved.getWeekNumber(Date.now()));
      }
    } catch (e) {
      if (generation !== this.generation) return;
      if (target && e instanceof Error && /会话|登录/.test(e.message)) {
        this.showFailure(e);
        return;
      }
      // A missing school calendar needs a manual week, never a silent week-one query.
    }
    if (generation !== this.generation) return;
    if (target && hasCalendar && !week) {
      this.selectedWeek = 0;
      this.error = '所选日期不在该学期可查询的周次内，请核对学期';
      return;
    }
    let schedule: EasTimePeriodInDay[] = EasTimetableImporter.scheduleStructure(session.campus);
    if (session.demoMode || session.campus === EasCampus.SHENZHEN || isWeihaiGraduate(session)) {
      schedule = [];
      try {
        const remote: EasTimePeriodInDay[] = isWeihaiGraduate(session) ?
          await provider.getWeihaiGraduateSchedule(session, term) :
          await provider.getShenzhenScheduleStructure(session, term, true);
        if (remote.length > 0) { schedule = remote; }
      } catch (e) {
        if (generation !== this.generation) return;
        if (target && e instanceof Error && /会话|登录/.test(e.message)) {
          this.showFailure(e);
          return;
        }
      }
    }
    if (generation === this.generation) {
      this.selectedWeek = Math.min(EmptyClassroomDisplay.PICKER_WEEKS, week);
      this.schedule = ClassroomWindow.validSchedule(schedule) ? schedule : [];
      if (target) {
        this.slot = ClassroomWindow.match(target, this.schedule);
        this.manualWeek = !!this.slot && !hasCalendar;
        if (!this.slot) {
          this.error = schedule.length ? '所选时间与该校区节次不匹配，请重新选择时段' : '未获取到校区作息，请刷新重试';
        } else if (this.manualWeek) {
          this.error = '未获取到校历，请确认学期并选择教学周';
        }
      } else {
        this.browseDay = EasTimeTools.currentDOW();
        this.resetPeriod();
      }
    }
  }

  private chooseTerm(): void {
    if (this.loading || this.terms.length === 0) { return; }
    const options: EasTermItem[] = this.target ? this.terms :
      EmptyClassroomDisplay.pickerTerms(this.terms, this.session?.grade || '');
    const selected: EasTermItem = this.terms[this.termIndex];
    this.getUIContext().showTextPickerDialog({
      range: options.map((term: EasTermItem): string => EmptyClassroomDisplay.termName(term)),
      selected: Math.max(0, options.findIndex((term: EasTermItem): boolean => term.equalsKey(selected))),
      canLoop: false,
      onAccept: async (result: TextPickerResult) => {
        if (typeof result.index === 'number' && options[result.index] !== undefined) {
          const chosen: EasTermItem = options[result.index];
          await this.changeTerm(this.terms.findIndex((term: EasTermItem): boolean => term.equalsKey(chosen)));
        }
      }
    });
  }

  private async changeTerm(index: number): Promise<void> {
    if (index < 0 || index >= this.terms.length || index === this.termIndex || this.loading) { return; }
    this.clearResults();
    this.termIndex = index;
    this.loading = true;
    const generation: number = this.generation;
    await this.loadTermContext(generation);
    if (generation === this.generation) {
      this.loading = false;
      await this.query();
    }
  }

  private chooseBuilding(): void {
    if (this.loading || this.buildings.length === 0) { return; }
    this.getUIContext().showTextPickerDialog({
      range: this.buildings.map((building: ClassroomBuilding): string => building.name),
      selected: this.buildingIndex, canLoop: false,
      onAccept: async (result: TextPickerResult) => {
        if (typeof result.index === 'number') { await this.changeBuilding(result.index); }
      }
    });
  }

  private async changeBuilding(index: number): Promise<void> {
    if (index < 0 || index >= this.buildings.length || index === this.buildingIndex || this.loading) { return; }
    this.buildingIndex = index;
    if (this.session) {
      const context = this.getUIContext().getHostContext() as common.Context;
      void ClassroomBuildingPreference.save(context, this.session, this.buildings[index]);
    }
    await this.query();
  }

  private async changeWeek(week: number): Promise<void> {
    if (this.target && !this.manualWeek) return;
    if (!Number.isInteger(week) || week < 1 || week > EmptyClassroomDisplay.PICKER_WEEKS ||
      this.loading || week === this.selectedWeek) { return; }
    this.selectedWeek = week;
    if (!this.target) this.resetPeriod();
    await this.query();
  }

  private chooseWeek(): void {
    if (this.loading || this.terms.length === 0 || (this.target && !this.manualWeek)) { return; }
    const weeks: string[] = [];
    for (let i: number = 1; i <= EmptyClassroomDisplay.PICKER_WEEKS; i++) { weeks.push('第 ' + i.toString() + ' 周'); }
    this.getUIContext().showTextPickerDialog({
      range: weeks, selected: Math.max(0, this.selectedWeek - 1), canLoop: false,
      onAccept: async (result: TextPickerResult) => {
        if (typeof result.index === 'number') { await this.changeWeek(result.index + 1); }
      }
    });
  }

  // 仅在课表能确认当天周次时跟随时钟。浏览其他日期从选定节次开始。
  private isToday(now: number): boolean {
    return this.browseDay === EasTimetable.dowOfMs(now) && this.weekTable?.getWeekNumber(now) === this.selectedWeek;
  }

  private liveStart(now: number): number {
    if (!this.isToday(now)) return -1;
    const date = new Date(now);
    const time = (date.getHours() * 60 + date.getMinutes()) * MINUTE;
    const next = this.schedule.find((period: EasTimePeriodInDay) => period.to.toMills() > time);
    return next ? Math.max(time, next.from.toMills()) : -1;
  }

  private resetPeriod(): void {
    this.browsePeriod = this.isToday(Date.now()) ? 0 : 1;
    this.updateStart();
  }

  private updateStart(): void {
    if (this.browsePeriod === 0) {
      this.browseFrom = this.liveStart(Date.now());
      return;
    }
    this.browseFrom = this.schedule[this.browsePeriod - 1]?.from.toMills() ?? -1;
  }

  private stopClock(): void {
    if (this.clockTimer >= 0) clearTimeout(this.clockTimer);
    this.clockTimer = -1;
  }

  private followClock(): void {
    this.stopClock();
    if (this.target || !this.schedule.length) return;
    this.clockTimer = setTimeout(() => {
      const previous = this.browseFrom;
      this.updateStart();
      if (previous !== this.browseFrom && this.weeklyRooms.length) {
        this.filterRooms();
        if (this.sheetVisible) this.selectDay(this.detailDay);
      }
      this.followClock();
    }, MINUTE - Date.now() % MINUTE);
  }

  private chooseFilter(kind: number): void {
    if (this.target || this.loading || !this.schedule.length) return;
    const live = this.liveStart(Date.now()) >= 0;
    let range = DAYS;
    let selected = this.browseDay - 1;
    if (kind === 4) {
      range = this.schedule.map((period: EasTimePeriodInDay, i: number) =>
        '第 ' + (i + 1) + ' 节 · ' + period.from.toString());
      if (live) range.unshift('当前或下一节');
      selected = this.browsePeriod - (live ? 0 : 1);
    } else if (kind === 5) {
      range = DURATIONS.map((option: DurationOption) => option.title);
      selected = this.durationIndex;
    }
    this.getUIContext().showTextPickerDialog({
      range: range, selected: Math.max(0, selected), canLoop: false,
      onAccept: (result: TextPickerResult) => {
        if (typeof result.index !== 'number' || !range[result.index]) return;
        if (kind === 3) {
          this.browseDay = result.index + 1;
          this.resetPeriod();
        } else if (kind === 4) {
          this.browsePeriod = result.index + (live ? 0 : 1);
        } else {
          this.durationIndex = result.index;
        }
        this.updateStart();
        this.filterRooms();
      }
    });
  }

  private async query(): Promise<void> {
    const session: EasSession | undefined = this.session;
    const term: EasTermItem | undefined = this.terms[this.termIndex];
    const building: ClassroomBuilding | undefined = this.buildings[this.buildingIndex];
    if (this.loading || session === undefined || term === undefined || building === undefined) { return; }
    if (this.target && (!this.slot || !this.selectedWeek)) return;
    this.clearResults();
    this.loginNeeded = false;
    const generation: number = this.generation;
    const week: number = this.selectedWeek;
    const key: string = EmptyClassroomCache.key(session, term, building, week);
    this.querying = true;
    try {
      const cached: ClassroomSnapshot | undefined = await this.cache.read(key);
      if (generation !== this.generation) { return; }
      if (cached !== undefined) {
        this.displayRooms(cached.rooms);
        this.cachedAt = cached.savedAt;
        this.queried = true;
      }
      const rooms: ClassroomRoom[] = await new EmptyClassroomService(new EasApiClient()).query(session, term, building, week);
      if (generation !== this.generation) { return; }
      this.displayRooms(rooms);
      this.queried = true;
      this.cachedAt = 0;
      this.checkedAt = Date.now();
      if (this.sheetVisible) {
        const refreshed: ClassroomRoom | undefined = this.rooms.find((room: ClassroomRoom): boolean => room.id === this.detailRoom.id);
        if (refreshed === undefined) {
          this.sheetVisible = false;
        } else {
          this.detailRoom = refreshed;
          this.selectDay(this.detailDay);
        }
      }
      // The cache is shared with the normal weekly browser and must retain occupied and unknown rooms.
      await this.cache.write(key, rooms);
    } catch (e) {
      if (generation === this.generation) { this.showFailure(e as Object); }
    } finally {
      if (generation === this.generation) { this.querying = false; }
    }
  }

  private displayRooms(rooms: ClassroomRoom[]): void {
    this.resultVersion++;
    if (!this.target) {
      this.weeklyRooms = rooms;
      this.updateStart();
      this.filterRooms();
      return;
    }
    this.emptyMessage = '该教学楼本周暂无教室数据';
    const slot = this.slot;
    const free: ClassroomRoom[] = [];
    let unknown = false;
    for (const room of rooms) {
      const state = slot?.availability(room);
      if (state === ClassroomAvailability.FREE) free.push(room);
      else if (state !== ClassroomAvailability.OCCUPIED) unknown = true;
    }
    this.rooms = free;
    if (rooms.length && !free.length) {
      this.emptyMessage = unknown ? '该时段暂无可确认空闲的教室' : '该教学楼在所选时段没有空教室';
    }
  }

  private filterRooms(): void {
    const option = DURATIONS[this.durationIndex];
    const filtered: ClassroomRoom[] = [];
    this.openings.clear();
    if (this.browsePeriod === 0 && this.browseFrom < 0 && this.schedule.length) {
      this.emptyMessage = '当天课程已结束，可选择其他节次';
      this.rooms = [];
      return;
    }
    for (const room of this.weeklyRooms) {
      const opening = ClassroomWindow.opening(room, this.browseDay, this.schedule, this.browseFrom);
      this.openings.set(room.id, opening);
      if (!this.durationIndex || !this.schedule.length || (opening.status === ClassroomAvailability.FREE &&
        opening.duration() >= option.minutes * MINUTE && opening.fullPeriods >= option.periods)) {
        filtered.push(room);
      }
    }
    // 不修改缓存里的顺序，时长相同的教室保持校方原排序。
    filtered.sort((a: ClassroomRoom, b: ClassroomRoom): number =>
      (this.openings.get(b.id)?.duration() ?? 0) - (this.openings.get(a.id)?.duration() ?? 0));
    this.emptyMessage = this.weeklyRooms.length ? '没有符合条件的空教室' : '该教学楼本周暂无教室数据';
    this.rooms = filtered;
  }

  private roomKey(room: ClassroomRoom): string {
    const opening = this.openings.get(room.id);
    return this.resultVersion + ':' + room.id + ':' + (opening?.status ?? '') + ':' + (opening?.to ?? 0);
  }

  private openLogin(): void {
    this.returningFromLogin = true;
    try {
      this.getUIContext().getRouter().pushUrl({ url: 'pages/Home', params: { 'openSession': '1' } })
        .catch(() => { this.error = '无法打开登录页面，请返回“更多”登录教务'; });
    } catch (e) { this.error = '无法打开登录页面，请返回“更多”登录教务'; }
  }

  private roomState(room: ClassroomRoom): string {
    if (this.target) return this.slot?.availability(room) === ClassroomAvailability.FREE ? '空闲' : '未知';
    const state = this.openings.get(room.id)?.status;
    return state === ClassroomAvailability.FREE ? '空闲' : state === ClassroomAvailability.OCCUPIED ? '占用' : '未知';
  }

  private openDetail(room: ClassroomRoom): void {
    if (this.schedule.length === 0) {
      this.error = '未获取到节次时间，请刷新后再查看教室详情';
      return;
    }
    this.detailRoom = room;
    this.selectDay(this.slot?.day ?? this.browseDay);
    this.sheetVisible = true;
  }

  private selectDay(day: number): void {
    this.detailDay = day;
    this.detailRows = EmptyClassroomDisplay.rows(this.detailRoom, day, this.schedule);
    this.detailOpening = day === this.browseDay && !this.target ?
      this.openings.get(this.detailRoom.id) ?? new ClassroomOpening() : new ClassroomOpening();
  }

  private selectedPlace(): string {
    const name = this.detailRoom.name.trim();
    const building = this.buildings[this.buildingIndex]?.name ?? '';
    return (building && !name.includes(building) ? building + ' ' + name : name).slice(0, 80);
  }

  private studyDraft(now: number): ClassroomStudy | undefined {
    const table = this.weekTable;
    const term = this.terms[this.termIndex];
    if (this.target || !this.session || !term || !table?.id ||
      table.code !== EasTimetableImporter.timetableCode(this.session, term) ||
      !Number.isSafeInteger(table.startTime) || !Number.isSafeInteger(table.endTime) ||
      EasTimetable.mondayMsOf(table.startTime) !== table.startTime ||
      this.querying || this.cachedAt || this.error || this.detailDay !== this.browseDay ||
      this.detailOpening.status !== ClassroomAvailability.FREE || !this.detailRoom.name.trim()) return undefined;
    const base = table.startTime + (this.selectedWeek - 1) * WEEK_MILLIS + (this.browseDay - 1) * DAY_MILLIS;
    const today = new Date(now).setHours(0, 0, 0, 0);
    if (base < today || base > today + 370 * DAY_MILLIS || base > table.endTime) return undefined;
    // 详情打开期间时间可能已推进。仅保留原空闲段里尚未过去的部分，不跳到下一段。
    const from = Math.max(this.detailOpening.from, Math.ceil(now / MINUTE) * MINUTE - base);
    if (from >= this.detailOpening.to || this.detailOpening.to >= DAY_MILLIS) return undefined;
    const opening = ClassroomWindow.opening(this.detailRoom, this.browseDay, this.schedule, from);
    if (opening.status !== ClassroomAvailability.FREE || opening.to !== this.detailOpening.to) return undefined;
    const draft = new ClassroomStudy();
    draft.timetableId = table.id;
    draft.studyCode = table.code;
    draft.studyPlace = this.selectedPlace();
    draft.studyFrom = base + opening.from;
    draft.studyTo = base + opening.to;
    return draft;
  }

  private async openStudy(draft: ClassroomStudy): Promise<void> {
    try {
      await this.getUIContext().getRouter().pushUrl({ url: 'pages/AddEventPage', params: draft });
    } catch (_) {
      this.error = '无法打开日程，请重试';
    }
  }

  private termLabel(): string {
    return this.terms[this.termIndex] === undefined ? '加载失败' :
      EmptyClassroomDisplay.termName(this.terms[this.termIndex]);
  }

  private cacheLabel(): string {
    return '缓存于 ' + EasTimeTools.printDate(this.cachedAt) + ' ' + EasTimeTools.printTime(this.cachedAt) +
      (this.querying ? ' · 正在更新' : ' · 本次更新未成功');
  }

  private filterLabel(kind: number): string {
    if (kind === 0) { return this.buildings[this.buildingIndex]?.name || (this.loading ? '加载中' : '加载失败'); }
    if (kind === 1) { return this.terms.length === 0 && this.loading ? '加载中' : this.termLabel(); }
    if (kind === 3) return DAYS[this.browseDay - 1];
    if (kind === 4) {
      if (this.browseFrom < 0) return '已下课';
      const minute = this.browseFrom / MINUTE;
      return Math.floor(minute / 60).toString().padStart(2, '0') + ':' +
        (minute % 60).toString().padStart(2, '0') + ' 起';
    }
    if (kind === 5) return DURATIONS[this.durationIndex].title;
    return this.selectedWeek > 0 ? '第 ' + this.selectedWeek.toString() + ' 周' : this.manualWeek ? '选择周次' : '—';
  }

  private periodLabel(): string {
    if (!this.slot) return '';
    return '第 ' + this.slot.start + (this.slot.start === this.slot.end ? '' : '–' + this.slot.end) + ' 节';
  }

  private inSelection(row: ClassroomScheduleRow): boolean {
    if (!this.target) return row.number >= this.detailOpening.start && row.number <= this.detailOpening.end;
    return !!this.slot && this.detailDay === this.slot.day && row.number >= this.slot.start && row.number <= this.slot.end;
  }

  build() {
    Column({ space: 8 }) {
      ImmersiveHeader({ barHeight: 60, materialEnabled: !this.presentedAsSheet ||
        CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: 12 }) {
        HeaderBackButton({ onBack: () => {
          if (this.presentedAsSheet) this.onClose();
          else this.getUIContext().getRouter().back();
        } })
          Text(this.localTestData ? '空教室查询 · 本地数据' : '空教室查询')
            .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(TEXT).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          if (!this.target) {
            HeaderActionButton({ label: '场地借用', materialEnabled: !this.presentedAsSheet ||
              CompatibleSheetMaterial.isEnabled(), onTap: () => {
              const ui = this.getUIContext();
              if (this.presentedAsSheet) this.onClose();
              ui.getRouter().pushUrl({ url: 'pages/VenueBorrowingPage' }).catch(() => {
                ui.getPromptAction().showToast({ message: '暂时无法打开场地借用' });
              });
            } })
          }
          Button({ type: ButtonType.Circle }) {
            if (this.loading || this.querying) {
              LoadingProgress().width(22).height(22).color(PRIMARY)
            } else {
              SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(HitaDesign.iconMd)
                .fontColor([CompatibleMaterialModifier.foreground(PRIMARY)])
            }
          }
          .width(44).height(44).backgroundColor(Color.Transparent)
          .attributeModifier(new CompatibleMaterialModifier(Color.Transparent, false,
            !this.presentedAsSheet || CompatibleSheetMaterial.isEnabled()))
          .accessibilityText('刷新空教室').enabled(!this.loading && !this.querying)
          .onClick(async () => { await this.loadOptions(true); })
        }.width('100%').height(60).padding({ left: 4, right: 4 })
      }
      if (this.target) {
        Row({ space: HitaDesign.spaceXs }) {
          Text(ClassroomWindow.label(this.target))
            .fontSize(HitaDesign.body).fontColor(TEXT).fontWeight(FontWeight.Medium).layoutWeight(1)
          if (this.slot) {
            HitaTag({ text: this.campusLabel + ' · ' + this.periodLabel(), tone: HitaTagTone.BRAND })
          }
        }.width('100%').padding({ left: HitaDesign.spaceXs, right: HitaDesign.spaceXs })
      }
      if (this.useSchoolRoomPage) {
        Button('在校方网页查看场地课表', { type: ButtonType.Capsule })
          .fontSize(HitaDesign.body).fontColor(PRIMARY).backgroundColor($r('app.color.hita_control'))
          .height(48).width('100%').margin({ top: 8 })
          .onClick(() => { void this.openGraduateRoomPage(); })
      } else if (!this.target || (this.terms.length && this.buildings.length)) {
        Row({ space: 4 }) {
          this.selector(0, '选择教学楼', FlexAlign.Start, () => this.chooseBuilding())
          this.selector(1, '选择学期', FlexAlign.Center, () => this.chooseTerm())
          if (this.target && !this.manualWeek) {
            Text(this.filterLabel(2)).fontSize(HitaDesign.caption).fontColor(SECONDARY)
              .margin({ left: HitaDesign.spaceXs })
          } else {
            this.selector(2, '选择周次', FlexAlign.End, () => this.chooseWeek())
          }
        }.width('100%').padding({ left: 12, right: 12 })
          .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
        if (!this.target && this.schedule.length) {
          Row({ space: HitaDesign.space2xs }) {
            this.selector(3, '选择星期', FlexAlign.Start, () => this.chooseFilter(3))
            this.selector(4, '选择起始节次', FlexAlign.Center, () => this.chooseFilter(4))
            this.selector(5, '筛选连续空闲时长', FlexAlign.End, () => this.chooseFilter(5))
          }.width('100%').padding({ left: HitaDesign.gap, right: HitaDesign.gap })
            .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
            .onAppear(() => this.followClock()).onDisAppear(() => this.stopClock())
        } else if (!this.target && this.queried && !this.error) {
          Text('未获取到校区作息，请刷新重试').fontSize(HitaDesign.caption).fontColor(SECONDARY)
        }
      }
      if (this.cachedAt > 0) {
        Text(this.cacheLabel()).fontSize(HitaDesign.caption).fontColor(SECONDARY).padding({ left: 8, right: 8 }).width('100%')
      }
      if (this.error.length > 0) {
        Text(this.error).fontSize(HitaDesign.caption).fontColor(SECONDARY).textAlign(TextAlign.Center)
          .width('100%').padding(20)
        if (this.target && this.loginNeeded) {
          HitaButton({ label: '教务认证', onTap: () => this.openLogin() })
        }
      }
      Stack({ alignContent: Alignment.Center }) {
        Grid() {
          ForEach(this.rooms, (room: ClassroomRoom) => {
            GridItem() { this.roomCard(room) }
          }, (room: ClassroomRoom): string => this.roomKey(room))
        }.columnsTemplate('1fr 1fr').columnsGap(12).rowsGap(12).width('100%').height('100%')
          .padding({ top: 8, left: 4, right: 4, bottom: this.navBarInset + 12 })
        if ((this.loading || this.querying) && this.rooms.length === 0) {
          LoadingProgress().width(40).height(40).color(PRIMARY)
        } else if (this.queried && this.rooms.length === 0 && this.error.length === 0) {
          Text(this.emptyMessage).fontSize(HitaDesign.caption).fontColor(SECONDARY)
        }
      }.layoutWeight(1).width('100%')
    }.padding({ top: this.presentedAsSheet ? 0 : this.statusBarInset, left: 12, right: 12 })
      .width('100%').height('100%')
      .backgroundColor(this.presentedAsSheet ? CompatibleSheetMaterial.bodyColor($r('app.color.hita_page')) :
        $r('app.color.hita_page'))
      .bindSheet($$this.sheetVisible, this.classroomSheet(), {
        height: '80%', dragBar: true, showClose: false, preferType: SheetType.BOTTOM,
        backgroundColor: $r('app.color.hita_surface'), maskColor: $r('app.color.hita_sheet_mask'),
        onDisappear: () => {
          const place = this.chosenRoom;
          this.chosenRoom = '';
          const study = this.pendingStudy;
          this.pendingStudy = undefined;
          if (place) this.onChooseRoom?.(place, this.checkedAt);
          else if (study) void this.openStudy(study);
        }
      })
      .attributeModifier(new CompatibleLightModifier(24, this.presentedAsSheet &&
        CompatibleSheetMaterial.isEnabled(), true))
  }

  private async openGraduateRoomPage(): Promise<void> {
    try {
      await this.getUIContext().getRouter().pushUrl({
        url: 'pages/WebBrowserPage',
        params: { 'url': EasCampusUrls.GRADUATE_BASE + '/yjsgl/outInterface/cdkb', 'title': '研究生场地课表' }
      });
    } catch (_) {
      this.error = '无法打开场地课表，请到学校研究生系统查询';
    }
  }

  @Builder
  private selector(kind: number, description: string, alignment: FlexAlign, action: () => void) {
    Row({ space: 4 }) {
      Text(this.filterLabel(kind)).fontSize(HitaDesign.caption).fontColor(TEXT).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
      SymbolGlyph($r('sys.symbol.chevron_down')).fontSize(HitaDesign.iconSm).fontColor([SECONDARY])
    }.height(52).layoutWeight(kind === 3 ? 0.75 : kind === 5 ? 1.25 : 1).justifyContent(alignment).enabled(!this.loading)
      .accessibilityText(description + '，' + this.filterLabel(kind)).onClick(action)
  }

  @Builder
  private roomCard(room: ClassroomRoom) {
    Column({ space: HitaDesign.space2xs }) {
      Row({ space: HitaDesign.spaceXs }) {
        Text(room.name).fontSize(HitaDesign.body).fontColor(TEXT).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        HitaTag({ text: this.roomState(room), tone: this.roomState(room) === '空闲' ? HitaTagTone.BRAND : HitaTagTone.NEUTRAL })
      }.width('100%')
      if (!this.target && this.openings.get(room.id)?.until()) {
        Text('按课表可用至 ' + this.openings.get(room.id)?.until())
          .fontSize(HitaDesign.caption).fontColor(SECONDARY).width('100%')
          .maxLines(1).minFontSize(HitaDesign.label).maxFontSize(HitaDesign.caption)
      }
    }.width('100%').height(76).justifyContent(FlexAlign.Center)
      .padding({ left: HitaDesign.gap, right: HitaDesign.gap })
      .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
      .accessibilityText(room.name + '，' + this.roomState(room) +
        (this.openings.get(room.id)?.until() ? '，按课表可用至 ' + this.openings.get(room.id)?.until() : ''))
      .onClick(() => this.openDetail(room))
  }

  @Builder
  private classroomSheet() {
    SheetContent({ fillHeight: true }) {
      Column({ space: 16 }) {
        Row({ space: 8 }) {
          Text(this.detailRoom.name + ' 空闲情况').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(TEXT)
            .layoutWeight(1).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.termLabel() + '\n第 ' + this.selectedWeek.toString() + ' 周')
            .fontSize(HitaDesign.caption).fontColor(SECONDARY).padding(HitaDesign.spaceXs).borderRadius(HitaDesign.radiusMd).backgroundColor($r('app.color.hita_control'))
        }.width('100%')
        Row({ space: 4 }) {
          ForEach(DAYS, (day: string, index: number) => {
            Text(day).fontSize(HitaDesign.caption).height(HitaDesign.compactControlHeight).layoutWeight(1).textAlign(TextAlign.Center)
              .borderRadius(HitaDesign.compactControlHeight / 2)
              .fontColor(this.detailDay === index + 1 ? PRIMARY : SECONDARY)
              .backgroundColor(this.detailDay === index + 1 ? $r('app.color.hita_selected') : Color.Transparent)
              .onClick(() => this.selectDay(index + 1))
          })
        }.width('100%')
        if (this.onChooseRoom && this.target && this.slot && this.detailDay === this.slot.day &&
          this.slot.availability(this.detailRoom) === ClassroomAvailability.FREE) {
          HitaButton({ label: '选作自习地点', buttonHeight: HitaDesign.controlHeight,
            disabled: this.querying || this.cachedAt > 0 || !!this.error, onTap: () => {
              if (!this.sheetVisible || !this.slot || this.detailDay !== this.slot.day ||
                this.slot.availability(this.detailRoom) !== ClassroomAvailability.FREE || this.querying ||
                this.cachedAt > 0 || this.error) return;
              this.chosenRoom = this.selectedPlace();
              this.sheetVisible = false;
            } })
        } else if (!this.target && this.studyDraft(Date.now())) {
          HitaButton({ label: '添加自习日程', buttonHeight: HitaDesign.controlHeight, onTap: () => {
            if (!this.sheetVisible) return;
            this.pendingStudy = this.studyDraft(Date.now());
            if (this.pendingStudy) this.sheetVisible = false;
          } })
        }
        Divider().color($r('app.color.hita_control'))
        List({ space: 12, initialIndex: Math.max(0, (this.slot?.start ?? this.detailOpening.start) - 2) }) {
          ForEach(this.detailRows, (row: ClassroomScheduleRow) => {
            ListItem() {
              Row({ space: 8 }) {
                Text('第 ' + row.number.toString() + ' 节').fontSize(HitaDesign.body).fontColor(TEXT).layoutWeight(1)
                Text(row.time).fontSize(HitaDesign.caption).fontColor(SECONDARY).padding(HitaDesign.spaceXs).borderRadius(HitaDesign.radiusSm)
                  .backgroundColor($r('app.color.hita_control'))
                Blank().layoutWeight(1)
                Text(row.state).fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium).width(40).height(40).borderRadius(HitaDesign.cardRadius)
                  .textAlign(TextAlign.Center).fontColor(row.state === '空' ? PRIMARY : SECONDARY)
                  .backgroundColor(row.state === '空' ? $r('app.color.hita_selected') : $r('app.color.hita_control'))
              }.width('100%').padding({ right: 12 })
                .backgroundColor(this.inSelection(row) ? $r('app.color.hita_selected') : Color.Transparent)
                .borderRadius(HitaDesign.radiusMd)
            }
          }, (row: ClassroomScheduleRow): string => this.detailDay.toString() + ':' + row.number.toString() + ':' + row.time + ':' + row.state)
        }.layoutWeight(1).width('100%').padding({ bottom: this.navBarInset + 16 })
      }.width('100%').height('100%').padding({ left: 20, right: 20 })
    }
  }
}

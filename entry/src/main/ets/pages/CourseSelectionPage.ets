import { common } from '@kit.AbilityKit';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { HitaButton, HitaButtonVariant } from '../common/components/HitaButton';
import { HitaTag, HitaTagTone } from '../common/components/HitaTag';
import { RdbHelper } from '../common/db/RdbHelper';
import { EasTimePeriodInDay } from '../common/model/timetable/TimetableModels';
import { HitaDesign } from '../common/theme/HitaDesign';
import { HitaColors } from '../common/theme/HitaColors';
import { NAV_BAR_INSET_FALLBACK, STATUS_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasApiClient } from '../feature/eas/EasApiClient';
import { EasDataProvider } from '../feature/eas/EasDataProvider';
import { EasCampus, EasSession } from '../feature/eas/EasSession';
import { EAS_SESSION_REVISION_KEY, EasSessionStore } from '../feature/eas/EasSessionStore';
import { EasTimetableImporter } from '../feature/eas/EasTimetableImporter';
import { EasUserMessages } from '../feature/eas/EasUserMessages';
import { EmptyClassroomDisplay } from '../feature/eas/classroom/EmptyClassroomDisplay';
import { ShenzhenCatalogFilters, ShenzhenCatalogQuery, ShenzhenSelectionPool } from '../feature/eas/data/ShenzhenCourseCatalog';
import { selectionCourseTitle, ShenzhenSelectedCourse, ShenzhenSelectionAvailability } from '../feature/eas/data/ShenzhenWebTimetableParser';
import { ShenzhenCoursePlan } from '../feature/eas/data/ShenzhenCoursePlan';
import { ShenzhenCourseSubmission } from '../feature/eas/data/ShenzhenCourseSubmission';
import { SelectionUpdate, ShenzhenEnrollment } from '../feature/eas/data/ShenzhenEnrollment';
import { needsCheck, receiptTitle, selectionGroups, SelectionGroup, SelectionReceipt,
  ShenzhenSelectionList } from '../feature/eas/data/ShenzhenSelectionList';
import { EasTermItem } from '../feature/eas/model/EasModels';
import { TimetableSelectionStore } from '../feature/timetable/data/TimetableSelectionStore';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { ShenzhenSelectionPanel } from '../feature/timetable/views/ShenzhenSelectionPanel';
import { nextSelectionTerm } from '../feature/eas/data/SelectionTerm';
import { SelectedCourseReader } from '../feature/eas/data/SelectedCourseReader';
import { WeihaiSelectionReader } from '../feature/eas/data/WeihaiSelectionReader';
import { BenbuGraduateData, isBenbuGraduate } from '../feature/eas/data/BenbuGraduateData';
import { isWeihaiGraduate } from '../feature/eas/data/WeihaiGraduateTimetable';
import { ShenzhenSelectionPreview } from '../feature/eas/data/ShenzhenSelectionPreview';

const TABS: string[] = ['可选课程', '选课清单', '预览课表'];

@Entry
@Component
struct CourseSelectionPage {
  @StorageProp('hita_status_bar_vp') private top: number = STATUS_BAR_INSET_FALLBACK;
  @StorageProp('hita_nav_bar_vp') private bottom: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('checkAccount') private revision: number = 0;
  @State private showingHistory: boolean = false;
  @State private tab: number = 0;
  @State private terms: EasTermItem[] = [];
  @State private termIndex: number = 0;
  @State private loading: boolean = true;
  @State private readOnly: boolean = true;
  @State private hasAccount: boolean = false;
  @State private preview: ShenzhenSelectionPreview = new ShenzhenSelectionPreview();
  @State private plan: ShenzhenCoursePlan = new ShenzhenCoursePlan();
  @State private selectedOnly: boolean = false;
  private previewWeek: number = 0;
  private previewList: boolean = false;
  private nextIndex: number = -1;
  @State private syncing: boolean = false;
  @State private error: string = '';
  @State private working: string = '';
  @State private selected: ShenzhenSelectedCourse[] = [];
  @State private pending: ShenzhenSelectedCourse[] = [];
  @State private receipts: SelectionReceipt[] = [];
  @State private pools: ShenzhenSelectionPool[] = [];
  @State private poolIndex: number = 0;
  @State private filters: ShenzhenCatalogFilters = new ShenzhenCatalogFilters();
  @State private college: number = 0;
  @State private campus: number = 0;
  @State private keyword: string = '';
  @State private results: ShenzhenSelectedCourse[] = [];
  @State private availability: ShenzhenSelectionAvailability = new ShenzhenSelectionAvailability();
  @State private searching: boolean = false;
  @State private more: boolean = false;
  @State private hint: string = '';
  private page: number = 0;
  private generation: number = 0;
  private searchId: number = 0;
  private alive: boolean = false;
  private foreground: boolean = true;
  private session: EasSession | undefined = undefined;
  private enrollment: ShenzhenEnrollment | undefined = undefined;
  private list: ShenzhenSelectionList = new ShenzhenSelectionList();
  private provider: EasDataProvider = new EasDataProvider(new EasApiClient());
  private timetableId: string = '';
  private schedule: EasTimePeriodInDay[] = [];
  private start: number = 0;
  private scroll: Scroller = new Scroller();

  aboutToAppear(): void {
    this.alive = true;
    void this.open();
  }

  onPageShow(): void {
    this.foreground = true;
    void this.checkAccount();
  }

  onPageHide(): void {
    this.foreground = false;
  }

  aboutToDisappear(): void {
    this.alive = false;
    this.generation++;
    this.searchId++;
  }

  onBackPress(): boolean {
    if (this.working || this.syncing) return true;
    if (!this.showingHistory) return false;
    this.back();
    return true;
  }

  private back(): void {
    if (this.working || this.syncing) return;
    if (!this.showingHistory) {
      this.getUIContext().getRouter().back();
      return;
    }
    this.showingHistory = false;
  }

  private toast(text: string): void {
    if (!text || !this.alive) return;
    try { this.getUIContext().getPromptAction().showToast({ message: text }); } catch (_) {}
  }

  private active(id: number): boolean {
    return this.alive && id === this.generation;
  }

  private async checkAccount(): Promise<void> {
    const previous = this.session;
    if (!previous || !this.alive) return;
    const id = this.generation;
    const latest = await EasSessionStore.getInstance().loadPreferred().catch((): undefined => undefined);
    if (!this.active(id)) return;
    if (!latest || previous.campus !== latest.campus || previous.demoMode !== latest.demoMode ||
      previous.stuId !== latest.stuId || previous.username !== latest.username ||
      previous.getStudentType() !== latest.getStudentType()) {
      this.generation++;
      this.session = undefined;
      this.terms = [];
      this.clearTerm();
      this.loading = false;
      this.readOnly = true;
      this.hasAccount = false;
      this.working = '';
      this.syncing = false;
      this.error = '教务账号已变化，请重新加载';
    }
  }

  private clearTerm(): void {
    this.clearSearch();
    this.showingHistory = false;
    this.selected = [];
    this.preview = new ShenzhenSelectionPreview();
    this.plan = new ShenzhenCoursePlan();
    this.selectedOnly = false;
    this.previewWeek = 0;
    this.previewList = false;
    this.pools = [];
    this.keyword = '';
    this.poolIndex = 0;
    this.college = 0;
    this.campus = 0;
    this.pending = [];
    this.receipts = [];
    this.list = new ShenzhenSelectionList();
    this.enrollment = undefined;
    this.start = 0;
    this.schedule = [];
    this.error = '';
    this.tab = 0;
  }

  private async open(): Promise<void> {
    const id = ++this.generation;
    this.clearTerm();
    this.loading = true;
    this.readOnly = true;
    this.hasAccount = false;
    this.terms = [];
    this.filters = new ShenzhenCatalogFilters();
    this.termIndex = 0;
    this.session = undefined;
    const context = this.getUIContext().getHostContext() as common.Context;
    try {
      const store = EasSessionStore.getInstance();
      await store.init(context);
      const session = await store.loadPreferred();
      if (!this.active(id)) return;
      if (!session || !session.isLogin() || session.demoMode) {
        this.error = '请在“更多”登录教务后查看课程';
        return;
      }
      this.session = session;
      this.readOnly = session.campus !== EasCampus.SHENZHEN;
      this.hasAccount = true;
      const tables = TimetableSelectionStore.getInstance();
      await tables.init(context);
      const table = await tables.load();
      if (!this.active(id)) return;
      this.timetableId = table;
      const terms = await this.provider.getAllTerms(session);
      if (!this.active(id)) return;
      if (!terms.length) throw new Error('未获取到学期列表');
      this.terms = terms;
      this.nextIndex = nextSelectionTerm(terms);
      if (this.readOnly && this.nextIndex < 0) {
        this.termIndex = -1;
        this.error = '教务暂未公布下学期，可切换学期查看已选课程';
        return;
      }
      await this.loadTerm(this.readOnly ? this.nextIndex : Math.max(0, terms.findIndex(item => item.isCurrent)), true);
    } catch (e) {
      if (this.active(id)) this.error = EasUserMessages.fromError(e instanceof Error ? e.message : '', '暂时无法读取学期列表');
    } finally {
      if (this.active(id)) this.loading = false;
    }
  }

  private async loadTerm(index: number, initial: boolean = false): Promise<void> {
    const session = this.session;
    const term = this.terms[index];
    if (!session || !term || this.working) return;
    const id = ++this.generation;
    this.clearTerm();
    this.termIndex = index;
    this.loading = true;
    const list = this.list;
    const active = (): boolean => this.active(id);
    try {
      if (this.readOnly) {
        await this.loadSelected(session, term, active);
        return;
      }
      await list.open(this.getUIContext().getHostContext() as common.Context, session, term);
      if (!active()) return;
      const client = new ShenzhenEnrollment(this.provider, session, term, list);
      const state = await client.refresh(active);
      if (!active()) return;
      // 教务可能仍将已结束的学期标为当前。只在首次进入时优先显示已有下一学期的课程。
      if (initial && !state.courses.length && !list.courses.length && this.nextIndex >= 0 &&
        index !== this.nextIndex && state.pools.every(pool => ShenzhenCourseSubmission.closed(pool))) {
        await this.loadTerm(this.nextIndex);
        return;
      }
      this.enrollment = client;
      this.apply(state);
      void this.loadDetails(id, session, term);
      this.tab = this.selected.length || this.pending.length ? 2 : this.pools.length ? 0 : 2;
      if (this.tab === 0) void this.search();
    } catch (e) {
      if (active()) this.error = EasUserMessages.fromError(e instanceof Error ? e.message : '',
        this.readOnly ? '暂时无法读取已选课程' : '暂时无法读取选课信息');
    } finally {
      if (active()) this.loading = false;
    }
  }

  private async loadSelected(session: EasSession, term: EasTermItem, active: () => boolean): Promise<void> {
    const periods: EasTimePeriodInDay[] = [];
    const rows = session.campus === EasCampus.WEIHAI ?
      await WeihaiSelectionReader.read(this.provider, session, term, active, periods) :
      await SelectedCourseReader.read(this.provider, session, term, active);
    if (!active()) return;
    const schedule = periods.length ? periods : isBenbuGraduate(session) ? BenbuGraduateData.schedule() :
      EasTimetableImporter.scheduleStructure(session.campus);
    this.tab = 2;
    this.selected = rows;
    this.preview = ShenzhenSelectionPreview.build(rows, undefined, schedule);
    this.loading = false;
    if (!this.preview.weeks.length) return;
    try {
      const start = await this.provider.getStartDate(session, term);
      if (active() && start) this.preview = ShenzhenSelectionPreview.build(rows, start, schedule);
    } catch (_) {
      // 没有校历的学期仍可按相对周次查看，不推算具体日期。
    }
  }

  private async loadDetails(id: number, session: EasSession, term: EasTermItem): Promise<void> {
    try {
      const filters = await this.provider.getShenzhenCatalogFilters(session, () => this.active(id));
      if (this.active(id)) this.filters = filters;
    } catch (_) {}
    if (!this.active(id)) return;
    try {
      const db = RdbHelper.getInstance();
      await db.init(this.getUIContext().getHostContext() as common.Context);
      const date = await EasTimetableImporter.loadStartDate(db, this.provider, session, term);
      if (this.active(id)) this.start = date.startTime;
    } catch (_) {}
    if (!this.active(id)) return;
    try {
      const schedule = await this.provider.getShenzhenScheduleStructure(session, term);
      if (this.active(id)) this.schedule = schedule;
    } catch (_) {}
    if (this.active(id) && !this.syncing) this.updateList();
  }

  private updateList(): void {
    this.plan = ShenzhenCoursePlan.forSelection(this.selected, this.list.courses, this.start, this.schedule);
    this.pending = this.list.courses.filter(row => this.plan.pendingKeys.includes(row.key));
    this.receipts = this.list.receipts.slice();
    // 正式同步只接受教务确认的课程。合并预览即使没有已选课也可单独显示。
    this.preview = ShenzhenSelectionPreview.build(this.selected, this.start, this.schedule);
    if (!this.pending.length || !this.selected.length) this.selectedOnly = false;
  }

  private displayedPreview(): ShenzhenSelectionPreview {
    return this.readOnly || this.selectedOnly ? this.preview : this.plan.preview;
  }

  private removeFromPreview(key: string): void {
    const row = this.pending.find(item => item.key === key);
    if (!row || this.readOnly || this.syncing || this.tab !== 2 || this.selectedOnly) return;
    if (this.list.pending(key)) {
      this.toast('请先在选课清单核对选课结果');
      return;
    }
    void this.toggle(row);
  }

  private apply(state: SelectionUpdate): void {
    if (state.updated) {
      this.selected = state.courses;
      const previous = this.pools[this.poolIndex]?.code;
      this.pools = state.pools;
      this.poolIndex = Math.max(0, this.pools.findIndex(item => item.code === previous));
      if (previous && this.pools[this.poolIndex]?.code !== previous) this.clearSearch();
    }
    this.updateList();
    this.toast(state.message);
  }

  private clearSearch(): void {
    this.searchId++;
    this.page = 0;
    this.results = [];
    this.availability = new ShenzhenSelectionAvailability();
    this.searching = false;
    this.more = false;
    this.hint = '';
  }

  private async search(append: boolean = false): Promise<void> {
    const session = this.session;
    const term = this.terms[this.termIndex];
    const pool = this.pools[this.poolIndex];
    if (!term || !session || !pool || this.working || (append && this.searching)) return;
    if (!append) this.clearSearch();
    const id = ++this.searchId;
    const active = (): boolean => this.alive && id === this.searchId;
    this.searching = true;
    this.hint = '';
    const query = new ShenzhenCatalogQuery();
    query.collegeID = this.filters.colleges[this.college - 1]?.code || '';
    query.campusID = this.filters.campuses[this.campus - 1]?.code || '';
    try {
      const result = await this.provider.getShenzhenCatalog(session, term, this.keyword, this.page + 1,
        pool.code, active, query);
      if (!active()) return;
      const rows = this.results.slice();
      const seen = new Set<string>(rows.map(row => row.key));
      for (const course of result.courses) {
        if (seen.has(course.key)) continue;
        seen.add(course.key);
        rows.push(course);
      }
      this.more = result.more && rows.length > this.results.length;
      this.results = rows;
      this.availability = result.availability;
      this.page++;
      if (!rows.length) this.hint = '该类别下没有匹配的课程，试试切换类别或筛选条件';
      if (!append && this.tab === 0) this.scroll.scrollToIndex(0);
    } catch (e) {
      if (active()) this.hint = EasUserMessages.fromError(e instanceof Error ? e.message : '', '课程查询失败，请重试');
    } finally {
      if (active()) this.searching = false;
    }
  }

  private async toggle(course: ShenzhenSelectedCourse): Promise<void> {
    if (this.working || this.syncing || !this.enrollment || this.isSelected(course)) return;
    const id = this.generation;
    this.working = '清单';
    try {
      const adding = !this.contains(course);
      if (adding && !course.selectionRequestID) await this.list.addPreviewOnly(course);
      else await this.list.toggle(course);
      if (this.active(id)) {
        this.selectedOnly = false;
        this.updateList();
        if (adding) {
          this.previewWeek = this.plan.preview.firstWeekFor([course.key]);
          this.previewList = !this.previewWeek;
        }
      }
    } catch (_) {
      if (this.active(id)) this.toast('未能更新清单，请先核对选课结果或重试');
    } finally {
      if (this.active(id)) this.working = '';
    }
  }

  private async refresh(key: string = ''): Promise<void> {
    if (this.working || this.syncing || this.loading) return;
    const client = this.enrollment;
    if (!client) {
      if (this.readOnly && this.terms[this.termIndex]) {
        await this.loadTerm(this.termIndex);
        return;
      }
      await this.open();
      return;
    }
    const id = this.generation;
    this.working = '核对中';
    this.clearSearch();
    try {
      const state = await client.refresh(() => this.active(id), key);
      if (this.active(id)) this.apply(state);
    } catch (_) {
      if (this.active(id)) this.toast('刷新失败，暂时无法核对已选状态');
    } finally {
      if (this.active(id)) {
        this.working = '';
        if (this.tab === 0) void this.search();
      }
    }
  }

  private async confirm(row: ShenzhenSelectedCourse): Promise<boolean> {
    if (!this.foreground || !this.alive) return false;
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '确认向教务提交选课？',
        message: EmptyClassroomDisplay.termName(this.terms[this.termIndex]) + '\n' +
          selectionCourseTitle(row) + '\n' + this.subtitle(row) + '\n' + (row.lines.join('\n') || '教务暂未公布上课时间'),
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '确认选课', color: HitaColors.primary }]
      });
      if (choice.index !== 1) return false;
      await this.checkAccount();
      return this.foreground && this.alive;
    } catch (_) {
      return false;
    }
  }

  private async enroll(row: ShenzhenSelectedCourse): Promise<void> {
    const client = this.enrollment;
    if (!client || this.working || row.previewOnly || this.tab !== 1 || this.isSelected(row)) return;
    const id = this.generation;
    this.working = '核对教学班';
    this.clearSearch();
    try {
      const state = await client.enroll(row, async (fresh: ShenzhenSelectedCourse): Promise<boolean> => {
        const ok = await this.confirm(fresh);
        if (this.active(id) && ok) this.working = '正在选课';
        return ok;
      }, () => this.active(id) && this.foreground && client === this.enrollment);
      if (this.active(id)) this.apply(state);
    } catch (_) {
      if (this.active(id)) {
        this.updateList();
        this.toast('未能核实选课结果，请刷新后核对');
      }
    } finally {
      if (this.active(id)) this.working = '';
    }
  }

  private changeTab(index: number): void {
    if (this.working || this.syncing || this.tab === index) return;
    if (index === 2) this.selectedOnly = false;
    this.tab = index;
    if (index === 0 && !this.page && !this.searching) void this.search();
  }

  private isSelected(row: ShenzhenSelectedCourse): boolean {
    return this.selected.some(item => item.key === row.key);
  }

  private contains(row: ShenzhenSelectedCourse): boolean {
    return this.pending.some(item => item.key === row.key);
  }

  private subtitle(row: ShenzhenSelectedCourse, compact: boolean = false): string {
    return [row.code, compact && row.section.length > 28 ? '' : row.section, row.teacher,
      row.credits ? row.credits.toString() + ' 学分' : '', row.natureName]
      .filter((s: string) => !!s).join(' · ');
  }

  private async showSection(row: ShenzhenSelectedCourse): Promise<void> {
    try {
      await this.getUIContext().getPromptAction().showDialog({
        title: selectionCourseTitle(row), message: row.section,
        buttons: [{ text: '关闭', color: HitaColors.primary }]
      });
    } catch (_) {}
  }

  private totalCredits(): string {
    const credits = ShenzhenCoursePlan.estimatedCredits(this.pending);
    const total = ShenzhenCoursePlan.estimatedCredits(this.plan.preview.courses);
    return '预选 ' + this.pending.length.toString() + ' 个班' + (credits === undefined ? '' : ' · ' + credits.toString() + ' 学分') +
      (this.tab === 1 && total !== undefined && this.selected.length ? '　预计共 ' + total.toString() + ' 学分' : '');
  }

  private conflictText(key: string): string {
    const rows = this.plan.preview.courses;
    const course = rows.find(row => row.key === key);
    if (!course) return '';
    const byClass = new Map<string, string[]>();
    for (const conflict of this.plan.conflicts) {
      if (!conflict.keys.includes(key)) continue;
      const otherKey = conflict.keys.find(id => id !== key);
      if (!otherKey) continue;
      const times = byClass.get(otherKey) || [];
      times.push(conflict.detail());
      byClass.set(otherKey, times);
    }
    const lines: string[] = [];
    byClass.forEach((times: string[], otherKey: string) => {
      const other = rows.find(row => row.key === otherKey);
      if (!other) return;
      let label = selectionCourseTitle(other);
      if (label === selectionCourseTitle(course)) {
        label = other.teacher && course.teacher !== other.teacher ? other.teacher + '的教学班' :
          other.section && other.section.length <= 12 ? other.section : '同课其他教学班';
      }
      lines.push('与' + label + '冲突\n' + times.join('\n'));
    });
    return lines.join('\n');
  }

  private groupClosed(): boolean {
    const pool = this.pools[this.poolIndex];
    return !!pool && (ShenzhenCourseSubmission.closed(pool) || ShenzhenCourseSubmission.closed(this.availability));
  }

  private inlineReceipt(row: ShenzhenSelectedCourse): SelectionReceipt | undefined {
    return this.receipts.find(item => item.key === row.key && item.status !== 'verified');
  }

  private catalogLabel(row: ShenzhenSelectedCourse): string {
    if (this.isSelected(row)) return '已选';
    if (this.contains(row)) return '已加入';
    if (!row.selectionRequestID || !row.selectionModeID) return '仅预览';
    return '加入清单';
  }

  private showWindow(): string {
    const pool = this.pools[this.poolIndex];
    if (!pool) return '';
    const begin = this.availability.startsAt || pool.startsAt;
    const end = this.availability.endsAt || pool.endsAt;
    const dates = [begin, end].filter((s: string) => !!s).map((s: string) =>
      s.replace(/^\d{4}-(\d{2}-\d{2})[ T](\d{2}:\d{2})(?::\d\d)?$/, '$1 $2')).join(' 至 ');
    const title = this.groupClosed() ? '当前未开放选课' : dates ? '选课时间' : '';
    return [title, dates].filter((s: string) => !!s).join(' · ');
  }

  private receiptTime(time: number): string {
    const t = new Date(time);
    return (t.getMonth() + 1).toString() + '月' + t.getDate().toString() + '日 ' +
      t.getHours().toString().padStart(2, '0') + ':' + t.getMinutes().toString().padStart(2, '0');
  }

  @Builder
  private header() {
    ImmersiveHeader({ barHeight: HitaDesign.headerHeight }) {
      Row({ space: HitaDesign.spaceXs }) {
        HeaderBackButton({ onBack: () => this.back() })
        Text(this.showingHistory ? '提交记录' : this.readOnly ? '查看已选课程' : '选课')
          .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1)
        if (this.hasAccount && !this.showingHistory) {
          HeaderActionButton({ label: '刷新', disabled: !!this.working || this.syncing || this.loading,
            onTap: () => { void this.refresh(); } })
        }
      }.width('100%').height(HitaDesign.headerHeight)
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    }
  }

  @Builder
  private filtersRow() {
    if (this.pools.length) {
      Row({ space: HitaDesign.spaceXs }) {
        Select(this.pools.map((pool: ShenzhenSelectionPool): SelectOption => ({ value: pool.name })))
          .selected(this.poolIndex).value(this.pools[this.poolIndex]?.name || '课程类别').layoutWeight(2)
          .font({ size: HitaDesign.caption, weight: FontWeight.Medium }).fontColor(HitaColors.primary)
          .accessibilityText('课程类别，' + (this.pools[this.poolIndex]?.name || ''))
          .onSelect((index: number) => {
            if (this.poolIndex === index || this.working) return;
            this.poolIndex = index;
            this.college = 0;
            this.campus = 0;
            this.keyword = '';
            void this.search();
          })
        if (this.filters.colleges.length) {
          Select([{ value: '全部院系' } as SelectOption].concat(this.filters.colleges.map(
            (item: ShenzhenSelectionPool): SelectOption => ({ value: item.name }))))
            .selected(this.college).value(this.filters.colleges[this.college - 1]?.name || '院系')
            .layoutWeight(1).font({ size: HitaDesign.caption }).accessibilityText('开课院系')
            .onSelect((index: number) => { this.college = index; void this.search(); })
        }
        if (this.filters.campuses.length > 1) {
          Select([{ value: '全部校区' } as SelectOption].concat(this.filters.campuses.map(
            (item: ShenzhenSelectionPool): SelectOption => ({ value: item.name }))))
            .selected(this.campus).value(this.filters.campuses[this.campus - 1]?.name || '校区')
            .layoutWeight(1).font({ size: HitaDesign.caption }).accessibilityText('开课校区')
            .onSelect((index: number) => { this.campus = index; void this.search(); })
        }
      }.width('100%').enabled(!this.working)
      Row({ space: HitaDesign.spaceXs }) {
        Search({ value: this.keyword, placeholder: '搜索课程名称或课号' })
          .layoutWeight(1).height(HitaDesign.minTouchTarget).backgroundColor($r('app.color.hita_surface'))
          .fontColor(HitaColors.onSurface).onChange((v: string) => {
            this.keyword = v;
            this.clearSearch();
            if (!v.trim()) void this.search();
          })
          .onSubmit(() => { void this.search(); })
        HitaButton({ label: '查询', fitContent: true, disabled: this.searching,
          buttonHeight: HitaDesign.controlHeight, onTap: () => { void this.search(); } })
      }.width('100%').enabled(!this.working)
      if (this.showWindow()) {
        Text(this.showWindow()).fontSize(HitaDesign.caption).width('100%')
          .fontColor(this.groupClosed() ? $r('app.color.hita_warning') : HitaColors.onSurfaceVariant)
      }
    }
  }

  @Builder
  private classAction(row: ShenzhenSelectedCourse) {
    if (this.tab === 0) {
      if (this.isSelected(row) || !row.selectionModeID || this.list.pending(row.key)) {
        HitaTag({ text: this.catalogLabel(row), tone: this.isSelected(row) ? HitaTagTone.SUCCESS :
          this.contains(row) ? HitaTagTone.BRAND : HitaTagTone.NEUTRAL })
      } else {
        HitaButton({ label: this.contains(row) ? '移出清单' : row.selectionRequestID ? '加入清单' : '加入预览',
          fitContent: true, variant: this.contains(row) ? HitaButtonVariant.NEUTRAL : HitaButtonVariant.SECONDARY,
          disabled: !!this.working, buttonHeight: HitaDesign.compactControlHeight,
          onTap: () => { void this.toggle(row); } })
      }
    } else if (this.tab === 1) {
      Row({ space: HitaDesign.spaceXs }) {
        if (this.list.pending(row.key)) {
          HitaButton({ label: '核对', disabled: !!this.working, fitContent: true,
            buttonHeight: HitaDesign.compactControlHeight, onTap: () => { void this.refresh(row.key); } })
        } else {
          HitaButton({ label: '移出', disabled: !!this.working, fitContent: true, variant: HitaButtonVariant.NEUTRAL,
            buttonHeight: HitaDesign.compactControlHeight, onTap: () => { void this.toggle(row); } })
          if (row.previewOnly) {
            HitaTag({ text: '仅预览', tone: HitaTagTone.NEUTRAL })
          } else {
            HitaButton({ label: '选课', disabled: !!this.working, fitContent: true,
              buttonHeight: HitaDesign.compactControlHeight, onTap: () => { void this.enroll(row); } })
          }
        }
      }
    }
  }

  @Builder
  private classCard(row: ShenzhenSelectedCourse) {
    Column({ space: HitaDesign.spaceXs }) {
      Row({ space: HitaDesign.spaceXs }) {
        Text(selectionCourseTitle(row)).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
          .fontColor(HitaColors.onSurface).layoutWeight(1)
        if (this.tab === 0) {
          this.classAction(row)
        }
      }.width('100%')
      if (this.subtitle(row, true)) {
        Text(this.subtitle(row, true)).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      if (row.section.length > 28) {
        Text(row.section).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          .onClick(() => { void this.showSection(row); })
      }
      Text(row.lines.join('\n') || '暂未公布排课时间').fontSize(HitaDesign.caption)
        .fontColor(row.lines.length ? HitaColors.onSurface : HitaColors.onSurfaceVariant)
      if (this.tab === 0 && (row.capacity >= 0 || row.selectedCount >= 0 || ShenzhenCourseSubmission.closed(row))) {
        Row({ space: HitaDesign.spaceXs }) {
          if (row.capacity >= 0 || row.selectedCount >= 0) {
            Text((row.selectedCount >= 0 ? '已选 ' + row.selectedCount.toString() : '') +
              (row.capacity >= 0 ? '  容量 ' + row.capacity.toString() : '')).fontSize(HitaDesign.caption)
              .fontColor(HitaColors.onSurfaceVariant)
          }
          if (ShenzhenCourseSubmission.closed(row)) {
            HitaTag({ text: '未开放', tone: HitaTagTone.NEUTRAL })
          }
        }
      }
      if (this.tab === 1) {
        if (this.plan.conflictKeys.includes(row.key)) {
          Text(this.conflictText(row.key)).fontSize(HitaDesign.caption).fontColor(HitaColors.error)
        }
        if (this.inlineReceipt(row)) {
          Text(receiptTitle(this.inlineReceipt(row)!.status) +
            (this.inlineReceipt(row)!.message ? ' · ' + this.inlineReceipt(row)!.message : ''))
            .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_warning'))
        }
        Row() {
          if (row.lines.length && this.plan.preview.incomplete.includes(row.key)) {
            Text('排课待确认').fontSize(HitaDesign.caption).fontColor($r('app.color.hita_warning'))
          }
          Blank()
          this.classAction(row)
        }.width('100%')
      }
    }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
    .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private termBar() {
    Row({ space: HitaDesign.spaceXs }) {
      Select(this.terms.map((term: EasTermItem): SelectOption => ({ value: EmptyClassroomDisplay.termName(term) })))
        .selected(this.termIndex).value(this.terms[this.termIndex] ?
          EmptyClassroomDisplay.termName(this.terms[this.termIndex]) : '选择学期')
        .layoutWeight(1).font({ size: HitaDesign.body, weight: FontWeight.Medium })
        .onSelect((index: number) => {
          if (this.termIndex !== index && !this.syncing) void this.loadTerm(index);
        })
      if (this.readOnly && this.nextIndex === this.termIndex && this.nextIndex >= 0) {
        HitaTag({ text: '下学期' })
      } else if (!this.readOnly && this.tab === 1) {
        HeaderActionButton({ label: '提交记录', materialEnabled: false, disabled: this.loading || !!this.error,
          onTap: () => { this.showingHistory = true; } })
      } else if (!this.readOnly && this.tab === 2 && this.pending.length && this.selected.length) {
        HeaderActionButton({ label: this.selectedOnly ? '显示全部' : '仅看已选', materialEnabled: false,
          onTap: () => { this.selectedOnly = !this.selectedOnly; } })
      }
    }.width('100%').enabled(!this.working && !this.syncing)
  }

  @Builder
  private history() {
    if (this.receipts.length) {
      List({ space: HitaDesign.gap }) {
        ForEach(this.receipts, (item: SelectionReceipt) => {
          ListItem() {
            Column({ space: HitaDesign.spaceXs }) {
              Row({ space: HitaDesign.spaceXs }) {
                Text(item.name).fontSize(HitaDesign.body).fontColor(HitaColors.onSurface)
                  .fontWeight(FontWeight.Medium).layoutWeight(1)
                HitaTag({ text: receiptTitle(item.status), tone: item.status === 'verified' ?
                  HitaTagTone.SUCCESS : item.status === 'rejected' ? HitaTagTone.DANGER : HitaTagTone.NEUTRAL })
              }.width('100%')
              Text(item.section).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              if (item.message) {
                Text(item.message).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface)
              }
              Row() {
                Text(this.receiptTime(item.time)).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                Blank()
                if (needsCheck(item)) {
                  HitaButton({ label: '核对', fitContent: true, disabled: !!this.working,
                    buttonHeight: HitaDesign.compactControlHeight, onTap: () => { void this.refresh(item.key); } })
                }
              }.width('100%')
            }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
            .backgroundColor($r('app.color.hita_surface')).borderRadius(HitaDesign.cardRadius)
          }
        }, (item: SelectionReceipt) => JSON.stringify(item))
      }.layoutWeight(1).width('100%').contentEndOffset(this.bottom + HitaDesign.inset)
    } else {
      this.empty('本学期暂无选课提交记录')
    }
  }

  @Builder
  private empty(message: string) {
    Column({ space: HitaDesign.spaceMd }) {
      if (this.loading) {
        LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
      }
      Text(message).fontSize(HitaDesign.body).textAlign(TextAlign.Center).fontColor(HitaColors.onSurfaceVariant)
      if (this.error && this.termIndex >= 0) {
        HitaButton({ label: '重新加载', fitContent: true, onTap: () => { void this.refresh(); } })
      } else if (!this.readOnly && !this.showingHistory && this.tab !== 0 && !this.error && !this.loading) {
        HitaButton({ label: '浏览可选课程', fitContent: true, onTap: () => this.changeTab(0) })
      }
    }.width('100%').layoutWeight(1).justifyContent(FlexAlign.Center).padding(HitaDesign.inset)
  }

  @Builder
  private shopping() {
    if (this.tab === 0) {
      this.filtersRow()
    }
    if (this.tab === 1 && !this.pending.length) {
      this.empty('选课清单为空，在可选课程中加入教学班后，可在这里逐门选课')
    } else if (this.tab === 0 && !this.pools.length) {
      this.empty('教务暂未提供本学期的选课类别')
    } else {
      if (this.working && this.working !== '清单') {
        Text(this.working + '…').fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
      }
      List({ scroller: this.scroll, space: HitaDesign.spaceSm }) {
        ForEach(selectionGroups(this.tab === 0 ? this.results : this.pending,
          this.tab === 0 ? this.pools[this.poolIndex]?.name || '可选课程' : '待选课程'), (group: SelectionGroup) => {
          ListItem() {
            Row({ space: HitaDesign.spaceXs }) {
              Text(group.name).fontWeight(FontWeight.Medium).fontSize(HitaDesign.body)
                .fontColor(HitaColors.onSurface).layoutWeight(1)
              Text(group.courses.length.toString() + ' 个教学班').fontSize(HitaDesign.caption)
                .fontColor(HitaColors.onSurfaceVariant)
            }.width('100%').margin({ top: HitaDesign.spaceXs })
          }
          ForEach(group.courses, (row: ShenzhenSelectedCourse) => {
            ListItem() {
              this.classCard(row)
            }
          }, (row: ShenzhenSelectedCourse) => this.tab.toString() + row.key + ':' + row.sportsProject + ':' + this.contains(row).toString() +
            this.isSelected(row).toString() + (this.inlineReceipt(row)?.status || ''))
        }, (group: SelectionGroup) => this.tab.toString() + group.name + group.courses.length.toString())
        if (this.tab === 0 && this.searching) {
          ListItem() {
            Row() {
              LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
            }.width('100%').justifyContent(FlexAlign.Center)
          }
        } else if (this.tab === 0 && this.hint) {
          ListItem() {
            Text(this.hint).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
              .textAlign(TextAlign.Center).width('100%').padding(HitaDesign.inset)
          }
        }
        if (this.tab === 0 && this.more && !this.searching) {
          ListItem() {
            HitaButton({ label: '加载更多', variant: HitaButtonVariant.SECONDARY, onTap: () => { void this.search(true); } })
          }
        }
      }.layoutWeight(1).width('100%').contentEndOffset(HitaDesign.inset + (this.pending.length ? 0 : this.bottom))
      if (this.pending.length) {
        Row({ space: HitaDesign.spaceXs }) {
          Text(this.totalCredits()).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).layoutWeight(1)
          if (this.tab === 0) {
            HitaButton({ label: '查看清单', fitContent: true, buttonHeight: HitaDesign.controlHeight,
              onTap: () => this.changeTab(1) })
          }
        }.width('100%').margin({ bottom: this.bottom + HitaDesign.spaceXs })
      }
    }
  }

  @Builder
  private courseView() {
    if (this.session?.campus === EasCampus.BENBU) {
      Text('按教务个人课表展示，未排课的课程可能暂不可见')
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).width('100%')
        .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    }
    if (!this.displayedPreview().courses.length) {
      this.empty(!this.readOnly ? '该学期暂无已选或预选课程' : this.session && !isWeihaiGraduate(this.session) ?
        '教务暂未返回该学期的个人课表' : '该学期暂无已选课程')
    } else {
      ForEach([this.displayedPreview()], (value: ShenzhenSelectionPreview) => {
        Column() {
          ShenzhenSelectionPanel({
            providedPreview: value, providedSession: this.session, selectedTerm: this.terms[this.termIndex],
            pendingKeys: this.selectedOnly ? [] : this.plan.pendingKeys,
            conflictKeys: this.selectedOnly ? [] : this.plan.conflictKeys,
            initialWeek: this.previewWeek, initialList: this.previewList,
            onViewChange: (week: number, list: boolean) => {
              this.previewWeek = week;
              this.previewList = list;
            },
            onRemove: (key: string) => this.removeFromPreview(key),
            conflictText: (key: string) => this.selectedOnly ? '' : this.conflictText(key),
            timetableId: this.timetableId, onBusy: (busy: boolean) => { this.syncing = busy; }
          })
        }.width('100%').layoutWeight(1)
      }, (value: ShenzhenSelectionPreview) => value.table.id)
    }
  }

  @Builder
  private mainContent() {
    this.header()
    Column({ space: HitaDesign.spaceSm }) {
      if (this.terms.length && !this.showingHistory) {
        this.termBar()
      }
      if (this.loading || this.error) {
        this.empty(this.error || '正在读取教务课程…')
      } else if (this.showingHistory) {
        this.history()
      } else if (!this.readOnly) {
        CourseModeSegment({ labels: TABS, selectedIndex: this.tab,
          onSelect: (index: number) => { if (!this.syncing) this.changeTab(index); } })
        if (this.tab !== 2) {
          this.shopping()
        }
      }
    }.width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
    .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    .layoutWeight(this.showingHistory || this.loading || !!this.error || this.tab !== 2 ? 1 : 0)
    if (!this.loading && !this.error && this.tab === 2 && !this.showingHistory) {
      this.courseView()
    }
  }

  build() {
    Column() {
      this.mainContent()
    }.width('100%').height('100%').padding({ top: this.top })
    .backgroundColor($r('app.color.hita_page'))
  }
}

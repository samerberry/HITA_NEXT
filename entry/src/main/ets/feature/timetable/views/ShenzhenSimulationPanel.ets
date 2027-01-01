import { common } from '@kit.AbilityKit';
import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { HitaButton, HitaButtonVariant } from '../../../common/components/HitaButton';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { EasTimePeriodInDay } from '../../../common/model/timetable/TimetableModels';
import { CompatibleLightModifier } from '../../../common/theme/CompatibleLightModifier';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK } from '../../../common/theme/StatusBarInset';
import { EasApiClient } from '../../eas/EasApiClient';
import { EasDataProvider } from '../../eas/EasDataProvider';
import { EasCampus, EasSession } from '../../eas/EasSession';
import { EmptyClassroomDisplay } from '../../eas/classroom/EmptyClassroomDisplay';
import { EasAcademicCalendar } from '../../eas/data/EasAcademicCalendar';
import { ShenzhenSelectionPool } from '../../eas/data/ShenzhenCourseCatalog';
import { ShenzhenPlanTerm } from '../../eas/data/ShenzhenLocalPlan';
import {
  PLAN_DAYS, PLAN_LABELS, PlanConflict, planCourseCopy, planMeeting, ShenzhenCoursePlan
} from '../../eas/data/ShenzhenCoursePlan';
import { ShenzhenPlanStore } from '../../eas/data/ShenzhenPlanStore';
import { SelectionGroup, selectionGroups } from '../../eas/data/ShenzhenSelectionList';
import { ShenzhenSelectedCourse } from '../../eas/data/ShenzhenWebTimetableParser';
import { EasTermItem } from '../../eas/model/EasModels';
import { CourseModeSegment } from './CourseModeSegment';
import { SelectionWeekGrid } from './SelectionWeekGrid';

const BAR: number = HitaDesign.minTouchTarget + HitaDesign.spaceXs;

/** 只读教务、独立本地草稿，返回选课预览时丢弃本页的展示对象。 */
@Component
export struct ShenzhenSimulationPanel {
  @Prop visible: boolean = true;
  session: EasSession = new EasSession();
  term: EasTermItem = new EasTermItem();
  start: number = 0;
  schedule: EasTimePeriodInDay[] = [];
  selected: ShenzhenSelectedCourse[] = [];
  pendingCourses: ShenzhenSelectedCourse[] = [];
  pools: ShenzhenSelectionPool[] = [];
  localTerms: ShenzhenPlanTerm[] = [];
  localIndex: number = 0;
  onSelectTerm: (index: number) => void = () => {};
  selectedUnavailable: boolean = false;
  onBackReady: (handler: () => boolean) => void = () => {};
  onClose: () => void = () => {};
  @StorageProp('hita_nav_bar_vp') private inset: number = NAV_BAR_INSET_FALLBACK;
  @State private plans: ShenzhenCoursePlan[] = [];
  @State private planIndex: number = 0;
  @State private view: string = 'plan';
  @State private notice: string = '';
  @State private busy: boolean = false;
  @State private week: number = 1;
  @State private query: string = '';
  @State private poolIndex: number = 0;
  @State private results: ShenzhenSelectedCourse[] = [];
  @State private searching: boolean = false;
  @State private hasMore: boolean = false;
  @State private hint: string = '';
  @State private name: string = '';
  @State private code: string = '';
  @State private credits: string = '';
  @State private teacher: string = '';
  @State private place: string = '';
  @State private weeks: string = '1-16';
  @State private day: number = 1;
  @State private first: number = 1;
  @State private last: number = 2;
  @State private extraMeetings: string[] = [];
  @State private replacing: string = '';
  private store: ShenzhenPlanStore = new ShenzhenPlanStore();
  private active: boolean = false;
  private searchId: number = 0;
  private page: number = 0;

  aboutToAppear(): void {
    this.active = true;
    this.onBackReady(() => this.back());
    void this.load();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.searchId++;
  }

  private back(): boolean {
    if (!this.active || this.view === 'plan') return false;
    this.resetSearch();
    this.view = 'plan';
    return true;
  }

  private buildPlan(courses: ShenzhenSelectedCourse[]): ShenzhenCoursePlan {
    const monday = EasAcademicCalendar.matchesTerm(this.start, this.term) ? this.start : 0;
    return ShenzhenCoursePlan.build(courses, monday, this.schedule);
  }

  private async load(): Promise<void> {
    const values: ShenzhenCoursePlan[] = [];
    try {
      await this.store.init(this.getUIContext().getHostContext() as common.Context, this.session, this.term);
    } catch (_) {}
    for (let index = 0; index < PLAN_LABELS.length; index++) {
      let rows: ShenzhenSelectedCourse[] | undefined;
      try {
        rows = await this.store.read(index);
      } catch (_) {
        this.notice = '本地方案读取不完整';
      }
      if (!this.active) return;
      values.push(this.buildPlan(rows ?? this.selected));
    }
    if (!this.store.ready()) this.notice = '本次模拟仅在当前页面保留';
    this.plans = values;
  }

  private current(): ShenzhenCoursePlan {
    return this.plans[this.planIndex];
  }

  private async change(rows: ShenzhenSelectedCourse[]): Promise<void> {
    if (this.busy || !this.active || !this.visible) return;
    const index = this.planIndex;
    const next = this.buildPlan(rows);
    this.busy = true;
    try {
      if (this.store.ready()) {
        await this.store.write(index, next.preview.courses);
        this.notice = '';
      }
    } catch (_) {
      this.notice = '未能保存到本机，当前方案仍可试排';
    } finally {
      this.busy = false;
    }
    if (!this.active || !this.visible) return;
    const updated = this.plans.slice();
    updated[index] = next;
    this.plans = updated;
    this.back();
  }

  private async replacePlan(rows: ShenzhenSelectedCourse[], title: string): Promise<void> {
    if (this.busy || !this.active || !this.visible || !this.current()) return;
    const index = this.planIndex;
    const original = this.current();
    if (original.preview.courses.length) {
      try {
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title: title, message: '将替换' + PLAN_LABELS[index] + ' 的本地试排内容。',
          buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '继续', color: HitaColors.primary }]
        });
        if (choice.index !== 1 || this.planIndex !== index || this.current() !== original) return;
      } catch (_) { return; }
    }
    await this.change(rows);
  }

  private canUseSelectionList(): boolean {
    return this.session.campus === EasCampus.SHENZHEN && !this.session.demoMode &&
      !this.localTerms.length && !this.selectedUnavailable && this.pendingCourses.length > 0;
  }

  private async useSelectionList(): Promise<void> {
    if (!this.canUseSelectionList()) return;
    const courses = new Map<string, ShenzhenSelectedCourse>();
    for (const course of this.selected.concat(this.pendingCourses)) {
      if (course.key && !courses.has(course.key)) courses.set(course.key, course);
    }
    if (courses.size) await this.replacePlan(Array.from(courses.values()), '从选课清单试排');
  }

  private async add(course: ShenzhenSelectedCourse): Promise<void> {
    if (this.busy) return;
    const old = this.current().replacement(course);
    const target = this.replacing || old?.key || '';
    if (!this.replacing && old && old.key !== course.key) {
      try {
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title: '更换教学班', message: '用新教学班替换方案中的“' + old.name + '”吗？',
          buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '换班', color: HitaColors.primary }]
        });
        if (choice.index !== 1) return;
      } catch (_) { return; }
    }
    try {
      await this.change(this.current().adding(course, target));
    } catch (e) {
      this.toast(e instanceof Error ? e.message : '暂时无法加入方案');
    }
  }

  private toast(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message: message }); } catch (_) {}
  }

  private resetSearch(): void {
    this.searchId++;
    this.results = [];
    this.page = 0;
    this.hasMore = false;
    this.searching = false;
    this.hint = '';
  }

  private canBrowseCatalog(): boolean {
    return this.session.campus === EasCampus.SHENZHEN && !this.session.demoMode &&
      !this.session.loginExpired && this.session.isLogin();
  }

  private openCatalog(course?: ShenzhenSelectedCourse): void {
    if (!this.canBrowseCatalog() || !this.active || !this.visible) return;
    this.resetSearch();
    const matching = this.pools.findIndex(item => item.name === course?.selectionModeName);
    this.poolIndex = Math.max(0, matching);
    this.query = course?.code || course?.name || '';
    this.replacing = course?.key || '';
    this.view = 'catalog';
    void this.search();
  }

  private async search(more: boolean = false): Promise<void> {
    if (!this.canBrowseCatalog() || !this.active || this.searching || !this.visible || this.view !== 'catalog') return;
    if (!more) this.resetSearch();
    const id = ++this.searchId;
    const active = (): boolean => this.active && this.visible && this.searchId === id && this.canBrowseCatalog();
    this.searching = true;
    this.hint = '';
    try {
      const provider = new EasDataProvider(new EasApiClient());
      const pool = this.pools[this.poolIndex];
      const data = await provider.getShenzhenCatalog(this.session, this.term, this.query, this.page + 1,
        pool?.code || '', active);
      if (!active()) return;
      const rows = this.results.slice();
      const seen = new Set<string>(rows.map(item => item.key));
      for (const course of data.courses) {
        if (seen.has(course.key)) continue;
        seen.add(course.key);
        const copy = planCourseCopy(course);
        if (!copy.selectionModeName && pool) copy.selectionModeName = pool.name;
        rows.push(copy);
      }
      this.hasMore = data.more && rows.length > this.results.length;
      this.results = rows;
      this.page++;
      if (!rows.length) this.hint = '没有找到教学班，可换个关键词或手动添加';
    } catch (_) {
      if (active()) this.hint = '暂时无法获取教学班，可重试或手动添加';
    } finally {
      if (this.active && this.searchId === id) this.searching = false;
    }
  }

  private manual(course?: ShenzhenSelectedCourse): void {
    this.resetSearch();
    this.replacing = course?.key || '';
    this.name = course?.name || '';
    this.code = course?.code || '';
    this.teacher = course?.teacher || '';
    this.credits = course?.credits ? course.credits.toString() : '';
    this.place = '';
    this.weeks = '1-16';
    this.day = 1;
    this.first = 1;
    this.last = Math.min(2, this.current().preview.table.scheduleStructure.length);
    this.extraMeetings = [];
    this.view = 'manual';
  }

  private submitManual(another: boolean): void {
    const course = new ShenzhenSelectedCourse();
    course.key = 'manual-' + Date.now().toString();
    course.name = this.name.trim();
    course.teacher = this.teacher.trim();
    course.code = this.code.trim();
    course.credits = Number(this.credits.trim() || '0');
    if (!another && !course.name) { this.toast('请填写课程名称'); return; }
    if (!Number.isFinite(course.credits) || course.credits < 0) { this.toast('请检查学分'); return; }
    if (this.last < this.first) { this.toast('结束节次不能早于开始节次'); return; }
    const line = planMeeting(this.weeks, this.day, this.first, this.last, this.place);
    course.lines = this.extraMeetings.includes(line) ? this.extraMeetings.slice() : this.extraMeetings.concat([line]);
    if (this.buildPlan([course]).preview.incomplete.length) {
      this.toast('请检查周次，例如 1-16、1-16单 或 1,3,5');
      return;
    }
    if (another) this.extraMeetings = course.lines;
    else void this.add(course);
  }

  private async options(course: ShenzhenSelectedCourse): Promise<void> {
    if (this.busy) return;
    try {
      const browse = this.canBrowseCatalog();
      const choice = await this.getUIContext().getPromptAction().showActionMenu({
        title: course.name,
        buttons: browse ? [
          { text: '查询其他班', color: HitaColors.primary },
          { text: '手动换班', color: HitaColors.primary },
          { text: '从方案移除', color: HitaColors.error }
        ] : [
          { text: '手动换班', color: HitaColors.primary },
          { text: '从方案移除', color: HitaColors.error }
        ]
      });
      if (!this.active || !this.visible) return;
      const action = browse ? choice.index : choice.index + 1;
      if (action === 0) this.openCatalog(course);
      else if (action === 1) this.manual(course);
      else if (action === 2) await this.change(this.current().preview.courses.filter(item => item.key !== course.key));
    } catch (_) {}
  }

  private title(): string {
    if (this.view === 'compare') return '方案对比';
    if (this.view === 'catalog') return this.replacing ? '查询其他班' : '查询教学班';
    if (this.view === 'manual') return this.replacing ? '手动换班' : '手动添加';
    if (this.view === 'grid') return PLAN_LABELS[this.planIndex];
    return '选课模拟';
  }

  private blocked(course: ShenzhenSelectedCourse): boolean {
    return this.current().preview.courses.some(item => item.key === course.key);
  }

  private periods(): SelectOption[] {
    return this.current().preview.table.scheduleStructure.map((_item: EasTimePeriodInDay, i: number): SelectOption =>
      ({ value: (i + 1).toString() + ' 节' }));
  }

  @Builder
  private header() {
    ImmersiveHeader({ barHeight: BAR, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
      Row({ space: HitaDesign.spaceXs }) {
        HeaderBackButton({ onBack: () => this.onClose() })
        Column() {
          Text(this.title()).fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor(HitaColors.onSurface).maxLines(1).minFontSize(HitaDesign.body).maxFontSize(HitaDesign.title)
          if (!this.localTerms.length || this.view !== 'plan') {
            Text(EmptyClassroomDisplay.termName(this.term)).fontSize(HitaDesign.label)
              .fontColor(HitaColors.onSurfaceVariant).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        if (this.view === 'plan' && this.plans.length) {
          HeaderActionButton({ label: '对比', disabled: this.busy, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { this.view = 'compare'; } })
          HeaderActionButton({ label: '周表', disabled: this.busy || !this.current().preview.events.length,
            materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { this.week = 1; this.view = 'grid'; } })
        } else if (this.view === 'manual') {
          HeaderActionButton({ label: this.replacing ? '确认换班' : '加入方案', disabled: this.busy,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.submitManual(false) })
        } else if (this.view === 'catalog') {
          HeaderActionButton({ label: '手动添加', disabled: this.busy,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => {
              this.manual(this.current().preview.courses.find(item => item.key === this.replacing));
            } })
        } else if (this.view === 'grid') {
          Select(this.current().preview.weeks.map((week: number): SelectOption => ({ value: '第 ' + week.toString() + ' 周' })))
            .selected(this.week - 1).value('第 ' + this.week.toString() + ' 周')
            .onSelect((index: number) => { this.week = index + 1; })
        }
      }.width('100%').height(BAR).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    }
  }

  @Builder
  private metric(value: number, label: string, alarm: boolean = false) {
    Column({ space: HitaDesign.space2xs }) {
      Text(value.toString()).fontWeight(FontWeight.Medium).fontSize(HitaDesign.title)
        .fontColor(alarm && value ? HitaColors.error : HitaColors.onSurface)
      Text(label).fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
    }.layoutWeight(1)
  }

  @Builder
  private stats(plan: ShenzhenCoursePlan, index: number) {
    Column({ space: HitaDesign.spaceSm }) {
      Row() {
        Text((this.view === 'compare' ? PLAN_LABELS[index] + ' · ' : '') + plan.preview.courses.length.toString() + ' 门课')
          .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
        Blank()
        if (this.view === 'compare' && this.planIndex === index) {
          Text('当前方案').fontSize(HitaDesign.label).fontColor(HitaColors.primary)
        } else if (this.view !== 'compare') {
          Text('本地试排').fontSize(HitaDesign.label).fontColor(HitaColors.onSurfaceVariant)
        }
      }.width('100%')
      Row() {
        this.metric(plan.preview.credits, '学分')
        this.metric(plan.mornings, '早八天数')
        this.metric(plan.gaps, '空档节数')
        this.metric(plan.conflicts.length, '冲突组数', true)
      }.width('100%')
      if (plan.preview.incomplete.length) {
        Text(plan.preview.incomplete.length.toString() + ' 门课的时间待核对，未计入时段统计')
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_warning'))
      }
      ForEach(plan.conflicts, (item: PlanConflict) => {
        Column({ space: HitaDesign.space2xs }) {
          Text(item.names).fontSize(HitaDesign.caption).fontColor(HitaColors.error)
          Text(item.detail()).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }.alignItems(HorizontalAlign.Start)
      })
      if (this.view === 'compare' && this.planIndex !== index) {
        Row({ space: HitaDesign.spaceXs }) {
          HitaButton({ label: '切换方案', variant: HitaButtonVariant.SECONDARY, buttonHeight: HitaDesign.compactControlHeight,
            disabled: this.busy, onTap: () => { this.planIndex = index; this.back(); } }).layoutWeight(1)
          HitaButton({ label: '复制到当前', variant: HitaButtonVariant.NEUTRAL, buttonHeight: HitaDesign.compactControlHeight,
            disabled: this.busy, onTap: () => { void this.replacePlan(plan.preview.courses, '复制' + PLAN_LABELS[index]); } })
            .layoutWeight(1)
        }.width('100%')
      }
    }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
    .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
    .borderRadius(HitaDesign.cardRadius).attributeModifier(new CompatibleLightModifier(HitaDesign.cardRadius))
  }

  @Builder
  private courseRow(course: ShenzhenSelectedCourse, catalog: boolean) {
    Column({ space: HitaDesign.spaceXs }) {
      Row({ space: HitaDesign.spaceXs }) {
        Text(course.name).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
          .layoutWeight(1)
        Text(catalog ? (this.blocked(course) ? '已加入' : this.replacing || this.current().replacement(course) ? '换班' : '加入') :
          '换班 / 移除').fontSize(HitaDesign.caption).fontColor(catalog && this.blocked(course) ?
          HitaColors.onSurfaceVariant : HitaColors.primary)
      }.width('100%')
      Text([course.code, course.section, course.teacher, course.credits ? course.credits.toString() + ' 学分' : '']
        .filter((value: string) => !!value).join(' · ')).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      Text(course.lines.join('\n') || '暂未排课').fontSize(HitaDesign.caption)
        .fontColor(!catalog && this.current().preview.incomplete.includes(course.key) ?
          $r('app.color.hita_warning') : HitaColors.onSurface)
    }.width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
    .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
    .borderRadius(HitaDesign.cardRadius).attributeModifier(new CompatibleLightModifier(HitaDesign.cardRadius))
    .enabled(!this.busy && (!catalog || !this.blocked(course)))
    .onClick(() => {
      if (catalog) void this.add(course);
      else void this.options(course);
    })
  }

  @Builder
  private courseGroupHeader(group: SelectionGroup) {
    Text(group.name + ' · ' + group.courses.length.toString() + ' 门')
      .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      .width('100%').padding({ bottom: HitaDesign.spaceXs })
  }

  @Builder
  private groupedCourses(catalog: boolean) {
    ForEach(selectionGroups(catalog ? this.results : this.current().preview.courses, '其他课程'), (group: SelectionGroup) => {
      ListItemGroup({ header: this.courseGroupHeader(group), space: HitaDesign.gap }) {
        ForEach(group.courses, (course: ShenzhenSelectedCourse) => {
          ListItem() {
            this.courseRow(course, catalog)
          }
        }, (course: ShenzhenSelectedCourse) => course.key)
      }
    }, (group: SelectionGroup) => (catalog ? this.searchId.toString() : this.current().preview.table.id) +
      ':' + group.name)
  }

  @Builder
  private planContent() {
    if (this.localTerms.length) {
      Select(this.localTerms.map((item: ShenzhenPlanTerm): SelectOption => ({
        value: EmptyClassroomDisplay.termName(item.term) + (item.tableId ? ' · 本机课表' : '')
      }))).selected(this.localIndex)
        .value(EmptyClassroomDisplay.termName(this.term) + (this.localTerms[this.localIndex].tableId ? ' · 本机课表' : ''))
        .onSelect((index: number) => {
          if (index !== this.localIndex && !this.busy) this.onSelectTerm(index);
        })
    }
    CourseModeSegment({ labels: PLAN_LABELS, selectedIndex: this.planIndex,
      onSelect: (index: number) => { if (!this.busy) this.planIndex = index; } })
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    List({ space: HitaDesign.gap }) {
      ListItem() {
        this.stats(this.current(), this.planIndex)
      }
      if (this.notice || this.selectedUnavailable) {
        ListItem() {
          Text(this.notice || '暂未读到课程，可继续本地试排')
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        }
      }
      ListItem() {
        Row({ space: HitaDesign.spaceXs }) {
          if (this.canBrowseCatalog()) {
            HitaButton({ label: '查教学班', disabled: this.busy, onTap: () => this.openCatalog() }).layoutWeight(1)
          }
          HitaButton({ label: '手动添加', variant: HitaButtonVariant.SECONDARY, disabled: this.busy,
            onTap: () => this.manual() }).layoutWeight(1)
        }.width('100%')
      }
      if (this.canUseSelectionList()) {
        ListItem() {
          HitaButton({ label: '从选课清单试排', variant: HitaButtonVariant.SECONDARY, disabled: this.busy,
            onTap: () => { void this.useSelectionList(); } })
        }
      }
      this.groupedCourses(false)
      ListItem() {
        Row({ space: HitaDesign.spaceXs }) {
          if (this.selected.length) {
            HitaButton({ label: this.localTerms.length ? '恢复本机课程' : '恢复教务已选',
              variant: HitaButtonVariant.NEUTRAL, disabled: this.busy,
              onTap: () => { void this.replacePlan(this.selected, '恢复原课程'); } }).layoutWeight(1)
          }
          if (this.current().preview.courses.length) {
            HitaButton({ label: '清空本方案', variant: HitaButtonVariant.DANGER, disabled: this.busy,
              onTap: () => { void this.replacePlan([], '清空本方案'); } }).layoutWeight(1)
          }
        }.width('100%')
      }
    }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    .contentEndOffset(this.inset).layoutWeight(1)
  }

  @Builder
  private catalog() {
    Column({ space: HitaDesign.spaceXs }) {
      if (this.pools.length) {
        Select(this.pools.map((pool: ShenzhenSelectionPool): SelectOption =>
          ({ value: pool.name })).concat([{ value: '全校课表' } as SelectOption]))
          .selected(this.poolIndex).value(this.pools[this.poolIndex]?.name || '全校课表').width('100%')
          .accessibilityText('课程分类')
          .onSelect((index: number) => { this.poolIndex = index; this.resetSearch(); void this.search(); })
      }
      Row({ space: HitaDesign.spaceXs }) {
        Search({ value: this.query, placeholder: '课程名称或课号' }).layoutWeight(1)
          .onChange((text: string) => { this.query = text; this.resetSearch(); })
          .onSubmit(() => { void this.search(); })
        HitaButton({ label: '查询', disabled: this.searching, fitContent: true, buttonHeight: HitaDesign.controlHeight,
          onTap: () => { void this.search(); } })
      }.width('100%')
      if (this.hint) {
        Text(this.hint).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      }
      List({ space: HitaDesign.gap }) {
        this.groupedCourses(true)
        if (this.searching) {
          ListItem() {
            Row() {
              LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
            }.width('100%').justifyContent(FlexAlign.Center)
          }
        } else if (this.hasMore) {
          ListItem() {
            HitaButton({ label: '加载更多', variant: HitaButtonVariant.SECONDARY, onTap: () => { void this.search(true); } })
          }
        }
      }.width('100%').layoutWeight(1).contentEndOffset(this.inset)
    }.width('100%').layoutWeight(1).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
  }

  @Builder
  private editor() {
    Scroll() {
      Column({ space: HitaDesign.gap }) {
        TextInput({ text: this.name, placeholder: '课程名称' }).maxLength(80).onChange((v: string) => { this.name = v; })
        Row({ space: HitaDesign.spaceXs }) {
          TextInput({ text: this.code, placeholder: '课号（选填）' }).layoutWeight(1)
            .maxLength(40).onChange((v: string) => { this.code = v; })
          TextInput({ text: this.credits, placeholder: '学分（选填）' }).layoutWeight(1)
            .type(InputType.NUMBER_DECIMAL).maxLength(6).onChange((v: string) => { this.credits = v; })
        }.width('100%')
        TextInput({ text: this.teacher, placeholder: '老师（选填）' }).maxLength(80)
          .onChange((v: string) => { this.teacher = v; })
        Text('上课时间').fontSize(HitaDesign.section).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface)
        ForEach(this.extraMeetings, (line: string) => {
          Row({ space: HitaDesign.spaceXs }) {
            Text(line).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurface).layoutWeight(1)
            HitaButton({ label: '移除', fitContent: true, variant: HitaButtonVariant.DANGER,
              buttonHeight: HitaDesign.compactControlHeight,
              onTap: () => { this.extraMeetings = this.extraMeetings.filter(item => item !== line); } })
          }.width('100%')
        }, (line: string) => line)
        TextInput({ text: this.weeks, placeholder: '周次，例如 1-16、1-16单 或 1,3,5' })
          .accessibilityText('上课周次').maxLength(96).onChange((v: string) => { this.weeks = v; })
        Row({ space: HitaDesign.spaceXs }) {
          Select(PLAN_DAYS.map((day: string): SelectOption => ({ value: '周' + day })))
            .selected(this.day - 1).value('周' + PLAN_DAYS[this.day - 1]).layoutWeight(1)
            .onSelect((i: number) => { this.day = i + 1; })
          Select(this.periods()).selected(this.first - 1).value(this.first.toString() + ' 节').layoutWeight(1)
            .accessibilityText('起始节次').onSelect((i: number) => {
              this.first = i + 1;
              this.last = Math.min(this.first + 1, this.periods().length);
            })
          Text('至').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          Select(this.periods()).selected(this.last - 1).value(this.last.toString() + ' 节').layoutWeight(1)
            .accessibilityText('结束节次').onSelect((i: number) => { this.last = i + 1; })
        }.width('100%')
        TextInput({ text: this.place, placeholder: '教室（选填）' }).maxLength(80)
          .onChange((v: string) => { this.place = v; })
        HitaButton({ label: '再加一个时段', variant: HitaButtonVariant.SECONDARY,
          onTap: () => this.submitManual(true) })
      }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: this.inset })
    }.width('100%').layoutWeight(1).align(Alignment.Top)
  }

  @Builder
  private grid() {
    Swiper() {
      ForEach(this.current().preview.weeks, (week: number) => {
        Stack() {
          if (Math.abs(this.week - week) <= 1) {
            SelectionWeekGrid({ preview: this.current().preview, week: week, bottomInset: this.inset,
              onDetail: (key: string) => {
                const course = this.current().preview.courses.find(item => item.key === key);
                if (course) void this.options(course);
              } })
          }
        }.width('100%').height('100%')
      }, (week: number) => week.toString())
    }.width('100%').layoutWeight(1).index(this.week - 1).loop(false).indicator(false)
    .onChange((i: number) => { this.week = i + 1; })
  }

  build() {
    Column({ space: HitaDesign.spaceSm }) {
      this.header()
      if (!this.plans.length) {
        LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
      } else if (this.view === 'compare') {
        List({ space: HitaDesign.gap }) {
          ForEach(this.plans, (plan: ShenzhenCoursePlan, index: number) => {
            ListItem() {
              this.stats(plan, index)
            }
          })
          ListItem() {
            Text('按全学期统计。早八按有第一节课的天数计，空档按每天首末课之间的空节计。')
              .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
          }
        }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset })
        .layoutWeight(1).contentEndOffset(this.inset)
      } else if (this.view === 'catalog') {
        this.catalog()
      } else if (this.view === 'manual') {
        this.editor()
      } else if (this.view === 'grid') {
        this.grid()
      } else {
        this.planContent()
      }
    }.width('100%').height('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
    .backgroundColor(CompatibleSheetMaterial.bodyColor($r('app.color.hita_page')))
  }
}

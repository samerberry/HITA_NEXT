import { common } from '@kit.AbilityKit';
import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { HeaderBackButton } from '../../../common/components/HeaderBackButton';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasTimePeriodInDay, EasTimetable } from '../../../common/model/timetable/TimetableModels';
import { CompatibleLightModifier } from '../../../common/theme/CompatibleLightModifier';
import { CompatiblePickerMaterial } from '../../../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK } from '../../../common/theme/StatusBarInset';
import { EasApiClient } from '../../eas/EasApiClient';
import { EasDataProvider } from '../../eas/EasDataProvider';
import { EasCampus, EasSession } from '../../eas/EasSession';
import { EAS_SESSION_REVISION_KEY, EasSessionStore } from '../../eas/EasSessionStore';
import { EasUserMessages } from '../../eas/EasUserMessages';
import { EmptyClassroomDisplay } from '../../eas/classroom/EmptyClassroomDisplay';
import { EasAcademicCalendar } from '../../eas/data/EasAcademicCalendar';
import { ShenzhenSelectionPreview } from '../../eas/data/ShenzhenSelectionPreview';
import { SelectionGroup, selectionGroups } from '../../eas/data/ShenzhenSelectionList';
import { ShenzhenSelectionPool } from '../../eas/data/ShenzhenCourseCatalog';
import { ShenzhenLocalPlan, ShenzhenPlanTerm } from '../../eas/data/ShenzhenLocalPlan';
import { ShenzhenSelectionSync } from '../../eas/data/ShenzhenSelectionSync';
import { ShenzhenSelectedCourse } from '../../eas/data/ShenzhenWebTimetableParser';
import { EasTermItem } from '../../eas/model/EasModels';
import { CourseModeSegment } from './CourseModeSegment';
import { CourseTextPickerDialog } from './CourseTextPickerDialog';
import { SelectionWeekGrid } from './SelectionWeekGrid';
import { ShenzhenSimulationPanel } from './ShenzhenSimulationPanel';

const SWITCH_MS: number = 220;
const TOOLBAR_HEIGHT: number = HitaDesign.minTouchTarget + HitaDesign.spaceXs;
const MODE_WIDTH: number = HitaDesign.compactControlHeight * 4;

@Component
export struct ShenzhenSelectionPanel {
  providedPreview: ShenzhenSelectionPreview | undefined = undefined;
  providedSession: EasSession | undefined = undefined;
  @Prop simulationOnly: boolean = false;
  onBackReady: (handler: () => boolean) => void = () => {};
  @State private simulating: boolean = false;
  private simulationBack: (() => boolean) | undefined = undefined;
  private pools: ShenzhenSelectionPool[] = [];
  private localTerms: ShenzhenPlanTerm[] = [];
  @State private localIndex: number = 0;
  @Prop timetableId: string = '';
  @Prop @Watch('load') selectedTerm: EasTermItem | undefined = undefined;
  @Prop selectedStartTime: number = 0;
  @Prop selectedSchedule: EasTimePeriodInDay[] = [];
  @Prop visible: boolean = true;
  onBusy: (busy: boolean) => void = () => {};
  onClose: () => void = () => {};
  onSynced: () => void = () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('checkSession') revision: number = 0;
  @State private term: EasTermItem | undefined = undefined;
  @State private week: number = 1;
  @State private targetWeek: number = 0;
  @State private loading: boolean = true;
  @State private error: string = '';
  @State private listMode: boolean = false;
  @State private syncing: boolean = false;
  @State private preview: ShenzhenSelectionPreview = new ShenzhenSelectionPreview();
  private session: EasSession | undefined = undefined;
  private generation: number = 0;
  private swiper: SwiperController = new SwiperController();
  private picker: CustomDialogController | undefined = undefined;

  aboutToAppear(): void {
    if (this.providedPreview && this.providedSession) {
      this.session = this.providedSession;
      this.term = this.selectedTerm;
      this.preview = this.providedPreview;
      this.listMode = !this.preview.weeks.length;
      this.loading = false;
      return;
    }
    this.onBackReady((): boolean => this.backFromSimulation());
    void this.load();
  }

  private backFromSimulation(): boolean {
    if (this.simulationBack?.()) return true;
    if (!this.simulating) return false;
    this.simulationBack = undefined;
    this.simulating = false;
    return true;
  }

  aboutToDisappear(): void {
    this.generation++;
    this.picker?.close();
    this.picker = undefined;
    this.onBusy(false);
  }

  private active(request: number): boolean {
    return this.visible && request === this.generation;
  }

  private async checkSession(): Promise<void> {
    const active = this.session;
    if (!active) return;
    const request = this.generation;
    const latest = await EasSessionStore.getInstance().loadPreferred();
    if (!this.active(request)) return;
    if (!latest || latest.campus !== active.campus || latest.demoMode ||
      latest.stuId !== active.stuId || latest.username !== active.username ||
      latest.getStudentType() !== active.getStudentType()) {
      this.generation++;
      this.session = undefined;
      this.term = undefined;
      this.localTerms = [];
      this.pools = [];
      this.simulating = false;
      this.simulationBack = undefined;
      this.preview = new ShenzhenSelectionPreview();
      this.loading = false;
      this.error = '教务账号已变化，请重新打开选课';
    }
  }

  private async load(): Promise<void> {
    if (!this.visible || this.providedPreview) return;
    const request = ++this.generation;
    const previous = this.term;
    const currentWeek = this.week;
    this.picker?.close();
    this.picker = undefined;
    this.loading = true;
    this.simulating = false;
    this.simulationBack = undefined;
    this.pools = [];
    this.localTerms = [];
    this.localIndex = 0;
    this.session = undefined;
    this.targetWeek = 0;
    this.error = '';
    this.term = undefined;
    this.preview = new ShenzhenSelectionPreview();
    try {
      const store = EasSessionStore.getInstance();
      await store.init(this.getUIContext().getHostContext() as common.Context);
      const session = await store.loadPreferred();
      if (!this.active(request)) return;
      if (!session || session.campus !== EasCampus.SHENZHEN || session.demoMode || !session.isLogin()) {
        this.error = '请先在更多页登录深圳校区教务';
        return;
      }
      this.session = session;
      if (this.simulationOnly) {
        await this.openLocal(request);
        return;
      }
      const provider = new EasDataProvider(new EasApiClient());
      const term = this.selectedTerm;
      if (!term || !term.yearCode || !term.termCode) {
        this.error = '请先在选课页选择学期';
        return;
      }
      this.term = term;
      // 沿用选课页确定的学期、校历和作息。
      const start = EasAcademicCalendar.matchesTerm(this.selectedStartTime, term) ? this.selectedStartTime : undefined;
      const courses = await provider.getShenzhenSelection(session, term, this.pools);
      if (!this.active(request) || courses.length === 0) return;
      const result = ShenzhenSelectionPreview.build(courses, start, this.selectedSchedule);
      this.preview = result;
      this.week = term.equalsKey(previous) ? Math.max(1, Math.min(currentWeek, result.weeks.length)) : 1;
      this.listMode = result.weeks.length === 0 || (term.equalsKey(previous) && this.listMode);
    } catch (e) {
      if (this.active(request)) {
        this.error = EasUserMessages.fromError(e instanceof Error ? e.message : '', '暂时无法获取选课数据，请稍后重试');
      }
    } finally {
      if (this.active(request)) this.loading = false;
    }
  }

  private async openLocal(request: number): Promise<void> {
    const tables = await ShenzhenLocalPlan.tables(this.getUIContext().getHostContext() as common.Context);
    if (!this.active(request) || !this.session) return;
    this.localTerms = ShenzhenLocalPlan.terms(tables, this.timetableId, this.selectedTerm);
    await this.selectLocalTerm(0);
  }

  private async selectLocalTerm(index: number): Promise<void> {
    const option = this.localTerms[index];
    if (!this.simulationOnly || !option || !this.visible || !this.session) return;
    const request = ++this.generation;
    this.loading = true;
    this.error = '';
    this.localIndex = index;
    this.term = option.term;
    this.preview = new ShenzhenSelectionPreview();
    this.simulationBack = undefined;
    try {
      const courses = await ShenzhenLocalPlan.read(option);
      if (!this.active(request)) return;
      await this.checkSession();
      if (this.active(request)) this.preview = ShenzhenSelectionPreview.build(courses, option.start, option.schedule);
    } catch (_) {
      if (this.active(request)) {
        option.tableId = '';
        this.error = '暂时无法读取本机课程';
      }
    } finally {
      if (this.active(request)) this.loading = false;
    }
  }

  private switchView(list: boolean): void {
    if (this.loading || this.listMode === list || !this.preview.weeks.length) return;
    this.getUIContext().animateTo({ duration: SWITCH_MS, curve: Curve.FastOutSlowIn }, () => {
      this.listMode = list;
      this.targetWeek = 0;
    });
  }

  private showPicker(options: TextPickerDialogOptionsExt): void {
    if (!CompatiblePickerMaterial.isEnabled()) {
      this.getUIContext().showTextPickerDialog(options);
      return;
    }
    this.picker?.close();
    this.picker = new CustomDialogController({
      builder: CourseTextPickerDialog({ options: options }),
      alignment: DialogAlignment.Bottom, autoCancel: true,
      backgroundColor: Color.Transparent, cornerRadius: HitaDesign.heroRadius,
      systemMaterial: CompatiblePickerMaterial.dialogMaterial(true)
    });
    this.picker.open();
  }

  private async sync(): Promise<void> {
    if (this.session?.campus !== EasCampus.SHENZHEN) return;
    const term = this.term;
    if (this.simulating || this.simulationOnly || this.session?.campus !== EasCampus.SHENZHEN) return;
    if (!this.visible || this.syncing || this.loading || !term || !this.preview.events.length) return;
    const request = this.generation;
    const id = this.timetableId;
    const prompt = this.getUIContext().getPromptAction();
    if (!id) {
      try { prompt.showToast({ message: '请先新建或选择一张课表' }); } catch (_) {}
      return;
    }
    if (!this.preview.hasCalendar) {
      try {
        const choice = await prompt.showDialog({
          title: '确认开学日期',
          message: EmptyClassroomDisplay.termName(term) + '校历暂不可用，请选择第一教学周的日期。课次将从该周周一开始计算。',
          buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') },
            { text: '选择日期', color: HitaColors.primary }]
        });
        if (choice.index !== 1 || !this.active(request) || id !== this.timetableId) return;
      } catch (_) {
        return;
      }
      this.getUIContext().showDatePickerDialog({
        start: new Date(),
        selected: new Date(),
        onDateAccept: (date: Date) => {
          if (!this.active(request) || id !== this.timetableId || this.syncing) return;
          const monday = EasTimetable.mondayMsOf(date.getTime());
          if (!EasAcademicCalendar.matchesTerm(monday, term)) {
            prompt.showToast({ message: '开学日期与所选学期不符' });
            return;
          }
          this.preview = ShenzhenSelectionPreview.build(this.preview.courses, monday,
            this.preview.defaultSchedule ? [] : this.preview.table.scheduleStructure);
          void this.sync();
        }
      });
      return;
    }
    this.syncing = true;
    this.onBusy(true);
    try {
      await this.checkSession();
      if (!this.active(request) || id !== this.timetableId || !this.session) return;
      const message = await ShenzhenSelectionSync.append(RdbHelper.getInstance(), id, term, this.preview,
        () => this.active(request) && id === this.timetableId);
      if (this.active(request)) {
        try { prompt.showToast({ message: message }); } catch (_) {}
      }
      this.onSynced();
    } catch (_) {
      if (this.active(request)) {
        try { prompt.showToast({ message: '同步失败，请稍后重试' }); } catch (_) {}
      }
    } finally {
      this.syncing = false;
      this.onBusy(false);
    }
  }

  private chooseWeek(): void {
    const request = this.generation;
    this.showPicker({
      range: this.preview.weeks.map((week: number) => '第 ' + week.toString() + ' 周'),
      selected: this.week - 1, canLoop: false,
      onAccept: (value: TextPickerResult) => {
        if (!this.active(request) || this.listMode || typeof value.index !== 'number' ||
          !this.preview.weeks[value.index] || value.index === this.week - 1) return;
        // 跨多周跳转时，提前绘制相邻周以外的目标页。
        this.targetWeek = value.index + 1;
        this.swiper.changeIndex(value.index, true);
      }
    });
  }

  private courseSummary(): string {
    const count = this.preview.courses.length.toString() + ' 门';
    // 部分个人课表只给排课信息。缺学分时不把默认值算作真实学分。
    return this.preview.courses.every(course => course.credits > 0) ?
      count + ' · ' + this.preview.credits.toString() + ' 学分' : count;
  }

  private courseGroups(): SelectionGroup[] {
    const groups = selectionGroups(this.preview.courses, '其他课程');
    if (groups.length === 1 && groups[0].name === '其他课程') groups[0].name = '';
    return groups;
  }

  private async detail(key: string): Promise<void> {
    const course = this.preview.courses.find((item: ShenzhenSelectedCourse): boolean => item.key === key);
    if (!course) return;
    try {
      await this.getUIContext().getPromptAction().showDialog({
        title: course.name,
        message: (course.code ? '课程代码：' + course.code + '\n' : '') +
          '教师：' + (course.teacher || '待公布') + (course.credits > 0 ? '\n学分：' + course.credits.toString() : '') +
          '\n\n' + (course.lines.join('\n') || '教务暂未公布排课时间'),
        buttons: [{ text: '知道了', color: HitaColors.primary }]
      });
    } catch (_) {
      // 系统返回或关闭详情时无需操作。
    }
  }

  private scheduleNotice(): string {
    const notes: string[] = [];
    if (this.preview.incomplete.length > 0) {
      notes.push(this.preview.incomplete.length.toString() + ' 门排课不完整，见“课程”');
    }
    if (!this.preview.hasCalendar) notes.push('暂无校历');
    if (this.preview.defaultSchedule) notes.push('暂用默认作息');
    return notes.join(' · ');
  }

  @Builder
  private header() {
    Row({ space: HitaDesign.spaceXs }) {
      Row() {
        ImmersiveHeader({ barHeight: TOOLBAR_HEIGHT, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
          Row({ space: HitaDesign.spaceXs }) {
            HeaderBackButton({ onBack: () => { if (!this.syncing) this.onClose(); } })
            Column() {
              if (this.simulationOnly) {
                Text('选课模拟').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
                  .minFontSize(HitaDesign.body).maxFontSize(HitaDesign.title)
                  .fontColor(HitaColors.onSurface).maxLines(1)
              } else {
                Text('选课预览').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
                  .minFontSize(HitaDesign.body).maxFontSize(HitaDesign.title)
                  .fontColor(HitaColors.onSurface).maxLines(1)
              }
              if (this.term) {
                Text(EmptyClassroomDisplay.termName(this.term)).fontSize(HitaDesign.label)
                  .fontColor(HitaColors.onSurfaceVariant).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
            }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          }
          .width('100%').height(TOOLBAR_HEIGHT)
        }
      }.layoutWeight(1)
      if (this.preview.weeks.length > 0) {
        CourseModeSegment({ labels: ['课表', '课程'], selectedIndex: this.listMode ? 1 : 0,
          onSelect: (index: number) => this.switchView(index === 1) })
          .width(MODE_WIDTH).flexShrink(0)
      }
    }.width('100%').height(TOOLBAR_HEIGHT)
    .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
  }

  @Builder
  private actions() {
    ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
      Row({ space: HitaDesign.spaceXs }) {
        if (this.listMode) {
          Text(this.courseSummary())
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
            .maxLines(2).flexShrink(1).transition(TransitionEffect.OPACITY)
        } else {
          HeaderActionButton({ label: '第 ' + this.week.toString() + ' 周',
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.chooseWeek() })
            .transition(TransitionEffect.OPACITY)
        }
        Blank()
        if (!this.providedPreview) {
          HeaderActionButton({ label: '选课模拟', disabled: this.syncing,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => { this.simulating = true; } })
        } else if (this.preview.weeks.length) {
          CourseModeSegment({ labels: ['课表', '课程'], selectedIndex: this.listMode ? 1 : 0,
            onSelect: (index: number) => this.switchView(index === 1) }).width(MODE_WIDTH)
        }
        if (this.session?.campus === EasCampus.SHENZHEN) {
          HeaderActionButton({ label: this.syncing ? '正在同步…' : this.providedPreview ? '同步' : '同步到时间表',
            disabled: this.syncing || !this.preview.events.length, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { void this.sync(); } })
        }
      }
      .width('100%').height(HitaDesign.minTouchTarget)
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    }
  }

  @Builder
  private courseGroupHeader(group: SelectionGroup) {
    if (group.name) {
      Text(group.name + ' · ' + group.courses.length.toString() + ' 门')
        .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
        .width('100%').padding({ bottom: HitaDesign.spaceXs })
    }
  }

  @Builder
  private courses() {
    List({ space: HitaDesign.spaceSm }) {
      ForEach(this.courseGroups(), (group: SelectionGroup) => {
        ListItemGroup({ header: this.courseGroupHeader(group), space: HitaDesign.spaceSm }) {
          ForEach(group.courses, (course: ShenzhenSelectedCourse) => {
            ListItem() {
              Column({ space: HitaDesign.spaceXs }) {
                Row({ space: HitaDesign.spaceXs }) {
                  Text(course.name).fontWeight(FontWeight.Medium).fontSize(HitaDesign.body)
                    .fontColor(HitaColors.onSurface).layoutWeight(1)
                  if (course.credits > 0) {
                    Text(course.credits.toString() + ' 学分').fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
                  }
                }.width('100%')
                if (course.teacher) {
                  Text(course.teacher).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                }
                Text(course.lines.join('\n') || '暂未排课').fontSize(HitaDesign.caption)
                  .fontColor(this.preview.incomplete.includes(course.key) ? $r('app.color.hita_warning') : HitaColors.onSurface)
              }
              .width('100%').padding(HitaDesign.inset).alignItems(HorizontalAlign.Start)
              .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
              .borderRadius(HitaDesign.cardRadius)
              .attributeModifier(new CompatibleLightModifier(HitaDesign.cardRadius))
              .onClick(() => this.detail(course.key))
            }
          }, (course: ShenzhenSelectedCourse) => course.key)
        }
      }, (group: SelectionGroup) => this.preview.table.id + ':' + group.name)
    }
    .width('100%').constraintSize({ maxWidth: HitaDesign.contentMaxWidth })
    .padding({ left: HitaDesign.inset, right: HitaDesign.inset }).height('100%')
    .contentEndOffset(this.navBarInset)
    .transition(TransitionEffect.translate({ x: HitaDesign.spaceLg }).combine(TransitionEffect.OPACITY))
  }

  @Builder
  private grid() {
    Swiper(this.swiper) {
      ForEach(this.preview.weeks, (week: number) => {
        Stack() {
          if (Math.abs(this.week - week) <= 1 || this.targetWeek === week) {
            SelectionWeekGrid({ preview: this.preview, week: week, bottomInset: this.navBarInset,
              onDetail: (key: string) => this.detail(key) })
          }
        }.width('100%').height('100%')
      }, (week: number) => this.preview.table.id + ':' + week.toString())
    }
    .width('100%').height('100%').index(this.week - 1).loop(false).indicator(false).duration(SWITCH_MS)
    .onChange((index: number) => {
      this.week = index + 1;
      this.targetWeek = 0;
    })
    .backgroundColor(Color.Transparent)
    .transition(TransitionEffect.translate({ x: -HitaDesign.spaceLg }).combine(TransitionEffect.OPACITY))
  }

  @Builder
  private status() {
    Column({ space: HitaDesign.spaceMd }) {
      if (this.loading) {
        LoadingProgress().width(HitaDesign.iconXl).height(HitaDesign.iconXl).color(HitaColors.primary)
        Text(this.simulationOnly ? '正在读取本机课程…' : '正在读取已选课程…')
          .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      } else {
        Text(this.error || '该学期暂无已选课程').fontSize(HitaDesign.body)
          .fontColor(HitaColors.onSurfaceVariant).textAlign(TextAlign.Center)
        if (this.term && this.session) {
          ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget }) {
            Row() {
              HeaderActionButton({ label: '选课模拟', onTap: () => { this.simulating = true; } })
            }.height(HitaDesign.minTouchTarget).width('100%').justifyContent(FlexAlign.Center)
          }
        }
        if (this.error) {
          ImmersiveHeader({ barHeight: HitaDesign.minTouchTarget }) {
            Row() {
              HeaderActionButton({ label: '重试', onTap: () => { void this.load(); } })
            }.height(HitaDesign.minTouchTarget).width('100%').justifyContent(FlexAlign.Center)
          }
        }
      }
    }.width('100%').height('100%').justifyContent(FlexAlign.Center).padding(HitaDesign.inset)
    .transition(TransitionEffect.OPACITY.animation({ duration: 160, curve: Curve.EaseOut }))
  }

  @Builder
  private selectedCoursesView() {
    Column() {
      if (!this.providedPreview) {
        this.header()
      }
      if (!this.loading && !this.error && this.preview.courses.length > 0) {
        this.actions()
      }
      Stack() {
        if (this.loading || this.error || this.preview.courses.length === 0) {
          this.status()
        } else {
          Column() {
            if (!this.listMode && this.scheduleNotice()) {
              Text(this.scheduleNotice()).fontSize(HitaDesign.label).width('100%')
                .fontColor(this.preview.incomplete.length ? $r('app.color.hita_warning') : HitaColors.onSurfaceVariant)
                .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
                .onClick(() => {
                  if (this.preview.incomplete.length > 0) this.switchView(true);
                })
                .transition(TransitionEffect.OPACITY)
            }
            Stack() {
              if (this.listMode) {
                this.courses()
              } else {
                this.grid()
              }
            }.width('100%').layoutWeight(1).clip(true)
          }
          .width('100%').height('100%')
          .transition(TransitionEffect.translate({ y: HitaDesign.spaceSm }).combine(TransitionEffect.OPACITY)
            .animation({ duration: SWITCH_MS, curve: Curve.FastOutSlowIn }))
        }
      }.width('100%').layoutWeight(1).clip(true)
    }
    .width('100%').height('100%')
    .backgroundColor(CompatibleSheetMaterial.bodyColor($r('app.color.hita_page')))
  }

  build() {
    if ((this.simulationOnly || this.simulating) && !this.loading && this.term && this.session) {
      ForEach([this.localIndex], (index: number) => {
        ShenzhenSimulationPanel({
          visible: this.visible, term: this.term!, session: this.session!, selected: this.preview.courses,
          start: this.simulationOnly ? this.localTerms[index].start : this.selectedStartTime,
          schedule: this.simulationOnly ? this.localTerms[index].schedule : this.selectedSchedule,
          pools: this.pools, localTerms: this.localTerms, localIndex: index,
          onSelectTerm: (next: number) => { void this.selectLocalTerm(next); },
          selectedUnavailable: !!this.error,
          onBackReady: (handler: () => boolean) => { this.simulationBack = handler; },
          onClose: () => this.onClose()
        })
      }, (index: number) => index.toString())
    } else {
      this.selectedCoursesView()
    }
  }
}

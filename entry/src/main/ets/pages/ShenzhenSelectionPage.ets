import { common } from '@kit.AbilityKit';
import { HeaderActionButton } from '../common/components/HeaderActionButton';
import { HeaderBackButton } from '../common/components/HeaderBackButton';
import { ImmersiveHeader } from '../common/components/ImmersiveHeader';
import { RdbHelper } from '../common/db/RdbHelper';
import { EasTimePeriodInDay, EasTimetable } from '../common/model/timetable/TimetableModels';
import { CompatibleLightModifier } from '../common/theme/CompatibleLightModifier';
import { CompatiblePickerMaterial } from '../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../common/theme/HitaColors';
import { HitaDesign } from '../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK } from '../common/theme/StatusBarInset';
import { EasApiClient } from '../feature/eas/EasApiClient';
import { EasDataProvider } from '../feature/eas/EasDataProvider';
import { EasCampus, EasSession } from '../feature/eas/EasSession';
import { EAS_SESSION_REVISION_KEY, EasSessionStore } from '../feature/eas/EasSessionStore';
import { EasUserMessages } from '../feature/eas/EasUserMessages';
import { EmptyClassroomDisplay } from '../feature/eas/classroom/EmptyClassroomDisplay';
import { EasAcademicCalendar } from '../feature/eas/data/EasAcademicCalendar';
import { ShenzhenSelectionPreview } from '../feature/eas/data/ShenzhenSelectionPreview';
import { ShenzhenSelectionSync } from '../feature/eas/data/ShenzhenSelectionSync';
import { ShenzhenSelectedCourse } from '../feature/eas/data/ShenzhenWebTimetableParser';
import { EasTermItem } from '../feature/eas/model/EasModels';
import { CourseModeSegment } from '../feature/timetable/views/CourseModeSegment';
import { CourseTextPickerDialog } from '../feature/timetable/views/CourseTextPickerDialog';
import { SelectionWeekGrid } from '../feature/timetable/views/SelectionWeekGrid';

const SWITCH_MS: number = 220;
const TOOLBAR_HEIGHT: number = HitaDesign.minTouchTarget + HitaDesign.spaceXs;
const MODE_WIDTH: number = HitaDesign.compactControlHeight * 4;

@Component
export struct ShenzhenSelectionPage {
  @Prop timetableId: string = '';
  @Prop @Watch('load') timetableCode: string = '';
  @Prop @Watch('load') calendarDay: string = '';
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
    void this.load();
  }

  aboutToDisappear(): void {
    this.generation++;
    this.picker?.close();
    this.picker = undefined;
  }

  private async checkSession(): Promise<void> {
    const active = this.session;
    if (!active) return;
    const request = this.generation;
    const latest = await EasSessionStore.getInstance().loadPreferred();
    if (request !== this.generation) return;
    if (!latest || latest.campus !== EasCampus.SHENZHEN || latest.demoMode ||
      latest.stuId !== active.stuId || latest.username !== active.username ||
      latest.getStudentType() !== active.getStudentType()) {
      this.generation++;
      this.session = undefined;
      this.term = undefined;
      this.preview = new ShenzhenSelectionPreview();
      this.loading = false;
      this.error = '教务账号已变化，请返回更多重新打开';
    }
  }

  private async load(): Promise<void> {
    const request = ++this.generation;
    const previous = this.term;
    const currentWeek = this.week;
    this.picker?.close();
    this.picker = undefined;
    this.loading = true;
    this.targetWeek = 0;
    this.error = '';
    this.term = undefined;
    this.preview = new ShenzhenSelectionPreview();
    try {
      const store = EasSessionStore.getInstance();
      await store.init(this.getUIContext().getHostContext() as common.Context);
      const session = await store.loadPreferred();
      if (request !== this.generation) return;
      if (!session || session.campus !== EasCampus.SHENZHEN || session.demoMode || !session.isLogin()) {
        this.error = '请先在更多页登录深圳校区教务';
        return;
      }
      this.session = session;
      const provider = new EasDataProvider(new EasApiClient());
      const terms = await provider.getShenzhenTeachingTerms(session);
      if (request !== this.generation) return;
      const term = ShenzhenSelectionPreview.nextTerm(terms, this.timetableCode);
      if (!term) {
        this.error = '教务暂未公布下学期信息';
        return;
      }
      this.term = term;
      // 校历、作息可能晚于选课发布，不能因此丢掉已选课程。
      const date = provider.getStartDate(session, term).catch((): undefined => undefined);
      const schedule = provider.getShenzhenScheduleStructure(session, term).catch((): EasTimePeriodInDay[] => []);
      const courses = await provider.getShenzhenSelection(session, term);
      if (request !== this.generation) return;
      if (courses.length === 0) return;
      const start = await date;
      const periods = await schedule;
      if (request !== this.generation) return;
      const result = ShenzhenSelectionPreview.build(courses, start, periods);
      this.preview = result;
      this.week = term.equalsKey(previous) ? Math.max(1, Math.min(currentWeek, result.weeks.length)) : 1;
      this.listMode = result.weeks.length === 0 || (term.equalsKey(previous) && this.listMode);
    } catch (e) {
      if (request === this.generation) {
        this.error = EasUserMessages.fromError(e instanceof Error ? e.message : '', '暂时无法获取选课数据，请稍后重试');
      }
    } finally {
      if (request === this.generation) this.loading = false;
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
    const term = this.term;
    if (this.syncing || this.loading || !term || !this.preview.events.length) return;
    const request = this.generation;
    const id = this.timetableId;
    const prompt = this.getUIContext().getPromptAction();
    if (!id) {
      prompt.showToast({ message: '请先新建或选择一张课表' });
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
        if (choice.index !== 1 || request !== this.generation || id !== this.timetableId) return;
      } catch (_) {
        return;
      }
      this.getUIContext().showDatePickerDialog({
        start: new Date(),
        selected: new Date(),
        onDateAccept: (date: Date) => {
          if (request !== this.generation || id !== this.timetableId || this.syncing) return;
          const monday = EasTimetable.mondayMsOf(date.getTime());
          if (!EasAcademicCalendar.matchesTerm(monday, term)) {
            prompt.showToast({ message: '开学日期与下学期不符' });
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
    try {
      await this.checkSession();
      if (request !== this.generation || id !== this.timetableId || !this.session) return;
      const message = await ShenzhenSelectionSync.append(RdbHelper.getInstance(), id, term, this.preview,
        () => request === this.generation && id === this.timetableId);
      if (request === this.generation) prompt.showToast({ message: message });
      this.onSynced();
    } catch (_) {
      if (request === this.generation) prompt.showToast({ message: '同步失败，请稍后重试' });
    } finally {
      this.syncing = false;
    }
  }

  private chooseWeek(): void {
    const request = this.generation;
    this.showPicker({
      range: this.preview.weeks.map((week: number) => '第 ' + week.toString() + ' 周'),
      selected: this.week - 1, canLoop: false,
      onAccept: (value: TextPickerResult) => {
        if (request !== this.generation || this.listMode || typeof value.index !== 'number' ||
          !this.preview.weeks[value.index] || value.index === this.week - 1) return;
        // 跨多周跳转时，提前绘制相邻周以外的目标页。
        this.targetWeek = value.index + 1;
        this.swiper.changeIndex(value.index, true);
      }
    });
  }

  private async detail(key: string): Promise<void> {
    const course = this.preview.courses.find((item: ShenzhenSelectedCourse): boolean => item.key === key);
    if (!course) return;
    try {
      await this.getUIContext().getPromptAction().showDialog({
        title: course.name,
        message: (course.code ? '课程代码：' + course.code + '\n' : '') +
          '教师：' + (course.teacher || '待公布') + '\n学分：' + course.credits.toString() +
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
      notes.push(this.preview.incomplete.length.toString() + ' 门排课不完整，见「课程」');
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
            HeaderBackButton({ onBack: () => this.onClose() })
            Column() {
              Text('选课预览').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
                .minFontSize(HitaDesign.body).maxFontSize(HitaDesign.title)
                .fontColor(HitaColors.onSurface).maxLines(1)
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
          Text(this.preview.courses.length.toString() + ' 门 · ' + this.preview.credits.toString() + ' 学分')
            .fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
            .maxLines(2).flexShrink(1).transition(TransitionEffect.OPACITY)
        } else {
          HeaderActionButton({ label: '第 ' + this.week.toString() + ' 周',
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.chooseWeek() })
            .transition(TransitionEffect.OPACITY)
        }
        Blank()
        HeaderActionButton({ label: this.syncing ? '正在同步…' : '同步到时间表',
          disabled: this.syncing || !this.preview.events.length, materialEnabled: CompatibleSheetMaterial.isEnabled(),
          onTap: () => { void this.sync(); } })
      }
      .width('100%').height(HitaDesign.minTouchTarget)
      .padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    }
  }

  @Builder
  private courses() {
    List({ space: HitaDesign.spaceSm }) {
      ForEach(this.preview.courses, (course: ShenzhenSelectedCourse) => {
        ListItem() {
          Column({ space: HitaDesign.spaceXs }) {
            Row({ space: HitaDesign.spaceXs }) {
              Text(course.name).fontWeight(FontWeight.Medium).fontSize(HitaDesign.body)
                .fontColor(HitaColors.onSurface).layoutWeight(1)
              Text(course.credits.toString() + ' 学分').fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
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
        Text('正在读取已选课程…').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
      } else {
        Text(this.error || '该学期暂无已选课程').fontSize(HitaDesign.body)
          .fontColor(HitaColors.onSurfaceVariant).textAlign(TextAlign.Center)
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

  build() {
    Column() {
      this.header()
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
}

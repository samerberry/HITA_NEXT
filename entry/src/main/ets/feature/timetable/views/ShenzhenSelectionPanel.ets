import { HeaderActionButton } from '../../../common/components/HeaderActionButton';
import { ImmersiveHeader } from '../../../common/components/ImmersiveHeader';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { EasTimetable } from '../../../common/model/timetable/TimetableModels';
import { CompatibleLightModifier } from '../../../common/theme/CompatibleLightModifier';
import { CompatiblePickerMaterial } from '../../../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../../../common/theme/CompatibleSheetMaterial';
import { HitaColors } from '../../../common/theme/HitaColors';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { NAV_BAR_INSET_FALLBACK } from '../../../common/theme/StatusBarInset';
import { EasCampus, EasSession } from '../../eas/EasSession';
import { EAS_SESSION_REVISION_KEY, EasSessionStore } from '../../eas/EasSessionStore';
import { EmptyClassroomDisplay } from '../../eas/classroom/EmptyClassroomDisplay';
import { EasAcademicCalendar } from '../../eas/data/EasAcademicCalendar';
import { ShenzhenCoursePlan } from '../../eas/data/ShenzhenCoursePlan';
import { ShenzhenPreviewTimetable } from '../../eas/data/ShenzhenPreviewTimetable';
import { ShenzhenSelectionPreview } from '../../eas/data/ShenzhenSelectionPreview';
import { SelectionGroup, selectionGroups } from '../../eas/data/ShenzhenSelectionList';
import { ShenzhenSelectionSync } from '../../eas/data/ShenzhenSelectionSync';
import { selectionCourseTitle, ShenzhenSelectedCourse } from '../../eas/data/ShenzhenWebTimetableParser';
import { EasTermItem } from '../../eas/model/EasModels';
import { CourseModeSegment } from './CourseModeSegment';
import { CourseTextPickerDialog } from './CourseTextPickerDialog';
import { SelectionWeekGrid } from './SelectionWeekGrid';

const SWITCH_MS: number = 220;
const MODE_WIDTH: number = HitaDesign.compactControlHeight * 4;

@Component
export struct ShenzhenSelectionPanel {
  providedPreview: ShenzhenSelectionPreview | undefined = undefined;
  providedSession: EasSession | undefined = undefined;
  pendingKeys: string[] = [];
  conflictKeys: string[] = [];
  initialWeek: number = 0;
  initialList: boolean = false;
  onViewChange: (week: number, list: boolean) => void = () => {};
  onRemove: (key: string) => void = () => {};
  conflictText: (key: string) => string = () => '';
  @Prop timetableId: string = '';
  selectedTerm: EasTermItem | undefined = undefined;
  private visible: boolean = true;
  onBusy: (busy: boolean) => void = () => {};
  @StorageProp('hita_nav_bar_vp') navBarInset: number = NAV_BAR_INSET_FALLBACK;
  @StorageProp(EAS_SESSION_REVISION_KEY) @Watch('checkSession') revision: number = 0;
  @State private week: number = 1;
  @State private targetWeek: number = 0;
  @State private error: string = '';
  @State private listMode: boolean = false;
  @State private syncing: boolean = false;
  @State private preview: ShenzhenSelectionPreview = new ShenzhenSelectionPreview();
  private session: EasSession | undefined = undefined;
  private generation: number = 0;
  private swiper: SwiperController = new SwiperController();
  private picker: CustomDialogController | undefined = undefined;

  aboutToAppear(): void {
    this.visible = true;
    this.session = this.providedSession;
    if (this.providedPreview) this.preview = this.providedPreview;
    this.week = this.preview.weeks.includes(this.initialWeek) ? this.initialWeek :
      this.preview.firstWeekFor(this.pendingKeys) || this.preview.firstWeek;
    this.listMode = this.initialList || !this.preview.weeks.length;
    if (this.preview.weeks.length) this.onViewChange(this.week, this.listMode);
  }

  aboutToDisappear(): void {
    this.visible = false;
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
      this.preview = new ShenzhenSelectionPreview();
      this.error = '教务账号已变化，请重新打开选课';
    }
  }

  private switchView(list: boolean): void {
    if (this.syncing || this.listMode === list || !this.preview.weeks.length) return;
    this.getUIContext().animateTo({ duration: SWITCH_MS, curve: Curve.FastOutSlowIn }, () => {
      this.listMode = list;
      this.onViewChange(this.week, list);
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

  private async showInTimetable(): Promise<void> {
    if (!this.pendingKeys.length || this.syncing || !this.visible || !this.preview.events.length) return;
    const request = this.generation;
    try {
      const choice = await this.getUIContext().getPromptAction().showDialog({
        title: '在时间表中显示预览课表？',
        message: '将已排课的课程另存为独立课表并切换显示。原课表和提醒保持不变。',
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '显示', color: HitaColors.primary }]
      });
      if (choice.index === 1 && this.active(request)) await this.sync(true);
    } catch (_) {}
  }

  private async sync(asPreview: boolean = false): Promise<void> {
    // 含清单课程的周表只能另存，禁止进入正式同步路径。
    if (asPreview !== (this.pendingKeys.length > 0)) return;
    if (this.session?.campus !== EasCampus.SHENZHEN) return;
    const term = this.selectedTerm;
    if (!this.visible || this.syncing || !term || !this.preview.events.length) return;
    const request = this.generation;
    const id = this.timetableId;
    const prompt = this.getUIContext().getPromptAction();
    if (!id && !asPreview) {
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
          void this.sync(asPreview);
        }
      });
      return;
    }
    this.syncing = true;
    this.onBusy(true);
    try {
      await this.checkSession();
      if (!this.active(request) || id !== this.timetableId || !this.session) return;
      const active = (): boolean => this.active(request) && id === this.timetableId;
      const message = asPreview ?
        await ShenzhenPreviewTimetable.show(RdbHelper.getInstance(), this.session, term, this.preview, active) :
        await ShenzhenSelectionSync.append(RdbHelper.getInstance(), id, term, this.preview, active);
      if (this.active(request)) {
        try { prompt.showToast({ message: message }); } catch (_) {}
      }
    } catch (_) {
      if (this.active(request)) {
        try { prompt.showToast({ message: asPreview ? '另存预览失败，请稍后重试' : '同步失败，请稍后重试' }); } catch (_) {}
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
    if (this.pendingKeys.length) {
      const credits = ShenzhenCoursePlan.estimatedCredits(this.preview.courses);
      return credits === undefined ? this.preview.courses.length.toString() + ' 门' : '预计 ' + credits.toString() + ' 学分';
    }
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
    const request = this.generation;
    const pending = this.pendingKeys.includes(key);
    const conflict = this.conflictText(key);
    const source = this.pendingKeys.length ? (pending ? '预选' : '教务已选') + '\n' : '';
    try {
      const result = await this.getUIContext().getPromptAction().showDialog({
        title: selectionCourseTitle(course),
        message: source + (course.code ? '课程代码：' + course.code + '\n' : '') +
          (course.section && course.section.length <= 28 ? '教学班：' + course.section + '\n' : '') +
          '教师：' + (course.teacher || '待公布') + (course.credits > 0 ? '\n学分：' + course.credits.toString() : '') +
          '\n\n' + (course.lines.join('\n') || '教务暂未公布排课时间') + (conflict ? '\n\n' + conflict : ''),
        buttons: pending ? [{ text: '关闭', color: HitaColors.primary }, { text: '移出清单', color: HitaColors.error }] :
          [{ text: '知道了', color: HitaColors.primary }]
      });
      if (pending && result.index === 1 && this.active(request) && !this.syncing) this.onRemove(key);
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
        if (this.session?.campus === EasCampus.SHENZHEN && this.pendingKeys.length) {
          HeaderActionButton({ label: this.syncing ? '保存中…' : '另存预览',
            disabled: this.syncing || !this.preview.events.length, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { void this.showInTimetable(); } })
        } else if (this.session?.campus === EasCampus.SHENZHEN) {
          HeaderActionButton({ label: this.syncing ? '正在同步…' : '同步已选',
            disabled: this.syncing || !this.preview.events.length, materialEnabled: CompatibleSheetMaterial.isEnabled(),
            onTap: () => { void this.sync(); } })
        }
        if (this.preview.weeks.length) {
          CourseModeSegment({ labels: ['课表', '课程'], selectedIndex: this.listMode ? 1 : 0,
            onSelect: (index: number) => this.switchView(index === 1) }).width(MODE_WIDTH)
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
                  Text(selectionCourseTitle(course)).fontWeight(FontWeight.Medium).fontSize(HitaDesign.body)
                    .fontColor(HitaColors.onSurface).layoutWeight(1)
                  if (this.pendingKeys.length) {
                    Text(this.pendingKeys.includes(course.key) ? '预选' : '已选').fontSize(HitaDesign.caption)
                      .fontColor(this.pendingKeys.includes(course.key) ? HitaColors.primary : HitaColors.onSurfaceVariant)
                  }
                  if (course.credits > 0) {
                    Text(course.credits.toString() + ' 学分').fontSize(HitaDesign.caption).fontColor(HitaColors.primary)
                  }
                }.width('100%')
                if (course.teacher) {
                  Text(course.teacher).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant)
                }
                Text(course.lines.join('\n') || '暂未排课').fontSize(HitaDesign.caption)
                  .fontColor(this.preview.incomplete.includes(course.key) ? $r('app.color.hita_warning') : HitaColors.onSurface)
                if (this.conflictKeys.includes(course.key)) {
                  Text(this.conflictText(course.key)).fontSize(HitaDesign.caption).fontColor(HitaColors.error)
                }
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
              pendingKeys: this.pendingKeys, conflictKeys: this.conflictKeys,
              onDetail: (key: string) => this.detail(key) })
          }
        }.width('100%').height('100%')
      }, (week: number) => this.preview.table.id + ':' + week.toString())
    }
    .width('100%').height('100%').index(this.week - 1).loop(false).indicator(false).duration(SWITCH_MS)
    .onChange((index: number) => {
      this.week = index + 1;
      this.onViewChange(this.week, this.listMode);
      this.targetWeek = 0;
    })
    .backgroundColor(Color.Transparent)
    .transition(TransitionEffect.translate({ x: -HitaDesign.spaceLg }).combine(TransitionEffect.OPACITY))
  }

  build() {
    Column() {
      if (this.error || !this.preview.courses.length) {
        Text(this.error || '该学期暂无已选课程').fontSize(HitaDesign.body)
          .fontColor(HitaColors.onSurfaceVariant).textAlign(TextAlign.Center)
          .layoutWeight(1).width('100%')
      } else {
        this.actions()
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
        .width('100%').layoutWeight(1)
        .transition(TransitionEffect.translate({ y: HitaDesign.spaceSm }).combine(TransitionEffect.OPACITY)
          .animation({ duration: SWITCH_MS, curve: Curve.FastOutSlowIn }))
      }
    }
    .width('100%').height('100%')
    .backgroundColor(CompatibleSheetMaterial.bodyColor($r('app.color.hita_page')))
  }
}

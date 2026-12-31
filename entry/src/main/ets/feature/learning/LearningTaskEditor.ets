import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { LearningContext, LearningTask, LearningTaskKind, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { EasEventItem, EasEventType, EasTermSubject } from '../../common/model/timetable/TimetableModels';
import { EasTimeTools } from '../../common/util/EasTimeTools';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CompatiblePickerMaterial } from '../../common/theme/CompatiblePickerMaterial';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HeaderBackButton } from '../../common/components/HeaderBackButton';
import { HeaderActionButton } from '../../common/components/HeaderActionButton';
import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { SelectionSheetList, SelectionSheetOption } from '../../common/components/SelectionSheetList';
import { SheetContent } from '../../common/components/SheetContent';
import { ClassReminderScheduler } from '../timetable/data/ClassReminderScheduler';
import { LearningTaskReminders } from './LearningTaskReminders';
import { ExamReviewPanel } from './ExamReviewPanel';
import { ExamReviewPlan } from './ExamReviewPlan';
import { TaskRecognitionPanel } from './TaskRecognitionPanel';

@Component
export struct LearningTaskEditor {
  @Prop initialTask: LearningTask = new LearningTask();
  @Prop data: LearningContext = new LearningContext();
  @Prop isNew: boolean = true;
  @Prop sharedText: string = '';
  @Prop sharedError: string = '';
  onCancel: () => void = () => {};
  onSaved: () => void = () => {};
  onEventChanged: () => void = () => {};
  onDelete: () => void = () => {};
  onBusyChanged: (busy: boolean) => void = () => {};
  onDraftChanged: (dirty: boolean) => void = () => {};
  onPreviewReview: (exam: EasEventItem, days: number, count: number, minutes: number) => ExamReviewPlan =
    () => new ExamReviewPlan();
  onSaveReview: (plan: ExamReviewPlan, remind: boolean, closeEditor: boolean) => Promise<void> = async () => {
    throw new Error('暂时无法添加复习计划');
  };
  @State draft: LearningTask = new LearningTask();
  @State title: string = '';
  @State note: string = '';
  @State saving: boolean = false;
  @State recognizing: boolean = false;
  @State recognitionBase: LearningTask = new LearningTask();
  @State waiting: LearningTask[] = [];
  @State error: string = '';
  @State associationSheetVisible: boolean = false;
  @State associationChoices: SelectionSheetOption[] = [];
  @State private planExam: EasEventItem | undefined = undefined;
  private pickingPlanExam: boolean = false;
  @StorageProp('hita_nav_bar_vp') navBarInset: number = 16;
  private active: boolean = false;
  private initialized: boolean = false;
  private sharedEntry: boolean = false;
  private initialShare: boolean = false;
  private associationSheetDismissing: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    if (this.initialized) return;
    this.initialized = true;
    this.draft = LearningTaskRules.copy(this.initialTask);
    this.title = this.draft.title;
    this.note = this.draft.note;
    // 分享只初始化独立的新建页，不能替换正在编辑的草稿。
    if (this.isNew && (this.sharedText.trim() || this.sharedError) && this.draft.kind === LearningTaskKind.HOMEWORK &&
      !this.title && !this.note && !this.draft.subjectId && !this.draft.timetableId && !this.draft.examId &&
      !this.draft.dueAt && !this.draft.remindAt) {
      this.sharedEntry = true;
      this.initialShare = true;
      this.recognize();
    }
  }

  aboutToDisappear(): void { this.active = false; }

  private reportDraftChange(): void {
    this.onDraftChanged(this.title !== this.initialTask.title || this.note !== this.initialTask.note ||
      JSON.stringify(this.draft) !== JSON.stringify(this.initialTask));
  }

  private recognize(): void {
    if (this.saving || !this.isNew || this.waiting.length > 0) return;
    const draft = LearningTaskRules.copy(this.draft);
    draft.note = this.note;
    draft.title = this.title;
    this.recognitionBase = draft;
    this.recognizing = true;
  }

  private closeRecognition(): void {
    if (this.initialShare) {
      this.onCancel();
      return;
    }
    this.recognizing = false;
    this.reportDraftChange();
  }

  private review(rows: LearningTask[]): void {
    if (!this.active || !rows.length) return;
    if (this.initialShare) {
      this.initialShare = false;
      for (const row of rows) {
        if (!row.subjectId) row.kind = LearningTaskKind.OTHER;
      }
    }
    this.recognizing = false;
    this.waiting = rows.slice(1);
    this.draft = rows[0];
    this.title = this.draft.title;
    this.note = this.draft.note;
    this.error = '';
    this.reportDraftChange();
  }

  private update(task: LearningTask): void {
    if (!this.active || this.saving) return;
    this.draft = task;
    this.error = '';
    this.reportDraftChange();
  }

  private subjectText(): string {
    if (this.draft.kind === LearningTaskKind.OTHER) return '未关联';
    const subject: EasTermSubject | undefined = LearningTaskRules.subject(this.draft, this.data);
    return subject?.name ?? (this.draft.courseName.length > 0 ? this.draft.courseName + '（已移除）' : '选择课程');
  }

  private examText(): string {
    const exam: EasEventItem | undefined = LearningTaskRules.exam(this.draft, this.data);
    return exam === undefined ? (this.draft.examName.length > 0 ? this.draft.examName + '（已移除）' : '选择考试') :
      exam.name + ' · ' + EasTimeTools.printDate(exam.from);
  }

  private reviewNotice(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message: message }); } catch (_) {}
  }

  private openReviewPlan(): void {
    if (!this.active || this.saving || !this.isNew || this.waiting.length ||
      this.draft.kind !== LearningTaskKind.REVIEW) return;
    const exam = LearningTaskRules.exam(this.draft, this.data);
    this.error = '';
    if (exam && exam.from > Date.now()) this.planExam = exam;
    else this.chooseAssociation(true);
  }

  private async saveReviewPlan(plan: ExamReviewPlan, remind: boolean): Promise<void> {
    const exam = this.planExam;
    if (!this.active || this.saving || !exam || plan.examId !== exam.id || plan.timetableId !== exam.timetableId) {
      throw new Error('考试已变化，请重新选择');
    }
    const keepDraft = !!(this.title || this.note || this.draft.dueAt || this.draft.remindAt || !this.draft.showInToday);
    this.saving = true;
    try {
      await this.onSaveReview(plan, remind, !keepDraft);
      if (this.active && keepDraft) {
        this.planExam = undefined;
        this.reviewNotice('已添加复习计划');
      }
    } finally {
      this.saving = false;
    }
  }

  private chooseAssociation(forPlan: boolean = false): void {
    if (!this.active || this.saving || this.associationSheetVisible || this.associationSheetDismissing) return;
    const course: boolean = this.draft.kind !== LearningTaskKind.REVIEW;
    const now = Date.now();
    const choices: SelectionSheetOption[] = course ?
      this.data.subjects.map((subject: EasTermSubject): SelectionSheetOption => ({
        id: subject.id, title: subject.name, subtitle: this.timetableName(subject.timetableId)
      })) : this.data.events.filter(event => event.type === EasEventType.EXAM && (!forPlan || event.from > now))
        .sort((a, b) => a.from - b.from)
        .map((exam: EasEventItem): SelectionSheetOption => ({
          id: exam.id, title: exam.name,
          subtitle: EasTimeTools.printDate(exam.from) + ' · ' + this.timetableName(exam.timetableId)
        }));
    if (this.sharedEntry && this.draft.kind === LearningTaskKind.HOMEWORK) {
      choices.unshift({ id: '', title: '不关联课程', subtitle: '存为其他待办' });
    }
    if (choices.length === 0) {
      if (forPlan) {
        this.reviewNotice('请先导入或添加未开考的考试');
        return;
      }
      this.error = course ? '请先新建或导入课程' : '请先在考试页面导入或添加考试';
      return;
    }
    this.pickingPlanExam = forPlan;
    this.associationChoices = choices;
    this.associationSheetVisible = true;
  }

  private timetableName(id: string): string {
    return this.data.timetables.find(table => table.id === id)?.name ?? '课表';
  }

  private pickAssociation(id: string): void {
    if (!this.active || this.saving || this.associationSheetDismissing || !this.associationSheetVisible) return;
    if (this.pickingPlanExam) {
      // 试排时切换考试不改动单项复习草稿。
      const exam = this.data.events.find(item => item.id === id && item.type === EasEventType.EXAM);
      this.associationSheetVisible = false;
      if (exam && exam.from > Date.now()) this.planExam = exam;
      else this.reviewNotice('考试已变化，请重新选择');
      return;
    }
    const next: LearningTask = LearningTaskRules.copy(this.draft);
    let subject: EasTermSubject | undefined;
    if (this.sharedEntry && !id) {
      next.kind = LearningTaskKind.OTHER;
      next.timetableId = '';
    } else if (next.kind !== LearningTaskKind.REVIEW) {
      subject = this.data.subjects.find(item => item.id === id);
      if (subject === undefined) return;
      next.kind = LearningTaskKind.HOMEWORK;
      next.timetableId = subject.timetableId;
    } else {
      const exam: EasEventItem | undefined = this.data.events.find(item => item.id === id && item.type === EasEventType.EXAM);
      if (exam === undefined) return;
      next.examId = exam.id;
      next.examName = exam.name;
      next.examAt = exam.from;
      next.timetableId = exam.timetableId;
      const matches: EasTermSubject[] = this.data.subjects.filter(item => item.timetableId === exam.timetableId &&
        (exam.subjectId.length > 0 ? item.id === exam.subjectId : item.name === exam.name));
      subject = matches.length === 1 ? matches[0] : undefined;
    }
    next.subjectId = subject?.id ?? '';
    next.courseName = subject?.name ?? '';
    next.courseCode = subject?.code ?? '';
    this.associationSheetVisible = false;
    this.update(next);
  }

  private pickDate(reminder: boolean = false): void {
    if (this.saving) return;
    const previous: number = reminder ? this.draft.remindAt : this.draft.dueAt;
    this.getUIContext().showDatePickerDialog({
      selected: new Date(previous || Date.now()), start: new Date(2000, 0, 1), end: new Date(2100, 11, 31),
      onDateAccept: (date: Date) => {
        const next: LearningTask = LearningTaskRules.copy(this.draft);
        const old: Date = new Date(previous || Date.now());
        const time: number = new Date(date.getFullYear(), date.getMonth(), date.getDate(),
          previous > 0 ? old.getHours() : (reminder ? 9 : 23), previous > 0 ? old.getMinutes() : (reminder ? 0 : 59)).getTime();
        if (reminder) { next.remindAt = time; this.update(next); this.pickTime(true); }
        else { next.dueAt = time; this.update(next); }
      }
    });
  }

  private pickTime(reminder: boolean = false): void {
    if (this.saving) return;
    const time: number = reminder ? this.draft.remindAt : this.draft.dueAt;
    if (time === 0) { this.pickDate(reminder); return; }
    this.getUIContext().showTimePickerDialog({
      selected: new Date(time), useMilitaryTime: true,
      onAccept: (result: TimePickerResult) => {
        const date: Date = new Date(time);
        const next: LearningTask = LearningTaskRules.copy(this.draft);
        const picked: number = new Date(date.getFullYear(), date.getMonth(), date.getDate(), result.hour, result.minute).getTime();
        if (reminder) next.remindAt = picked;
        else { next.dueAt = picked; next.allDay = false; }
        this.update(next);
      }
    });
  }

  private nextClassDeadline(): void {
    const subject: EasTermSubject | undefined = LearningTaskRules.subject(this.draft, this.data);
    const event: EasEventItem | undefined = subject === undefined ? undefined :
      LearningTaskRules.nextClass(subject, this.data.events, Date.now());
    if (event === undefined) { this.error = '这门课程没有后续课次，请选择截止日期'; return; }
    const next: LearningTask = LearningTaskRules.copy(this.draft);
    next.dueAt = event.from; next.allDay = false;
    this.update(next);
  }

  private chooseReminder(): void {
    const options: string[] = ['不提醒', '截止时', '提前 1 小时', '提前 1 天', '自定义时间'];
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: options, selected: this.draft.remindAt > 0 ? 4 : 0, canLoop: false,
      onAccept: (result: TextPickerResult) => {
        const index: number = Number(result.index);
        if (index === 4) { this.pickDate(true); return; }
        if (index > 0 && this.draft.dueAt === 0) { this.error = '请先选择截止日期，或使用自定义提醒时间'; return; }
        const next: LearningTask = LearningTaskRules.copy(this.draft);
        next.remindAt = index === 0 ? 0 : LearningTaskRules.deadline(next) - (index === 2 ? 3600000 : index === 3 ? 86400000 : 0);
        this.update(next);
      }
    }, true));
  }

  private async save(): Promise<void> {
    if (this.saving || !this.active) return;
    const next: LearningTask = LearningTaskRules.copy(this.draft);
    next.title = this.title.trim(); next.note = this.note.trim();
    if (next.allDay || !next.dueAt || next.kind !== LearningTaskKind.REVIEW) next.reviewMinutes = 0;
    const subject: EasTermSubject | undefined = LearningTaskRules.subject(next, this.data);
    if (next.kind === LearningTaskKind.HOMEWORK && subject === undefined &&
      (this.isNew || next.subjectId !== this.initialTask.subjectId)) { this.error = '请选择关联课程'; return; }
    if (next.kind === LearningTaskKind.REVIEW && LearningTaskRules.exam(next, this.data) === undefined &&
      (this.isNew || next.examId !== this.initialTask.examId)) { this.error = '请选择关联考试'; return; }
    if (subject !== undefined) {
      next.subjectId = subject.id; next.courseName = subject.name; next.courseCode = subject.code;
    }
    this.error = LearningTaskRules.validation(next);
    if (this.error.length > 0) return;
    if (next.remindAt > 0 && (this.isNew || next.remindAt !== this.initialTask.remindAt) && next.remindAt <= Date.now()) {
      this.error = '请选择未来的提醒时间'; return;
    }
    this.saving = true; this.onBusyChanged(true);
    try {
      const context: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (next.remindAt > 0 && (this.isNew || next.remindAt !== this.initialTask.remindAt) &&
        !(await ClassReminderScheduler.requestNotification(context))) {
        this.error = '请开启通知权限，或将提醒设置为不提醒'; return;
      }
      const rdb: RdbHelper = RdbHelper.getInstance();
      await rdb.init(context);
      await rdb.saveLearningTask(next, this.isNew);
      if (next.remindAt !== this.initialTask.remindAt) await LearningTaskReminders.cancel(next.id);
      if (this.active && this.waiting.length > 0) this.review(this.waiting);
      else if (this.active) this.onSaved();
    } catch (error) {
      if (this.active) this.error = error instanceof Error && /[\u4e00-\u9fff]/.test(error.message) ? error.message : '保存失败，请重试';
    } finally { this.saving = false; this.onBusyChanged(false); }
  }

  @Builder
  private field(label: string, value: () => string, action: () => void) {
    Row({ space: 12 }) {
      Text(label).fontSize(HitaDesign.body).fontColor($r('app.color.hita_text')).flexShrink(0)
      Blank()
      Text(value()).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis }).textAlign(TextAlign.End).constraintSize({ maxWidth: '65%' })
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(HitaDesign.iconSm).fontColor([$r('app.color.hita_text_secondary')])
    }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .onClick(action).enabled(!this.saving).accessibilityText(value() ? label + '，' + value() : label)
  }

  build() {
    if (this.recognizing) {
      TaskRecognitionPanel({ data: this.data, base: this.recognitionBase,
        sharedText: this.initialShare ? this.sharedText : '', sharedError: this.initialShare ? this.sharedError : '',
        onBack: () => this.closeRecognition(), onEventChanged: () => this.onEventChanged(),
        onEdited: () => this.onDraftChanged(true), onBusy: (busy: boolean) => this.onBusyChanged(busy),
        onApply: (rows: LearningTask[]) => this.review(rows) })
    } else {
      this.form()
    }
  }

  @Builder
  private manualForm() {
    Column() {
      ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceXs }) {
          HeaderBackButton({ onBack: () => { if (!this.saving) this.onCancel(); } }).enabled(!this.saving)
          Text(this.isNew ? '添加' + (this.draft.kind === LearningTaskKind.OTHER ? '其他待办' :
            this.draft.kind === LearningTaskKind.REVIEW ? '复习任务' : '作业') : '编辑待办')
            .maxLines(1).minFontSize(HitaDesign.caption).maxFontSize(HitaDesign.title)
            .fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text')).layoutWeight(1)
          if (this.isNew && !this.waiting.length) {
            HeaderActionButton({ label: '自动识别', disabled: this.saving,
              materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.recognize() })
          }
          HeaderActionButton({ label: this.saving ? '保存中' : (this.waiting.length ? '保存并继续' : '保存'), disabled: this.saving,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => { void this.save(); } })
        }.width('100%').height(60).padding({ left: 16, right: 16 })
      }
      Scroll() {
        Column({ space: 16 }) {
          Column() {
            TextInput({ text: this.title, placeholder: '待办名称' }).fontSize(HitaDesign.body).height(56)
              .backgroundColor(Color.Transparent).maxLength(120).onChange(value => {
                this.title = value; this.error = ''; this.reportDraftChange();
              })
              .enabled(!this.saving)
            if (this.draft.kind === LearningTaskKind.HOMEWORK || (this.sharedEntry && this.data.subjects.length > 0)) {
              this.field('关联课程', () => this.subjectText(), () => this.chooseAssociation())
            } else if (this.draft.kind === LearningTaskKind.REVIEW) {
              this.field('关联考试', () => this.examText(), () => this.chooseAssociation())
              if (this.isNew && !this.waiting.length) {
                Divider().color($r('app.color.hita_divider')).margin({ left: HitaDesign.inset, right: HitaDesign.inset })
                this.field('倒排复习计划', () => '', () => this.openReviewPlan())
              }
            }
          }.width('100%').borderRadius(HitaDesign.cardRadius).backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))

          Column() {
            this.field('截止日期', () => this.draft.dueAt > 0 ? EasTimeTools.printDate(this.draft.dueAt) : '未设置', () => this.pickDate())
            if (this.draft.dueAt > 0) {
              Row() {
                Text('全天').fontSize(HitaDesign.body).fontColor($r('app.color.hita_text')).layoutWeight(1)
                Toggle({ type: ToggleType.Switch, isOn: this.draft.allDay }).enabled(!this.saving).onChange(value => {
                  const next = LearningTaskRules.copy(this.draft); next.allDay = value; this.update(next);
                })
              }.width('100%').height(52).padding({ left: 16, right: 16 })
              if (!this.draft.allDay) this.field('截止时间', () => EasTimeTools.printTime(this.draft.dueAt), () => this.pickTime())
            }
            Row({ space: 12 }) {
              if (this.draft.kind === LearningTaskKind.HOMEWORK) {
                HitaButton({ label: '下次课前', variant: HitaButtonVariant.SECONDARY,
                  buttonHeight: HitaDesign.compactControlHeight, fitContent: true, disabled: this.saving,
                  onTap: () => this.nextClassDeadline() })
              }
              if (this.draft.dueAt > 0) {
                HitaButton({ label: '清除日期', variant: HitaButtonVariant.NEUTRAL,
                  buttonHeight: HitaDesign.compactControlHeight, fitContent: true, disabled: this.saving, onTap: () => {
                    const next = LearningTaskRules.copy(this.draft); next.dueAt = 0; next.allDay = false; this.update(next);
                  } })
              }
            }.width('100%').padding({ left: 12, right: 12, bottom: 12 }).enabled(!this.saving)
          }.width('100%').borderRadius(HitaDesign.cardRadius).backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))

          Column() {
            this.field('提醒', () => this.draft.remindAt > 0 ? EasTimeTools.printDate(this.draft.remindAt) + ' ' +
              EasTimeTools.printTime(this.draft.remindAt) : '不提醒', () => this.chooseReminder())
            if (this.draft.remindAt > 0) {
              Text('提醒由系统按时间顺序安排。').fontSize(HitaDesign.caption)
                .fontColor($r('app.color.hita_text_secondary')).width('100%')
                .padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.spaceXs })
            }
            Divider().color($r('app.color.hita_divider')).margin({ left: HitaDesign.inset, right: HitaDesign.inset })
            Row() {
              Text('显示在今日页').fontSize(HitaDesign.body).fontColor($r('app.color.hita_text')).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.draft.showInToday })
                .accessibilityText('显示在今日页')
                .enabled(!this.saving)
                .onChange((value: boolean) => {
                  const next: LearningTask = LearningTaskRules.copy(this.draft);
                  next.showInToday = value;
                  this.update(next);
                })
            }.width('100%').constraintSize({ minHeight: 52 }).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
          }.width('100%').borderRadius(HitaDesign.cardRadius).backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
          TextArea({ text: this.note, placeholder: '备注（选填）' }).fontSize(HitaDesign.body).constraintSize({ minHeight: 112 })
            .maxLength(4000).backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
            .borderRadius(HitaDesign.cardRadius).onChange(value => {
              this.note = value; this.error = ''; this.reportDraftChange();
            }).enabled(!this.saving)
          if (this.error.length > 0) {
            Text(this.error).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_error')).width('100%')
          }
          if (!this.isNew) {
            HitaButton({ label: '删除待办', variant: HitaButtonVariant.DANGER, buttonHeight: HitaDesign.minTouchTarget,
              disabled: this.saving, onTap: () => this.onDelete() })
          }
        }.width('100%').padding({ left: 16, right: 16, top: 12, bottom: this.navBarInset + 24 })
      }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
    }.width('100%').height('100%')
  }

  @Builder
  private planForm(exam: EasEventItem) {
    ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
      Row({ space: HitaDesign.spaceXs }) {
        HeaderBackButton({ onBack: () => { if (!this.saving) this.planExam = undefined; } }).enabled(!this.saving)
        Text('倒排复习计划').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.hita_text')).layoutWeight(1)
      }.width('100%').height(60).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
    }
    Scroll() {
      Column({ space: HitaDesign.spaceMd }) {
        Column() {
          this.field('关联考试', () => exam.name + ' · ' + EasTimeTools.printDate(exam.from),
            () => this.chooseAssociation(true))
        }.width('100%').borderRadius(HitaDesign.cardRadius)
          .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
        ExamReviewPanel({ standalone: true,
          onPreview: (days: number, count: number, minutes: number) => this.onPreviewReview(exam, days, count, minutes),
          onSave: (plan: ExamReviewPlan, remind: boolean) => this.saveReviewPlan(plan, remind)
        })
      }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.spaceSm,
        bottom: this.navBarInset + HitaDesign.spaceLg })
    }.width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
  }

  @Builder
  private form() {
    Column() {
      if (this.planExam) {
        // 切换考试时同时重建考试标题和时段，避免沿用上一次的预览和回调。
        ForEach([this.planExam], (item: EasEventItem) => {
          this.planForm(item)
        }, (item: EasEventItem) => JSON.stringify([item.timetableId, item.id, item.from]))
      } else {
        this.manualForm()
      }
    }.width('100%').height('100%')
    .bindSheet($$this.associationSheetVisible, this.associationSheet(), CompatibleSheetMaterial.options({
      height: SheetSize.MEDIUM,
      dragBar: true,
      showClose: false,
      preferType: SheetType.BOTTOM,
      backgroundColor: $r('app.color.hita_surface'),
      maskColor: $r('app.color.hita_sheet_mask'),
      onWillDisappear: () => { this.associationSheetDismissing = true; },
      onDisappear: () => {
        this.associationSheetVisible = false;
        this.associationChoices = [];
        this.pickingPlanExam = false;
        this.associationSheetDismissing = false;
      }
    }))
  }

  @Builder
  private associationSheet() {
    SheetContent({ fillHeight: true }) {
      SelectionSheetList({ title: this.draft.kind === LearningTaskKind.REVIEW ? '选择关联考试' : '选择关联课程',
        options: this.associationChoices, onSelect: (id: string) => this.pickAssociation(id) })
    }
  }
}

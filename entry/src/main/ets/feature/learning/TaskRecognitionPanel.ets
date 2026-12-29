import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { EasEventItem, EasEventType, EasTermSubject, EasTimetable, newId } from '../../common/model/timetable/TimetableModels';
import { LearningContext, LearningTask, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { EasTimeTools } from '../../common/util/EasTimeTools';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { CompatiblePickerMaterial } from '../../common/theme/CompatiblePickerMaterial';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HeaderBackButton } from '../../common/components/HeaderBackButton';
import { HeaderActionButton } from '../../common/components/HeaderActionButton';
import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { HitaListRow } from '../../common/components/HitaListRow';
import { PersonalReminderPicker } from '../timetable/ui/PersonalReminderPicker';
import { TimetableSelectionStore } from '../timetable/data/TimetableSelectionStore';
import { TimetableResolver } from '../timetable/data/TimetableResolver';
import { TaskPhotoReader } from './TaskPhotoReader';
import { RecognizedTask, TaskRecognition } from './TaskRecognition';

@Component
export struct TaskRecognitionPanel {
  @Prop data: LearningContext = new LearningContext();
  @Prop base: LearningTask = new LearningTask();
  @Prop sharedText: string = '';
  @Prop sharedError: string = '';
  onBack: () => void = () => {};
  onApply: (rows: LearningTask[]) => void = () => {};
  onEventChanged: () => void = () => {};
  onEdited: () => void = () => {};
  onBusy: (busy: boolean) => void = () => {};
  @State input: string = '';
  @State error: string = '';
  @State scanning: boolean = false;
  @State writing: boolean = false;
  @State results: RecognizedTask[] = [];
  @State selected: number[] = [];
  @State added: number[] = [];
  @State previewIndex: number = -1;
  @State preview: EasEventItem = new EasEventItem();
  @State previewDay: number = 0;
  @State reminderMinutes: number = -1;
  @StorageProp('hita_nav_bar_vp') navBarInset: number = 16;
  private active: boolean = false;
  private shareOpened: boolean = false;
  private sharedEntry: boolean = false;
  private readonly inserted: Map<number, EasEventItem> = new Map<number, EasEventItem>();
  private table?: EasTimetable;
  private events: EasEventItem[] = [];
  private run: number = 0;

  aboutToAppear(): void { this.active = true; }
  aboutToDisappear(): void { this.active = false; }

  private get busy(): boolean {
    return this.scanning || this.writing;
  }

  private openShare(): void {
    // 首次挂载后才能使用 UIContext。从日程或考试预览返回时保留用户的修改和勾选。
    if (!this.active || this.shareOpened) return;
    this.shareOpened = true;
    this.sharedEntry = !!this.sharedText || !!this.sharedError;
    if (!this.sharedEntry) return;
    this.input = this.sharedText.slice(0, 8000);
    this.error = this.sharedText.length > 8000 ? '仅保留前 8000 字，请核对后识别' : this.sharedError;
    if (this.input.trim() && !this.error) void this.scan(false, true);
  }

  private edit(text: string): void {
    if (this.busy || this.input === text) return;
    this.input = text;
    this.error = '';
    this.results = [];
    this.selected = [];
    this.added = [];
    this.onEdited();
  }

  private async scan(photo: boolean, automatic: boolean = false): Promise<void> {
    if (this.busy || !this.active) return;
    this.scanning = true;
    this.error = '';
    try {
      if (!automatic) this.getUIContext().getFocusController().clearFocus();
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (photo) {
        const text = await TaskPhotoReader.pick();
        if (!text || !this.active) return;
        if (text.length > 8000) { this.error = '文字过长，请裁切图片后重试'; return; }
        this.input = text;
        this.onEdited();
      }
      this.results = [];
      this.selected = [];
      this.added = [];
      this.inserted.clear();
      const db = RdbHelper.getInstance();
      const id = this.base.timetableId || await TimetableSelectionStore.loadForQuery(context);
      if (!this.active) return;
      this.table = id ? this.data.timetables.find(sheet => sheet.id === id) : await TimetableResolver.getForDisplay(db, true);
      const tasks = await db.getLearningTasks(true);
      if (!this.active) return;
      const events = this.table ? await db.getEventsOfTimetable(this.table.id, true) : [];
      if (!this.active) return;
      this.events = events;
      const rows = TaskRecognition.scan(this.input, Date.now(), this.table);
      if (!rows.length) { this.error = '未找到待办，请补充通知内容'; return; }
      const selected: number[] = [];
      for (let index = 0; index < rows.length; index++) {
        const row = rows[index];
        row.duplicate = tasks.some(task => task.title.trim() === row.title && (task.dueAt === row.dueAt ||
          (row.allDay && LearningTaskRules.dayStart(task.dueAt) === row.dueAt)));
        if (!row.duplicate && !row.warning) selected.push(index);
        if (!this.table && (row.until > row.dueAt || row.looksLikeExam())) row.conflict = '请先选择时间表';
        else if (this.table && row.until > row.dueAt) {
          if (row.dueAt < this.table.startTime || LearningTaskRules.dayStart(row.until - 1) > this.table.endTime) {
            row.conflict = '超出当前时间表日期';
          } else {
            const other = events.find(event => event.type !== EasEventType.TAG &&
              row.dueAt < event.to && row.until > event.from);
            if (other) row.conflict = '与“' + other.name + '”时间冲突';
          }
        }
      }
      this.run++;
      this.selected = selected;
      this.results = rows;
    } catch (error) {
      if (this.active) this.error = error instanceof Error && /[\u4e00-\u9fff]/.test(error.message) ?
        error.message : '识别失败，请检查内容或粘贴文字';
    } finally { if (this.active) this.scanning = false; }
  }

  private timeText(item: RecognizedTask): string {
    if (!item.dueAt) return '';
    return (item.homework && !item.until ? '截止 ' : '') +
      EasTimeTools.printDate(item.dueAt) + (item.allDay ? ' 全天' : ' ' + EasTimeTools.printTime(item.dueAt)) +
      (item.until > 0 ? '–' + EasTimeTools.printTime(item.until) : '');
  }

  private choose(index: number, checked: boolean): void {
    if (this.selected.includes(index) !== checked) {
      this.selected = checked ? this.selected.concat([index]) : this.selected.filter(i => i !== index);
    }
  }

  private apply(): void {
    if (!this.active || this.busy || !this.selected.length) return;
    // 原课表已删除时不从其他学期或账号自动配课，仍可在编辑页手动指定。
    const context = this.sharedEntry && !this.table ? new LearningContext() : this.data;
    const drafts = this.results.filter((row: RecognizedTask, i: number) => this.selected.includes(i))
      .map((row: RecognizedTask): LearningTask => {
        const draft = TaskRecognition.fill(row, this.base, context, this.table);
        draft.id = newId();
        return draft;
      });
    this.onApply(drafts);
  }

  private openPreview(index: number, exam: boolean): void {
    const row = this.results[index];
    if (!this.active || this.busy || !this.table || !row || this.added.includes(index)) return;
    this.error = '';
    this.reminderMinutes = -1;
    this.preview = exam ? row.asExam(this.table.id, this.data.subjects) : row.asEvent(this.table.id);
    if (!exam && row.allDay) this.preview.from = 0;
    this.previewDay = row.dueAt ? LearningTaskRules.dayStart(row.dueAt) : 0;
    this.previewIndex = index;
  }

  private chooseSubject(): void {
    const subjects: EasTermSubject[] = this.data.subjects.filter(subject => subject.timetableId === this.preview.timetableId);
    const names: string[] = subjects.map(subject => subject.name + (subject.code ? ' · ' + subject.code : ''));
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: ['不关联课程'].concat(names), canLoop: false,
      selected: subjects.findIndex(subject => subject.id === this.preview.subjectId) + 1,
      onAccept: (result: TextPickerResult) => {
        const subject = subjects[Number(result.index) - 1];
        this.preview.subjectId = subject?.id ?? '';
        if (subject) this.preview.name = subject.name;
        this.error = '';
      }
    }, true));
  }

  private chooseDay(): void {
    this.getUIContext().showDatePickerDialog({
      selected: new Date(this.previewDay || Date.now()), start: new Date(2000, 0, 1), end: new Date(2100, 11, 31),
      onDateAccept: (date: Date) => {
        this.previewDay = LearningTaskRules.dayStart(date.getTime());
        this.preview.from = this.onDay(this.preview.from);
        this.preview.to = this.onDay(this.preview.to);
        this.error = '';
      }
    });
  }

  private onDay(time: number): number {
    if (!time) return 0;
    const value = new Date(time);
    return new Date(this.previewDay).setHours(value.getHours(), value.getMinutes(), 0, 0);
  }

  private chooseTime(start: boolean): void {
    if (!this.previewDay) { this.error = '请先选择日期'; return; }
    const time = start ? this.preview.from : this.preview.to;
    this.getUIContext().showTimePickerDialog({
      selected: new Date(time || this.preview.from || Date.now()), useMilitaryTime: true,
      onAccept: (result: TimePickerResult) => {
        const value = new Date(this.previewDay).setHours(result.hour, result.minute, 0, 0);
        if (start) this.preview.from = value;
        else this.preview.to = value;
        this.error = '';
      }
    });
  }

  private overlap(): string {
    const event = this.preview;
    if (!event.from || event.to <= event.from) return '';
    if (this.events.some(row => RdbHelper.sameExamSitting(row, event))) return '这场考试已在考试列表中';
    const other = this.events.find(row => row.type !== EasEventType.TAG && row.from < event.to && row.to > event.from);
    return other ? '与“' + other.name + '”时间冲突' : '';
  }

  private async savePreview(): Promise<void> {
    const index = this.previewIndex;
    if (!this.active || this.busy || !this.table || index < 0 || this.added.includes(index)) return;
    const event = this.preview;
    const exam = event.type === EasEventType.EXAM;
    event.name = event.name.trim();
    event.place = event.place.trim();
    if (!event.name) { this.error = exam ? '请填写考试名称' : '请填写日程名称'; return; }
    if (!this.previewDay || !event.from || event.to <= event.from || event.to <= Date.now()) {
      this.error = '请核对日期和起止时间';
      return;
    }
    if (!exam) {
      if (this.reminderMinutes > 0 && event.from - this.reminderMinutes * 60000 <= Date.now()) {
        this.error = '请选择未来的提醒时间';
        return;
      }
      event.personalReminderMinutes = this.reminderMinutes;
    }
    this.writing = true;
    this.error = '';
    this.onBusy(true);
    try {
      const db = RdbHelper.getInstance();
      if (exam) await db.addRecognizedExam(event);
      else await db.addPersonalEvent(event);
      this.onEventChanged();
      if (this.active) {
        this.inserted.set(index, event);
        this.events.push(event);
        this.added = this.added.concat([index]);
        this.choose(index, false);
        this.previewIndex = -1;
      }
    } catch (error) {
      if (this.active) this.error = error instanceof Error && /[\u4e00-\u9fff]/.test(error.message) ? error.message : '添加失败，请重试';
    } finally {
      this.writing = false;
      this.onBusy(false);
    }
  }

  private async undo(index: number): Promise<void> {
    const event = this.inserted.get(index);
    if (!this.active || this.busy || !event) return;
    this.writing = true;
    this.onBusy(true);
    this.error = '';
    try {
      await RdbHelper.getInstance().deleteEvent(event.id, event);
      this.onEventChanged();
      this.inserted.delete(index);
      this.events = this.events.filter(row => row.id !== event.id);
      this.added = this.added.filter(i => i !== index);
    } catch (_) {
      if (this.active) this.error = '记录已变化或无法撤销，请在时间表中核对';
    } finally {
      this.writing = false;
      this.onBusy(false);
    }
  }

  @Builder
  private result(item: RecognizedTask, index: number) {
    Column({ space: HitaDesign.spaceXs }) {
      Row({ space: HitaDesign.spaceSm }) {
        Checkbox().select(this.selected.includes(index)).selectedColor(HitaColors.primary)
          .accessibilityText('填入待办 ' + item.title).onChange(checked => this.choose(index, checked))
        Text(item.title).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.hita_text')).layoutWeight(1)
      }.width('100%').constraintSize({ minHeight: HitaDesign.minTouchTarget })
      if (item.homework?.details) {
        Text(item.homework.details).fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).width('100%')
      }
      if (item.dueAt || item.place) {
        Text([this.timeText(item), item.place].filter(value => !!value).join(' · '))
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).width('100%')
      }
      if (item.warning || item.conflict || item.duplicate) {
        Text([item.warning, item.conflict, item.duplicate ? '已有同名待办' : ''].filter(value => !!value).join(' · '))
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_error')).width('100%')
      }
      if (this.added.includes(index)) {
        HitaButton({ label: this.inserted.get(index)?.type === EasEventType.EXAM ? '撤销添加考试' : '撤销添加日程',
          variant: HitaButtonVariant.NEUTRAL, disabled: this.busy,
          onTap: () => { void this.undo(index); } }).margin({ top: HitaDesign.spaceSm })
      } else if (this.table && (item.until > 0 || item.looksLikeExam() || (this.sharedEntry && !item.homework))) {
        Row({ space: HitaDesign.spaceSm }) {
          if ((item.until > Date.now() && !item.conflict) || (this.sharedEntry && !item.until)) {
            HitaButton({ label: '添加日程', variant: HitaButtonVariant.SECONDARY, disabled: this.busy,
              onTap: () => this.openPreview(index, false) }).layoutWeight(1)
          }
          HitaButton({ label: '添加考试', variant: HitaButtonVariant.SECONDARY, disabled: this.busy,
            onTap: () => this.openPreview(index, true) }).layoutWeight(1)
        }.width('100%').margin({ top: HitaDesign.spaceSm })
      }
    }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset,
      top: HitaDesign.spaceXs, bottom: HitaDesign.spaceMd })
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface'))).borderRadius(HitaDesign.cardRadius)
  }

  @Builder
  private previewForm() {
    Column() {
      ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceMd }) {
          HeaderBackButton({ onBack: () => { this.previewIndex = -1; this.error = ''; } }).enabled(!this.busy)
          Text(this.preview.type === EasEventType.EXAM ? '核对考试' : '核对日程')
            .fontSize(HitaDesign.title).fontWeight(FontWeight.Medium).fontColor(HitaColors.onSurface).layoutWeight(1)
          HeaderActionButton({ label: this.busy ? '保存中' : '保存', disabled: this.busy,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => { void this.savePreview(); } })
        }.width('100%').height(60).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Scroll() {
        Column({ space: HitaDesign.spaceMd }) {
          Text(this.table?.name ?? '').fontSize(HitaDesign.caption).fontColor(HitaColors.onSurfaceVariant).width('100%')
          TextInput({ text: this.preview.name, placeholder: this.preview.type === EasEventType.EXAM ? '考试名称' : '日程名称' })
            .fontSize(HitaDesign.body).maxLength(120).accessibilityText('名称')
            .onChange(value => {
              if (this.preview.name !== value) this.preview.subjectId = '';
              this.preview.name = value;
              this.error = '';
            })
          TextInput({ text: this.preview.place, placeholder: this.preview.type === EasEventType.EXAM ? '考场（选填）' : '地点（选填）' })
            .fontSize(HitaDesign.body).maxLength(120).accessibilityText('地点')
            .onChange(value => { this.preview.place = value; })
          Column() {
            if (this.preview.type === EasEventType.EXAM) {
              HitaListRow({ title: '关联课程', showIcon: false,
                subtitle: this.data.subjects.find(subject => subject.id === this.preview.subjectId)?.name ?? '未关联',
                onTap: () => this.chooseSubject() })
            }
            HitaListRow({ title: '日期', showIcon: false, divider: this.preview.type === EasEventType.EXAM,
              value: this.previewDay ? EasTimeTools.printDate(this.previewDay) : '选择日期', onTap: () => this.chooseDay() })
            HitaListRow({ title: '开始', showIcon: false, divider: true,
              value: this.preview.from ? EasTimeTools.printTime(this.preview.from) : '选择时间', onTap: () => this.chooseTime(true) })
            HitaListRow({ title: '结束', showIcon: false, divider: true,
              value: this.preview.to ? EasTimeTools.printTime(this.preview.to) : '选择时间', onTap: () => this.chooseTime(false) })
            if (this.preview.type === EasEventType.OTHER) {
              PersonalReminderPicker({ minutes: this.reminderMinutes, onChange: (value: number) => {
                this.reminderMinutes = value;
                this.error = '';
              } })
            }
          }.width('100%').backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
            .borderRadius(HitaDesign.cardRadius)
          if (this.error || this.overlap()) {
            Text(this.error || this.overlap()).fontSize(HitaDesign.caption).fontColor(HitaColors.error).width('100%')
          }
          Text(this.results[this.previewIndex]?.source ?? '').fontSize(HitaDesign.caption)
            .fontColor(HitaColors.onSurfaceVariant).width('100%')
        }.enabled(!this.busy).width('100%').padding(HitaDesign.inset)
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
    }.width('100%').height('100%').padding({ bottom: this.navBarInset + HitaDesign.spaceMd })
  }

  build() {
    if (this.previewIndex >= 0) {
      this.previewForm()
    } else {
      this.scanForm()
    }
  }

  @Builder
  private scanForm() {
    Column() {
      ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceMd }) {
          HeaderBackButton({ onBack: () => this.onBack() }).enabled(!this.writing)
          Text('自动识别').fontSize(HitaDesign.title).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.hita_text')).layoutWeight(1)
          HeaderActionButton({ label: this.busy ? '处理中' : '识别', disabled: this.busy || !this.input.trim(),
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => { void this.scan(false); } })
        }.width('100%').height(60).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
      }
      Scroll() {
        Column({ space: HitaDesign.spaceMd }) {
          TextArea({ text: this.input, placeholder: '粘贴作业、考试或日程通知' })
            .fontSize(HitaDesign.body).height(152).maxLength(8000).enabled(!this.busy)
            .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
            .borderRadius(HitaDesign.cardRadius).onChange(value => this.edit(value))
          HitaButton({ label: '从图片识别', variant: HitaButtonVariant.SECONDARY, disabled: this.busy,
            onTap: () => { void this.scan(true); } })
          if (this.error) {
            Text(this.error).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_error')).width('100%')
          }
          ForEach(this.results, (row: RecognizedTask, index: number) => {
            this.result(row, index)
          }, (_row: RecognizedTask, i: number) => this.run.toString() + '-' + i)
        }.width('100%').padding(HitaDesign.inset)
      }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      if (this.results.length > 0) {
        HitaButton({ label: this.selected.length > 1 ? '依次填写 ' + this.selected.length + ' 项' : '填入待办',
          disabled: this.busy || !this.selected.length, onTap: () => this.apply() })
          .padding({ left: HitaDesign.inset, right: HitaDesign.inset, top: HitaDesign.spaceSm })
      }
    }.width('100%').height('100%').padding({ bottom: this.navBarInset + HitaDesign.spaceMd })
      .onAppear(() => this.openShare())
  }
}

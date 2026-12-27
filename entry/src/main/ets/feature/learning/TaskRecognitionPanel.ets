import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { EasEventItem, EasEventType, EasTimetable, newId } from '../../common/model/timetable/TimetableModels';
import { LearningContext, LearningTask, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { EasTimeTools } from '../../common/util/EasTimeTools';
import { HitaColors } from '../../common/theme/HitaColors';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HeaderBackButton } from '../../common/components/HeaderBackButton';
import { HeaderActionButton } from '../../common/components/HeaderActionButton';
import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { TimetableSelectionStore } from '../timetable/data/TimetableSelectionStore';
import { TimetableResolver } from '../timetable/data/TimetableResolver';
import { TaskPhotoReader } from './TaskPhotoReader';
import { RecognizedTask, TaskRecognition } from './TaskRecognition';

@Component
export struct TaskRecognitionPanel {
  @Prop data: LearningContext = new LearningContext();
  @Prop base: LearningTask = new LearningTask();
  onBack: () => void = () => {};
  onApply: (rows: LearningTask[]) => void = () => {};
  onEdited: () => void = () => {};
  onBusy: (busy: boolean) => void = () => {};
  @State input: string = '';
  @State error: string = '';
  @State busy: boolean = false;
  @State results: RecognizedTask[] = [];
  @State selected: number[] = [];
  @State added: number[] = [];
  @StorageProp('hita_nav_bar_vp') navBarInset: number = 16;
  private active: boolean = false;
  private readonly inserted: Map<number, EasEventItem> = new Map<number, EasEventItem>();
  private table?: EasTimetable;
  private run: number = 0;

  aboutToAppear(): void { this.active = true; }
  aboutToDisappear(): void { this.active = false; }

  private edit(text: string): void {
    if (this.busy || this.input === text) return;
    this.input = text;
    this.error = '';
    this.results = [];
    this.selected = [];
    this.added = [];
    this.onEdited();
  }

  private async scan(photo: boolean): Promise<void> {
    if (this.busy || !this.active) return;
    this.busy = true;
    this.error = '';
    this.getUIContext().getFocusController().clearFocus();
    try {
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
      this.table = id ? this.data.timetables.find(sheet => sheet.id === id) : await TimetableResolver.getForDisplay(db, true);
      const tasks = await db.getLearningTasks(true);
      const events = this.table ? await db.getEventsOfTimetable(this.table.id, true) : [];
      if (!this.active) return;
      const rows = TaskRecognition.scan(this.input, Date.now(), this.table);
      if (!rows.length) { this.error = '未找到待办，请补充通知内容'; return; }
      const selected: number[] = [];
      for (let index = 0; index < rows.length; index++) {
        const row = rows[index];
        row.duplicate = tasks.some(task => task.title.trim() === row.title && (task.dueAt === row.dueAt ||
          (row.allDay && LearningTaskRules.dayStart(task.dueAt) === row.dueAt)));
        if (!row.duplicate) selected.push(index);
        if (row.until > row.dueAt) {
          if (!this.table) row.conflict = '请先选择时间表';
          else if (row.dueAt < this.table.startTime || LearningTaskRules.dayStart(row.until - 1) > this.table.endTime) {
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
    } finally { this.busy = false; }
  }

  private timeText(item: RecognizedTask): string {
    if (!item.dueAt) return '';
    return EasTimeTools.printDate(item.dueAt) + (item.allDay ? ' 全天' : ' ' + EasTimeTools.printTime(item.dueAt)) +
      (item.until > 0 ? '–' + EasTimeTools.printTime(item.until) : '');
  }

  private choose(index: number, checked: boolean): void {
    if (this.selected.includes(index) !== checked) {
      this.selected = checked ? this.selected.concat([index]) : this.selected.filter(i => i !== index);
    }
  }

  private apply(): void {
    if (!this.active || this.busy || !this.selected.length) return;
    const drafts = this.results.filter((row: RecognizedTask, i: number) => this.selected.includes(i))
      .map((row: RecognizedTask): LearningTask => {
        const draft = TaskRecognition.fill(row, this.base, this.data, this.table);
        draft.id = newId();
        return draft;
      });
    this.onApply(drafts);
  }

  private async add(index: number): Promise<void> {
    const table = this.table;
    const row = this.results[index];
    if (!this.active || this.busy || !table || !row || this.added.includes(index) || row.conflict) return;
    this.busy = true;
    this.error = '';
    this.onBusy(true);
    try {
      const answer = await this.getUIContext().getPromptAction().showDialog({
        title: '添加到“' + table.name + '”？',
        message: [row.title, this.timeText(row), row.place].filter(value => !!value).join('\n'),
        buttons: [{ text: '取消', color: $r('app.color.hita_text_secondary') }, { text: '添加日程', color: HitaColors.primary }]
      });
      if (answer.index !== 1 || !this.active) return;
      const event = row.asEvent(table.id);
      await RdbHelper.getInstance().addPersonalEvent(event);
      if (this.active) {
        this.inserted.set(index, event);
        this.added = this.added.concat([index]);
        this.choose(index, false);
      }
    } catch (error) {
      if (this.active) this.error = error instanceof Error && /[\u4e00-\u9fff]/.test(error.message) ? error.message : '添加失败，请重试';
    } finally {
      this.busy = false;
      this.onBusy(false);
    }
  }

  private async undo(index: number): Promise<void> {
    const event = this.inserted.get(index);
    if (!this.active || this.busy || !event) return;
    this.busy = true;
    this.onBusy(true);
    this.error = '';
    try {
      await RdbHelper.getInstance().deleteEvent(event.id, event);
      this.inserted.delete(index);
      this.added = this.added.filter(i => i !== index);
    } catch (_) {
      if (this.active) this.error = '日程已变化或无法撤销，请在时间表中核对';
    } finally {
      this.busy = false;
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
      if (item.dueAt || item.place) {
        Text([this.timeText(item), item.place].filter(value => !!value).join(' · '))
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary')).width('100%')
      }
      if (item.warning || item.conflict || item.duplicate) {
        Text([item.warning, item.conflict, item.duplicate ? '已有同名待办' : ''].filter(value => !!value).join(' · '))
          .fontSize(HitaDesign.caption).fontColor($r('app.color.hita_error')).width('100%')
      }
      if (this.added.includes(index)) {
        HitaButton({ label: '撤销加入时间表', variant: HitaButtonVariant.NEUTRAL, disabled: this.busy,
          onTap: () => { void this.undo(index); } }).margin({ top: HitaDesign.spaceSm })
      } else if (item.until > 0 && !item.conflict && item.until > Date.now()) {
        HitaButton({ label: '加入时间表', variant: HitaButtonVariant.SECONDARY, disabled: this.busy,
          onTap: () => { void this.add(index); } }).margin({ top: HitaDesign.spaceSm })
      }
    }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset,
      top: HitaDesign.spaceXs, bottom: HitaDesign.spaceMd })
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface'))).borderRadius(HitaDesign.cardRadius)
  }

  build() {
    Column() {
      ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: HitaDesign.spaceMd }) {
          HeaderBackButton({ onBack: () => this.onBack() }).enabled(!this.busy)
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
  }
}

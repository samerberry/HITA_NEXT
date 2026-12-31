import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { LearningContext, LearningTask, LearningTaskKind, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { EasEventItem, EasEventType, EasTermSubject, newId } from '../../common/model/timetable/TimetableModels';
import { EasTimeTools } from '../../common/util/EasTimeTools';
import { ScheduleChangeSignal } from '../../common/util/ScheduleChangeSignal';
import { HitaDesign } from '../../common/theme/HitaDesign';
import { CompatibleSheetMaterial } from '../../common/theme/CompatibleSheetMaterial';
import { CompatiblePickerMaterial } from '../../common/theme/CompatiblePickerMaterial';
import { ClassReminderScheduler } from '../timetable/data/ClassReminderScheduler';
import { ClassReminderStore } from '../timetable/data/ClassReminderStore';
import { ImmersiveHeader } from '../../common/components/ImmersiveHeader';
import { HeaderBackButton } from '../../common/components/HeaderBackButton';
import { HeaderActionButton } from '../../common/components/HeaderActionButton';
import { HitaButton, HitaButtonVariant } from '../../common/components/HitaButton';
import { CourseModeSegment } from '../timetable/views/CourseModeSegment';
import { LearningTaskEditor } from './LearningTaskEditor';
import { LearningTaskReminders } from './LearningTaskReminders';
import { ExamReviewPanel } from './ExamReviewPanel';
import { ExamReviewPlan } from './ExamReviewPlan';
import { HitaListRow, HitaRowAccessory } from '../../common/components/HitaListRow';
import { SelectionSheetList, SelectionSheetOption } from '../../common/components/SelectionSheetList';
import { SheetContent } from '../../common/components/SheetContent';
import { HOMEWORK_REMINDER_MINUTES, HomeworkBoard, platformName } from './platform/HomeworkBoard';
import { HomeworkCourses } from './platform/HomeworkCourses';
import { HomeworkPlatforms } from './platform/HomeworkPlatforms';
import { HomeworkManager } from './platform/HomeworkManager';
import { HomeworkService } from './platform/HomeworkService';

const TASK_PAGE_DURATION: number = 220;
const CHECK_DURATION: number = 120;
const REGROUP_DURATION: number = 250;

@Component
export struct LearningTasksPanel {
  @Prop subjectId: string = '';
  @Prop timetableId: string = '';
  @Prop examId: string = '';
  @Prop filterKind: string = '';
  @Prop @Watch('onTaskRequestChanged') initialTaskId: string = '';
  onRequestHandled: (id: string) => void = () => {};
  onClose: () => void = () => {};
  onBusyChanged: (busy: boolean) => void = () => {};
  @State tasks: LearningTask[] = [];
  @State data: LearningContext = new LearningContext();
  @State loading: boolean = true;
  @State error: string = '';
  private readonly kinds: string[] = [LearningTaskKind.HOMEWORK, LearningTaskKind.REVIEW, LearningTaskKind.OTHER];
  @State selectedKind: string = LearningTaskKind.HOMEWORK;
  @State editing: boolean = false;
  @State isNew: boolean = true;
  @State draft: LearningTask = new LearningTask();
  @State busy: boolean = false;
  @State private previewTaskId: string = '';
  @State private previewDone: boolean = false;
  @State showCompleted: boolean = false;
  @State private showHidden: boolean = false;
  @State private hiddenTasks: LearningTask[] = [];
  @State now: number = Date.now();
  @State private managingPlatforms: boolean = false;
  @State private managingTasks: boolean = false;
  @State private boards: HomeworkBoard[] = [];
  @State private refreshing: boolean = false;
  @State private refreshError: string = '';
  @State private courseSheetVisible: boolean = false;
  @State private courseQuery: string = '';
  @State private courseOptions: SelectionSheetOption[] = [];
  private courseSheetDismissing: boolean = false;
  private courseTask?: LearningTask;
  private courseChoices?: HomeworkCourses;
  private boardGeneration: number = 0;
  @StorageProp('hita_nav_bar_vp') navBarInset: number = 16;
  private active: boolean = false;
  private generation: number = 0;
  private signalKey: string = 'learning-panel-' + newId();
  private timer: number = -1;
  private requestedTaskId: string = '';
  private confirmingTaskSwitch: boolean = false;
  private draftDirty: boolean = false;

  aboutToAppear(): void {
    this.active = true;
    if (this.filterKind.length > 0) this.selectedKind = this.filterKind;
    ScheduleChangeSignal.subscribe(this.signalKey, () => {
      if (!this.editing && !this.busy) void this.load();
      if (!this.examId) void this.readBoards();
    });
    this.scheduleClock();
    this.receiveTaskRequest();
    this.load().then(() => {
      if (this.active && !this.examId && !this.error) void this.refreshPlatforms(true);
    });
  }

  aboutToDisappear(): void {
    this.active = false; this.generation++;
    clearTimeout(this.timer);
    ScheduleChangeSignal.unsubscribe(this.signalKey);
  }

  private scheduleClock(): void {
    clearTimeout(this.timer);
    if (!this.active) return;
    const now = Date.now();
    let next = now + 30000;
    for (const board of this.boards) {
      for (const item of board.items) {
        const expiry = LearningTaskRules.assessmentExpiry(board.platform, item.assessment ?? '', item.dueAt);
        if (expiry > now && expiry < next) next = expiry;
      }
    }
    this.now = now;
    this.timer = setTimeout(() => this.scheduleClock(), next - now);
  }

  private async readBoards(): Promise<void> {
    const generation = ++this.boardGeneration;
    try {
      const boards = await HomeworkService.boards();
      if (this.active && generation === this.boardGeneration) {
        this.boards = boards;
        this.scheduleClock();
        this.hiddenTasks = HomeworkBoard.tasks(boards, Date.now(), true).sort(LearningTaskRules.compareDeadlines);
        if (!this.hiddenTasks.length) this.showHidden = false;
      }
    } catch (_) {
      if (this.active && generation === this.boardGeneration) this.refreshError = '平台记录读取失败';
    }
  }

  private async refreshPlatforms(automatic: boolean): Promise<void> {
    if (this.refreshing || !this.active) return;
    this.refreshing = true;
    this.refreshError = '';
    try {
      await this.readBoards();
      if (!this.active) return;
      await Promise.all(this.boards.map(async (board: HomeworkBoard): Promise<void> => {
        try {
          await HomeworkService.refresh(board.platform, automatic);
        } catch (error) {
          if (this.active && HomeworkService.reason(error as Error) !== 'busy') this.refreshError = '部分平台未更新';
        }
      }));
    } finally {
      if (this.active) {
        this.refreshing = false;
        await this.readBoards();
      }
    }
  }

  private platformSummary(): string {
    if (!this.boards.length) return 'GeniusTA、Grader、雨课堂';
    if (this.refreshing) return '正在同步作业';
    const stale = this.boards.filter(board => !!board.warning);
    if (stale.length) return stale.map(board => platformName(board.platform)).join('、') + ' 未完整更新';
    return '已连接' + this.boards.map(board => platformName(board.platform)).join('、');
  }

  private async load(animateRegroup: boolean = false): Promise<void> {
    const generation: number = ++this.generation;
    try {
      const rdb: RdbHelper = RdbHelper.getInstance();
      await rdb.init(this.getUIContext().getHostContext() as common.Context);
      const data: LearningContext = await rdb.getLearningContext();
      const tasks: LearningTask[] = await rdb.getLearningTasks(!this.examId);
      if (!this.active || generation !== this.generation) return;
      this.data = data; this.error = ''; this.now = Date.now();
      if (animateRegroup) {
        this.getUIContext().animateTo({ duration: REGROUP_DURATION, curve: Curve.EaseOut }, () => {
          this.tasks = tasks;
          this.previewTaskId = '';
        });
      } else {
        this.tasks = tasks;
      }
      if (this.requestedTaskId) void this.openRequestedTask();
    } catch (_) { if (this.active && generation === this.generation) this.error = '待办加载失败，请重试'; }
    finally { if (this.active && generation === this.generation) this.loading = false; }
  }

  private receiveTaskRequest(): void {
    if (!this.initialTaskId) return;
    this.requestedTaskId = this.initialTaskId;
    this.onRequestHandled(this.initialTaskId);
  }

  private onTaskRequestChanged(): void {
    if (!this.active || !this.initialTaskId) return;
    this.receiveTaskRequest();
    if (!this.busy) void this.load();
  }

  private async openRequestedTask(): Promise<void> {
    if (this.busy || this.courseSheetVisible || this.courseSheetDismissing || this.confirmingTaskSwitch || !this.requestedTaskId) return;
    if (this.editing && this.draftDirty && this.draft.id !== this.requestedTaskId &&
      this.tasks.some(item => item.id === this.requestedTaskId)) {
      this.confirmingTaskSwitch = true;
      let discard: boolean = false;
      try {
        const choice = await this.getUIContext().getPromptAction().showDialog({
          title: '当前待办尚未保存',
          message: '放弃本次修改，打开刚刚点选的待办？',
          buttons: [{ text: '继续编辑', color: $r('app.color.hita_primary') },
            { text: '放弃并切换', color: $r('app.color.hita_error') }]
        });
        discard = choice.index === 1;
      } catch (_) {} finally { this.confirmingTaskSwitch = false; }
      if (!this.active) return;
      if (!discard) { this.requestedTaskId = ''; return; }
    }
    // A second desktop tap can arrive while the decision is on screen.
    const remote = this.requestedTaskId.startsWith('remote-');
    const task = this.tasks.find(item => item.id === this.requestedTaskId && !LearningTaskRules.platformExpired(item, Date.now()));
    this.requestedTaskId = '';
    if (task === undefined) {
      if (remote) {
        this.getUIContext().getPromptAction().showToast({ message: '这条作业已不在待办列表中' });
        return;
      }
      this.error = '这条待办已被删除';
      if (this.editing) this.getUIContext().getPromptAction().showToast({ message: this.error });
      return;
    }
    if (this.editing && this.draft.id === task.id) return;
    if (this.filterKind.length === 0) this.selectedKind = task.kind;
    this.edit(task, false);
  }

  private scoped(kind: string = this.selectedKind, source: LearningTask[] = this.tasks): LearningTask[] {
    return source.filter(task => {
      if (LearningTaskRules.platformExpired(task, this.now)) return false;
      if (this.subjectId.length > 0 &&
        !LearningTaskRules.belongsToSubject(task, this.data, this.timetableId, this.subjectId)) return false;
      if (this.examId.length > 0 && (task.examId !== this.examId || task.timetableId !== this.timetableId)) return false;
      return task.kind === kind;
    });
  }

  private grouped(group: number, kind: string): LearningTask[] {
    return LearningTaskRules.sort(this.scoped(kind).filter(task => LearningTaskRules.group(task, this.now) === group), this.now);
  }

  private title(): string {
    return this.subjectId.length > 0 ? '课程作业' : this.examId.length > 0 ? '复习清单' : '学习待办';
  }

  private scopeTitle(): string {
    if (this.subjectId.length > 0) return this.data.subjects.find(subject => subject.id === this.subjectId)?.name ?? '课程已移除';
    if (this.examId.length > 0) return this.data.events.find(event => event.id === this.examId)?.name ?? '考试已移除';
    const count: number = this.scoped().filter(task => task.completedAt === 0).length;
    return count === 0 ? '暂无待完成事项' : count.toString() + ' 项待完成';
  }

  private createTask(): void {
    if (this.editing || this.busy || this.loading || this.error.length > 0) return;
    const task: LearningTask = new LearningTask();
    task.kind = this.examId.length > 0 ? LearningTaskKind.REVIEW : this.selectedKind as LearningTaskKind;
    const subject: EasTermSubject | undefined = this.data.subjects.find(item => item.id === this.subjectId && item.timetableId === this.timetableId);
    if (subject !== undefined) {
      task.subjectId = subject.id; task.timetableId = subject.timetableId; task.courseName = subject.name; task.courseCode = subject.code;
    }
    const exam: EasEventItem | undefined = this.data.events.find(item => item.id === this.examId && item.timetableId === this.timetableId);
    if (exam !== undefined) {
      task.examId = exam.id; task.examName = exam.name; task.examAt = exam.from; task.timetableId = exam.timetableId;
    }
    this.draftDirty = false; this.draft = task; this.isNew = true;
    this.animatePage(() => { this.editing = true; });
  }

  private edit(task: LearningTask, animated: boolean = true): void {
    if ((animated && this.editing) || this.busy) return;
    this.managingPlatforms = false;
    this.managingTasks = false;
    if (task.platform) {
      this.editing = false;
      this.draftDirty = false;
      void this.openPlatformTask(task);
      return;
    }
    this.draftDirty = false; this.draft = LearningTaskRules.copy(task); this.isNew = false;
    if (animated) this.animatePage(() => { this.editing = true; });
    else this.editing = true;
  }

  private animatePage(change: () => void): void {
    this.getUIContext().animateTo({ duration: TASK_PAGE_DURATION, curve: Curve.FastOutSlowIn }, change);
  }

  private async returnToList(): Promise<void> {
    if (!this.active || !this.editing) return;
    this.animatePage(() => { this.editing = false; });
    await this.load();
  }

  private setBusy(busy: boolean): void {
    this.busy = busy; this.onBusyChanged(busy);
    if (!busy && this.active && this.requestedTaskId) void this.load();
  }

  private showsCheck(task: LearningTask): boolean {
    return this.previewTaskId === task.id ? this.previewDone : task.completedAt > 0;
  }

  private async toggle(task: LearningTask): Promise<void> {
    if (task.platform || !this.active || this.editing || this.busy) return;
    this.setBusy(true);
    const completed: boolean = task.completedAt === 0;
    this.previewDone = completed;
    this.getUIContext().animateTo({ duration: CHECK_DURATION, curve: Curve.EaseOut }, () => {
      this.previewTaskId = task.id;
    });
    // Start the write immediately; let the check finish before its row changes groups.
    const checkShown = new Promise<void>((resolve) => { setTimeout(resolve, CHECK_DURATION); });
    try {
      await RdbHelper.getInstance().setLearningTaskCompleted(task.id, completed);
      if (completed) await LearningTaskReminders.cancel(task.id);
      await checkShown;
      if (this.active) await this.load(true);
    } catch (_) { if (this.active) this.error = '状态保存失败，请重试'; }
    finally {
      if (this.active) {
        if (this.previewTaskId !== '') {
          this.getUIContext().animateTo({ duration: CHECK_DURATION, curve: Curve.EaseOut }, () => {
            this.previewTaskId = '';
          });
        }
        this.setBusy(false);
      }
    }
  }

  private remove(task: LearningTask): void {
    if (this.busy) return;
    this.getUIContext().showAlertDialog({ title: '删除这条待办？', message: task.title,
      primaryButton: { value: '取消', action: () => {} },
      secondaryButton: { value: '删除', action: () => { void this.deleteTask(task); } }
    });
  }

  private async deleteTask(task: LearningTask): Promise<void> {
    if (this.busy || !this.active) return;
    this.setBusy(true);
    try {
      await RdbHelper.getInstance().deleteLearningTask(task.id);
      await LearningTaskReminders.cancel(task.id);
      await this.returnToList();
    } catch (_) { if (this.active) this.error = '删除失败，请重试'; }
    finally { this.setBusy(false); }
  }

  private async platformReminderStatus(task: LearningTask): Promise<string> {
    try {
      const store = ClassReminderStore.getInstance();
      await store.init(this.getUIContext().getHostContext() as common.UIAbilityContext);
      const key = LearningTaskReminders.key(task);
      return (await store.reservations()).some(record => record.key === key) ? '提醒已安排' : '提醒待补排';
    } catch (_) {
      return '提醒排期暂不可用';
    }
  }

  private async openPlatformTask(task: LearningTask): Promise<void> {
    try {
      const reminder = task.remindAt > Date.now() ? await this.platformReminderStatus(task) : '';
      if (!this.active || LearningTaskRules.platformExpired(task, Date.now())) return;
      const name = platformName(task.platform);
      const canOpen = HomeworkService.canOpen(task.platform, task.platformLink);
      const canRemind = task.dueAt > Date.now();
      const buttons: AlertDialogButtonOptions[] = [];
      const link = task.platformCourseLink;
      const linked = link ? LearningTaskRules.platformSubject(task, this.data, link.timetableId) : undefined;
      if (canOpen) buttons.push({ value: '打开' + name, action: () => {
        if (this.active) void this.getUIContext().getRouter().pushUrl({
          url: 'pages/WebBrowserPage', params: { title: name, url: task.platformLink }
        }).catch(() => {});
      } });
      if (canRemind) buttons.push({ value: task.remindAt ? '更改提醒' : '设置提醒', action: () => {
        if (this.active) this.pickPlatformReminder(task);
      } });
      if (task.platformCourseId.trim() && (link || this.data.subjects.length)) {
        buttons.push({ value: link ? '更改关联' : '关联课程', action: () => this.choosePlatformCourse(task) });
      }
      buttons.push({ value: '在本机收起', fontColor: $r('app.color.hita_text_secondary'),
        action: () => { void this.setPlatformHidden([task], true); } });
      if (buttons.length < 3) buttons.push({ value: '关闭', action: () => {} });
      const checked = task.platformCheckedAt;
      this.getUIContext().showAlertDialog({
        title: task.title,
        message: this.courseLabel(task) + (link ? '\n关联课程 · ' + (linked?.name ?? '请重新选择') : '') +
          '\n' + this.deadlineText(task) +
          (checked ? '\n上次核对 · ' + EasTimeTools.printDate(checked) + ' ' + EasTimeTools.printTime(checked) : '') +
          (reminder && canRemind ? '\n' + reminder + ' · ' + EasTimeTools.printDate(task.remindAt) + ' ' +
            EasTimeTools.printTime(task.remindAt) : ''),
        buttons: buttons
      });
    } catch (_) {}
  }

  private choosePlatformCourse(task: LearningTask): void {
    if (!this.active || this.busy || this.courseSheetVisible || this.courseSheetDismissing) return;
    this.courseTask = task;
    this.courseChoices = new HomeworkCourses(task, this.data);
    this.courseOptions = this.courseChoices.options;
    this.courseSheetVisible = true;
  }

  private filteredCourseOptions(): SelectionSheetOption[] {
    const query = this.courseQuery.trim().toLowerCase();
    if (!query) return this.courseOptions;
    return this.courseOptions.filter(option => !!option.id && (option.title + ' ' + option.subtitle).toLowerCase().includes(query));
  }

  private async savePlatformCourse(id: string): Promise<void> {
    const task = this.courseTask;
    const target = this.courseChoices?.targets.get(id);
    if (!this.active || this.busy || !task || !this.courseSheetVisible || this.courseSheetDismissing ||
      (id ? !target : !task.platformCourseLink)) return;
    this.courseSheetVisible = false;
    this.setBusy(true);
    let message = target ? '已关联到“' + target.subjectName + '”' : '已解除关联';
    try {
      await HomeworkService.setCourse(task, target);
    } catch (error) {
      const reason = HomeworkService.reason(error as Error);
      message = reason === 'changed' ? '作业已更新，请重新打开' : reason === 'course' ? '课程已变化，请重新选择' :
        reason === 'busy' ? '正在同步，请稍后重试' : reason === 'auth' ? '请重新连接作业平台' : '关联保存失败，请重试';
    } finally {
      this.setBusy(false);
    }
    if (this.active) {
      await Promise.all([this.load(), this.readBoards()]);
      if (this.active) {
        try { this.getUIContext().getPromptAction().showToast({ message: message }); } catch (_) {}
      }
    }
  }

  private async setPlatformHidden(tasks: LearningTask[], hidden: boolean): Promise<boolean> {
    if (!this.active || this.busy || !tasks.length) return false;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.setBusy(true);
    let message: string;
    let saved = false;
    try {
      await HomeworkService.setHiddenBatch(tasks, hidden);
      saved = true;
      const result = await ClassReminderScheduler.sync(context);
      message = result.error || (hidden ? '已在本机收起' : '已恢复到待办');
    } catch (error) {
      const reason = HomeworkService.reason(error as Error);
      message = saved ? '待办已更新，提醒待同步' : reason === 'busy' ? '正在同步，请稍后重试' :
        reason === 'changed' ? '作业已更新，请重新选择' : '保存失败，请重试';
    } finally {
      this.setBusy(false);
    }
    if (this.active) {
      await Promise.all([this.load(), this.readBoards()]);
      if (this.active) {
        try { this.getUIContext().getPromptAction().showToast({ message: message }); } catch (_) {}
      }
    }
    return saved;
  }

  private pickPlatformReminder(task: LearningTask): void {
    const choices = HOMEWORK_REMINDER_MINUTES.filter(minutes => task.dueAt - minutes * 60000 > Date.now());
    const labels: string[] = ['不提醒'];
    for (const minutes of choices) {
      labels.push(minutes === 0 ? '截止时' : minutes === 1440 ? '提前 1 天' :
        minutes < 60 ? '提前 ' + minutes + ' 分钟' : '提前 ' + (minutes / 60) + ' 小时');
    }
    const current = task.remindAt ? choices.indexOf((task.dueAt - task.remindAt) / 60000) + 1 : 0;
    this.getUIContext().showTextPickerDialog(CompatiblePickerMaterial.textOptions({
      range: labels, selected: current, canLoop: false,
      onAccept: (result: TextPickerResult) => {
        const index = Number(result.index);
        if (!Number.isInteger(index) || index < 0 || index > choices.length) return;
        void this.savePlatformReminder(task, index ? choices[index - 1] : undefined);
      }
    }, true));
  }

  private async savePlatformReminder(task: LearningTask, minutes?: number): Promise<void> {
    if (!this.active || this.busy) return;
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.setBusy(true);
    let message = '';
    try {
      if (minutes !== undefined && !await ClassReminderScheduler.requestNotification(context)) {
        message = '请开启通知权限后重试';
      } else if (this.active) {
        await HomeworkService.setReminder(task.platform, task.id, task.dueAt, minutes, task.platformCourseId);
        const result = await ClassReminderScheduler.sync(context);
        if (result.error || minutes === undefined) {
          message = result.error || '提醒已关闭';
        } else if (this.active) {
          const updated = LearningTaskRules.copy(task);
          updated.remindAt = task.dueAt - minutes * 60000;
          message = await this.platformReminderStatus(updated);
        }
      }
    } catch (error) {
      const reason = HomeworkService.reason(error as Error);
      message = reason === 'busy' ? '正在同步，请稍后重试' : reason === 'changed' ? '作业已更新，请重新打开' :
        reason === 'time' ? '请选择未来的提醒时间' : '提醒保存失败，请重试';
    } finally {
      this.setBusy(false);
      if (this.active) {
        await this.load();
        if (this.active && message) {
          try { this.getUIContext().getPromptAction().showToast({ message: message }); } catch (_) {}
        }
      }
    }
  }

  private courseLabel(task: LearningTask): string {
    if (task.platform) return [platformName(task.platform), task.platformKind, task.courseName,
      task.platformCheckPending ? '提交状态待核对' : ''].filter(label => !!label).join(' · ');
    if (task.kind === LearningTaskKind.REVIEW) {
      const exam: EasEventItem | undefined = LearningTaskRules.exam(task, this.data);
      return ((exam?.name ?? task.examName) || '未关联考试') + (exam === undefined ? ' · 考试已移除' :
        task.examAt > 0 && task.examAt !== exam.from ? ' · 考试已改期' : ' · 复习');
    }
    const subject: EasTermSubject | undefined = LearningTaskRules.subject(task, this.data);
    return ((subject?.name ?? task.courseName) || '未关联课程') + (subject === undefined ? ' · 课程已移除' : '');
  }

  private deadlineText(task: LearningTask): string {
    if (task.dueAt === 0) return '未设截止日期';
    if (task.reviewMinutes && !task.allDay) {
      const from = task.dueAt - task.reviewMinutes * 60000;
      return EasTimeTools.printDate(from) + ' · ' + EasTimeTools.printTime(from) + ' – ' + EasTimeTools.printTime(task.dueAt) +
        (LearningTaskRules.group(task, this.now) === 0 ? ' · 已逾期' : '');
    }
    return EasTimeTools.printDate(task.dueAt) + (task.allDay ? ' · 全天' : ' ' + EasTimeTools.printTime(task.dueAt)) +
      (LearningTaskRules.group(task, this.now) === 0 ? ' · 已逾期' : '');
  }

  private upcomingExam(): EasEventItem | undefined {
    if (!this.examId) return undefined;
    return this.data.events.find(item => item.type === EasEventType.EXAM && item.id === this.examId &&
      item.timetableId === this.timetableId && item.from > this.now);
  }

  private previewReview(examId: string, timetableId: string, days: number, count: number, minutes: number): ExamReviewPlan {
    const exam = this.data.events.find(item => item.type === EasEventType.EXAM && item.id === examId &&
      item.timetableId === timetableId);
    const table = this.data.timetables.find(row => row.id === timetableId);
    if (table && exam) return ExamReviewPlan.build(table, exam, this.data.events, this.tasks, Date.now(), days, count, minutes);
    const plan = new ExamReviewPlan();
    plan.message = '课表或考试已变化，请重新打开';
    return plan;
  }

  private async saveReview(plan: ExamReviewPlan, remind: boolean, closeEditor: boolean = false): Promise<void> {
    if (this.busy || !this.active) throw new Error('请稍后重试');
    this.setBusy(true);
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext;
      if (remind && !await ClassReminderScheduler.requestNotification(context)) throw new Error('请开启通知权限或关闭提醒');
      if (!this.active) return;
      await RdbHelper.getInstance().saveExamReviewPlan(plan, remind);
      if (this.active && closeEditor && this.editing) this.animatePage(() => { this.editing = false; });
    } finally {
      if (this.active) await this.load();
      this.setBusy(false);
    }
  }

  private changedExam(): EasEventItem | undefined {
    return this.data.events.find(exam => this.examId === exam.id && this.tasks.some(task => task.examId === exam.id &&
      task.timetableId === exam.timetableId && task.completedAt === 0 && task.examAt > 0 && task.examAt !== exam.from));
  }

  private confirmShift(): void {
    const exam: EasEventItem | undefined = this.changedExam();
    if (exam === undefined || this.busy) return;
    this.getUIContext().showAlertDialog({ title: '调整复习日期？',
      message: '考试已改至 ' + EasTimeTools.printDate(exam.from) + ' ' + EasTimeTools.printTime(exam.from) +
        '，将按考试改期的时间差平移未完成任务的截止和提醒时间。',
      primaryButton: { value: '保留日期', action: () => {} },
      secondaryButton: { value: '调整日期', action: () => { void this.shift(exam); } }
    });
  }

  private async shift(exam: EasEventItem): Promise<void> {
    if (this.busy || !this.active) return;
    this.setBusy(true);
    try {
      await RdbHelper.getInstance().shiftLearningTasksForExam(exam.id, exam.from);
      await this.load();
    } catch (_) { if (this.active) this.error = '调整失败，请刷新后重试'; }
    finally { this.setBusy(false); }
  }

  private selectKind(index: number): void {
    if (index < 0 || index >= this.kinds.length) return;
    const kind: string = this.kinds[index];
    if (kind !== this.selectedKind) this.animatePage(() => { this.selectedKind = kind; });
  }

  @Builder
  private completionButton(task: LearningTask) {
    Button({ type: ButtonType.Circle }) {
      Stack() {
        SymbolGlyph($r('sys.symbol.circle')).fontSize(HitaDesign.iconLg)
          .fontColor([$r('app.color.hita_text_secondary')]).opacity(this.showsCheck(task) ? 0 : 1)
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill')).fontSize(HitaDesign.iconLg)
          .fontColor([$r('app.color.hita_success')]).opacity(this.showsCheck(task) ? 1 : 0)
          .scale({ x: this.showsCheck(task) ? 1 : 0.65, y: this.showsCheck(task) ? 1 : 0.65 })
      }.accessibilityLevel('no-hide-descendants')
    }.width(HitaDesign.minTouchTarget).height(HitaDesign.minTouchTarget).padding(0).backgroundColor(Color.Transparent)
      .accessibilityText((task.completedAt > 0 ? '恢复待办：' : '完成待办：') + task.title)
      .onClick(() => { void this.toggle(task); })
  }

  @Builder
  private taskRow(task: LearningTask) {
    Row({ space: HitaDesign.spaceXs }) {
      if (task.platform) {
        SymbolGlyph($r('sys.symbol.doc_text')).fontSize(HitaDesign.iconLg)
          .fontColor([$r('app.color.hita_primary')]).width(HitaDesign.minTouchTarget)
          .accessibilityLevel('no').onClick(() => this.edit(task))
      } else {
        this.completionButton(task)
      }
      Column({ space: HitaDesign.space2xs }) {
        Text(task.title).fontSize(HitaDesign.body).fontWeight(FontWeight.Medium)
          .fontColor(task.completedAt > 0 ? $r('app.color.hita_text_secondary') : $r('app.color.hita_text'))
          .decoration({ type: task.completedAt > 0 ? TextDecorationType.LineThrough : TextDecorationType.None })
          .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (task.kind !== LearningTaskKind.OTHER) {
          Text(this.courseLabel(task)).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        Row({ space: HitaDesign.space2xs }) {
          SymbolGlyph($r('sys.symbol.clock')).fontSize(HitaDesign.iconXs)
            .fontColor([this.deadlineColor(task)]).accessibilityLevel('no')
          Text(this.deadlineText(task)).fontSize(HitaDesign.caption).fontColor(this.deadlineColor(task))
        }
        if (task.note.length > 0) {
          Text(task.note).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start).onClick(() => this.edit(task))
      SymbolGlyph($r('sys.symbol.chevron_right')).fontSize(HitaDesign.iconSm).fontColor([$r('app.color.hita_text_secondary')])
        .onClick(() => this.edit(task))
    }.width('100%').padding({ left: HitaDesign.spaceXs, right: HitaDesign.inset,
      top: HitaDesign.spaceSm, bottom: HitaDesign.spaceSm }).borderRadius(HitaDesign.cardRadius)
      .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
  }

  private deadlineColor(task: LearningTask): ResourceColor {
    return LearningTaskRules.group(task, this.now) === 0 ? $r('app.color.hita_error') : $r('app.color.hita_text_secondary');
  }

  @Builder
  private groupTitle(title: string, count: () => number) {
    Row() {
      Text(title).fontSize(HitaDesign.caption).fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text_secondary'))
      Blank()
      Text(count().toString() + ' 项').fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
    }.width('100%').padding({ top: HitaDesign.spaceSm, left: HitaDesign.inset, right: HitaDesign.inset })
  }

  @Builder
  private taskList(kind: string) {
    List({ space: HitaDesign.gap }) {
      if (kind === LearningTaskKind.HOMEWORK && !this.examId) {
        ListItem() {
          Column() {
            HitaListRow({ title: '作业平台', symbol: $r('sys.symbol.square_grid_2x2'),
              subtitle: this.refreshError || this.platformSummary(), disabled: this.busy,
              onTap: () => this.animatePage(() => { this.managingPlatforms = true; this.refreshError = ''; }) })
            if (this.boards.length && !this.subjectId) {
              HitaListRow({ title: '平台待办', symbol: $r('sys.symbol.doc_text'), divider: true,
                value: this.scoped(kind).filter(task => !!task.platform).length + ' 项', disabled: this.busy,
                onTap: () => this.animatePage(() => { this.managingTasks = true; }) })
            }
          }.width('100%')
        }.backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface'))).borderRadius(HitaDesign.cardRadius)
      }
      if (this.error.length > 0) {
        ListItem() {
          Row({ space: 12 }) {
            Text(this.error).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_error')).layoutWeight(1)
            HitaButton({ label: '重试', variant: HitaButtonVariant.SECONDARY,
              buttonHeight: HitaDesign.compactControlHeight, fitContent: true, onTap: () => { void this.load(); } })
          }.width('100%')
        }
      }
      if (kind === LearningTaskKind.REVIEW && this.upcomingExam() && !this.error && !this.changedExam()) {
        ListItem() {
          ExamReviewPanel({
            onPreview: (days: number, count: number, minutes: number) =>
              this.previewReview(this.examId, this.timetableId, days, count, minutes),
            onSave: (plan: ExamReviewPlan, remind: boolean) => this.saveReview(plan, remind)
          })
        }
      }
      if (this.changedExam() !== undefined) {
        ListItem() {
          HitaButton({ label: '考试已改期，调整复习日期', variant: HitaButtonVariant.SECONDARY,
            buttonHeight: HitaDesign.controlHeight, disabled: this.busy, onTap: () => this.confirmShift() })
        }
      }
      if (!this.upcomingExam() && this.scoped(kind).length === 0 && this.scoped(kind, this.hiddenTasks).length === 0 &&
        this.error.length === 0) {
        ListItem() {
          Column({ space: HitaDesign.spaceXs }) {
            SymbolGlyph($r('sys.symbol.doc_text')).fontSize(HitaDesign.iconXl)
              .fontColor([$r('app.color.hita_text_secondary')]).accessibilityLevel('no')
            Text(kind === LearningTaskKind.OTHER ? '暂无其他待办' : '暂无' + (kind === LearningTaskKind.REVIEW ? '复习任务' : '作业'))
              .fontSize(HitaDesign.body).fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text'))
            Text('点击右上角添加').fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
          }.width('100%').padding({ top: 48, bottom: 48 })
        }
      }
      ForEach([0, 1, 2, 3], (group: number) => {
        if (this.grouped(group, kind).length > 0) {
          ListItem() { this.groupTitle(['已逾期', '今天', '之后', '未设日期'][group], () => this.grouped(group, kind).length) }
          ForEach(this.grouped(group, kind), (task: LearningTask) => {
            ListItem() { this.taskRow(task) }
              .transition(TransitionEffect.translate({ y: HitaDesign.spaceXs }).combine(TransitionEffect.OPACITY))
          }, (task: LearningTask) => task.id + ':' + task.updatedAt.toString() + ':' + task.remindAt.toString() +
            ':' + task.platformCheckPending.toString() + ':' + (task.platformCourseLink?.subjectId ?? ''))
        }
      }, (group: number) => group.toString())
      if (this.grouped(4, kind).length > 0) {
        ListItem() {
          Row() {
            Text('已完成 ' + this.grouped(4, kind).length.toString() + ' 项').fontSize(HitaDesign.body)
              .fontColor($r('app.color.hita_text_secondary')).layoutWeight(1)
            SymbolGlyph(this.showCompleted ? $r('sys.symbol.chevron_up') : $r('sys.symbol.chevron_down'))
              .fontSize(HitaDesign.iconSm).fontColor([$r('app.color.hita_text_secondary')])
          }.width('100%').height(HitaDesign.buttonHeight).padding({ left: HitaDesign.inset, right: HitaDesign.inset })
            .onClick(() => { this.animatePage(() => { this.showCompleted = !this.showCompleted; }); })
        }
        if (this.showCompleted) {
          ForEach(this.grouped(4, kind), (task: LearningTask) => {
            ListItem() { this.taskRow(task) }
              .transition(TransitionEffect.translate({ y: HitaDesign.spaceXs }).combine(TransitionEffect.OPACITY))
          }, (task: LearningTask) => task.id + ':' + task.updatedAt.toString())
        }
      }
      if (kind === LearningTaskKind.HOMEWORK && this.scoped(kind, this.hiddenTasks).length > 0) {
        ListItem() {
          HitaListRow({ showIcon: false, title: '本机已收起', value: this.scoped(kind, this.hiddenTasks).length + ' 项',
            accessory: HitaRowAccessory.DISCLOSURE, expanded: this.showHidden,
            onTap: () => this.animatePage(() => { this.showHidden = !this.showHidden; }) })
        }.backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface'))).borderRadius(HitaDesign.cardRadius)
        if (this.showHidden) {
          ForEach(this.scoped(kind, this.hiddenTasks), (task: LearningTask) => {
            ListItem() {
              Row({ space: HitaDesign.spaceSm }) {
                Column({ space: HitaDesign.space2xs }) {
                  Text(task.title).fontSize(HitaDesign.body).fontColor($r('app.color.hita_text'))
                  Text(this.courseLabel(task)).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
                  Text(this.deadlineText(task)).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
                }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                HitaButton({ label: '恢复', variant: HitaButtonVariant.SECONDARY, fitContent: true,
                  buttonHeight: HitaDesign.compactControlHeight, disabled: this.busy,
                  onTap: () => { void this.setPlatformHidden([task], false); } })
              }.width('100%').padding(HitaDesign.inset).borderRadius(HitaDesign.cardRadius)
                .backgroundColor(CompatibleSheetMaterial.cardColor($r('app.color.hita_surface')))
            }
          }, (task: LearningTask) => task.id + ':' + task.updatedAt.toString() + ':' + task.platformCheckPending.toString())
        }
      }
    }.width('100%').height('100%').scrollBar(BarState.Off)
      .padding({ left: 16, right: 16, bottom: this.navBarInset + 24 })
      .transition(TransitionEffect.translate({ x: kind !== LearningTaskKind.HOMEWORK ? HitaDesign.spaceLg : -HitaDesign.spaceLg })
        .combine(TransitionEffect.OPACITY))
  }

  @Builder
  private overview() {
    Column() {
      ImmersiveHeader({ barHeight: 60, materialEnabled: CompatibleSheetMaterial.isEnabled() }) {
        Row({ space: 12 }) {
          HeaderBackButton({ onBack: () => { if (!this.busy) this.onClose(); } })
          Column({ space: 4 }) {
            Text(this.title()).fontSize(HitaDesign.title)
              .fontWeight(FontWeight.Medium).fontColor($r('app.color.hita_text'))
            Text(this.scopeTitle()).fontSize(HitaDesign.caption).fontColor($r('app.color.hita_text_secondary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          HeaderActionButton({ label: '添加', disabled: this.loading || this.busy || this.error.length > 0,
            materialEnabled: CompatibleSheetMaterial.isEnabled(), onTap: () => this.createTask() })
        }.width('100%').height(60).padding({ left: 16, right: 16 })
      }
      if (this.filterKind.length === 0 && this.subjectId.length === 0 && this.examId.length === 0) {
        Row() {
          CourseModeSegment({
            labels: ['作业', '复习', '其他'], selectedIndex: this.kinds.indexOf(this.selectedKind),
            onSelect: (index: number) => this.selectKind(index)
          })
        }.width('100%').padding({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.spaceXs })
      }
      if (this.loading) {
        LoadingProgress().width(36).height(36).color($r('app.color.hita_primary')).margin(24)
      } else {
        Stack() {
          if (this.selectedKind === LearningTaskKind.OTHER) {
            this.taskList(LearningTaskKind.OTHER)
          } else if (this.selectedKind === LearningTaskKind.REVIEW) {
            this.taskList(LearningTaskKind.REVIEW)
          } else {
            this.taskList(LearningTaskKind.HOMEWORK)
          }
        }.width('100%').layoutWeight(1).clip(true)
      }
    }.width('100%').height('100%')
      .opacity(this.editing || this.managingPlatforms || this.managingTasks ? 0 : 1)
      .translate({ x: this.editing || this.managingPlatforms || this.managingTasks ? -HitaDesign.spaceMd : 0 })
      .enabled(!this.editing && !this.managingPlatforms && !this.managingTasks)
      .accessibilityLevel(this.editing || this.managingPlatforms || this.managingTasks ? 'no-hide-descendants' : 'auto')
  }

  @Builder
  private platformCourseSheet() {
    SheetContent({ fillHeight: true }) {
      if (this.courseOptions.length > 10) {
        Search({ value: this.courseQuery, placeholder: '搜索课程、课号或课表' })
          .onChange((query: string) => { this.courseQuery = query; })
          .margin({ left: HitaDesign.inset, right: HitaDesign.inset, bottom: HitaDesign.spaceSm })
      }
      SelectionSheetList({ title: '关联课表课程', options: this.filteredCourseOptions(),
        onSelect: (id: string) => { void this.savePlatformCourse(id); } })
    }
  }

  build() {
    Stack() {
      this.overview()
      if (this.managingTasks) {
        HomeworkManager({ boards: this.boards, now: this.now,
          onCommit: (tasks: LearningTask[], hidden: boolean) => this.setPlatformHidden(tasks, hidden),
          onClose: () => this.animatePage(() => { this.managingTasks = false; }) })
          .width('100%').height('100%')
          .transition(TransitionEffect.translate({ x: HitaDesign.spaceXl }).combine(TransitionEffect.OPACITY))
      } else if (this.managingPlatforms) {
        HomeworkPlatforms({ boards: this.boards, refreshing: this.refreshing, now: this.now,
          onRefresh: () => { void this.refreshPlatforms(false); },
          onClose: () => this.animatePage(() => { this.managingPlatforms = false; }) })
          .width('100%').height('100%')
          .transition(TransitionEffect.translate({ x: HitaDesign.spaceXl }).combine(TransitionEffect.OPACITY))
      } else if (this.editing) {
        ForEach([this.draft], (task: LearningTask) => {
          LearningTaskEditor({ initialTask: task, data: this.data, isNew: this.isNew,
            onPreviewReview: (exam: EasEventItem, days: number, count: number, minutes: number) =>
              this.previewReview(exam.id, exam.timetableId, days, count, minutes),
            onSaveReview: (plan: ExamReviewPlan, remind: boolean, closeEditor: boolean) =>
              this.saveReview(plan, remind, closeEditor),
            onCancel: () => { void this.returnToList(); },
            onSaved: () => { void this.returnToList(); },
            onBusyChanged: (busy: boolean) => this.setBusy(busy),
            onDraftChanged: (dirty: boolean) => { this.draftDirty = dirty; },
            onDelete: () => this.remove(task)
          }).width('100%').height('100%')
            .transition(TransitionEffect.translate({ x: HitaDesign.spaceXl }).combine(TransitionEffect.OPACITY))
        }, (task: LearningTask) => task.id)
      }
    }.width('100%').height('100%').clip(true)
      .backgroundColor(CompatibleSheetMaterial.bodyColor($r('app.color.hita_page_f6f7fa')))
      .bindSheet($$this.courseSheetVisible, this.platformCourseSheet(), CompatibleSheetMaterial.options({
        height: SheetSize.MEDIUM, dragBar: true, showClose: false, preferType: SheetType.BOTTOM,
        backgroundColor: $r('app.color.hita_surface'), maskColor: $r('app.color.hita_sheet_mask'),
        onWillDisappear: () => { this.courseSheetDismissing = true; },
        onDisappear: () => {
          this.courseSheetVisible = false;
          this.courseSheetDismissing = false;
          this.courseTask = undefined;
          this.courseChoices = undefined;
          this.courseOptions = [];
          this.courseQuery = '';
          if (this.active && this.requestedTaskId && !this.busy) void this.openRequestedTask();
        }
      }))
  }
}

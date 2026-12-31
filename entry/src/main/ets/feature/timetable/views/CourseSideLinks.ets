import { common } from '@kit.AbilityKit';
import { HitaListRow } from '../../../common/components/HitaListRow';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { LearningContext, LearningTask, LearningTaskKind, LearningTaskRules } from '../../../common/model/learning/LearningTask';
import { DAY_MILLIS, EasEventItem, EasEventType, newId } from '../../../common/model/timetable/TimetableModels';
import { HitaDesign } from '../../../common/theme/HitaDesign';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { ScheduleChangeSignal } from '../../../common/util/ScheduleChangeSignal';
import { platformName } from '../../learning/platform/HomeworkBoard';
import { CourseCatalog, CourseResource } from '../../resources/CourseCatalog';
import { CourseResourceStore } from '../../resources/CourseResourceStore';

const PREVIEW_LIMIT: number = 3;

/** 左侧换课时立即清空旧预览。待办和资料独立读取，任一读取失败不阻塞另一块。 */
@Component
export struct CourseSideLinks {
  @Prop @Watch('refresh') event: EasEventItem = new EasEventItem();
  @Prop @Watch('refresh') revision: number = 0;
  onResources: () => void = () => {};
  onTasks: (subjectId: string, taskId: string) => void = () => {};

  @State private subjectId: string = '';
  @State private tasks: LearningTask[] = [];
  @State private completed: boolean = false;
  @State private resources: CourseResource[] = [];
  @State private taskError: boolean = false;
  @State private resourceError: boolean = false;
  @State private loading: boolean = true;
  private active: boolean = false;
  private generation: number = 0;
  private deadlineTimer: number = -1;
  private readonly signalKey: string = 'course-side-' + newId();

  aboutToAppear(): void {
    this.active = true;
    ScheduleChangeSignal.subscribe(this.signalKey, () => this.refresh());
    this.refresh();
  }

  aboutToDisappear(): void {
    this.active = false;
    this.generation++;
    clearTimeout(this.deadlineTimer);
    ScheduleChangeSignal.unsubscribe(this.signalKey);
  }

  private refresh(): void {
    if (!this.active) return;
    const generation = ++this.generation;
    clearTimeout(this.deadlineTimer);
    this.subjectId = '';
    this.tasks = [];
    this.resources = [];
    this.completed = false;
    this.resourceError = false;
    this.taskError = false;
    this.loading = true;
    const event = this.event;
    if (event.type !== EasEventType.CLASS && event.type !== EasEventType.EXAM) return;
    const context = this.getUIContext().getHostContext() as common.Context;
    void this.loadTasks(context, event, generation);
    if (event.type === EasEventType.CLASS) void this.loadResources(context, event, generation);
  }

  private async loadTasks(context: common.Context, event: EasEventItem, generation: number): Promise<void> {
    try {
      const db = RdbHelper.getInstance();
      await db.init(context);
      if (generation !== this.generation) return;
      const exam = event.type === EasEventType.EXAM;
      const data = new LearningContext();
      let subjectId = '';
      if (!exam) {
        // 只取本课表和科目，避免每次选课都加载所有学期的课次。
        const table = await db.getTimetableById(event.timetableId, true);
        if (!table || generation !== this.generation) return;
        data.timetables = [table];
        data.subjects = await db.getSubjectsOfTimetable(event.timetableId, true);
        const matches = data.subjects.filter(subject => subject.timetableId === event.timetableId &&
          (event.subjectId ? subject.id === event.subjectId : subject.name === event.name));
        if (matches.length !== 1 || generation !== this.generation) return;
        subjectId = matches[0].id;
      }
      const tasks = await db.getLearningTasks(!exam);
      if (generation !== this.generation) return;
      const now = Date.now();
      const related = tasks.filter(task => exam ?
        task.kind === LearningTaskKind.REVIEW && task.examId === event.id && task.timetableId === event.timetableId :
        LearningTaskRules.belongsToSubject(task, data, event.timetableId, subjectId));
      this.subjectId = subjectId;
      this.completed = related.some(task => task.completedAt > 0);
      const pending = related.filter(task => !task.completedAt && !LearningTaskRules.platformExpired(task, now));
      this.tasks = LearningTaskRules.sort(pending, now);
      // 到点撤下雨课堂考试、测验，并更新普通作业的逾期标记。
      const next = pending.reduce((time: number, task: LearningTask): number => {
        const end = LearningTaskRules.deadline(task);
        return end >= now ? Math.min(time, end + 1) : time;
      }, Number.MAX_SAFE_INTEGER);
      if (next !== Number.MAX_SAFE_INTEGER) {
        this.deadlineTimer = setTimeout(() => this.refresh(), Math.min(next - now, DAY_MILLIS));
      }
    } catch (_) {
      if (generation === this.generation) this.taskError = true;
    } finally {
      if (generation === this.generation) this.loading = false;
    }
  }

  private async loadResources(context: common.Context, event: EasEventItem, generation: number): Promise<void> {
    try {
      const target = await CourseResourceStore.target(context, event.timetableId, event.subjectId, event.name);
      if (generation !== this.generation) return;
      const items = await CourseResourceStore.read(context, target);
      if (generation === this.generation) this.resources = items;
    } catch (_) {
      if (generation === this.generation) this.resourceError = true;
    }
  }

  private openResource(item: CourseResource): void {
    if (!CourseCatalog.valid(item)) return;
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/WebBrowserPage', params: { title: item.name, url: item.url }
    }).catch(() => {
      if (!this.active) return;
      try { this.getUIContext().getPromptAction().showToast({ message: '暂时无法打开资料' }); } catch (_) {}
    });
  }

  private taskSummary(): string {
    if (this.loading) return '';
    if (this.taskError) return '重试';
    if (this.event.type === EasEventType.CLASS && !this.subjectId) return '未关联课程';
    if (this.tasks.length) return this.tasks.length.toString() + ' 项待办';
    return this.completed ? '已全部完成' : '添加';
  }

  private deadline(task: LearningTask): string {
    if (!task.dueAt) return '未设截止日期';
    const now = Date.now();
    const from = task.reviewMinutes ? task.dueAt - task.reviewMinutes * 60000 : task.dueAt;
    const day = EasTimeTools.printDate(from);
    const date = new Date(from).getFullYear() === new Date(now).getFullYear() ? day.slice(5) : day;
    const time = task.allDay ? '全天' : (task.reviewMinutes ? EasTimeTools.printTime(from) + '–' : '') +
      EasTimeTools.printTime(task.dueAt);
    return (LearningTaskRules.group(task, now) === 0 ? '已逾期 · ' : '') + date + ' ' + time;
  }

  private source(task: LearningTask): string {
    if (task.platform) return platformName(task.platform) + (task.platformCheckPending ? ' · 提交状态待核对' : '');
    return task.examAt > 0 && task.examAt !== this.event.from ? '考试已改期' : '';
  }

  build() {
    Column({ space: HitaDesign.spaceMd }) {
      Column() {
        HitaListRow({ showIcon: false, title: this.event.type === EasEventType.EXAM ? '复习清单' : '课程作业',
          value: this.taskSummary(), disabled: this.loading ||
            (!this.taskError && this.event.type === EasEventType.CLASS && !this.subjectId),
          onTap: () => {
            if (this.taskError) this.refresh();
            else this.onTasks(this.subjectId, '');
          } })
        ForEach(this.tasks.slice(0, PREVIEW_LIMIT), (task: LearningTask) => {
          HitaListRow({ showIcon: false, title: task.title, subtitle: this.deadline(task), detail: this.source(task),
            divider: true, onTap: () => this.onTasks(this.subjectId, task.id) })
        }, (task: LearningTask) => task.id + ':' + this.generation.toString())
      }
      .width('100%')
      .backgroundColor($r('app.color.hita_surface'))
      .borderRadius(HitaDesign.cardRadius)

      if (this.event.type === EasEventType.CLASS) {
        Column() {
          HitaListRow({ showIcon: false, title: '课程资料',
            value: this.resourceError ? '重试' : this.resources.length ? '管理' : '关联',
            onTap: () => {
              if (this.resourceError) this.refresh();
              else this.onResources();
            } })
          ForEach(this.resources.slice(0, PREVIEW_LIMIT), (item: CourseResource) => {
            HitaListRow({ showIcon: false, title: item.name, divider: true,
              subtitle: item.source + (item.code ? ' · ' + item.code : ''), onTap: () => this.openResource(item) })
          }, (item: CourseResource) => item.url + ':' + this.generation.toString())
        }
        .width('100%')
        .backgroundColor($r('app.color.hita_surface'))
        .borderRadius(HitaDesign.cardRadius)
      }
    }
    .width('100%')
  }
}

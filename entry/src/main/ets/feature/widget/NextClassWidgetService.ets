import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { formBindingData, formProvider } from '@kit.FormKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { EasEventItem, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { ScheduleChangeSignal } from '../../common/util/ScheduleChangeSignal';
import { TimetableSelectionStore } from '../timetable/data/TimetableSelectionStore';
import { TimetableResolver } from '../timetable/data/TimetableResolver';
import { CourseBlocks } from '../timetable/data/CourseBlocks';
import { TimetableTimeline } from '../timetable/data/TimetableTimeline';
import { NextClassModel, NextClassSnapshot } from './NextClassModel';
import { WidgetAgenda } from './WidgetAgenda';
import { WidgetWeek } from './WidgetWeek';
import { WidgetBackgroundFiles, WidgetBackgroundStore } from './WidgetBackgroundStore';

/** Card storage: schedule fields plus the baked background for each card size. */
class NextClassPayload extends NextClassSnapshot {
  widgetHighlight: boolean = true;
  courseOnly?: boolean;
  // Always sent so removing the background clears previously merged card storage.
  bgCompact: string = '';
  bgWide: string = '';
  bgTall: string = '';
  formImages?: Record<string, number>;
}

export class NextClassWidgetService {
  private static context: common.Context | undefined = undefined;
  /** Replaceable in tests; reads only local files. */
  static backgroundFiles: (context: common.Context, formName: string, dimension: number) => WidgetBackgroundFiles | undefined =
    (context: common.Context, formName: string, dimension: number): WidgetBackgroundFiles | undefined =>
      WidgetBackgroundStore.filesForPublish(context, formName, dimension);
  private static timer: number = -1;
  private static revision: number = 0;
  private static publishing: boolean = false;
  private static pending: boolean = false;

  static attach(context: common.Context): void {
    NextClassWidgetService.context = context.getApplicationContext();
    ScheduleChangeSignal.listener = (): void => NextClassWidgetService.scheduleRefresh();
    NextClassWidgetService.scheduleRefresh();
  }

  static scheduleRefresh(): void {
    NextClassWidgetService.revision++;
    if (NextClassWidgetService.timer !== -1) clearTimeout(NextClassWidgetService.timer);
    // Imports contain many successful writes; publish only the settled schedule.
    NextClassWidgetService.timer = setTimeout((): void => {
      NextClassWidgetService.timer = -1;
      void NextClassWidgetService.refreshAll();
    }, 300);
  }

  /** fromCardProcess: the form extension must bypass its stale per-process preferences cache. */
  static async load(context: common.Context, fromCardProcess: boolean = false,
    includeWeek: boolean = false, onlyCourse: boolean = false): Promise<NextClassSnapshot> {
    let snapshot = new NextClassSnapshot();
    const rdb = RdbHelper.getInstance();
    try {
      await rdb.init(context);
    } catch (_) {
      snapshot.dataState = 'error';
      return snapshot;
    }
    const now = Date.now();
    try {
      let selectedId: string;
      if (fromCardProcess) {
        selectedId = await TimetableSelectionStore.loadLatest(context);
      } else {
        const selection = TimetableSelectionStore.getInstance();
        await selection.init(context);
        selectedId = await selection.load();
      }
      let timetable: EasTimetable | undefined = selectedId.length > 0 ?
        await rdb.getTimetableById(selectedId, true) : undefined;
      if (timetable === undefined) timetable = await TimetableResolver.getForDisplay(rdb, true);
      const timeline = timetable ? await TimetableTimeline.load(rdb, timetable, now) : undefined;
      const rows: EasEventItem[] = timeline ? await timeline.events(rdb, true) :
        timetable === undefined ? [] : await rdb.getEventsOfTimetable(timetable.id, true);
      const events = CourseBlocks.display(rows);
      snapshot = NextClassModel.snapshot(events, timetable !== undefined, now,
        timeline || timetable === undefined ? '' : timetable.id);
      if (includeWeek) snapshot.weekJson = WidgetWeek.pack(events, now, timetable, timeline);
    } catch (error) {
      hilog.warn(0x0000, 'NextClassWidget', 'load failed: %{public}s', String(error));
      snapshot.dataState = 'error';
    }
    if (onlyCourse) return snapshot;
    // The exam and task pages span timetables. A failed section must not blank the other two.
    try {
      snapshot.examJson = WidgetAgenda.exams(await rdb.getUpcomingExams(now), now);
    } catch (_) { hilog.warn(0x0000, 'NextClassWidget', 'exam list unavailable'); }
    try {
      // 与“今日”使用同一份本地平台摘要，卡片进程不读取平台会话或发起同步。
      snapshot.taskJson = WidgetAgenda.tasks(await rdb.getLearningTasks(true));
    } catch (_) { hilog.warn(0x0000, 'NextClassWidget', 'task list unavailable'); }
    return snapshot;
  }

  /** Called only by NextClassFormAbility, which runs in the card's own process. */
  static async refreshForm(context: common.Context, formId: string, formName: string = '', dimension: number = 0): Promise<void> {
    if (!formName || !dimension) {
      try {
        const info = await formProvider.getPublishedRunningFormInfoById(formId);
        formName = info.formName;
        dimension = info.dimension;
      } catch (_) {}
    }
    let revision: number;
    let snapshot: NextClassSnapshot;
    do {
      revision = NextClassWidgetService.revision;
      const onlyCourse = formName === 'LessonCountdownCard';
      snapshot = await NextClassWidgetService.load(context, true, !onlyCourse, onlyCourse);
    } while (revision !== NextClassWidgetService.revision);
    await NextClassWidgetService.publish(context, formId, snapshot, formName, dimension);
  }

  static async refreshAll(): Promise<void> {
    NextClassWidgetService.pending = true;
    if (NextClassWidgetService.publishing || NextClassWidgetService.context === undefined) return;
    NextClassWidgetService.publishing = true;
    try {
      while (NextClassWidgetService.pending) {
        NextClassWidgetService.pending = false;
        const revision = NextClassWidgetService.revision;
        const forms = (await formProvider.getPublishedRunningFormInfos()).filter((form): boolean =>
          form.moduleName === 'entry' && ['NextClassCard', 'LessonCountdownCard', 'WeekTimetableCard'].includes(form.formName));
        if (forms.length === 0) continue;
        const onlyCourse = forms.every(form => form.formName === 'LessonCountdownCard');
        const snapshot = await NextClassWidgetService.load(NextClassWidgetService.context, false, !onlyCourse, onlyCourse);
        if (revision !== NextClassWidgetService.revision) {
          NextClassWidgetService.pending = true;
          continue;
        }
        for (const form of forms) {
          if (revision !== NextClassWidgetService.revision) {
            NextClassWidgetService.pending = true;
            break;
          }
          await NextClassWidgetService.publish(NextClassWidgetService.context, form.formId, snapshot, form.formName, form.dimension);
        }
      }
    } catch (error) {
      hilog.warn(0x0000, 'NextClassWidget', 'refresh failed: %{public}s', String(error));
    } finally {
      NextClassWidgetService.publishing = false;
    }
  }

  private static async publish(context: common.Context, formId: string, snapshot: NextClassSnapshot,
    formName: string, dimension: number): Promise<void> {
    const payload = new NextClassPayload();
    if (formName) payload.courseOnly = formName === 'LessonCountdownCard';
    if (formName !== 'WeekTimetableCard') payload.scheduleJson = snapshot.scheduleJson;
    if (!formName || formName === 'NextClassCard') {
      payload.examJson = snapshot.examJson;
      payload.taskJson = snapshot.taskJson;
    }
    if (formName !== 'LessonCountdownCard') payload.weekJson = snapshot.weekJson;
    payload.hasTimetable = snapshot.hasTimetable;
    payload.dataState = snapshot.dataState;
    const opened: fileIo.File[] = [];
    try {
      const files = NextClassWidgetService.backgroundFiles(context, formName, dimension);
      if (files !== undefined) {
        const images: Record<string, number> = {};
        const bind = (path: string, name: string): string => {
          const file = fileIo.openSync(path, fileIo.OpenMode.READ_ONLY);
          opened.push(file);
          images[name] = file.fd;
          return name;
        };
        if (!dimension || dimension === 2 || dimension === 4 || (dimension === 7 && !files.tallPath)) {
          payload.bgCompact = bind(files.compactPath, files.compactName);
        }
        if (!dimension || dimension === 3) payload.bgWide = bind(files.widePath, files.wideName);
        if ((!dimension || dimension === 7) && files.tallPath) payload.bgTall = bind(files.tallPath, files.tallName);
        payload.formImages = images;
      }
    } catch (error) {
      // The background was replaced or removed meanwhile; publish the schedule without it.
      hilog.warn(0x0000, 'NextClassWidget', 'background unavailable: %{public}s', String(error));
      NextClassWidgetService.close(opened);
      opened.length = 0;
      payload.bgCompact = '';
      payload.bgWide = '';
      payload.bgTall = '';
      payload.formImages = undefined;
    }
    try {
      await formProvider.updateForm(formId, formBindingData.createFormBindingData(payload));
    } catch (error) {
      // A card may have been removed while the local database was loading.
      hilog.warn(0x0000, 'NextClassWidget', 'publish failed: %{public}s', String(error));
    } finally {
      NextClassWidgetService.close(opened);
    }
  }

  private static close(files: fileIo.File[]): void {
    for (const file of files) {
      try {
        fileIo.closeSync(file);
      } catch (_) {
      }
    }
  }
}

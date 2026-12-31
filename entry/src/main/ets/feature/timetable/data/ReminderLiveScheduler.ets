import { common } from '@kit.AbilityKit';
import { workScheduler } from '@kit.BackgroundTasksKit';
import { BusinessError, commonEventManager } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasEventItem } from '../../../common/model/timetable/TimetableModels';
import { ClassReminderStore } from './ClassReminderStore';
import { CalendarReminderOptions } from './CalendarSyncStore';
import { EXAM_LIVE_ENABLED, ReminderLivePlan } from './ReminderLivePlan';
import { COURSE_LIVE_ID, EXAM_LIVE_ID, ReminderLiveView } from './ReminderLiveView';
import { selectedReminderBlocks } from './SelectedReminderBlocks';
import { CloudLiveReminders } from './CloudLiveReminders';

export const LIVE_WORK_NAME = 'ReminderLiveWork';
const WORK_A = 7601;
const WORK_B = 7602;

export class ReminderLiveScheduler {
  private static queue: Promise<void> = Promise.resolve();
  private static timer: number = -1;
  private static appAttached = false;
  private static paused = false;
  private static clockSubscriber?: commonEventManager.CommonEventSubscriber;

  static attach(): void { ReminderLiveScheduler.appAttached = true; }
  static detach(): void {
    ReminderLiveScheduler.appAttached = false;
    clearTimeout(ReminderLiveScheduler.timer);
    ReminderLiveScheduler.releaseClock();
  }
  static async pause(): Promise<void> {
    ReminderLiveScheduler.paused = true;
    clearTimeout(ReminderLiveScheduler.timer);
    await ReminderLiveScheduler.queue;
    ReminderLiveScheduler.releaseClock();
  }
  static resume(): void { ReminderLiveScheduler.paused = false; }

  private static enqueue(action: () => Promise<void>): Promise<void> {
    ReminderLiveScheduler.queue = ReminderLiveScheduler.queue.then(async (): Promise<void> => {
      if (!ReminderLiveScheduler.paused) await action();
    }).catch((e: Error): void => ReminderLiveScheduler.report('refresh', e));
    return ReminderLiveScheduler.queue;
  }

  static sync(context: common.Context, blocks: EasEventItem[], options: CalendarReminderOptions): Promise<void> {
    // Only the complete reminder snapshot can revoke existing cloud appointments. A deferred
    // local wake may have no data at all when the local live view switch is off.
    CloudLiveReminders.schedule(context, blocks, options);
    return ReminderLiveScheduler.enqueue(() => ReminderLiveScheduler.apply(context, blocks, options, 0));
  }

  // Deferred jobs and timer callbacks re-read both switches and the selected timetable. Nothing about an
  // individual class, exam or student is retained in the system job.
  static refresh(context: common.Context, runningId: number = 0): Promise<void> {
    return ReminderLiveScheduler.enqueue(async (): Promise<void> => {
      const store = ClassReminderStore.getInstance();
      await store.init(context);
      const options = await store.options();
      const localCourses = options.classes && !CloudLiveReminders.productionAvailable();
      const blocks: EasEventItem[] = options.liveViews && (localCourses || (EXAM_LIVE_ENABLED && options.exams)) ?
        await selectedReminderBlocks(context) : [];
      await ReminderLiveScheduler.apply(context, blocks, options, runningId);
    });
  }

  private static releaseClock(): void {
    const subscriber = ReminderLiveScheduler.clockSubscriber;
    if (!subscriber) return;
    ReminderLiveScheduler.clockSubscriber = undefined;
    commonEventManager.unsubscribe(subscriber);
  }

  // While a live reminder is visible, system minute and screen-on events provide refresh
  // opportunities even when the normal ArkTS timeout has been deferred in the background.
  private static async watchClock(context: common.Context, active: boolean): Promise<void> {
    if (!active || !ReminderLiveScheduler.appAttached) {
      ReminderLiveScheduler.releaseClock();
      return;
    }
    if (ReminderLiveScheduler.clockSubscriber) return;
    const events = commonEventManager.Support;
    const subscriber = commonEventManager.createSubscriberSync({ events: [
      events.COMMON_EVENT_TIME_TICK, events.COMMON_EVENT_SCREEN_ON, events.COMMON_EVENT_TIME_CHANGED
    ] });
    ReminderLiveScheduler.clockSubscriber = subscriber;
    try {
      await commonEventManager.subscribeToEvent(subscriber, (): void => {
        if (ReminderLiveScheduler.clockSubscriber === subscriber) void ReminderLiveScheduler.refresh(context);
      });
    } catch (err) {
      if (ReminderLiveScheduler.clockSubscriber === subscriber) ReminderLiveScheduler.clockSubscriber = undefined;
      throw err as Error;
    }
  }

  private static async apply(context: common.Context, blocks: EasEventItem[], options: CalendarReminderOptions,
    runningId: number): Promise<void> {
    const now = Date.now();
    const plan = ReminderLivePlan.at(blocks, options, now, !CloudLiveReminders.productionAvailable());
    clearTimeout(ReminderLiveScheduler.timer);
    if (ReminderLiveScheduler.appAttached && plan.next > 0) {
      let next = plan.next;
      if (plan.exam) {
        const event = plan.exam;
        const boundary = now < event.from ? event.from : event.to;
        const minutes = Math.ceil((boundary - now) / 60000);
        next = Math.min(next, boundary - (minutes - 1) * 60000);
      }
      ReminderLiveScheduler.timer = setTimeout((): void => { void ReminderLiveScheduler.refresh(context); },
        Math.min(0x7fffffff, Math.max(1, next - Date.now())));
    }
    // An OS scheduling or Live View entitlement failure must not prevent regular reminders or the other kind.
    await Promise.all([
      ReminderLiveScheduler.watchClock(context, Boolean(plan.course || plan.exam))
        .catch((e: Error) => ReminderLiveScheduler.report('clock', e)),
      ReminderLiveScheduler.setWake(context, plan.next, runningId).catch((e: Error) => ReminderLiveScheduler.report('work', e)),
      ReminderLiveView.reconcile(context, COURSE_LIVE_ID, plan.course)
        .catch((e: Error) => ReminderLiveScheduler.report('course', e)),
      ReminderLiveView.reconcile(context, EXAM_LIVE_ID, plan.exam)
        .catch((e: Error) => ReminderLiveScheduler.report('exam', e))
    ]);
  }

  private static async setWake(context: common.Context, at: number, runningId: number): Promise<void> {
    const jobs = (await workScheduler.obtainAllWorks()).filter((w: workScheduler.WorkInfo): boolean =>
      w.abilityName === LIVE_WORK_NAME && (w.workId === WORK_A || w.workId === WORK_B) && w.workId !== runningId);
    const keep = jobs.find((w: workScheduler.WorkInfo): boolean => at > 0 && Number(w.parameters?.['at']) === at);
    for (const job of jobs) {
      if (!keep || job.workId !== keep.workId) workScheduler.stopWork(job, true);
    }
    if (at <= 0 || keep !== undefined) return;
    workScheduler.startWork({ workId: runningId === WORK_A ? WORK_B : WORK_A,
      bundleName: context.applicationInfo.name, abilityName: LIVE_WORK_NAME,
      isPersisted: true, batteryStatus: workScheduler.BatteryStatus.BATTERY_STATUS_LOW_OR_OKAY,
      earliestStartTime: Math.min(0x7fffffff, Math.max(1, at - Date.now())), parameters: { at: at.toString() } });
    hilog.info(0, 'ReminderLive', 'Registered next system work for %{public}s', new Date(at).toISOString());
  }

  private static report(stage: string, error: Error): void {
    hilog.warn(0, 'ReminderLive', '%{public}s: %{public}s %{private}s', stage,
      String((error as BusinessError).code ?? error.message), error.message);
  }
}

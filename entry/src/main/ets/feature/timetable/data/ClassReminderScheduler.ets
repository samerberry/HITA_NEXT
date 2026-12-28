import { common, wantAgent } from '@kit.AbilityKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { notificationManager } from '@kit.NotificationKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { RdbHelper } from '../../../common/db/RdbHelper';
import { LearningTask } from '../../../common/model/learning/LearningTask';
import { LearningTaskReminders } from '../../learning/LearningTaskReminders';
import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { CalendarReminderOptions, CalendarSyncStore } from './CalendarSyncStore';
import { AgentReservation, ClassReminderStore } from './ClassReminderStore';
import { ReminderLiveScheduler } from './ReminderLiveScheduler';
import { selectedReminderBlocks } from './SelectedReminderBlocks';

const GROUP: string = 'hita.timetable';
const SLOT: notificationManager.SlotType = notificationManager.SlotType.SERVICE_INFORMATION;

interface PlannedReminder {
  event?: EasEventItem;
  task?: LearningTask;
  key: string;
  dueAt: number;
  expiresAt: number;
  title: string;
  revision: string;
}

export class ClassReminderSyncResult {
  scheduled: number = 0;
  nextFire: string = '';
  error: string = '';
}

export class ClassReminderScheduler {
  private static queue: Promise<void> = Promise.resolve();

  static idle(): Promise<void> { return ClassReminderScheduler.queue; }

  static async requestNotification(context: common.UIAbilityContext): Promise<boolean> {
    try {
      if (!(await notificationManager.isNotificationEnabled())) {
        await notificationManager.requestEnableNotification(context);
      }
      return await notificationManager.isNotificationEnabled();
    } catch (_) { return false; }
  }

  static sync(context: common.UIAbilityContext): Promise<ClassReminderSyncResult> {
    const result = new ClassReminderSyncResult();
    const work = ClassReminderScheduler.queue.then(async (): Promise<void> => {
      try {
        await ClassReminderScheduler.reconcile(context, result);
      } catch (e) {
        const code = (e as BusinessError).code;
        hilog.error(0x0000, 'ClassReminder', 'agent reconciliation failed: %{public}s %{private}s',
          String(code), (e as Error).message);
        result.error = code === 201 ? '系统未授予代理提醒权限' :
          (code === 1700001 ? '系统通知已关闭，请在设置中开启' :
            (code === 1700002 ? '系统提醒名额已满，稍后将重试' : '系统提醒同步未完成，稍后将重试'));
      }
      AppStorage.setOrCreate('hita_timetable_reminder_error', result.error);
    });
    ClassReminderScheduler.queue = work.catch(() => {});
    return work.then((): ClassReminderSyncResult => result);
  }

  private static async plans(context: common.UIAbilityContext, store: ClassReminderStore,
    options: CalendarReminderOptions, blocks: EasEventItem[]): Promise<PlannedReminder[]> {
    if (blocks.length === 0) return [];
    const calendar = CalendarSyncStore.getInstance();
    await calendar.init(context);
    const coverage = new Map<string, Set<string>>();
    const legacy = await store.legacyNotified();
    const plans: PlannedReminder[] = [];
    for (const event of blocks) {
      const exam = event.type === EasEventType.EXAM;
      if ((exam ? !options.exams : !options.classes) || !Number.isFinite(event.from) || event.from <= Date.now()) continue;
      const minutes = exam ? options.examMinutes : options.classMinutes;
      let covered = coverage.get(event.timetableId);
      if (!covered) {
        covered = await calendar.coverageFor(event.timetableId);
        coverage.set(event.timetableId, covered);
      }
      if (covered.has(CalendarSyncStore.coverageKey(event.id, event.from, minutes))) continue;
      const oldKey = event.id + ':' + event.from.toString();
      const key = event.type + ':' + oldKey;
      if (legacy.has(key) || (!exam && legacy.has(oldKey))) continue;
      const dueAt = event.from - minutes * 60000;
      const title = event.name && event.name !== 'NULL' ? event.name : (exam ? '考试提醒' : '课程提醒');
      plans.push({ event, key, dueAt, expiresAt: event.from, title,
        // Replace future reservations from older builds which used the quiet content slot.
        revision: JSON.stringify([dueAt.toString(), title, event.place, EasTimeTools.printTime(event.from), SLOT.toString()]) });
    }
    return plans;
  }

  // 待办、预约和私人日程跨课表生效，不依赖课程/考试提醒开关。
  private static async personalPlans(context: common.UIAbilityContext, plans: PlannedReminder[]): Promise<void> {
    const rdb = RdbHelper.getInstance();
    await rdb.init(context);
    const now = Date.now();
    for (const event of await rdb.getUpcomingPersonalReminders(now)) {
      if (event.type !== EasEventType.OTHER || !Number.isFinite(event.from) || event.from <= now) continue;
      const booking = event.id.startsWith('library-booking-');
      const minutes = booking ? (event.id.startsWith('library-booking-notify-') ? 15 : -1) :
        (event.personalReminderMinutes ?? -1);
      if (!Number.isInteger(minutes) || minutes <= 0 || minutes > 1440) continue;
      const dueAt = event.from - minutes * 60000;
      const title = event.name || (booking ? '图书馆预约' : '日程提醒');
      const key = (booking ? 'BOOKING:' : 'PERSONAL:') + event.id + ':' + event.from.toString();
      plans.push({ event, key, dueAt, expiresAt: event.from, title,
        revision: JSON.stringify([title, event.place, event.timetableId, EasTimeTools.printTime(event.from), minutes]) });
    }
    for (const task of await rdb.getLearningTasks(true)) {
      if (task.completedAt > 0 || !(task.remindAt > 0) || (task.notifiedAt === task.remindAt && task.remindAt > now) ||
        task.remindAt + 86400000 <= now) continue;
      if (task.platform && task.remindAt < task.dueAt && task.dueAt <= now) continue;
      const text = LearningTaskReminders.text(task);
      plans.push({ task, key: LearningTaskReminders.key(task), dueAt: task.remindAt,
        expiresAt: task.remindAt + 86400000, title: task.title, revision: JSON.stringify([task.title, text]) });
    }
  }

  private static async reconcile(context: common.UIAbilityContext, result: ClassReminderSyncResult): Promise<void> {
    const store = ClassReminderStore.getInstance();
    await store.init(context);
    const options = await store.options();
    const blocks: EasEventItem[] = options.classes || options.exams ? await selectedReminderBlocks(context) : [];
    await ReminderLiveScheduler.sync(context, blocks, options);
    const saved = await store.reservations();
    const plans = await ClassReminderScheduler.plans(context, store, options, blocks);
    await ClassReminderScheduler.personalPlans(context, plans);
    if (plans.length === 0 && saved.length === 0 && !options.classes && !options.exams) return;
    plans.sort((a: PlannedReminder, b: PlannedReminder): number => a.dueAt - b.dueAt || a.expiresAt - b.expiresAt);
    const active = await reminderAgentManager.getAllValidReminders();
    const owned = active.filter((r: reminderAgentManager.ReminderInfo): boolean => r.reminderReq.groupId === GROUP);
    const now = Date.now();
    const enabledKeys = new Set<string>(plans.map((p: PlannedReminder): string => p.key));
    const history = new Map<string, number>();
    const liveTimes = new Map<string, number>();
    const immediate = new Map<string, number>();
    // A dismissed notification disappears from the OS inventory. Keep its firing time until the event starts.
    for (const row of saved) {
      if (row.alertId !== undefined) {
        if (enabledKeys.has(row.key)) immediate.set(row.key, row.alertId);
        else {
          try { await notificationManager.cancel(row.alertId); } catch (_) {}
        }
      }
      if ((row.key.startsWith('TASK:') || row.key.startsWith('BOOKING:') ||
        row.key.startsWith('PERSONAL:')) && !enabledKeys.has(row.key)) continue;
      if (row.fireAt <= now && Number(row.key.substring(row.key.lastIndexOf(':') + 1)) > now) history.set(row.key, row.fireAt);
    }
    let displayed = 0;
    for (const row of owned) {
      const params = row.reminderReq.wantAgent?.parameters;
      const key = String(params?.['hitaReminderKey'] ?? '');
      const at = Number(params?.['hitaReminderFireAt']);
      if (key.length > 0 && Number.isFinite(at)) liveTimes.set(key, at);
      if (at <= now && enabledKeys.has(key)) {
        history.set(key, at);
        displayed++;
      }
    }
    const quota = 64;
    const capacity = Math.max(0, quota - (active.length - owned.length) - displayed);
    const unhandled = plans.filter((p: PlannedReminder): boolean => !history.has(p.key));
    // 未排入系统队列的手动提醒由 LearningTaskReminders 自行补发并写回通知时间。
    const due = unhandled.filter((p: PlannedReminder): boolean => p.dueAt <= now && (!p.task || !!p.task.platform));
    const window = unhandled.filter((p: PlannedReminder): boolean => p.dueAt > now).slice(0, capacity);
    const wanted = new Map<string, PlannedReminder>();
    window.forEach((p: PlannedReminder): void => { wanted.set(p.key, p); });
    const pending = new Map<string, number>();
    const notificationIds = new Set<number>(Array.from(immediate.values()));
    active.forEach((r: reminderAgentManager.ReminderInfo): void => {
      if (r.reminderReq.notificationId !== undefined) notificationIds.add(r.reminderReq.notificationId);
    });
    try {
      for (const row of owned) {
        const params = row.reminderReq.wantAgent?.parameters;
        const key = String(params?.['hitaReminderKey'] ?? '');
        const at = Number(params?.['hitaReminderFireAt']);
        if (at <= now && enabledKeys.has(key)) continue;
        const plan = wanted.get(key);
        if (plan && !pending.has(key) && params?.['hitaReminderRevision'] === plan.revision) {
          pending.set(key, at);
        } else {
          try { await reminderAgentManager.cancelReminder(row.reminderId); }
          catch (e) {
            if ((e as BusinessError).code !== 1700003) throw new Error('取消系统提醒失败：' + (e as BusinessError).code);
          }
          liveTimes.delete(key);
        }
      }
      if (due.length > 0 || window.some((p: PlannedReminder): boolean => !pending.has(p.key))) {
        if (!(await notificationManager.isNotificationEnabled())) {
          result.error = '系统通知已关闭，请在设置中开启';
          return;
        }
        await notificationManager.addSlot(SLOT);
      }
      // Calendar agents require a future date. An event first seen inside its lead window is already due.
      for (const plan of due) {
        if (plan.expiresAt <= Date.now() || history.has(plan.key)) continue;
        const alertId = await ClassReminderScheduler.publishDue(context, plan, notificationIds);
        if (plan.task || plan.event?.type === EasEventType.OTHER) immediate.set(plan.key, alertId);
        history.set(plan.key, Date.now());
      }
      for (const plan of window) {
        let fireAt = pending.get(plan.key);
        if (fireAt === undefined) {
          fireAt = Math.ceil(plan.dueAt / 1000) * 1000;
          if (fireAt <= Date.now()) continue;
          const request = ClassReminderScheduler.request(context, plan, fireAt, notificationIds);
          await reminderAgentManager.publishReminder(request);
          pending.set(plan.key, fireAt);
          liveTimes.set(plan.key, fireAt);
        }
        if (!result.nextFire && plan.event?.type === EasEventType.CLASS) result.nextFire = EasTimeTools.printTime(fireAt);
        result.scheduled++;
      }
    } finally {
      liveTimes.forEach((at: number, key: string): void => { history.set(key, at); });
      const rows: AgentReservation[] = [];
      history.forEach((fireAt: number, key: string): void => { rows.push({ key, fireAt, alertId: immediate.get(key) }); });
      if (JSON.stringify(rows) !== JSON.stringify(saved)) await store.saveReservations(rows);
    }
  }

  private static content(plan: PlannedReminder, at: number): string {
    if (plan.task) return LearningTaskReminders.text(plan.task);
    const event = plan.event;
    if (!event) return plan.title;
    const minutes = Math.max(1, Math.ceil((event.from - at) / 60000));
    const action = event.type === EasEventType.OTHER ?
      (event.id.startsWith('library-booking-') ? '分钟后预约开始 · ' : '分钟后日程开始 · ') :
      event.type === EasEventType.EXAM ? '分钟后考试 · ' : '分钟后上课 · ';
    return minutes.toString() + action +
      EasTimeTools.printTime(event.from) + ' · ' + (event.place || '地点待定');
  }

  private static parameters(plan: PlannedReminder): Record<string, Object> {
    const params: Record<string, Object> = {};
    if (plan.task) {
      params['hitaLearningTaskId'] = plan.task.id;
    } else if (plan.event) {
      params['hitaReminderEventId'] = plan.event.id;
      params['hitaReminderTimetableId'] = plan.event.timetableId;
    }
    return params;
  }

  private static notificationId(key: string, notificationIds: Set<number>): number {
    let hash = 0;
    for (let i = 0; i < key.length; i++) hash = (hash * 31 + key.charCodeAt(i)) | 0;
    let id = 2000 + Math.abs(hash) % 1000000000;
    while (notificationIds.has(id)) id++;
    notificationIds.add(id);
    return id;
  }

  private static async publishDue(context: common.UIAbilityContext, plan: PlannedReminder,
    ids: Set<number>): Promise<number> {
    const id = ClassReminderScheduler.notificationId(plan.key, ids);
    const target = await wantAgent.getWantAgent({
      wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name,
        parameters: ClassReminderScheduler.parameters(plan) }],
      operationType: wantAgent.OperationType.START_ABILITY, requestCode: id,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    });
    await notificationManager.publish({ id, notificationSlotType: SLOT, tapDismissed: true, isAlertOnce: true,
      autoDeletedTime: plan.expiresAt, wantAgent: target, content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: plan.title, text: ClassReminderScheduler.content(plan, Date.now()) }
      } });
    return id;
  }

  private static request(context: common.UIAbilityContext, plan: PlannedReminder,
    fireAt: number, notificationIds: Set<number>): reminderAgentManager.ReminderRequestCalendar {
    const d = new Date(fireAt);
    const content = ClassReminderScheduler.content(plan, fireAt);
    const params = ClassReminderScheduler.parameters(plan);
    params['hitaReminderKey'] = plan.key;
    params['hitaReminderFireAt'] = fireAt;
    params['hitaReminderRevision'] = plan.revision;
    return {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
      dateTime: { year: d.getFullYear(), month: d.getMonth() + 1, day: d.getDate(),
        hour: d.getHours(), minute: d.getMinutes(), second: d.getSeconds() },
      groupId: GROUP, notificationId: ClassReminderScheduler.notificationId(plan.key, notificationIds), slotType: SLOT,
      // Zero selects the system notification tone and respects the user's service-slot settings.
      ringDuration: 0, snoozeTimes: 0, tapDismissed: true, autoDeletedTime: plan.expiresAt,
      title: plan.title, content: content, expiredContent: content,
      actionButton: [{ title: '关闭', type: reminderAgentManager.ActionButtonType.ACTION_BUTTON_TYPE_CLOSE }],
      wantAgent: { pkgName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name,
        parameters: params }
    };
  }
}

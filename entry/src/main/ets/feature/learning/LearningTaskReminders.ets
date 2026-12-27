import { common, wantAgent } from '@kit.AbilityKit';
import { notificationManager } from '@kit.NotificationKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { LearningTask, LearningTaskKind, LearningTaskRules } from '../../common/model/learning/LearningTask';
import { EasTimeTools } from '../../common/util/EasTimeTools';

/** 代理提醒优先。手动待办未排入系统队列时，运行中的应用补发一次。 */
export class LearningTaskReminders {
  private static published: Map<string, number> = new Map<string, number>();

  static id(taskId: string): number {
    let hash: number = 0;
    for (let index: number = 0; index < taskId.length; index++) hash = (hash * 31 + taskId.charCodeAt(index)) | 0;
    return 1100000000 + (Math.abs(hash) % 900000000);
  }

  static async cancel(taskId: string): Promise<void> {
    try { await notificationManager.cancel(LearningTaskReminders.id(taskId)); } catch (_) {}
    LearningTaskReminders.published.delete(taskId);
  }

  static key(task: LearningTask): string {
    // 代理记录保留至手动待办过期，通知被用户划走也不再补发。
    return 'TASK:' + task.id + ':' + (task.remindAt + 86400000).toString();
  }

  static text(task: LearningTask): string {
    const course = task.kind === LearningTaskKind.OTHER ? '其他待办' :
      task.kind === LearningTaskKind.REVIEW ? task.examName : task.courseName;
    const label = course || LearningTaskRules.kindLabel(task.kind);
    return label + (task.dueAt > 0 ? ' · 截止 ' + EasTimeTools.printDate(task.dueAt) +
      (task.allDay ? '' : ' ' + EasTimeTools.printTime(task.dueAt)) : '');
  }

  static async refresh(context: common.UIAbilityContext, reserved: Set<string> = new Set<string>()): Promise<void> {
    const rdb: RdbHelper = RdbHelper.getInstance();
    const tasks: LearningTask[] = await rdb.getLearningTasks();
    for (const id of Array.from(LearningTaskReminders.published.keys())) {
      if (!tasks.some(task => task.id === id && task.completedAt === 0 &&
        task.remindAt === LearningTaskReminders.published.get(id))) {
        await LearningTaskReminders.cancel(id);
      }
    }
    if (!(await notificationManager.isNotificationEnabled())) return;
    for (const task of tasks) {
      if (!LearningTaskRules.reminderDue(task, Date.now())) continue;
      if (reserved.has(LearningTaskReminders.key(task))) {
        await rdb.markLearningTaskNotified(task.id, task.remindAt);
        continue;
      }
      try {
        // A completion/delete during asynchronous notification setup must not resurrect an alert.
        const current: LearningTask | undefined = (await rdb.getLearningTasks()).find(item => item.id === task.id);
        if (current === undefined || current.remindAt !== task.remindAt || !LearningTaskRules.reminderDue(current, Date.now())) continue;
        const id: number = LearningTaskReminders.id(task.id);
        const agent = await wantAgent.getWantAgent({
          wants: [{ bundleName: context.abilityInfo.bundleName, abilityName: context.abilityInfo.name,
            parameters: { hitaLearningTaskId: task.id } }],
          operationType: wantAgent.OperationType.START_ABILITY, requestCode: id,
          wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
        });
        await notificationManager.publish({
          id: id, notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
          tapDismissed: true, isAlertOnce: true, wantAgent: agent,
          content: { notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
            normal: { title: task.title, text: LearningTaskReminders.text(task) } }
        });
        LearningTaskReminders.published.set(task.id, task.remindAt);
        const latest: LearningTask | undefined = (await rdb.getLearningTasks()).find(item => item.id === task.id);
        if (latest === undefined || latest.completedAt > 0 || latest.remindAt !== task.remindAt) {
          await LearningTaskReminders.cancel(task.id);
        } else await rdb.markLearningTaskNotified(task.id, task.remindAt);
      } catch (_) { /* Retain the pending timestamp so the next loop can retry. */ }
    }
  }
}

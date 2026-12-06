import { WorkSchedulerExtensionAbility, workScheduler } from '@kit.BackgroundTasksKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ReminderLiveScheduler } from './ReminderLiveScheduler';

export default class ReminderLiveWork extends WorkSchedulerExtensionAbility {
  onWorkStart(work: workScheduler.WorkInfo): void {
    hilog.info(0, 'ReminderLive', 'System work started, planned %{public}s', String(work.parameters?.['at']));
    void ReminderLiveScheduler.refresh(this.context, work.workId);
  }
}

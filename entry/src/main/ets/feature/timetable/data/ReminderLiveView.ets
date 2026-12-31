import { common, wantAgent } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { courseLiveEnd, EXAM_LIVE_ENABLED } from './ReminderLivePlan';
import { TimetableLiveCard } from './TimetableLiveCard';

// Stable across process restarts.
export const COURSE_LIVE_ID = 18764013;
export const EXAM_LIVE_ID = 18764014;

export class ReminderLiveView {
  private static applied: Map<number, string> = new Map<number, string>();

  static async reconcile(context: common.Context, id: number, event?: EasEventItem): Promise<void> {
    const now = Date.now();
    const exam = event?.type === EasEventType.EXAM;
    const end = !event ? 0 : (exam ? event.to : courseLiveEnd(event.from, event.to));
    if (event === undefined || (exam ? !EXAM_LIVE_ENABLED : event.type !== EasEventType.CLASS) || now >= end) {
      if (ReminderLiveView.applied.get(id) === '') return;
      try {
        const active = await liveViewManager.getActiveLiveView(id);
        // An occurrence may already have been removed from the timetable.
        const stop: liveViewManager.LiveView = { id, event: active.event, isMute: true,
          liveViewData: { primary: { keepTime: 0 }, capsule: { type: liveViewManager.CapsuleType.CAPSULE_TYPE_TEXT,
            status: -1 } } };
        const res = await liveViewManager.stopLiveView(stop);
        if (res.resultCode !== 0) throw new Error('stop: ' + res.resultCode);
      } catch (e) {
        if ((e as BusinessError).code !== 1003500009) throw e as Error;
      }
      ReminderLiveView.applied.set(id, '');
      return;
    }
    const before = now < event.from;
    const boundary = before ? event.from : end;
    const minutes = exam ? Math.ceil((boundary - now) / 60000) : 0;
    const revision = JSON.stringify([event.timetableId, event.id, event.from.toString(), event.to.toString(),
      event.name, event.place, before.toString(), minutes.toString()]);
    if (ReminderLiveView.applied.get(id) === revision) return;
    const place = (event.place.trim() || '地点待定').slice(0, 120);
    const name = (event.name && event.name !== 'NULL' ? event.name : (exam ? '考试' : '课程')).slice(0, 100);
    const action = await wantAgent.getWantAgent({
      wants: [{ bundleName: context.applicationInfo.name, abilityName: 'EntryAbility',
        parameters: { hitaReminderEventId: event.id, hitaReminderTimetableId: event.timetableId } }],
      operationType: wantAgent.OperationType.START_ABILITY, requestCode: id,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    });
    const at = Date.now();
    if (at >= boundary || (exam && Math.ceil((boundary - at) / 60000) !== minutes)) {
      await ReminderLiveView.reconcile(context, id, event);
      return;
    }
    const card = new TimetableLiveCard(before, exam, name, place,
      EasTimeTools.printTime(event.from), exam ? EasTimeTools.printTime(event.to) : '', boundary - at);
    const payload = card.liveView(context, action, id);
    // HarmonyOS rounds lifetimes below 15 s up to 15 s. Never extend a late course past its cutoff.
    const aliveSeconds = Math.floor((end - at) / 1000);
    if (!exam && aliveSeconds < 15) return ReminderLiveView.reconcile(context, id);
    payload.liveViewData.primary.aliveTime = Math.min(28800, Math.max(15, aliveSeconds));
    // Create first for new occurrences. On process restart the system may already own this ID.
    let create = !ReminderLiveView.applied.get(id);
    let result: liveViewManager.LiveViewResult;
    try {
      result = create ? await liveViewManager.startLiveView(payload) : await liveViewManager.updateLiveView(payload);
    } catch (e) {
      const code = (e as BusinessError).code;
      if ((create && code !== 1003500006) || (!create && code !== 1003500009)) {
        throw new Error((create ? 'start' : 'update') + ': ' + String(code));
      }
      create = !create;
      const retryAt = Date.now();
      if (retryAt >= boundary) return ReminderLiveView.reconcile(context, id, event);
      const retrySeconds = Math.floor((end - retryAt) / 1000);
      if (!exam && retrySeconds < 15) return ReminderLiveView.reconcile(context, id);
      payload.liveViewData.primary.aliveTime = Math.min(28800, Math.max(15, retrySeconds));
      try {
        result = create ? await liveViewManager.startLiveView(payload) : await liveViewManager.updateLiveView(payload);
      } catch (retryError) {
        throw new Error((create ? 'start' : 'update') + ': ' + String((retryError as BusinessError).code));
      }
    }
    if (result.resultCode !== 0) throw new Error((create ? 'start' : 'update') + ' result: ' + result.resultCode);
    hilog.info(0, 'ReminderLive', '%{public}s %{public}s %{public}s', exam ? 'exam' : 'course',
      create ? 'started' : 'updated', before ? 'upcoming' : 'ongoing');
    ReminderLiveView.applied.set(id, revision);
  }
}

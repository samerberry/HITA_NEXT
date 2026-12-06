import { common, wantAgent } from '@kit.AbilityKit';
import { BusinessError, deviceInfo } from '@kit.BasicServicesKit';
import { liveViewManager } from '@kit.LiveViewKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { EasTimeTools } from '../../../common/util/EasTimeTools';
import { LivePhase, TimetableLiveCard } from './TimetableLiveCard';

// Stable across process restarts. The manual course preview has its own, separate ID.
export const COURSE_LIVE_ID = 18764013;
export const EXAM_LIVE_ID = 18764014;

export class ReminderLiveView {
  private static applied: Map<number, string> = new Map<number, string>();

  static async reconcile(context: common.Context, id: number, event?: EasEventItem): Promise<void> {
    const now = Date.now();
    if (event === undefined || now >= event.to) {
      if (ReminderLiveView.applied.get(id) === '') return;
      try {
        const active = await liveViewManager.getActiveLiveView(id);
        // Keep the stop payload independent of the course/preview data that created it.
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
    const boundary = before ? event.from : event.to;
    const minutes = Math.ceil((boundary - now) / 60000);
    const revision = JSON.stringify([event.timetableId, event.id, event.from.toString(), event.to.toString(),
      event.name, event.place, before.toString(), minutes.toString()]);
    if (ReminderLiveView.applied.get(id) === revision) return;
    const exam = event.type === EasEventType.EXAM;
    const place = (event.place.trim() || '地点待定').slice(0, 120);
    const name = (event.name && event.name !== 'NULL' ? event.name : (exam ? '考试' : '课程')).slice(0, 100);
    const action = await wantAgent.getWantAgent({
      wants: [{ bundleName: context.applicationInfo.name, abilityName: 'EntryAbility',
        parameters: { hitaReminderEventId: event.id, hitaReminderTimetableId: event.timetableId } }],
      operationType: wantAgent.OperationType.START_ABILITY, requestCode: id,
      wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG]
    });
    const at = Date.now();
    if (at >= boundary || Math.ceil((boundary - at) / 60000) !== minutes) {
      await ReminderLiveView.reconcile(context, id, event);
      return;
    }
    const card = new TimetableLiveCard(before ? LivePhase.Before : LivePhase.During, exam, name, place,
      EasTimeTools.printTime(event.from), EasTimeTools.printTime(event.to), boundary - at);
    const payload = card.liveView(context, action, id);
    if (deviceInfo.sdkApiVersion >= 24) {
      payload.liveViewData.primary.aliveTime = Math.min(28800, Math.max(15, Math.ceil((event.to - at) / 1000)));
    }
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

import { common, UIAbility } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { buffer } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { pushCommon, pushService } from '@kit.PushKit';
import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { ClassReminderStore } from './ClassReminderStore';
import { CalendarReminderOptions } from './CalendarSyncStore';

// Set to the production HTTPS route for index.sync after the selected scenes have passed device testing.
export const LIVE_SYNC_URL: string = '';
const DAY = 86400000;
const INSTALL_STORE = 'hita_live_installation';

interface Reservation {
  kind: string;
  start: number;
  end: number;
  leadMinutes: number;
  name: string;
  place: string;
  enabled: boolean;
  activityId: number;
}

interface PendingReservation {
  key: string;
  accepted: boolean;
  plan: Reservation;
}

interface Enrollment {
  action: string;
  token: string;
  issuedAt?: number;
  proof?: string;
}

interface Challenge {
  type: string;
  issuedAt: number;
  proof: string;
}

interface Delivery {
  data: string;
}

interface Reply {
  code: string;
}

function keyFor(event: EasEventItem, minutes: number): string {
  return JSON.stringify([event.timetableId, event.id, String(event.type), String(event.from), String(event.to),
    event.name, event.place, String(minutes)]);
}

function displayText(text: string, fallback: string, limit: number): string {
  return (text.replace(/[\u0000-\u001f\u007f{}]/g, ' ').trim() || fallback).slice(0, limit);
}

export class CloudLiveReminders {
  private static keys: Set<string> = new Set<string>();
  private static queue: Promise<void> = Promise.resolve();
  private static generation: number = 0;
  private static registered: string = '';
  private static nextPushRegistrationAt: number = 0;
  private static retryEnrollmentAt: number = 0;
  private static challenge?: Challenge;
  private static loaded: boolean = false;

  static async restore(context: common.Context): Promise<void> {
    if (!LIVE_SYNC_URL.startsWith('https://') || CloudLiveReminders.loaded) return;
    const store = await preferences.getPreferences(context, { name: INSTALL_STORE });
    const values = (await store.getAll()) as Record<string, preferences.ValueType>;
    for (const name of Object.keys(values)) {
      if (!name.startsWith('plan_')) continue;
      const row = JSON.parse(String(values[name])) as PendingReservation;
      if (row.accepted && row.plan.enabled && row.plan.end > Date.now()) CloudLiveReminders.keys.add(row.key);
    }
    CloudLiveReminders.loaded = true;
  }

  static listen(ability: UIAbility, refresh: () => void): void {
    if (!LIVE_SYNC_URL.startsWith('https://')) return;
    try {
      pushService.receiveMessage('BACKGROUND', ability, (payload: pushCommon.PushPayload): void => {
        try {
          const message = JSON.parse(payload.data) as Delivery;
          const ticket = JSON.parse(message.data) as Challenge;
          if (ticket.type !== 'hita-enrollment' || !/^[a-f0-9]{64}$/.test(ticket.proof) ||
            !Number.isSafeInteger(ticket.issuedAt)) return;
          CloudLiveReminders.challenge = ticket;
          CloudLiveReminders.retryEnrollmentAt = 0;
          refresh();
        } catch (_) {}
      });
    } catch (_) { hilog.warn(0, 'ReminderLive', 'Push enrollment listener unavailable'); }
  }

  static owns(event: EasEventItem | undefined, minutes: number): boolean {
    return event !== undefined && CloudLiveReminders.keys.has(keyFor(event, minutes));
  }

  static schedule(context: common.Context, blocks: EasEventItem[], options: CalendarReminderOptions,
    refresh: () => void): void {
    if (!LIVE_SYNC_URL.startsWith('https://')) {
      // The Huawei device registration is also needed for direct REST sends without a plan-sync service.
      if (options.liveViews && (options.classes || options.exams) && Date.now() >= CloudLiveReminders.nextPushRegistrationAt) {
        CloudLiveReminders.nextPushRegistrationAt = Date.now() + 60000;
        pushService.getToken().then((token: string): void => {
          if (token.length > 0) CloudLiveReminders.nextPushRegistrationAt = Date.now() + DAY;
        }).catch((): void => { hilog.warn(0, 'ReminderLive', 'Huawei Push device registration pending'); });
      }
      return;
    }
    const generation = ++CloudLiveReminders.generation;
    CloudLiveReminders.queue = CloudLiveReminders.queue.then(async (): Promise<void> => {
      if (generation === CloudLiveReminders.generation) {
        await CloudLiveReminders.apply(context, blocks, options, generation, refresh);
      }
    }).catch((): void => { hilog.warn(0, 'ReminderLive', 'Cloud reservation sync pending'); });
  }

  private static async post(secret: string, data: Reservation | Enrollment): Promise<string> {
    const request = http.createHttp();
    try {
      const response = await request.request(LIVE_SYNC_URL, { method: http.RequestMethod.POST,
        header: { 'Authorization': 'Bearer ' + secret, 'Content-Type': 'application/json' },
        extraData: JSON.stringify(data), usingCache: false, expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000, readTimeout: 15000 });
      const result = JSON.parse(String(response.result)) as Reply;
      if (response.responseCode === 403) CloudLiveReminders.registered = '';
      if (result.code === 'invalid_proof' || result.code === 'superseded') return result.code;
      if (response.responseCode === 422 && result.code === 'scene_unavailable') return result.code;
      if (response.responseCode >= 300) throw new Error('reservation rejected');
      return result.code;
    } finally { request.destroy(); }
  }

  private static async enroll(secret: string): Promise<boolean> {
    if (!CloudLiveReminders.challenge && Date.now() < CloudLiveReminders.retryEnrollmentAt) return false;
    const token = await pushService.getToken();
    if (token === CloudLiveReminders.registered && token.length > 0) return true;
    if (CloudLiveReminders.challenge && Date.now() - CloudLiveReminders.challenge.issuedAt > 600000) {
      CloudLiveReminders.challenge = undefined;
    }
    const ticket = CloudLiveReminders.challenge;
    const params: Enrollment = { action: ticket ? 'confirm' : 'enroll', token };
    if (ticket) {
      params.issuedAt = ticket.issuedAt;
      params.proof = ticket.proof;
    }
    const result = await CloudLiveReminders.post(secret, params);
    if (ticket === CloudLiveReminders.challenge) CloudLiveReminders.challenge = undefined;
    if (result !== 'registered') {
      CloudLiveReminders.retryEnrollmentAt = Date.now() + (result === 'awaiting_device' ? 60000 : 0);
      return false;
    }
    CloudLiveReminders.registered = token;
    CloudLiveReminders.retryEnrollmentAt = 0;
    return true;
  }

  private static async apply(context: common.Context, blocks: EasEventItem[], options: CalendarReminderOptions,
    generation: number, refresh: () => void): Promise<void> {
    const store = await preferences.getPreferences(context, { name: INSTALL_STORE });
    const consent = await ClassReminderStore.getInstance().cloudAllowed();
    const wanted = new Map<string, EasEventItem>();
    const now = Date.now();
    if (consent && options.liveViews) {
      for (const event of blocks) {
        const exam = event.type === EasEventType.EXAM;
        if ((exam ? !options.exams : !options.classes || event.type !== EasEventType.CLASS) ||
          event.to <= now || event.to <= event.from || event.to - event.from > 8 * 3600000 ||
          event.from > now + 365 * DAY) continue;
        wanted.set(keyFor(event, exam ? options.examMinutes : options.classMinutes), event);
      }
    }
    const values = (await store.getAll()) as Record<string, preferences.ValueType>;
    const rows: PendingReservation[] = [];
    for (const property of Object.keys(values)) {
      if (property.startsWith('plan_')) rows.push(JSON.parse(String(values[property])) as PendingReservation);
    }
    const owned = new Set<string>();
    const cancellations: PendingReservation[] = [];
    for (const row of rows) {
      const property = 'plan_' + row.plan.activityId;
      if (row.plan.end <= now) {
        await store.delete(property);
      } else if (!row.plan.enabled || !wanted.has(row.key)) {
        row.plan.enabled = false;
        await store.put(property, JSON.stringify(row));
        cancellations.push(row);
      } else {
        if (row.accepted) owned.add(row.key);
        wanted.delete(row.key);
      }
    }
    // IDs are installation-local and never recycled when a reservation is cancelled or edited.
    let nextId = Number(await store.get('next_id', 100000000));
    for (const key of wanted.keys()) {
      const event = wanted.get(key)!;
      const exam = event.type === EasEventType.EXAM;
      if (nextId >= 2147483647) throw new Error('activity IDs exhausted');
      const plan: Reservation = { kind: exam ? 'exam' : 'course', start: event.from, end: event.to,
        leadMinutes: exam ? options.examMinutes : options.classMinutes, name: displayText(
          event.name === 'NULL' ? '' : event.name, exam ? '考试' : '课程', 100),
        place: displayText(event.place, '地点待定', 120), activityId: ++nextId, enabled: true };
      const row: PendingReservation = { key, accepted: false, plan };
      rows.push(row);
      await store.put('plan_' + nextId, JSON.stringify(row));
    }
    const adds = rows.filter(row => row.plan.enabled && !row.accepted && row.plan.end > now);
    if (wanted.size) await store.put('next_id', nextId);
    await store.flush();
    const changed = owned.size !== CloudLiveReminders.keys.size ||
      Array.from(owned).some(key => !CloudLiveReminders.keys.has(key));
    CloudLiveReminders.keys = owned;
    if (changed) refresh();
    let secret = String(await store.get('installation', ''));
    if (!secret && !adds.length && !cancellations.length) return;
    if (!secret) {
      secret = buffer.from(cryptoFramework.createRandom().generateRandomSync(32).data).toString('hex');
      await store.put('installation', secret);
      await store.flush();
    }
    for (const row of cancellations) {
      if (generation !== CloudLiveReminders.generation) return;
      if (await CloudLiveReminders.post(secret, row.plan) !== 'saved') return;
      await store.delete('plan_' + row.plan.activityId);
      await store.flush();
    }
    if (!options.liveViews || !consent || (!owned.size && !adds.length)) return;
    if (!await CloudLiveReminders.enroll(secret)) return;
    let accepted = false;
    try {
      for (const row of adds) {
        if (generation !== CloudLiveReminders.generation) break;
        if (await CloudLiveReminders.post(secret, row.plan) !== 'saved') continue;
        row.accepted = true;
        await store.put('plan_' + row.plan.activityId, JSON.stringify(row));
        await store.flush();
        CloudLiveReminders.keys.add(row.key);
        accepted = true;
      }
    } finally { if (accepted) refresh(); }
  }
}

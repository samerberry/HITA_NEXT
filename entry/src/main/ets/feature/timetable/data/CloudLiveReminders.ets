import { DEBUG } from 'BuildProfile';
import { common, UIAbility } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { buffer } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { http } from '@kit.NetworkKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { pushCommon, pushService } from '@kit.PushKit';
import { EasEventItem, EasEventType } from '../../../common/model/timetable/TimetableModels';
import { ClassReminderStore } from './ClassReminderStore';
import { CalendarReminderOptions } from './CalendarSyncStore';
import { courseLiveEnd } from './ReminderLivePlan';

// Build-time allowlist only. Use two independent index.sync endpoints, buckets and installation keys.
// No token registration, challenge subscription or upload for a build without its own valid URL.
export const LIVE_SYNC_URL: string = '';
export const LIVE_DEMO_SYNC_URL: string = '';
const DAY = 86400000;
const MINUTE = 60000;
const HOUR = 60 * MINUTE;
const CANCEL_PENDING = '预约撤销待同步，请稍后重试';
const DEMO_NAME = '实况窗测试课程';
const DEMO_PLACE = '示例教室';

function endpoint(): string {
  const url = DEBUG ? LIVE_DEMO_SYNC_URL : LIVE_SYNC_URL;
  if (LIVE_DEMO_SYNC_URL === LIVE_SYNC_URL || !/^https:\/\/(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,}(?:\/[A-Za-z0-9_-]+)+$/.test(url)) return '';
  return url;
}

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
  submitted: boolean;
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

function displayText(text: string, fallback: string, limit: number): string {
  return (text.replace(/[\u0000-\u001f\u007f{}]/g, ' ').trim() || fallback).slice(0, limit);
}

export class CloudLiveReminders {
  private static queue: Promise<void> = Promise.resolve();
  private static generation: number = 0;
  private static status: string = '';
  private static registered: string = '';
  private static registeredUntil: number = 0;
  private static retryEnrollmentAt: number = 0;
  private static challenge?: Challenge;

  static productionAvailable(): boolean { return !DEBUG && endpoint().length > 0; }
  static demoAvailable(): boolean { return DEBUG && endpoint().length > 0; }
  static lastStatus(): string { return CloudLiveReminders.status; }

  private static remember(generation: number, message: string): string {
    if (generation !== CloudLiveReminders.generation) return '正在更新预约';
    CloudLiveReminders.status = message;
    return message;
  }

  static startDemo(context: common.Context): Promise<string> {
    return CloudLiveReminders.changeDemo(context, true);
  }

  static cancelDemo(context: common.Context): Promise<string> {
    return CloudLiveReminders.changeDemo(context, false);
  }

  private static async changeDemo(context: common.Context, start: boolean): Promise<string> {
    if (!CloudLiveReminders.demoAvailable()) return '未配置实况窗调测服务';
    const generation = ++CloudLiveReminders.generation;
    const work = CloudLiveReminders.queue.then(async (): Promise<string> => {
      const store = await CloudLiveReminders.store(context);
      const hadDemo = Number(await store.get('demo_start', 0)) + 3 * MINUTE > Date.now();
      await store.put('demo_start', start ? Date.now() + 3 * MINUTE : 0);
      await store.flush();
      const status = await CloudLiveReminders.apply(store, [], new CalendarReminderOptions(), generation);
      if (!start && !status) {
        CloudLiveReminders.remember(generation, hadDemo ? '已取消调测预约' : '');
        return hadDemo ? '已取消调测预约' : '暂无调测预约';
      }
      return CloudLiveReminders.remember(generation, status);
    }).catch((): string => {
      return CloudLiveReminders.remember(generation, start ? '调测预约同步失败，请稍后重试' : CANCEL_PENDING);
    });
    CloudLiveReminders.queue = work.then((): void => {});
    return work;
  }

  private static store(context: common.Context): Promise<preferences.Preferences> {
    return preferences.getPreferences(context, { name: DEBUG ? 'hita_live_demo_v1' : 'hita_live_courses_v1' });
  }

  static listen(ability: UIAbility, refresh: () => void): void {
    if (!endpoint()) return;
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

  static schedule(context: common.Context, blocks: EasEventItem[], options: CalendarReminderOptions): void {
    if (!endpoint()) {
      CloudLiveReminders.status = '';
      return;
    }
    const generation = DEBUG ? CloudLiveReminders.generation : ++CloudLiveReminders.generation;
    const courses: EasEventItem[] = DEBUG ? [] : blocks.filter(event => event.type === EasEventType.CLASS);
    CloudLiveReminders.queue = CloudLiveReminders.queue.then(async (): Promise<void> => {
      if (generation !== CloudLiveReminders.generation) return;
      const status = await CloudLiveReminders.apply(await CloudLiveReminders.store(context), courses, options, generation);
      CloudLiveReminders.remember(generation, status);
    }).catch((): void => {
      CloudLiveReminders.remember(generation, DEBUG ? '调测预约同步失败，请稍后重试' : '课程预约同步失败，请稍后重试');
      hilog.warn(0, 'ReminderLive', 'Cloud reservation sync pending');
    });
  }

  private static async post(secret: string, data: Reservation | Enrollment): Promise<string> {
    const request = http.createHttp();
    try {
      const response = await request.request(endpoint(), { method: http.RequestMethod.POST,
        header: { 'Authorization': 'Bearer ' + secret, 'Content-Type': 'application/json' },
        extraData: JSON.stringify(data), usingCache: false, maxRedirects: 0, expectDataType: http.HttpDataType.STRING,
        connectTimeout: 5000, readTimeout: 15000 });
      const result = JSON.parse(String(response.result)) as Reply;
      if (response.responseCode === 403) CloudLiveReminders.registered = '';
      if (result.code === 'invalid_proof' || result.code === 'superseded') return result.code;
      if (response.responseCode === 422 && result.code === 'scene_unavailable') return result.code;
      if (response.responseCode >= 300) throw new Error('reservation rejected');
      return result.code;
    } finally { request.destroy(); }
  }

  private static async enroll(secret: string, generation: number): Promise<boolean> {
    if (CloudLiveReminders.registered && Date.now() < CloudLiveReminders.registeredUntil) return true;
    if (!CloudLiveReminders.challenge && Date.now() < CloudLiveReminders.retryEnrollmentAt) return false;
    const token = await pushService.getToken();
    if (generation !== CloudLiveReminders.generation) return false;
    if (!token) throw new Error('registration unavailable');
    if (token === CloudLiveReminders.registered) {
      CloudLiveReminders.registeredUntil = Date.now() + DAY;
      return true;
    }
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
      CloudLiveReminders.retryEnrollmentAt = CloudLiveReminders.challenge ? 0 : Date.now() + (result === 'awaiting_device' ? 60000 : 0);
      if (result !== 'awaiting_device') throw new Error('registration pending');
      return false;
    }
    CloudLiveReminders.registered = token;
    CloudLiveReminders.registeredUntil = Date.now() + DAY;
    CloudLiveReminders.retryEnrollmentAt = 0;
    return true;
  }

  private static async wanted(store: preferences.Preferences, courses: EasEventItem[],
    options: CalendarReminderOptions, now: number): Promise<Map<string, Reservation>> {
    const wanted = new Map<string, Reservation>();
    if (CloudLiveReminders.demoAvailable()) {
      const start = Number(await store.get('demo_start', 0));
      if (Number.isSafeInteger(start) && start + 3 * MINUTE > now && start <= now + 3 * MINUTE) {
        wanted.set(String(start), { kind: 'course', start, end: start + 3 * MINUTE, leadMinutes: 2,
          name: DEMO_NAME, place: DEMO_PLACE, enabled: true, activityId: 0 });
      }
    } else if (CloudLiveReminders.productionAvailable() && options.classes &&
      await ClassReminderStore.getInstance().cloudAllowed()) {
      for (const course of courses) {
        // Preserve the actual end in the reservation. The shorter window only controls display.
        if (course.type !== EasEventType.CLASS || !Number.isSafeInteger(course.from) ||
          !Number.isSafeInteger(course.to) || course.to <= course.from || course.to - course.from > 8 * HOUR ||
          courseLiveEnd(course.from, course.to) <= now ||
          course.from > now + 7 * DAY) continue;
        const plan: Reservation = { kind: 'course', start: course.from, end: course.to,
          leadMinutes: options.classMinutes, name: displayText(course.name === 'NULL' ? '' : course.name, '课程', 100),
          place: displayText(course.place, '地点待定', 120), enabled: true, activityId: 0 };
        wanted.set(JSON.stringify(plan), plan);
      }
    }
    return wanted;
  }

  private static async apply(store: preferences.Preferences, courses: EasEventItem[],
    options: CalendarReminderOptions, generation: number): Promise<string> {
    const now = Date.now();
    const wanted = await CloudLiveReminders.wanted(store, courses, options, now);
    const values = (await store.getAll()) as Record<string, preferences.ValueType>;
    const adds: PendingReservation[] = [];
    const cancellations: PendingReservation[] = [];
    const savedEnds: number[] = [];
    for (const property of Object.keys(values)) {
      if (!property.startsWith('plan_')) continue;
      const row = JSON.parse(String(values[property])) as PendingReservation;
      const end = courseLiveEnd(row.plan.start, row.plan.end);
      if (row.plan.kind !== 'course' || end <= now ||
        (DEBUG && (row.plan.name !== DEMO_NAME || row.plan.place !== DEMO_PLACE))) {
        await store.delete(property);
      } else if (!row.plan.enabled || !wanted.has(row.key)) {
        if (!row.submitted) {
          await store.delete(property);
          continue;
        }
        row.plan.enabled = false;
        await store.put(property, JSON.stringify(row));
        cancellations.push(row);
      } else {
        if (row.accepted) savedEnds.push(end);
        else adds.push(row);
        wanted.delete(row.key);
      }
    }
    // Save the cancellation and allocate the replacement ID before performing any network IO.
    let nextId = Number(await store.get('next_id', DEBUG ? 500000000 : 100000000));
    for (const key of wanted.keys()) {
      if (nextId >= 2147483647) throw new Error('activity IDs exhausted');
      const plan = wanted.get(key)!;
      plan.activityId = ++nextId;
      const row: PendingReservation = { key, accepted: false, submitted: false, plan };
      await store.put('plan_' + nextId, JSON.stringify(row));
      adds.push(row);
    }
    if (wanted.size) await store.put('next_id', nextId);
    if (wanted.size || Object.keys(values).length) await store.flush();
    const active = adds.length > 0 || savedEnds.length > 0;
    if (!active && !cancellations.length) {
      return !DEBUG && options.classes && await ClassReminderStore.getInstance().cloudAllowed() ?
        '近 7 天暂无可预约的课程' : '';
    }
    let secret = String(await store.get('installation', ''));
    if (!secret) {
      secret = buffer.from(cryptoFramework.createRandom().generateRandomSync(32).data).toString('hex');
      await store.put('installation', secret);
      await store.flush();
    }
    if (cancellations.length) CloudLiveReminders.remember(generation, '正在撤销预约');
    for (const row of cancellations) {
      if (generation !== CloudLiveReminders.generation) return '正在更新预约';
      try {
        if (await CloudLiveReminders.post(secret, row.plan) !== 'saved') return CANCEL_PENDING;
        await store.delete('plan_' + row.plan.activityId);
        await store.flush();
      } catch (_) { return CANCEL_PENDING; }
    }
    if (!active) return DEBUG ? '已取消调测预约' : '';
    if (generation !== CloudLiveReminders.generation) return '正在更新预约';
    if (!DEBUG && !await ClassReminderStore.getInstance().cloudAllowed()) return '';
    if (adds.length) CloudLiveReminders.remember(generation, '正在同步课程预约');
    try {
      if (!await CloudLiveReminders.enroll(secret, generation)) return '等待设备验证，请暂时保持应用打开';
    } catch (error) {
      const code = (error as BusinessError)?.code;
      if (code === 1000900010) {
        return DEBUG ? '推送身份校验失败，请核对调试 Profile 和应用 ID' : '推送身份校验失败，请检查应用版本';
      }
      if (code === 1000900012) return '当前应用尚未开通推送服务';
      if (code === 1000900011) return '网络不可用，请联网后重试';
      if (code === 1000900008) return '无法连接推送服务，请稍后重试';
      throw new Error('push enrollment failed');
    }
    for (const row of adds) {
      if (generation !== CloudLiveReminders.generation) return '正在更新预约';
      const end = courseLiveEnd(row.plan.start, row.plan.end);
      if (end <= Date.now()) continue;
      if (!row.submitted) {
        // A lost response may still mean a successful write. Keep the same ID for retries and cancellation.
        row.submitted = true;
        await store.put('plan_' + row.plan.activityId, JSON.stringify(row));
        await store.flush();
      }
      if (!DEBUG && !await ClassReminderStore.getInstance().cloudAllowed()) return '';
      if (generation !== CloudLiveReminders.generation) return '正在更新预约';
      if (end <= Date.now()) continue;
      const reply = await CloudLiveReminders.post(secret, row.plan);
      if (reply === 'scene_unavailable') return DEBUG ? '课程实况窗调测尚未开放' : '课程实况窗服务尚未开放';
      if (reply !== 'saved') throw new Error('reservation pending');
      row.accepted = true;
      await store.put('plan_' + row.plan.activityId, JSON.stringify(row));
      await store.flush();
      savedEnds.push(end);
    }
    const count = savedEnds.filter(end => end > Date.now()).length;
    if (!count) return '';
    return DEBUG ? '已预约虚构课程' : '已同步 ' + count.toString() + ' 个课程预约';
  }
}

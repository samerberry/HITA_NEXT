import { ScheduleChangeSignal } from '../../../common/util/ScheduleChangeSignal';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { CalendarReminderOptions } from './CalendarSyncStore';

const STORE_NAME: string = 'hitanext_store';
const ENABLED_KEY: string = 'class_reminder_enabled';
const LEAD_MINUTES_KEY: string = 'class_reminder_lead_minutes';
const NOTIFIED_KEY: string = 'class_reminder_notified';
const RESERVATIONS_KEY: string = 'timetable_agent_reservations';
// A new, explicit grant. Never infer cloud consent from the old live view or reminder switches.
const CLOUD_COURSE_KEY: string = 'course_live_cloud_consent_v1';

export interface AgentReservation {
  key: string;
  fireAt: number;
  // 首次同步时已进入提醒窗口，由应用立即发送的本地通知。
  alertId?: number;
}

export class ClassReminderStore {
  private static instance: ClassReminderStore | undefined = undefined;
  private store: preferences.Preferences | undefined = undefined;

  static getInstance(): ClassReminderStore {
    if (ClassReminderStore.instance === undefined) {
      ClassReminderStore.instance = new ClassReminderStore();
    }
    return ClassReminderStore.instance;
  }

  async init(context: common.Context): Promise<void> {
    if (this.store !== undefined) {
      return;
    }
    try {
      this.store = await preferences.getPreferences(context, { name: STORE_NAME });
    } catch (e) {
      this.store = undefined;
    }
  }

  async loadEnabled(strict: boolean = false): Promise<boolean> {
    if (this.store === undefined) {
      if (strict) throw new Error('提醒设置暂时无法读取');
      return false;
    }
    try {
      return Boolean(await this.store.get(ENABLED_KEY, false));
    } catch (e) {
      if (strict) throw new Error('提醒设置暂时无法读取');
      return false;
    }
  }

  async saveEnabled(enabled: boolean): Promise<void> {
    if (this.store === undefined) throw new Error('提醒设置暂时无法保存');
    await this.store.put(ENABLED_KEY, enabled);
    await this.store.flush();
    ScheduleChangeSignal.notify();
  }

  static validLeadMinutes(value: number): boolean {
    return Number.isInteger(value) && value >= 1 && value <= 120;
  }

  async options(): Promise<CalendarReminderOptions> {
    const options = new CalendarReminderOptions();
    options.classes = await this.loadEnabled(true);
    options.exams = await this.loadExamEnabled();
    options.classMinutes = await this.loadLeadMinutes(true);
    options.examMinutes = await this.loadExamLeadMinutes();
    return options;
  }

  async cloudAllowed(): Promise<boolean> {
    return this.store !== undefined && (await this.store.get(CLOUD_COURSE_KEY, false)) === true;
  }

  async saveCloudAllowed(on: boolean): Promise<void> {
    if (this.store === undefined) throw new Error('课程实况窗设置暂时无法保存');
    await this.store.put(CLOUD_COURSE_KEY, on);
    await this.store.flush();
    ScheduleChangeSignal.notify();
  }

  async loadLeadMinutes(strict: boolean = false): Promise<number> {
    if (this.store === undefined) {
      if (strict) throw new Error('提醒设置暂时无法读取');
      return 15;
    }
    try {
      const value: number = Number(await this.store.get(LEAD_MINUTES_KEY, 15));
      return ClassReminderStore.validLeadMinutes(value) ? value : 15;
    } catch (_) {
      if (strict) throw new Error('提醒设置暂时无法读取');
      return 15;
    }
  }

  async saveLeadMinutes(value: number): Promise<void> {
    if (!ClassReminderStore.validLeadMinutes(value)) throw new Error('请输入 1–120 的整数');
    if (this.store === undefined) throw new Error('提醒设置暂时无法保存');
    await this.store.put(LEAD_MINUTES_KEY, value);
    await this.store.flush();
    ScheduleChangeSignal.notify();
  }

  async loadExamEnabled(): Promise<boolean> {
    return this.store !== undefined && Boolean(await this.store.get('exam_reminder_enabled', false));
  }

  async saveExamEnabled(enabled: boolean): Promise<void> {
    if (this.store === undefined) throw new Error('提醒设置暂时无法保存');
    await this.store.put('exam_reminder_enabled', enabled);
    await this.store.flush();
    ScheduleChangeSignal.notify();
  }

  async loadExamLeadMinutes(): Promise<number> {
    const value: number = this.store === undefined ? 60 : Number(await this.store.get('exam_reminder_lead_minutes', 60));
    return ClassReminderStore.validLeadMinutes(value) ? value : 60;
  }

  async saveExamLeadMinutes(minutes: number): Promise<void> {
    if (!ClassReminderStore.validLeadMinutes(minutes) || this.store === undefined) throw new Error('提醒时间无效');
    await this.store.put('exam_reminder_lead_minutes', minutes);
    await this.store.flush();
    ScheduleChangeSignal.notify();
  }

  async legacyNotified(): Promise<Set<string>> {
    if (this.store === undefined) throw new Error('提醒设置暂时无法读取');
    return new Set<string>(String(await this.store.get(NOTIFIED_KEY, '')).split('|'));
  }

  async reservations(): Promise<AgentReservation[]> {
    if (this.store === undefined) throw new Error('提醒记录暂时无法读取');
    return JSON.parse(String(await this.store.get(RESERVATIONS_KEY, '[]'))) as AgentReservation[];
  }

  async saveReservations(rows: AgentReservation[]): Promise<void> {
    if (this.store === undefined) throw new Error('提醒记录暂时无法保存');
    await this.store.put(RESERVATIONS_KEY, JSON.stringify(rows));
    await this.store.flush();
  }
}

import { common } from '@kit.AbilityKit';
import { buffer, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { EasEventItem, EasEventType } from '../../common/model/timetable/TimetableModels';
import { EasSessionStore } from '../eas/EasSessionStore';
import { TimetableHistoryAccount } from '../timetable/data/TimetableHistoryAccount';
import { TimetableResolver } from '../timetable/data/TimetableResolver';
import { TimetableSelectionStore } from '../timetable/data/TimetableSelectionStore';
import { TimetableTimeline } from '../timetable/data/TimetableTimeline';
import { Booking } from './ShenzhenLibrary';

const NOTIFY = 'library-booking-notify-';
const SILENT = 'library-booking-silent-';
const TITLE = '图书馆预约';

export class BookingTimes {
  from: number = 0;
  to: number = 0;
  active: boolean = false;
  cancelled: boolean = false;

  private static minutes(time: string): number {
    if (typeof time !== 'string' || !/^([01]?\d|2[0-3]):[0-5]\d(:00)?$/.test(time)) return -1;
    const parts = time.split(':');
    return Number(parts[0]) * 60 + Number(parts[1]);
  }

  static read(item: Booking, now: number = Date.now()): BookingTimes | undefined {
    if (!item || !Number.isSafeInteger(item.id) || item.id <= 0 || typeof item.spaceName !== 'string' ||
      !item.spaceName.trim() || item.spaceName.length > 150 || !/^\d{4}-\d{2}-\d{2}$/.test(item.reservationDate)) return undefined;
    const day = Date.parse(item.reservationDate + 'T00:00:00+08:00');
    const a = BookingTimes.minutes(item.startTime);
    const b = BookingTimes.minutes(item.endTime);
    if (!Number.isFinite(day) || new Date(day + 28800000).toISOString().slice(0, 10) !== item.reservationDate ||
      a < 0 || b <= a) return undefined;
    const slot = new BookingTimes();
    slot.from = day + a * 60000;
    slot.to = day + b * 60000;
    const status = typeof item.statusStr === 'string' ? item.statusStr.trim() : '';
    slot.cancelled = /^(?:预约)?(?:已)?(?:取消|撤销|提前结束|提前终止|终止|作废)$/.test(status) ||
      /^(?:已|用户已|管理员已)取消预约$/.test(status);
    const unavailable = /取消|终止|结束|失效|过期|完成|离开|签退|违约|爽约|拒绝|未通过|失败|驳回|审核中|待审核/.test(status);
    slot.active = slot.to > now && !slot.cancelled && !unavailable &&
      (item.isAllowCancel === true || item.isAllowEarlyEnd === true ||
        /^(已预约|预约成功|待使用|待签到|已签到|使用中|进行中|待入座|待履约|待入场|预约生效)$/.test(status));
    return slot;
  }
}

export class LibraryAgendaState {
  added: number[] = [];
  notify: number[] = [];
  message: string = '';
}

/** 按校区账号、预约编号与日期定位。日程中不写账号、预约编号、同行人或联系方式。 */
export class LibraryAgenda {
  private db: RdbHelper;
  private selection: TimetableSelectionStore;
  private owner: string;

  private constructor(db: RdbHelper, selection: TimetableSelectionStore, owner: string) {
    this.db = db;
    this.selection = selection;
    this.owner = owner;
  }

  static async open(context: common.Context): Promise<LibraryAgenda> {
    const db = RdbHelper.getInstance();
    const selection = TimetableSelectionStore.getInstance();
    await db.init(context);
    await selection.init(context);
    await EasSessionStore.getInstance().init(context);
    return new LibraryAgenda(db, selection, await TimetableHistoryAccount.current('SHENZHEN:'));
  }

  private async key(item: Booking, owner: string = this.owner): Promise<string> {
    const payload = JSON.stringify(['SHENZHEN', owner || 'local', String(item.id), item.reservationDate]);
    try {
      if (canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) {
        const hash = cryptoFramework.createMd('SHA256');
        await hash.update({ data: new util.TextEncoder().encodeInto(payload) });
        const bytes = (await hash.digest()).data;
        if (bytes.length === 32) return buffer.from(bytes).toString('hex');
      }
    } catch (_) {}
    throw new Error('无法核对预约，请稍后重试');
  }

  private async find(key: string): Promise<EasEventItem | undefined> {
    return (await this.db.getEventById(NOTIFY + key, true)) ?? (await this.db.getEventById(SILENT + key, true));
  }

  // 馆方登录独立于教务。补登教务后，仅复用同一馆方预约在无教务账号时建立且未被编辑的日程。
  private async linked(item: Booking, times: BookingTimes, key: string): Promise<EasEventItem | undefined> {
    const own = await this.find(key);
    if (own || !this.owner) return own;
    const local = await this.find(await this.key(item, ''));
    return local && this.matches(item, times, local) ? local : undefined;
  }

  private matches(item: Booking, times: BookingTimes, event: EasEventItem): boolean {
    return event.type === EasEventType.OTHER && event.name === TITLE && event.place === item.spaceName.trim() &&
      event.from === times.from && event.to === times.to && !event.teacher && !event.subjectId;
  }

  private async assertCurrent(active: () => boolean): Promise<void> {
    if (await TimetableHistoryAccount.current('SHENZHEN:') !== this.owner || !active()) {
      throw new Error('预约列表已变更，请刷新后重试');
    }
  }

  async add(item: Booking, notify: boolean, active: () => boolean): Promise<void> {
    const times = BookingTimes.read(item);
    if (!times?.active) throw new Error('该预约不可加入日程');
    const key = await this.key(item);
    if (await this.linked(item, times, key)) throw new Error('预约已加入日程');
    const id = await this.selection.load(true);
    const anchor = id ? await this.db.getTimetableById(id, true) : await TimetableResolver.getForDisplay(this.db, true);
    if (!anchor) throw new Error('请先选择课表');
    const timeline = await TimetableTimeline.load(this.db, anchor, Date.now());
    const events = timeline ? await timeline.events(this.db, true) : await this.db.getEventsOfTimetable(anchor.id, true);
    const table = timeline?.termAt(times.from) ?? anchor;
    if (times.from < table.startTime) throw new Error('预约早于当前课表，请切换课表');
    const conflict = events.concat(await this.db.getEventsOfTimetable('', true)).find((row: EasEventItem) =>
      row.type !== EasEventType.TAG && row.from < times.to && row.to > times.from);
    if (conflict) throw new Error('与“' + conflict.name + '”时间重叠');
    const event = new EasEventItem();
    event.id = (notify ? NOTIFY : SILENT) + key;
    event.type = EasEventType.OTHER;
    event.timetableId = table.id;
    event.name = TITLE;
    event.place = item.spaceName.trim();
    event.from = times.from;
    event.to = times.to;
    await this.assertCurrent(active);
    if (await this.selection.load(true) !== id || !active()) throw new Error('当前课表已变更，请刷新后重试');
    // 写入前事务再次检查冲突，提交后由 RdbHelper 统一通知日历、提醒与桌面卡片。
    await this.db.addPersonalEvent(event);
  }

  private async removeIfUnchanged(item: Booking, times: BookingTimes, event: EasEventItem,
    active: () => boolean): Promise<void> {
    if (!this.matches(item, times, event)) {
      throw new Error('日程已修改，请在时间表中处理');
    }
    await this.assertCurrent(active);
    await this.db.deleteEvent(event.id, event);
  }

  async remove(item: Booking, active: () => boolean): Promise<void> {
    const times = BookingTimes.read(item);
    if (!times) return;
    const event = await this.linked(item, times, await this.key(item));
    if (event) await this.removeIfUnchanged(item, times, event, active);
  }

  /** 只处理馆方明确返回的取消或提前结束。缺页、空列表和不明状态都不触发删除。 */
  async sync(records: Booking[], active: () => boolean): Promise<LibraryAgendaState> {
    const state = new LibraryAgendaState();
    for (const item of records) {
      if (!active()) break;
      const times = BookingTimes.read(item);
      if (!times || times.to <= Date.now()) continue;
      const event = await this.linked(item, times, await this.key(item));
      if (!event) continue;
      if (times.cancelled) {
        try {
          await this.removeIfUnchanged(item, times, event, active);
          continue;
        } catch (_) {
          state.message = '部分预约日程未能移除，请在时间表中核对';
        }
      }
      state.added.push(item.id);
      if (event.id.startsWith(NOTIFY)) state.notify.push(item.id);
    }
    return state;
  }
}

import { common } from '@kit.AbilityKit';
import { RdbHelper } from '../../common/db/RdbHelper';
import { DAY_MILLIS, EasTimePeriodInDay, EasTimetable } from '../../common/model/timetable/TimetableModels';
import { EasApiClient } from '../eas/EasApiClient';
import { EasDataProvider } from '../eas/EasDataProvider';
import { EasCampus, EasSession } from '../eas/EasSession';
import { EasSessionStore } from '../eas/EasSessionStore';
import { EasTimetableImporter } from '../eas/EasTimetableImporter';
import { EasUserMessages } from '../eas/EasUserMessages';
import { ClassroomBuildingPreference } from '../eas/classroom/ClassroomBuildingPreference';
import { ClassroomTarget, ClassroomWindow } from '../eas/classroom/ClassroomWindow';
import {
  ClassroomAvailability, ClassroomBuilding, ClassroomQueryError, ClassroomRoom
} from '../eas/classroom/EmptyClassroomData';
import { EmptyClassroomService } from '../eas/classroom/EmptyClassroomService';
import { isWeihaiGraduate } from '../eas/data/WeihaiGraduateTimetable';
import { DemoAccount } from '../eas/demo/DemoAccount';
import { EasTermItem } from '../eas/model/EasModels';
import { LocalTimetableApi } from './LocalTimetableApi';

const MINUTE: number = 60000;
const BEIJING: number = 480 * MINUTE;

function field(params: Record<string, Object>, key: string): string {
  const raw = params[key];
  if (raw === undefined || raw === null) return '';
  if (typeof raw !== 'string' || raw.length > 120) throw new ClassroomQueryError('INPUT', '空教室查询条件无效');
  return raw.trim();
}

function pageNumber(params: Record<string, Object>, key: string, fallback: number, min: number, max: number): number {
  const raw = params[key];
  if (raw === undefined || raw === null || raw === '') return fallback;
  const value = typeof raw === 'number' ? raw : typeof raw === 'string' && /^\d+$/.test(raw) ? Number(raw) : -1;
  if (!Number.isInteger(value) || value < min || value > max) throw new ClassroomQueryError('INPUT', '分页参数无效');
  return value;
}

function midnight(localDate: Date): number {
  return Date.UTC(localDate.getFullYear(), localDate.getMonth(), localDate.getDate()) - BEIJING;
}

// School calendars store civil dates at local midnight. ClassroomWindow uses Beijing time on every device.
function schoolDay(input: string, now: number): number {
  const clock = new Date(now + BEIJING);
  const today = new Date(clock.getUTCFullYear(), clock.getUTCMonth(), clock.getUTCDate());
  const match = input.match(/^(?:(\d{4})-)?(\d{1,2})[-月](\d{1,2})日?$/);
  if (match !== null) {
    const year = match[1] ? Number(match[1]) : today.getFullYear();
    const month = Number(match[2]) - 1;
    const date = Number(match[3]);
    const value = new Date(year, month, date);
    if (!match[1] && value.getTime() < today.getTime()) value.setFullYear(year + 1);
    if (year < 1000 || value.getMonth() !== month || value.getDate() !== date) {
      throw new ClassroomQueryError('INPUT', '日期不存在，请核对日期');
    }
    return midnight(value);
  }
  try {
    return midnight(new Date(LocalTimetableApi.resolveSingleDay(input || '今天', today.getTime())));
  } catch (_) {
    throw new ClassroomQueryError('INPUT', '请指定具体的一天，例如明天或下周一');
  }
}

function minutes(value: string, fallback: number): number {
  if (!value) return fallback;
  if (!/^([01]\d|2[0-3]):[0-5]\d$/.test(value)) throw new ClassroomQueryError('INPUT', '请用 HH:mm 表示查询时间');
  return (Number(value.slice(0, 2)) * 60 + Number(value.slice(3))) * MINUTE;
}

function clockText(time: number): string {
  const value = Math.floor(time / MINUTE);
  return Math.floor(value / 60).toString().padStart(2, '0') + ':' + (value % 60).toString().padStart(2, '0');
}

function normalized(name: string): string {
  return name.toLowerCase().replace(/[\s-]/g, '');
}

function buildingLabel(building: ClassroomBuilding, buildings: ClassroomBuilding[]): string {
  return building.area && buildings.some(other => other.name === building.name && other.area !== building.area) ?
    building.name + '（区域' + building.area + '）' : building.name;
}

class RoomFilter {
  matches: ClassroomBuilding[] = [];
  room: string = '';

  constructor(buildings: ClassroomBuilding[], keyword: string, preferred: number) {
    const key = normalized(keyword);
    if (!key || /^\d{2,}[a-z]?$/.test(key)) {
      this.matches = [buildings[preferred] ?? buildings[0]];
      this.room = key;
      return;
    }
    this.matches = buildings.filter(item => normalized(buildingLabel(item, buildings)) === key);
    if (this.matches.length) return;
    // Resolve the longest building prefix before interpreting the remaining text as a room number.
    let longest = 0;
    for (const building of buildings) {
      const name = normalized(building.name);
      const prefix = /^[a-z]+楼$/.test(name) && !key.startsWith(name) ? name.slice(0, -1) : name;
      if (!prefix || !key.startsWith(prefix) || prefix.length < longest) continue;
      const room = key.slice(prefix.length);
      if (room && !/^[a-z]*\d+[a-z]?$/.test(room)) continue;
      if (prefix.length > longest) this.matches = [];
      this.matches.push(building);
      this.room = room;
      longest = prefix.length;
    }
    // 小艺有时会将“默认教学楼”作为楼名传入。先保留真实楼名及楼号匹配，只接受完整的偏好指代。
    if (!this.matches.length && /^(默认|(?:默认|常用)的?(?:教学)?楼|default)$/i.test(keyword.replace(/\s+/g, ''))) {
      this.matches = [buildings[preferred] ?? buildings[0]];
    }
    if (!this.matches.length) this.matches = buildings.filter(item => normalized(item.name).includes(key));
  }

  accepts(room: ClassroomRoom): boolean {
    const name = normalized(room.name);
    if (!this.room || name === this.room) return true;
    if (!name.endsWith(this.room)) return false;
    return !/\d/.test(name.charAt(name.length - this.room.length - 1));
  }
}

/** Read one building from the same EAS source and timetable rules used by EmptyClassroomPage. */
export class RoomAssistant {
  static async query(context: common.Context, params: Record<string, Object>): Promise<Record<string, Object>> {
    try {
      return await RoomAssistant.read(context, params);
    } catch (error) {
      if (error instanceof ClassroomQueryError && (error.kind === 'INPUT' || error.kind === 'AUTH')) {
        return { 'status': error.kind === 'INPUT' ? 'invalid_params' : 'login_required',
          'action': 'rooms', 'message': error.message };
      }
      const message = error instanceof ClassroomQueryError ? error.message :
        EasUserMessages.fromError(error instanceof Error ? error.message : '', '暂时无法查询空教室，请稍后重试');
      return { 'status': 'error', 'action': 'rooms', 'message': message };
    }
  }

  private static async read(context: common.Context, params: Record<string, Object>): Promise<Record<string, Object>> {
    const now = Date.now();
    const day = schoolDay(field(params, 'dueDate'), now);
    const keyword = field(params, 'keyword');
    const start = field(params, 'startTime');
    const current = now >= day && now < day + DAY_MILLIS ? Math.floor((now - day) / MINUTE) * MINUTE : 0;
    const from = minutes(start, current);
    const to = minutes(field(params, 'endTime'), -1);
    if (to >= 0 && from >= to) throw new ClassroomQueryError('INPUT', '请指定同一天内先开始后结束的时段');
    const offset = pageNumber(params, 'offset', 0, 0, 1000000);
    const limit = pageNumber(params, 'limit', 10, 1, 50);
    const store = EasSessionStore.getInstance();
    await store.init(context);
    const session = await store.loadPreferred();
    if (!session || session.loginExpired) throw new ClassroomQueryError('AUTH', '请在 HITA 的“更多”中重新登录教务后再查询');
    EmptyClassroomService.assertSession(session);
    const campus = session.campus === EasCampus.SHENZHEN ? '深圳' : session.campus === EasCampus.WEIHAI ? '威海' : '本部';
    const provider = new EasDataProvider(new EasApiClient());
    const terms = await provider.getAllTerms(session);
    if (!terms.length) throw new ClassroomQueryError('DATA', '教务未返回可查询的学期');
    const db = RdbHelper.getInstance();
    await db.init(context);
    const tables = await db.getTimetables(true);
    const term = terms.find((item: EasTermItem) => tables.some((table: EasTimetable) =>
      table.code === EasTimetableImporter.timetableCode(session, item) &&
      day >= midnight(new Date(table.startTime)) && day <= midnight(new Date(table.endTime)))) ??
      terms.find(item => item.isCurrent) ?? terms[0];
    const calendar = await EasTimetableImporter.loadStartDate(db, provider, session, term);
    const week = ClassroomWindow.week(day, midnight(new Date(calendar.startTime)));
    if (!week) throw new ClassroomQueryError('DATA', '无法确认当天教学周，请在 HITA 空教室中核对学期和周次');
    const schedule: EasTimePeriodInDay[] = isWeihaiGraduate(session) ?
      await provider.getWeihaiGraduateSchedule(session, term) :
      session.demoMode || session.campus === EasCampus.SHENZHEN ?
        await provider.getShenzhenScheduleStructure(session, term, true) :
        EasTimetableImporter.scheduleStructure(session.campus);
    if (!ClassroomWindow.validSchedule(schedule)) throw new ClassroomQueryError('DATA', '未获取到校区作息');
    const first = schedule.find(period => period.to.toMills() > from);
    if (!first) throw new ClassroomQueryError('INPUT', '该时刻之后已没有可查询的节次');
    const begin = Math.max(from, first.from.toMills());
    const target = new ClassroomTarget(day + begin, day + (to >= 0 ? to : first.to.toMills()), '');
    const slot = ClassroomWindow.match(target, schedule);
    if (!slot || (start && begin !== from) || (to >= 0 && to > schedule[slot.end - 1].to.toMills())) {
      throw new ClassroomQueryError('INPUT', '校区节次无法连续覆盖所选时段，请调整起止时间');
    }
    const service = new EmptyClassroomService(new EasApiClient());
    const buildings = await service.getBuildings(session);
    if (!buildings.length) throw new ClassroomQueryError('DATA', '教务未返回可查询的教学楼');
    const filter = new RoomFilter(buildings, keyword, await ClassroomBuildingPreference.load(context, session, buildings));
    if (filter.matches.length !== 1) {
      const choices = filter.matches.length ? filter.matches : buildings;
      return { 'status': 'needs_selection', 'action': 'rooms', 'campus': campus,
        'message': '请指定一栋教学楼', 'candidates': choices.map(item => buildingLabel(item, buildings)) };
    }
    const building = filter.matches[0];
    const rooms = await service.query(session, term, building, week);
    const active = await store.loadPreferred();
    if (!active || active.loginExpired || active.sessionGeneration !== session.sessionGeneration ||
      active.campus !== session.campus || active.getStudentType() !== session.getStudentType() ||
      active.demoMode !== session.demoMode || (active.stuId || active.username) !== (session.stuId || session.username)) {
      throw new ClassroomQueryError('STALE', '教务账号已变更，请重新查询');
    }
    if (!rooms.length) throw new ClassroomQueryError('DATA', '该教学楼本周暂无排课数据，无法判断空闲');
    const matches = rooms.filter(room => filter.accepts(room));
    if (!matches.length) throw new ClassroomQueryError('INPUT', '在' + building.name + '未找到指定教室，请核对楼名和教室号');
    const records: Record<string, Object>[] = [];
    let unknown = 0;
    for (const room of matches) {
      const state = slot.availability(room);
      if (state === ClassroomAvailability.UNKNOWN) unknown++;
      if (state !== ClassroomAvailability.FREE) continue;
      const opening = ClassroomWindow.opening(room, slot.day, schedule, begin);
      if (opening.from !== begin || opening.to < to || opening.duration() <= 0) continue;
      records.push({ 'name': room.name, 'startTime': clockText(begin), 'endTime': opening.until(),
        'minutes': opening.duration() / MINUTE, 'fullPeriods': opening.fullPeriods });
    }
    if (unknown === matches.length) throw new ClassroomQueryError('DATA', '该时段排课状态未知，无法判断空闲');
    records.sort((a, b) => Number(b['minutes']) - Number(a['minutes']) || String(a['name']).localeCompare(String(b['name'])));
    const page = records.slice(offset, offset + limit);
    const hasMore = offset + page.length < records.length;
    return { 'status': 'ok', 'action': 'rooms', 'campus': campus, 'building': buildingLabel(building, buildings),
      'date': new Date(day + BEIJING).toISOString().slice(0, 10), 'week': week, 'startTime': clockText(begin),
      'endTime': to >= 0 ? clockText(to) : '', 'demo': DemoAccount.isSession(session), 'unknown': unknown,
      'total': records.length, 'returned': page.length, 'hasMore': hasMore,
      'nextOffset': hasMore ? offset + page.length : -1, 'records': page };
  }
}

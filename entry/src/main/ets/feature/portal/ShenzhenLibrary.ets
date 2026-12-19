import { buffer, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { http } from '@kit.NetworkKit';
import { webview } from '@kit.ArkWeb';

export const LIBRARY_SITE = 'https://www.utszlib.edu.cn/';
export const BOOKING_SITE = LIBRARY_SITE + 'space-reservation-fg/';
const API = BOOKING_SITE + 'x-space-reservation-api/web/';
const WALL = LIBRARY_SITE + 'smart-wall_api/smart-walls/';

export interface LibraryStats {
  current: number;
  visitors: number;
  free: number;
  occupied: number;
  updated: number;
}

export interface Pod {
  id: number;
  name: string;
  spaceTypeId: number;
  capacity?: number;
  teamCapacity?: number;
  spaceTypeName?: string;
  areaFullName?: string;
  isDisableSelect?: boolean;
  isNeedReserve?: boolean;
  gtDurationMinutes?: number;
  ltDurationMinutes?: number;
  allowUseDurationList?: string[];
}

export interface Companion {
  id: number;
  contactUserName: string;
}

export function validGroup(pod: Pod, ids: number[]): boolean {
  if (pod.spaceTypeId === 41) return ids.length === 0;
  return (pod.spaceTypeId === 40 || pod.spaceTypeId === 42) &&
    ids.length >= Math.max(1, (pod.teamCapacity ?? 2) - 1) && ids.length < (pod.capacity ?? 4) &&
    ids.every((id: number, index: number) => Number.isSafeInteger(id) && id > 0 && ids.indexOf(id) === index);
}

export interface Booking {
  id: number;
  spaceName: string;
  reservationDate: string;
  startTime: string;
  endTime: string;
  statusStr?: string;
  isAllowCancel?: boolean;
  isAllowEarlyEnd?: boolean;
}

interface ResponseData {
  success?: boolean;
  errorMsg?: string;
  errorCode?: string;
  model?: Record<string, string | number>;
  data?: Pod[] | Booking[] | Companion[];
}

interface BookingBody {
  spaceId: number;
  reservationDate: string;
  startTime: string;
  endTime: string;
  notes: string;
  subUserContactsIds: number[];
}

export function libraryDate(offset: number, now: number = Date.now()): string {
  return new Date(now + 28800000 + offset * 86400000).toISOString().slice(0, 10);
}

function minutes(time: string): number {
  if (!/^([01]?\d|2[0-3]):[0-5]\d(:00)?$/.test(time)) return -1;
  const parts = time.split(':');
  return Number(parts[0]) * 60 + Number(parts[1]);
}

export function canReserve(pod: Pod, day: string, start: string, end: string, now: number = Date.now()): boolean {
  const a = minutes(start);
  const b = minutes(end);
  const single = pod.spaceTypeId === 41;
  if (![40, 41, 42].includes(pod.spaceTypeId) || pod.isDisableSelect || pod.isNeedReserve === false ||
    a < 0 || b <= a || b - a < (pod.gtDurationMinutes ?? (single ? 20 : 30)) || b - a > (pod.ltDurationMinutes ?? (single ? 60 : 120)) ||
    !(Date.parse(day + 'T00:00:00+08:00') + a * 60000 > now)) return false;
  return (pod.allowUseDurationList ?? []).some((range: string) => {
    const pair = range.split('-');
    if (pair.length !== 2) return false;
    const from = minutes(pair[0].trim());
    return from >= 0 && from <= a && minutes(pair[1].trim()) >= b;
  });
}

function count(value: string | number | undefined): number {
  if (value === undefined || !/^\d+$/.test(String(value)) || !Number.isSafeInteger(Number(value))) {
    throw new Error('图书馆统计数据不完整');
  }
  return Number(value);
}

async function md5(value: string): Promise<string> {
  const digest = cryptoFramework.createMd('MD5');
  await digest.update({ data: new util.TextEncoder().encodeInto(value) });
  return buffer.from((await digest.digest()).data).toString('hex');
}

// SmartWall and the reservation service use different request formats.
async function request(path: string, query: Record<string, string>, wall: boolean,
  body?: string): Promise<ResponseData> {
  const base = (wall ? WALL : API) + path;
  const headers: Record<string, string> = { 'X-Requested-With': 'XMLHttpRequest', 'Accept': 'application/json' };
  query['lang'] = 'zh_CN';
  query['nonce'] = await md5(util.generateRandomUUID());
  if (!wall) {
    query['trackingId'] = await md5(util.generateRandomUUID());
    const cookie = await webview.WebCookieManager.fetchCookie(base);
    if (!cookie) throw new Error('请先登录图书馆空间预约系统');
    headers['Cookie'] = cookie;
  }
  const fields: Record<string, string> = {};
  for (const key of Object.keys(query)) fields[key] = query[key];
  if (body !== undefined) {
    headers['Content-Type'] = 'application/json';
    const values = JSON.parse(body) as Record<string, string | number | number[]>;
    for (const key of Object.keys(values)) {
      fields[key] = Array.isArray(values[key]) ? JSON.stringify(values[key]) : String(values[key]);
    }
  }
  const payload = Object.keys(fields).sort().map((key: string) => key + '=' + fields[key]).join('');
  query['signature'] = await md5(payload + (wall ? 'wm-receive-confirm' : 'pima_space_reservation_fg'));
  const url = base + '?' + Object.keys(query).map((key: string) => key + '=' + encodeURIComponent(query[key])).join('&');
  const client = http.createHttp();
  try {
    const options: http.HttpRequestOptions = {
      method: body === undefined ? http.RequestMethod.GET : http.RequestMethod.POST,
      header: headers, maxRedirects: 0, usingCache: false, connectTimeout: 6000, readTimeout: 8000,
      expectDataType: http.HttpDataType.STRING
    };
    if (body !== undefined) options.extraData = body;
    const response = await client.request(url, options);
    if (response.responseCode !== 200 || typeof response.result !== 'string' || !response.result.trim().startsWith('{')) {
      throw new Error('图书馆服务不可用或登录已过期');
    }
    const result = JSON.parse(response.result) as ResponseData;
    if (result.success === false || result.errorCode || (wall && !result.success) ||
      (body !== undefined && result.success !== true)) {
      throw new Error(result.errorMsg || '图书馆未确认操作');
    }
    return result;
  } finally {
    client.destroy();
  }
}

export class ShenzhenLibrary {
  static async stats(): Promise<LibraryStats> {
    const responses = await Promise.all([request('peoples', {}, true), request('room-nums', {}, true)]);
    const people = responses[0].model;
    const rooms = responses[1].model;
    return { current: count(people?.['curInNum']), visitors: count(people?.['todayInNum']),
      free: count(rooms?.['useAble']), occupied: count(rooms?.['haveUse']), updated: Date.now() };
  }

  static async pods(day: string): Promise<Pod[]> {
    const query: Record<string, string> = { 'selectedDate': day, 'ruleIsNull': 'false', 'page': '1', 'limit': '1000' };
    const result = await request('spaces', query, false);
    if (result.data === undefined || !Array.isArray(result.data)) throw new Error('无法读取仓位');
    return (result.data as Pod[]).filter((item: Pod) => [40, 41, 42].includes(item.spaceTypeId));
  }

  static async history(): Promise<Booking[]> {
    const query: Record<string, string> = { 'page': '1', 'limit': '50' };
    const result = await request('reservations', query, false);
    if (result.data === undefined || !Array.isArray(result.data)) throw new Error('无法读取预约');
    return result.data as Booking[];
  }

  static async companions(): Promise<Companion[]> {
    const query: Record<string, string> = { 'page': '1', 'limit': '100' };
    const result = await request('reservation-contacts', query, false);
    if (!Array.isArray(result.data)) throw new Error('无法读取同行人');
    return (result.data as Companion[]).map((person: Companion): Companion => {
      return { id: person.id, contactUserName: person.contactUserName };
    });
  }

  static async reserve(pod: Pod, day: string, start: string, end: string, phone: string,
    ids: number[] = []): Promise<void> {
    if (!validGroup(pod, ids)) throw new Error('请检查同行人数');
    if (!canReserve(pod, day, start, end) || !/^1\d{10}$/.test(phone)) throw new Error('请检查预约时间和手机号');
    const body: BookingBody = { spaceId: pod.id, reservationDate: day, startTime: start, endTime: end,
      notes: phone, subUserContactsIds: ids };
    await request('reservations', {}, false, JSON.stringify(body));
  }

  static async finish(record: Booking, early: boolean): Promise<void> {
    if (!Number.isSafeInteger(record.id) || !(early ? record.isAllowEarlyEnd : record.isAllowCancel)) {
      throw new Error('当前预约不可操作');
    }
    await request('reservations/' + record.id + (early ? '/early-terminate' : '/cancel'), {}, false,
      early ? '{}' : JSON.stringify({ reason: '个人行程调整' }));
  }
}

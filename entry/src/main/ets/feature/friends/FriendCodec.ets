import { util } from '@kit.ArkTS';
import { zlib } from '@kit.BasicServicesKit';

// HITA Android v1 (timetable-core/feature/timetableshare/protocol).
const PREFIX: string = 'HITA1:';
const MAX_MESSAGE: number = 131072;
const MAX_TOKEN: number = 65536;
const MAX_BYTES: number = 1048576;
const DAY: number = 86400000;
const SHANGHAI: number = 8 * 3600000;
const INVALID: string = '课表口令内容有误，请让好友重新分享';
const TOO_LONG: string = '课表口令过长，请尝试仅分享忙闲';
const ZONE: string = 'Asia/Shanghai';

export class FriendPeriod {
  startMinute: number;
  endMinute: number;

  constructor(startMinute: number, endMinute: number) {
    this.startMinute = startMinute;
    this.endMinute = endMinute;
  }
}

export class FriendOccurrence {
  startMillis: number;
  endMillis: number;
  courseIndex: number;
  place: string;

  constructor(startMillis: number, endMillis: number, courseIndex: number = -1, place: string = '') {
    this.startMillis = startMillis;
    this.endMillis = endMillis;
    this.courseIndex = courseIndex;
    this.place = place;
  }
}

export class SharedTimetable {
  shareId: string = '';
  nickname: string = '';
  mode: string = 'busy';
  timetableName: string = '课表';
  termName: string = '学期';
  startMillis: number = 0;
  endMillis: number = 0;
  periods: FriendPeriod[] = [];
  courses: string[] = [];
  occurrences: FriendOccurrence[] = [];
}

type WireRow = (number | string)[];

interface WireTimetable {
  v: number;
  id: string;
  n: string;
  m: string;
  t: WireRow;
  p: number[][];
  c?: string[];
  e: WireRow[];
}

function verify(condition: boolean): void {
  if (!condition) throw new Error(INVALID);
}

function checkText(value: string, max: number, allowEmpty: boolean = false): void {
  verify(typeof value === 'string' && value.length <= 2 * max && (allowEmpty || value.trim().length > 0));
  let length: number = 0;
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff) {
      const low = value.charCodeAt(++i);
      verify(low >= 0xdc00 && low <= 0xdfff);
    } else {
      verify(code < 0xdc00 || code > 0xdfff);
    }
    length++;
  }
  verify(length <= max);
}

function validTime(value: number): boolean {
  return Number.isInteger(value) && value >= Date.UTC(2000, 0, 1) - SHANGHAI &&
    value < Date.UTC(2100, 0, 1) - SHANGHAI;
}

function dayStart(value: number): number {
  return Math.floor((value + SHANGHAI) / DAY) * DAY - SHANGHAI;
}

function validate(schedule: SharedTimetable): void {
  verify(typeof schedule.shareId === 'string' &&
    /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(schedule.shareId));
  verify(schedule.mode === 'busy' || schedule.mode === 'full');
  checkText(schedule.nickname.trim(), 40);
  const full = schedule.mode === 'full';
  if (full) {
    checkText(schedule.timetableName, 80);
    checkText(schedule.termName, 80);
    verify(schedule.courses.length > 0 && schedule.courses.length <= 512);
    for (const name of schedule.courses) checkText(name, 120);
  }
  verify(validTime(schedule.startMillis) && validTime(schedule.endMillis) &&
    schedule.endMillis > schedule.startMillis && schedule.endMillis - schedule.startMillis <= DAY * 370);
  verify(schedule.periods.length > 0 && schedule.periods.length <= 48);
  let previousEnd: number = 0;
  for (const p of schedule.periods) {
    verify(Number.isInteger(p.startMinute) && Number.isInteger(p.endMinute) &&
      p.startMinute >= previousEnd && p.startMinute < p.endMinute && p.endMinute <= 1440);
    previousEnd = p.endMinute;
  }
  const lower = dayStart(schedule.startMillis);
  const upper = dayStart(schedule.endMillis) + DAY;
  if (!schedule.occurrences.length) throw new Error('课表中没有可分享的课次');
  verify(schedule.occurrences.length <= 4096);
  for (const e of schedule.occurrences) {
    verify(validTime(e.startMillis) && validTime(e.endMillis) && e.startMillis >= lower &&
      e.endMillis <= upper && e.endMillis > e.startMillis && e.endMillis - e.startMillis <= DAY);
    if (full) {
      verify(Number.isInteger(e.courseIndex) && e.courseIndex >= 0 && e.courseIndex < schedule.courses.length);
      checkText(e.place, 120, true);
    }
  }
}

function ordered(schedule: SharedTimetable): FriendOccurrence[] {
  const sorted = schedule.occurrences.slice().sort((a: FriendOccurrence, b: FriendOccurrence): number =>
    a.startMillis - b.startMillis || a.endMillis - b.endMillis || a.courseIndex - b.courseIndex);
  if (schedule.mode === 'full') return sorted;
  const merged: FriendOccurrence[] = [];
  for (const e of sorted) {
    const prev = merged[merged.length - 1];
    if (prev && e.startMillis <= prev.endMillis && dayStart(prev.startMillis) === dayStart(e.startMillis) &&
      e.endMillis - prev.startMillis <= DAY) {
      prev.endMillis = Math.max(prev.endMillis, e.endMillis);
    } else {
      merged.push(new FriendOccurrence(e.startMillis, e.endMillis));
    }
  }
  return merged;
}

// Only the packed wire fields are serialized. Busy mode never copies user-defined table names or course data.
function serialize(schedule: SharedTimetable): string {
  validate(schedule);
  const full = schedule.mode === 'full';
  const wire: WireTimetable = {
    v: 1, id: schedule.shareId.toLowerCase(), n: schedule.nickname.trim(), m: schedule.mode,
    t: [full ? schedule.timetableName : '课表', full ? schedule.termName : '学期',
      schedule.startMillis, schedule.endMillis, ZONE],
    p: schedule.periods.map((p: FriendPeriod): number[] => [p.startMinute, p.endMinute]),
    c: full ? schedule.courses : undefined,
    e: ordered(schedule).map((e: FriendOccurrence): WireRow => full ?
      [e.courseIndex, e.startMillis, e.endMillis, e.place] : [e.startMillis, e.endMillis])
  };
  return JSON.stringify(wire);
}

// One flat object containing arrays, quoted strings and decimal integers only.
// Count keys before JSON.parse can silently collapse duplicates.
function parseWire(json: string): WireTimetable {
  let depth: number = 0;
  let keys: number = 0;
  let quoted: boolean = false;
  for (let i = 0; i < json.length; i++) {
    const ch = json[i];
    if (quoted && ch === '\\') {
      i++;
    } else if (ch === '"') {
      quoted = !quoted;
    } else if (!quoted) {
      if (ch === '[' || ch === '{') verify(++depth <= 3);
      else if (ch === ']' || ch === '}') depth--;
      else if (ch === ':') verify(++keys <= 8);
      else if (ch === '.' || ch === 'e' || ch === 'E') throw new Error(INVALID);
    }
  }
  const wire = JSON.parse(json) as WireTimetable;
  verify(wire.v === 1 && (wire.m === 'full' || wire.m === 'busy'));
  const names = Object.keys(wire).sort().join(',');
  verify(wire.m === 'full' ? keys === 8 && names === 'c,e,id,m,n,p,t,v' :
    keys === 7 && names === 'e,id,m,n,p,t,v');
  return wire;
}

function deserialize(json: string): SharedTimetable {
  const wire = parseWire(json);
  verify(typeof wire.id === 'string' && typeof wire.n === 'string');
  verify(Array.isArray(wire.t) && wire.t.length === 5 && wire.t[4] === ZONE);
  verify(Array.isArray(wire.p) && wire.p.length <= 48 && Array.isArray(wire.e) && wire.e.length <= 4096);
  const result = new SharedTimetable();
  result.shareId = wire.id.toLowerCase();
  result.nickname = wire.n.trim();
  result.mode = wire.m;
  result.timetableName = wire.t[0] as string;
  result.termName = wire.t[1] as string;
  checkText(result.timetableName, 80);
  checkText(result.termName, 80);
  result.startMillis = wire.t[2] as number;
  result.endMillis = wire.t[3] as number;
  for (const p of wire.p) {
    verify(Array.isArray(p) && p.length === 2);
    result.periods.push(new FriendPeriod(p[0], p[1]));
  }
  if (wire.m === 'full') {
    if (!wire.c || !Array.isArray(wire.c)) throw new Error(INVALID);
    result.courses = wire.c;
  }
  for (const e of wire.e) {
    verify(Array.isArray(e) && e.length === (wire.m === 'full' ? 4 : 2));
    result.occurrences.push(wire.m === 'full' ?
      new FriendOccurrence(e[1] as number, e[2] as number, e[0] as number, e[3] as string) :
      new FriendOccurrence(e[0] as number, e[1] as number));
  }
  validate(result);
  result.occurrences = ordered(result);
  return result;
}

// zlib windowBits 15 + 16 selects gzip including CRC and length checks. Bound output
// even when the trailer lies about its size, and reject trailing bytes/multiple members.
async function gzip(input: Uint8Array, encode: boolean): Promise<Uint8Array> {
  const zip = zlib.createZipSync();
  const out = new ArrayBuffer(encode ? 49152 : MAX_BYTES + 1);
  const stream: zlib.ZStream = {
    nextIn: input.buffer.slice(input.byteOffset, input.byteOffset + input.byteLength),
    availableIn: input.byteLength, nextOut: out, availableOut: out.byteLength
  };
  const init = encode ? await zip.deflateInit2(stream, zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
    zlib.CompressMethod.DEFLATED, 31, zlib.MemLevel.MEM_LEVEL_DEFAULT,
    zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY) : await zip.inflateInit2(stream, 31);
  verify(init === zlib.ReturnStatus.OK);
  try {
    const status = encode ? await zip.deflate(stream, zlib.CompressFlushMode.FINISH) :
      await zip.inflate(stream, zlib.CompressFlushMode.FINISH);
    const state = await zip.getZStream();
    const count = state.totalOut ?? 0;
    if (count >= out.byteLength) throw new Error(TOO_LONG);
    verify(status === zlib.ReturnStatus.STREAM_END && state.totalIn === input.byteLength && count > 0);
    return new Uint8Array(out, 0, count);
  } finally {
    if (encode) await zip.deflateEnd(stream);
    else await zip.inflateEnd(stream);
  }
}

function base64Url(bytes: Uint8Array): string {
  return new util.Base64Helper().encodeToStringSync(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export class FriendCodec {
  static extract(message: string): string {
    if (message.length > MAX_MESSAGE) throw new Error('分享消息过长，请只粘贴课表口令');
    const marker = /HITA(\d+):/g;
    const match = marker.exec(message);
    if (!match) throw new Error('没有找到 HITA1 课表口令');
    if (marker.exec(message)) throw new Error('请一次只导入一份课表口令');
    if (match[1] !== '1') throw new Error('暂不支持此版本的课表口令');
    const start = match.index + PREFIX.length;
    const stop = /[\s，。；：！？、（）【】《》“”‘’,.!?;:()\[\]<>"']/;
    let end = start;
    while (end < message.length && !stop.test(message[end])) end++;
    if (end - match.index > MAX_TOKEN) throw new Error(TOO_LONG);
    const payload = message.slice(start, end);
    verify(/^[A-Za-z0-9_-]+$/.test(payload) && payload.length % 4 !== 1);
    if (end + 1 < message.length && !/\s/.test(message[end])) {
      verify(!/[A-Za-z0-9_-]/.test(message[end + 1]));
    }
    return PREFIX + payload;
  }

  static async encode(schedule: SharedTimetable): Promise<string> {
    const bytes = util.TextEncoder.create().encodeInto(serialize(schedule));
    if (bytes.byteLength > MAX_BYTES) throw new Error(TOO_LONG);
    const token = PREFIX + base64Url(await gzip(bytes, true));
    if (token.length > MAX_TOKEN) throw new Error(TOO_LONG);
    return token;
  }

  static async decode(message: string): Promise<SharedTimetable> {
    const payload = FriendCodec.extract(message).slice(PREFIX.length);
    try {
      const padded = payload.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - payload.length % 4) % 4);
      const bytes = new util.Base64Helper().decodeSync(padded);
      verify(bytes.byteLength >= 18 && base64Url(bytes) === payload);
      const plain = await gzip(bytes, false);
      return deserialize(util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(plain));
    } catch (_) {
      throw new Error(INVALID);
    }
  }
}

import { HomeworkAuth, HomeworkFailure, HomeworkHttp, HomeworkItem, HomeworkResponse, HomeworkSnapshot } from './HomeworkTypes';

const HOST = 'geniusta.hitsz.edu.cn';
const ORIGIN = 'https://' + HOST + ':10086';
const API = ORIGIN + '/api/v1/';
const COOKIE_PREFIX = 'gta_prod_session_';
const ID = /^[A-Za-z0-9_-]{1,256}$/;
const COOKIE_VALUE = /^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]{1,4096}$/;
const UNFINISHED = ['not_submitted', 'late_unsubmitted', 'makeup_unsubmitted', 'closed_unsubmitted'];

type Row = Record<string, Object>;

interface LoginPayload {
  username: string;
  password: string;
}

function row(value: Object): Row {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new HomeworkFailure('format');
  return value as Row;
}

function list(value: Object): Object[] {
  if (!Array.isArray(value)) throw new HomeworkFailure('format');
  return value as Object[];
}

function text(value: Object): string {
  if (typeof value !== 'string' || !value.trim()) throw new HomeworkFailure('format');
  return value;
}

function id(value: Object): string {
  const key = text(value);
  if (!ID.test(key)) throw new HomeworkFailure('format');
  return key;
}

function section(value: Object | null): string {
  if (value === null) return '';
  if (typeof value === 'number' && Number.isSafeInteger(value) && value >= 0) return String(value);
  return id(value);
}

function student(value: Object): string {
  const user = row(value);
  if (text(user['role']) !== 'student') throw new HomeworkFailure('auth');
  return id(user['public_id']);
}

/** 时间必须自带时区，不能用设备的本地时区推断平台的截止时间。 */
function date(value: Object): number {
  const raw = text(value);
  const parts = /^(\d{4})-(\d\d)-(\d\d)T([01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d{1,9})?)?(Z|[+-](?:0\d|1[0-7]):[0-5]\d|[+-]18:00)$/i.exec(raw);
  const stamp = Date.parse(raw);
  if (!parts || !Number.isFinite(stamp) ||
    new Date(Date.UTC(Number(parts[1]), Number(parts[2]) - 1, Number(parts[3]))).toISOString().slice(0, 10) !== raw.slice(0, 10)) {
    throw new HomeworkFailure('format');
  }
  return stamp;
}

/** 先限制嵌套层数，跳过字符串和转义字符，具体语法仍由 JSON.parse 校验。 */
function checkEnvelope(raw: string): void {
  if (raw.length > 4 * 1024 * 1024) throw new HomeworkFailure('format');
  let depth = 0;
  let quoted = false;
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i];
    if (quoted && ch === '\\') i++;
    else if (ch === '"') quoted = !quoted;
    else if (!quoted && (ch === '[' || ch === '{')) {
      if (++depth > 64) throw new HomeworkFailure('format');
    } else if (!quoted && (ch === ']' || ch === '}')) depth--;
  }
}

function data(response: HomeworkResponse, login: boolean = false): Object {
  const status = response.status;
  if (status === 401 || (login && [400, 403, 422].includes(status))) throw new HomeworkFailure('auth');
  if (status === 429) throw new HomeworkFailure('limit');
  if (status >= 500 || status === 0) throw new HomeworkFailure('network');
  if (status === 403 || status === 404) throw new HomeworkFailure('access');
  if (status < 200 || status >= 300) throw new HomeworkFailure('format');
  checkEnvelope(response.body);
  try {
    return row(JSON.parse(response.body) as Object)['data'];
  } catch (_) {
    throw new HomeworkFailure('format');
  }
}

function parseSession(response: HomeworkResponse): HomeworkAuth {
  const result = row(data(response, true));
  const account = student(result['user']);
  const session = row(result['session']);
  let expiresAt = date(session['expires_at']);
  const name = COOKIE_PREFIX + id(session['id']) + '=';
  let cookie = '';
  for (const raw of response.cookies) {
    const fields = raw.split(';').map((field: string): string => field.trim());
    if (!fields[0].startsWith(name)) continue;
    if (cookie || /[\r\n]/.test(raw) || !COOKIE_VALUE.test(fields[0].slice(name.length))) throw new HomeworkFailure('format');
    const attrs = new Map<string, string>();
    for (const field of fields.slice(1)) {
      const index = field.indexOf('=');
      if (index < 0) attrs.set(field.toLowerCase(), '');
      else attrs.set(field.substring(0, index).trim().toLowerCase(), field.slice(index + 1).trim());
    }
    const domain = (attrs.get('domain') ?? HOST).toLowerCase().replace(/^\./, '');
    if (domain !== HOST || attrs.get('path') !== '/' || !attrs.has('secure') || !attrs.has('httponly')) {
      throw new HomeworkFailure('format');
    }
    if (attrs.has('max-age')) {
      const seconds = Number(attrs.get('max-age'));
      if (!Number.isFinite(seconds)) throw new HomeworkFailure('format');
      expiresAt = Math.min(expiresAt, Date.now() + seconds * 1000);
    } else if (attrs.has('expires')) {
      const expires = Date.parse(attrs.get('expires') ?? '');
      if (!Number.isFinite(expires)) throw new HomeworkFailure('format');
      expiresAt = Math.min(expiresAt, expires);
    }
    cookie = fields[0];
  }
  if (!cookie) throw new HomeworkFailure('format');
  if (expiresAt <= Date.now()) throw new HomeworkFailure('auth');
  return new HomeworkAuth('genius', ORIGIN, cookie, account, expiresAt);
}

class Course {
  key: string;
  title: string;
  group: string;

  constructor(course: Row) {
    this.key = id(course['public_id']);
    this.title = text(course['name']);
    this.group = section(course['current_user_section_id'] ?? null);
  }
}

function courses(value: Object): Course[] {
  const result: Course[] = [];
  const seen = new Set<string>();
  for (const raw of list(value)) {
    const entry = row(raw);
    if (text(entry['current_user_role']) !== 'student') continue;
    const course = new Course(entry);
    if (seen.has(course.key)) throw new HomeworkFailure('format');
    seen.add(course.key);
    result.push(course);
  }
  return result;
}

/** 分班、未分班各自的排期优先于基础排期。明确的空截止时间会取消基础截止时间。 */
function schedule(task: Row, group: string): Row {
  if (!group) return row(task['ungrouped_schedule'] ?? task);
  let match: Row | undefined = undefined;
  for (const raw of list(task['section_schedules'] ?? [])) {
    const override = row(raw);
    if (section(override['section_id']) !== group) continue;
    if (match) throw new HomeworkFailure('format');
    match = override;
  }
  return match ?? task;
}

function assignments(value: Object, course: Course): HomeworkItem[] {
  const items: HomeworkItem[] = [];
  for (const raw of list(value)) {
    const task = row(raw);
    if (typeof task['is_released'] !== 'boolean') throw new HomeworkFailure('format');
    if (!task['is_released'] || task['submission_state'] === null || task['submission_state'] === undefined) continue;
    const status = row(task['submission_state'])['status'];
    if (typeof status !== 'string' || !UNFINISHED.includes(status)) continue;
    const due = schedule(task, course.group)['due_date'];
    if (due === null) continue;
    items.push(new HomeworkItem(id(task['public_id']), text(task['title']), course.title, date(due), course.key, ORIGIN + '/'));
  }
  return items;
}

export class GeniusTa {
  static readonly ORIGIN: string = ORIGIN;

  static async login(username: string, password: string, http: HomeworkHttp): Promise<HomeworkAuth> {
    if (!username.trim() || !password) throw new HomeworkFailure('auth');
    const headers = new Map<string, string>();
    headers.set('Accept', 'application/json');
    headers.set('Content-Type', 'application/json; charset=utf-8');
    headers.set('Origin', ORIGIN);
    headers.set('Referer', ORIGIN + '/login');
    const payload: LoginPayload = { username: username.trim(), password: password };
    return parseSession(await http.request(API + 'auth/login', headers, JSON.stringify(payload)));
  }

  static async read(auth: HomeworkAuth, http: HomeworkHttp): Promise<HomeworkSnapshot> {
    const split = auth.cookie.indexOf('=');
    const session = auth.cookie.substring(COOKIE_PREFIX.length, split);
    if (auth.platform !== 'genius' || auth.origin !== ORIGIN || !(auth.expiresAt > Date.now()) || split <= COOKIE_PREFIX.length ||
      !auth.cookie.startsWith(COOKIE_PREFIX) || !ID.test(session) || !COOKIE_VALUE.test(auth.cookie.slice(split + 1))) {
      throw new HomeworkFailure('auth');
    }
    const headers = new Map<string, string>();
    headers.set('Accept', 'application/json');
    headers.set('Cookie', auth.cookie);
    headers.set('X-GeniusTA-Session', session);
    const me = await http.request(API + 'auth/me', headers);
    if (me.status === 403 || student(data(me)) !== auth.accountId) throw new HomeworkFailure('auth');
    const enrolled = courses(data(await http.request(API + 'courses', headers)));
    const failed: string[] = [];
    const items: HomeworkItem[] = [];
    const seen = new Set<string>();
    let lastFailure: HomeworkFailure | undefined = undefined;
    for (let index = 0; index < enrolled.length; index++) {
      if (auth.expiresAt <= Date.now()) throw new HomeworkFailure('auth');
      const course = enrolled[index];
      let rows: HomeworkItem[];
      try {
        const response = await http.request(API + 'courses/' + course.key + '/assignments', headers);
        if (response.status >= 500) {
          failed.push(course.key);
          lastFailure = new HomeworkFailure('network');
          continue;
        }
        rows = assignments(data(response), course);
      } catch (error) {
        if (!(error instanceof HomeworkFailure)) throw error as Error;
        const failure = error as HomeworkFailure;
        if (failure.reason === 'network' || failure.reason === 'limit') {
          // 已有部分课程成功时保留其余课程的旧快照，停止继续请求。
          if (failed.length === index) throw failure;
          for (let rest = index; rest < enrolled.length; rest++) failed.push(enrolled[rest].key);
          break;
        }
        if (failure.reason !== 'access' && failure.reason !== 'format') throw failure;
        failed.push(course.key);
        lastFailure = failure;
        continue;
      }
      for (const item of rows) {
        if (seen.has(item.id)) throw new HomeworkFailure('format');
        seen.add(item.id);
        items.push(item);
      }
    }
    if (lastFailure && failed.length === enrolled.length) throw lastFailure;
    return new HomeworkSnapshot(auth.accountId, items, failed);
  }
}

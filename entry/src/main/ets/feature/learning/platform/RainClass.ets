import { JSON as ArkJSON } from '@kit.ArkTS';
import { HomeworkAuth, HomeworkFailure, HomeworkHttp, HomeworkItem, HomeworkSnapshot } from './HomeworkTypes';

// 长江雨课堂。待考列表只覆盖未开考的考试，需要同时读取课程章节中的作业、测验和考试。
const HISTORY_MS = 30 * 86400000;
const MAX_COURSES = 100;
const MAX_WORK_CHECKS = 12;
const UPCOMING = '/v/rain_exam/get_upcoming_exam/';
const COOKIE_VALUE = /^[\x21\x23-\x2b\x2d-\x3a\x3c-\x5b\x5d-\x7e]{1,4096}$/;
type RainRow = Record<string, Object>;

function object(value: Object | null | undefined): RainRow {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new HomeworkFailure('format');
  return value as RainRow;
}

function rows(value: Object): RainRow[] {
  if (!Array.isArray(value)) throw new HomeworkFailure('format');
  return (value as Object[]).map((item: Object): RainRow => object(item));
}

function label(value: Object): string {
  return typeof value === 'string' ? value.trim().replace(/\s+/g, ' ') : '';
}

function id(value: Object): string {
  const text = String(value ?? '');
  return /^[1-9]\d{0,19}$/.test(text) ? text : '';
}

function account(data: RainRow): string {
  const profile: RainRow = data['user_profile'] ? object(data['user_profile']) : {};
  for (const value of [data['user_id'], data['userid'], profile['user_id'], profile['userid'], data['id'], profile['id']]) {
    const key = id(value);
    if (key) return key;
  }
  // 姓名、学校及登录凭据都不能用来区分两名同名同学。
  throw new HomeworkFailure('format');
}

function deadline(value: Object): number {
  if (value === null || value === undefined || value === '') return 0;
  if (typeof value !== 'string' && typeof value !== 'number') throw new HomeworkFailure('format');
  const timestamp = Number(value);
  const ms = Math.trunc(timestamp > 1e11 ? timestamp : timestamp * 1000);
  if (!Number.isSafeInteger(ms) || ms > 8640000000000000) throw new HomeworkFailure('format');
  return Math.max(ms, 0);
}

function hasSubmitted(row: RainRow): boolean {
  const submittedAt = row['submit_time'];
  if (typeof submittedAt === 'number' && submittedAt > 0) return true;
  if (typeof submittedAt === 'string' && (Number(submittedAt) > 0 ||
    (/^\d{4}-/.test(submittedAt) && Date.parse(submittedAt) > 0))) return true;
  for (const field of ['is_assessed', 'is_submitted', 'submitted', 'is_submit', 'is_finish']) {
    if (/^(true|yes|1|已提交|已交卷)$/i.test(String(row[field]))) return true;
  }
  return false;
}

// 有些详情只返回试卷配置。没有交卷字段时不能把列表刷新当成一次成功核对。
function explicitlyUnsubmitted(row: RainRow): boolean {
  return ['is_submitted', 'submitted', 'is_submit'].some(field => /^(false|no|0|未提交|未交卷)$/i.test(String(row[field])));
}

function count(value: Object): number {
  if (typeof value !== 'number' && (typeof value !== 'string' || !/^\d+$/.test(value))) return -1;
  const parsed = Number(value);
  return Number.isSafeInteger(parsed) && parsed >= 0 ? parsed : -1;
}

function submissionState(value: Object, work: boolean): boolean | undefined {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return undefined;
  const state = value as RainRow;
  if (work) {
    // 普通作业按题提交。进度中的 0/0、缺项或异常计数不能当作已交。
    const total = count(state['total']);
    const done = count(state['done']);
    if (explicitlyUnsubmitted(state)) return false;
    if (total > 0 && done >= 0 && done <= total) return done === total;
  } else {
    // 测验即使题目全部答完，仍需单独交卷。状态 1、2 仍可作答。
    const code = count(state['status']);
    if (code >= 1) return code > 2;
  }
  if (hasSubmitted(state)) return true;
  if (explicitlyUnsubmitted(state)) return false;
  return undefined;
}

// 普通作业可以逐题提交。只答了部分题目时，作业还要留在待办里。
function answered(problem: RainRow): boolean {
  if (!problem['user']) return false;
  const user = object(problem['user']);
  if (explicitlyUnsubmitted(user)) return false;
  if (hasSubmitted(user)) return true;
  const answers = user['my_answers'];
  if (Array.isArray(answers) && answers.length > 0) return true;
  if (!user['answer']) return false;
  const answer = object(user['answer']);
  const pics = answer['pics'];
  return label(answer['content']).length > 0 || (Array.isArray(pics) && pics.length > 0);
}

class RainCourse {
  classroom: string;
  university: string;
  sku: string;
  name: string;

  constructor(row: RainRow) {
    this.classroom = id(row['classroom_id']);
    this.university = id(row['university_id']) || id(row['uv_id']);
    this.sku = id(row['course_id']);
    this.name = label(row['course_name']);
    if (!this.classroom || !this.sku || !this.name) throw new HomeworkFailure('format');
  }
}

function courseList(value: Object): RainCourse[] {
  const unique = new Map<string, RainCourse>();
  for (const row of rows(value)) {
    if (!label(row['course_name']) && !row['classroom_id']) continue;
    const course = new RainCourse(row);
    const previous = unique.get(course.classroom);
    if (previous && previous.sku !== course.sku) throw new HomeworkFailure('format');
    unique.set(course.classroom, course);
  }
  return Array.from(unique.values());
}

/** 章节 id 和试卷业务 id 属于两个不同的编号空间。只将摘要交给本地缓存。 */
class RainEntry {
  kind: string;
  item: HomeworkItem;
  leaf: string;
  business: string;
  startAt: number;
  completed: boolean;

  constructor(kind: string, item: HomeworkItem, leaf: string, business: string, startAt: number, completed: boolean) {
    this.kind = kind;
    this.item = item;
    this.leaf = leaf;
    this.business = business;
    this.startAt = startAt;
    this.completed = completed;
    // 章节或待考列表中出现，并不表示已成功核对交卷状态。
    item.checkPending = true;
    if (kind !== 'work') item.assessment = kind === 'exam' ? '考试' : '测验';
  }

  expired(now: number): boolean {
    return this.item.dueAt > 0 && (this.kind === 'work' ? this.item.dueAt < now - HISTORY_MS : this.item.dueAt <= now);
  }

  titleKey(): string {
    return this.item.courseId + ':' + this.kind + ':' + this.item.title.normalize('NFKC').replace(/\s+/g, '');
  }

  sameWindow(other: RainEntry): boolean {
    // 不同章节项即使同名同截止，也可能是两份独立作业。只有缺乏明细的重复摘要才沿用标题去重。
    if (this.kind === 'work' && (this.business || other.business || this.completed || other.completed ||
      !this.item.checkPending || !other.item.checkPending)) return false;
    if (this.startAt && other.startAt && this.startAt !== other.startAt) return false;
    if (this.item.dueAt === other.item.dueAt) return true;
    // 仅在可匹配待考列表的唯一场次时，才允许章节缺少截止时间。
    return this.kind === 'exam' && ((!this.leaf && !!other.leaf && !other.item.dueAt) ||
      (!other.leaf && !!this.leaf && !this.item.dueAt));
  }
}

function assignments(course: RainCourse, data: RainRow, now: number): RainEntry[] {
  const entries = new Map<string, RainEntry>();
  for (const chapter of rows(data['course_chapter'])) {
    for (const leaf of rows(chapter['section_leaf_list'])) {
      const type = String(leaf['leaf_type']);
      if (!['5', '6', '9', '15'].includes(type)) continue;
      const kind = type === '6' ? 'work' : type === '5' ? 'exam' : 'quiz';
      const leafId = id(leaf['id']);
      if (!leafId) throw new HomeworkFailure('format');
      const key = course.classroom + '-' + leafId;
      if (entries.get(key)?.completed) continue;
      const dueAt = deadline(leaf['score_deadline']) || deadline(leaf['end_time'] ?? leaf['deadline']);
      const title = label(leaf['name']);
      if (!title) throw new HomeworkFailure('format');
      const item = new HomeworkItem(key, title, course.name, dueAt, course.classroom, RainClass.LOGIN_URL);
      const business = kind === 'exam' ? id(leaf['exam_id']) : kind === 'quiz' ? id(leaf['quiz_id']) : '';
      const entry = new RainEntry(kind, item, leafId, business, deadline(leaf['start_time']), hasSubmitted(leaf));
      if (!entry.expired(now)) entries.set(key, entry);
    }
  }
  return Array.from(entries.values());
}

function upcoming(data: Object, courses: RainCourse[], now: number): RainEntry[] {
  const entries: RainEntry[] = [];
  for (const row of rows(data)) {
    if (row['type'] && row['type'] !== 'exam') continue;
    const classroom = id(row['classroom_id']);
    const exam = id(row['id']) || id(row['exam_id']);
    const title = label(row['title']);
    const course = courses.find(item => item.classroom === classroom)?.name || label(row['classroom_name']);
    if (!classroom || !exam || !title || !course) continue;
    const item = new HomeworkItem(classroom + '-exam-' + exam, title, course, deadline(row['end_time']),
      classroom, RainClass.LOGIN_URL);
    const entry = new RainEntry('exam', item, '', exam, deadline(row['start_time']), hasSubmitted(row));
    if (!entry.expired(now)) entries.push(entry);
  }
  return entries;
}

// 优先匹配精确的业务编号。教师重复发布会换编号，再用课堂、类型、标题和场次消重。
function uniqueEntries(source: RainEntry[]): RainEntry[] {
  const exact = new Map<string, RainEntry>();
  for (const entry of source) {
    // 开考后同一场考试会从待考列表转入课程章节，保持本机提醒和卡片跳转使用的编号不变。
    if (entry.kind === 'exam' && entry.business) {
      entry.item.id = entry.item.courseId + '-exam-' + entry.business;
    }
    const key = entry.item.courseId + ':' + entry.kind + ':' + (entry.business ? 'b' + entry.business : 'l' + entry.leaf) +
      (entry.kind === 'work' ? ':' + entry.startAt + ':' + entry.item.dueAt : '');
    const previous = exact.get(key);
    if (!previous) {
      exact.set(key, entry);
    } else {
      previous.completed = previous.completed || entry.completed;
      if (!entry.item.checkPending) previous.item.checkPending = false;
      previous.item.dueAt = previous.item.dueAt || entry.item.dueAt;
      previous.startAt = previous.startAt || entry.startAt;
    }
  }
  const groups = new Map<string, RainEntry[]>();
  const result: RainEntry[] = [];
  for (const entry of exact.values()) {
    const key = entry.titleKey();
    const group = groups.get(key) ?? [];
    const matches = group.filter((item: RainEntry) => item.sameWindow(entry));
    if (matches.length === 1) {
      const previous = matches[0];
      previous.completed = previous.completed || entry.completed;
      if (!entry.item.checkPending) previous.item.checkPending = false;
      previous.item.dueAt = previous.item.dueAt || entry.item.dueAt;
      previous.startAt = previous.startAt || entry.startAt;
      continue;
    }
    group.push(entry);
    groups.set(key, group);
    result.push(entry);
  }
  return result;
}

export class RainClass {
  static readonly ORIGIN: string = 'https://changjiang.yuketang.cn';
  static readonly LOGIN_URL: string = RainClass.ORIGIN + '/';

  static isCandidatePage(origin: string, url: string): boolean {
    if (origin !== RainClass.ORIGIN || !url.startsWith(origin) || /[\s\\]/.test(url)) return false;
    return /^(?::443)?(?:[/?#]|$)/.test(url.slice(origin.length));
  }

  static connection(origin: string, rawCookie: string): HomeworkAuth | undefined {
    if (origin !== RainClass.ORIGIN || !rawCookie || /[^\x20-\x7e]/.test(rawCookie)) return undefined;
    let session = '';
    let csrf = '';
    for (const field of rawCookie.split(';')) {
      const pair = field.trim();
      const separator = pair.indexOf('=');
      if (separator <= 0) continue;
      const name = pair.substring(0, separator);
      if (name !== 'sessionid' && name !== 'session_id' && name !== 'csrftoken') continue;
      if (!COOKIE_VALUE.test(pair.slice(separator + 1))) return undefined;
      if (name === 'csrftoken') {
        if (csrf) return undefined;
        csrf = pair;
      } else {
        if (session) return undefined;
        session = pair;
      }
    }
    if (!session) return undefined;
    return new HomeworkAuth('rain', origin, session + (csrf ? '; ' + csrf : ''), '');
  }

  static async read(auth: HomeworkAuth, http: HomeworkHttp): Promise<HomeworkSnapshot> {
    const session = RainClass.connection(auth.origin, auth.cookie);
    if (!session || auth.platform !== 'rain' || (auth.expiresAt > 0 && auth.expiresAt <= Date.now())) {
      throw new HomeworkFailure('auth');
    }
    const client = new RainClass(session, http);
    const accountId = account(object(await client.get('/v/course_meta/user_info')));
    if (auth.accountId && auth.accountId !== accountId) throw new HomeworkFailure('auth');
    const courses = courseList(await client.get('/v/course_meta/learning_list/'));
    const snapshot = new HomeworkSnapshot(accountId, []);
    const now = Date.now();
    let entries: RainEntry[] = [];
    try {
      entries = upcoming(await client.get(UPCOMING), courses, now);
    } catch (error) {
      // 某些学校未开放待考汇总，章节仍可独立提供正在进行的考试和作业。
      if (error instanceof HomeworkFailure && ['auth', 'limit', 'cancel'].includes(error.reason)) throw error;
    }
    let failure: HomeworkFailure | undefined;
    let stop = false;
    for (let index = 0; index < courses.length; index++) {
      const course = courses[index];
      if (stop || index >= MAX_COURSES) {
        snapshot.failedCourses.push(course.classroom);
        continue;
      }
      try {
        const data = await client.get('/mooc-api/v1/lms/learn/course/chapter?cid=' + course.classroom + '&sku_id=' + course.sku);
        entries = entries.concat(assignments(course, object(data), now));
      } catch (error) {
        failure = error instanceof HomeworkFailure ? error : new HomeworkFailure('network');
        if (failure.reason === 'auth' || failure.reason === 'cancel') throw failure;
        snapshot.failedCourses.push(course.classroom);
        stop = failure.reason === 'network' || failure.reason === 'limit';
      }
    }
    if (failure && !entries.length && snapshot.failedCourses.length === courses.length) throw failure;
    if (!stop) await client.checkPending(entries, courses, now);
    snapshot.items = uniqueEntries(entries).filter(entry => !entry.completed && !entry.expired(now)).map(entry => entry.item);
    return snapshot;
  }

  private http: HomeworkHttp;
  private headers: Map<string, string> = new Map<string, string>();

  private constructor(session: HomeworkAuth, http: HomeworkHttp) {
    this.http = http;
    this.headers.set('Accept', 'application/json');
    this.headers.set('Content-Type', 'application/json');
    this.headers.set('xtbz', 'ykt');
    this.headers.set('x-client', 'app');
    this.headers.set('Referer', RainClass.LOGIN_URL);
    this.headers.set('Cookie', session.cookie);
    const csrf = session.cookie.split('; csrftoken=')[1];
    if (csrf) this.headers.set('X-CSRFToken', csrf);
  }

  private async get(path: string, referer: string = '', university: string = ''): Promise<Object> {
    const headers = new Map<string, string>(this.headers);
    if (referer) headers.set('Referer', referer);
    if (university) {
      headers.set('x-client', 'web');
      headers.set('uv-id', university);
      headers.set('university-id', university);
    }
    const response = await this.http.request(RainClass.ORIGIN + path, headers);
    const status = response.status;
    if (status === 401 || (status === 403 && path === '/v/course_meta/user_info')) throw new HomeworkFailure('auth');
    if (status === 429) throw new HomeworkFailure('limit');
    if (status === 0 || status >= 500) throw new HomeworkFailure('network');
    if (status < 200 || status >= 300) throw new HomeworkFailure('access');
    let root: RainRow;
    try {
      // 课堂和章节编号可能超过 Number 能精确表示的范围。
      root = object(ArkJSON.parse(response.body, undefined, { bigIntMode: ArkJSON.BigIntMode.PARSE_AS_BIGINT }));
    } catch (_) {
      throw new HomeworkFailure('format');
    }
    const code = String(root['code'] ?? root['errcode'] ?? '');
    if (code === '401' || code === '50000' || (code === '403' && path === '/v/course_meta/user_info')) {
      throw new HomeworkFailure('auth');
    }
    if (code === '429') throw new HomeworkFailure('limit');
    if (path.startsWith('/v2/api/web/quiz/quiz_info?')) {
      const message = label(root['errmsg']) || label(root['message']) || label(root['msg']);
      if (/已交卷|已提交|已经交卷|交过卷/.test(message)) {
        const done: RainRow = {};
        done['is_submitted'] = true;
        return done;
      }
    }
    if ((code && code !== '0') || root['success'] === false) throw new HomeworkFailure('access');
    return root['data'];
  }

  /** 网页“未完成”按课堂和章节编号读取进度。普通作业和测验共用一次查询，分别解释状态。 */
  private async leafSchedules(course: RainCourse): Promise<RainRow> {
    const classroom = course.classroom;
    const referer = RainClass.ORIGIN + '/v2/web/studentLog/' + classroom;
    try {
      const info = object(await this.get('/v2/api/web/classrooms/' + classroom + '?role=5&uv_id=' + course.university,
        referer, course.university));
      const university = id(info['uv_id']) || id(info['university_id']) || course.university;
      const platform = id(info['platform']) || id(info['platform_id']);
      const sign = label(info['course_sign']);
      const path = '/mooc-api/v1/lms/learn/course/schedule?cid=' + classroom +
        (sign ? '&sign=' + encodeURIComponent(sign) : '') + '&classroom_id=' + classroom + '&is_h5=true&uv_id=' +
        university + (platform ? '&platform_id=' + platform : '');
      const data = object(await this.get(path, referer, university));
      return object(data['leaf_schedules']);
    } catch (error) {
      // 没有学习进度的课堂仍可通过明细核对。限流、取消和失效会话由调用方处理。
      if (error instanceof HomeworkFailure && ['auth', 'cancel', 'limit'].includes(error.reason)) throw error;
      return {};
    }
  }

  private static workOffset: number = 0;

  private static checkOrder(entries: RainEntry[], now: number): RainEntry[] {
    const active = entries.filter(entry => !entry.completed && !entry.expired(now));
    // 考试章节在交卷后仍会保留到截止日，必须逐场核对。普通作业的逐题检查放在最后。
    active.sort((a: RainEntry, b: RainEntry): number => {
      if (a.kind === 'work' && b.kind !== 'work') return 1;
      if (a.kind !== 'work' && b.kind === 'work') return -1;
      const lateA = a.item.dueAt > 0 && a.item.dueAt <= now;
      const lateB = b.item.dueAt > 0 && b.item.dueAt <= now;
      if (lateA !== lateB) return lateA ? 1 : -1;
      if (lateA) return b.item.dueAt - a.item.dueAt;
      return (a.item.dueAt || Number.MAX_SAFE_INTEGER) - (b.item.dueAt || Number.MAX_SAFE_INTEGER);
    });
    const first = active.findIndex(entry => entry.kind === 'work');
    if (first < 0 || active.length - first <= MAX_WORK_CHECKS) return active;
    // 始终优先核对最近截止的一半，其余名额轮换，避免进度不可用时一直漏掉后面的作业。
    // 进程内只保留偏移量，不记录账号、作业和答题内容。
    const step = Math.floor(MAX_WORK_CHECKS / 2);
    const start = first + step;
    const size = active.length - start;
    const split = start + RainClass.workOffset % size;
    RainClass.workOffset = (RainClass.workOffset + step) % size;
    return active.slice(0, start).concat(active.slice(split), active.slice(start, split));
  }

  private async checkPending(entries: RainEntry[], courses: RainCourse[], now: number): Promise<void> {
    const active = RainClass.checkOrder(entries, now);
    const checked = new Map<string, RainEntry>();
    const byClass = new Map<string, RainEntry[]>();
    for (const entry of active) {
      if (entry.kind === 'exam') continue;
      const group = byClass.get(entry.item.courseId) ?? [];
      group.push(entry);
      byClass.set(entry.item.courseId, group);
    }
    let workCourses = 0;
    let work = 0;
    let networkErrors = 0;
    for (const entry of active) {
      try {
        const classroom = entry.item.courseId;
        const group = byClass.get(classroom);
        if (entry.kind !== 'exam' && group) {
          byClass.delete(classroom);
          const course = courses.find(item => item.classroom === classroom);
          if (course?.university && (entry.kind === 'quiz' || workCourses < MAX_WORK_CHECKS)) {
            if (entry.kind === 'work') workCourses++;
            // 一次应用整门课的进度，避免首项明细限流后丢失其余已知结果。
            const states = await this.leafSchedules(course);
            for (const target of group) {
              const submitted = submissionState(states[target.leaf], target.kind === 'work');
              if (submitted === undefined) continue;
              target.completed = submitted;
              target.item.checkPending = false;
            }
          }
        }
        if (entry.kind === 'work') {
          if (!entry.item.checkPending || work >= MAX_WORK_CHECKS) continue;
          work++;
          entry.completed = await this.fullySubmitted(entry, checked);
        } else if (!entry.completed) {
          await this.checkAssessment(entry, checked);
        }
        networkErrors = 0;
      } catch (error) {
        // 单次明细失败保留该项，继续核对下一项。限流或连续网络故障时停止请求。
        if (!(error instanceof HomeworkFailure) || error.reason === 'limit') break;
        if (error.reason === 'auth' || error.reason === 'cancel') throw error;
        networkErrors = error.reason === 'network' ? networkErrors + 1 : 0;
        if (networkErrors >= 2) break;
      }
    }
  }

  private async leafInfo(entry: RainEntry): Promise<RainRow> {
    const classroom = entry.item.courseId;
    const detail = object(await this.get('/mooc-api/v1/lms/learn/leaf_info/' + classroom + '/' + entry.leaf +
      '/?classroom_id=' + classroom));
    const info: RainRow = detail['content_info'] ? object(detail['content_info']) : {};
    entry.business = id(info['leaf_type_id']) || id(info['courseware_id']);
    return detail;
  }

  /** 只读取考试封面或测验基本信息，不请求试题、换票或开始计时。 */
  private async checkAssessment(entry: RainEntry, checked: Map<string, RainEntry>): Promise<void> {
    const classroom = entry.item.courseId;
    if (!entry.business) await this.leafInfo(entry);
    if (!entry.business) return;
    const key = entry.kind + ':' + classroom + ':' + entry.business;
    const previous = checked.get(key);
    if (previous) {
      entry.completed = previous.completed;
      if (!previous.item.checkPending) entry.item.checkPending = false;
      entry.item.dueAt = previous.item.dueAt || entry.item.dueAt;
      entry.startAt = previous.startAt || entry.startAt;
      return;
    }
    if (entry.kind === 'exam') {
      const cover = object(await this.get('/v/exam/cover?exam_id=' + entry.business + '&classroom_id=' + classroom,
        RainClass.ORIGIN + '/v2/web/exam/' + classroom + '/' + entry.business));
      const result = cover['result'] ? object(cover['result']) : undefined;
      entry.completed = hasSubmitted(cover) || (!!result && (Number(result['status']) >= 3 || hasSubmitted(result)));
      if (explicitlyUnsubmitted(cover) || (result && (/^[012]$/.test(String(result['status'])) ||
        explicitlyUnsubmitted(result)))) entry.item.checkPending = false;
      entry.item.dueAt = deadline(cover['deadline']) || entry.item.dueAt;
      entry.startAt = deadline(cover['start_time']) || entry.startAt;
    } else {
      const quiz = object(await this.get('/v2/api/web/quiz/quiz_info?classroom_id=' + classroom + '&quiz_id=' + entry.business));
      entry.completed = hasSubmitted(quiz);
      if (explicitlyUnsubmitted(quiz)) entry.item.checkPending = false;
      entry.item.dueAt = deadline(quiz['deadline']) || entry.item.dueAt;
    }
    checked.set(key, entry);
  }

  private async fullySubmitted(entry: RainEntry, checked: Map<string, RainEntry>): Promise<boolean> {
    const detail = await this.leafInfo(entry);
    if (explicitlyUnsubmitted(detail)) {
      entry.item.checkPending = false;
      return false;
    }
    if (hasSubmitted(detail)) return true;
    const exercise = entry.business;
    const sku = id(detail['sku_id']);
    if (!exercise || !sku) return false;
    const key = 'work:' + entry.item.courseId + ':' + exercise + ':' + sku + ':' + entry.startAt + ':' + entry.item.dueAt;
    const previous = checked.get(key);
    if (previous) {
      entry.item.checkPending = previous.item.checkPending;
      return previous.completed;
    }
    const result = object(await this.get('/mooc-api/v1/lms/exercise/get_exercise_list/' + exercise + '/' + sku + '/'));
    checked.set(key, entry);
    if (explicitlyUnsubmitted(result)) {
      entry.item.checkPending = false;
      return false;
    }
    if (hasSubmitted(result)) return true;
    const problems = rows(result['problems']);
    if (problems.length > 0) entry.item.checkPending = false;
    return problems.length > 0 && problems.every(answered);
  }
}

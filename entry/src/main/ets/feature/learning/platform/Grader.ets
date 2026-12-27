import { HomeworkAuth, HomeworkFailure, HomeworkHttp, HomeworkItem, HomeworkResponse, HomeworkSnapshot } from './HomeworkTypes';

/** 深圳 Grader 直连和 aTrust 入口各自建立会话，所有读取都沿用登录时的入口。 */
export class Grader {
  static readonly DIRECT: string = 'https://grader.hitsz.edu.cn';
  static readonly GATEWAY: string = 'https://grader-hitsz-edu-cn-s.hitsz.edu.cn';

  static startUrl(origin: string): string {
    if (origin === Grader.GATEWAY) return origin + '/home';
    if (origin === Grader.DIRECT) return origin + '/api/login/sso';
    return '';
  }

  static isCandidatePage(origin: string, url: string): boolean {
    if (!Grader.startUrl(origin) || /[\s\\]/.test(url)) return false;
    // CAS 回调可能先停在根路径，再由前端路由切到 /home。
    const page = url.split(/[?#]/)[0];
    if (!page.startsWith(origin)) return false;
    return /^(?::443)?(?:\/|\/(?:home|courses)(?:\/.*)?)?$/.test(page.slice(origin.length));
  }

  static connection(origin: string, rawCookie: string): HomeworkAuth | undefined {
    if (!Grader.startUrl(origin) || !rawCookie || /[^\x20-\x7e]/.test(rawCookie)) return undefined;
    const gateway = origin === Grader.GATEWAY;
    if (gateway && rawCookie.length > 4096) return undefined;
    const pairs: string[] = [];
    let session = '';
    let csrf = '';
    for (const raw of rawCookie.split(';')) {
      const pair = raw.trim();
      if (!pair) continue;
      const eq = pair.indexOf('=');
      const key = eq < 0 ? '' : pair.substring(0, eq);
      if (gateway) {
        if (!/^[a-zA-Z0-9_.-]+$/.test(key)) return undefined;
        pairs.push(pair);
      }
      if (key !== 'sessionid' && (gateway || key !== 'csrftoken')) continue;
      const value = pair.substring(eq + 1);
      if (!value || /[ ",\\]/.test(value)) return undefined;
      if (key === 'sessionid') {
        if (session) return undefined;
        session = pair;
      } else {
        if (csrf) return undefined;
        csrf = pair;
      }
    }
    if (!session) return undefined;
    // 网关另需同源的 aTrust 会话，直连避免携带其他网页的状态。
    const cookie = gateway ? pairs.join('; ') : session + (csrf ? '; ' + csrf : '');
    return new HomeworkAuth('grader', origin, cookie, '');
  }

  static async read(auth: HomeworkAuth, http: HomeworkHttp): Promise<HomeworkSnapshot> {
    const session = Grader.connection(auth.origin, auth.cookie);
    if (auth.platform !== 'grader' || !session || (auth.expiresAt > 0 && auth.expiresAt <= Date.now())) {
      throw new HomeworkFailure('auth');
    }
    const account = Grader.object(await Grader.get(session, http, '/api/auth/current_user/'));
    const accountId = Grader.id(account['id']);
    Grader.text(account['username']);
    if (auth.accountId && auth.accountId !== accountId) throw new HomeworkFailure('auth');

    const courses = new Map<string, string>();
    for (const course of Grader.rows(await Grader.get(session, http, '/api/courses/?all=true'))) {
      const id = Grader.id(course['id']);
      if (courses.has(id)) throw new HomeworkFailure('format');
      courses.set(id, Grader.text(course['title']));
    }
    const assignments = new Map<string, HomeworkItem>();
    for (const courseId of courses.keys()) {
      const response = await Grader.get(session, http, '/api/assignments/?course=' + courseId);
      for (const row of Grader.rows(response)) {
        if (Grader.id(row['course']) !== courseId || typeof row['published'] !== 'boolean') {
          throw new HomeworkFailure('format');
        }
        const id = Grader.id(row['id']);
        const title = Grader.text(row['title']);
        const dueAt = row['published'] ? Grader.deadline(row['due_time']) : 0;
        const previous = assignments.get(id);
        if (previous && (previous.courseId !== courseId || previous.title !== title || previous.dueAt !== dueAt)) {
          throw new HomeworkFailure('format');
        }
        assignments.set(id, new HomeworkItem(id, title, courses.get(courseId) as string, dueAt, courseId,
          session.origin + '/courses/' + courseId));
      }
    }

    // 列表的 submit_count 常为空。以本人提交记录为准，任何一轮读取失败都保留上一份完整快照。
    for (const row of Grader.rows(await Grader.get(session, http, '/api/submissions/'))) {
      assignments.delete(Grader.id(row['assignment']));
    }
    const items = Array.from(assignments.values()).filter((item: HomeworkItem) => item.dueAt > 0);
    return new HomeworkSnapshot(accountId, items);
  }

  private static async get(auth: HomeworkAuth, http: HomeworkHttp, path: string): Promise<Object> {
    const headers = new Map<string, string>();
    headers.set('Cookie', auth.cookie);
    headers.set('Accept', 'application/json');
    const response: HomeworkResponse = await http.request(auth.origin + path, headers);
    const status = response.status;
    if (status === 401 || status === 403 || (status >= 300 && status < 400)) throw new HomeworkFailure('auth');
    if (status === 429) throw new HomeworkFailure('limit');
    if (status < 200 || status >= 300) throw new HomeworkFailure('network');
    try {
      return JSON.parse(response.body) as Object;
    } catch (_) {
      throw new HomeworkFailure('format');
    }
  }

  private static object(value: Object): Record<string, Object> {
    if (!value || typeof value !== 'object' || Array.isArray(value)) throw new HomeworkFailure('format');
    return value as Record<string, Object>;
  }

  private static rows(value: Object): Record<string, Object>[] {
    if (!Array.isArray(value)) throw new HomeworkFailure('format');
    return (value as Object[]).map((row: Object) => Grader.object(row));
  }

  private static id(value: Object): string {
    if (typeof value !== 'number' || !Number.isSafeInteger(value) || value <= 0) throw new HomeworkFailure('format');
    return String(value);
  }

  private static text(value: Object): string {
    if (typeof value !== 'string' || !value.trim()) throw new HomeworkFailure('format');
    return value.trim();
  }

  private static deadline(value: Object): number {
    if (value === null || value === undefined) return 0;
    if (typeof value !== 'string') throw new HomeworkFailure('format');
    // 保留时区，拒绝设备本地时间推断，以及 Date.parse 会自动进位的非法日历日期。
    const parts = /^(\d{4})-(\d{2})-(\d{2})T(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d{1,9})?)?(?:Z|[+-]\d{2}:\d{2})$/.exec(value);
    if (!parts) return 0;
    const date = new Date(Date.UTC(Number(parts[1]), Number(parts[2]) - 1, Number(parts[3])));
    if (date.toISOString().slice(0, 10) !== value.slice(0, 10)) return 0;
    const time = Date.parse(value);
    return Number.isFinite(time) ? time : 0;
  }
}

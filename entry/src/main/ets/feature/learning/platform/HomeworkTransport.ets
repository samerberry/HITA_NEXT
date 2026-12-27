import { rcp } from '@kit.RemoteCommunicationKit';
import { HomeworkFailure, HomeworkHttp, HomeworkResponse } from './HomeworkTypes';

/** 每次同步固定在一个平台入口。登录和带会话的查询均只读首跳。 */
export class HomeworkTransport implements HomeworkHttp {
  private origin: string;
  private active: () => boolean;
  private deadline: number;

  constructor(origin: string, active: () => boolean) {
    this.origin = origin;
    this.active = active;
    this.deadline = Date.now() + 90000;
  }

  private static headers(fields: Object, name: string): string[] {
    if (!fields) return [];
    const headers = fields as Record<string, string | string[]>;
    for (const key of Object.keys(headers)) {
      if (key.toLowerCase() !== name) continue;
      const values = headers[key];
      return Array.isArray(values) ? values as string[] : [values as string];
    }
    return [];
  }

  async request(url: string, headers: Map<string, string>, body?: string): Promise<HomeworkResponse> {
    if (!this.active()) throw new HomeworkFailure('cancel');
    if (!this.origin.startsWith('https://') || !url.startsWith(this.origin + '/') ||
      /[\\\x00-\x20]/.test(url) || (body !== undefined && url !== 'https://geniusta.hitsz.edu.cn:10086/api/v1/auth/login')) {
      throw new HomeworkFailure('access');
    }
    const remaining = Math.min(20000, this.deadline - Date.now());
    if (remaining <= 0) throw new HomeworkFailure('network');
    const fields: Record<string, string> = {};
    headers.forEach((value: string, key: string): void => {
      if (!/^[a-z0-9-]+$/i.test(key) || /^host$/i.test(key) || /[\r\n]/.test(value)) throw new HomeworkFailure('format');
      fields[key] = value;
    });
    fields['Cache-Control'] = 'no-cache, no-store';
    let session: rcp.Session | undefined;
    try {
      session = rcp.createSession({
        requestConfiguration: { transfer: { autoRedirect: false,
          timeout: { connectMs: Math.min(remaining, 9000), transferMs: remaining } } }
      });
      const raw = await session.fetch(new rcp.Request(url, body === undefined ? 'GET' : 'POST', fields, body));
      if (!this.active()) throw new HomeworkFailure('cancel');
      const response = new HomeworkResponse();
      response.status = raw.statusCode;
      response.body = raw.toString() ?? '';
      if (response.body.length > 8 * 1024 * 1024) throw new HomeworkFailure('format');
      response.cookies = HomeworkTransport.headers(raw.headers, 'set-cookie');
      response.location = HomeworkTransport.headers(raw.headers, 'location')[0] ?? '';
      return response;
    } catch (error) {
      if (error instanceof HomeworkFailure) throw error;
      throw new HomeworkFailure('network');
    } finally {
      session?.close();
    }
  }
}

import { http } from '@kit.NetworkKit';
import { MailboxLetter, MailboxOptions, SZ_FORM, SZ_SITE, mailboxChoices, validMailboxPhone } from './MailboxLetter';

const API: string = SZ_SITE + '/_web/_customize/hitsz/leadermail/';
const SESSION_ERROR: string = '短信会话已失效，请重新获取验证码';
const UNKNOWN: string = '未收到学校的提交确认，请先核实结果，避免重复提交';

interface SmsResponse {
  isSuccess?: boolean;
  errorMsg?: string;
}

function success(text: string): boolean {
  return /^(success|"success")$/i.test(text.trim());
}

function feedback(text: string, fallback: string): string {
  const message = text.trim().replace(/^"|"$/g, '');
  return message.length > 0 && message.length < 120 && !/[<>{}\r\n]/.test(message) ? message : fallback;
}

/** A page-local session, isolated from academic logins. Only the two explicitly requested operations use POST. */
export class MailboxClient {
  private demo: boolean;
  private busy: boolean = false;
  private session: string = '';
  private smsPhone: string = '';
  private cooldownUntil: number = 0;
  private closed: boolean = false;
  private options: MailboxOptions = new MailboxOptions();

  constructor(demo: boolean) {
    this.demo = demo;
  }

  close(): void {
    this.closed = true;
    this.session = '';
    this.smsPhone = '';
  }

  remaining(): number {
    return Math.max(0, Math.ceil((this.cooldownUntil - Date.now()) / 1000));
  }

  private async request(path: string, body?: string, json: boolean = false): Promise<string> {
    if (this.closed || this.demo) throw new Error('当前无法请求信箱');
    const headers: Record<string, string> = {
      'Accept': '*/*', 'Origin': SZ_SITE, 'Referer': SZ_FORM, 'X-Requested-With': 'XMLHttpRequest'
    };
    if (this.session) headers['Cookie'] = 'JSESSIONID=' + this.session;
    const config: http.HttpRequestOptions = {
      method: body === undefined ? http.RequestMethod.GET : http.RequestMethod.POST,
      header: headers, usingCache: false, maxRedirects: 0, connectTimeout: 7000, readTimeout: 12000,
      expectDataType: http.HttpDataType.STRING
    };
    if (body !== undefined) {
      headers['Content-Type'] = (json ? 'application/json' : 'application/x-www-form-urlencoded') + '; charset=UTF-8';
      if (body) config.extraData = body;
    }
    const client = http.createHttp();
    try {
      const response = await client.request(API + path, config);
      if (this.closed || response.responseCode !== 200 || typeof response.result !== 'string') {
        throw new Error('信箱服务暂不可用');
      }
      const fields = response.header as Record<string, Object>;
      const cookies = [response.cookies ?? '', String(fields['set-cookie'] ?? fields['Set-Cookie'] ?? '')].join('\n');
      const match = /(?:^|[\s;,])JSESSIONID=([^\s;,]*)/i.exec(cookies);
      if (match) this.session = match[1];
      return response.result.trim();
    } catch (_) {
      // Transport errors can contain the SMS URL and phone number. Use only the caller's stage-specific message.
      throw new Error('信箱服务暂不可用');
    } finally {
      client.destroy();
    }
  }

  async loadOptions(): Promise<MailboxOptions> {
    if (this.closed || this.demo || this.busy || this.smsPhone) return this.options;
    this.busy = true;
    try {
      // Establish the session sequentially. Parallel cold requests can issue competing JSESSIONIDs.
      const topics = mailboxChoices(await this.request('form/api/newTypes.rst'));
      if (topics.length) this.options.topics = topics;
      const senders = mailboxChoices(await this.request('form/api/fromTypes.rst'));
      if (senders.length) this.options.senders = senders;
    } catch (_) {
      // The last known form choices also allow offline drafts.
    } finally {
      this.busy = false;
    }
    return this.options;
  }

  async sendCode(value: string): Promise<string> {
    if (this.closed || this.demo) return '当前无法发送短信';
    if (this.busy) return '请稍候';
    if (this.remaining()) return '请稍后再获取验证码';
    const phone = value.trim();
    if (!validMailboxPhone(phone)) return '请填写 11 位手机号码';
    this.busy = true;
    this.smsPhone = '';
    try {
      const response = JSON.parse(await this.request('sms/api/sendSms.rst?phone=' + phone, '')) as SmsResponse;
      if (response.isSuccess !== true) return feedback(response.errorMsg ?? '', '验证码发送失败');
      this.cooldownUntil = Date.now() + 120000;
      if (!this.session) return '未建立短信会话，请改用网页版';
      this.smsPhone = phone;
      return '';
    } catch (_) {
      return '未收到短信发送结果，请稍后再试';
    } finally {
      this.busy = false;
    }
  }

  async submit(source: MailboxLetter, smsCode: string, confirm: () => Promise<boolean>): Promise<string> {
    if (this.closed || this.demo) return '当前无法发送信件';
    if (this.busy) return '请稍候';
    const letter = MailboxLetter.copy(source);
    const issue = letter.issue(this.options);
    if (issue) return issue;
    if (!this.session || this.smsPhone !== letter.phone.trim()) return '请为当前手机号获取验证码';
    if (!smsCode.trim()) return '请填写短信验证码';
    this.busy = true;
    let committing = false;
    try {
      if (!await confirm() || this.closed) return '已取消';
      const body = 'inputCode=' + encodeURIComponent(smsCode.trim()) + '&phone=' + this.smsPhone;
      const check = await this.request('sms/api/checkSms.rst', body);
      if (!success(check)) return feedback(check, '验证码校验失败');
      if (!this.session || this.closed) return SESSION_ERROR;
      // A timeout after dispatch may still mean delivery. Never retry or reuse this validation.
      this.smsPhone = '';
      committing = true;
      const result = await this.request('form/api/commit.rst', letter.payload(), true);
      return success(result) ? '' : feedback(result, UNKNOWN);
    } catch (_) {
      return committing ? UNKNOWN : '未能完成短信验证，请检查网络后再试';
    } finally {
      this.busy = false;
    }
  }
}

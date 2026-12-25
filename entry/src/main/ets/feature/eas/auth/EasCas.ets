import { url } from '@kit.ArkTS';
import { webview } from '@kit.ArkWeb';
import { EasCampus, EasSession } from '../EasSession';
import { EasSessionStore } from '../EasSessionStore';
import { EasCredentialStore } from './EasCredentialStore';
import { generateTotp } from './EasTotp';

const HIT_IDS: string = 'https://ids.hit.edu.cn';
const SZ_IDS: string = 'https://ids-hit-edu-cn-s.hitsz.edu.cn';

/** 教务直连公布的 CAS 服务名为 http，Web 导航会在发出请求前升级为 HTTPS。 */
function teachingService(address: string): boolean {
  return /^https?:\/\/jw\.hitsz\.edu\.cn\/casLogin$/.test(address) ||
    address === 'https://jw-hitsz-edu-cn.hitsz.edu.cn/casLogin';
}

/** 只有深圳教务的统一认证页可开始新流程。无 service 的二次验证须由同源登录步骤延续。 */
export function trustedEasCas(campus: EasCampus, address: string, previousOrigin: string = ''): boolean {
  try {
    if (campus !== EasCampus.SHENZHEN || /[\\\s]/.test(address)) return false;
    const page = url.URL.parseURL(address);
    if (page.username || page.password || (page.origin !== HIT_IDS && page.origin !== SZ_IDS)) return false;
    const mfa = /^\/authserver\/reAuthCheck\/[A-Za-z0-9._/-]*$/.test(page.pathname);
    if (page.pathname !== '/authserver/login' && !mfa) return false;
    const services: string[] = page.searchParams.getAll('service');
    if (services.length === 0) {
      return previousOrigin === page.origin && (mfa || page.searchParams.get('isMultifactor') === 'true');
    }
    return services.length === 1 && teachingService(services[0]);
  } catch (_) {
    return false;
  }
}

// 先无凭据识别 DOM。提交脚本在同一个 JS 任务内重新检查地址、表单、校验提示与提交目标。
// 只把当前步骤需要的值交给学校页面，永远不把 TOTP 种子放到网页里。
function casScript(address: string, step: string = '', account: string = '', value: string = '',
  allowTrust: boolean = false): string {
  return `(function() {
    'use strict';
    if (window !== window.top || location.href !== ${JSON.stringify(address)}) return 'stop';
    const step = ${JSON.stringify(step)};
    const allowTrust = ${allowTrust ? 'true' : 'false'};
    const visible = e => !!e && e.getClientRects().length && getComputedStyle(e).visibility === 'visible';
    const enabled = e => visible(e) && !e.disabled && !e.readOnly && e.getAttribute('aria-disabled') !== 'true';
    const find = (selector, root = document) => Array.from(root.querySelectorAll(selector)).find(visible);
    const blocked = () => !!find('#captchaDiv,#sliderCaptchaDiv > *,input[name="captcha"],' +
      'dialog[open],[role="dialog"],[role="alertdialog"],[aria-modal="true"]') ||
      !!find('#showErrorTip,.auth-error,.error-tip,[role="alert"]')?.textContent.trim() ||
      /信任(?:此|本|当前|该|这台)设备|设为可信设备|设备确认|短信验证码已发送|trust this device/i.test(document.body.innerText);
    const safe = (form, button) => {
      if (location.href !== ${JSON.stringify(address)} || !enabled(button) || (button.form && button.form !== form)) return false;
      if (form && (form.method.toLowerCase() !== 'post' || (form.target && form.target !== '_self'))) return false;
      const method = button.getAttribute('formmethod');
      const target = button.getAttribute('formtarget') || button.getAttribute('target');
      if ((method && method.toLowerCase() !== 'post') || (target && target !== '_self')) return false;
      const urls = [form?.action, button.getAttribute('formaction'), button.getAttribute('href')];
      return urls.every(target => {
        if (!target || target === '#' || /^javascript:void\\(0\\);?$/i.test(target)) return true;
        const action = new URL(target, document.baseURI || location.href);
        const services = action.searchParams.getAll('service');
        return action.origin === location.origin && !action.username && !action.password &&
          (!services.length || (services.length === 1 && services[0] === new URL(location.href).searchParams.get('service'))) &&
          (action.pathname === '/authserver/login' || action.pathname.startsWith('/authserver/reAuthCheck/'));
      });
    };
    const write = (input, text) => {
      input.value = text;
      for (const event of ['input','change']) input.dispatchEvent(new Event(event, { bubbles: true }));
    };
    if (!document.body) return 'wait';
    // 设备确认仅允许出现在本次动态令牌提交之后。不能用通用的“确定”代替信任操作。
    const devicePrompt = /信任(?:本|此|该|当前|这台)设备|设为可信设备|记住(?:本|此|该|当前|这台)?设备|trustthisdevice|rememberthisdevice/i;
    const normalize = text => (text || '').replace(/\\s/g, '').replace(/[?？。！!]+$/, '');
    const dialogs = Array.from(document.querySelectorAll(
      'dialog[open],[role="dialog"],[role="alertdialog"],[aria-modal="true"],.layui-layer-dialog,.layui-layer-page,.modal,.el-message-box,.trust-device-content'
    )).filter(e => visible(e) && devicePrompt.test(normalize(e.innerText || e.textContent)));
    if (dialogs.length) {
      if (!allowTrust || !location.pathname.startsWith('/authserver/reAuthCheck/') || (step && step !== 'trust') ||
        find('input[name="smsCode"],input[name="mobileCode"],input[name="captcha"],#sliderCaptchaDiv > *') ||
        find('#showErrorTip,.auth-error,.error-tip,[role="alert"]')?.textContent.trim()) return 'stop';
      const trustLabel = /^(信任|信任设备|信任(?:此|本|当前|该|这台)设备|设为可信设备|记住(?:此|本|当前|该|这台)?设备|trustthisdevice|rememberthisdevice)$/i;
      const controls = new Set(dialogs.flatMap(dialog => Array.from(dialog.querySelectorAll(
        'button,a,input[type="button"],input[type="submit"],[role="button"]'))));
      const choices = Array.from(controls).filter(e => enabled(e) && trustLabel.test(normalize(e.innerText || e.value || e.textContent)));
      if (!choices.length && !step) return 'wait';
      if (choices.length !== 1) return 'stop';
      const choice = choices[0];
      if (!safe(choice.form, choice)) return 'stop';
      if (!step) return 'trust';
      choice.click();
      return 'sent';
    }
    if (!step && allowTrust && devicePrompt.test(normalize(document.body.innerText))) return 'wait';
    if (blocked()) return 'stop';
    const code = find('input#otpCode,input[name="otpCode"]');
    // 校方可将唯一的令牌选项折叠在“更多”菜单里，不向通用 dynamicCode 输入框写入数据。
    const tabs = Array.from(document.querySelectorAll(
      '.changeReAuthTypes[id="10"],.reauth-tab-item[data-type="10"],.reauth-tab-more-item[id="10"]'));
    const tab = tabs.find(visible) || (tabs.length === 1 ? tabs[0] : null);
    const dynamic = find('input[name="dynamicCode"]');
    if (find('input[name="smsCode"],input[name="mobileCode"]') || (dynamic && (code || dynamic.value))) return 'stop';
    const mfa = location.pathname.startsWith('/authserver/reAuthCheck/') ||
      new URL(location.href).searchParams.get('isMultifactor') === 'true' || code || tab;
    if (dynamic && !mfa) return 'stop';
    if (mfa) {
      if (!code) {
        if (!tab) return 'wait';
        if (tab.hasAttribute('disabled') || tab.getAttribute('aria-disabled') === 'true') return 'stop';
        if (!tab.matches('li,div,span,a,button[type="button"]') || tab.form ||
          tab.hasAttribute('target') || tab.hasAttribute('formaction') ||
          !['','#','javascript:;','javascript:void(0)','javascript:void(0);'].includes(tab.getAttribute('href') || '')) return 'stop';
        if (!step) return 'select';
        if (step !== 'select') return 'stop';
        tab.click();
        return 'sent';
      }
      if (!enabled(code) || code.value) return 'wait';
      const buttons = Array.from((code.form || document).querySelectorAll(
        'button,a,input[type="submit"],input[type="button"],[role="button"]')).filter(b =>
        enabled(b) && /^(验证|登录|确认|确定|提交|下一步|verify|submit|next|signin|login)$/i.test(
          (b.innerText || b.value || '').replace(/\\s/g, '')));
      if (buttons.length !== 1 || !safe(code.form, buttons[0])) return 'stop';
      if (!step) return 'otp';
      if (step !== 'otp') return 'stop';
      const otp = ${JSON.stringify(step === 'otp' ? value : '')};
      write(code, otp);
      if (!enabled(code) || code.value !== otp || blocked() || !safe(code.form, buttons[0])) return 'stop';
      buttons[0].click();
      return 'sent';
    }
    // 移动版短信和密码页使用相同的表单 ID，必须确认可见的密码框，禁止切换短信页。
    const forms = Array.from(document.querySelectorAll('form#pwdFromId,form#loginFromId')).filter(f =>
      visible(f) && find('input[type="password"][name="passwordText"],input[type="password"][name="userPassword"]', f));
    if (forms.length !== 1) return 'wait';
    const form = forms[0];
    const user = find('input[name="username"]', form);
    const pass = find('input[type="password"][name="passwordText"],input[type="password"][name="userPassword"]', form);
    const button = find('#login_submit', form);
    if (!enabled(user) || !enabled(pass) || !enabled(button)) return 'wait';
    if (user.form !== form || pass.form !== form) return 'stop';
    if (!safe(form, button)) return 'stop';
    if (!step) return 'password';
    if (step !== 'password') return 'stop';
    const id = ${JSON.stringify(account)};
    const password = ${JSON.stringify(step === 'password' ? value : '')};
    if ((user.value && user.value !== id) || pass.value) return 'stop';
    write(user, id);
    if (!enabled(pass) || pass.form !== form || user.value !== id || blocked() || !safe(form, button)) return 'stop';
    write(pass, password);
    if (user.value !== id || pass.form !== form || pass.value !== password || blocked() || !safe(form, button)) return 'stop';
    button.click();
    return 'sent';
  })()`;
}

function resultOf(raw: string): string {
  return raw.replace(/^"|"$/g, '');
}

/** 一次教务恢复只允许一次密码、一次切换动态码和一次动态码提交。 */
export class EasCas {
  private readonly expected: EasSession;
  private readonly active: () => boolean;
  private readonly attempted: Set<string> = new Set<string>();
  private unchanged: number = 0;
  private origin: string = '';

  constructor(expected: EasSession, active: () => boolean) {
    this.expected = expected;
    this.active = active;
  }

  submitted(): boolean {
    return this.attempted.has('password') || this.attempted.has('otp');
  }

  private async current(): Promise<boolean> {
    if (!this.active() || this.expected.demoMode || !this.expected.credentialRevision) return false;
    const saved = await EasSessionStore.getInstance().load(this.expected.campus);
    return this.active() && !!saved && !saved.demoMode &&
      saved.sessionGeneration === this.expected.sessionGeneration &&
      saved.credentialRevision === this.expected.credentialRevision &&
      saved.trustDevice === this.expected.trustDevice &&
      saved.stuId === this.expected.stuId && saved.getStudentType() === this.expected.getStudentType();
  }

  /** false 立即交给用户。true 只等待下一次导航或单页表单渲染。 */
  async advance(web: webview.WebviewController, address: string, live: () => boolean): Promise<boolean> {
    const ready = (): boolean => this.active() && live() && web.getUrl() === address;
    try {
      if (!trustedEasCas(this.expected.campus, address, this.origin) || !ready()) return false;
      const page = url.URL.parseURL(address);
      if (this.origin && this.origin !== page.origin) return false;
      this.origin = page.origin;
      const step = resultOf(await web.runJavaScript(casScript(address, '', '', '', this.expected.trustDevice)));
      if (!ready()) return false;
      if (step === 'wait' || this.attempted.has(step)) return ++this.unchanged < 20;
      if (step === 'trust') {
        if (!this.expected.trustDevice || !this.attempted.has('otp') || !await this.current() || !ready() ||
          this.attempted.has(step)) return false;
        this.attempted.add(step);
        this.unchanged = 0;
        return resultOf(await web.runJavaScript(casScript(address, step, '', '', true))) === 'sent';
      }
      if (!['password', 'select', 'otp'].includes(step) || this.attempted.has('otp') ||
        (step === 'password' && this.attempted.has('select')) || !await this.current()) return false;
      if (step === 'password' && !page.searchParams.has('service')) return false;
      const id = this.expected.stuId;
      if (!ready()) return false;
      const data = await EasCredentialStore.load(this.expected.campus, id);
      if (!data || !ready() || (step !== 'password' && !data.totpSecret)) return false;
      const now = Date.now();
      if (step === 'otp' && now % 30000 >= 27000) return true;
      const value: string = step === 'otp' ? await generateTotp(data.totpSecret, now) :
        (step === 'password' ? data.password : '');
      if (!await this.current() || !ready() || this.attempted.has(step)) return false;
      if (step === 'otp' && Math.floor(Date.now() / 30000) !== Math.floor(now / 30000)) return true;
      this.unchanged = 0;
      this.attempted.add(step);
      const script = casScript(address, step, step === 'password' ? data.studentId : '', value,
        this.expected.trustDevice);
      return resultOf(await web.runJavaScript(script)) === 'sent';
    } catch (_) {
      return false;
    }
  }
}

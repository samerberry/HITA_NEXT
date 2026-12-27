import { webview } from '@kit.ArkWeb';
import { WeihaiPhysicsReader } from './WeihaiPhysicsReader';
import { WeihaiPhysicsParser, WeihaiPhysicsResult } from './WeihaiPhysicsParser';

const NETWORK_ERROR: string = '无法连接开放式实验平台，请检查校园网连接';
const READ_ERROR: string = '未读到完整的实验安排，请刷新重试';

/** 只在用户打开导入页时读取排课。统一认证在可见的系统网页中完成。 */
export class WeihaiPhysicsPortal {
  private web: webview.WebviewController;
  private showLogin: (visible: boolean) => void;
  private complete: (result: WeihaiPhysicsResult, error: string) => void;
  private timer: number = -1;
  private deadline: number = -1;
  private page: number = 0;
  private loginTried: boolean = false;
  private redirects: number = 0;
  private stopped: boolean = false;
  private name: string;
  private code: string;
  private choices: string[] = [];
  private showDirectory: (names: string[]) => void;

  constructor(web: webview.WebviewController, login: boolean, showLogin: (visible: boolean) => void,
    complete: (result: WeihaiPhysicsResult, error: string) => void,
    name: string = '大学物理实验教学中心', showDirectory: (names: string[]) => void = () => {}) {
    this.web = web;
    this.name = name;
    this.code = name === '大学物理实验教学中心' ? 'dxwl' : '';
    this.showDirectory = showDirectory;
    this.loginTried = login;
    this.showLogin = showLogin;
    this.complete = complete;
    this.waitForPage();
  }

  static isCas(url: string): boolean {
    return /^https:\/\/ids\.hit\.edu\.cn(?:\/|$)/i.test(url);
  }

  static allowed(url: string): boolean {
    return WeihaiPhysicsPortal.isCas(url) || /^https?:\/\/openlab\.hitwh\.edu\.cn(?:\/|$)/i.test(url);
  }

  private reset(): void {
    this.page++;
    clearTimeout(this.timer);
    clearTimeout(this.deadline);
  }

  stop(): void {
    this.stopped = true;
    this.reset();
  }

  private finish(error: string, result: WeihaiPhysicsResult = new WeihaiPhysicsResult()): void {
    if (this.stopped) return;
    this.stop();
    this.complete(result, error);
  }

  private waitForPage(): void {
    this.reset();
    const page = this.page;
    this.deadline = setTimeout(() => {
      if (page === this.page) this.finish(NETWORK_ERROR);
    }, 20000);
  }

  begin(url: string): void {
    if (this.stopped) return;
    if (this.choices.length) {
      this.choices = [];
      this.showDirectory([]);
    }
    this.waitForPage();
    this.showLogin(WeihaiPhysicsPortal.isCas(url));
  }

  private open(url: string): void {
    if (++this.redirects > 4) {
      this.finish('实验平台登录未完成，请重新登录');
      return;
    }
    this.waitForPage();
    const page = this.page;
    this.timer = setTimeout(() => {
      if (page !== this.page || this.stopped) return;
      try {
        this.web.loadUrl(url);
        // 同一文档内从 #/home 跳到 #/lesson 不一定触发 onPageEnd。
        if (page === this.page && url === WeihaiPhysicsReader.BOOKING) {
          this.timer = setTimeout(() => {
            if (page !== this.page || this.stopped) return;
            try {
              const current = this.web.getUrl();
              if (WeihaiPhysicsReader.isLesson(current)) this.end(current);
            } catch (_) {}
          }, 350);
        }
      } catch (_) {
        this.finish(NETWORK_ERROR);
      }
    }, 0);
  }

  choose(name: string): boolean {
    if (this.stopped || this.name || !this.choices.includes(name)) return false;
    this.choices = [];
    this.name = name;
    this.showDirectory([]);
    this.waitForPage();
    void this.followMenu(this.page, Date.now() + 8000);
    return true;
  }

  // 先经校方目录进入选中的中心，再由「查看课表」触发课表请求。
  // 每页只点击一次，等待站内路由切换；整页跳转由 begin() 取消旧轮询。
  private async followMenu(page: number, until: number, clicked: boolean = false): Promise<void> {
    if (this.stopped || page !== this.page) return;
    try {
      const url = this.web.getUrl();
      if (WeihaiPhysicsReader.isLogin(url) || WeihaiPhysicsReader.isLesson(url, this.code)) {
        this.end(url);
        return;
      }
      const directory = WeihaiPhysicsReader.isDirectory(url);
      if (!directory && !WeihaiPhysicsReader.isBooking(url, this.code)) return;
      if (Date.now() >= until) {
        this.finish(directory ? '未能进入实验中心，请确认平台访问权限' : READ_ERROR);
        return;
      }
      let entered = clicked;
      if (directory && !this.name) {
        const raw = await this.web.runJavaScript(WeihaiPhysicsReader.directory());
        if (this.stopped || page !== this.page || !WeihaiPhysicsReader.isDirectory(this.web.getUrl())) return;
        const names = WeihaiPhysicsReader.platforms(raw);
        if (names.length) {
          this.reset();
          this.choices = names;
          this.showDirectory(names);
          return;
        }
      } else if (!entered) {
        const state = await this.web.runJavaScript(directory ? WeihaiPhysicsReader.enterCenter(this.name) :
          WeihaiPhysicsReader.enterLessons(this.code));
        if (this.stopped || page !== this.page) return;
        entered = state === 'entered' || state === '"entered"';
      }
      this.timer = setTimeout(() => { void this.followMenu(page, until, entered); }, 250);
    } catch (_) {
      if (page === this.page) this.finish(READ_ERROR);
    }
  }

  private login(): void {
    if (this.loginTried) {
      this.finish('请重新登录开放式实验平台');
      return;
    }
    this.loginTried = true;
    this.open(WeihaiPhysicsReader.LOGIN);
  }

  end(url: string): void {
    if (this.stopped) return;
    let live: string = '';
    try { live = this.web.getUrl(); } catch (_) { return; }
    if (!live || live.split('#')[0] !== url.split('#')[0]) return;
    this.reset();
    if (WeihaiPhysicsPortal.isCas(live)) {
      // 不为用户手动输入密码或完成二次认证设置倒计时。
      this.showLogin(true);
      return;
    }
    this.showLogin(false);
    const code = WeihaiPhysicsReader.centerCode(live);
    if (code) {
      // 同一平台选择期间，禁止把其他中心的响应当成本次选择的实验。
      if (!this.name || (this.code && this.code !== code) ||
        (code === 'dxwl') !== (this.name.replace(/教学中心$/, '') === '大学物理实验')) {
        this.finish('实验平台已变化，请重新选择');
        return;
      }
      this.code = code;
    }
    if (WeihaiPhysicsReader.isLogin(live)) {
      this.login();
    } else if (this.loginTried && (WeihaiPhysicsReader.isDirectory(live) ||
      (code && !WeihaiPhysicsReader.isLesson(live, code)))) {
      this.waitForPage();
      void this.followMenu(this.page, Date.now() + 8000);
    } else if (WeihaiPhysicsReader.isLanding(live) ||
      (WeihaiPhysicsReader.isBooking(live) && !WeihaiPhysicsReader.isLesson(live))) {
      this.open(this.code === 'dxwl' ? WeihaiPhysicsReader.BOOKING : 'http://openlab.hitwh.edu.cn/');
    } else if (WeihaiPhysicsReader.isLesson(live, this.code)) {
      const page = this.page;
      this.deadline = setTimeout(() => {
        if (page === this.page) this.finish(READ_ERROR);
      }, 11000);
      void this.read(page, Date.now() + 8000);
    } else {
      this.finish('实验平台未返回课表，请重新登录');
    }
  }

  failed(status: number = 0, address: string = ''): void {
    if (this.stopped) return;
    if (address) {
      try {
        const current = this.web.getUrl();
        if (current && current.split('#')[0] !== address.split('#')[0]) return;
      } catch (_) {}
    }
    if (status === 401 || status === 403) this.login();
    else this.finish(NETWORK_ERROR);
  }

  private async read(page: number, until: number): Promise<void> {
    if (this.stopped || page !== this.page) return;
    const finalRead = Date.now() >= until;
    try {
      const url = this.web.getUrl();
      if (WeihaiPhysicsReader.isLogin(url)) {
        this.login();
        return;
      }
      if (!WeihaiPhysicsReader.isLesson(url, this.code)) return;
      const raw = await this.web.runJavaScript(WeihaiPhysicsReader.script(finalRead ? 'final' : 'read', this.code));
      if (this.stopped || page !== this.page) return;
      // 平台会在脚本执行期间切到 #/login，单页跳转不一定回调 onPageEnd。
      const live = this.web.getUrl();
      if (WeihaiPhysicsReader.isLogin(live)) {
        this.login();
        return;
      }
      if (live !== url) return;
      const result = WeihaiPhysicsParser.parse(raw, this.code === 'dxwl');
      if (result.status === 'auth') {
        this.login();
      } else if (result.status === 'ok' || result.status === 'ok_page') {
        this.finish(result.lessons.length ? '' : '本学期暂无已选实验', result);
      } else if (result.status === 'network') {
        this.finish(NETWORK_ERROR);
      } else if (result.status.startsWith('server_')) {
        this.finish('实验平台返回错误，请稍后重试');
      } else if (finalRead) {
        this.finish(READ_ERROR);
      } else {
        this.timer = setTimeout(() => { void this.read(page, until); }, 300);
      }
    } catch (_) {
      if (page === this.page) this.finish(READ_ERROR);
    }
  }
}

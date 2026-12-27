const OPENLAB: RegExp = /^https?:\/\/openlab\.hitwh\.edu\.cn(?=\/|[?#]|$)/i;

/** 只观察用户所选教学中心的课表。目录和实验安排均由校方网页加载。 */
export class WeihaiPhysicsReader {
  static readonly BOOKING: string = 'http://openlab.hitwh.edu.cn/dxwl/booking/#/lesson';
  static readonly LOGIN: string = 'https://ids.hit.edu.cn/authserver/login?service=http%3A%2F%2Fopenlab.hitwh.edu.cn%2FlmsAuthApi%2Fauth%2Fcas%2FloginSuccess';

  private static path(url: string): string | undefined {
    if (!OPENLAB.test(url) || /[\\\s]/.test(url)) return undefined;
    return url.replace(OPENLAB, '').split(/[?#]/, 1)[0].replace(/\/$/, '');
  }

  static centerCode(url: string): string {
    return /^\/([a-z][a-z0-9_]{1,19})\/booking$/.exec(WeihaiPhysicsReader.path(url) ?? '')?.[1] ?? '';
  }

  static isBooking(url: string, code: string = 'dxwl'): boolean {
    return code.length > 0 && WeihaiPhysicsReader.centerCode(url) === code;
  }

  static isLesson(url: string, code: string = 'dxwl'): boolean {
    const hash: number = url.indexOf('#');
    return hash >= 0 && WeihaiPhysicsReader.isBooking(url, code) && url.slice(hash).split('?', 1)[0] === '#/lesson';
  }

  static isLogin(url: string): boolean {
    const path = WeihaiPhysicsReader.path(url);
    if (path === undefined) return false;
    const hash = url.indexOf('#');
    return path === '/login' || /^\/[a-z][a-z0-9_]{1,19}\/login$/.test(path) ||
      (hash >= 0 && url.slice(hash).startsWith('#/login'));
  }

  static isLanding(url: string): boolean {
    const path = WeihaiPhysicsReader.path(url);
    return path === '' || path === '/index' || path === '/dxwl' || path === '/lmsAuthApi/auth/cas/loginSuccess';
  }

  static isDirectory(url: string): boolean {
    const path = WeihaiPhysicsReader.path(url);
    return path === '' || path === '/index';
  }

  static platforms(raw: string): string[] {
    try {
      let list = raw.trim();
      if (list.startsWith('"')) list = (JSON.parse(list) as string).trim();
      const names = JSON.parse(list) as string[];
      if (!Array.isArray(names) || names.length > 32) return [];
      const valid: string[] = [];
      for (const name of names) {
        if (typeof name === 'string' && /^[\u4e00-\u9fffA-Za-z0-9（）()·\-]{2,32}$/.test(name) &&
          !valid.includes(name)) valid.push(name);
      }
      return valid;
    } catch (_) {
      return [];
    }
  }

  // 只读可见的入口名称，不保存网页地址或认证参数。点击后由校方自己完成会话交接。
  static directory(): string {
    return WeihaiPhysicsReader.navigate('', '');
  }

  static enterCenter(name: string): string {
    return WeihaiPhysicsReader.navigate(name, '');
  }

  static enterLessons(code: string = 'dxwl'): string {
    if (!/^[a-z][a-z0-9_]{1,19}$/.test(code)) return "'skip'";
    return WeihaiPhysicsReader.navigate('查看课表', code);
  }

  private static navigate(label: string, code: string): string {
    return `(() => {
      if (window !== window.top || !/${OPENLAB.source}/i.test(location.href)) return 'skip';
      const code = ${JSON.stringify(code)}, label = ${JSON.stringify(label)};
      const path = location.pathname.replace(/\\/$/, '');
      if (!code ? path !== '' && path !== '/index' : path !== '/' + code + '/booking') return 'skip';
      if (location.hash.startsWith('#/login') || location.hash.split('?')[0] === '#/lesson') return 'skip';
      const nodes = document.querySelectorAll('a,button,li,div,span,p,h1,h2,h3,h4');
      const names = new Set();
      for (let i = Math.min(nodes.length, 2500) - 1; i >= 0; --i) {
        const el = nodes[i];
        const text = (el.textContent || '').replace(/\\s/g,'');
        if (text.length < 2 || text.length > 36 || !el.getClientRects().length) continue;
        if (!label) {
          const entry = /^(.{2,32})点击进入$/.exec(text);
          if (entry && !entry[1].includes('点击进入')) names.add(entry[1]);
          continue;
        }
        if (text !== label && (code || text !== label + '点击进入')) continue;
        el.click();
        return 'entered';
      }
      return label ? 'pending' : JSON.stringify(Array.from(names).reverse());
    })()`;
  }

  static script(operation: string, code: string = 'dxwl'): string {
    if (operation !== 'install' && operation !== 'read' && operation !== 'final') return "'pending'";
    // 同一文档可在加载开始和结束时重复安装。轮询只调用闭包，不重复包裹页面方法。
    return `(function(op) {
      const match = /^\\/([a-z][a-z0-9_]{1,19})\\/booking\\/?$/.exec(location.pathname);
      const expected = ${JSON.stringify(code)};
      if (!match || (match[1] !== expected && !(op === 'install' && !expected))) return 'pending';
      const center = match[1];
      const booking = () => window === window.top && /${OPENLAB.source}/i.test(location.href) &&
        location.pathname.replace(/\\/$/, '') === '/' + center + '/booking';
      if (!booking()) return 'pending';
      const lesson = () => booking() && location.hash.split('?')[0] === '#/lesson';
      const key = Symbol.for('hita.weihai.openlab.' + center);
      if (window[key]) return window[key](op);

      const api = '/' + center + '/StuApi/view/lesson/ckkb';
      function timetable(address) {
        try {
          const raw = String(address);
          if (/[\\\\\\s]/.test(raw)) return false;
          const authority = /^(?:https?:)?\\/\\/([^/?#]*)/i.exec(raw);
          if (authority && authority[1].toLowerCase() !== location.host) return false;
          const url = new URL(raw, document.baseURI);
          return url.href.startsWith(location.origin + '/') && url.pathname === api;
        } catch (_) { return false; }
      }

      const fields = ['scheduleId','subjectName','classDate','startTime','endTime','labName','labAddress','tableNo','eduWeek'];
      const invalid = {status: 'invalid'};
      const limit = 1000000;
      function parse(body) {
        if (typeof body === 'string') {
          if (body.length > limit) return invalid;
          try { body = JSON.parse(body); } catch (_) { return invalid; }
        }
        if (!body || !['number','string'].includes(typeof body.code)) return invalid;
        const code = String(body.code);
        if (code === '1003') return {status: 'auth'};
        if (code !== '0') return /^-?\\d{1,9}$/.test(code) ? {status: 'server_' + code} : invalid;
        if (!Array.isArray(body.result) || body.result.length > 300) return invalid;
        const rows = [];
        for (const item of body.result) {
          if (!item || typeof item !== 'object' || Array.isArray(item)) return invalid;
          const row = {};
          for (const name of fields) {
            const value = item[name];
            if (typeof value === 'string') row[name] = value.slice(0, 240);
            if (Number.isFinite(value)) row[name] = value;
          }
          rows.push(row);
        }
        return {status: 'ok', rows};
      }

      // 先复核最终地址，跳转后的登录页面和其他接口均不读正文。
      const network = {status: 'network'};
      function failure(status, address, redirected) {
        if (status === 401 || status === 403 ||
          /^https?:\\/\\/openlab\\.hitwh\\.edu\\.cn\\/(?:[a-z][a-z0-9_]{1,19}\\/)?login\\/?(?:[?#]|$)/.test(address) ||
          /^https:\\/\\/ids\\.hit\\.edu\\.cn\\/authserver\\/login(?:[?#]|$)/.test(address)) return {status: 'auth'};
        if (redirected || !address || !timetable(address) || !(status >= 200 && status < 300)) return network;
        return null;
      }

      let version = 0, result = null, since = Date.now();
      function begin() {
        const current = ++version;
        result = null;
        since = Date.now();
        return value => {
          if (current !== version || !lesson()) return;
          result = value;
          since = Date.now();
        };
      }

      if (window.XMLHttpRequest) {
        const proto = XMLHttpRequest.prototype;
        const open = proto.open, send = proto.send;
        const watched = new WeakSet();
        proto.open = function(method, address) {
          const value = open.apply(this, arguments);
          watched.delete(this);
          if (lesson() && String(method).toUpperCase() === 'POST' && timetable(address)) watched.add(this);
          return value;
        };
        proto.send = function() {
          if (watched.has(this) && lesson()) {
            const finish = begin();
            this.addEventListener('loadend', () => {
              if (!lesson() || !watched.has(this)) return;
              const error = failure(this.status, this.responseURL, false);
              if (error) return finish(error);
              if (this.responseType === 'json') finish(parse(this.response));
              else if (!this.responseType || this.responseType === 'text') finish(parse(this.responseText));
              else finish(invalid);
            }, {once: true});
          }
          return send.apply(this, arguments);
        };
      }

      // 仅消费副本。超过上限就停止读取，避免先把过大的响应转成完整字符串。
      async function readFetch(copy) {
        if (!copy.body?.getReader || typeof TextDecoder === 'undefined') return parse(await copy.text());
        const reader = copy.body.getReader();
        const decoder = new TextDecoder();
        let text = '';
        while (true) {
          const {done, value} = await reader.read();
          if (done) return parse(text + decoder.decode());
          if (lesson() && value.byteLength <= 3 * limit) {
            text += decoder.decode(value, {stream: true});
            if (text.length <= limit) continue;
          }
          reader.cancel().catch(() => {});
          return invalid;
        }
      }

      const fetch = window.fetch;
      if (typeof fetch === 'function') {
        window.fetch = function(input, options) {
          const original = fetch.apply(this, arguments);
          if (!lesson() || String(options?.method || input?.method).toUpperCase() !== 'POST' ||
            !timetable(input?.url || input)) return original;
          const finish = begin();
          original.then(async response => {
            if (!lesson()) return;
            const error = failure(response.status, response.url, response.redirected);
            if (error) return finish(error);
            finish(await readFetch(response.clone()));
          }).catch(() => finish(network));
          return original;
        };
      }

      function cards() {
        const text = document.body?.innerText;
        if (!text || text.length > 250000) return null;
        if (/登录证书失效[，,。\\s]*请重新登录/.test(text)) return {status: 'auth'};
        const list = text.replace(/\\s+/g, ' ').split('实验名称', 302).slice(1);
        if (!list.length || list.length > 300) return null;
        const rows = [];
        for (const card of list) {
          const name = /^ ?[:：]? ?([^:： ].{0,239}?) ?上课时间 ?[:：]? ?/.exec(card);
          if (!name) return null;
          const time = /^(\\d{4}-\\d\\d-\\d\\d) ?((?:[01]\\d|2[0-3]):[0-5]\\d(?::[0-5]\\d)?)(?![:\\d])(?: ?第 ?(\\d{1,2}) ?周)?/.exec(card.slice(name[0].length));
          const lab = /实验室名称 ?[:：]? ?(.{0,240}?) ?实验室地址 ?[:：]? ?(.{0,240}?) ?座位号 ?[:：]? ?(\\d{0,240})/.exec(card);
          if (!time || !lab) return null;
          rows.push({subjectName: name[1].trim(), classDate: time[1], startTime: time[2],
            eduWeek: Number(time[3] || 0), labName: lab[1].trim(), labAddress: lab[2].trim(), tableNo: lab[3]});
        }
        return {status: 'ok_page', rows};
      }

      window[key] = action => {
        if (action === 'install' || !lesson()) return 'pending';
        if (result?.rows?.length) return JSON.stringify(result);
        const settled = action === 'final' || Date.now() - since >= 700;
        if (result?.status === 'auth') return settled ? JSON.stringify(result) : 'pending';
        const page = (result || settled) && cards();
        if (page) return JSON.stringify(page);
        return result && settled ? JSON.stringify(result) : 'pending';
      };
      return window[key](op);
    })(${JSON.stringify(operation)})`;
  }
}

import { webview } from '@kit.ArkWeb';
import { CardHallSession, loadShenzhenCardHallSession, saveShenzhenCardHallSession,
  validCardHallToken } from './CampusCard';

export const CARD_HALL_ORIGIN = 'https://yktdt.utsz.edu.cn';
export const CARD_HALL_URL = CARD_HALL_ORIGIN + '/plat/shouyeUser';
export const CARD_HALL_BRIDGE = 'hitaCardHallSession';

// The hall reads sessionStorage during startup and can sign in without a document navigation.
export const CARD_HALL_SCRIPT = `(() => {
  if (window !== window.top || location.origin !== ${JSON.stringify(CARD_HALL_ORIGIN)} ||
      !location.pathname.startsWith('/plat/')) return;
  const bridge = window[${JSON.stringify(CARD_HALL_BRIDGE)}];
  if (!bridge) return;
  try {
    const storage = sessionStorage;
    const set = Storage.prototype.setItem;
    const remove = Storage.prototype.removeItem;
    const clear = Storage.prototype.clear;
    const tokenKey = 'access_token';
    const schemeKey = 'token_type';
    const read = () => storage.getItem(tokenKey) || '';
    if (!read()) {
      const saved = bridge.take();
      if (saved && !read()) {
        const [token, scheme] = JSON.parse(saved);
        set.call(storage, tokenKey, token);
        if (scheme) set.call(storage, schemeKey, scheme);
      }
    }
    let pending = false;
    const changed = () => {
      if (pending) return;
      pending = true;
      queueMicrotask(() => {
        pending = false;
        try {
          const token = read();
          bridge.record(token, token ? storage.getItem(schemeKey) || '' : '');
        } catch (_) {}
      });
    };
    Storage.prototype.setItem = function (key, value) {
      set.call(this, key, value);
      if (this === storage && (key === tokenKey || key === schemeKey)) changed();
    };
    Storage.prototype.removeItem = function (key) {
      remove.call(this, key);
      if (this === storage && (key === tokenKey || key === schemeKey)) changed();
    };
    Storage.prototype.clear = function () {
      clear.call(this);
      if (this === storage) changed();
    };
    if (read()) changed();
  } catch (_) {}
})();`;

export class ShenzhenCardHallSession {
  private controller: webview.WebviewController;
  private student: string = '';
  private generation: number = 0;
  private active: boolean = true;
  private restore?: CardHallSession;
  private last?: CardHallSession;

  constructor(controller: webview.WebviewController) {
    this.controller = controller;
  }

  async prepare(student: string, generation: number): Promise<void> {
    this.student = student;
    this.generation = generation;
    if (!student || generation <= 0) return;
    const saved = await loadShenzhenCardHallSession(student, generation);
    if (!this.active) return;
    this.restore = saved;
    this.last = saved;
  }

  dispose(): void {
    this.active = false;
    this.restore = undefined;
    this.last = undefined;
  }

  private caller(): string {
    if (!this.active || !this.student || this.generation <= 0) return '';
    try {
      return this.controller.getLastJavascriptProxyCallingFrameUrl();
    } catch (_) {
      return '';
    }
  }

  take(): string {
    if (this.caller() !== CARD_HALL_URL || !this.restore) return '';
    const saved = this.restore;
    this.restore = undefined;
    return JSON.stringify([saved.token, saved.scheme]);
  }

  record(token: string, scheme: string): void {
    if (!this.caller().startsWith(CARD_HALL_ORIGIN + '/plat/')) return;
    if (token === '') {
      if (!this.last) return;
      this.restore = undefined;
      this.last = undefined;
      void saveShenzhenCardHallSession();
      return;
    }
    if (!validCardHallToken(token, scheme) || (this.last?.token === token && this.last?.scheme === scheme)) return;
    this.restore = undefined;
    const saved: CardHallSession = {
      student: this.student, generation: this.generation, token: token, scheme: scheme,
      savedAt: this.last?.token === token ? this.last.savedAt : Date.now()
    };
    this.last = saved;
    void saveShenzhenCardHallSession(saved);
  }

}

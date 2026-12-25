/**
 * EasSessionStore.ets — 使用 Preferences 持久化教务会话。
 *
 * Cookie 和 token 当前以 JSON 保存，尚未接入 HUKS 加密。
 */
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { EasAccess } from './auth/EasAccess';
import { sameShenzhenSession } from './ShenzhenCookies';
import { EasCampus, EasSession, ShenzhenCookieScope } from './EasSession';

const STORE_NAME: string = 'hitanext_store';
const SESSION_PREFIX: string = 'eas_session_';
const LAST_CAMPUS_KEY: string = 'eas_last_campus';
const SHEET_CAMPUS_KEY: string = 'eas_sheet_campus';
export const EAS_SESSION_REVISION_KEY: string = 'hita_eas_session_revision';

export class EasSessionStore {
  private static instance: EasSessionStore | undefined = undefined;
  private store: preferences.Preferences | undefined = undefined;
  private mutation: Promise<void> = Promise.resolve();

  private removeCredentials: ((campus: EasCampus) => Promise<void>) | undefined = undefined;
  private backupCredentials: ((campus: EasCampus, studentId: string) =>
    Promise<(() => Promise<void>) | undefined>) | undefined = undefined;

  bindCredentialRemoval(
    remove: (campus: EasCampus) => Promise<void>,
    backup?: (campus: EasCampus, studentId: string) => Promise<(() => Promise<void>) | undefined>
  ): void {
    this.removeCredentials = remove;
    this.backupCredentials = backup;
  }

  /** 本地设置与登录、退出及续期串行。更新凭据不更改过期状态或最近校区。 */
  async configureCredentials(expected: EasSession, save?: () => Promise<void>,
    trustDevice: boolean = false): Promise<void> {
    if (expected.campus !== EasCampus.SHENZHEN || !expected.stuId.trim()) throw new Error('请先登录深圳教务');
    EasAccess.invalidate(expected.campus);
    await this.enqueue(async () => {
      const current = await this.load(expected.campus);
      if (!this.store || !current || current.demoMode || !current.isLogin() ||
        current.sessionGeneration !== expected.sessionGeneration || current.stuId !== expected.stuId ||
        current.getStudentType() !== expected.getStudentType() ||
        current.credentialRevision !== expected.credentialRevision ||
        current.trustDevice !== expected.trustDevice || !this.removeCredentials) {
        throw new Error('教务账号已变化，请重新打开');
      }
      const previousEncoded: string = current.encode();
      const previousRevision: number = current.credentialRevision;
      let restorePrevious: (() => Promise<void>) | undefined = undefined;
      if (previousRevision > 0) {
        if (!this.backupCredentials) throw new Error('本机凭据暂时不可用');
        restorePrevious = await this.backupCredentials(expected.campus, current.stuId);
      }
      if (save) {
        await save();
        current.credentialRevision = Math.max(Date.now(), current.credentialRevision + 1);
        current.trustDevice = trustDevice;
      } else {
        await this.removeCredentials(expected.campus);
        current.credentialRevision = 0;
        current.trustDevice = false;
      }
      try {
        await this.store.put(this.keyOf(current.campus), current.encode());
        await this.store.flush();
      } catch (_) {
        try {
          await this.store.put(this.keyOf(current.campus), previousEncoded);
          await this.store.flush();
        } catch (_) {}
        try {
          if (restorePrevious !== undefined) {
            await restorePrevious();
          } else if (save) {
            await this.removeCredentials(expected.campus);
          }
        } catch (_) {}
        throw new Error('本机设置未能保存');
      }
      this.notifyChanged();
    });
  }

  /** 仅更新已保存深圳凭据的“自动信任本设备”选项，不重写系统资产库。 */
  async updateCredentialTrustDevice(expected: EasSession, trustDevice: boolean): Promise<void> {
    if (expected.campus !== EasCampus.SHENZHEN || !expected.stuId.trim()) throw new Error('请先登录深圳教务');
    EasAccess.invalidate(expected.campus);
    await this.enqueue(async () => {
      const current = await this.load(expected.campus);
      if (!this.store || !current || current.demoMode || !current.isLogin() ||
        current.credentialRevision <= 0 ||
        current.sessionGeneration !== expected.sessionGeneration || current.stuId !== expected.stuId ||
        current.getStudentType() !== expected.getStudentType() ||
        current.credentialRevision !== expected.credentialRevision ||
        current.trustDevice !== expected.trustDevice) {
        throw new Error('教务账号已变化，请重新打开');
      }
      const previousEncoded: string = current.encode();
      current.credentialRevision = Math.max(Date.now(), current.credentialRevision + 1);
      current.trustDevice = trustDevice;
      try {
        await this.store.put(this.keyOf(current.campus), current.encode());
        await this.store.flush();
      } catch (_) {
        try {
          await this.store.put(this.keyOf(current.campus), previousEncoded);
          await this.store.flush();
        } catch (_) {}
        throw new Error('本机设置未能保存');
      }
      this.notifyChanged();
    });
  }

  private cookieOrder: Map<string, number> = new Map<string, number>();
  private cookieGeneration: number = -1;
  private lastShenzhenGeneration: number = 0;

  // Cookie rotation does not constitute a new login or change the preferred campus.
  async rotateShenzhen(expected: EasSession, updates: ShenzhenCookieScope[], order: number): Promise<void> {
    await this.enqueue(async () => {
      if (this.store === undefined) return;
      const current = await this.load(EasCampus.SHENZHEN);
      if (!current || current.loginExpired || !sameShenzhenSession(expected, current)) return;
      if (this.cookieGeneration !== current.sessionGeneration) {
        this.cookieOrder.clear();
        this.cookieGeneration = current.sessionGeneration;
      }
      let changed = false;
      for (const item of updates) {
        const key = item.name + ':' + item.path;
        if ((this.cookieOrder.get(key) ?? 0) > order) continue;
        this.cookieOrder.set(key, order);
        current.shenzhenScopes = current.shenzhenScopes.filter((old: ShenzhenCookieScope) =>
          (old.name !== item.name || old.path !== item.path) &&
          (old.path === '/' || old.expires === 0 || old.expires > Date.now()));
        if (item.path === '/') {
          if (item.value) current.webCookies.set(item.name, item.value);
          else current.webCookies.delete(item.name);
        }
        if (item.value && (item.path !== '/' || item.expires > 0)) current.shenzhenScopes.push(item);
        changed = true;
      }
      if (!changed) return;
      await this.store.put(this.keyOf(current.campus), current.encode());
      await this.store.flush();
      if (sameShenzhenSession(expected, current)) expected.adoptWebLogin(current);
    });
  }

  private enqueue(action: () => Promise<void>): Promise<void> {
    const pending = this.mutation.then(action);
    this.mutation = pending.catch(() => {});
    return pending;
  }

  private notifyChanged(): void {
    const revision: number = AppStorage.get<number>(EAS_SESSION_REVISION_KEY) ?? 0;
    AppStorage.setOrCreate(EAS_SESSION_REVISION_KEY, revision + 1);
  }

  static getInstance(): EasSessionStore {
    if (EasSessionStore.instance === undefined) {
      EasSessionStore.instance = new EasSessionStore();
    }
    return EasSessionStore.instance;
  }

  /** 必须在 Ability/UIAbility 上下文可用后调用一次。 */
  async init(context: common.Context): Promise<void> {
    try {
      this.store = await preferences.getPreferences(context, { name: STORE_NAME });
    } catch (e) {
      this.store = undefined;
    }
  }

  private keyOf(campus: EasCampus): string {
    return SESSION_PREFIX + campus.toString();
  }

  /** 读取某校区会话；无则返回 undefined。 */
  async load(campus: EasCampus): Promise<EasSession | undefined> {
    if (this.store === undefined) {
      return undefined;
    }
    try {
      const raw: preferences.ValueType = await this.store.get(this.keyOf(campus), '');
      const text: string = raw === undefined || raw === null ? '' : String(raw);
      if (text.length === 0) {
        return undefined;
      }
      return EasSession.decode(text);
    } catch (e) {
      return undefined;
    }
  }

  /** 课表使用最近登录的校区；无可用会话时按本部、威海、深圳回退。 */
  async loadPreferred(): Promise<EasSession | undefined> {
    const preferred: EasCampus | undefined = await this.loadLastCampus();
    const order: EasCampus[] = [EasCampus.BENBU, EasCampus.WEIHAI, EasCampus.SHENZHEN];
    if (preferred !== undefined) {
      const index: number = order.indexOf(preferred);
      if (index > 0) {
        order.splice(index, 1);
        order.unshift(preferred);
      }
    }
    for (let i: number = 0; i < order.length; i++) {
      const session: EasSession | undefined = await this.load(order[i]);
      if (session !== undefined && session.isLogin()) {
        return session;
      }
    }
    return undefined;
  }

  /**
   * 仅在网页登录成功后调用；与失效标记串行，避免旧请求覆盖新登录。
   * 静默续期传入 replacing：只有存储中仍是发起续期的那一代会话时才写入，
   * 且不改变当前校区选择。返回是否已写入。
   */
  async save(session: EasSession, replacing?: EasSession, currentLogin?: () => boolean): Promise<boolean> {
    // 手动登录页已在打开时停用旧会话；传入 currentLogin 时保留该页刚通过验证的登录态。
    if (!replacing && !currentLogin) EasAccess.invalidate(session.campus);
    let saved: boolean = false;
    await this.enqueue(async () => {
      if (this.store === undefined) return;
      try {
        const previous = await this.load(session.campus);
        if (currentLogin && !currentLogin()) return;
        // A local test account must never overwrite a real campus session.
        if (session.demoMode && previous !== undefined && !previous.demoMode) return;
        if (replacing !== undefined && (previous === undefined ||
          (session.campus === EasCampus.SHENZHEN && !sameShenzhenSession(previous, replacing)) ||
          previous.sessionGeneration !== replacing.sessionGeneration ||
          previous.stuId !== replacing.stuId || previous.credentialRevision !== replacing.credentialRevision ||
          previous.trustDevice !== replacing.trustDevice ||
          previous.getStudentType() !== replacing.getStudentType())) return;
        // 仅可确认是同一账号的手动登录可以继承绑定。仅有 Cookie 时无法证明没有换人。
        const keepBinding = previous !== undefined && (replacing !== undefined ||
          (!session.demoMode && !!session.stuId && previous.stuId === session.stuId &&
            previous.getStudentType() === session.getStudentType()));
        session.credentialRevision = keepBinding ? previous?.credentialRevision ?? 0 : 0;
        session.trustDevice = keepBinding ? previous?.trustDevice === true : false;
        if (!keepBinding && previous?.credentialRevision) {
          if (!this.removeCredentials || (currentLogin && !currentLogin())) return;
          await this.removeCredentials(session.campus);
          if (currentLogin && !currentLogin()) return;
        }
        session.sessionGeneration = Math.max(Date.now(), (previous?.sessionGeneration ?? 0) + 1);
        if (session.campus === EasCampus.SHENZHEN) {
          session.sessionGeneration = Math.max(this.lastShenzhenGeneration + 1, session.sessionGeneration);
          this.lastShenzhenGeneration = session.sessionGeneration;
        }
        session.loginExpired = false;
        session.expiredReason = '';
        await this.store.put(this.keyOf(session.campus), session.encode());
        if (replacing === undefined) {
          await this.store.put(LAST_CAMPUS_KEY, session.campus.toString());
          await this.store.put(SHEET_CAMPUS_KEY, session.campus.toString());
        }
        await this.store.flush();
        this.notifyChanged();
        saved = true;
      } catch (_) {}
    });
    return saved;
  }

  /** 仅在同一代本部研究生会话仍有效时回写刚桥接好的 gcourseCookies，供后续课表/成绩直连复用。 */
  async updateGcourseCookies(requestSession: EasSession): Promise<void> {
    if (requestSession.demoMode || requestSession.gcourseCookies.size === 0) return;
    return this.enqueue(async () => {
      if (this.store === undefined) return;
      try {
        const current = await this.load(requestSession.campus);
        if (current === undefined || current.demoMode ||
          current.sessionGeneration !== requestSession.sessionGeneration ||
          current.getStudentType() !== requestSession.getStudentType()) return;
        if (current.loginExpired || !requestSession.stuId ||
          (current.stuId && current.stuId !== requestSession.stuId)) return;
        current.gcourseCookies = EasSession.copyMap(requestSession.gcourseCookies);
        await this.store.put(this.keyOf(current.campus), current.encode());
        await this.store.flush();
      } catch (_) {}
    });
  }

  /** 只修改发起该请求的同一会话；保留身份资料、凭据和当前校区选择。reason 记录判定依据，供弹层显示。 */
  async markExpired(requestSession: EasSession, reason: string = ''): Promise<void> {
    if (requestSession.demoMode) return;
    return this.enqueue(async () => {
      if (this.store === undefined) return;
      try {
        const current = await this.load(requestSession.campus);
        if (current === undefined || current.demoMode || current.loginExpired ||
          (requestSession.campus === EasCampus.SHENZHEN && !sameShenzhenSession(current, requestSession)) ||
          current.sessionGeneration !== requestSession.sessionGeneration ||
          current.getStudentType() !== requestSession.getStudentType() ||
          current.webBaseUrl !== requestSession.webBaseUrl ||
          current.accessToken !== requestSession.accessToken ||
          EasSession.buildCookieHeader(current.webCookies) !== EasSession.buildCookieHeader(requestSession.webCookies)) return;
        current.loginExpired = true;
        current.expiredReason = reason;
        await this.store.put(this.keyOf(current.campus), current.encode());
        await this.store.flush();
        this.notifyChanged();
      } catch (_) {}
    });
  }

  private parseCampus(raw: preferences.ValueType): EasCampus | undefined {
    const value: string = raw === undefined || raw === null ? '' : String(raw);
    if (value === EasCampus.SHENZHEN.toString()) {
      return EasCampus.SHENZHEN;
    }
    if (value === EasCampus.BENBU.toString()) {
      return EasCampus.BENBU;
    }
    if (value === EasCampus.WEIHAI.toString()) {
      return EasCampus.WEIHAI;
    }
    return undefined;
  }

  /** 记录账号弹层中最近选择的校区，不影响最近成功登录的校区。 */
  async setSheetCampus(campus: EasCampus): Promise<void> {
    return this.enqueue(async () => {
      if (this.store === undefined) return;
      try {
        await this.store.put(SHEET_CAMPUS_KEY, campus.toString());
        await this.store.flush();
      } catch (e) {
      }
    });
  }

  /** 账号弹层默认展示的校区；未设置时回退到最近成功登录的校区。 */
  async loadSheetCampus(): Promise<EasCampus | undefined> {
    if (this.store === undefined) {
      return undefined;
    }
    try {
      const raw: preferences.ValueType = await this.store.get(SHEET_CAMPUS_KEY, '');
      const parsed: EasCampus | undefined = this.parseCampus(raw);
      if (parsed !== undefined) {
        return parsed;
      }
    } catch (e) {
    }
    return this.loadLastCampus();
  }

  /** 最近一次完成登录的校区，用于多校区并存时选择正确的数据会话。 */
  async loadLastCampus(): Promise<EasCampus | undefined> {
    if (this.store === undefined) {
      return undefined;
    }
    try {
      const raw: preferences.ValueType = await this.store.get(LAST_CAMPUS_KEY, '');
      return this.parseCampus(raw);
    } catch (e) {
    }
    return undefined;
  }

  /** 清除某校区会话（退出登录）。 */
  async clear(campus: EasCampus): Promise<void> {
    EasAccess.invalidate(campus);
    return this.enqueue(async () => {
      if (campus === EasCampus.SHENZHEN && (await this.load(campus))?.credentialRevision) {
        if (!this.removeCredentials) throw new Error('本机凭据暂时不可用');
        await this.removeCredentials(campus);
      }
      if (this.store === undefined) return;
      try {
        await this.store.delete(this.keyOf(campus));
        const last: EasCampus | undefined = await this.loadLastCampus();
        if (last === campus) {
          await this.store.delete(LAST_CAMPUS_KEY);
          await this.store.put(SHEET_CAMPUS_KEY, campus.toString());
        }
        await this.store.flush();
        this.notifyChanged();
      } catch (_) {}
    });
  }
}

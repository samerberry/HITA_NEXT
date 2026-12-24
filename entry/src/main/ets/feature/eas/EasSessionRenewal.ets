/**
 * EasSessionRenewal.ets — 教务会话静默续期。
 *
 * 业务请求收到明确的认证失效后，借用网页内仍有效的统一认证/VPN 登录状态，
 * 无界面地重新走一遍校区登录。需要用户输入账号、验证码或二次认证时放弃，
 * 由 EasApiClient 照常标记过期。续期结果经 EasSessionStore.save 写入新一代会话，
 * 并且只替换发起续期的那一代，防止覆盖期间完成的手动登录或退出登录。
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasCampus, EasSession } from './EasSession';
import { EasSessionStore } from './EasSessionStore';
import { EasApiClient } from './EasApiClient';
import { resolveEasLoginRoute } from './webLogin/EasLoginRoute';
import { tryRenewShenzhenHttp } from './webLogin/ShenzhenHttpRenewal';

const TAG: string = 'HitaSessionRenewal';
const DOMAIN: number = 0x0000;

/** 执行一次无界面网页登录；无法静默完成时返回 undefined。 */
export type EasSilentLoginRunner = (campus: EasCampus, studentType: string,
  webBaseUrl: string, onInteraction: () => void) => Promise<EasSession | undefined>;

export class EasSessionRenewal {
  private static instance: EasSessionRenewal | undefined = undefined;
  private runner: EasSilentLoginRunner | undefined = undefined;
  private pending: Map<string, Promise<EasSession | undefined>> = new Map<string, Promise<EasSession | undefined>>();
  // 深圳和威海临时故障只冷却一分钟。遇到登录表单则等待手动登录，不定时唤醒应用。
  private retryAfter: Map<string, number> = new Map<string, number>();
  private failedGenerations: Map<string, number> = new Map<string, number>();

  static getInstance(): EasSessionRenewal {
    if (EasSessionRenewal.instance === undefined) {
      EasSessionRenewal.instance = new EasSessionRenewal();
    }
    return EasSessionRenewal.instance;
  }

  /** 注册无界面登录实现，此后所有教务请求在认证失效时先尝试续期。 */
  attach(runner: EasSilentLoginRunner): void {
    this.runner = runner;
    EasApiClient.setDefaultReloginHandler((session: EasSession, reason: string) => this.renew(session, reason));
  }

  /**
   * 为认证失效的请求续期。返回 true 时已把新一代会话凭据写回 session，
   * 调用方可直接重试；同校区并发失效只执行一次网页登录。
   */
  async renew(session: EasSession, reason: string): Promise<boolean> {
    if (session.demoMode || (session.campus === EasCampus.SHENZHEN && !session.stuId.trim())) return false;
    const runner: EasSilentLoginRunner | undefined = this.runner;
    if (runner === undefined) {
      return false;
    }
    const current: EasSession | undefined = await EasSessionStore.getInstance().load(session.campus);
    if (current === undefined || current.demoMode ||
      (current.loginExpired && ((current.campus !== EasCampus.WEIHAI && current.campus !== EasCampus.SHENZHEN) || current.sessionGeneration !== session.sessionGeneration)) ||
      !EasSessionRenewal.matchesAccount(session, current) ||
      current.getStudentType() !== session.getStudentType()) {
      return false;
    }
    if (current.sessionGeneration !== session.sessionGeneration) {
      // 期间已有续期或手动登录换上新会话，用它重试即可。
      session.adoptWebLogin(current);
      return true;
    }
    const key: string = EasSessionRenewal.keyOf(current);
    const pendingKey: string = key + ':' + current.sessionGeneration.toString() +
      (current.campus === EasCampus.SHENZHEN ? ':' + current.stuId + ':' + current.webBaseUrl : '');
    if (this.failedGenerations.get(key) === current.sessionGeneration &&
      (!this.retryAfter.has(key) || Date.now() < (this.retryAfter.get(key) ?? 0))) {
      return false;
    }
    let task: Promise<EasSession | undefined> | undefined = this.pending.get(pendingKey);
    if (task === undefined) {
      hilog.info(DOMAIN, TAG, 'Silent renewal started: campus=%{public}s reason=%{public}s', key, reason);
      const started: Promise<EasSession | undefined> = this.renewStored(current, runner, reason === 'route unavailable');
      this.pending.set(pendingKey, started);
      started.then(() => {
        if (this.pending.get(pendingKey) === started) {
          this.pending.delete(pendingKey);
        }
      });
      task = started;
    }
    const renewed: EasSession | undefined = await task;
    if (renewed === undefined) {
      return false;
    }
    session.adoptWebLogin(renewed);
    return true;
  }

  private async renewStored(expected: EasSession, runner: EasSilentLoginRunner, routeOnly: boolean): Promise<EasSession | undefined> {
    const key: string = EasSessionRenewal.keyOf(expected);
    const store: EasSessionStore = EasSessionStore.getInstance();
    let requiresInteraction: boolean = false;
    try {
      const sz = expected.campus === EasCampus.SHENZHEN;
      const base = sz ? (await resolveEasLoginRoute(expected.campus, expected.getStudentType())).dataBaseUrl :
        expected.webBaseUrl;
      if (sz && routeOnly && base === expected.webBaseUrl) return undefined;
      const interaction = (): void => { requiresInteraction = true; };
      let login = sz ? await tryRenewShenzhenHttp(expected, base, interaction) : undefined;
      if (!login && !requiresInteraction) {
        login = await runner(expected.campus, expected.getStudentType(), base, interaction);
      }
      if (sz && login && (requiresInteraction || login.webBaseUrl !== base || !login.stuId.trim() ||
        !login.webCookies.get('SESSION')?.trim())) login = undefined;
      if (login !== undefined && !login.demoMode && !login.loginExpired && login.campus === expected.campus &&
        login.getStudentType() === expected.getStudentType() && EasSessionRenewal.matchesAccount(expected, login)) {
        const renewed: EasSession | undefined = EasSession.decode(expected.encode());
        if (renewed !== undefined) {
          renewed.adoptWebLogin(login);
          if (renewed.stuId.length === 0 && login.stuId.length > 0) {
            renewed.stuId = login.stuId;
          }
          if (renewed.name.length === 0 && login.name.length > 0) {
            renewed.name = login.name;
          }
          if (await store.save(renewed, expected)) {
            hilog.info(DOMAIN, TAG, 'Silent renewal saved: campus=%{public}s', key);
            return renewed;
          }
        }
      }
      // 续期失败或未写入时，如已有更新的登录则沿用它，否则保持过期。
      const latest: EasSession | undefined = await store.load(expected.campus);
      if (latest !== undefined && !latest.demoMode && !latest.loginExpired &&
        latest.sessionGeneration !== expected.sessionGeneration &&
        latest.getStudentType() === expected.getStudentType() && EasSessionRenewal.matchesAccount(expected, latest)) {
        return latest;
      }
    } catch (e) {
      hilog.warn(DOMAIN, TAG, 'Silent renewal error: %{public}s', expected.campus === EasCampus.SHENZHEN ? 'unavailable' : String(e));
    }
    this.failedGenerations.set(key, expected.sessionGeneration);
    if ((expected.campus === EasCampus.WEIHAI || expected.campus === EasCampus.SHENZHEN) && !requiresInteraction) {
      this.retryAfter.set(key, Date.now() + 60000);
    } else {
      this.retryAfter.delete(key);
    }
    hilog.info(DOMAIN, TAG, 'Silent renewal unavailable: campus=%{public}s', key);
    return undefined;
  }

  private static matchesAccount(expected: EasSession, candidate: EasSession): boolean {
    if (expected.campus === EasCampus.SHENZHEN) return expected.stuId === candidate.stuId;
    if (expected.campus === EasCampus.WEIHAI) {
      return expected.stuId.length === 0 || candidate.stuId === expected.stuId;
    }
    return expected.stuId.length === 0 || candidate.stuId.length === 0 || candidate.stuId === expected.stuId;
  }

  private static keyOf(session: EasSession): string {
    return session.campus.toString() + ':' + session.getStudentType();
  }
}

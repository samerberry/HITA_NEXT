import { hilog } from '@kit.PerformanceAnalysisKit';
import { EasCampus } from './EasSession';
import { EasSessionStore } from './EasSessionStore';
import { EasApiClient } from './EasApiClient';
import { EasDataProvider } from './EasDataProvider';
import { EasSessionRenewal } from './EasSessionRenewal';
import { EasSessionStatus } from './EasSessionStatus';
import { EasAccess } from './auth/EasAccess';

const TAG: string = 'HitaSessionWatch';
const DOMAIN: number = 0x0000;
const FOREGROUND_PROBE_TIMEOUT_MS: number = 6000;

/** 深圳教务前台登录态检查：打开或回到前台时只读探活，确认失效后再完整执行自动续期。 */
export class EasSessionWatch {
  private static generation: number = 0;
  private static checking: boolean = false;
  private static inForeground: boolean = false;
  private static pendingRecheck: boolean = false;
  private static currentActive: () => boolean = (): boolean => false;

  /** 前台/应用打开：同一次前台生命周期内幂等；新一轮前台事件在旧检查结束后补检一次。 */
  static enterForeground(): void {
    const newCycle: boolean = !EasSessionWatch.inForeground;
    EasSessionWatch.inForeground = true;
    if (EasSessionWatch.checking) {
      if (newCycle || !EasSessionWatch.currentActive()) {
        EasSessionWatch.pendingRecheck = true;
      }
      return;
    }
    void EasSessionWatch.checkForeground();
  }

  /** 离开前台：递增代次并取消待补检，防止在途检查返回后继续发起续期。 */
  static leaveForeground(): void {
    EasSessionWatch.inForeground = false;
    EasSessionWatch.pendingRecheck = false;
    EasSessionWatch.generation++;
  }

  private static async checkForeground(): Promise<void> {
    if (EasSessionWatch.checking) return;
    EasSessionWatch.checking = true;
    try {
      while (true) {
        EasSessionWatch.pendingRecheck = false;
        const active: () => boolean = EasAccess.capture(EasCampus.SHENZHEN);
        EasSessionWatch.currentActive = active;
        if (!active()) return;
        const generation: number = EasSessionWatch.generation;
        await EasSessionWatch.runCheck(generation, active);
        if (!EasSessionWatch.pendingRecheck || !EasSessionWatch.inForeground) return;
      }
    } finally {
      EasSessionWatch.checking = false;
      EasSessionWatch.currentActive = (): boolean => false;
    }
  }

  private static async runCheck(generation: number, active: () => boolean): Promise<void> {
    try {
      const store: EasSessionStore = EasSessionStore.getInstance();
      const session = await store.load(EasCampus.SHENZHEN);
      if (generation !== EasSessionWatch.generation || !active()) return;
      if (session === undefined || session.demoMode ||
        session.credentialRevision <= 0 || session.stuId.trim().length === 0) {
        return;
      }
      if (session.loginExpired) {
        hilog.info(DOMAIN, TAG, 'Foreground check status=stored-expired');
        await EasSessionRenewal.getInstance().renew(session, 'stored session expired', active);
        return;
      }
      // 第一阶段：短超时只读探活，避免探活超时截断正在进行的自动重登录。
      const provider: EasDataProvider = new EasDataProvider(new EasApiClient(false));
      const status: EasSessionStatus = await provider.checkSessionStatus(session, FOREGROUND_PROBE_TIMEOUT_MS);
      hilog.info(DOMAIN, TAG, 'Foreground check status=%{public}s', String(status));
      if (generation !== EasSessionWatch.generation || !active()) return;
      // 第二阶段：确认失效后显式续期并完整等待完成。只有服务端确认过期才授权提交凭据。
      if (status === EasSessionStatus.EXPIRED) {
        const latest = await store.load(EasCampus.SHENZHEN);
        if (generation !== EasSessionWatch.generation || !active()) return;
        if (latest === undefined || latest.demoMode || latest.credentialRevision <= 0 ||
          latest.sessionGeneration !== session.sessionGeneration) {
          return;
        }
        await EasSessionRenewal.getInstance().renew(latest,
          latest.loginExpired ? 'session invalid' : 'stored session expired', active);
      }
    } catch (_) {
      hilog.warn(DOMAIN, TAG, 'Foreground check failed');
    }
  }
}

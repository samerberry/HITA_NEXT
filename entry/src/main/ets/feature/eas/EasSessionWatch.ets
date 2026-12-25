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
  private static queued: boolean = false;
  private static runningGeneration: number = -1;

  /** 前台/应用打开：幂等触发一次检查，不中断已在进行的冷启动检查。 */
  static enterForeground(): void {
    void EasSessionWatch.checkForeground();
  }

  /** 离开前台：递增代次，防止在途检查返回后继续发起续期。 */
  static leaveForeground(): void {
    EasSessionWatch.generation++;
    EasSessionWatch.queued = false;
  }

  private static async checkForeground(): Promise<void> {
    if (EasSessionWatch.checking) {
      if (EasSessionWatch.runningGeneration !== EasSessionWatch.generation) EasSessionWatch.queued = true;
      return;
    }
    const active: () => boolean = EasAccess.capture(EasCampus.SHENZHEN);
    if (!active()) return;
    const generation: number = EasSessionWatch.generation;
    EasSessionWatch.runningGeneration = generation;
    EasSessionWatch.checking = true;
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
    } finally {
      EasSessionWatch.checking = false;
      if (EasSessionWatch.queued) {
        EasSessionWatch.queued = false;
        void EasSessionWatch.checkForeground();
      }
    }
  }
}

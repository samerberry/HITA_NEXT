import { EasCampus } from '../EasSession';

/** 授权只在发起教务请求的同一次前台期间、同一校区账号内有效。 */
export class EasAccess {
  private static foreground: boolean = false;
  private static epoch: number = 0;
  private static accounts: Map<EasCampus, number> = new Map<EasCampus, number>();
  private static onStop: ((campus?: EasCampus) => void) | undefined = undefined;

  static observeStop(listener: (campus?: EasCampus) => void): void {
    EasAccess.onStop = listener;
  }

  static visible(visible: boolean): void {
    if (EasAccess.foreground === visible) return;
    EasAccess.foreground = visible;
    EasAccess.epoch++;
    if (!visible) EasAccess.onStop?.();
  }

  static invalidate(campus: EasCampus): void {
    EasAccess.accounts.set(campus, (EasAccess.accounts.get(campus) ?? 0) + 1);
    EasAccess.onStop?.(campus);
  }

  static capture(campus: EasCampus): () => boolean {
    const epoch = EasAccess.epoch;
    const account = EasAccess.accounts.get(campus);
    return (): boolean => EasAccess.foreground && epoch === EasAccess.epoch &&
      account === EasAccess.accounts.get(campus);
  }
}

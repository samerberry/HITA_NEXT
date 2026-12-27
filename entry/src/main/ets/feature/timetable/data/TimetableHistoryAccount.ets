import { buffer, util } from '@kit.ArkTS';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { EasCampus, EasSession } from '../../eas/EasSession';
import { EasSessionStore } from '../../eas/EasSessionStore';

/** 只读取本机身份。教务课表跟随所属校区，切换最近使用的校区不影响历史。 */
export class TimetableHistoryAccount {
  static isSchool(code: string): boolean {
    return /^(BENBU|WEIHAI|SHENZHEN):/.test(code);
  }

  static async current(code: string): Promise<string> {
    if (code.startsWith('DEMO:')) return 'demo';
    const store = EasSessionStore.getInstance();
    const school = TimetableHistoryAccount.isSchool(code);
    const session = school ? await store.load(code.split(':')[0] as EasCampus) : await store.loadPreferred();
    if (!session || session.demoMode) return school ? '' : (session ? 'demo' : 'local');
    return TimetableHistoryAccount.key(session);
  }

  /** 学号和登录名不随快照落库。登录过期不改变归属，重新登录也不依赖会话代数。 */
  static async key(session: EasSession): Promise<string> {
    if (session.demoMode) return 'demo';
    const account = session.stuId.trim() || session.username.trim();
    if (!account) return '';
    try {
      if (canIUse('SystemCapability.Security.CryptoFramework.MessageDigest')) {
        const digest = cryptoFramework.createMd('SHA256');
        await digest.update({ data: new util.TextEncoder().encodeInto(JSON.stringify([session.campus, account])) });
        const bytes = (await digest.digest()).data;
        if (bytes.length === 32) return buffer.from(bytes).toString('hex');
      }
    } catch (_) {
      // 已有身份时不能退回匿名分区，也不把学号作为后备键写入数据库。
    }
    throw new Error('无法确认课表账号，请稍后重试');
  }
}

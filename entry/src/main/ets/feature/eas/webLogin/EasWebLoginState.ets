import { webview } from '@kit.ArkWeb';
import { EasCampus } from '../EasSession';
import { EasCampusUrls } from './EasWebLoginConfig';

export class EasWebLoginState {
  static async clear(campus: EasCampus): Promise<void> {
    if (campus === EasCampus.BENBU) {
      await EasWebLoginState.clearBenbu();
      return;
    }
    await webview.WebCookieManager.clearAllCookies();
    webview.WebStorage.deleteAllData();
  }

  /** 本部仅退出应用和 WebVPN，保留三校区共用的统一认证站点。 */
  private static async clearBenbu(): Promise<void> {
    const origins = [EasCampusUrls.BENBU_BASE, EasCampusUrls.JWTS_BASE, EasCampusUrls.GRADUATE_BASE,
      EasCampusUrls.GRADUATE_COURSE_BASE, EasCampusUrls.SJJX_BASE, EasCampusUrls.EELABINFO_URL,
      'https://i-hit-edu-cn.vpn.hit.edu.cn:1080', 'https://i-hit-edu-cn.ivpn.hit.edu.cn:1080',
      'https://vpn.hit.edu.cn', 'https://ivpn.hit.edu.cn'];
    await Promise.all(origins.map(async (origin: string): Promise<void> => {
      const scopes: string[] = ['Path=/'];
      if (origin === EasCampusUrls.GRADUATE_BASE) scopes.push('Path=/yjsgl');
      if (origin === EasCampusUrls.JWTS_BASE) scopes.push('Path=/kbcx');
      if (origin === 'https://vpn.hit.edu.cn' || origin === 'https://ivpn.hit.edu.cn') {
        scopes.push('Path=/; Domain=' + origin.substring('https://'.length));
      }
      for (const scope of scopes) {
        for (const key of ['JSESSIONID', 'HIT', 'sdp_user_token', 'TWFID']) {
          await webview.WebCookieManager.configCookie(origin + '/',
            key + '=; ' + scope + '; Max-Age=0; Secure; HttpOnly', false, true);
        }
      }
      webview.WebStorage.deleteOrigin(origin);
    }));
    await webview.WebCookieManager.saveCookieAsync();
  }
}

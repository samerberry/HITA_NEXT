import { EasSession } from '../EasSession';
import { EasSessionStore } from '../EasSessionStore';
import { BenbuGraduateData } from '../data/BenbuGraduateData';
import { EasWebLoginController } from './EasWebLoginController';
import { EasCampusUrls } from './EasWebLoginConfig';
import { parseCookiesHeader } from './EasWebLoginProbe';

export class BenbuGraduateBridge {
  private static async cookies(url: string): Promise<Map<string, string>> {
    const raw = await EasWebLoginController.tryFetchCookieWithPartitioned(url);
    return parseCookiesHeader(raw ?? '');
  }

  // Verify the WebView's own portal identity, not just the app's saved profile.
  static async accept(session: EasSession, coursePath: string, active: () => boolean): Promise<boolean> {
    const portal = EasCampusUrls.GRADUATE_BASE + BenbuGraduateData.PROFILE_PATH;
    const course = EasCampusUrls.GRADUATE_COURSE_BASE + coursePath;
    try {
      const browser = await BenbuGraduateBridge.cookies(portal);
      const portalId = EasSession.cookieValue(browser, 'JSESSIONID');
      const cookies = await BenbuGraduateBridge.cookies(course);
      const courseId = EasSession.cookieValue(cookies, 'JSESSIONID');
      if (!active() || !portalId || !courseId) return false;
      for (const key of ['TWFID', 'sdp_user_token']) {
        const first = EasSession.cookieValue(browser, key);
        const second = EasSession.cookieValue(cookies, key);
        if (first && second && first !== second) return false;
      }
      const id = await BenbuGraduateData.verifiedWebStudent(session, browser);
      if (!id || !active()) return false;
      const current = await EasSessionStore.getInstance().load(session.campus);
      if (!current || current.loginExpired || current.sessionGeneration !== session.sessionGeneration ||
        (current.stuId && current.stuId !== id) ||
        EasSession.cookieValue(await BenbuGraduateBridge.cookies(portal), 'JSESSIONID') !== portalId ||
        EasSession.cookieValue(await BenbuGraduateBridge.cookies(course), 'JSESSIONID') !== courseId ||
        !active()) return false;
      BenbuGraduateData.extractGatewayCookies(browser).forEach((value: string, key: string) => {
        if (!cookies.has(key)) cookies.set(key, value);
      });
      session.stuId = id;
      session.gcourseCookies = cookies;
      await EasSessionStore.getInstance().updateGcourseCookies(session);
      return active();
    } catch (_) {
      return false;
    }
  }
}

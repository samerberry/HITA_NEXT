export const WEIHAI_CARD_LOGIN: string = 'https://sso.mp.sinojy.cn/commonThirdAuthorize/CAS?' +
  'domain=hebgydxwh.mp.sinojy.cn&other_param=%26redirect_uri_domain%3Dhebgydxwh.mp.sinojy.cn';

export function isWeihaiCardPage(url: string): boolean {
  return /^https:\/\/hebgydxwh\.mp\.sinojy\.cn(?::443)?(?:[/?#]|$)/i.test(url);
}

// Use the signed-in payment site's own client. Never substitute an EAS ID for a missing portal account.
export function weihaiBalanceScript(revision: number, student: string): string {
  return `(function () {
    if (location.origin !== 'https://hebgydxwh.mp.sinojy.cn') return 'pending';
    const windows = [window];
    for (const frame of document.querySelectorAll('iframe')) {
      try {
        if (frame.contentWindow.location.origin === location.origin) windows.push(frame.contentWindow);
      } catch (_) {}
    }
    let user;
    for (const w of windows) {
      try {
        const data = JSON.parse(w.sessionStorage.getItem('userBaseInfo'));
        if (data && data.userInfoId) { user = data; break; }
      } catch (_) {}
    }
    const id = Number(user && user.userInfoId);
    const no = String(user && (user.payUserNO || user.userNumber) || '').trim();
    if (!no || !Number.isSafeInteger(id) || id <= 0) {
      const text = document.body && document.body.innerText || '';
      return text.includes('忘记密码') && text.includes('还没有账号') ? 'guest' : 'pending';
    }
    const expected = ${JSON.stringify(student)};
    if (expected && no !== expected) return 'mismatch';
    const key = ${revision} + ':' + id + ':' + no;
    const last = window.__hitaWeihaiBalance;
    if (last && last.key === key) return last.result;

    let post;
    for (const w of windows) {
      try {
        const chunks = w['webpackJsonpnew-react'];
        if (!chunks || !chunks.push || (Array.isArray(chunks) && chunks.push === w.Array.prototype.push)) continue;
        let loader;
        const moduleId = 'hitaCard_' + Date.now();
        chunks.push([[moduleId], { [moduleId]: (m, e, r) => { loader = r; } }, [[moduleId]]]);
        if (!loader || !loader.m) continue;
        for (const name of Object.keys(loader.m)) {
          if (!String(loader.m[name]).includes('requestSiteDomain')) continue;
          const client = loader(name);
          if (client && typeof client.b === 'function') { post = client.b; break; }
        }
        if (post) break;
      } catch (_) {}
    }
    if (!post) return 'pending';
    const state = {key, result: 'pending'};
    window.__hitaWeihaiBalance = state;
    Promise.resolve().then(() => post(location.origin + '/api/rechargeMobileService/selectAndCheckOrder', {
      merchantId: 111399, rechMerMapId: 184, userInfoId: id, custRechNo: no
    })).then(response => {
      const data = response && response.data !== undefined ? response.data : response;
      if (data && String(data.code) === '40310001') { state.result = 'auth'; return; }
      if (!data || String(data.code) !== '30300000') { state.result = 'failed'; return; }
      const device = data.datajson.deviceInfo[0];
      const field = device.infos.find(item => item && item.key === 'money');
      const amount = field && field.keyValue != null ? String(field.keyValue).trim().replace(/元$/, '').trim() : '';
      state.result = amount ? 'money:' + amount : 'failed';
    }).catch(() => { state.result = 'failed'; });
    return state.result;
  })()`;
}

export function weihaiBalanceResult(raw: string): string {
  let result: string = raw;
  if (raw.startsWith('"')) {
    try {
      result = JSON.parse(raw) as string;
    } catch (_) {
      return 'failed';
    }
  }
  if (result === 'guest' || result === 'pending' || result === 'auth' || result === 'mismatch') return result;
  if (!/^money:-?\d{1,9}(?:\.\d{1,2})?$/.test(result)) return 'failed';
  return Number(result.slice(6)).toFixed(2);
}

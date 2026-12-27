const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
global.$r = name => ({ id: -1, type: 10001, params: [name] });

const root = path.resolve(__dirname, '../entry/src/main/ets');
const flush = async () => { for (let i = 0; i < 60; i++) await Promise.resolve(); };
function setup(apiVersion = 26) {
  const timers = new Map();
  const cache = new Map();
  const state = { now: 10000, syncReads: 0, reads: 0, cookie: '', navigations: [],
    finished: [], errors: [], scripts: [], progress: [], requests: 0, exchanges: 0,
    resetCookies: 0, resetStorage: 0, allReads: 0, userAgents: [], httpCalls: [] };
  let timerId = 0;
  const setTimer = (callback, delay) => {
    const id = ++timerId;
    timers.set(id, { callback, time: state.now + delay });
    return id;
  };
  const clearTimer = id => timers.delete(id);
  const clock = class extends Date { static now() { return state.now; } };
  const web = {
    getUserAgent: () => 'test UA', setCustomUserAgent: value => state.userAgents.push(value),
    loadUrl: url => { state.navigations.push(url); if (state.onNavigate) state.onNavigate(url); },
    refresh() {}, stop() {}, removeCache() {},
    runJavaScript: async script => { state.scripts.push(script); return 'false'; },
    accessBackward: () => false,
    getUrl: () => state.currentUrl ?? ''
  };
  const webview = {
    WebviewController: class {
      constructor() { return web; }
      static addIntelligentTrackingPreventionBypassingList() {}
    },
    WebCookieManager: {
      configCookie: async (url, cookie, incognito, httpOnly) => {
        (state.cookieWrites ??= []).push({ url, cookie, incognito, httpOnly });
      },
      saveCookieAsync: async () => { state.cookiesSaved = true; },
      fetchAllCookies: () => {
        state.allReads++;
        return state.fetchAllCookies ? state.fetchAllCookies() : Promise.resolve([]);
      },
      fetchCookieSync: () => { state.syncReads++; return state.cookie; },
      fetchCookie: (...args) => {
        state.reads++;
        return state.fetchCookie ? state.fetchCookie(...args) : Promise.resolve(state.cookie);
      },
      clearAllCookies: async () => {
        state.resetCookies++;
        if (state.clearCookies) await state.clearCookies();
        state.cookie = '';
      },
      putAcceptCookieEnabled() {}, putAcceptThirdPartyCookieEnabled() {},
      isThirdPartyCookieAllowed: () => true
    },
    WebStorage: { deleteAllData: () => state.resetStorage++,
      deleteOrigin: origin => (state.clearedOrigins ??= []).push(origin) }
  };
  const request = (url, options) => {
    state.requests++;
    state.httpCalls.push({ url, options });
    const response = state.onHttp?.(url, options);
    if (response !== undefined) return Promise.resolve(response);
    if (url.includes('jwts-hit-edu-cn.vpn.hit.edu.cn') && url.includes('/kbcx/queryGrkb')) {
      state.benbuRequests = (state.benbuRequests ?? 0) + 1;
      state.benbuRequest = { url, options };
      if (state.benbuResponse) return state.benbuResponse();
    }
    if (url.includes('/wengine-vpn/cookie')) {
      state.exchanges++;
      return state.httpResponse ? state.httpResponse() :
        Promise.resolve({ responseCode: 200, result: 'JSESSIONID=inner-session' });
    }
    if (url.endsWith('hitsz.edu.cn/user/me')) {
      return Promise.resolve({ responseCode: 200, result: '{"yhdm":"fixture","rolecode":["00"]}' });
    }
    if (url.includes('hitsz.edu.cn/component/querydangqianxnxq')) {
      return Promise.resolve({ responseCode: 200, result: '{"XNXQ":"2026-20271"}' });
    }
    return Promise.resolve({
      responseCode: state.verificationStatus ?? 200,
      result: state.verificationBody ?? '<select name="xnxq"><option value="2026-20271">2026秋季</option></select>'
    });
  };
  const http = {
    RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 'STRING', ARRAY_BUFFER: 'ARRAY_BUFFER' },
    createHttp: () => ({ request, destroy() {} })
  };
  const rcp = {
    Request: class {
      constructor(url, method, headers) { Object.assign(this, { url, method, headers }); }
    },
    createSession: configuration => ({
      fetch: async ({ url, method, headers }) => {
        const result = await request(url, { method, header: headers,
          autoRedirect: configuration.requestConfiguration.transfer.autoRedirect });
        return { statusCode: result.responseCode, headers: result.header ?? {}, toString: () => result.result ?? '' };
      }, close() {}
    })
  };
  function load(file) {
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file).exports;
    let source = fs.readFileSync(file, 'utf8');
    if (file.endsWith('EasLoginPage.ets') || file.endsWith('EasLocalDataConfirmation.ets')) {
      source = source.slice(0, source.indexOf('\n  build()')) + '\n}';
      source = source.replace(/^@Component\r?\n/gm, '')
        .replace(/@(State|Prop|StorageProp|Watch)(\([^)]*\))?\s+/g, '')
        .replace('export struct ', 'export class ');
    }
    const mod = { exports: {} };
    cache.set(file, mod);
    const localRequire = name => {
      if (name === '@kit.ArkWeb') return { webview };
      if (name === '@kit.NetworkKit') return { http };
      if (name === '@kit.RemoteCommunicationKit') return { rcp };
      if (name === '@kit.BasicServicesKit') return { deviceInfo: { apiAvailable: () => apiVersion >= 26, sdkApiVersion: apiVersion } };
      if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
      if (name.startsWith('@kit.')) return {};
      assert.ok(name.startsWith('.'), name);
      return load(path.resolve(path.dirname(file), name + '.ets'));
    };
    const output = ts.transpileModule(source, {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    new Function('require', 'module', 'exports', 'setTimeout', 'clearTimeout', 'Date', output)(
      localRequire, mod, mod.exports, setTimer, clearTimer, clock);
    return mod.exports;
  }
  const { EasWebLoginController } = load('feature/eas/webLogin/EasWebLoginController.ets');
  const { EasCampusUrls: urls } = load('feature/eas/webLogin/EasWebLoginConfig.ets');
  const ctrl = new EasWebLoginController();
  ctrl.attachWeb(web);
  ctrl.onFinished = session => state.finished.push(session);
  ctrl.onError = text => { if (text) state.errors.push(text); };
  ctrl.onProgress = value => state.progress.push(value);
  async function tick(ms) {
    const end = state.now + ms;
    for (let guard = 0; guard < 1000; guard++) {
      await flush();
      const next = [...timers.entries()].filter(([, timer]) => timer.time <= end)
        .sort((a, b) => a[1].time - b[1].time)[0];
      if (!next) break;
      const [id, timer] = next;
      timers.delete(id);
      state.now = timer.time;
      timer.callback();
    }
    state.now = end;
    await flush();
  }
  async function page(url) {
    state.currentUrl = url;
    ctrl.notifyPageBegin(url);
    ctrl.notifyPageEnd(url);
    await flush();
  }
  return { ctrl, state, web, urls, tick, page, load, timers };
}

test('Benbu undergraduate login and cookie probes use the new VPN EAS address', () => {
  const h = setup();
  const { easWebLoginConfigFor } = h.load('feature/eas/webLogin/EasWebLoginConfig.ets');
  const cfg = easWebLoginConfigFor('BENBU', '1');
  const base = 'https://jwts-hit-edu-cn.vpn.hit.edu.cn:1080';
  assert.equal(cfg.loginUrl, 'https://i-hit-edu-cn-s.vpn.hit.edu.cn:1080/portal/home/');
  assert.equal(cfg.jwtsUrl, base + '/loginCAS');
  assert.equal(cfg.cookieProbeUrls[0], cfg.jwtsUrl);
  assert.ok(cfg.cookieProbeUrls.includes(base + '/kbcx/queryGrkb'));
  assert.ok(cfg.cookieDomains.includes('jwts-hit-edu-cn.vpn.hit.edu.cn'));
  assert.equal(easWebLoginConfigFor('BENBU', '2').loginUrl, h.urls.BENBU_LOGIN);
  for (const key of ['BENBU_BASE', 'GRADUATE_BASE', 'GRADUATE_COURSE_BASE', 'EELABINFO_URL', 'SJJX_BASE']) {
    assert.ok(new URL(h.urls[key]).hostname.endsWith('.vpn.hit.edu.cn'), key);
    assert.equal(new URL(h.urls[key]).protocol, 'https:');
    assert.equal(new URL(h.urls[key]).port, '1080');
  }
  for (const type of ['1', '2']) {
    const campusConfig = easWebLoginConfigFor('BENBU', type);
    for (const url of [campusConfig.loginUrl, campusConfig.jwtsUrl, ...campusConfig.cookieProbeUrls]) {
      assert.ok(new URL(url).hostname.endsWith('.vpn.hit.edu.cn'), url);
      assert.equal(new URL(url).protocol, 'https:');
      assert.equal(new URL(url).port, '1080');
    }
    assert.ok(campusConfig.cookieDomains.every(host => host.endsWith('.vpn.hit.edu.cn')));
  }
});

test('only known Benbu legacy application origins are upgraded, preserving the request path and ticket', () => {
  const h = setup();
  const { secureBenbuGatewayUrl } = h.load('feature/eas/webLogin/EasWebLoginConfig.ets');
  for (const key of ['JWTS_BASE', 'GRADUATE_BASE', 'GRADUATE_COURSE_BASE', 'SJJX_BASE', 'EELABINFO_URL']) {
    const url = h.urls[key] + '/login?service=one%2Ftwo#section';
    assert.equal(secureBenbuGatewayUrl(url.replace('https:', 'http:')), url);
    assert.equal(secureBenbuGatewayUrl(url), url);
  }
  const old = 'http://i-hit-edu-cn.vpn.hit.edu.cn:1080/portal/home/';
  assert.equal(secureBenbuGatewayUrl(old), h.urls.BENBU_LOGIN);
  for (const url of [old.replace(':1080', ':8080'), old.replace('i-hit-', 'invalid-hit-'),
    old.replace(':1080', ':1080@example.org'), old.replace(':1080', '.invalid:1080'), 'http://jw.hitsz.edu.cn/']) {
    assert.equal(secureBenbuGatewayUrl(url), url);
  }
});

test('signing out of Benbu clears its HTTPS application and VPN sessions without touching shared identity', async () => {
  const h = setup();
  const { EasWebLoginState } = h.load('feature/eas/webLogin/EasWebLoginState.ets');
  await EasWebLoginState.clear('BENBU');
  const { cookieWrites, clearedOrigins } = h.state;
  assert.equal(h.state.resetStorage + h.state.resetCookies + h.state.allReads, 0);
  assert.equal(h.state.cookiesSaved, true);
  for (const origin of [h.urls.JWTS_BASE, h.urls.BENBU_BASE, h.urls.GRADUATE_BASE, h.urls.GRADUATE_COURSE_BASE,
    h.urls.SJJX_BASE, h.urls.EELABINFO_URL, 'https://vpn.hit.edu.cn', 'https://ivpn.hit.edu.cn']) {
    assert.ok(clearedOrigins.includes(origin));
    for (const key of ['JSESSIONID', 'HIT']) {
      assert.ok(cookieWrites.some(w => w.url === origin + '/' && w.cookie.startsWith(key + '=; Path=/;')));
    }
  }
  assert.ok(cookieWrites.some(w => w.cookie.includes('Path=/yjsgl;')));
  for (const w of cookieWrites) {
    assert.match(w.cookie, /Max-Age=0; Secure; HttpOnly/);
    assert.equal(w.incognito, false);
    assert.equal(w.httpOnly, true);
    assert.match(new URL(w.url).hostname, /(^|\.)i?vpn\.hit\.edu\.cn$/);
  }
  assert.ok(clearedOrigins.every(origin => cookieWrites.some(w => w.url === origin + '/')));
  for (const campus of ['SHENZHEN', 'WEIHAI']) await EasWebLoginState.clear(campus);
  assert.equal(h.state.resetCookies, 2);
  assert.equal(h.state.resetStorage, 2);
});

test('Benbu recognizes the new VPN gateway without accepting lookalike or other-campus hosts', () => {
  const h = setup();
  const { isIvpnRedirectPage } = h.load('feature/eas/webLogin/EasWebLoginProbe.ets');
  for (const host of ['vpn.hit.edu.cn', 'ivpn.hit.edu.cn']) {
    assert.equal(isIvpnRedirectPage('https://' + host + '/login', 'BENBU'), true);
    assert.equal(isIvpnRedirectPage('https://' + host + '/login', 'WEIHAI'), false);
    assert.equal(isIvpnRedirectPage('https://' + host + '.evil.example/login', 'BENBU'), false);
  }
});

test('Benbu opens the appropriate teaching system only from a trusted home, never signs in on portal cookies', async () => {
  for (const type of ['1', '2']) {
    const h = setup();
    const home = h.urls.BENBU_LOGIN;
    h.state.cookie = 'JSESSIONID=portal; HIT=portal';
    h.ctrl.start('BENBU', type);
    for (const url of [home.replace('https:', 'http:'), home.replace(':1080', ':8080'),
      home.replace(':1080', '.invalid:1080'), home.replace('/home/', '/shortcut.html'),
      home + '#/login', home + '#/mfa', h.urls.BENBU_BASE + '/error']) {
      await h.page(url);
    }
    assert.deepEqual(h.state.navigations, []);
    await h.page(home.slice(0, -1) + '?lang=zh');
    assert.deepEqual(h.state.navigations, [type === '2' ? h.urls.BENBU_GRADUATE_JWTS : h.urls.BENBU_JWTS]);
    assert.equal(h.state.reads, 0);
    assert.equal(h.state.requests, 0);
    assert.equal(h.state.finished.length, 0);
  }
});

test('Benbu resumes only once on a connected VPN route, leaving login, MFA and intermediate routes alone', async () => {
  const h = setup();
  const { isConnectedBenbuVpnPage, isPortalHomePage } = h.load('feature/eas/webLogin/EasWebLoginProbe.ets');
  for (const host of ['vpn.hit.edu.cn', 'ivpn.hit.edu.cn:443']) {
    const base = 'https://' + host + '/portal/';
    h.ctrl.start('BENBU', '1');
    for (const path of ['', '#/login', '#/mfa', 'index#/login', 'shortcut.html', 'shortcut.html#/service',
      '#/service/other', 'index#/verify', '#/unknown']) await h.page(base + path);
    assert.deepEqual(h.state.navigations, []);
    for (const path of ['#/service', 'index', 'index#/service', '#/user_info?tab=2']) {
      assert.equal(isConnectedBenbuVpnPage(base + path), true);
      await h.page(base + path);
    }
    assert.deepEqual(h.state.navigations, [h.urls.BENBU_JWTS]);
    assert.equal(h.state.reads, 0);
    h.state.navigations.length = 0;
  }
  for (const host of ['vpn.hit.edu.cn:1080', 'ivpn.hit.edu.cn.invalid', 'user@vpn.hit.edu.cn']) {
    assert.equal(isConnectedBenbuVpnPage('https://' + host + '/portal/#/service'), false);
  }
  assert.equal(isPortalHomePage('https://i-hit-edu-cn.ivpn.hit.edu.cn:1080/portal/home/', 'BENBU'), true);
});

test('Benbu never uses a portal session ID as a teaching session and prefers the scoped teaching cookie', async () => {
  const h = setup();
  let ready = false;
  h.state.fetchCookie = async url => url.startsWith(h.urls.BENBU_BASE) ? 'JSESSIONID=portal; HIT=gateway' :
    !ready ? '' : url.endsWith('/kbcx/queryGrkb') ? 'JSESSIONID=scoped' : 'JSESSIONID=other';
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  assert.equal(h.state.requests, 0);
  ready = true;
  await h.page(h.urls.JWTS_BASE + '/index');
  assert.match(h.state.benbuRequest.options.header.Cookie, /JSESSIONID=scoped/);
  assert.doesNotMatch(h.state.benbuRequest.options.header.Cookie, /portal|other/);
  assert.match(h.state.benbuRequest.options.header.Cookie, /HIT=gateway/);
});

function benbuLoginPage(h, type = '1') {
  const { EasLoginPage } = h.load('feature/eas/webLogin/EasLoginPage.ets');
  const page = new EasLoginPage();
  page.campusCode = 'BENBU';
  page.studentType = type;
  page.aboutToAppear();
  page.loginController.attachWeb(h.web);
  page.loginController.start('BENBU', type);
  page.watchPageLoad(page.initialUrl);
  return page;
}

test('Benbu page callbacks require current query parameters and use the latest fragment', () => {
  const h = setup();
  const page = benbuLoginPage(h, '2');
  const base = 'https://ivpn.hit.edu.cn/portal/?step=';
  h.state.currentUrl = base + '2#/login';
  page.pageEnded(base + '1#/service');
  page.pageLoadFinished(base + '1');
  assert.equal(page.webReady, false);
  page.pageEnded(base + '2#/service');
  assert.equal(page.webReady, true);
  assert.equal(page.onBenbuPortal, false);
  assert.deepEqual(h.state.navigations, []);
  h.state.currentUrl = base + '2#/service';
  page.pageLoadFinished(base + '2');
  assert.equal(page.onBenbuPortal, true);
  assert.deepEqual(h.state.navigations, [h.urls.BENBU_GRADUATE_JWTS]);
});

test('Benbu main-frame failure blocks completion and retries the fixed portal without replaying callbacks or clearing login', async () => {
  const h = setup();
  const page = benbuLoginPage(h);
  const callback = h.urls.BENBU_LOGIN + '?ticket=one-time';
  h.state.currentUrl = callback;
  page.watchPageLoad(callback);
  page.benbuLoadError(callback, false);
  page.benbuLoadError(h.urls.BENBU_LOGIN + '?ticket=old', true);
  assert.equal(page.benbuPageFailed, false);
  page.benbuLoadError(callback, true);
  assert.equal(page.benbuPageFailed, true);
  page.pageEnded(callback);
  page.pageLoadFinished(callback);
  await h.tick(21000);
  assert.deepEqual(h.state.navigations, []);
  assert.equal(h.state.requests, 0);
  page.refreshLogin();
  assert.equal(page.errorText, '');
  assert.deepEqual(h.state.navigations, [h.urls.BENBU_LOGIN]);
  assert.equal(h.state.resetCookies + h.state.resetStorage, 0);
  // ArkWeb may still report the failed callback before onPageBegin of the retry.
  page.pageEnded(callback);
  page.pageLoadFinished(callback);
  page.benbuLoadError(callback, true);
  assert.equal(page.benbuPageFailed, false);
  assert.equal(h.state.navigations.length, 1);
  h.state.currentUrl = h.urls.BENBU_LOGIN;
  page.watchPageLoad(h.state.currentUrl);
  page.loginController.notifyPageBegin(h.state.currentUrl);
  page.pageEnded(callback);
  assert.equal(h.state.navigations.length, 1);
  page.pageEnded(h.state.currentUrl);
  assert.deepEqual(h.state.navigations, [h.urls.BENBU_LOGIN, h.urls.BENBU_JWTS]);
});

test('Benbu timeout stops login and a current main-frame failure cancels pending teaching verification', async () => {
  const h = setup();
  const page = benbuLoginPage(h);
  await h.tick(20001);
  assert.equal(page.benbuPageFailed, true);
  page.refreshLogin();
  h.state.currentUrl = h.urls.BENBU_JWTS;
  page.watchPageLoad(h.state.currentUrl);
  page.loginController.notifyPageBegin(h.state.currentUrl);
  h.state.cookie = 'JSESSIONID=teaching; HIT=gateway';
  let resolve;
  h.state.benbuResponse = () => new Promise(done => { resolve = done; });
  page.pageEnded(h.urls.BENBU_JWTS);
  await flush();
  assert.equal(h.state.benbuRequests, 1);
  page.benbuLoadError(h.urls.BENBU_JWTS, true);
  resolve({ responseCode: 200, result: '<select name="xnxq"><option value="2026-20271">秋</option></select>' });
  await h.tick(30000);
  assert.deepEqual(h.state.navigations, [h.urls.BENBU_LOGIN]);
  assert.equal(page.loginCompleted, false);
});

test('Weihai campus probe accepts a school redirect without sending cookies or following it', async () => {
  const h = setup();
  const { resolveEasLoginRoute } = h.load('feature/eas/webLogin/EasLoginRoute.ets');
  h.state.cookie = 'JSESSIONID=prior-session';
  h.state.onHttp = () => ({ responseCode: 302, header: { Location: 'https://ids.hitwh.edu.cn/authserver/login' } });
  const route = await resolveEasLoginRoute('WEIHAI', '1');
  assert.equal(route.loginUrl, h.urls.WEIHAI_DIRECT_BASE + '/loginCAS');
  assert.equal(h.state.httpCalls.length, 1);
  const { options } = h.state.httpCalls[0];
  assert.equal(options.method, 'GET');
  assert.equal(options.header.Cookie, undefined);
  assert.equal(options.maxRedirects, 0);
  assert.equal(options.usingCache, false);
  await resolveEasLoginRoute('BENBU', '2');
  assert.equal(h.state.httpCalls.length, 1);
});

test('Shenzhen probes the teaching host without credentials, falls back on timeout, and accepts a CAS redirect', async () => {
  const h = setup();
  const { resolveEasLoginRoute } = h.load('feature/eas/webLogin/EasLoginRoute.ets');
  const direct = h.urls.SHENZHEN_DIRECT_BASE + '/authentication/main';
  h.state.onHttp = () => ({ responseCode: 302, header: { Location: 'https://ids.hit.edu.cn/authserver/login' } });
  assert.equal((await resolveEasLoginRoute('SHENZHEN', '1')).loginUrl, direct);
  const [{ url, options }] = h.state.httpCalls;
  assert.equal(url, direct);
  assert.equal(options.method, 'GET');
  assert.equal(options.autoRedirect, false);
  assert.equal(options.header.Cookie, undefined);
  for (const host of ['ids-hit-edu-cn-s.hitsz.edu.cn:443', 'ids-hit-edu-cn-s.hitsz.edu.cn.example.org']) {
    h.state.onHttp = () => ({ responseCode: 302, header: { Location: 'https://' + host + '/authserver/login' } });
    assert.equal((await resolveEasLoginRoute('SHENZHEN', '1')).loginUrl,
      host.endsWith(':443') ? direct : h.urls.SHENZHEN_JWTS);
  }
  h.state.onHttp = () => ({ responseCode: 200, result: '<title>Sign in to Wi-Fi</title>' });
  assert.equal((await resolveEasLoginRoute('SHENZHEN', '1')).loginUrl, h.urls.SHENZHEN_JWTS);
  h.state.onHttp = () => new Promise(() => {});
  const pending = resolveEasLoginRoute('SHENZHEN', '1');
  await h.tick(2000);
  assert.equal((await pending).loginUrl, h.urls.SHENZHEN_JWTS);
});

test('Shenzhen falls back to WebVPN if direct loading stalls, and keeps CAS or MFA on its current route', async () => {
  const h = setup();
  h.state.onHttp = () => ({ responseCode: 302, header: { Location: 'http://jw.hitsz.edu.cn/authentication/require' } });
  const direct = h.urls.SHENZHEN_DIRECT_BASE + '/authentication/main';
  for (const loading of [direct, 'https://ids.hit.edu.cn/authserver/login', 'https://ids.hit.edu.cn/authserver/reAuthCheck/index']) {
    const page = loginPage(h, 'SHENZHEN');
    await flush();
    assert.equal(page.initialUrl, direct);
    page.watchPageLoad(loading);
    await h.tick(20000);
    const expected = loading === direct ? h.urls.SHENZHEN_PROXY_BASE : h.urls.SHENZHEN_DIRECT_BASE;
    assert.equal(page.config.dataBaseUrl, expected);
    deactivatePage(page);
  }
  assert.deepEqual(h.state.navigations.filter(url => url === h.urls.SHENZHEN_JWTS), [h.urls.SHENZHEN_JWTS]);
});

test('Weihai still falls back to WebVPN when its direct login stalls on CAS', async () => {
  const h = setup();
  const cas = 'https://ids.hitwh.edu.cn/authserver/login';
  h.state.onHttp = () => ({ responseCode: 302, header: { Location: cas } });
  const page = loginPage(h, 'WEIHAI');
  await flush();
  assert.equal(page.config.dataBaseUrl, h.urls.WEIHAI_DIRECT_BASE);
  page.watchPageLoad(cas);
  await h.tick(20000);
  assert.equal(page.config.dataBaseUrl, h.urls.WEIHAI_EAS_PREFIX);
  assert.ok(h.state.navigations.includes(h.urls.WEIHAI_LOGIN));
  deactivatePage(page);
});

test('Weihai portal account error after CAS tries the VPN teaching entry once, then stops', async () => {
  for (const direct of [true, false]) {
    const h = setup();
    h.state.onHttp = () => ({ responseCode: direct ? 302 : 503,
      header: { Location: 'https://ids.hitwh.edu.cn/authserver/login' } });
    const page = loginPage(h);
    await flush();
    page.firstPageLoaded = true;
    const error = 'https://i.hitwh.edu.cn/common/nouserinsys?test=1';
    page.watchPageLoad(error);
    page.pageEnded(error);
    assert.equal(page.config.dataBaseUrl, h.urls.WEIHAI_EAS_PREFIX);
    assert.deepEqual(h.state.navigations, [h.urls.WEIHAI_EAS_PREFIX + '/loginCAS']);
    page.watchPageLoad(error);
    page.pageEnded(error);
    assert.match(page.errorText, /未查询到当前用户/);
    assert.equal(h.state.navigations.length, 1);
    assert.equal(page.loginCompleted, false);
    deactivatePage(page);
  }
});

test('Weihai campus probe falls back to WebVPN on captive portal responses and on timeout', async () => {
  const h = setup();
  const { resolveEasLoginRoute } = h.load('feature/eas/webLogin/EasLoginRoute.ets');
  h.state.onHttp = () => ({ responseCode: 302, header: { location: 'https://ids.hitwh.edu.cn.example/authserver/login' } });
  assert.equal((await resolveEasLoginRoute('WEIHAI', '1')).loginUrl, h.urls.WEIHAI_LOGIN);
  h.state.onHttp = () => new Promise(() => {});
  const pending = resolveEasLoginRoute('WEIHAI', '2');
  await h.tick(2000);
  const graduate = await pending;
  assert.equal(graduate.jwtsUrl, h.urls.WEIHAI_GRADUATE_VPN_BASE + '/cas');
  assert.equal(graduate.loginUrl, h.urls.WEIHAI_LOGIN);
});

test('Weihai undergraduate direct login verifies the teaching session and uses that route for data', async () => {
  const h = setup();
  const { easWebLoginConfigFor } = h.load('feature/eas/webLogin/EasWebLoginConfig.ets');
  const { EasApiClient, EasApiClientOptions } = h.load('feature/eas/EasApiClient.ets');
  const base = h.urls.WEIHAI_DIRECT_BASE;
  const cfg = easWebLoginConfigFor('WEIHAI', '1', true);
  h.state.cookie = 'JSESSIONID=direct-session';
  h.ctrl.start('WEIHAI', '1', cfg);
  await h.page(cfg.loginUrl);
  assert.equal(h.state.finished.length, 0);
  await h.page(base + '/index');
  assert.equal(h.state.exchanges, 0);
  assert.equal(h.state.finished[0].webBaseUrl, base);
  assert.equal(h.state.httpCalls[0].url, base + '/kbcx/queryGrkb');
  const verify = h.state.httpCalls[0].options;
  assert.equal(verify.maxRedirects, 0);
  assert.equal(verify.usingCache, false);
  assert.equal(verify.header.Cookie, h.state.cookie);
  const options = new EasApiClientOptions();
  options.weihaiRefererPath = '/emptyClassroom/queryEmptyClassRoom';
  await new EasApiClient().request(h.state.finished[0], easWebLoginConfigFor('WEIHAI', '1'),
    '/kjscx/queryJxlListBySjid?vpn-12-o1-jwts.hitwh.edu.cn', options);
  const last = h.state.httpCalls.at(-1);
  assert.equal(last.url, base + '/kjscx/queryJxlListBySjid');
  assert.equal(last.options.header.Referer, base + options.weihaiRefererPath);
  assert.equal(last.options.header.Cookie, h.state.cookie);
  h.ctrl.stop();
});

for (const direct of [false, true]) {
  const route = direct ? 'direct' : 'WebVPN';
  test(`Weihai graduate ${route} login finishes only after the graduate profile is verified`, async () => {
    const h = setup();
    const { easWebLoginConfigFor, EasUserAgent } = h.load('feature/eas/webLogin/EasWebLoginConfig.ets');
    const cfg = easWebLoginConfigFor('WEIHAI', '2', direct);
    h.state.cookie = direct ? 'JSESSIONID=graduate-session' : 'wengine_vpn_ticketwebvpn_hitwh_edu_cn=vpn-session';
    const profile = { pylx: '1', sfxs: '1', rolecode: ['02'], yhdm: 'student', xm: '示例学生' };
    h.state.onHttp = url => url.includes('/user/me') ? { responseCode: 200, result: JSON.stringify(profile) } : undefined;
    h.ctrl.start('WEIHAI', '2', cfg);
    await h.page(cfg.loginUrl);
    if (!direct) assert.ok(h.state.navigations.includes(cfg.jwtsUrl));
    await h.page('https://ids.hitwh.edu.cn/authserver/login');
    assert.equal(h.state.userAgents.at(-1), 'test UA');
    assert.equal(h.state.httpCalls.length, 0);
    const landing = cfg.dataBaseUrl + (direct ? '/xtgl/index_initMenu.html' : '/authentication/main');
    await h.page(landing);
    assert.equal(h.state.finished.length, 0);
    profile.pylx = '2';
    await h.tick(1000);
    assert.equal(h.state.userAgents.at(-1), EasUserAgent.SHENZHEN_DESKTOP);
    assert.equal(h.state.exchanges, 0);
    assert.equal(h.state.finished[0].stuId, 'student');
    assert.equal(h.state.finished[0].getStudentType(), '2');
    assert.equal(h.state.finished[0].webBaseUrl, cfg.dataBaseUrl);
    const { url, options } = h.state.httpCalls.at(-1);
    assert.equal(url, cfg.dataBaseUrl + '/user/me' + (direct ? '' : '?vpn-12-o2-yjsgl.hitwh.edu.cn'));
    assert.equal(options.method, 'POST');
    assert.equal(options.header.RoleCode, '02');
    h.ctrl.stop();
  });
}

test('Weihai graduate imports the selected term with campus-local periods and the authoritative weekday', async () => {
  const h = setup();
  const { WeihaiGraduateTimetable } = h.load('feature/eas/data/WeihaiGraduateTimetable.ets');
  const { EasSession } = h.load('feature/eas/EasSession.ets');
  const session = new EasSession();
  session.campus = 'WEIHAI';
  session.setStudentType('2');
  const moduleTerm = { p_dqxn: '2027-2028', p_dqxq: '2', p_dqxnxq: '2027-20282' };
  const term = { XN: '2026-2027', XQ: '1', XQMC: '秋季', XNXQ: '2026-20271' };
  const bits = Array.from({ length: 34 }, (_, i) => [2, 9, 33].includes(i) ? '1' : '0').join('');
  const selection = {
    kbjclist: [
      { XN: term.XN, XQ: term.XQ, XJ: 2, KSSJ: '8:55', JSSJ: '09:45:00' },
      { XN: term.XN, XQ: term.XQ, XJ: 1, KSSJ: '2024-11-01T00:00:00.000+00:00', JSSJ: '2024-11-01T00:50:00Z' }
    ],
    yxkcList: [{ rwh: 'sample-task', kcdm: 'TEST01', kcmc: '测试课程' }]
  };
  const bodies = new Map([
    ['/component/querydangqianxnxq', JSON.stringify(term)],
    ['/component/queryxnxqdata', JSON.stringify([{ XN: '2027-2028', XQ: '2' }, term])],
    ['/Xiaoli/queryMonthList', JSON.stringify({ xlList: [{ XNXQ: term.XNXQ, ZC: 2, RQ: '2026-09-08' }] })],
    ['/xszykb/querykbsffb', '1'],
    ['/xszykb/queryxszykbzong', JSON.stringify([
      { KEY: 'bz' }, { RWH: 'sample-task', KEY: 'xq2_jc3', XQJ: 5, KSJC: 1, JSJC: 2,
        ZC: bits, SKSJ: '测试课程<br>【示例老师】<br>【2-9周】【示例教室】' }
    ])],
    ['/Xsxk/query/2', ["var p_pylx = '2'", "var p_sfgldjr = '0'", "var p_sfredis = '0'", "var p_sfsyxkgwc = '0'"].join(';')],
    ['/Xsxk/queryXkdqXnxq', JSON.stringify(moduleTerm)],
    ['/Xsxk/queryYxkc', JSON.stringify(selection)]
  ]);
  const timetable = new WeihaiGraduateTimetable({
    async request(_session, cfg, path, options) {
      assert.equal(cfg.studentType, '2');
      assert.equal(options.extraHeaders.get('RoleCode'), '02');
      if (path === '/Xsxk/queryYxkc') {
        const fields = new URLSearchParams(options.body);
        assert.equal(fields.get('p_dqxnxq'), moduleTerm.p_dqxnxq);
        assert.equal(fields.get('p_xnxq'), term.XNXQ);
      }
      assert.ok(bodies.has(path), path);
      return { statusCode: 200, body: bodies.get(path) };
    }
  });
  const [current, other] = await timetable.terms(session);
  assert.equal(current.isCurrent, true);
  assert.equal(other.isCurrent, false);
  assert.equal(await timetable.startDate(session, current), new Date(2026, 7, 31).getTime());
  const [course] = await timetable.courses(session, current);
  assert.equal(course.dayOfWeek, 2);
  assert.equal(course.name, '测试课程');
  assert.equal(course.teacher, '示例老师');
  assert.equal(course.classroom, '示例教室');
  assert.deepEqual(course.weekNumbers, [2, 9, 33]);
  const periods = await timetable.schedule(session, current);
  assert.deepEqual(periods.map(period => period.toString()), ['8:00-8:50', '8:55-9:45']);
  bodies.set('/xszykb/querykbsffb', '2');
  await assert.rejects(timetable.courses(session, current), /课程评价/);
});

test('returning from authentication to the portal opens EAS again instead of keeping the old navigation latch', async () => {
  const { ctrl, state, urls, page } = setup();
  ctrl.start('WEIHAI', '1');
  await page(urls.WEIHAI_LOGIN);
  await page('https://ids.hitwh.edu.cn/authserver/login');
  await page(urls.WEIHAI_LOGIN);
  assert.equal(state.navigations.filter(url => url === urls.WEIHAI_JWTS).length, 2);
  ctrl.stop();
});

test('stale cookies on a login intermediary cannot finish authentication', async () => {
  const { ctrl, state, urls, page, tick } = setup();
  state.cookie = 'wengine_vpn_ticket_test=old-ticket; JSESSIONID=old-session';
  state.verificationStatus = 401;
  ctrl.start('WEIHAI', '1');
  await page(urls.WEIHAI_JWTS);
  await tick(600);
  assert.equal(state.finished.length, 0);
  assert.equal(state.exchanges, 1);
  ctrl.stop();
});

test('cookie probes never use synchronous reads on the UI thread', async () => {
  const { ctrl, state, urls, page } = setup();
  ctrl.start('WEIHAI', '1');
  await page(urls.WEIHAI_EAS_PREFIX + '/kbcx/queryGrkb');
  assert.equal(state.syncReads, 0);
  assert.ok(state.reads > 0);
  ctrl.stop();
});

test('school login uses the actual Web with no native credential fields or prefill bridge', () => {
  const login = fs.readFileSync(path.join(root, 'feature/eas/webLogin/EasLoginPage.ets'), 'utf8');
  assert.match(login, /Web\(\{ src: this\.initialUrl, controller: this\.webController \}\)/);
  assert.doesNotMatch(login, /TextInput|fillCredentials|EasLocalDataConfirmation|DemoAccount|\.opacity\(0\)/);
  assert.match(login, /\.onConsole\(\(\) => true\)/);
  assert.match(login, /\.javaScriptAccess\(true\)/);
  assert.match(login, /\.onPageEnd\(/);
  assert.match(login, /\.onLoadFinished\(/);
});

for (const api of [26, 27]) {
  for (const campus of ['BENBU', 'WEIHAI', 'SHENZHEN']) {
    test(`${campus} API ${api}: controller waits for school verification and only its successful redirect completes login`, async () => {
      const h = setup(api);
      const { ctrl, state, urls, page, tick } = h;
      const authBase = campus === 'BENBU' ? 'https://ids.hit.edu.cn' :
        campus === 'WEIHAI' ? 'https://webvpn.hitwh.edu.cn' : 'https://authserver.hitsz.edu.cn';
      const easBase = campus === 'BENBU' ? urls.JWTS_BASE :
        campus === 'WEIHAI' ? urls.WEIHAI_EAS_PREFIX : urls.SHENZHEN_PROXY_BASE;
      state.cookie = 'JSESSIONID=stale; route=old-route; HIT=old; wengine_vpn_ticket_test=old';
      ctrl.start(campus, '1');
      for (const base of [authBase, easBase]) {
        await page(base + '/authserver/login');
        await page(base + '/authserver/reAuthCheck/index');
        // A failed code / changed verification method can reload the same page.
        await page(base + '/authserver/reAuthCheck/index');
      }
      ctrl.notifyProgress(100);
      await tick(65000);
      assert.equal(state.finished.length, 0);
      assert.equal(state.requests, 0);
      assert.equal(state.reads, 0);
      assert.deepEqual(state.navigations, []);
      assert.deepEqual(state.errors, []);
      assert.equal(state.progress.at(-1), 100);
      // Shenzhen keeps only its existing mobile viewport fix, not form interception.
      for (const script of state.scripts) {
        assert.match(script, /hita-mfa-viewport-fix/);
        assert.doesNotMatch(script, /\.click\(|\.value\s*=|reAuthParams|querySelector.*input/);
      }

      state.cookie = 'JSESSIONID=current; route=current-route; HIT=gateway; wengine_vpn_ticket_test=ticket; SESSION=current';
      const destination = campus === 'BENBU' ? urls.BENBU_JWTS :
        campus === 'WEIHAI' ? urls.WEIHAI_JWTS : urls.SHENZHEN_DIRECT_BASE + '/student_index';
      await page(destination);
      if (campus === 'BENBU') await completeSjjxPage(h);
      await tick(10001);
      assert.equal(state.finished.length, 1);
      assert.equal(state.finished[0].isLogin(), true);
      assert.deepEqual(state.errors, []);
      ctrl.stop();
    });
  }
}

test('loading a verification page clears the page-load timeout without premature session checks', async () => {
  const h = setup();
  const page = loginPage(h);
  const url = 'https://webvpn.hitwh.edu.cn/authserver/reAuthCheck/index';
  page.watchPageLoad(url);
  assert.equal(page.webReady, false);
  page.pageEnded(url);
  await h.tick(20000);
  assert.equal(page.webReady, true);
  assert.equal(page.errorText, '');
  assert.equal(page.pageLoadTimer, -1);
  assert.equal(h.state.scripts.length, 0);
  page.aboutToDisappear();
});

test('authentication/portal redirect loops stop with a recovery message', async () => {
  const { ctrl, state, urls, page } = setup();
  ctrl.start('WEIHAI', '1');
  for (let i = 0; i < 5; i++) {
    await page('https://ids.hitwh.edu.cn/authserver/login');
    await page(urls.WEIHAI_LOGIN);
  }
  assert.equal(state.navigations.length, 3);
  assert.ok(state.errors.some(error => error.includes('重置')));
  ctrl.stop();
});

test('duplicate page-end events run one cookie exchange and finish once', async () => {
  const { ctrl, state, urls } = setup();
  state.cookie = 'wengine_vpn_ticket_test=ticket; JSESSIONID=session';
  ctrl.start('WEIHAI', '1');
  const url = urls.WEIHAI_EAS_PREFIX + '/kbcx/queryGrkb';
  ctrl.notifyPageBegin(url);
  ctrl.notifyPageEnd(url);
  ctrl.notifyPageEnd(url);
  await flush();
  assert.equal(state.exchanges, 1);
  assert.equal(state.requests, 3);
  assert.deepEqual(state.httpCalls.slice(1).map(call => call.url),
    [url, urls.WEIHAI_EAS_PREFIX + '/xswhxx/queryXswhxx']);
  assert.equal(state.finished.length, 1);
});

test('slow cookie reads do not block cancellation or finish a later login', async () => {
  const { ctrl, state, urls, tick } = setup();
  const pending = [];
  state.fetchCookie = () => new Promise(resolve => pending.push(resolve));
  ctrl.start('WEIHAI', '1');
  const url = urls.WEIHAI_EAS_PREFIX + '/index';
  ctrl.notifyPageBegin(url);
  ctrl.notifyPageEnd(url);
  assert.ok(pending.length > 0);
  ctrl.stop();
  ctrl.start('BENBU', '1');
  pending.forEach(resolve => resolve('wengine_vpn_ticket_test=ticket; JSESSIONID=old'));
  await tick(4000);
  assert.equal(state.finished.length, 0);
  assert.equal(state.requests, 0);
  assert.equal(state.syncReads, 0);
  ctrl.stop();
});

test('Weihai VPN-only browser cookies exchange the server-side session before validating EAS', async () => {
  const { ctrl, state, urls, page } = setup();
  state.cookie = 'wengine_vpn_ticket_test=ticket';
  ctrl.start('WEIHAI', '1');
  await page(urls.WEIHAI_JWTS);
  assert.equal(state.exchanges, 1);
  assert.equal(state.requests, 3);
  assert.equal(state.httpCalls[2].url, urls.WEIHAI_EAS_PREFIX + '/xswhxx/queryXswhxx');
  assert.equal(state.finished.length, 1);
  assert.equal(state.finished[0].webCookies.get('JSESSIONID'), 'inner-session');
});

test('quoted cookie responses are decoded and a verified VPN-only session remains usable', async () => {
  for (const result of ['"JSESSIONID=quoted-session"', '']) {
    const { ctrl, state, urls, page } = setup();
    state.cookie = 'wengine_vpn_ticket_test=ticket';
    state.httpResponse = async () => ({ responseCode: 200, result });
    ctrl.start('WEIHAI', '1');
    await page(urls.WEIHAI_JWTS);
    assert.equal(state.finished.length, 1);
    assert.equal(state.finished[0].isLogin(), true);
    if (result) assert.equal(state.finished[0].webCookies.get('JSESSIONID'), 'quoted-session');
  }
});

test('gateway success or stale inner cookies without an authenticated timetable never finishes login', async () => {
  const { ctrl, state, urls, page, tick } = setup();
  state.cookie = 'wengine_vpn_ticket_test=ticket';
  state.verificationBody = '<form action="/login"><input name="password"></form>';
  ctrl.start('WEIHAI', '1');
  await page(urls.WEIHAI_JWTS);
  await tick(4000);
  assert.equal(state.exchanges, 3);
  assert.equal(state.finished.length, 0);
  assert.ok(state.errors.some(error => error.includes('教务会话尚未就绪')));
  ctrl.stop();
});

test('never-settling cookie and JavaScript operations time out asynchronously', async () => {
  const { state, load, web, tick } = setup();
  state.fetchCookie = () => new Promise(() => {});
  web.runJavaScript = () => new Promise(() => {});
  const { EasWebLoginController } = load('feature/eas/webLogin/EasWebLoginController.ets');
  const cookie = EasWebLoginController.tryFetchCookie('https://webvpn.hitwh.edu.cn/');
  const script = EasWebLoginController.runJs(web, 'test');
  await tick(5000);
  assert.equal(await cookie, '');
  assert.equal(await script, '');
  assert.equal(state.syncReads, 0);
});

test('late cookie exchange responses cannot complete a cancelled or restarted login', async () => {
  const { ctrl, state, urls, page } = setup();
  state.cookie = 'wengine_vpn_ticket_test=ticket; JSESSIONID=session';
  let resolve;
  state.httpResponse = () => new Promise(done => { resolve = done; });
  ctrl.start('WEIHAI', '1');
  await page(urls.WEIHAI_EAS_PREFIX + '/index');
  assert.equal(state.requests, 1);
  ctrl.stop();
  ctrl.start('SHENZHEN', '1');
  resolve({ responseCode: 200, result: 'JSESSIONID=old-inner' });
  await flush();
  assert.equal(state.finished.length, 0);
  ctrl.stop();
});

test('the active EAS host takes precedence over stale cookies from another probe URL', async () => {
  const { ctrl, state, urls, page } = setup();
  state.fetchCookie = url => Promise.resolve(url.startsWith(urls.SHENZHEN_DIRECT_BASE) ?
    'JSESSIONID=current; route=current-route; SESSION=current' : 'JSESSIONID=stale; route=stale-route; SESSION=stale');
  ctrl.start('SHENZHEN', '1');
  await page(urls.SHENZHEN_DIRECT_BASE + '/student_index');
  assert.equal(state.finished.length, 1);
  assert.equal(state.finished[0].webCookies.get('JSESSIONID'), 'current');
});

test('Shenzhen does not complete if the term probe fails or if the user returns to CAS mid-probe', async () => {
  const { ctrl, state, urls, page } = setup();
  const main = urls.SHENZHEN_DIRECT_BASE + '/student_index';
  state.cookie = 'SESSION=current';
  state.onHttp = url => url.includes('querydangqianxnxq') ? { responseCode: 200, result: '{"code":200}' } : undefined;
  ctrl.start('SHENZHEN', '1');
  await page(main);
  await flush();
  assert.equal(state.finished.length, 0);
  assert.match(state.errors.at(-1), /尚未就绪/);
  let release;
  state.onHttp = url => url.includes('querydangqianxnxq') ? new Promise(resolve => { release = resolve; }) : undefined;
  await page(main);
  await flush();
  await page('https://ids.hit.edu.cn/authserver/login');
  release({ responseCode: 200, result: '{"XN":"2026-2027","XQ":"1"}' });
  await flush();
  assert.equal(state.finished.length, 0);
});

test('Weihai reauthentication and unrelated sites cannot be success pages even with old cookies', () => {
  const { load, urls } = setup();
  const { isWeihaiAuthenticatedPage, logUrl } = load('feature/eas/webLogin/EasWebLoginProbe.ets');
  assert.equal(logUrl('http://jwts-hit-edu-cn.vpn.hit.edu.cn:1080/loginCAS;jsessionid=abc?ticket=ST-1#top'),
    'http://jwts-hit-edu-cn.vpn.hit.edu.cn:1080/loginCAS', 'logs never carry tickets or session ids');
  const cookies = new Map([['wengine_vpn_ticket_test', 'ticket'], ['JSESSIONID', 'session']]);
  for (const url of [urls.WEIHAI_JWTS, urls.WEIHAI_EAS_PREFIX + '/reAuth',
    'https://other.example/index', 'https://webvpn.hitwh.edu.cn/authserver/reAuthCheck/index']) {
    assert.equal(isWeihaiAuthenticatedPage(url, cookies), false, url);
  }
  assert.equal(isWeihaiAuthenticatedPage(urls.WEIHAI_EAS_PREFIX + '/index', cookies), true);
});

function loginPage(harness, campus = 'WEIHAI') {
  const { EasLoginPage } = harness.load('feature/eas/webLogin/EasLoginPage.ets');
  const page = new EasLoginPage();
  page.getUIContext = () => ({ getHostContext: () => ({}), getPromptAction: () => ({
    showDialog: async () => ({ index: 0 })
  }) });
  page.campusCode = campus;
  page.aboutToAppear();
  return page;
}

function deactivatePage(page) {
  page.active = false;
  page.onActiveChanged();
}

test('a verified web session is saved and reported only once', async () => {
  const h = setup();
  const { EasSessionStore } = h.load('feature/eas/EasSessionStore.ets');
  const store = EasSessionStore.getInstance();
  const saved = [];
  store.init = async () => {};
  store.save = async session => { saved.push(session); return true; };
  const page = loginPage(h);
  const completed = [];
  page.onLoggedIn = session => completed.push(session);
  const session = { campus: 'WEIHAI' };
  page.loginController.onFinished(session);
  page.loginController.onFinished(session);
  await flush();
  assert.deepEqual(saved, [session]);
  assert.deepEqual(completed, [session]);
  page.aboutToDisappear();
});

test('closing while a verified session initializes does not save or notify the closed page', async () => {
  const h = setup();
  const { EasSessionStore } = h.load('feature/eas/EasSessionStore.ets');
  const store = EasSessionStore.getInstance();
  let release;
  let saves = 0;
  let completions = 0;
  store.init = () => new Promise(resolve => { release = resolve; });
  store.save = async () => { saves++; return true; };
  const page = loginPage(h);
  page.onLoggedIn = () => { completions++; };
  page.loginController.onFinished({ fixture: true });
  deactivatePage(page);
  release();
  await flush();
  assert.equal(saves, 0);
  assert.equal(completions, 0);
  assert.equal(h.timers.size, 0);
});

test('a page-load timeout keeps the Web available for recovery', async () => {
  const h = setup();
  const page = loginPage(h);
  page.watchPageLoad(h.urls.WEIHAI_LOGIN);
  await h.tick(20000);
  assert.equal(page.webReady, true);
  assert.match(page.errorText, /重置/);
  page.aboutToDisappear();
  assert.equal(h.timers.size, 0);
});

test('recovery waits for a blank page before clearing only Web storage and restarting login', async () => {
  const h = setup();
  const page = loginPage(h);
  page.beginRecovery();
  assert.equal(h.state.resetCookies, 0);
  assert.equal(h.state.navigations.at(-1), 'about:blank');
  page.pageEnded(h.urls.WEIHAI_LOGIN);
  assert.equal(h.state.resetCookies, 0);
  page.pageEnded('about:blank');
  await flush();
  assert.equal(h.state.resetCookies, 1);
  assert.equal(h.state.resetStorage, 1);
  assert.equal(h.state.navigations.at(-1), h.urls.WEIHAI_LOGIN);
  assert.equal(page.recoveryBusy, false);
  const source = fs.readFileSync(path.join(root, 'feature/eas/webLogin/EasLoginPage.ets'), 'utf8');
  const reset = source.slice(source.indexOf('  private beginRecovery'), source.indexOf('  private updateWebNavigation'));
  assert.doesNotMatch(reset, /RdbHelper|\.clear\(|\.delete\(|EasSessionStore|preferences/);
  page.aboutToDisappear();
});

test('reset completion after closing the login window cannot reopen it', async () => {
  const h = setup();
  let resolve;
  h.state.clearCookies = () => new Promise(done => { resolve = done; });
  const page = loginPage(h);
  page.beginRecovery();
  page.pageEnded('about:blank');
  deactivatePage(page);
  resolve();
  await flush();
  assert.deepEqual(h.state.navigations, ['about:blank']);
  assert.equal(h.state.resetStorage, 0);
  assert.equal(h.timers.size, 0);
});

test('a hung reset times out without leaving the Web disabled forever', async () => {
  const h = setup();
  h.state.clearCookies = () => new Promise(() => {});
  const page = loginPage(h);
  page.beginRecovery();
  page.pageEnded('about:blank');
  await h.tick(15000);
  assert.equal(page.recoveryBusy, false);
  assert.equal(page.webReady, true);
  assert.match(page.errorText, /超时/);
  page.aboutToDisappear();
});

test('API 26 keeps partition-aware native reads and never enumerates the old cookie store', async () => {
  const h = setup(26);
  const { EasWebLoginController } = h.load('feature/eas/webLogin/EasWebLoginController.ets');
  const calls = [];
  h.state.fetchCookie = (...args) => { calls.push(args); return Promise.resolve(args.length === 3 ? 'ticket=partitioned' : 'sid=normal'); };
  assert.equal(await EasWebLoginController.tryFetchCookieWithPartitioned('https://jwts.hit.edu.cn/'), 'sid=normal; ticket=partitioned');
  assert.deepEqual(calls, [['https://jwts.hit.edu.cn/'], ['https://jwts.hit.edu.cn/', false, true]]);
  assert.equal(h.state.allReads, 0);
});

test('Benbu loginCAS can finish after the timetable endpoint verifies the current session', async () => {
  for (const api of [26, 27]) {
    const h = setup(api);
    h.state.cookie = 'JSESSIONID=current; HIT=gateway';
    h.ctrl.start('BENBU', '1');
    await h.page(h.urls.BENBU_JWTS);
    assert.equal(h.state.benbuRequests, 1);
    assert.equal(h.state.benbuRequest.url, 'https://jwts-hit-edu-cn.vpn.hit.edu.cn:1080/kbcx/queryGrkb');
    assert.equal(h.state.navigations.at(-1), h.urls.JWTS_BASE + '/loginsysj/loginSygl');
    await completeSjjxPage(h);
    assert.ok(h.state.navigations.some(url => url.startsWith(h.urls.EELABINFO_URL)));
    await h.tick(10001);
    assert.equal(h.state.finished.length, 1);
    assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'current');
    assert.equal(h.state.finished[0].getStudentType(), '1');
  }
});

test('Benbu delayed cookies on a non-login EAS page are retried even without auto-open', async () => {
  const h = setup();
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.JWTS_BASE + '/xs/main');
  h.state.cookie = 'JSESSIONID=late; HIT=gateway';
  await h.tick(600);
  assert.equal(h.state.benbuRequests, 1);
  await completeSjjxPage(h);
  await h.tick(10001);
  assert.equal(h.state.finished.length, 1);
});

test('Benbu verification can use a path-scoped JSESSIONID without a readable HIT cookie', async () => {
  const h = setup(26);
  h.state.fetchCookie = url => Promise.resolve(url.endsWith('/kbcx/queryGrkb') ? 'JSESSIONID=path-session' : '');
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.JWTS_BASE + '/index');
  assert.equal(h.state.benbuRequests, 1);
  assert.match(h.state.benbuRequest.options.header.Cookie, /JSESSIONID=path-session/);
  await completeSjjxPage(h);
  await h.tick(10001);
  assert.equal(h.state.finished.length, 1);
});

test('Benbu gateway or stale cookies without authenticated timetable data cannot finish', async () => {
  for (const response of [
    { responseCode: 200, result: '<html>统一认证登录</html>' },
    { responseCode: 401, result: '<select name="xnxq"><option value="2026-20271">秋季</option></select>' },
    { responseCode: 200, result: '<form><input type="password"><select name="xnxq"><option value="2026-20271">秋季</option></select></form>' }
  ]) {
    const h = setup();
    h.state.cookie = 'JSESSIONID=stale; HIT=stale';
    h.state.benbuResponse = async () => response;
    h.ctrl.start('BENBU', '1');
    await h.page(h.urls.JWTS_BASE + '/index');
    await h.tick(20000);
    assert.equal(h.state.finished.length, 0);
    assert.equal(h.state.navigations.length, 0);
    assert.equal(h.state.benbuRequests, 3);
    assert.ok(h.state.errors.some(error => error.includes('本部教务')));
  }
});

test('Benbu duplicate page completion does not run concurrent verification', async () => {
  const h = setup();
  let release;
  h.state.cookie = 'JSESSIONID=current; HIT=gateway';
  h.state.benbuResponse = () => new Promise(resolve => { release = resolve; });
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  h.ctrl.notifyPageEnd(h.urls.BENBU_JWTS);
  await flush();
  assert.equal(h.state.benbuRequests, 1);
  release({ responseCode: 200, result: '<select name="pageXnxq"><option value="2026-20271">秋季</option></select>' });
  await flush();
  await completeSjjxPage(h);
  await h.tick(10001);
  assert.equal(h.state.finished.length, 1);
});

test('Benbu verification timeout stays bounded and late results cannot finish a restarted login', async () => {
  const h = setup();
  let release;
  h.state.cookie = 'JSESSIONID=current; HIT=gateway';
  h.state.benbuResponse = () => new Promise(resolve => { release = resolve; });
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  await h.tick(32000);
  assert.equal(h.state.finished.length, 0);
  assert.equal(h.state.benbuRequests, 3);
  assert.ok(h.state.errors.length > 0);
  h.ctrl.stop();
  h.ctrl.start('BENBU', '1');
  release({ responseCode: 200, result: '<select name="xnxq"><option value="2026-20271">秋季</option></select>' });
  await flush();
  assert.equal(h.state.finished.length, 0);
  assert.equal(h.state.navigations.length, 0);
  h.ctrl.stop();
});

test('Benbu authentication, unrelated hosts and graduate pages never use undergraduate verification', async () => {
  for (const [type, url] of [
    ['1', 'https://ids.hit.edu.cn/authserver/login'],
    ['1', 'https://jwts-hit-edu-cn.vpn.hit.edu.cn:1080/authserver/reAuthCheck/'],
    ['1', 'https://jwts-hit-edu-cn.vpn.hit.edu.cn:8080/index'],
    ['1', 'http://jwts-hit-edu-cn.vpn.hit.edu.cn:1080/index'],
    ['1', 'http://jwts-hit-edu-cn.vpn.hit.edu.cn:1080/authserver/reAuthCheck/'],
    ['1', 'https://jwts-hit-edu-cn.vpn.hit.edu.cn.evil.example/index'],
    ['1', 'http://jwts-hit-edu-cn.ivpn.hit.edu.cn:1080/index'],
    ['1', 'https://unrelated.hit.edu.cn/index'],
    ['2', 'http://yjsgl-hit-edu-cn.vpn.hit.edu.cn:1080/xs/index']
  ]) {
    const h = setup();
    h.state.cookie = 'JSESSIONID=stale; HIT=stale';
    h.ctrl.start('BENBU', type);
    await h.page(url);
    await h.tick(16000);
    assert.equal(h.state.benbuRequests ?? 0, 0, url);
    assert.equal(h.state.finished.length, 0, url);
    h.ctrl.stop();
  }
});

test('Benbu main-frame completion accepts a verified current URL after in-page navigation only', async () => {
  const h = setup();
  const { EasLoginPage } = h.load('feature/eas/webLogin/EasLoginPage.ets');
  const page = new EasLoginPage();
  page.campusCode = 'BENBU';
  page.aboutToAppear();
  const completed = [];
  page.loginController.notifyPageEnd = url => completed.push(url);
  page.watchPageLoad(h.urls.BENBU_JWTS);
  h.state.currentUrl = h.urls.JWTS_BASE + '/index#/home';
  page.pageLoadFinished(h.state.currentUrl);
  assert.deepEqual(completed, [h.state.currentUrl]);
  assert.equal(page.webReady, true);
  page.pageLoadFinished(h.urls.BENBU_JWTS);
  assert.equal(completed.length, 1);
  page.aboutToDisappear();
  page.pageLoadFinished(h.state.currentUrl);
  assert.equal(completed.length, 1);
});

test('Benbu login resumes after a failed probe when a new authenticated page arrives', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=stale; HIT=gateway';
  h.state.benbuResponse = async () => ({ responseCode: 200, result: 'login required' });
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  await h.tick(2000);
  assert.equal(h.state.benbuRequests, 3);
  h.state.cookie = 'JSESSIONID=new; HIT=gateway';
  h.state.benbuResponse = async () => ({
    responseCode: 200, result: '<select name="xnxq"><option value="2026-20271">秋季</option></select>'
  });
  await h.page(h.urls.JWTS_BASE + '/index');
  await completeSjjxPage(h);
  await h.tick(10001);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'new');
});

test('Benbu completed verification cannot finish after navigation back to CAS', async () => {
  const h = setup();
  let release;
  h.state.cookie = 'JSESSIONID=current; HIT=gateway';
  h.state.benbuResponse = () => new Promise(resolve => { release = resolve; });
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  await h.page('https://ids.hit.edu.cn/authserver/login');
  release({ responseCode: 200, result: '<select name="xnxq"><option value="2026-20271">秋季</option></select>' });
  await h.tick(12000);
  assert.equal(h.state.finished.length, 0);
  assert.equal(h.state.navigations.length, 0);
  h.ctrl.stop();
});

test('Benbu graduate final page retries late cookies, verifies profile, and pre-bridges gcourse without undergrad flow', async () => {
  const h = setup();
  h.state.onHttp = url => {
    if (url.includes('/yjsgl/common/getXsJbxx')) {
      return {
        responseCode: 200,
        result: JSON.stringify({ isSuccess: true, module: { data: { XH: '25S001002', XM: '示例研究生' } } })
      };
    }
    return undefined;
  };
  h.ctrl.start('BENBU', '2');
  await h.page(h.urls.GRADUATE_BASE + '/xs/index');
  // Simulate RFC 6265 longest-path-first cookies: Path=/yjsgl JSESSIONID first, Path=/ stale JSESSIONID second
  h.state.fetchCookie = async url => {
    if (url.includes('gcourse-hit-edu-cn')) {
      return 'JSESSIONID=gcourse-live; sdp_user_token=graduate-token';
    }
    return 'JSESSIONID=yjsgl-live; JSESSIONID=root-stale; sdp_user_token=graduate-token; TWFID=vpn-twf';
  };
  await h.tick(600);
  assert.equal(h.state.benbuRequests ?? 0, 0);
  assert.equal(h.state.navigations.at(-1), h.urls.GRADUATE_BASE + '/yjsgl/outInterface/grkb');
  // VPN verify redirect during gcourse pre-bridge must NOT abort the bridge
  await h.page('https://ivpn.hit.edu.cn/controller/v1/public/verify?t=1');
  assert.equal(h.state.finished.length, 0);
  await h.page(h.urls.GRADUATE_COURSE_BASE + '/kbgl/queryxskbxsy');
  await h.tick(400);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].getStudentType(), '2');
  assert.equal(h.state.finished[0].stuId, '25S001002');
  assert.equal(h.state.finished[0].name, '示例研究生');
  assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'yjsgl-live');
  assert.equal(h.state.finished[0].gcourseCookies.get('JSESSIONID'), 'gcourse-live');
  assert.equal(h.state.finished[0].gcourseCookies.get('TWFID'), 'vpn-twf');
});

test('Benbu graduate finishes gcourse pre-bridge immediately on onPageBegin even if slow subresources delay onPageEnd', async () => {
  const h = setup();
  h.state.onHttp = url => url.includes('/yjsgl/common/getXsJbxx') ? {
    responseCode: 200,
    result: JSON.stringify({ isSuccess: true, module: { data: { XH: '25S001003', XM: '测试同学' } } })
  } : undefined;
  h.state.fetchCookie = async url => {
    if (url.includes('gcourse-hit-edu-cn')) {
      return 'JSESSIONID=gcourse-fast; sdp_user_token=grad-tok';
    }
    return 'JSESSIONID=yjsgl-fast; sdp_user_token=grad-tok';
  };
  h.ctrl.start('BENBU', '2');
  await h.page(h.urls.GRADUATE_BASE + '/xs/index');
  assert.equal(h.ctrl.inOptionalSteps(), true);
  // Only onPageBegin fires on gcourse (heavy timetable subresources still loading, no onPageEnd yet)
  h.state.currentUrl = h.urls.GRADUATE_COURSE_BASE + '/kbgl/queryxskbxsy';
  h.ctrl.notifyPageBegin(h.state.currentUrl);
  await h.tick(350);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].stuId, '25S001003');
  assert.equal(h.state.finished[0].gcourseCookies.get('JSESSIONID'), 'gcourse-fast');
});

test('Benbu ignores a late graduate course cookie probe after a redirect or an untrusted origin', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=yjsgl-ok; sdp_user_token=grad-tok';
  h.state.onHttp = url => url.includes('/yjsgl/common/getXsJbxx') ? {
    responseCode: 200,
    result: JSON.stringify({ isSuccess: true, module: { data: { XH: '25S009999', XM: '测试同学' } } })
  } : undefined;
  h.ctrl.start('BENBU', '2');
  await h.page(h.urls.GRADUATE_BASE + '/xs/index');
  const target = h.urls.GRADUATE_COURSE_BASE + '/kbgl/queryxskbxsy';
  const reads = h.state.reads;
  await h.page(target.replace('https:', 'http:'));
  await h.tick(400);
  await h.page(target.replace(':1080', ':8080'));
  await h.tick(400);
  await h.page(target);
  h.state.currentUrl = h.urls.GRADUATE_COURSE_BASE + '/to-welcome';
  await h.tick(450);
  assert.equal(h.state.reads, reads);
  assert.equal(h.state.finished.length, 0);
  assert.equal(h.ctrl.notifyLoadError('HTTP error', true), true);
  assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'yjsgl-ok');
  assert.equal(h.state.finished[0].gcourseCookies.size, 0);
});

test('Benbu graduate gcourse pre-bridge timeout or CAS redirect still finishes verified yjsgl session', async () => {
  for (const mode of ['timeout', 'cas', 'error']) {
    const h = setup();
    h.state.cookie = 'JSESSIONID=yjsgl-ok; sdp_user_token=grad-tok';
    h.state.onHttp = url => url.includes('/yjsgl/common/getXsJbxx') ? {
      responseCode: 200,
      result: JSON.stringify({ isSuccess: true, module: { data: { XH: '25S009999', XM: '测试同学' } } })
    } : undefined;
    h.ctrl.start('BENBU', '2');
    await h.page(h.urls.GRADUATE_BASE + '/xs/index');
    assert.equal(h.state.navigations.at(-1), h.urls.GRADUATE_BASE + '/yjsgl/outInterface/grkb');
    assert.equal(h.ctrl.inOptionalSteps(), true);
    if (mode === 'timeout') {
      await h.tick(10000);
    } else if (mode === 'cas') {
      await h.page('https://ids.hit.edu.cn/authserver/login');
    } else {
      assert.equal(h.ctrl.notifyLoadError('ERR_CONNECTION_RESET', true), true);
    }
    assert.equal(h.state.finished.length, 1);
    assert.equal(h.state.finished[0].stuId, '25S009999');
    assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'yjsgl-ok');
  }
});

test('Benbu graduate auto-navigates from modern Campus Portal paths (/portal/index, /new/index.html, mobile, i.hit.edu.cn) to yjsgl', async () => {
  const sample = setup();
  const base = sample.urls.BENBU_BASE;
  for (const portalUrl of [
    base + '/portal/home/',
    base + '/portal/index',
    base + '/portal/m/home',
    base + '/new/index.html',
    'http://i.hit.edu.cn/new/index.html'
  ]) {
    const t = setup();
    t.ctrl.start('BENBU', '2');
    await t.page(portalUrl);
    assert.equal(t.state.navigations.at(-1), t.urls.BENBU_GRADUATE_JWTS, portalUrl);
    t.ctrl.stop();
  }
});

test('Benbu successful EAS login survives optional laboratory navigation errors', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=current; HIT=gateway';
  h.web.loadUrl = () => { throw Error('optional laboratory site failed'); };
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].electronicExpToken, '');
});

async function completeSjjxPage(h) {
  await h.page(h.urls.SJJX_BASE + '/to-welcome');
  await h.tick(1000);
}

async function enterSjjx(h, cookie = 'JSESSIONID=lab; HIT=gateway') {
  h.state.cookie = 'JSESSIONID=teaching; HIT=gateway';
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  assert.equal(h.state.navigations.at(-1), h.urls.JWTS_BASE + '/loginsysj/loginSygl');
  h.state.cookie = cookie;
  await h.page(h.urls.SJJX_BASE + '/to-welcome');
}

test('Benbu WebView bridge saves a separate experiment session and supports repeated login', async () => {
  for (const api of [26, 27]) {
    const h = setup(api);
    for (const value of ['first-lab', 'second-lab']) {
      await enterSjjx(h, 'JSESSIONID=' + value + '; HIT=gateway');
      await h.tick(1000);
      assert.equal(h.state.navigations.at(-1), h.urls.EELABINFO_URL + '/api/cas/loginSuccess');
      await h.tick(10001);
      const s = h.state.finished.at(-1);
      assert.equal(s.webCookies.get('JSESSIONID'), 'teaching');
      assert.equal(s.sjjxCookies.get('JSESSIONID'), value);
      const { EasSession } = h.load('feature/eas/EasSession.ets');
      assert.equal(EasSession.decode(s.encode()).sjjxCookies.get('JSESSIONID'), value);
    }
    assert.equal(h.state.finished.length, 2);
  }
});

test('stopping the experiment bridge cancels its navigation and cookie timers', async () => {
  const h = setup();
  await enterSjjx(h);
  h.ctrl.stop();
  assert.equal(h.timers.size, 0);
  await h.tick(30000);
  assert.equal(h.state.finished.length, 0);
  assert.equal(h.state.navigations.some(url => url.startsWith(h.urls.EELABINFO_URL)), false);
});

test('a late experiment cookie read cannot alter a restarted login', async () => {
  const h = setup();
  await enterSjjx(h);
  let release;
  h.state.fetchCookie = () => new Promise(resolve => { release = resolve; });
  await h.tick(1000);
  assert.equal(typeof release, 'function');
  h.ctrl.start('WEIHAI', '1');
  const navigationCount = h.state.navigations.length;
  release('JSESSIONID=old-lab; HIT=old-gateway');
  await flush();
  assert.equal(h.state.navigations.length, navigationCount);
  assert.equal(h.ctrl.pendingSjjxCookies.size, 0);
  assert.equal(h.state.finished.length, 0);
  h.ctrl.stop();
});

test('experiment cookies are not reused when another campus logs in', async () => {
  const h = setup();
  await enterSjjx(h);
  await h.tick(11001);
  assert.equal(h.state.finished.length, 1);
  h.state.cookie = 'wengine_vpn_ticket_test=ticket; JSESSIONID=weihai';
  h.ctrl.start('WEIHAI', '1');
  await h.page(h.urls.WEIHAI_JWTS);
  await h.tick(10001);
  assert.equal(h.state.finished.length, 2);
  assert.equal(h.state.finished[1].sjjxCookies.size, 0);
});

test('a stalled experiment bridge remains optional and completes the verified teaching login', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=teaching; HIT=gateway';
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  await h.tick(4000);
  assert.equal(h.state.navigations.at(-1), h.urls.EELABINFO_URL + '/api/cas/loginSuccess');
  await h.tick(4001);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'teaching');
  assert.equal(h.state.finished[0].sjjxCookies.size, 0);
});

test('an experiment cookie read arriving after the bridge timeout cannot change its result', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=teaching; HIT=gateway';
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  await h.tick(2900);
  let release;
  h.state.fetchCookie = () => new Promise(resolve => { release = resolve; });
  await h.page(h.urls.SJJX_BASE + '/to-welcome');
  await h.tick(1000);
  await h.tick(100);
  assert.equal(h.state.navigations.at(-1), h.urls.EELABINFO_URL + '/api/cas/loginSuccess');
  release('JSESSIONID=too-late');
  await flush();
  await h.tick(10001);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].sjjxCookies.size, 0);
});

test('optional experiment page completion works even when ArkWeb omits page begin', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=teaching';
  h.ctrl.start('BENBU', '1');
  await h.page(h.urls.BENBU_JWTS);
  h.state.cookie = 'JSESSIONID=lab';
  await h.ctrl.notifyPageEnd(h.urls.SJJX_BASE + '/to-welcome');
  await h.tick(1000);
  assert.equal(h.ctrl.pendingSjjxCookies.get('JSESSIONID'), 'lab');
  await h.tick(7000);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'teaching');
});

test('optional experiment authentication redirects finish the verified main session immediately', async () => {
  for (const target of ['https://ids.hit.edu.cn/authserver/login', 'https://vpn.hit.edu.cn/portal/']) {
    const h = setup();
    await enterSjjx(h);
    h.ctrl.notifyPageBegin(target);
    assert.equal(h.state.finished.length, 1);
    assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'teaching');
    assert.equal(h.timers.size, 0);
  }
});

test('only optional main-frame errors complete login, never resource or unverified authentication errors', async () => {
  const h = setup();
  h.ctrl.start('BENBU', '1');
  assert.equal(h.ctrl.notifyLoadError('authentication unavailable', true), false);
  assert.equal(h.state.finished.length, 0);
  await enterSjjx(h);
  assert.equal(h.ctrl.notifyLoadError('image unavailable', false), false);
  assert.equal(h.state.finished.length, 0);
  assert.equal(h.ctrl.notifyLoadError('laboratory unavailable', true), true);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].webCookies.get('JSESSIONID'), 'teaching');
  await h.tick(30000);
  assert.equal(h.state.finished.length, 1);
});

test('a stalled electronic token request cannot extend the shared experiment deadline or finish twice', async () => {
  const h = setup();
  await enterSjjx(h);
  await h.tick(1000);
  let release;
  h.ctrl.fetchEelabToken = () => new Promise(resolve => { release = resolve; });
  await h.page(h.urls.EELABINFO_URL + '/login.html?t=suc');
  await h.tick(1000);
  assert.equal(typeof release, 'function');
  await h.tick(6000);
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].sjjxCookies.get('JSESSIONID'), 'lab');
  assert.equal(h.state.finished[0].electronicExpToken, '');
  release('late-token');
  await flush();
  assert.equal(h.state.finished.length, 1);
  assert.equal(h.state.finished[0].electronicExpToken, '');
});

function localDataConfirmation(h) {
  const { EasLocalDataConfirmation } = h.load('feature/eas/demo/EasLocalDataConfirmation.ets');
  const panel = new EasLocalDataConfirmation();
  panel.getUIContext = () => ({ getHostContext: () => ({}) });
  return panel;
}

test('confirming enables exactly one local session with no account fields or network requests', async () => {
  const source = fs.readFileSync(path.join(root, 'feature/eas/demo/EasLocalDataConfirmation.ets'), 'utf8');
  assert.match(source, /确认使用本地数据/);
  assert.doesNotMatch(source, /TextInput|password|username/);
  const h = setup();
  const { EasSessionStore } = h.load('feature/eas/EasSessionStore.ets');
  const store = EasSessionStore.getInstance();
  const panel = localDataConfirmation(h);
  panel.campus = 'WEIHAI';
  const saved = [];
  const completed = [];
  store.init = async () => {};
  store.save = async session => { saved.push(session); return true; };
  panel.onConfirmed = session => completed.push(session);
  assert.equal(saved.length, 0);
  await Promise.all([panel.confirm(), panel.confirm()]);
  assert.equal(saved.length, 1);
  assert.deepEqual(completed, saved);
  assert.equal(saved[0].demoMode, true);
  assert.equal(saved[0].campus, 'WEIHAI');
  assert.equal(saved[0].username, '');
  assert.equal(saved[0].password, '');
  assert.equal(h.state.navigations.length, 0);
  assert.equal(h.state.requests, 0);
});

test('closing confirmation during preparation discards the pending change', async () => {
  for (const dismiss of [panel => { panel.active = false; }, panel => panel.aboutToDisappear()]) {
    const h = setup();
    const { EasSessionStore } = h.load('feature/eas/EasSessionStore.ets');
    const store = EasSessionStore.getInstance();
    let release;
    let saves = 0;
    store.init = () => new Promise(resolve => { release = resolve; });
    store.save = async () => { saves++; return true; };
    const panel = localDataConfirmation(h);
    const pending = panel.confirm();
    dismiss(panel);
    release();
    await pending;
    assert.equal(saves, 0);
  }
});

test('Weihai WebVPN landing on direct loginCAS verifies terms on the landed host after navigation settles', async () => {
  const h = setup();
  const base = h.urls.WEIHAI_DIRECT_BASE;
  h.state.cookie = 'JSESSIONID=direct-session';
  h.ctrl.start('WEIHAI', '1');
  await h.page(base + '/loginCAS');
  assert.equal(h.state.httpCalls.length, 0);
  await h.tick(850);
  assert.deepEqual(h.state.httpCalls.map(call => call.url),
    [base + '/kbcx/queryGrkb', base + '/xswhxx/queryXswhxx']);
  assert.equal(h.state.finished[0].webBaseUrl, base);
  assert.equal(h.state.exchanges, 0);
  h.ctrl.stop();
});

test('a transient Weihai loginCAS cannot verify stale cookies after leaving for authentication', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=old';
  h.ctrl.start('WEIHAI', '1');
  await h.page(h.urls.WEIHAI_DIRECT_BASE + '/loginCAS');
  await h.page('https://ids.hitwh.edu.cn/authserver/login');
  await h.tick(1000);
  assert.equal(h.state.httpCalls.length, 0);
  assert.equal(h.state.finished.length, 0);
  h.ctrl.stop();
});

test('CAS retries only known public CAS assets, without a session or redirects', async () => {
  const h = setup();
  const {loadLoginAsset} = h.load('feature/eas/webLogin/LoginAssets.ets');
  const url = 'https://ids.hit.edu.cn/authserver/cusWhnew/static/common/jquery-latest.min.js?v=20260910.204435';
  for (const invalid of [url.replace('https:', 'http:'),url.replace('.cn/', '.cn.example.org/'),
    url.replace('jquery-latest.min','unknown'),url+'&other=1','https://ids.hit.edu.cn/authserver/login']) {
    assert.equal(await loadLoginAsset(invalid),undefined);
  }
  assert.equal(h.state.requests,0);
  const bytes = new ArrayBuffer(32);
  h.state.onHttp = () => h.state.requests === 1 ? {responseCode:404} : {
    responseCode:200,header:{'content-type':'application/javascript;charset=UTF-8'},result:bytes};
  assert.equal(await loadLoginAsset(url),bytes);
  assert.equal(h.state.requests,2);
  const main = url.replace('cusWhnew','cusHitnew');
  assert.equal(await loadLoginAsset(main),bytes);
  assert.equal(h.state.requests,3);
  for (const [index, call] of h.state.httpCalls.entries()) {
    assert.equal(call.url,index === 2 ? main : url);
    assert.equal(call.options.header,undefined);
    assert.equal(call.options.method,'GET');
    assert.equal(call.options.maxRedirects,0);
  }
  h.state.onHttp = () => ({responseCode:200,header:{'content-type':'text/html'},result:bytes});
  assert.equal(await loadLoginAsset(url),undefined);
  h.state.onHttp = () => ({responseCode:404});
  const before = h.state.requests;
  assert.equal(await loadLoginAsset(url),undefined);
  assert.equal(h.state.requests - before,3);
});

test('Shenzhen keeps the name from the verified profile without treating an account ID as a name', async () => {
  for (const [fields, expected] of [[{xm:'  示例同学 '},'示例同学'], [{yhmc:'王同学'},'王同学'],
      [{xm:'student-1',name:'null'},''], [{XM:'123456'},''], [{},'']]) {
    const {ctrl, state, urls, page} = setup();
    state.cookie = 'SESSION=current';
    state.onHttp = url => url.endsWith('/user/me') ?
      {responseCode:200,result:JSON.stringify({code:200,content:{yhdm:'student-1',...fields}})} : undefined;
    ctrl.start('SHENZHEN','1');
    await page(urls.SHENZHEN_DIRECT_BASE + '/student_index');
    await flush();
    assert.equal(state.finished.length, 1);
    assert.equal(state.finished[0].stuId, 'student-1');
    assert.equal(state.finished[0].name, expected);
  }
});

test('Benbu and Weihai read only the verified undergraduate profile, including input values', async () => {
  for (const campus of ['BENBU','WEIHAI']) {
    const h = setup();
    const base = campus === 'BENBU' ? h.urls.JWTS_BASE : h.urls.WEIHAI_EAS_PREFIX;
    h.state.cookie = campus === 'BENBU' ? 'JSESSIONID=current; HIT=gateway' : 'wengine_vpn_ticket_test=ticket';
    h.state.onHttp = url => url.endsWith('/xswhxx/queryXswhxx') ? {responseCode:200,result:
      '<table><tr><td><table class="addlist detail"><tr><th>姓&nbsp;名：</th><td><span>示例同学</span></td>' +
      '<th>学号</th><td><input value="20261234"></td><th>专业</th><td>其他</td></tr></table></td></tr></table>'} : undefined;
    h.ctrl.start(campus,'1');
    await h.page(campus === 'BENBU' ? h.urls.BENBU_JWTS : h.urls.WEIHAI_JWTS);
    if (campus === 'BENBU') { await completeSjjxPage(h); await h.tick(10001); }
    const calls = h.state.httpCalls.filter(call => call.url.endsWith('/xswhxx/queryXswhxx'));
    assert.equal(calls.length, 1);
    assert.equal(calls[0].url, base + '/xswhxx/queryXswhxx');
    if (campus === 'BENBU') {
      assert.equal(calls[0].options.autoRedirect, false);
      assert.equal(calls[0].options.header['Cache-Control'], 'no-cache, no-store');
    } else {
      assert.equal(calls[0].options.maxRedirects, 0);
      assert.equal(calls[0].options.usingCache, false);
    }
    assert.equal(calls[0].options.header.Cookie, h.state.httpCalls.find(c => c.url.endsWith('/kbcx/queryGrkb')).options.header.Cookie);
    assert.equal(h.state.finished.length, 1);
    assert.equal(h.state.finished[0].name, '示例同学');
    assert.equal(h.state.finished[0].stuId, '20261234');
    assert.equal(h.state.finished[0].major, '');
  }
});

test('a late undergraduate profile never blocks login or fills the next account', async () => {
  const h = setup();
  let finish;
  h.state.cookie = 'wengine_vpn_ticket_test=ticket';
  h.state.onHttp = url => url.endsWith('/xswhxx/queryXswhxx') ? new Promise(r => {finish = r;}) : undefined;
  h.ctrl.start('WEIHAI','1');
  await h.page(h.urls.WEIHAI_JWTS);
  assert.equal(h.state.finished.length, 0);
  await h.tick(2501);
  assert.equal(h.state.finished.length, 1);
  h.ctrl.start('SHENZHEN','1');
  finish({responseCode:200,result:'<table class="addlist"><tr><th>姓名</th><td>旧账号</td></tr></table>'});
  await flush();
  assert.equal(h.state.finished[0].name, '');
  assert.equal(h.ctrl.session.name, '');
});

test('account headers use status-colored berries and a single identity above the campus', () => {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const methods = home.slice(home.indexOf('  private static accountTitle('),home.indexOf('  private static campusFromCode('));
  const campus = {SHENZHEN:'SHENZHEN', BENBU:'BENBU', WEIHAI:'WEIHAI'};
  const Home = new Function('EasCampus',ts.transpileModule('class Home{'+methods+'}',
    {compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText+';return Home')(campus);
  for (const [key,label] of [['BENBU','本部'],['WEIHAI','威海校区'],['SHENZHEN','深圳校区']]) {
    assert.equal(Home.campusName(key),label);
    assert.equal(Home.accountTitle({name:'示例',stuId:'123456'}),'示例');
    assert.equal(Home.accountTitle({name:'',stuId:'123456'}),'123456');
  }
  for (const prop of ['sessionInfo','sessionSheetInfo']) {
    assert.ok(home.includes('Home.accountTitle(this.'+prop+')'));
    assert.ok(!home.includes('this.'+prop+'.name.substring'));
  }
  assert.match(home, /AccountAvatar\(\{ avatarId: 'eas-account-avatar',\s*inactive: this\.sessionInfo === undefined \|\| this\.sessionInfo\.loginExpired,/);
  assert.match(home, /AccountAvatar\(\{ avatarId: 'eas-sheet-avatar',\s*inactive: this\.sessionSheetInfo\.loginExpired,/);
  const avatar = home.slice(home.indexOf('struct AccountAvatar {'), home.indexOf('struct MoreSettingChoice {'));
  assert.ok(avatar.includes("inactive ? $r('app.media.eas_berry_red') : $r('app.media.eas_berry_blue')"));
  assert.ok(avatar.includes("inactive ? $r('app.color.hita_error_fill') : $r('app.color.hita_primary_fill')"));
  for (const color of ['blue', 'red']) {
    const png = fs.readFileSync(path.join(root, '../resources/base/media/eas_berry_' + color + '.png'));
    assert.deepEqual([png.readUInt32BE(16), png.readUInt32BE(20)], [160, 160]);
  }
});

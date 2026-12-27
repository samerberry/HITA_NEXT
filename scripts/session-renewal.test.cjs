const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const flush = async () => { for (let i = 0; i < 60; i++) await Promise.resolve(); };
const response = (body = '', statusCode = 200) => ({ statusCode, body, cookies: '', location: '' });
const terms = '<select name="xnxq"><option value="2026-20271">秋季</option></select>';
const PROMPT = 'hita-credential-prompt';

function setup() {
  const timers = new Map();
  const cache = new Map();
  const state = { now: 10000, cookie: '', currentUrl: '', navigations: [], scripts: [], stops: 0,
    activations: 0, probeResult: 'none' };
  let timerId = 0;
  const setTimer = (callback, delay) => {
    const id = ++timerId;
    timers.set(id, { callback, time: state.now + (delay ?? 0) });
    return id;
  };
  const clearTimer = id => timers.delete(id);
  const clock = class extends Date { static now() { return state.now; } };
  const web = {
    getUserAgent: () => 'test UA', setCustomUserAgent() {},
    loadUrl: url => state.navigations.push(url), stop: () => state.stops++,
    onActive: () => state.activations++,
    runJavaScript: async script => {
      state.scripts.push(script);
      return script.includes(PROMPT) ? state.probeResult : 'false';
    },
    getUrl: () => state.currentUrl
  };
  const webview = {
    WebviewController: class {
      constructor() { return web; }
      static addIntelligentTrackingPreventionBypassingList() {}
    },
    WebCookieManager: {
      fetchCookie: target => Promise.resolve(state.cookieFor?.(target) ?? state.cookie),
      putAcceptCookieEnabled() {}, putAcceptThirdPartyCookieEnabled() {},
      isThirdPartyCookieAllowed: () => true
    }
  };
  const requestFixture = async () => ({ responseCode: 200, result: terms });
  const http = {
    RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 'STRING' },
    createHttp: () => ({ request: requestFixture, destroy() {} })
  };
  const rcp = {
    Request: class {
      constructor(url, method, headers) { Object.assign(this, { url, method, headers }); }
    },
    createSession: configuration => ({
      fetch: async ({ url, method, headers }) => {
        const result = await requestFixture(url, { method, header: headers,
          autoRedirect: configuration.requestConfiguration.transfer.autoRedirect });
        return { statusCode: result.responseCode, headers: result.header ?? {}, toString: () => result.result };
      },
      close() {}
    })
  };
  const appState = new Map();
  global.AppStorage = { get: key => appState.get(key), setOrCreate: (key, value) => appState.set(key, value) };
  function load(file) {
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file).exports;
    const mod = { exports: {} };
    cache.set(file, mod);
    const localRequire = name => {
      if (name === '@kit.ArkWeb') return { webview };
      if (name === '@kit.NetworkKit') return { http };
      if (name === '@kit.RemoteCommunicationKit') return { rcp };
      if (name === '@kit.ArkTS') return { url: { URL: Object.assign(URL, { parseURL: URL.parse }) } };
      if (name === '@kit.BasicServicesKit') return { deviceInfo: { apiAvailable: () => true, sdkApiVersion: 26 } };
      if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
      if (name.startsWith('@kit.')) return {};
      assert.ok(name.startsWith('.'), name);
      return load(path.resolve(path.dirname(file), name + '.ets'));
    };
    const output = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    new Function('require', 'module', 'exports', 'setTimeout', 'clearTimeout', 'Date', output)(
      localRequire, mod, mod.exports, setTimer, clearTimer, clock);
    return mod.exports;
  }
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
  const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { EasApiClient, EasApiClientOptions } = load('feature/eas/EasApiClient.ets');
  const { EasSessionRenewal } = load('feature/eas/EasSessionRenewal.ets');
  const { EasSilentLogin, SILENT_LOGIN_TIMEOUT_MS } = load('feature/eas/webLogin/EasSilentLogin.ets');
  const { easWebLoginConfigFor, EasCampusUrls } = load('feature/eas/webLogin/EasWebLoginConfig.ets');

  const data = new Map();
  const store = new EasSessionStore();
  store.store = {
    get: async (key, fallback) => data.has(key) ? data.get(key) : fallback,
    put: async (key, value) => { data.set(key, value); },
    delete: async key => { data.delete(key); }, flush: async () => {}
  };
  EasSessionStore.instance = store;
  const session = (campus, jsession, name = '') => {
    const s = new EasSession();
    s.campus = campus;
    s.name = name;
    s.webCookies.set('JSESSIONID', jsession);
    s.webCookies.set('HIT', 'gateway');
    return s;
  };
  const request = (api, s, endpoint = '/kbcx/queryGrkb') =>
    api.request(s, easWebLoginConfigFor(s.campus, s.getStudentType()), endpoint, new EasApiClientOptions());
  return { state, web, timers, tick, load, store, appState, session, request, EasSession, EasCampus,
    EasApiClient, EasSessionRenewal, EasSilentLogin, SILENT_LOGIN_TIMEOUT_MS, EasCampusUrls, easWebLoginConfigFor };
}

/** Server fixture: only the listed session cookie is still accepted. */
function serveOnly(h, accepted, rejected = response('', 401)) {
  const sent = [];
  h.EasApiClient.doHttp = async (url, method, header) => {
    const cookie = header.get('Cookie') ?? '';
    sent.push(cookie);
    return cookie.includes('JSESSIONID=' + accepted) ? response(terms) : rejected;
  };
  return sent;
}

function renewalWith(h, runner) {
  const renewal = new h.EasSessionRenewal();
  renewal.attach(runner);
  return renewal;
}

test('an authentication failure renews silently, keeps the account and campus choice, and retries once', async () => {
  const h = setup();
  const saved = h.session(h.EasCampus.BENBU, 'old', 'Fixture');
  await h.store.save(saved);
  await h.store.save(h.session(h.EasCampus.WEIHAI, 'weihai'));
  const revision = h.appState.get('hita_eas_session_revision');
  const logins = [];
  renewalWith(h, async (campus, studentType) => {
    logins.push([campus, studentType]);
    return h.session(campus, 'fresh');
  });
  const sent = serveOnly(h, 'fresh');
  const result = await h.request(new h.EasApiClient(), saved);
  assert.equal(result.body, terms);
  assert.deepEqual(logins, [[h.EasCampus.BENBU, '1']]);
  assert.equal(sent.length, 2);
  assert.match(sent[1], /JSESSIONID=fresh/);
  const stored = await h.store.load(h.EasCampus.BENBU);
  assert.equal(stored.loginExpired, false);
  assert.equal(stored.name, 'Fixture');
  assert.equal(stored.webCookies.get('JSESSIONID'), 'fresh');
  assert.equal(saved.sessionGeneration, stored.sessionGeneration, 'later requests reuse the renewed session');
  assert.equal(saved.webCookies.get('JSESSIONID'), 'fresh');
  assert.equal(await h.store.loadLastCampus(), h.EasCampus.WEIHAI);
  assert.equal(h.appState.get('hita_eas_session_revision'), revision + 1);
});

test('the retry after a renewal bypasses the HTTP cache, so a cached sign-in page cannot expire the new session', async () => {
  const h = setup();
  const saved = h.session(h.EasCampus.WEIHAI, 'old');
  await h.store.save(saved);
  renewalWith(h, async campus => h.session(campus, 'fresh'));
  const cacheFlags = [];
  h.EasApiClient.doHttp = async (url, method, header, body, timeout, useCache) => {
    cacheFlags.push(useCache);
    // A caching client would replay the stored sign-in page whenever the cache may be used.
    return useCache ? response('', 401) : response(terms);
  };
  assert.equal((await h.request(new h.EasApiClient(), saved)).body, terms);
  assert.deepEqual(cacheFlags, [true, false]);
  assert.equal((await h.store.load(h.EasCampus.WEIHAI)).loginExpired, false);
});

test('when sign-in is required the session stays expired with its data, and the same generation is not retried', async () => {
  const h = setup();
  const saved = szAccount(h, false);
  saved.name = 'Fixture';
  await h.store.save(saved);
  let logins = 0;
  renewalWith(h, async (_, type, base, interaction) => { logins++; interaction(); });
  const sent = serveOnly(h, 'never');
  const result = await h.request(new h.EasApiClient(), saved);
  assert.equal(result.statusCode, 401);
  assert.equal(sent.filter(Boolean).length, 1, 'no retry without new credentials');
  const stored = await h.store.load(h.EasCampus.SHENZHEN);
  assert.equal(stored.loginExpired, true);
  assert.equal(stored.name, 'Fixture');
  assert.equal(stored.webCookies.get('JSESSIONID'), 'old');
  await h.tick(60001);
  await assert.rejects(h.request(new h.EasApiClient(), saved));
  assert.equal(logins, 1);
});

test('a renewal that fails before expiry is recorded is not repeated for the same generation', async () => {
  const h = setup();
  const saved = h.session(h.EasCampus.WEIHAI, 'old');
  await h.store.save(saved);
  let logins = 0;
  const renewal = renewalWith(h, async () => { logins++; return undefined; });
  assert.equal(await renewal.renew(saved, 'fixture'), false);
  assert.equal(await renewal.renew(saved, 'fixture'), false);
  assert.equal(logins, 1);
  assert.equal((await h.store.load(h.EasCampus.WEIHAI)).loginExpired, false, 'only EasApiClient marks expiry');
});

test('concurrent authentication failures share one hidden login', async () => {
  const h = setup();
  const first = h.session(h.EasCampus.WEIHAI, 'old');
  await h.store.save(first);
  const second = h.EasSession.decode(first.encode());
  let release;
  let logins = 0;
  renewalWith(h, () => { logins++; return new Promise(resolve => { release = resolve; }); });
  const sent = serveOnly(h, 'fresh');
  const pending = [h.request(new h.EasApiClient(), first), h.request(new h.EasApiClient(), second)];
  await flush();
  release(h.session(h.EasCampus.WEIHAI, 'fresh'));
  const results = await Promise.all(pending);
  assert.deepEqual(results.map(r => r.body), [terms, terms]);
  assert.equal(logins, 1);
  assert.equal(sent.filter(cookie => cookie.includes('JSESSIONID=fresh')).length, 2);
});

test('a request holding an older generation reuses the renewed session without another login', async () => {
  const h = setup();
  const stale = h.session(h.EasCampus.BENBU, 'old');
  await h.store.save(stale);
  const staleCopy = h.EasSession.decode(stale.encode());
  await h.store.save(h.session(h.EasCampus.BENBU, 'fresh'));
  let logins = 0;
  renewalWith(h, async () => { logins++; return undefined; });
  const sent = serveOnly(h, 'fresh');
  assert.equal((await h.request(new h.EasApiClient(), staleCopy)).body, terms);
  assert.equal(logins, 0);
  assert.match(sent[1], /JSESSIONID=fresh/);
});

test('a manual login during renewal wins, and a logout is never undone', async () => {
  const h = setup();
  const saved = szAccount(h);
  await h.store.save(saved);
  let release;
  renewalWith(h, () => new Promise(resolve => { release = resolve; }));
  const sent = serveOnly(h, 'manual');
  const pending = h.request(new h.EasApiClient(), saved);
  await flush();
  const manual = szAccount(h);
  manual.webCookies.set('JSESSIONID', 'manual');
  await h.store.save(manual);
  release(h.session(h.EasCampus.SHENZHEN, 'silent'));
  assert.equal((await pending).body, terms);
  assert.match(sent.at(-1), /JSESSIONID=manual/);
  assert.equal((await h.store.load(h.EasCampus.SHENZHEN)).webCookies.get('JSESSIONID'), 'manual');

  const loggedOut = h.session(h.EasCampus.BENBU, 'old');
  await h.store.save(loggedOut);
  serveOnly(h, 'never');
  const afterLogout = h.request(new h.EasApiClient(), loggedOut);
  await flush();
  await h.store.clear(h.EasCampus.BENBU);
  release(h.session(h.EasCampus.BENBU, 'silent'));
  assert.equal((await afterLogout).statusCode, 401);
  assert.equal(await h.store.load(h.EasCampus.BENBU), undefined);
});

test('a Shenzhen aTrust login redirect starts the hidden login and the retry uses the renewed session', async () => {
  const h = setup();
  const saved = szAccount(h, false);
  await h.store.save(saved);
  let logins = 0;
  renewalWith(h, async campus => { logins++;
    const fresh = szAccount(h, false);
    fresh.webCookies.set('JSESSIONID', 'fresh');
    return fresh; });
  const sent = [];
  h.EasApiClient.doHttp = async (url, method, header, body, timeout, useCache, follow) => {
    const cookie = header.get('Cookie') ?? '';
    if (!cookie) return response('', 0);
    sent.push([cookie.includes('JSESSIONID=fresh'), follow]);
    if (cookie.includes('JSESSIONID=fresh')) return response(terms);
    return follow === false ?
      { statusCode: 302, body: '', cookies: '', location: 'https://trust.hitsz.edu.cn/portal/shortcut.html?r=1' } :
      response('<html>405 Not Allowed</html>', 405);
  };
  assert.equal((await h.request(new h.EasApiClient(), saved, '/component/queryXnxq')).body, terms);
  assert.equal(logins, 1);
  assert.deepEqual(sent, [[false, false], [true, false]]);
  assert.equal((await h.store.load(h.EasCampus.SHENZHEN)).loginExpired, false);
});

test('Shenzhen silently renews through the saved route, with origin-scoped browser cookies', async () => {
  const h = setup();
  const base = h.EasCampusUrls.SHENZHEN_DIRECT_BASE;
  const cas = 'https://ids.hit.edu.cn/authserver/login';
  const saved = h.session(h.EasCampus.SHENZHEN, 'old');
  saved.webBaseUrl = base;
  saved.stuId = 'student-fixture';
  await h.store.save(saved);
  renewalWith(h, async () => assert.fail('verified HTTP renewal should finish before ArkWeb is mounted'));
  h.state.cookieFor = target => target.startsWith(base) ? 'SESSION=old' : 'SSO=browser-fixture';
  const redirect = (location, cookies = '') => ({ ...response('', 302), location, cookies });
  const hops = [];
  h.EasApiClient.requestFirstHop = async (target, method, headers) => {
    hops.push([target, headers.get('Cookie')]);
    if (target === base + '/cas') return redirect(cas);
    if (target === cas) return redirect('http://jw.hitsz.edu.cn/casLogin?ticket=fixture');
    if (target === base + '/casLogin?ticket=fixture') {
      return redirect('/authentication/main', 'SESSION=fresh; Path=/; Secure\npathOnly=private; Path=/casLogin');
    }
    return response('teaching shell');
  };
  h.EasApiClient.doHttp = async (target, method, headers) => {
    if (headers.get('Cookie') !== 'SESSION=fresh') return redirect('/authentication/require');
    if (target.endsWith('/user/me')) return response('{"yhdm":"student-fixture","xm":"示例同学","rolecode":["01"]}');
    if (target.endsWith('/component/querydangqianxnxq')) {
      assert.equal(headers.get('RoleCode'), '01');
      return response('{"data":{"XN":"2026-2027","XQ":"1"}}');
    }
    return response('fresh business result');
  };
  assert.equal((await h.request(new h.EasApiClient(), saved)).body, 'fresh business result');
  assert.deepEqual(hops, [[base + '/cas', 'SESSION=old'], [cas, 'SSO=browser-fixture'],
    [base + '/casLogin?ticket=fixture', 'SESSION=old'], [base + '/authentication/main', 'SESSION=fresh']]);
  const latest = await h.store.load(saved.campus);
  assert.equal(latest.webCookies.get('SESSION'), 'fresh');
  assert.equal(latest.name, '示例同学');
  assert.equal(latest.loginExpired, false);
});

test('Shenzhen hands an out-of-scope HTTP redirect to ArkWeb without sending any cookies to it', async () => {
  const h = setup();
  const base = h.EasCampusUrls.SHENZHEN_PROXY_BASE;
  const saved = h.session(h.EasCampus.SHENZHEN, 'old');
  saved.webBaseUrl = base;
  saved.stuId = 'student-fixture';
  await h.store.save(saved);
  const hops = [];
  h.EasApiClient.requestFirstHop = async target => {
    hops.push(target);
    return { ...response('', 302), location: 'https://other.example/login' };
  };
  renewalWith(h, async (campus, type, route) => {
    assert.equal(route, base);
    const fresh = h.session(campus, 'fresh');
    fresh.stuId = saved.stuId;
    fresh.webCookies.set('SESSION', 'fresh');
    fresh.webBaseUrl = route;
    return fresh;
  });
  serveOnly(h, 'fresh');
  assert.equal((await h.request(new h.EasApiClient(), saved)).statusCode, 200);
  assert.deepEqual(hops, [base + '/cas']);
});

test('network, permission and unrecognized responses never start a hidden login', async () => {
  const h = setup();
  let logins = 0;
  renewalWith(h, async () => { logins++; return h.session(h.EasCampus.WEIHAI, 'fresh'); });
  for (const result of [response('', 0), response('maintenance', 503), response('Forbidden', 403),
    response('Not allowed', 405), response('unrecognized')]) {
    const saved = h.session(h.EasCampus.WEIHAI, 'old');
    await h.store.save(saved);
    h.EasApiClient.doHttp = async () => result;
    await h.request(new h.EasApiClient(), saved);
    assert.equal((await h.store.load(h.EasCampus.WEIHAI)).loginExpired, false);
  }
  assert.equal(logins, 0);
});

// ---------------------------------------------------------------------------
// Hidden Web login
// ---------------------------------------------------------------------------

function silent(h, campus, studentType = '1') {
  const mounted = { releases: 0 };
  const result = new h.EasSilentLogin(campus, studentType).run((url, controller, login) => {
    mounted.url = url;
    mounted.login = login;
    return () => { mounted.releases++; };
  });
  let settled;
  result.then(value => { settled = { value }; });
  mounted.result = () => settled;
  mounted.page = async url => {
    h.state.currentUrl = url;
    mounted.login.pageBegin(url);
    mounted.login.pageEnd(url);
    await flush();
  };
  mounted.login.attached();
  return mounted;
}

test('hidden login completes through the shared login flow and releases its web view', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=fresh; HIT=gateway';
  h.web.loadUrl = () => { throw Error('optional laboratory site unavailable'); };
  const run = silent(h, h.EasCampus.BENBU);
  // Both visible and hidden login start with the configured campus entry.
  assert.equal(run.url, h.easWebLoginConfigFor(h.EasCampus.BENBU, '1').loginUrl);
  assert.ok(h.state.activations > 0, 'an unattached web view must be activated to run scripts');
  await run.page(h.EasCampusUrls.BENBU_JWTS);
  await h.tick(0);
  assert.equal(run.result().value.webCookies.get('JSESSIONID'), 'fresh');
  assert.equal(run.releases, 1);
  assert.equal(h.timers.size, 0);
});

test('a CAS sign-in or MFA page ends hidden login without reading or filling the form', async () => {
  for (const url of ['https://ids.hit.edu.cn/authserver/login?service=x',
    'https://authserver.hitsz.edu.cn/authserver/reAuthCheck/reAuthLoginView.do']) {
    const h = setup();
    const run = silent(h, h.EasCampus.SHENZHEN);
    await run.page(url);
    await h.tick(0);
    assert.deepEqual(run.result(), { value: undefined });
    assert.equal(run.releases, 1);
    assert.ok(h.state.stops > 0);
    for (const script of h.state.scripts) assert.doesNotMatch(script, /\.value\s*=|\.submit\(|\.click\(\)/);
  }
});

test('a visible password or code input on a portal ends hidden login, but not on the Shenzhen EAS entry', async () => {
  const h = setup();
  h.state.probeResult = PROMPT;
  const run = silent(h, h.EasCampus.WEIHAI);
  await run.page('https://webvpn.hitwh.edu.cn/login');
  await h.tick(0);
  assert.deepEqual(run.result(), { value: undefined });

  const entry = setup();
  entry.state.probeResult = PROMPT;
  const sz = silent(entry, entry.EasCampus.SHENZHEN);
  await sz.page(entry.EasCampusUrls.SHENZHEN_PROXY_BASE + '/');
  await entry.tick(5000);
  assert.equal(sz.result(), undefined, 'the controller clicks unified login on this page');
  assert.equal(entry.state.scripts.some(script => script.includes(PROMPT)), false);
});

test('forms rendered after page end are found by the periodic check', async () => {
  const h = setup();
  const run = silent(h, h.EasCampus.SHENZHEN);
  await run.page('https://trust.hitsz.edu.cn/portal/');
  await h.tick(1000);
  assert.equal(run.result(), undefined);
  h.state.probeResult = PROMPT;
  await h.tick(1600);
  assert.deepEqual(run.result(), { value: undefined });
});

test('a main-frame load failure ends hidden login at once, but a navigation cancelled by a reload does not', async () => {
  const h = setup();
  const run = silent(h, h.EasCampus.SHENZHEN);
  run.login.mainFrameError('ERR_ABORTED');
  await h.tick(1000);
  assert.equal(run.result(), undefined);
  run.login.mainFrameError('ERR_EMPTY_RESPONSE');
  await h.tick(0);
  assert.deepEqual(run.result(), { value: undefined });
  assert.equal(run.releases, 1);
  assert.equal(h.timers.size, 0);
});

test('Benbu silent login ignores stale documents, but a current main-frame error stops login before page end', async () => {
  for (const failure of ['http', 'network']) {
    const h = setup();
    const run = silent(h, h.EasCampus.BENBU);
    const page = h.EasCampusUrls.BENBU_LOGIN + '?lang=zh';
    h.state.currentUrl = page + '#/home';
    run.login.pageBegin(page);
    run.login.benbuHttpError(run.url);
    run.login.mainFrameError('ERR_EMPTY_RESPONSE', run.url);
    run.login.mainFrameError('ERR_ABORTED', page);
    run.login.pageEnd(run.url);
    run.login.loadFinished(run.url);
    await h.tick(0);
    assert.equal(run.result(), undefined);
    assert.deepEqual(h.state.navigations, []);
    if (failure === 'http') run.login.benbuHttpError(page);
    else run.login.mainFrameError('ERR_EMPTY_RESPONSE', page);
    run.login.pageEnd(page);
    run.login.loadFinished(page);
    await h.tick(0);
    assert.deepEqual(run.result(), { value: undefined });
    assert.equal(run.login.requiresInteraction, false);
    assert.equal(run.releases, 1);
    assert.deepEqual(h.state.navigations, []);
    assert.equal(h.timers.size, 0);
  }
});

test('Benbu portal hash changes advance only after the main document loads and only once', async () => {
  const base = 'https://ivpn.hit.edu.cn/portal/';
  for (const viaProbe of [true, false]) {
    const h = setup();
    const run = silent(h, h.EasCampus.BENBU);
    h.state.currentUrl = base + '#/login';
    run.login.pageBegin(base);
    await h.tick(1600);
    assert.deepEqual(h.state.scripts, []);
    if (viaProbe) {
      run.login.pageEnd(base);
      await h.tick(1600);
    }
    assert.deepEqual(h.state.navigations, []);
    h.state.currentUrl = base + '#/service';
    if (!viaProbe) run.login.loadFinished(base);
    await h.tick(1600);
    run.login.pageEnd(base);
    run.login.loadFinished(base);
    await h.tick(1600);
    assert.deepEqual(h.state.navigations, [h.EasCampusUrls.BENBU_JWTS]);
    run.login.cancel();
  }
});

test('a Benbu HTTP error on an optional experiment preserves the verified teaching session', async () => {
  const h = setup();
  h.state.cookie = 'JSESSIONID=verified; HIT=gateway';
  const run = silent(h, h.EasCampus.BENBU);
  await run.page(h.EasCampusUrls.BENBU_JWTS);
  const lab = h.EasCampusUrls.SJJX_BASE + '/index';
  h.state.currentUrl = lab;
  run.login.pageBegin(lab);
  run.login.benbuHttpError(lab);
  await h.tick(0);
  assert.equal(run.result().value.webCookies.get('JSESSIONID'), 'verified');
  assert.equal(run.releases, 1);
  assert.equal(h.timers.size, 0);
});

test('silent HTTP failure handling is limited to Benbu main-frame requests', async () => {
  const web = fs.readFileSync(path.join(root, 'feature/eas/webLogin/EasSilentLoginWeb.ets'), 'utf8');
  assert.match(web, /\.onHttpErrorReceive\(\(event\) => \{\s*if \(event\?\.request\.isMainFrame\(\)\) params\.login\.benbuHttpError/);
  for (const name of ['SHENZHEN', 'WEIHAI']) {
    const h = setup();
    const run = silent(h, h.EasCampus[name]);
    h.state.currentUrl = run.url;
    run.login.pageBegin(run.url);
    run.login.benbuHttpError(run.url);
    await h.tick(0);
    assert.equal(run.result(), undefined);
    run.login.cancel();
  }
});

test('optional laboratory steps cannot fail a hidden renewal that already verified the EAS session', () => {
  const source = fs.readFileSync(path.join(root, 'feature/eas/webLogin/EasSilentLogin.ets'), 'utf8');
  assert.match(source, /if \(this\.loginController\.notifyLoadError\(errorInfo, true\)\) \{\s*return;/);
  assert.match(source, /private probePrompt\(\): void \{\s*if \([^)]*this\.loginController\.inOptionalSteps\(\)\)/);
  assert.match(source, /isCredentialPromptPage\(url\) && !this\.loginController\.inOptionalSteps\(\)/);
});

test('hidden login gives up after its time limit and leaves no timers behind', async () => {
  const h = setup();
  const run = silent(h, h.EasCampus.BENBU);
  await h.tick(h.SILENT_LOGIN_TIMEOUT_MS - 1);
  assert.equal(run.result(), undefined);
  await h.tick(1);
  assert.deepEqual(run.result(), { value: undefined });
  assert.equal(run.releases, 1);
  assert.equal(h.timers.size, 0);
});

test('a failed mount settles immediately', async () => {
  const h = setup();
  const result = await new h.EasSilentLogin(h.EasCampus.WEIHAI, '1').run(() => { throw Error('no window'); });
  assert.equal(result, undefined);
});

test('Weihai retries transient renewal on demand after cooldown without sending expired cookies', async () => {
  const h = setup();
  const saved = h.session(h.EasCampus.WEIHAI, 'old');
  await h.store.save(saved);
  let calls = 0;
  renewalWith(h, async campus => ++calls === 1 ? undefined : h.session(campus, 'fresh'));
  const sent = serveOnly(h, 'fresh');
  const api = new h.EasApiClient();
  assert.equal((await h.request(api, saved)).statusCode, 401);
  const expired = await h.store.load(saved.campus);
  assert.equal(expired.loginExpired, true);
  await assert.rejects(h.request(api, saved), /重新登录/);
  await h.tick(59999);
  await assert.rejects(h.request(api, expired), /重新登录/);
  assert.equal(sent.length, 1);
  await h.tick(1);
  assert.equal((await h.request(api, expired)).body, terms);
  assert.equal(sent.length, 2);
  assert.equal(calls, 2);
  assert.equal((await h.store.load(saved.campus)).loginExpired, false);
});

test('Weihai stops on interactive login and never renews a second time after preflight', async () => {
  for (const prompt of [true, false]) {
    const h = setup();
    const saved = h.session(h.EasCampus.WEIHAI, 'old');
    await h.store.save(saved);
    await h.store.markExpired(saved);
    let calls = 0;
    renewalWith(h, async (campus, type, base, interaction) => {
      calls++;
      if (prompt) { interaction(); return undefined; }
      return h.session(campus, 'fresh');
    });
    const sent = serveOnly(h, 'never');
    const request = async () => h.request(new h.EasApiClient(), await h.store.load(saved.campus));
    if (prompt) {
      await assert.rejects(request(), /重新登录/);
      await h.tick(120000);
      await assert.rejects(request(), /重新登录/);
      assert.equal(sent.length, 0);
    } else {
      assert.equal((await request()).statusCode, 401);
      assert.equal(sent.length, 1);
    }
    assert.equal(calls, 1);
  }
});

test('Weihai direct only renews for school login redirects and rejects other graduate identities', async () => {
  const h = setup();
  const saved = h.session(h.EasCampus.WEIHAI, 'old');
  saved.stutype = h.load('feature/eas/EasSession.ets').EasStudentType.GRAD;
  saved.stuId = 'first';
  saved.webBaseUrl = h.EasCampusUrls.WEIHAI_GRADUATE_DIRECT_BASE;
  await h.store.save(saved);
  let calls = 0;
  renewalWith(h, async campus => {
    calls++;
    const other = h.session(campus, 'fresh');
    other.stutype = saved.stutype;
    other.stuId = 'second';
    return other;
  });
  const redirect = response('', 302);
  redirect.location = 'https://example.org/authserver/login';
  serveOnly(h, 'fresh', redirect);
  const api = new h.EasApiClient();
  await h.request(api, saved);
  assert.equal(calls, 0);
  redirect.location = 'https://ids.hit.edu.cn/authserver/login?service=example';
  await h.request(api, saved);
  assert.equal(calls, 1);
  const stored = await h.store.load(saved.campus);
  assert.equal(stored.stuId, 'first');
  assert.equal(stored.loginExpired, true);
});

test('a late Weihai 401 on a shared session reuses the new login without another renewal', async () => {
  const h = setup();
  const saved = h.session(h.EasCampus.WEIHAI, 'old');
  await h.store.save(saved);
  let calls = 0;
  renewalWith(h, async campus => { calls++; return h.session(campus, 'fresh'); });
  let release;
  let requests = 0;
  h.EasApiClient.doHttp = async (url, method, headers) => {
    if (++requests === 1) return new Promise(resolve => { release = resolve; });
    return headers.get('Cookie').includes('JSESSIONID=fresh') ? response(terms) : response('', 401);
  };
  const api = new h.EasApiClient();
  const delayed = h.request(api, saved);
  assert.equal((await h.request(api, saved)).body, terms);
  release(response('', 401));
  assert.equal((await delayed).body, terms);
  assert.equal(calls, 1);
  assert.equal((await h.store.load(saved.campus)).loginExpired, false);
});

function szAccount(h, direct = true) {
  const s = h.session(h.EasCampus.SHENZHEN, 'old');
  s.stuId = 'fixture';
  s.webBaseUrl = direct ? h.EasCampusUrls.SHENZHEN_DIRECT_BASE : h.EasCampusUrls.SHENZHEN_PROXY_BASE;
  s.webCookies.set('SESSION', 'old');
  return s;
}

test('Shenzhen persists scoped rotation without changing generation and discards late responses', async () => {
  const h = setup(), s = szAccount(h), api = new h.EasApiClient();
  await h.store.save(s);
  const ok = cookies => ({ ...response('{"code":0,"content":{"list":[]}}'), cookies });
  let release;
  h.EasApiClient.doHttp = async () => new Promise(resolve => { release = resolve; });
  const pending = h.request(api, s);
  await flush();
  h.EasApiClient.doHttp = async () => ok(['SESSION=new; Path=/; Max-Age=60',
    'JSESSIONID=; Path=/; Max-Age=0', 'SESSION=bad; Domain=example.org; Path=/',
    'route=local; Path=/component', 'SSO=foreign; Path=/'].join('\n'));
  await h.request(api, s);
  release(ok('SESSION=late; Path=/'));
  await pending;
  const restored = await h.store.load(s.campus);
  assert.equal(restored.sessionGeneration, s.sessionGeneration);
  assert.equal(restored.webCookies.get('SESSION'), 'new');
  assert.equal(restored.webCookies.has('JSESSIONID'), false);
  const sent = [];
  h.EasApiClient.doHttp = async (_, method, headers) => {
    sent.push(headers.get('Cookie'));
    return { ...response('<html>error</html>'), cookies: 'SESSION=bad; Path=/' };
  };
  await h.request(api, restored, '/component/queryXnxq');
  await h.request(api, restored);
  assert.match(sent[0], /route=local/);
  assert.doesNotMatch(sent[1], /route=|SSO=/);
  assert.match(sent[1], /SESSION=new/);
});

for (const direct of [true, false]) {
  test('Shenzhen expired recovery shares route probe and retries after cooldown, direct=' + direct, async () => {
    const h = setup(), s = szAccount(h, !direct), target = szAccount(h, direct);
    await h.store.save(s);
    await h.store.markExpired(s);
    let runs = 0, probes = 0;
    h.EasApiClient.requestFirstHop = async () => response('', 503);
    h.EasApiClient.doHttp = async (url, method, headers) => {
      if (!headers.has('Cookie')) {
        probes++;
        return direct ? response('<title>教务</title>') : response('', 0);
      }
      assert.ok(url.startsWith(target.webBaseUrl + '/'));
      return response('online');
    };
    renewalWith(h, async (campus, type, base) => {
      runs++;
      assert.equal(base, target.webBaseUrl);
      return runs === 1 ? undefined : target;
    });
    const query = async () => h.request(new h.EasApiClient(), await h.store.load(s.campus));
    await Promise.all([assert.rejects(query()), assert.rejects(query())]);
    await assert.rejects(query());
    assert.equal(runs, 1);
    await h.tick(60001);
    assert.equal((await query()).body, 'online');
    assert.equal(probes, 2);
    assert.equal((await h.store.load(s.campus)).loginExpired, false);
  });
}

test('Shenzhen discards business data and rotation after account change or logout', async () => {
  const h = setup(), api = new h.EasApiClient();
  for (const logout of [false, true]) {
    const s = szAccount(h);
    await h.store.save(s);
    let release;
    h.EasApiClient.doHttp = () => new Promise(resolve => { release = resolve; });
    const pending = h.request(api, s);
    await flush();
    if (logout) await h.store.clear(s.campus);
    else {
      const next = szAccount(h);
      next.stuId = 'different';
      await h.store.save(next);
    }
    release({ ...response('{"code":0,"data":[]}'), cookies: 'SESSION=late; Path=/' });
    await assert.rejects(pending, /已变化/);
    assert.equal((await h.store.load(s.campus))?.webCookies.get('SESSION'), logout ? undefined : 'old');
  }
});

test('Shenzhen rejects a mismatched recovery and never replays an unclassified POST', async () => {
  const h = setup(), api = new h.EasApiClient(), s = szAccount(h, false);
  await h.store.save(s);
  let runs = 0, sent = 0;
  renewalWith(h, async () => {
    runs++;
    const wrong = szAccount(h, false);
    wrong.stuId = 'other';
    return wrong;
  });
  h.EasApiClient.doHttp = async (_, method, headers) => {
    if (!headers.has('Cookie')) return response('', 0);
    sent++;
    return response('', 401);
  };
  const { EasApiClientOptions } = h.load('feature/eas/EasApiClient.ets');
  const opts = new EasApiClientOptions();
  opts.method = 'POST';
  await api.request(s, h.easWebLoginConfigFor(s.campus, '1'), '/submit', opts);
  assert.equal(sent, 1);
  assert.equal(runs, 0);
  await assert.rejects(h.request(api, s));
  assert.equal(runs, 1);
  assert.equal((await h.store.load(s.campus)).stuId, s.stuId);
  assert.equal(sent, 1);
});

test('Shenzhen transport and malformed business responses preserve the saved session', async () => {
  const h = setup(), s = szAccount(h), api = new h.EasApiClient();
  await h.store.save(s);
  let runs = 0;
  renewalWith(h, async () => { runs++; });
  for (const status of [0, 200, 403, 405, 500]) {
    h.EasApiClient.doHttp = async (_, method, headers) => headers.has('Cookie') ?
      { ...response('invalid json', status), cookies: 'SESSION=bad; Path=/' } : response('<title>教务</title>');
    await h.request(api, s);
    const stored = await h.store.load(s.campus);
    assert.equal(stored.loginExpired, false);
    assert.equal(stored.webCookies.get('SESSION'), 'old');
  }
  assert.equal(runs, 0);
});

test('tryRenewShenzhenHttp calls onInteraction when CAS returns a login form', async () => {
  const h = setup();
  const base = h.EasCampusUrls.SHENZHEN_DIRECT_BASE;
  const cas = 'https://ids.hit.edu.cn/authserver/login?service=' + encodeURIComponent(base + '/casLogin');
  const saved = szAccount(h, true);
  saved.stuId = 'student-fixture';
  h.EasApiClient.requestFirstHop = async target => {
    if (target === base + '/cas') return { ...response('', 302), location: cas };
    return response('<form id="pwdFromId"><input type="password" name="passwordText"></form>', 200);
  };
  const { tryRenewShenzhenHttp } = h.load('feature/eas/webLogin/ShenzhenHttpRenewal.ets');
  let interacted = 0;
  assert.equal(await tryRenewShenzhenHttp(saved, base, () => { interacted++; }), undefined);
  assert.equal(interacted, 1);
});

test('session invalid skips route probe while stored session expired probes routes', async () => {
  const h = setup();
  const saved = szAccount(h, true);
  await h.store.save(saved);
  await h.store.markExpired(saved);
  let probes = 0;
  h.EasApiClient.requestFirstHop = async () => response('', 503);
  h.EasApiClient.doHttp = async (_url, _method, headers) => {
    if (!headers.has('Cookie')) {
      probes++;
      return response('<title>教务</title>');
    }
    return response('ok');
  };
  const renewal = renewalWith(h, async () => undefined);
  await renewal.renew(saved, 'session invalid');
  assert.equal(probes, 0);
  await h.tick(60001);
  await renewal.renew(saved, 'stored session expired');
  assert.equal(probes, 1);
});

test('EasSilentLogin polls faster when a CAS handler is provided', async () => {
  const h = setup();
  const cas = { advance: async () => true, submitted: () => false };
  const mounted = {};
  const pending = new h.EasSilentLogin(h.EasCampus.SHENZHEN, '1', h.EasCampusUrls.SHENZHEN_DIRECT_BASE, cas)
    .run((_url, _ctrl, login) => {
      mounted.login = login;
      return () => {};
    });
  mounted.login.attached();
  h.state.currentUrl = 'https://trust.hitsz.edu.cn/portal/';
  mounted.login.pageBegin(h.state.currentUrl);
  mounted.login.pageEnd(h.state.currentUrl);
  await flush();
  const initialCount = h.state.scripts.length;
  await h.tick(350);
  assert.ok(h.state.scripts.length > initialCount, 'expected 300ms poll to fire before 1500ms');
  mounted.login.cancel();
  assert.equal(await pending, undefined);
});

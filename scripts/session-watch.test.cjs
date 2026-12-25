const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const flush = async () => { for (let i = 0; i < 60; i++) await Promise.resolve(); };
const response = (body = '', statusCode = 200) => ({ statusCode, body, cookies: '', location: '' });
const shenzhenTerms = JSON.stringify({ code: 200, data: [{ xn: '2026-2027', xq: '1' }] });

function setup() {
  const cache = new Map();
  const timers = new Map();
  const prefStores = new Map();
  const hilogLines = [];
  let timerId = 0;
  const state = { now: 10000 };
  const setTimer = (cb, delay) => {
    const id = ++timerId;
    timers.set(id, { cb, time: state.now + (delay ?? 0) });
    return id;
  };
  const clearTimer = id => timers.delete(id);
  const clock = class extends Date { static now() { return state.now; } };
  const getPrefStore = name => {
    if (!prefStores.has(name)) {
      const map = new Map();
      prefStores.set(name, {
        map,
        getSync: (k, def) => map.has(k) ? map.get(k) : def,
        putSync: (k, v) => { map.set(k, v); },
        get: async (k, def) => map.has(k) ? map.get(k) : def,
        put: async (k, v) => { map.set(k, v); },
        delete: async k => { map.delete(k); },
        flush: async () => {}
      });
    }
    return prefStores.get(name);
  };
  const appState = new Map();
  global.AppStorage = { get: k => appState.get(k), setOrCreate: (k, v) => appState.set(k, v) };
  const preferences = {
    getPreferencesSync: (_ctx, opts) => getPrefStore(opts.name),
    getPreferences: async (_ctx, opts) => getPrefStore(opts.name)
  };
  const load = file => {
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file).exports;
    const mod = { exports: {} };
    cache.set(file, mod);
    const req = name => {
      if (name === '@kit.ArkData') return { preferences };
      if (name === '@kit.PerformanceAnalysisKit') {
        return {
          hilog: {
            info: (_d, tag, fmt, arg) => hilogLines.push({ tag, fmt, arg }),
            warn: (_d, tag, fmt, arg) => hilogLines.push({ tag, fmt, arg }),
            error() {}
          }
        };
      }
      if (name === '@kit.NetworkKit') return { http: { RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 'STRING' } } };
      if (name === '@kit.ArkTS') return { url: { URL: Object.assign(URL, { parseURL: URL.parse }) } };
      if (name === '@kit.BasicServicesKit') return { deviceInfo: { apiAvailable: () => true, sdkApiVersion: 26 } };
      if (name.startsWith('@kit.')) return {};
      assert.ok(name.startsWith('.'), name);
      return load(path.resolve(path.dirname(file), name + '.ets'));
    };
    const out = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    new Function('require', 'module', 'exports', 'setTimeout', 'clearTimeout', 'Date', out)(
      req, mod, mod.exports, setTimer, clearTimer, clock);
    return mod.exports;
  };
  async function tick(ms) {
    const end = state.now + ms;
    for (let guard = 0; guard < 200; guard++) {
      await flush();
      const next = [...timers.entries()].filter(([, t]) => t.time <= end).sort((a, b) => a[1].time - b[1].time)[0];
      if (!next) break;
      timers.delete(next[0]);
      state.now = next[1].time;
      next[1].cb();
    }
    state.now = end;
    await flush();
  }
  const { EasCampus, EasSession } = load('feature/eas/EasSession.ets');
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { EasApiClient } = load('feature/eas/EasApiClient.ets');
  const { EasSessionRenewal } = load('feature/eas/EasSessionRenewal.ets');
  const { EasSessionWatch } = load('feature/eas/EasSessionWatch.ets');
  const { EasAccess } = load('feature/eas/auth/EasAccess.ets');
  const { EasCampusUrls } = load('feature/eas/webLogin/EasWebLoginConfig.ets');
  const store = EasSessionStore.getInstance();
  store.store = getPrefStore('hitanext_store');
  const makeSession = (opts = {}) => {
    const s = new EasSession();
    s.campus = EasCampus.SHENZHEN;
    s.stuId = opts.stuId ?? 'fixture-student';
    s.webBaseUrl = opts.webBaseUrl ?? EasCampusUrls.SHENZHEN_DIRECT_BASE;
    s.demoMode = opts.demoMode ?? false;
    s.credentialRevision = opts.credentialRevision ?? 1;
    s.sessionGeneration = opts.sessionGeneration ?? 10;
    s.loginExpired = opts.loginExpired ?? false;
    if (opts.withCookies !== false) {
      s.webCookies.set('JSESSIONID', opts.jsession ?? 'secret-cookie-value');
      s.webCookies.set('route', 'secret-route-value');
    }
    return s;
  };
  const saveRaw = async s => {
    await store.store.put('eas_session_' + s.campus.toString(), s.encode());
  };
  return {
    state, timers, tick, prefStores, hilogLines, store,
    EasCampus, EasSession, EasApiClient, EasSessionRenewal, EasSessionWatch, EasAccess,
    makeSession, saveRaw
  };
}

test('unconfigured and demo sessions skip silently without probing or logging', async () => {
  const h = setup();
  h.EasAccess.visible(true);
  let httpCalls = 0;
  h.EasApiClient.doHttp = async () => { httpCalls++; return response(shenzhenTerms); };
  await h.saveRaw(h.makeSession({ credentialRevision: 0 }));
  h.EasSessionWatch.enterForeground();
  await flush();
  assert.equal(httpCalls, 0);
  assert.equal(h.hilogLines.length, 0);

  await h.saveRaw(h.makeSession({ demoMode: true, credentialRevision: 1 }));
  h.EasSessionWatch.enterForeground();
  await flush();
  assert.equal(httpCalls, 0);
  assert.equal(h.hilogLines.length, 0);
});

test('double cold-start enterForeground is idempotent while leaveForeground cancels before Stage 2', async () => {
  const h = setup();
  h.EasAccess.visible(true);
  await h.saveRaw(h.makeSession());
  let releaseLoad;
  const origLoad = h.store.load.bind(h.store);
  let loadCount = 0;
  h.store.load = async campus => {
    if (++loadCount === 1) await new Promise(r => { releaseLoad = r; });
    return origLoad(campus);
  };
  let probes = 0;
  h.EasApiClient.doHttp = async () => { probes++; return response(shenzhenTerms); };
  h.EasSessionWatch.enterForeground();
  h.EasSessionWatch.enterForeground();
  releaseLoad();
  await flush();
  assert.equal(probes, 1);
  assert.ok(h.hilogLines.some(l => l.tag === 'HitaSessionWatch' && l.arg === '已连接'));

  // Leaving foreground while probing prevents Stage 2 renewal from running.
  let releaseHttp;
  let renewCalls = 0;
  h.store.load = origLoad;
  h.EasSessionRenewal.getInstance().renew = async () => { renewCalls++; return true; };
  h.EasApiClient.doHttp = async () => new Promise(r => { releaseHttp = r; });
  h.EasSessionWatch.enterForeground();
  await flush();
  h.EasSessionWatch.leaveForeground();
  h.EasAccess.visible(false);
  releaseHttp(response('', 401));
  await flush();
  assert.equal(renewCalls, 0);
});

test('locally expired session skips probing and triggers stored session expired renewal', async () => {
  const h = setup();
  h.EasAccess.visible(true);
  await h.saveRaw(h.makeSession({ loginExpired: true }));
  let httpCalls = 0;
  const renews = [];
  h.EasApiClient.doHttp = async () => { httpCalls++; return response(shenzhenTerms); };
  h.EasSessionRenewal.getInstance().renew = async (session, reason, active) => {
    renews.push({ stuId: session.stuId, reason, isActive: active() });
    return true;
  };
  h.EasSessionWatch.enterForeground();
  await flush();
  assert.equal(httpCalls, 0);
  assert.deepEqual(renews, [{ stuId: 'fixture-student', reason: 'stored session expired', isActive: true }]);
  assert.ok(h.hilogLines.some(l => l.tag === 'HitaSessionWatch' && l.fmt === 'Foreground check status=stored-expired'));
});

test('live probe CONNECTED runs on every foreground entry without debounce', async () => {
  const h = setup();
  h.EasAccess.visible(true);
  await h.saveRaw(h.makeSession());
  let probes = 0;
  let renewCalls = 0;
  h.EasSessionRenewal.getInstance().renew = async () => { renewCalls++; return true; };
  h.EasApiClient.doHttp = async () => {
    probes++;
    return response(shenzhenTerms);
  };
  h.EasSessionWatch.enterForeground();
  await flush();
  h.EasSessionWatch.enterForeground();
  await flush();
  assert.equal(probes, 2);
  assert.equal(renewCalls, 0);
  assert.equal(h.hilogLines.filter(l => l.tag === 'HitaSessionWatch' && l.arg === '已连接').length, 2);
});

test('network and 503 failures log UNKNOWN without marking expired or calling renew', async () => {
  for (const resp of [response('', 0), response('down', 503)]) {
    const h = setup();
    h.EasAccess.visible(true);
    await h.saveRaw(h.makeSession());
    let renewCalls = 0;
    h.EasSessionRenewal.getInstance().renew = async () => { renewCalls++; return true; };
    h.EasApiClient.doHttp = async () => resp;
    h.EasSessionWatch.enterForeground();
    await flush();
    assert.equal(renewCalls, 0);
    assert.equal((await h.store.load(h.EasCampus.SHENZHEN)).loginExpired, false);
    assert.ok(h.hilogLines.some(l => l.tag === 'HitaSessionWatch' && l.arg === '无法验证'));
  }
});

test('server 401 triggers Stage 2 session invalid renewal and waits past probe timeout without truncation', async () => {
  const h = setup();
  h.EasAccess.visible(true);
  await h.saveRaw(h.makeSession());
  let releaseRenew;
  const renews = [];
  h.EasApiClient.doHttp = async () => response('', 401);
  h.EasSessionRenewal.getInstance().renew = async (session, reason) => {
    renews.push({ reason, loginExpired: session.loginExpired });
    await new Promise(r => { releaseRenew = r; });
    return true;
  };
  h.EasSessionWatch.enterForeground();
  await flush();
  assert.deepEqual(renews, [{ reason: 'session invalid', loginExpired: true }]);
  await h.tick(9000);
  // Still awaiting Stage 2 renewal; a concurrent foreground entry must not start a duplicate check.
  let extraProbes = 0;
  h.EasApiClient.doHttp = async () => { extraProbes++; return response(shenzhenTerms); };
  h.EasSessionWatch.enterForeground();
  await flush();
  assert.equal(extraProbes, 0);
  releaseRenew();
  await flush();
  const logged = JSON.stringify(h.hilogLines);
  assert.equal(logged.includes('secret-cookie-value'), false);
  assert.equal(logged.includes('secret-route-value'), false);
  assert.ok(h.hilogLines.some(l => l.tag === 'HitaSessionWatch' && l.arg === '已过期'));
});

test('missing local cookies never pass session invalid to renewal', async () => {
  const h = setup();
  h.EasAccess.visible(true);
  await h.saveRaw(h.makeSession({ withCookies: false, loginExpired: false }));
  const calls = [];
  h.EasSessionRenewal.getInstance().attach(async (_campus, _type, _base, _onInteraction, expected) => {
    calls.push(expected);
    return undefined;
  }, true);
  h.EasSessionWatch.enterForeground();
  await flush();
  assert.equal(calls.length, 1);
  assert.equal(calls[0], undefined, 'missing cookies must never authorize credential submission');
});

test('a fast foreground return queues exactly one fresh check after an obsolete 401',async()=>{
  const h=setup();
  await h.saveRaw(h.makeSession());
  let release;
  let renewed=0;
  h.EasApiClient.doHttp=async()=>new Promise(r=>{release=r;});
  h.EasSessionRenewal.getInstance().renew=async(s,reason,active)=>{
    assert.ok(active()); renewed++;return true;
  };
  h.EasAccess.visible(true);h.EasSessionWatch.enterForeground();await flush();
  h.EasAccess.visible(false);h.EasSessionWatch.leaveForeground();
  h.EasAccess.visible(true);h.EasSessionWatch.enterForeground();h.EasSessionWatch.enterForeground();
  release(response('',401));await flush();await flush();
  assert.equal(renewed,1);
});

test('browsing another campus affects the sheet only, not timetable or business campus',async()=>{
  const h=setup();
  const s=h.makeSession({credentialRevision:0});
  assert.ok(await h.store.save(s));
  await h.store.setSheetCampus(h.EasCampus.WEIHAI);
  assert.equal(await h.store.loadSheetCampus(),h.EasCampus.WEIHAI);
  assert.equal(await h.store.loadLastCampus(),h.EasCampus.SHENZHEN);
  assert.equal((await h.store.loadPreferred()).stuId,s.stuId);
});

test('preference failures preserve the prior binding on create, update and deletion',async()=>{
  for(const action of ['create','update','delete']) {
    for(const op of ['put','flush']) {
      const h=setup();
      const s=h.makeSession({credentialRevision:action==='create'?0:7});
      await h.saveRaw(s);
      let changes=0;
      h.store.bindCredentialRemoval(async()=>{changes++;});
      const original=h.store.store[op];
      let fail=true;
      h.store.store[op]=async(...args)=>{if(fail){fail=false;throw Error('storage');}return original(...args);};
      await assert.rejects(h.store.configureCredentials(s,action==='delete'?undefined:async()=>{changes++;}));
      assert.equal(changes,0);
      assert.equal((await h.store.load(s.campus)).credentialRevision,s.credentialRevision);
    }
  }
});

test('asset failure rolls settings back; trust is disabled by default and clears on deletion',async()=>{
  const h=setup();
  const s=h.makeSession({credentialRevision:0});
  await h.saveRaw(s);
  h.store.bindCredentialRemoval(async()=>{});
  await assert.rejects(h.store.configureCredentials(s,async()=>{throw Error('asset');},true));
  assert.equal((await h.store.load(s.campus)).credentialRevision,0);
  assert.equal((await h.store.load(s.campus)).trustDevice,false);
  await h.store.configureCredentials(s,async()=>{},true);
  const enabled=await h.store.load(s.campus);
  assert.equal(enabled.trustDevice,true);
  await h.store.configureCredentials(enabled);
  assert.equal((await h.store.load(s.campus)).trustDevice,false);
});

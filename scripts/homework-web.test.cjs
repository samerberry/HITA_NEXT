const assert = require('node:assert/strict');
const test = require('node:test');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets/feature/learning/platform');
const source = fs.readFileSync(path.join(root, 'HomeworkWebLogin.ets'), 'utf8');
const direct = 'https://grader.hitsz.edu.cn';
const gateway = 'https://grader-hitsz-edu-cn-s.hitsz.edu.cn';
const rain = 'https://changjiang.yuketang.cn';
const cas = 'https://ids.hit.edu.cn/authserver/login';
const flush = async () => { for (let i = 0; i < 6; i++) await Promise.resolve(); };

function setup(origin = direct, platform = origin === rain ? 'rain' : 'grader') {
  const state = { url: '', raw: '', reads: [], sessions: [], visits: [], stopped: 0, timers: new Map() };
  const webview = {
    WebviewController: class {
      getUrl() { return state.url; }
      loadUrl(url) { state.visits.push(url); state.url = url; }
      stop() { state.stopped++; }
    },
    WebCookieManager: {
      fetchCookie: async (...args) => {
        state.reads.push(args);
        return state.delay ? state.delay() : state.raw;
      }
    }
  };
  const cache = new Map();
  function load(name) {
    if (name === '@kit.ArkWeb') return { webview };
    if (name === '@kit.ArkTS') return { JSON };
    if (cache.has(name)) return cache.get(name);
    let input = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
    if (name === './HomeworkWebLogin') {
      input = input.substring(0, input.indexOf('\n  @Builder')) + '\n}\nexport { allowedNavigation };';
      input = input.replace(/@(?:Component|State|Prop)\s+/g, '').replace('export struct', 'export class');
    }
    const js = ts.transpileModule(input, {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    const out = {};
    new Function('require', 'exports', 'setInterval', 'clearInterval', js)(
      load, out, fn => { state.timers.set(1, fn); return 1; }, id => state.timers.delete(id)
    );
    cache.set(name, out);
    return out;
  }
  const { HomeworkWebLogin, allowedNavigation } = load('./HomeworkWebLogin');
  const page = new HomeworkWebLogin();
  Object.assign(page, { origin, platform, onSession: session => state.sessions.push(session) });
  page.aboutToAppear();
  return {
    page, state, allowedNavigation,
    async visit(url) { state.url = url; page.begin(url); page.end(url); await flush(); },
    async tick() { for (const fn of state.timers.values()) fn(); await flush(); }
  };
}

test('Homework web view uses private cookies without touching a login form or global school sessions', () => {
  assert.match(source, /incognitoMode:\s*true/);
  assert.match(source, /\.fileAccess\(false\)/);
  assert.match(source, /\.onConsole\(\(\) => true\)/);
  assert.match(source, /\.onOverrideUrlLoading\(/);
  assert.match(source, /\.onLoadIntercept\(/);
  assert.match(source, /\.onHttpErrorReceive\(/);
  assert.match(source, /HeaderActionButton\(\{ label: '读取'/);
  assert.doesNotMatch(source, /fetchAllCookies|clearAllCookies|clearSessionCookie|document\.cookie|querySelector|hilog|console\.log/);
});

test('Homework navigation permits only the selected HTTPS platform and its identity pages', () => {
  const { allowedNavigation: allowed } = setup();
  for (const [platform, origin] of [['grader', direct], ['grader', gateway], ['rain', rain]]) {
    assert.equal(allowed(platform, origin, origin + ':443/login?next=x#page'), true);
    for (const url of [origin + '.example/home', origin + '@foreign.example/', origin + ':8443/',
      'https://user@' + origin.substring(8), origin.replace('https:', 'http:'), origin + '\\@host/',
      'javascript:alert(1)', 'file:///data', 'https://foreign.example/?continue=' + origin]) {
      assert.equal(allowed(platform, origin, url), false, url);
    }
  }
  assert.equal(allowed('grader', direct, cas), true);
  assert.equal(allowed('grader', gateway, cas), true);
  assert.equal(allowed('grader', direct, gateway + '/home'), false);
  assert.equal(allowed('grader', gateway, direct + '/home'), false);
  assert.equal(allowed('grader', gateway, 'https://trust.hitsz.edu.cn/portal/shortcut.html'), true);
  assert.equal(allowed('grader', gateway, 'https://ids-hit-edu-cn-s.hitsz.edu.cn/authserver/login'), true);
  assert.equal(allowed('rain', rain, cas), false);
  assert.equal(allowed('rain', rain, 'https://www.yuketang.cn/'), true);
  assert.equal(allowed('rain', direct, direct + '/home'), false);
  assert.ok(setup('https://unknown.example').page.failure);
});

test('Grader gateway enters SSO once, and never reads cookies on the CAS and trust pages', async () => {
  const h = setup(gateway);
  assert.equal(h.page.entry(), gateway + '/home');
  h.state.raw = 'trust=valid';
  await h.visit('https://trust.hitsz.edu.cn/portal/shortcut.html');
  await h.visit(cas);
  assert.equal(h.state.reads.length, 0);
  await h.visit(gateway + '/home');
  assert.deepEqual(h.state.visits, [gateway + '/api/login/sso']);
  await h.visit(gateway + '/home');
  await h.tick();
  assert.equal(h.state.visits.length, 1);
  h.state.raw = 'trust=valid; sessionid=grader-fixture';
  await h.visit(gateway + '/');
  assert.equal(h.state.sessions.length, 1);
  assert.equal(h.state.sessions[0].origin, gateway);
  assert.equal(h.state.sessions[0].cookie, h.state.raw);
  for (const call of h.state.reads) assert.deepEqual(call, [gateway + '/', true, true]);
});

test('Grader direct waits for the candidate page, deduplicates failures and allows a manual retry', async () => {
  const h = setup();
  assert.equal(h.page.entry(), direct + '/api/login/sso');
  h.state.raw = 'sessionid=fixture; unrelated=ignore';
  await h.visit(direct + '/api/auth/callback?code=example');
  assert.equal(h.state.reads.length, 0);
  await h.visit(direct + '/courses/');
  assert.equal(h.state.sessions[0].cookie, 'sessionid=fixture');
  h.page.errorText = '读取失败';
  h.state.raw = 'csrftoken=changed; sessionid=fixture';
  await h.tick();
  await h.visit(direct + '/home');
  assert.equal(h.state.sessions.length, 1);
  h.page.busy = true;
  await h.page.read(true);
  assert.equal(h.state.sessions.length, 1);
  h.page.busy = false;
  await h.page.read(true);
  assert.equal(h.state.sessions.length, 2);
  h.state.raw = 'sessionid=changed';
  await h.tick();
  assert.equal(h.state.sessions.length, 3);
  assert.equal(h.state.visits.length, 0);
});

test('Rain login detects a same-page session without navigation and never reads the alternate site', async () => {
  const h = setup(rain);
  assert.equal(h.page.entry(), rain + '/');
  await h.visit('https://www.yuketang.cn/');
  assert.equal(h.state.reads.length, 0);
  await h.visit(rain + '/');
  assert.equal(h.state.sessions.length, 0);
  h.state.raw = 'session_id=rain; unrelated=ignore';
  await h.tick();
  await h.tick();
  assert.equal(h.state.sessions.length, 1);
  assert.equal(h.state.sessions[0].platform, 'rain');
  assert.equal(h.state.sessions[0].cookie, 'session_id=rain');
  for (const call of h.state.reads) assert.deepEqual(call, [rain + '/', true, true]);
  h.page.aboutToDisappear();
  assert.equal(h.state.timers.size, 0);
});

test('Late browser callbacks cannot publish after navigation, an HTTP failure or sheet dismissal', async () => {
  for (const end of ['navigate', 'error', 'close']) {
    const h = setup();
    let release;
    h.state.delay = () => new Promise(resolve => { release = resolve; });
    await h.visit(direct + '/home');
    await h.tick();
    assert.equal(h.state.reads.length, 1);
    if (end === 'navigate') await h.visit(cas);
    if (end === 'error') h.page.loadError(h.state.url);
    if (end === 'close') h.page.aboutToDisappear();
    release('sessionid=late');
    await flush();
    assert.equal(h.state.sessions.length, 0);
    assert.equal(h.state.visits.length, 0);
  }
});

test('A failed page blocks automation until retry and never replays an OAuth callback', async () => {
  const h = setup();
  h.state.url = direct + '/home?code=one-time';
  h.page.begin(h.state.url);
  h.page.loadError(direct + '/home?code=old');
  assert.equal(h.page.failure, '');
  h.page.loadError(h.state.url);
  assert.ok(h.page.failure);
  h.page.end(h.state.url);
  await h.tick();
  assert.equal(h.state.reads.length, 0);
  h.page.retry();
  assert.equal(h.page.pendingUrl, direct + '/api/login/sso');
  h.page.deadline = 1;
  await h.tick();
  assert.match(h.page.failure, /超时/);
});

test('ArkWeb no-cookie responses still start gateway SSO, while stuck cookie reads cannot publish after timeout', async () => {
  const h = setup(gateway);
  h.state.delay = async () => { throw { code: 17100002 }; };
  await h.visit(gateway + '/home');
  assert.deepEqual(h.state.visits, [gateway + '/api/login/sso']);
  let release;
  h.state.delay = () => new Promise(resolve => { release = resolve; });
  await h.visit(gateway + '/home');
  h.page.deadline = 1;
  await h.tick();
  assert.match(h.page.failure, /超时/);
  release('sessionid=late');
  await flush();
  assert.equal(h.state.sessions.length, 0);
});

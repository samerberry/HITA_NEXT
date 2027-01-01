const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

// Exercise the real request, authentication and redirect policy. Replace only the transport and storage.
const directory = path.resolve(__dirname, '../entry/src/main/ets/feature/eas');
const cache = new Map();
function load(name) {
  const file = path.resolve(directory, name);
  if (cache.has(file)) return cache.get(file).exports;
  const mod = { exports: {} };
  cache.set(file, mod);
  const req = dependency => {
    if (dependency === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (dependency.startsWith('@kit.')) return {};
    assert.ok(dependency.startsWith('.'), dependency);
    return load(path.resolve(path.dirname(file), dependency + '.ets'));
  };
  const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', js)(req, mod, mod.exports);
  return mod.exports;
}

const { ShenzhenCourseSubmission: Submission } = load('data/ShenzhenCourseSubmission.ets');
const { ShenzhenCourseCatalog: Catalog } = load('data/ShenzhenCourseCatalog.ets');
const { parseShenzhenWebTerms } = load('data/ShenzhenWebTimetableParser.ets');
const { EasSession, EasCampus } = load('EasSession.ets');
const { EasApiClient } = load('EasApiClient.ets');
const { EasSessionStore } = load('EasSessionStore.ets');
const { EasAccess } = load('auth/EasAccess.ets');
const { EasCampusUrls } = load('webLogin/EasWebLoginConfig.ets');
const selected = '/Xsxk/queryYxkc';
const submit = '/Xsxk/addGouwuche';
const reply = (json, statusCode = 200) => ({
  statusCode, body: typeof json === 'string' ? json : JSON.stringify(json), cookies: '', location: ''
});

function scenario(base = EasCampusUrls.SHENZHEN_PROXY_BASE) {
  EasAccess.visible(true);
  const session = new EasSession();
  session.stuId = 'fixture';
  session.sessionGeneration = 5;
  session.webBaseUrl = base;
  session.webCookies.set('SESSION', 'synthetic');
  const term = parseShenzhenWebTerms('[{"xn":"2026-2027","xq":"2","xnxq":"2026-2027-2"}]')[0];
  const course = Catalog.parse(JSON.stringify({ kxrwList: [
    { kcmc: '示例课程', rwh: 'task', id: 'row+/=&', xkfsdm: 'mode+1' }
  ] }), false, 1, 'mode+1').courses[0];
  const page = { yxkcList: { list: [], total: 0 }, xsxkPage: { p_dqxn: '2026-2027', p_dqxq: '1' } };
  const state = {
    session, term, course, page, active: true, calls: [], expired: 0, renewals: 0,
    saved: EasSession.decode(session.encode()), user: { yhdm: 'fixture', rolecode: ['01', '00'] },
    outcome: reply({ code: 200, content: { message: '待核对', jg: '1' } })
  };
  state.run = () => Submission.submit(session, term, course, () => state.active);
  state.writes = () => state.calls.filter(call => call.route === submit);
  EasSessionStore.getInstance = () => ({
    load: async () => { state.onLoad?.(); return state.saved; },
    loadPreferred: async () => { state.beforeWrite?.(); return state.preferred ?? state.saved; },
    markExpired: async () => { state.expired++; }
  });
  EasApiClient.setDefaultReloginHandler(async () => { state.renewals++; return false; });
  EasApiClient.doHttp = async (url, method, headers, body, timeoutMs, cache, redirects) => {
    const route = url.slice(base.length);
    state.calls.push({ route, method, headers, fields: new URLSearchParams(body), cache, redirects });
    if (route === '/user/me') return reply({ code: 200, content: state.user });
    if (route === selected) {
      state.onQuery?.();
      return state.context ?? reply({ code: 200, content: state.page });
    }
    if (route === submit) {
      state.onDispatch?.();
      return state.outcome;
    }
    throw new Error('Unexpected endpoint');
  };
  return state;
}

test('uses the selection term, current teaching context, private pool id and one form POST per confirmation', async () => {
  for (const base of [EasCampusUrls.SHENZHEN_PROXY_BASE, EasCampusUrls.SHENZHEN_DIRECT_BASE]) {
    const state = scenario(base);
    state.page.xkgzszOne = { p_dqxnxq: 'server-current', p_sfgldjr: '1', p_sfhlctkc: 1, sfhllrlkc: '1' };
    const pending = state.run();
    assert.equal((await state.run()).status, 'blocked');
    const result = await pending;
    assert.equal(result.status, 'accepted');
    assert.equal(result.message, '待核对');
    assert.deepEqual(state.calls.map(c => c.route), ['/user/me', selected, submit]);
    const [, init, write] = state.calls;
    assert.equal(init.fields.get('p_xkfsdm'), 'mode+1');
    assert.equal(init.fields.get('p_sfmxzj'), '0');
    assert.ok(!init.fields.has('p_id'));
    assert.equal(write.method, 'POST');
    assert.equal(write.headers.get('RoleCode'), '00');
    assert.equal(write.headers.get('Origin'), base);
    assert.equal(write.headers.get('Referer'), base + '/Xsxk/query/1');
    assert.equal(write.headers.get('X-Requested-With'), 'XMLHttpRequest');
    assert.match(write.headers.get('Content-Type'), /^application\/x-www-form-urlencoded/);
    assert.ok(state.calls.every(c => !c.cache && !c.redirects));
    assert.deepEqual(Object.fromEntries(write.fields), {
      cxsfmt: '0', p_pylx: '1', mxpylx: '1', p_xn: '2026-2027', p_xq: '2', p_xnxq: '2026-2027-2',
      p_xkfsdm: 'mode+1', p_sfxsgwckb: '1', p_sfhlctkc: '1', p_sfhllrlkc: '1', p_gjz: '', p_xiaoqu: '',
      p_kkyx: '', p_kclb: '', p_kkxnxq: '', p_kxsj_xqj: '', p_kxsj_ksjc: '', p_kxsj_jsjc: '',
      p_kcdm_js: '', p_kcdm_cxrw: '', p_kc_gjz: '', p_xzcxtjz_nj: '', p_xzcxtjz_yx: '', p_xzcxtjz_zy: '',
      p_xzcxtjz_zyfx: '', p_xzcxtjz_bj: '', p_skyy: '', p_chaxunxh: '', p_skjs: '', p_xkxs: '', p_dyc: '',
      p_chaxunxkfsdm: '', p_dqxn: '2026-2027', p_dqxq: '1', p_dqxnxq: 'server-current', p_sfgldjr: '1',
      p_sfredis: '0', p_sfsyxkgwc: '0', p_xktjz: 'rwtjzyx', p_id: 'row+/=&', pageNum: '1', pageSize: '18'
    });
  }
});

test('business rejection survives HTTP 503 and page context accepts the short-form keys', async () => {
  const state = scenario();
  state.page.xsxkPage = { dqxn: '2025-2026', dqxq: 3, xkgzszOne: { sfgldjr: '1' } };
  state.outcome = reply({ code: 200, msg: null, content: { jg: '-1', message: '名额已满' } }, 503);
  const result = await state.run();
  assert.equal(result.status, 'rejected');
  assert.equal(result.message, '名额已满');
  assert.equal(state.writes()[0].fields.get('p_dqxnxq'), '2025-20263');
  assert.equal(state.writes()[0].fields.get('p_sfgldjr'), '1');
  assert.equal(state.expired, 0);
  state.outcome = reply({ jg: -1, msg: '时间冲突' });
  assert.equal((await state.run()).message, '时间冲突');
});

test('never retries, redirects or infers acceptance from an ambiguous response', async () => {
  for (const response of [
    reply('', 0), reply('', 503), reply('成功'), reply('<html>private</html>'), reply({ success: true }),
    reply({ code: 200, msg: '成功', content: { jg: '0' } }), reply({ jg: 1, success: false }),
    reply({ jg: -1, content: { jg: 1 } }), reply({ jg: 1 }, 401),
    { ...reply('', 307), location: 'https://example.invalid/' }, { ...reply('', 307), location: '/Xsxk/addGouwuche' }
  ]) {
    const state = scenario();
    state.outcome = response;
    const result = await state.run();
    assert.equal(result.status, 'unknown');
    assert.doesNotMatch(result.message, /private|成功|fixture/);
    assert.deepEqual(state.calls.map(c => c.route), ['/user/me', selected, submit]);
    assert.equal(state.renewals, 0);
    assert.equal(state.expired, response.statusCode === 401 ? 1 : 0);
  }
  const state = scenario();
  state.onDispatch = () => { throw new Error('transport'); };
  assert.equal((await state.run()).status, 'unknown');
  assert.equal(state.writes().length, 1);
});

test('wrong campus, demo, missing identifiers and inactive screens cannot even start the check', async () => {
  for (const invalid of [
    s => { s.session.campus = EasCampus.BENBU; }, s => { s.session.campus = EasCampus.WEIHAI; },
    s => { s.session.stuId = ''; }, s => { s.session.demoMode = true; },
    s => { s.session.webBaseUrl = 'https://example.invalid'; }, s => { s.course.selectionRequestID = ''; },
    s => { s.course.selectionModeID = 'yixuan'; }, s => { s.course.selectionModeID = ''; },
    s => { s.term.termCode = ''; }, s => { s.course.key = ''; }, s => { s.active = false; },
    s => { s.course.allowsSelection = false; }
  ]) {
    const state = scenario();
    invalid(state);
    assert.equal((await state.run()).status, 'blocked');
    assert.equal(state.calls.length, 0);
  }
});

test('requires a fresh matching student, term, mode and open context without a duplicate', async () => {
  for (const invalid of [
    s => { s.user.yhdm = 'different'; }, s => { s.user.rolecode = ['03']; },
    s => { s.page.xsxkPage = {}; }, s => { s.page.xsxkPage.p_xq = '1'; },
    s => { s.page.xkgzszOne = { xkfsdm: 'different' }; }, s => { s.page.xsxkPage.zksfkt = '0'; },
    s => { s.page.xkgzszList = [{ xkfsdm: 'mode+1', sfkt: '0' }]; },
    s => { s.page.yxkcList.list.push({ rwh: 'task', kcmc: '示例课程' }); },
    s => { s.context = reply({ code: 503, content: s.page }); }, s => { s.context = reply('not JSON'); },
    s => { s.onQuery = () => { s.course.selectionRequestID = 'changed'; }; },
    s => { s.onQuery = () => { s.term.selectionCode = 'changed'; }; },
    s => { s.onQuery = () => { s.active = false; }; },
    s => { s.preferred = new EasSession(); },
    s => { s.beforeWrite = () => { s.onLoad = () => { s.active = false; }; }; },
    s => { s.beforeWrite = () => { s.onLoad = () => { EasAccess.visible(false); }; }; },
    s => { s.beforeWrite = () => { s.onLoad = () => { s.saved.sessionGeneration++; }; }; },
    s => { s.beforeWrite = () => { s.onLoad = () => { s.saved.stuId = 'different'; }; }; }
  ]) {
    const state = scenario();
    invalid(state);
    assert.equal((await state.run()).status, 'blocked', String(invalid));
    assert.equal(state.writes().length, 0, String(invalid));
  }
});

test('checks the teaching system window in Beijing time, prefers the specific flag and never requires repeat enrollment', () => {
  const original = Date.now;
  try {
    Date.now = () => Date.parse('2026-09-01T01:00:00Z');
    assert.equal(Submission.closed({ startsAt: '2026-09-01 09:00:01' }), true);
    assert.equal(Submission.closed({ startsAt: '2026-09-01 09:00:00', endsAt: '2026-09-01' }), false);
    assert.equal(Submission.closed({ endsAt: '2026-09-01 08:59:59' }), true);
    assert.equal(Submission.closed({ allowsSelection: true, isGloballyOpen: false }), false);
    assert.equal(Submission.closed({ isRepeatSelectionOpen: false }), false);
    assert.equal(Submission.closed({ isGloballyOpen: false }), true);
    assert.equal(Submission.closed({ startsAt: '待定' }), false);
  } finally {
    Date.now = original;
  }
});

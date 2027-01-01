const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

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

const { EasCourseItem, EasTermItem } = load('model/EasModels.ets');
const { EasSession, EasCampus } = load('EasSession.ets');
const { EasApiClient } = load('EasApiClient.ets');
const { EasDataProvider } = load('EasDataProvider.ets');
const { BenbuExperimentService: Labs } = load('BenbuExperimentService.ets');
const { SelectedCourseReader: Reader } = load('data/SelectedCourseReader.ets');
const { ShenzhenSelectionPreview: Preview } = load('data/ShenzhenSelectionPreview.ets');
const active = () => true;
const term = () => Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '2', isCurrent: false });
function session(campus = EasCampus.BENBU) {
  const value = new EasSession();
  value.campus = campus;
  value.stuId = 'SYNTH101';
  value.webCookies.set('JSESSIONID', 'fixture');
  return value;
}
const row = fields => Object.assign(new EasCourseItem(), {
  name: '高等数学', code: 'MATH', classroom: '正心101', teacher: '甲', dayOfWeek: 1,
  beginSection: 1, sectionCount: 2, weekNumbers: [1, 2], credit: 3, courseProperty: '必修'
}, fields);
const ordinary = '<table class="addlist_01"><tr><th>课表</th></tr><tr><td>上午</td><td>第1,2节</td>' +
  '<td>高等数学<br>张三[1]周 正心101</td><td></td><td></td><td></td><td></td><td></td><td></td></tr></table>';
const reply = body => ({ statusCode: 200, body, cookies: '', location: '' });

test('ordinary timetables request the selected term on each campus, omitting undated labs only in preview', async t => {
  const normal = t.mock.method(Labs, 'getExperiments', async () => [row({ name: '当前学期物理实验' })]);
  const electronic = t.mock.method(Labs, 'getElectronicExperiments', async () => []);
  const calls = [];
  const provider = new EasDataProvider({
    async request(user, _config, endpoint, options) {
      calls.push({ campus: user.campus, endpoint, options });
      return reply('<select name="xnxq"><option value="2026-20271">秋</option>' +
        '<option selected value="2026-20272">春</option></select>' + ordinary);
    }
  });
  for (const campus of [EasCampus.BENBU, EasCampus.WEIHAI]) {
    const result = await Reader.read(provider, session(campus), term(), active);
    const call = calls.at(-1);
    assert.equal(call.campus, campus);
    assert.equal(call.endpoint, '/kbcx/queryGrkb');
    assert.equal(new URLSearchParams(call.options.body).get('xnxq'), '2026-20272');
    assert.equal(call.options.useCache, false);
    assert.deepEqual(result.map(item => item.name), ['高等数学']);
    assert.deepEqual(result[0].lines, ['1周,星期一第1-2节 正心101']);
    assert.equal(Preview.build(result, undefined, []).events.length, 1);
  }
  assert.equal(calls.length, 2);
  assert.equal(normal.mock.callCount() + electronic.mock.callCount(), 0);
  const imported = await provider.getTimetableOfTerm(session(), term());
  assert.equal(normal.mock.callCount(), 1);
  assert.equal(electronic.mock.callCount(), 1);
  assert.ok(imported.some(item => item.name === '当前学期物理实验'));
});

test('Benbu graduates use the verified identity and the selected semester on gcourse', async t => {
  const user = session();
  user.setStudentType('2');
  user.gcourseCookies.set('JSESSIONID', 'gcourse-fixture');
  const provider = new EasDataProvider({
    async request(_user, _config, endpoint) {
      assert.match(endpoint, /getXsJbxx/);
      return reply(JSON.stringify({ isSuccess: true, module: { data: { XH: 'SYNTH101' } } }));
    }
  });
  const request = t.mock.method(EasApiClient, 'doHttp', async url => {
    assert.equal(new URL(url).pathname, '/kbgl/queryXsckcbyy');
    assert.equal(new URL(url).searchParams.get('xnxq'), '2026-20272');
    assert.equal(new URL(url).searchParams.get('xh'), 'SYNTH101');
    return reply(JSON.stringify([{ JCMC: '5,6', TUES: '算法导论[1-4周]虚构楼303[教师丙，必修]' }]));
  });
  const result = await Reader.read(provider, user, term(), active);
  assert.equal(request.mock.callCount(), 1);
  assert.deepEqual(result.map(item => item.name), ['算法导论']);
  assert.equal(Preview.build(result, undefined, []).events.length, 4);
});

test('unpublished schedules stay empty and wrong semester, login and network errors propagate', async () => {
  const read = response => Reader.read(new EasDataProvider({ request: async () => response }), session(), term(), active);
  assert.deepEqual(await read(reply('<table class="addlist_01"></table>')), []);
  await assert.rejects(read(reply('<select name="xnxq"><option value="2026-20271" selected>秋</option></select>' +
    ordinary)), /所选学期/);
  await assert.rejects(read(reply('<form action="/login"><input name="password"></form>')), /登录/);
  await assert.rejects(read({ statusCode: 0, body: '' }), /网络/);
});

test('repeat slots merge weeks and teachers without duplicate credits or write identifiers', () => {
  const items = Reader.convert([row(), row({ teacher: '乙', weekNumbers: [5, 3, 2] }),
    row({ dayOfWeek: 4, weekNumbers: [2], classroom: '正心202' }), row({ code: 'MATH2' })]);
  assert.equal(items.length, 2);
  assert.notEqual(items[0].key, items[1].key);
  assert.equal(items[0].teacher, '甲、乙');
  assert.equal(items[0].credits, 3);
  assert.equal(items[0].natureName, '必修');
  assert.equal(items[0].selectionRequestID, '');
  assert.equal(items[0].selectionModeID, '');
  assert.deepEqual(items[0].lines, ['1-3、5周,星期一第1-2节 正心101', '2周,星期四第1-2节 正心202']);
  assert.equal(Preview.build([items[0]], undefined, []).events.length, 5);
});

test('incomplete schedules remain in the course list and never claim complete grid coverage', () => {
  const items = Reader.convert([row(), row({ weekNumbers: [] }), row({ name: '新课', beginSection: 0 }),
    row({ name: ' ' })]);
  assert.deepEqual(items.map(item => item.name), ['高等数学', '新课']);
  const preview = Preview.build(items, undefined, []);
  assert.equal(preview.events.length, 0);
  assert.equal(preview.incomplete.length, 2);
});

test('cancelled, anonymous, demo or changed-account requests never yield a preview', async () => {
  const provider = { async getTimetableOfTerm() { throw new Error('unexpected'); } };
  await assert.rejects(Reader.read(provider, session(), term(), () => false), /取消/);
  await assert.rejects(Reader.read(provider, new EasSession(), term(), active), /登录/);
  await assert.rejects(Reader.read(provider, Object.assign(session(), { demoMode: true }), term(), active), /登录/);
  await assert.rejects(Reader.read(provider, session(), new EasTermItem(), active), /学期/);
  for (const mutate of [(s) => s.sessionGeneration++, (s) => s.stuId = 'OTHER', (s) => s.setStudentType('2'),
    (s) => s.campus = EasCampus.WEIHAI, (_s, t) => t.termCode = '1']) {
    await assert.rejects(Reader.read({ async getTimetableOfTerm(s, t) { mutate(s, t); return [row()]; } },
      session(), term(), active), /取消/);
  }
});

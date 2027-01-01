const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets/feature/eas');
const cache = new Map();
function load(file) {
  const full = path.resolve(root, file + '.ets');
  if (cache.has(full)) return cache.get(full);
  const exports = {};
  cache.set(full, exports);
  const js = ts.transpileModule(fs.readFileSync(full, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'exports', js)(name => {
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (name.startsWith('@kit.')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(full), name));
  }, exports);
  return exports;
}

const { WeihaiSelectionReader: Reader } = load('data/WeihaiSelectionReader');
const { EasApiClient: Client } = load('EasApiClient');
const { EasCampus, EasSession } = load('EasSession');
const { EasCourseItem, EasTermItem } = load('model/EasModels');
const { ShenzhenSelectionPreview: Preview } = load('data/ShenzhenSelectionPreview');
function account(type = '2') {
  const value = new EasSession();
  value.campus = EasCampus.WEIHAI;
  value.stuId = 'fixture-student';
  value.setStudentType(type);
  value.webCookies.set('JSESSIONID', 'fixture');
  return value;
}

const semester = () => Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '2' });
const active = () => true;
const page = '/Xsxk/query/2';
const current = '/Xsxk/queryXkdqXnxq';
const selected = '/Xsxk/queryYxkc';
const data = () => ({
  xkgzszList: [{ xkfsdm: 'E', xkfsmc: '跨学科' }],
  xsxkPage: { p_xn: '2026-2027', p_xq: '2', p_xnxq: '2026-20272', p_pylx: '2' },
  kbjclist: [
    { XN: '2026-2027', XQ: '2', XJ: 1, KSSJ: '08:00', JSSJ: '08:50' },
    { XN: '2026-2027', XQ: '2', XJ: 2, KSSJ: '08:55', JSSJ: '09:45' }
  ],
  yxkcList: [
    { rwh: 'M1', id: 'request-only', kcmc: '示例课程', kcdm: 'TEST', xf: 2, xkfsdm: 'E',
      pkjgmx: '<p>1-4周,星期二第1-2节 A101</p>' },
    { rwh: 'M2', kcmc: '未排课课程', xksj: '2026-09-10 16:55:30', xf: 1.5 },
    { rwh: 'M3', kcmc: '示例课程二', sksjList: [{ XQJ: 4, KSJC: 1, JSJC: 2, ZC: '2-6双', CDMC: 'B101' }] }
  ]
});

function setup(t, body, after = () => {}) {
  const requests = [];
  const replies = new Map([
    [page, "var p_pylx='2';var p_sfgldjr='0';var p_sfredis='0';var p_sfsyxkgwc='0';"],
    [current, JSON.stringify({ p_dqxn: '2026-2027', p_dqxq: '1', p_dqxnxq: '2026-20271' })],
    [selected, JSON.stringify(body)]
  ]);
  t.mock.method(Client.prototype, 'request', async (_s, cfg, path, options) => {
    assert.ok(replies.has(path), path);
    assert.equal(cfg.studentType, '2');
    assert.equal(options.useCache, false);
    assert.equal(options.extraHeaders.get('RoleCode'), '02');
    assert.equal(options.method, path === page ? 'GET' : 'POST');
    if (path === selected) {
      const form = new URLSearchParams(options.body);
      assert.equal(form.get('p_xkfsdm'), 'yixuan');
      assert.equal(form.get('p_dqxnxq'), '2026-20271');
      assert.equal(form.get('p_xnxq'), '2026-20272');
    }
    requests.push(path);
    after(path);
    return { statusCode: 200, body: replies.get(path) };
  });
  return { requests, replies };
}

test('威海研究生课表发布前读取指定学期的已选课程与作息，未排课的课程保留在列表', async t => {
  const { requests } = setup(t, data());
  const periods = [];
  const courses = await Reader.read({}, account(), semester(), active, periods);
  assert.deepEqual(requests, [page, current, selected]);
  assert.deepEqual(periods.map(p => p.toString()), ['8:00-8:50', '8:55-9:45']);
  assert.equal(courses[0].selectionModeName, '跨学科');
  assert.doesNotMatch(JSON.stringify(courses), /request-only/);
  const preview = Preview.build(courses, 0, periods);
  assert.equal(preview.credits, 3.5);
  assert.deepEqual(preview.incomplete, ['M2']);
  assert.equal(preview.events.length, 7);
  assert.equal(preview.events.filter(e => e.place === 'B101').length, 3);
});

test('威海研究生旧版报文允许缺节次，不接受串学期、串培养层次和重复任务', async t => {
  const { replies } = setup(t, data());
  const read = async value => {
    replies.set(selected, JSON.stringify(value));
    return Reader.read({}, account(), semester(), active, []);
  };
  const sample = data();
  assert.equal((await read({ yxkcList: sample.yxkcList })).length, 3);
  assert.deepEqual(await read({ yxkcList: [] }), []);
  for (const value of [
    { ...sample, xsxkPage: { ...sample.xsxkPage, p_xq: '1' } },
    { ...sample, kbjclist: [{ ...sample.kbjclist[0], XQ: '1' }] },
    { ...sample, yxkcList: [{ ...sample.yxkcList[0], pylx: '1' }] },
    { ...sample, yxkcList: [...sample.yxkcList, sample.yxkcList[0]] },
    { jg: -1, yxkcList: [] }, { kxrwList: [] }
  ]) await assert.rejects(read(value));
});

test('威海研究生切换账号或退出预览时停止后续查询', async t => {
  let user = account();
  let change = () => { user.stuId = 'another-student'; };
  const { requests } = setup(t, data(), path => {
    if (path === current) change();
  });
  await assert.rejects(Reader.read({}, user, semester(), () => false), /取消/);
  await assert.rejects(Reader.read({}, user, semester(), active), /取消/);
  user = account();
  change = () => { user.sessionGeneration++; };
  await assert.rejects(Reader.read({}, user, semester(), active), /取消/);
  change = () => user.webCookies.clear();
  await assert.rejects(Reader.read({}, user, semester(), active), /取消/);
  assert.deepEqual(requests, [page, current, page, current, page, current]);
});

test('威海本科仅使用对应学期的正式个人课表，其他校区和演示账号不触发请求', async t => {
  const { requests } = setup(t, data());
  const term = semester();
  const student = account('1');
  let calls = 0;
  const provider = { async getTimetableOfTerm(session, requested, extra) {
    calls++;
    assert.equal(session, student);
    assert.equal(requested, term);
    assert.equal(extra, false);
    return [Object.assign(new EasCourseItem(), { name: '测试', teacher: '示例教师', weekNumbers: [1, 3],
      dayOfWeek: 3, beginSection: 1, sectionCount: 2, classroom: 'A101' })];
  } };
  const result = await Reader.read(provider, student, term, active);
  assert.equal(Preview.build(result, 0, []).events.length, 2);
  for (const change of [{ campus: EasCampus.BENBU }, { campus: EasCampus.SHENZHEN }, { demoMode: true }]) {
    await assert.rejects(Reader.read(provider, Object.assign(account(), change), term, active), /登录威海/);
  }
  assert.equal(calls, 1);
  assert.deepEqual(requests, []);
});

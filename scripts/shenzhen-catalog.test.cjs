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

const { ShenzhenCourseCatalog: Catalog } = load('data/ShenzhenCourseCatalog');
const { parseShenzhenSelection, parseShenzhenWebTerms } = load('data/ShenzhenWebTimetableParser');
const { planCourseCopy } = load('data/ShenzhenCoursePlan');
const { EasDataProvider } = load('EasDataProvider');
const { EasCampus, EasSession } = load('EasSession');
const termRows = [{ xn: '2026-2027', xq: '1', sfdqxq: 1 },
  { xn: '2026-2027', xq: '2', xnxq: '2026-2027-2' }];
const term = parseShenzhenWebTerms(JSON.stringify(termRows))[1];
const session = () => {
  const value = new EasSession();
  value.campus = EasCampus.SHENZHEN;
  value.stuId = 'fixture-student';
  value.webCookies.set('JSESSIONID', 'fixture');
  return value;
};
const row = { rwh: 'T1', id: 'submit-only', kcmc: '示例课', kcdm: 'M1001', bjh: '02',
  xkfsdm: 'M', kclb: '04', kclbmc: '文理通识', kclbdm: 'other', kcxz: '04', kcxzmc: '选修',
  dgjsmc: '示例教师', xf: 2, xksj: '2026-09-30 17:30:00', pkjgmx: '<p>１－８周，星期一第３－４节 A&amp;101</p>' };
const response = data => ({ statusCode: 200, body: JSON.stringify(data) });
const rows = data => JSON.stringify({ content: { kxrwList: { list: data } } });

test('选课方式保留服务端顺序并排除已选，分开学期、各类别和教学班的开放状态', () => {
  const init = JSON.stringify({ content: { xsxkPage: { zksfkt: '1', xkfsList: [
    { xkfsdm: 'yixuan' }, { code: 'P', name: '专业课', sfkt: 0 },
    { dm: 'M', mc: '通识', ktxkkssj: '2027-01-01' }, { dm: 'M' }
  ], xkgzszOne: { xkfsdm: 'P', ktxkjssj: '2027-01-02', msg: '本轮已结束' } } } });
  const pools = Catalog.pools(init);
  assert.deepEqual(pools.map(p => [p.code, p.name]), [['P', '专业课'], ['M', '通识']]);
  assert.equal(pools[0].endsAt, '2027-01-02');
  assert.equal(pools[1].endsAt, '');
  assert.equal(Catalog.availability(init, 'P').serverExplanation, '本轮已结束');
  const parsed = Catalog.parse(rows([{ ...row, xkgzszOne: { sfkt: '否', CQXZSFKT: 1 } }]), 1, 'M', init);
  const item = parsed.courses[0];
  assert.equal(parsed.availability.isGloballyOpen, true);
  assert.equal(item.selectionModeName, '通识');
  assert.equal(item.startsAt, '2027-01-01');
  assert.equal(item.allowsSelection, false);
  assert.equal(item.isRepeatSelectionOpen, true);
  assert.equal(item.serverExplanation, '');
  const fallback = Catalog.pools('{"data":{"xkgzszOne":{"XKFSDM":"G","XKFSMC":"研究生"}}}');
  assert.equal(fallback[0].name, '研究生');
});

test('只有个人选课池可获得提交参数，课号、任务号、请求标识和类别互不替代', () => {
  const fetched = Catalog.parse(rows([
    { ...row, rwh: undefined }, { ...row, xkfsdm: 'P' }, { ...row, xkfsdm: undefined },
    { ...row, rwh: 'T2', id: undefined }
  ]), 1, 'M').courses;
  assert.deepEqual(fetched.map(c => [c.key, c.selectionRequestID, c.selectionModeID]), [
    ['T1', 'submit-only', 'M'], ['T2', '', 'M']
  ]);
  assert.equal(fetched[0].lines.length, 1);
  assert.match(fetched[0].lines[0], /A&101/);
  const [selected] = parseShenzhenSelection(JSON.stringify({ yxkcList: [row] }));
  for (const course of [fetched[0], selected]) {
    assert.deepEqual([course.code, course.section, course.categoryID, course.categoryName, course.natureName],
      ['M1001', '02', '04', '文理通识', '选修']);
  }
  for (const course of [selected, planCourseCopy(fetched[0])]) {
    assert.equal(course.key, 'T1');
    assert.equal(course.selectionModeID, '');
    assert.equal(course.selectionRequestID, '');
    assert.doesNotMatch(JSON.stringify(course), /submit-only/);
  }
  assert.throws(() => Catalog.parse(rows([{ ...row, rwh: undefined }]), 1, 'M'), /信息不完整/);
  assert.throws(() => parseShenzhenSelection(JSON.stringify({ yxkcList: [{ ...row, rwh: undefined }] })), /有效课程/);
});

test('个人课池兼容 rwList，但不从其他标识推断任务号或将选课时间当作排课', () => {
  const read = entry => Catalog.parse(JSON.stringify({ rwList: [entry] }), 1, 'M').courses[0];
  const course = read({ ...row, pkjgmx: undefined });
  assert.deepEqual([course.key, course.selectionModeID, course.selectionRequestID], ['T1', 'M', 'submit-only']);
  assert.deepEqual(course.lines, []);
  assert.throws(() => read({ ...row, rwh: undefined, rwid: 'T1' }), /信息不完整/);
  assert.throws(() => read({ ...row, xkfsdm: 'P' }), /信息不完整/);
  assert.throws(() => read({ ...row, kcmc: undefined, rwmc: '教学任务' }), /信息不完整/);
});

test('缺少个人选课类别或使用已选类别时拒绝查询和解析，不向教务发送请求', async () => {
  let calls = 0;
  const provider = new EasDataProvider({ async request() { calls++; return response({ kxrwList: [] }); } });
  for (const pool of [undefined, '', '  ', 'yixuan', ' YIXUAN ']) {
    await assert.rejects(provider.getShenzhenCatalog(session(), term, '', 1, pool), /选课类别/);
    assert.throws(() => Catalog.parse(rows([row]), 1, pool), /选课类别/);
  }
  assert.equal(calls, 0);
});

test('容量和已选人数优先用总数，允许分组正数回退，明确区分未知与零', () => {
  const all = [{ zrl: '120', yxzrs: 5, bksrl: '90' },
    { zrl: 0, yxrs: 0, bksrl: 120, dnrl: 80, yjsyxrs: 3 },
    { zrl: 0, yxrs: 0 }, { YJSRL: '85', DNYXRS: 10 }, {}];
  const result = Catalog.parse(rows(all.map((entry, i) => ({ ...row, ...entry, rwh: 'T' + i }))), 1, 'M');
  assert.deepEqual(result.courses.map(c => [c.capacity, c.selectedCount]),
    [[120, 5], [120, 3], [0, 0], [85, 10], [-1, -1]]);
});

test('已选行可从同一响应的方式字典补齐显示名称，不产生可提交的标识', async () => {
  const provider = new EasDataProvider({ async request() {
    return response({ data: { yxkcList: [row], xkgzList: [{ xkfsdm: 'M', xkfsmc: '通识选修' }] } });
  } });
  const [selected] = await provider.getShenzhenSelection(session(), term);
  assert.equal(selected.selectionModeName, '通识选修');
  assert.equal(selected.selectionModeID, '');
  assert.equal(selected.selectionRequestID, '');
  assert.doesNotMatch(JSON.stringify(selected), /submit-only/);
  assert.deepEqual(Catalog.filterOptions('{"code":200,"data":[]}', false), []);
});

test('教务拒绝初始化时不再请求候选，拒绝正文不能伪装为空的已选列表', async () => {
  let calls = 0;
  const provider = new EasDataProvider({ async request() {
    calls++;
    return response({ data: { jg: -1, yxkcList: [] } });
  } });
  await assert.rejects(provider.getShenzhenCatalog(session(), term, '', 1, 'M'), /查询失败/);
  assert.equal(calls, 1);
  await assert.rejects(provider.getShenzhenSelection(session(), term), /查询失败/);
  assert.equal(calls, 2);
});

test('开课院系与校区独立查询，空关键词也按同一选课方式、学期和筛选条件初始化并加载候选', async () => {
  const calls = [];
  const provider = new EasDataProvider({ async request(_s, _cfg, path, options) {
    assert.equal(options.shenzhenReadOnly, true);
    assert.equal(options.useCache, false);
    const form = new URLSearchParams(options.body);
    calls.push([path, form]);
    if (path === '/component/queryKkyx') return response({ code: 200, data: { kkyxList: [
      { yxdm: 'U&1', yxmc: '计算学部' }, { dm: 'U&1', mc: '重复' }
    ] } });
    if (path === '/component/queryXiaoqu?pylx=3') return response([{ XIAOQU: 'S', XIAOQUMC: '示例校区' }]);
    if (path.includes('queryYxkc')) return response({ yxkcList: [], xkgzszOne: { xkfsdm: 'M', sfkt: false } });
    assert.match(path, /queryKxrw/);
    return response({ data: { rwList: { records: [row], pageSize: 1, totalCount: '3' } } });
  } });
  const filters = await provider.getShenzhenCatalogFilters(session());
  assert.deepEqual(filters.colleges.map(c => [c.code, c.name]), [['U&1', '计算学部']]);
  assert.deepEqual(filters.campuses.map(c => [c.code, c.name]), [['S', '示例校区']]);
  assert.equal(calls[0][1].get('nodataqx'), '1');
  const page = await provider.getShenzhenCatalog(session(), term, '', 2, 'M', () => true,
    { collegeID: 'U&1', campusID: 'S', categoryID: '04' });
  assert.equal(calls.length, 4);
  assert.equal(calls[2][1].toString(), calls[3][1].toString());
  assert.deepEqual(['p_xnxq', 'p_xkfsdm', 'p_kkyx', 'p_xiaoqu', 'p_kclb', 'p_gjz', 'pageNum']
    .map(key => calls[3][1].get(key)), ['2026-2027-2', 'M', 'U&1', 'S', '04', '', '2']);
  assert.equal(page.total, 3);
  assert.equal(page.more, true);
  assert.equal(page.courses[0].allowsSelection, false);
});

test('选课学期优先采用教务的组合学期编码，其他校区与演示账号不查询深圳筛选项', async () => {
  const provider = new EasDataProvider({ async request(_s, _cfg, path) {
    if (path === '/component/queryXnxq') return response(termRows);
    assert.equal(path, '/Xsxk/queryXkdqXnxq');
    return response({ content: { p_xnxq: '2026-2027-2' } });
  } });
  const terms = await provider.getAllTerms(session());
  assert.equal(terms[0].selectionCode, term.selectionCode);
  assert.deepEqual(terms.map(t => t.isCurrent), [true, false]);
  for (const change of [{ campus: EasCampus.WEIHAI }, { campus: EasCampus.BENBU }, { demoMode: true }]) {
    await assert.rejects(provider.getShenzhenCatalogFilters(Object.assign(session(), change)), /登录深圳/);
  }
  await assert.rejects(provider.getShenzhenCatalogFilters(session(), () => false), /取消/);
});

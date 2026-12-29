const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file).exports;
  let source = fs.readFileSync(file, 'utf8');
  if (file.endsWith('ScoreCharts.ets')) {
    // Exercise the actual plot calculations with synthetic scores, without loading ArkUI builders.
    source = source.slice(0, source.indexOf('\n@Component')) +
      source.slice(source.indexOf('const PLOT_HEIGHT'), source.indexOf('\n  @Builder')) + '\n}';
    source = source.replace(/^@Component\r?\n/gm, '').replace(/@(State|Prop)\s+/g, '')
      .replace('export struct ScoreTrendCard', 'export class ScoreTrendCard');
  } else if (file.endsWith('ScorePage.ets')) {
    source = source.slice(0, source.indexOf('\n  @Builder')) + '\n}';
    source = source.replace(/^@(Entry|Component)\r?\n/gm, '')
      .replace(/@(State|Prop|StorageProp)(\([^)]*\))?\s+/g, '')
      .replace(/(?:export\s+)?struct (ScorePage)/, 'export class $1');
  }
  const mod = { exports: {} }; cache.set(file, mod);
  const req = name => {
    if (name.startsWith('@kit.') || name.includes('/common/components/') || name.includes('/common/theme/StatusBarInset')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(file), name + '.ets'));
  };
  const js = ts.transpileModule(source, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText;
  new Function('require', 'module', 'exports', 'Scroller', js)(req, mod, mod.exports,
    class { currentOffset() { return { xOffset: 0, yOffset: 0 }; } });
  return mod.exports;
}
global.$r = name => name;
const scores = load('feature/eas/data/ScoreData.ets');
const { EasTermItem, EasCourseScoreItem } = load('feature/eas/model/EasModels.ets');
const { EasCampus: C, EasSession } = load('feature/eas/EasSession.ets');
const { ScoreService, ScoreQueryResult } = load('feature/eas/ScoreService.ets');
const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '1', yearName: '2026-2027', termName: '秋' });
const T = scores.ScoreTestType;
const json = JSON.stringify;
const response = (body, statusCode = 200) => ({ statusCode, body: typeof body === 'string' ? body : json(body) });
const session = campus => Object.assign(new EasSession(), { campus, webBaseUrl: 'https://jw.hitsz.edu.cn', webCookies: new Map([['SESSION', 'fixture-only']]) });
const grade = (text, credits) => Object.assign(new EasCourseScoreItem(), { courseName: '测试课程', finalScoresText: text, credits });

test('demo scores are successful empty results without contacting the academic system', async () => {
  const { DemoAccount } = load('feature/eas/demo/DemoAccount.ets');
  const service = new ScoreService();
  service.api.request = async () => assert.fail('demo scores must stay offline');
  for (const type of [T.NORMAL, T.MIDTERM, T.ALL, T.RETAKE]) {
    const result = await service.query(DemoAccount.createSession(), term, type);
    assert.deepEqual(result.items, []);
    assert.equal(result.summary.available(), false);
    assert.equal(result.summaryMessage, '');
  }
});

test('reopening scores in demo mode resets a previously selected real campus and transcript', async t => {
  const { DemoAccount } = load('feature/eas/demo/DemoAccount.ets');
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { ScorePage } = load('pages/ScorePage.ets');
  const store = EasSessionStore.getInstance();
  const original = { init: store.init, loadPreferred: store.loadPreferred, load: store.load };
  t.after(() => Object.assign(store, original));
  store.init = async () => {};
  store.loadPreferred = async () => DemoAccount.createSession();
  store.load = async campus => {
    assert.equal(campus, C.SHENZHEN);
    return DemoAccount.createSession();
  };
  const page = new ScorePage();
  page.getUIContext = () => ({ getHostContext: () => ({}) });
  page.initialized = true;
  page.campusIndex = 2;
  page.scores = [grade('95', 3)];
  await page.onPageShow();
  assert.equal(page.demoMode, true);
  assert.equal(page.campusIndex, 0);
  assert.equal(page.queried, true);
  assert.deepEqual(page.scores, []);
  assert.equal(page.errorText, '');
});

test('campus/type selection preserves Android endpoints, term and retake parameters', () => {
  const all = scores.legacyScoreRequest(C.BENBU, term, T.ALL);
  assert.equal(all.path, '/xfj/queryListXfj');
  assert.equal(all.fields.get('pageXnxqks'), '2026-20271');
  assert.equal(all.fields.get('pageXnxqjs'), '2026-20271');
  for (const campus of [C.BENBU, C.WEIHAI]) {
    const normal = scores.legacyScoreRequest(campus, term, T.NORMAL);
    assert.equal(normal.path, '/cjcx/queryQmcj');
    assert.equal(normal.fields.get('pageBkcxbj'), campus === C.BENBU ? '0' : '');
    assert.equal(scores.legacyScoreRequest(campus, term, T.RETAKE).fields.get('pageBkcxbj'), '2');
    const middle = scores.legacyScoreRequest(campus, term, T.MIDTERM);
    assert.equal(middle.path, '/cjcx/queryQzcj');
    assert.equal(middle.fields.get('pageXnxq'), '2026-20271');
    assert.equal(middle.fields.has('pageBkcxbj'), false);
  }
});

const legacyTable = '<table><tr><th>学分</th><th>课程名称</th><th>最终成绩</th><th>课程代码</th></tr>' +
  '<tr><td>2.5</td><td>代数 &amp; 几何</td><td>89.5</td><td>MATH1002</td></tr></table>';
test('legacy parser uses named columns, preserves decimals, distinguishes empty from unrecognized', () => {
  const [item] = scores.parseLegacyScores(legacyTable, term);
  assert.equal(item.credits, 2.5); assert.equal(item.finalScores, 89.5);
  assert.equal(item.courseName, '代数 & 几何'); assert.equal(item.courseCode, 'MATH1002');
  assert.equal(item.termName, term.name);
  assert.deepEqual(scores.parseLegacyScores('<table><tr><td>课程名称</td><td>成绩</td></tr></table>', term), []);
  for (const raw of ['<form>统一登录</form>', '<html>500</html>', '{}', '<table><tr><td>未知表格</td></tr></table>']) {
    assert.equal(scores.parseLegacyScores(raw, term), undefined);
  }
});

test('official summaries preserve scope, missing values and supplied GPA/rank only', () => {
  const cumulative = scores.parseOfficialLegacySummary('<span id="pjxfj">87.35</span><span id="zrs">5 / 120</span>');
  assert.match(cumulative.scope, /累计/); assert.equal(cumulative.weightedAverage, '87.35');
  assert.equal(cumulative.rank, '5'); assert.equal(cumulative.total, '120'); assert.equal(cumulative.gpa, '');
  const current = scores.parseOfficialShenzhenSummary(json({ GPA: 3.7, PJXFJ: 88.1, PM: 5, ZRS: 120, HDXF: 0 }));
  assert.equal(current.gpa, '3.7'); assert.equal(current.rank, '5'); assert.equal(current.earnedCredits, '0');
  assert.equal(scores.parseOfficialShenzhenSummary('{}').available(), false);
});

test('local calculations exclude nonnumeric/pending grades from means, retain zero and fractional credits', () => {
  const stats = scores.localScoreStatistics([grade('90.5', 2.5), grade('60', 1), grade('0', 1), grade('通过', 2), grade('缓考', 3)]);
  assert.equal(stats.count, 5); assert.equal(stats.passed, 3); assert.equal(stats.failed, 1); assert.equal(stats.pending, 1);
  assert.equal(stats.passedCredits, 5.5); assert.equal(stats.numericCount, 3);
  assert.equal(stats.average, 150.5 / 3); assert.equal(stats.weightedAverage, 286.25 / 4.5);
  assert.equal(scores.localScoreStatistics([grade('优秀', 2)]).weightedAverage, -1);
  assert.equal(scores.numericScore('95分'), -1); assert.equal(scores.numericScore('101'), -1);
  const middle = scores.localScoreStatistics([grade('20', 3)], false);
  assert.equal(middle.average, 20); assert.equal(middle.failed, 0); assert.equal(middle.passedCredits, 0);
  assert.equal(scores.localScoreStatistics([grade('D', 2)]).pending, 1);
});

test('Shenzhen queries use student level, selected term and selected exam endpoint; official failure retains grades', async () => {
  const service = new ScoreService(); const seen = [];
  const s = session(C.SHENZHEN); s.setStudentType('2');
  service.api.request = async (_s, _cfg, url, options) => {
    seen.push([url, options]);
    if (url.endsWith('getgpa')) throw new Error('network');
    return response({ code: 0, content: { list: [{ kcmc: '课程', xscj: '89.5', xf: 2.5 }] } });
  };
  const result = await service.query(s, term, T.MIDTERM);
  assert.equal(seen[0][0], '/cjgl/grcjcx/qzcjcx');
  assert.deepEqual(JSON.parse(seen[0][1].body), { xn: '2026-2027', xq: '1', kcmc: '', pylx: '2', current: 1, pageSize: 1000 });
  assert.equal(seen[0][1].useCache, false); assert.equal(result.items[0].displayScore(), '89.5');
  assert.match(result.summaryMessage, /官方统计暂不可用/);
});

test('all campuses reject expired/error/unrecognized responses instead of reporting empty grades', async () => {
  for (const campus of [C.SHENZHEN, C.BENBU, C.WEIHAI]) {
    for (const resp of [response('{}'), response('server error', 500), response('login', 401)]) {
      const service = new ScoreService(); service.api.request = async () => resp;
      await assert.rejects(service.query(session(campus), term, T.NORMAL));
    }
  }
});

test('legacy grades and cumulative official summary use different requests; graduate unsupported is explicit', async () => {
  const service = new ScoreService(); const seen = [];
  service.api.request = async (_s, _cfg, url, options) => {
    seen.push([url, options]);
    return response(url === '/xfj/queryListXfj' ? '<span id="pjxfj">87.4</span>' : legacyTable);
  };
  const result = await service.query(session(C.WEIHAI), term, T.RETAKE);
  assert.match(seen[0][1].body, /pageBkcxbj=2/); assert.equal(seen[1][1].method, 'GET');
  assert.equal(result.summary.weightedAverage, '87.4'); assert.equal(result.items.length, 1);
  const graduate = session(C.BENBU); graduate.setStudentType('2');
  await assert.rejects(service.query(graduate, term, T.NORMAL), /研究生/);
});

function deferred() { let resolve, reject; const promise = new Promise((r, j) => { resolve = r; reject = j; }); return { promise, resolve, reject }; }
test('changing term/type discards old in-flight results and failures; leaving page discards late results', async () => {
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage(); page.session = session(C.SHENZHEN); page.terms = [term];
  const old = deferred(), fresh = deferred(); let calls = 0;
  page.service = { query: () => calls++ === 0 ? old.promise : fresh.promise };
  page.fadeOpacity = 1;
  const a = page.queryReal(); page.typeIndex = 1; const b = page.queryReal();
  assert.equal(page.fadeOpacity, 0, 'refreshing must clear the previous scroll fade');
  const result = new ScoreQueryResult(); result.items = [grade('95', 3)];
  fresh.resolve(result); await b;
  old.reject(new Error('old request failed')); await a;
  assert.equal(page.scores[0].displayScore(), '95'); assert.equal(page.errorText, ''); assert.equal(page.loading, false);
  const last = deferred(); page.service = { query: () => last.promise };
  const c = page.queryReal(); page.onPageHide(); last.resolve(result); await c;
  assert.equal(page.queried, false); assert.equal(page.scores.length, 0);
});

test('only the active score query can publish change details, and a failed query preserves the baseline', async t => {
  const { AcademicChangeStore } = load('feature/eas/AcademicChangeStore.ets');
  const { ScorePage } = load('pages/ScorePage.ets');
  const original = AcademicChangeStore.record;
  t.after(() => { AcademicChangeStore.record = original; });
  const page = new ScorePage();
  page.getUIContext = () => ({ getHostContext: () => ({}) });
  page.session = Object.assign(session(C.SHENZHEN), { stuId: 'test-account' });
  page.terms = [term];
  const old = deferred();
  const types = [];
  const started = deferred();
  AcademicChangeStore.record = async (ctx, owner, selected, type, readings) => {
    types.push(type);
    assert.equal(selected, term);
    assert.equal(readings[0].value, '90');
    if (type === T.NORMAL) { started.resolve(); return old.promise; }
    return [{ label: '新成绩', detail: '90' }];
  };
  const result = new ScoreQueryResult();
  result.items = [grade('90', 3)];
  page.service = { query: async () => result };
  const first = page.queryReal();
  await started.promise;
  page.typeIndex = 1;
  await page.queryReal();
  old.resolve([{ label: '成绩更正', detail: '50 → 90' }]);
  await first;
  assert.deepEqual(page.scoreChanges, [{ label: '新成绩', detail: '90' }]);
  page.service = { query: async () => { throw new Error('offline'); } };
  await page.queryReal();
  assert.deepEqual(page.scoreChanges, []);
  assert.deepEqual(types, [T.NORMAL, T.MIDTERM]);
});

test('score errors never reveal raw server content or internal paths', () => {
  assert.doesNotMatch(scores.scoreErrorMessage('HTTP 500 private/path user=abc'), /private|abc|500/);
  assert.match(scores.scoreErrorMessage('教务会话已失效，请重新登录'), /重新登录/);
});

const { ScoreDistribution, ScoreTrend } = load('feature/eas/data/ScoreAnalysis.ets');
const semester = (year, season) => Object.assign(new EasTermItem(), {
  yearCode: year + '-' + (year + 1), termCode: String(season),
  yearName: String(year), termName: ['', '秋', '春', '夏', '冬'][season]
});
const marked = (text, label, credits = 1) => Object.assign(grade(text, credits), { termName: label });
const allTerms = () => Object.assign(new EasTermItem(), { yearName: '全部学期' });
const { ScoreHistory } = load('feature/eas/data/ScoreHistory.ets');

test('跨学期按自然顺序去重并筛选完整成绩单，保留同学期和跨学期的每次重修', async () => {
  const terms = ScoreHistory.terms([term, allTerms(), semester(2025, 2), semester(2025, 1), semester(2025, 2)]);
  assert.deepEqual(terms.map(ScoreHistory.label), ['2025秋', '2026春', '2026秋']);
  const all = allTerms();
  let count = 0;
  const rows = [marked('45', '2025-20261'), marked('60', '2025-20261'), marked('80', '2026春'),
    marked('97', '2026秋'), marked('91', ''), marked('优', '2026春')];
  for (const row of rows.slice(0, -1)) {
    row.courseName = '高等 数学（1）';
    row.courseCode = 'MA1001';
  }
  const history = await ScoreHistory.load(terms.slice(0, 2), all, async t => {
    assert.equal(t, all);
    count++;
    return rows;
  }, () => true);
  assert.equal(history.unassigned, 1);
  assert.equal(history.filter('', T.RETAKE).items.length, 4);
  for (const query of ['ｍａ1001', 'MA 1001', '等数学(1)']) {
    const filtered = history.filter(query, T.RETAKE);
    assert.deepEqual(filtered.items.map(row => row.displayScore()), ['80', '45', '60']);
    assert.deepEqual(filtered.trend.points.map(p => [p.label, p.stats.average]), [['2025秋', 52.5], ['2026春', 80]]);
  }
  assert.equal(history.filter('missing', T.NORMAL).items.length, 0);
  assert.equal(history.filter('', T.MIDTERM).trend, undefined);
  assert.equal(history.filter('', T.CREDIT).trend, undefined);
  assert.equal(count, 1);
});

test('跨学期下拉框最近学期在前，起止选择与查询顺序双向对应', () => {
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage();
  page.rangeTerms = ScoreHistory.terms([term, semester(2025, 1), semester(2025, 2)]);
  const labels = page.rangeOptions().map(option => option.value);
  assert.deepEqual(labels, ['2026秋', '2026春', '2025秋']);
  assert.deepEqual(page.rangeTerms.map(ScoreHistory.label), ['2025秋', '2026春', '2026秋']);
  labels.forEach((label, index) => {
    const termIndex = page.reverseTermIndex(index);
    assert.equal(ScoreHistory.label(page.rangeTerms[termIndex]), label);
    assert.equal(page.reverseTermIndex(termIndex), index);
  });
});

test('跨学期只补查缺少的学期，失败可单独重试，搜索和切换分布或趋势均不发请求、不写变动基线', async t => {
  const { AcademicChangeStore } = load('feature/eas/AcademicChangeStore.ets');
  const { ScorePage } = load('pages/ScorePage.ets');
  const original = AcademicChangeStore.record;
  let changes = 0;
  AcademicChangeStore.record = async () => { changes++; return [{ label: '新成绩' }]; };
  t.after(() => { AcademicChangeStore.record = original; });
  const page = new ScorePage();
  page.getUIContext = () => ({ getHostContext: () => ({}) });
  page.session = Object.assign(session(C.SHENZHEN), { stuId: 'test-account' });
  page.terms = [term, semester(2025, 1), semester(2025, 2)];
  page.rangeTerms = ScoreHistory.terms(page.terms);
  let fail = true;
  const seen = [];
  page.service = { query: async (_session, selected, type, summary) => {
    seen.push([selected.getCode(), type, summary]);
    if (selected.termCode === '2' && fail) throw Error('offline');
    const result = new ScoreQueryResult();
    result.items = [Object.assign(grade(selected === term ? '94' : '60', 2),
      { courseName: selected === term ? '代数' : '力学', termName: selected.name })];
    result.summary.gpa = '3.1';
    return result;
  } };
  await page.queryReal();
  assert.equal(page.summary.gpa, '3.1');
  page.toggleRange();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(seen, [['2026-20271', T.NORMAL, undefined], ['2025-20262', T.NORMAL, false], ['2025-20261', T.NORMAL, false]]);
  assert.equal(page.summary.gpa, '');
  assert.equal(page.statistics.count, 2);
  assert.equal(page.statistics.average, 77);
  assert.equal(page.canRetryHistory, true);
  assert.match(page.historyHint, /2026春/);
  assert.deepEqual(page.scoreChanges, []);
  page.filterHistory('力学');
  assert.equal(page.statistics.count, 1);
  page.selectView(1);
  assert.equal(page.distribution.counted, 1);
  page.selectView(2);
  assert.equal(page.trend.points.length, 1);
  fail = false;
  await page.queryReal();
  assert.equal(page.trend.points.length, 2);
  assert.equal(page.canRetryHistory, false);
  assert.deepEqual(seen.slice(3), [['2025-20262', T.NORMAL, false]]);
  page.filterHistory('');
  assert.equal(page.statistics.count, 3);
  assert.equal(page.trend.points.length, 3);
  page.changeRange(1, true);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(page.scores.length, 2);
  assert.deepEqual(page.trend.points.map(point => point.label), ['2026春', '2026秋']);
  page.changeRange(0, false);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(page.rangeStart, 0);
  assert.equal(page.rangeEnd, 0);
  assert.deepEqual(page.trend.points.map(point => point.label), ['2025秋']);
  page.selectView(0);
  page.toggleRange();
  assert.equal(page.crossTerm, false);
  assert.equal(page.scores.length, 1);
  assert.equal(page.summary.gpa, '3.1');
  assert.deepEqual(page.scoreChanges, [{ label: '新成绩' }]);
  assert.equal(changes, 1);
  assert.equal(seen.length, 4);
});

test('跨学期复用威海默认 GET 的完整成绩单，切换期中后单独读取且不显示均分或趋势', async () => {
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage();
  page.session = session(C.WEIHAI);
  page.terms = [term, semester(2025, 1), allTerms()];
  page.rangeTerms = ScoreHistory.terms(page.terms);
  const seen = [];
  page.service = {
    query: async () => {
      const result = new ScoreQueryResult();
      result.items = [marked('94', '2026秋')];
      result.transcript = [marked('88', '2025秋'), ...result.items];
      return result;
    },
    weihaiTranscript: async (s, selected, type) => {
      seen.push([selected.name, type]);
      return [marked('22', '2026秋')];
    }
  };
  await page.queryReal();
  page.toggleRange();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(seen, []);
  assert.equal(page.statistics.count, 2);
  page.selectView(2);
  assert.equal(page.trend.points.length, 2);
  page.typeIndex = 1;
  await page.queryReal();
  assert.deepEqual(seen, [['全部学期', T.MIDTERM]]);
  assert.equal(page.viewIndex, 0);
  assert.equal(page.trend, undefined);
  assert.equal(page.statistics.count, 1);
  assert.equal(page.statistics.passed, 0);
  assert.equal(page.statistics.failed, 0);
  const pageText = fs.readFileSync(path.join(root, 'pages/ScorePage.ets'), 'utf8');
  assert.match(pageText, /if \(TYPES\[this.typeIndex\] !== ScoreTestType.MIDTERM && TYPES\[this.typeIndex\] !== ScoreTestType.CREDIT\) \{[\s\S]*?this.metric\('平均分'/);
});

test('跨学期在身份失效时停止后续请求，切换账号或退出后旧请求不会回填结果和缓存', async () => {
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage();
  page.session = session(C.BENBU);
  page.terms = [term, semester(2025, 1), semester(2025, 2)];
  page.rangeTerms = ScoreHistory.terms(page.terms);
  page.rangeEnd = 2;
  page.crossTerm = true;
  let requests = 0;
  page.service = { query: async () => {
    if (++requests === 1) return { items: [grade('87', 2)] };
    throw Error('教务会话已过期，请在“更多”的教务账号中重新登录');
  } };
  await page.queryReal();
  assert.equal(requests, 2);
  assert.match(page.errorText, /重新登录/);
  assert.equal(page.queried, false);
  assert.equal(page.scores.length, 0);
  const pending = deferred();
  page.service = { query: () => pending.promise };
  const read = page.queryReal();
  page.onPageHide();
  page.session = session(C.SHENZHEN);
  pending.resolve({ items: [grade('99', 4)] });
  await read;
  assert.equal(page.scores.length, 0);
  assert.equal(page.historyCache.size, 0);
  assert.equal(page.crossTerm, false);
});

test('course distribution uses four numeric bands and never converts grade text to points', () => {
  const rows = ['0', '59.9', '60', '79.99', '80', '89.99', '90', '100', '101', '—', '及格', '待定']
    .map(text => grade(text, 1));
  rows[10].finalScores = 60;
  const data = new ScoreDistribution(rows);
  assert.equal(data.counted, 8);
  assert.equal(data.excluded, 4);
  assert.deepEqual(data.bands.map(b => b.count), [2, 2, 2, 2]);
  assert.equal(new ScoreDistribution().counted, 0);
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage();
  page.scores = rows;
  page.selectView(1);
  page.selectedBand = 1;
  assert.deepEqual(page.shownScores(), rows.slice(2, 4));
  page.selectView(0);
  assert.equal(page.shownScores().length, 12);
});

test('all-term trend groups real dates and calendar labels without assigning unlabelled grades', async () => {
  const all = allTerms();
  const rows = [
    marked('50', '2026春', 1), marked('90', '2025-2026|2', 3), marked('88', '2026-01-18'),
    marked('100', '2025秋', 0), marked('90', '2026冬'), marked('78', '20261'), marked('80', ''),
    marked('合格', '2026夏'), marked('未发布', '')
  ];
  const trend = await ScoreTrend.load([all], all, T.NORMAL, rows, async () => assert.fail('no extra requests'), () => true);
  assert.deepEqual(trend.points.map(p => p.label), ['2025秋', '2026冬', '2026春', '2026秋']);
  assert.equal(trend.points[0].value(false), 94);
  assert.equal(trend.points[0].value(true), 88);
  assert.equal(trend.points[2].value(false), 70);
  assert.equal(trend.points[2].value(true), 80);
  assert.equal(trend.noScores, 1);
  assert.equal(trend.unassigned, 1);
  let queries = 0;
  const spring = semester(2025, 2);
  const partial = await ScoreTrend.load([spring, all], spring, T.NORMAL, [], async selected => {
    queries++;
    assert.equal(selected, all);
    return rows;
  }, () => true);
  assert.equal(queries, 1);
  assert.deepEqual(partial.points.map(p => p.label), ['2025秋', '2026冬', '2026春']);
});

test('trend chart recalculates coordinates and deltas as zero-credit terms drop out', async () => {
  const { ScoreTrendCard } = load('feature/eas/ScoreCharts.ets');
  const chart = new ScoreTrendCard();
  const all = allTerms();
  const rows = [marked('0', '2024秋', 1), marked('100', '2025春', 0),
    marked('70', '2025秋', 1), marked('90', '2025秋', 3), marked('85', '2026春', 2)];
  chart.trend = await ScoreTrend.load([all], all, T.NORMAL, rows, async () => assert.fail(), () => true);
  chart.plotWidth = 248;
  assert.deepEqual(chart.points().map((p, i) => chart.delta(i)), ['—', '+100.00', '-20.00', '+5.00']);
  assert.equal(chart.y(chart.points()[1]), 0);
  assert.equal(chart.lowerBound(), 0);
  assert.ok(chart.x(0) < chart.x(1) && chart.x(1) < chart.x(2));
  const last = chart.x(3);
  assert.ok(chart.x(0) > 0 && last < chart.plotWidth);
  chart.weighted = true;
  assert.deepEqual(chart.points().map((p, i) => chart.delta(i)), ['—', '+85.00', '持平']);
  assert.equal(chart.x(2), last);
  assert.equal(chart.x(1), chart.plotWidth / 2);
  assert.equal(chart.y(chart.points()[1]), chart.y(chart.points()[2]));
  assert.ok(chart.y(chart.points()[0]) > chart.y(chart.points()[1]));
});

test('numbered and Chinese term labels count towards the same term as its season', async () => {
  const all = allTerms();
  const rows = ['2025-2026学年第2学期', '2025-2026学年二学期', '2025-2026 第二学期', '2026春']
    .map(label => marked('81', label));
  const trend = await ScoreTrend.load([all], all, T.NORMAL, rows, async () => assert.fail(), () => true);
  assert.deepEqual(trend.points.map(p => [p.label, p.stats.numericCount]), [['2026春', 4]]);
  assert.equal(trend.unassigned, 0);
});

test('single-term history sorts independently of UI order, skips the future and reports gaps', async () => {
  const terms = [term, semester(2026, 2), semester(2025, 3), semester(2024, 1), semester(2025, 2), semester(2025, 4),
    semester(2025, 1), semester(2024, 2), semester(2024, 2)];
  const queried = [];
  const trend = await ScoreTrend.load(terms, term, T.RETAKE, [grade('91.5', 0)], async selected => {
    queried.push(selected.getCode());
    if (selected.termCode === '4') throw Error('unavailable');
    return selected.termCode === '3' ? [] : [grade('80', 3)];
  }, () => true);
  assert.equal(trend.limited, true);
  assert.equal(trend.missingTerms, 1);
  assert.equal(trend.noScores, 1);
  assert.deepEqual(queried, ['2024-20252', '2025-20261', '2025-20264', '2025-20262', '2025-20263']);
  assert.deepEqual(trend.points.map(p => p.label), ['2025春', '2025秋', '2026春', '2026秋']);
  assert.equal(trend.points.at(-1).value(true), -1);
  assert.equal(trend.points.at(-1).value(false), 91.5);
});

test('trend stops on expired authentication and keeps already fetched terms and the current term', async () => {
  let requests = 0;
  const history = [semester(2025, 1), semester(2025, 2), semester(2025, 3), term];
  const trend = await ScoreTrend.load(history, term, T.NORMAL, [grade('92', 2)], async () => {
    if (++requests === 1) return [grade('75', 1)];
    throw Error('教务会话已过期，请在“更多”的教务账号中重新登录');
  }, () => true);
  assert.equal(requests, 2);
  assert.match(trend.error, /重新登录/);
  assert.deepEqual(trend.points.map(p => p.value(false)), [75, 92]);
});

test('trend is opt-in, does not add midterm averages or count the credit-grade tab', async () => {
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage();
  page.session = session(C.WEIHAI); page.terms = [term, allTerms()];
  page.service = { weihaiTranscript: async () => assert.fail('no transcript request') };
  for (const index of [1, 4]) {
    page.typeIndex = index;
    page.viewIndex = 2;
    page.scores = [grade('3.7', 2)];
    page.updateCharts();
    assert.equal(page.viewIndex, 0);
    assert.equal(page.trend, undefined);
  }
  page.typeIndex = 0;
  page.updateCharts();
  assert.equal(page.trendLoading, false);
  assert.equal(page.distribution.counted, 1);
});

test('leaving a trend stops history requests, ignores a late term and avoids summary calls', async () => {
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage();
  page.session = session(C.SHENZHEN);
  page.terms = [term, semester(2025, 2), semester(2025, 1)];
  page.scores = [grade('97', 3)];
  const pending = deferred();
  const seen = [];
  page.service = { query: (session, selected, type, summary) => {
    seen.push([selected.getCode(), type, summary]);
    return pending.promise;
  } };
  page.viewIndex = 2;
  const read = page.loadTrend();
  page.selectView(1);
  pending.resolve({ items: [grade('77', 2)] });
  await read;
  assert.deepEqual(seen, [['2025-20261', T.NORMAL, false]]);
  assert.equal(page.trend, undefined);
  assert.equal(page.trendLoading, false);
  assert.equal(page.scores[0].displayScore(), '97');
});

test('Benbu graduate history uses the full cached web transcript without reloading it', async () => {
  const { BenbuGraduateData } = load('feature/eas/data/BenbuGraduateData.ets');
  const { ScorePage } = load('pages/ScorePage.ets');
  const page = new ScorePage();
  page.session = session(C.BENBU);
  page.benbuGraduateSession = true;
  page.terms = [term, BenbuGraduateData.allTermsOption()];
  page.benbuCachedAllScores = [marked('75', '2025-20261'), marked('88', '2026-20271')];
  page.service = { query: async () => assert.fail('should use existing transcript') };
  page.viewIndex = 2;
  await page.loadTrend();
  assert.deepEqual(page.trend.points.map(p => p.value(false)), [75, 88]);
  page.resetResult();
  assert.equal(page.trend, undefined);
});

test('evening hint includes exams, respects the displayed week and the 18:30 boundary', () => {
  const { hasEveningCourse, eveningHintVisible } = load('feature/timetable/data/EveningCourseHint.ets');
  const { eventsOfWeek } = load('feature/timetable/views/TimetableWeekDraw.ets');
  const { EasTimetable, EasEventItem, EasEventType } = load('common/model/timetable/TimetableModels.ets');
  const table = new EasTimetable(); table.startTime = new Date(2026, 9, 12).getTime();
  const event = (day, hour, minute) => Object.assign(new EasEventItem(), { type: EasEventType.CLASS, from: new Date(2026, 9, day, hour, minute).getTime() });
  const early = event(12, 18, 29), late = event(19, 18, 30);
  assert.equal(hasEveningCourse(eventsOfWeek(table, [early, late], 1)), false);
  assert.equal(hasEveningCourse(eventsOfWeek(table, [early, late], 2)), true);
  early.type = EasEventType.EXAM;
  late.type = EasEventType.EXAM;
  assert.equal(hasEveningCourse(eventsOfWeek(table, [early, late], 1)), false);
  assert.equal(hasEveningCourse(eventsOfWeek(table, [early, late], 2)), true);
  const onlyExam = event(12, 20, 0);
  onlyExam.type = EasEventType.EXAM;
  assert.equal(eveningHintVisible(hasEveningCourse([onlyExam]), 0, 300), true);
  assert.equal(eveningHintVisible(hasEveningCourse([onlyExam]), 236, 300), false);
  late.type = EasEventType.TAG;
  assert.equal(hasEveningCourse([late]), false);
  assert.equal(hasEveningCourse([]), false);
});

test('evening hint disappears near the bottom and when no scrolling or evening event remains', () => {
  const { eveningHintVisible } = load('feature/timetable/data/EveningCourseHint.ets');
  assert.equal(eveningHintVisible(true, 0, 300), true);
  assert.equal(eveningHintVisible(true, 235, 300), true);
  assert.equal(eveningHintVisible(true, 236, 300), false);
  assert.equal(eveningHintVisible(true, 300, 300), false);
  assert.equal(eveningHintVisible(true, 0, 0), false);
  assert.equal(eveningHintVisible(false, 0, 300), false);
});

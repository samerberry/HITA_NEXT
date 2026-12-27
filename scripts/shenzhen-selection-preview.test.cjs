const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.resolve(root, file), 'utf8');
const cache = new Map();
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file).exports;
  let source = read(file);
  if (file.endsWith('ShenzhenSelectionPanel.ets')) {
    source = source.slice(0, source.indexOf('  @Builder')) + '}';
    source = source.replace(/^@(Entry|Component)\r?\n/gm, '')
      .replace(/@(State|Prop|StorageProp|Watch)(\([^)]*\))?\s+/g, '')
      .replace('struct ShenzhenSelectionPanel', 'class ShenzhenSelectionPanel');
  }
  const mod = { exports: {} };
  cache.set(file, mod);
  const req = name => {
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (name.endsWith('/CourseTextPickerDialog')) return {};
    if (name.endsWith('/common/theme/HitaDesign')) return load('common/theme/HitaDesign.ets');
    if (name.startsWith('@kit.') || name.includes('/common/theme/')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(file), name + '.ets'));
  };
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', 'SwiperController', 'Curve', js)(
    req, mod, mod.exports, class {}, { FastOutSlowIn: 'FastOutSlowIn' });
  return mod.exports;
}

const { parseShenzhenSelection: parse, parseShenzhenWebTerms } = load('feature/eas/data/ShenzhenWebTimetableParser.ets');
const { ShenzhenSelectionPreview: Preview } = load('feature/eas/data/ShenzhenSelectionPreview.ets');
const { ShenzhenSelectionSync: Sync } = load('feature/eas/data/ShenzhenSelectionSync.ets');
const { EasDataProvider: Provider } = load('feature/eas/EasDataProvider.ets');
const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
const { EasTimePeriodInDay: Period, EasTimetable, EasEventType } = load('common/model/timetable/TimetableModels.ets');
const { timetableEventSpan, eventsOfWeek } = load('feature/timetable/views/TimetableWeekDraw.ets');
const { ShenzhenSelectionPanel: Page } = load('feature/timetable/views/ShenzhenSelectionPanel.ets');
const termRows = [{ xn: '2026-2027', xq: '1' }, { xn: '2026-2027', xq: '2', xnxq: '2026-2027-2' }];
const terms = () => parseShenzhenWebTerms(JSON.stringify(termRows));
const row = { rwh: 'T1', kcdm: 'C1', kcmc: '高等数学', dgjsmc: '示例教师', xf: '3.5',
  xksj: '2026-12-01 10:30:00', pkjgmx: '<div class="ivu-tag"><span><p>１－８周，星期一第３－４节 A&amp;101</p>' +
    '<li>9-16周（双）,星期三第5节 B202</li><br>1,3,5周,星期日第7-8节</span></div>' };
const selected = rows => parse(JSON.stringify({ content: { yxkcList: { list: rows } } }));
function session() {
  const current = new EasSession();
  current.campus = EasCampus.SHENZHEN;
  current.webCookies.set('JSESSIONID', 'fixture');
  return current;
}

function strictSchedule(rows, statusCode = 200) {
  const body = typeof rows === 'string' ? rows : JSON.stringify({ content: { kbjclist: rows } });
  const provider = new Provider({ request: async () => ({ statusCode, body }) });
  return provider.getShenzhenScheduleStructure(session(), terms()[0], true);
}

test('strict Shenzhen classroom bells preserve XJ numbering and reject incomplete schedules', async () => {
  const a = { XJ: 1, KSSJ: '08:30', JSSJ: '09:20' };
  const b = { xj: '02', kssj: '09:25:00', jssj: '10:15:00' };
  const c = { XJ: 3, KSSJ: '10:30', JSSJ: '11:20' };
  const sorted = await strictSchedule([c, a, b]);
  assert.deepEqual(sorted.map(p => [p.from.hour, p.from.minute]), [[8, 30], [9, 25], [10, 30]]);
  for (const rows of [[a, c], [b, c], [a, a], [a, { ...b, xj: 2.5 }], [a, { ...b, xj: 0 }],
    [a, { ...b, xj: undefined, KS: 2 }], [a, { ...b, jssj: '' }], [a, { ...b, kssj: 'bad' }, c]]) {
    assert.deepEqual(await strictSchedule(rows), []);
  }
});

test('strict Shenzhen classroom bells require successful HTTP and distinguish expired sessions from forbidden access', async () => {
  const rows = [{ XJ: 1, KSSJ: '08:30', JSSJ: '09:20' }];
  for (const code of [0, 400, 500, 503]) assert.deepEqual(await strictSchedule(rows, code), []);
  await assert.rejects(strictSchedule(rows, 401), /重新登录/);
  await assert.rejects(strictSchedule('<form action="/login"><input name="password"></form>'), /重新登录/);
  await assert.rejects(strictSchedule(rows, 403), /拒绝访问/);
});

test('ordinary Shenzhen schedule imports keep legacy index fallbacks and best-effort parsing by default', async () => {
  const body = JSON.stringify([{ KS: 1, KSSJ: '08:30', JSSJ: '09:20' },
    { XJ: 2, KSSJ: '09:25' }, { DJ: 3, KSSJ: '10:30', JSSJ: '11:20' }]);
  const provider = new Provider({ request: async () => ({ statusCode: 500, body }) });
  const periods = await provider.getShenzhenScheduleStructure(session(), terms()[0]);
  assert.deepEqual(periods.map(p => [p.from.hour, p.from.minute]), [[8, 30], [10, 30]]);
});

test('Shenzhen selection lives beside import, targets the selected term and never writes while loading', () => {
  const home = read('pages/Home.ets');
  assert.doesNotMatch(home, /title:\s*'选课预览'|ShenzhenSelectionPanel\(\{/);
  const importer = read('feature/timetable/views/ImportTimetablePanel.ets');
  assert.match(importer, /if \(this\.canPreviewSelection\(\)\) \{\s*HeaderActionButton\(\{\s*label:\s*'选课预览'[\s\S]*?HeaderActionButton\(\{\s*label:\s*this\.importing/);
  assert.match(importer, /ShenzhenSelectionPanel\(\{[\s\S]*?selectedTerm:\s*this\.selectedTerm\(\)/);
  assert.match(importer, /selectedStartTime:\s*this\.startTime/);
  assert.match(importer, /selectedSchedule:\s*this\.schedule/);
  assert.doesNotMatch(read('../resources/base/profile/main_pages.json'), /ShenzhenSelection(?:Page|Panel)/);
  const page = read('feature/timetable/views/ShenzhenSelectionPanel.ets');
  assert.doesNotMatch(page, /@Entry|onPageShow|chooseTerm|nextTerm\(|getShenzhenTeachingTerms\(|刷新选课预览|arrow_clockwise|getRouter\(/);
  assert.match(page, /aboutToAppear\(\)[\s\S]*?void this\.load\(\)/);
  assert.match(page, /@Watch\('load'\) selectedTerm/);
  assert.doesNotMatch(page.slice(page.indexOf('private async load'), page.indexOf('private switchView')), /Sync\.append|RdbHelper/);
  assert.match(page, /HeaderBackButton[\s\S]*?Text\('选课预览'\)[\s\S]*?CourseModeSegment/);
  const actions = page.slice(page.indexOf('private actions()'), page.indexOf('private courses()'));
  assert.match(actions, /HeaderActionButton\(\{ label: '第 '[\s\S]*?this\.chooseWeek\(\)[\s\S]*?Blank\(\)[\s\S]*?HeaderActionButton\([\s\S]*?'同步到时间表'[\s\S]*?void this\.sync\(\)/);
  assert.doesNotMatch(actions, /chevron_down|\.backgroundColor\(|\.border\(/);
});

test('import hides preview for other campuses, demo, missing terms, pending details and near-term classes', t => {
  const importer = read('feature/timetable/views/ImportTimetablePanel.ets');
  const methods = importer.slice(importer.indexOf('  private selectedTerm()'), importer.indexOf('  private openSubview()'));
  const script = ts.transpileModule('class Importer {' + methods + '}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const page = new Function('EasCampus', 'ShenzhenSelectionPreview', script + ';return new Importer()')(EasCampus, Preview);
  t.mock.method(Date, 'now', () => new Date(2027, 1, 22, 16).getTime());
  const valid = {
    session: session(), terms: terms(), selectedTermIndex: 1, startTime: new Date(2027, 2, 1).getTime(),
    loading: false, detailsLoading: false
  };
  for (const invalid of [
    { session: undefined }, { session: { campus: EasCampus.SHENZHEN, demoMode: true } },
    { session: { campus: EasCampus.BENBU } }, { session: { campus: EasCampus.WEIHAI } },
    { selectedTermIndex: -1 }, { loading: true }, { detailsLoading: true }, { startTime: 0 },
    { startTime: new Date(2027, 1, 28).getTime() }
  ]) {
    Object.assign(page, valid, invalid);
    assert.equal(page.canPreviewSelection(), false);
  }
  Object.assign(page, valid);
  assert.equal(page.canPreviewSelection(), true);
});

test('the view toggle animates both directions and preserves the week and selection', () => {
  const page = new Page();
  const animations = [];
  page.getUIContext = () => ({ animateTo(options, run) { animations.push(options); run(); } });
  page.loading = false;
  page.week = 3;
  const preview = Preview.build(selected([row]), undefined, []);
  page.preview = preview;
  page.switchView(true);
  assert.equal(page.listMode, true);
  page.switchView(true);
  page.switchView(false);
  assert.equal(page.listMode, false);
  assert.equal(page.week, 3);
  assert.equal(page.preview, preview);
  page.loading = true;
  page.switchView(true);
  assert.equal(animations.length, 2);
  assert.ok(animations.every(options => options.duration > 0));
});

test('the compact preview uses the shared segment and a single week picker, with no reserved notice row', () => {
  const view = read('feature/timetable/views/ShenzhenSelectionPanel.ets');
  assert.match(view, /CourseModeSegment\(\{ labels: \['课表', '课程'\], selectedIndex: this\.listMode \? 1 : 0/);
  assert.doesNotMatch(view, /weekStep\(|showPrevious\(|showNext\(|'下一周'|'上一周'/);
  const page = new Page();
  const scheduled = selected([{ ...row, pkjgmx: '1-8周,星期一第1-2节 A101' }]);
  page.preview = Preview.build(scheduled, new Date(2027, 2, 1).getTime(), [
    Period.ofHour(8, 30, 9, 20), Period.ofHour(9, 25, 10, 15)
  ]);
  assert.equal(page.scheduleNotice(), '');
  page.preview.hasCalendar = false;
  page.preview.defaultSchedule = true;
  page.preview.incomplete.push('unassigned');
  assert.match(page.scheduleNotice(), /1 门.*校历.*默认作息/);
});

test('selection opens at least seven local calendar days before the chosen start, including the full seventh day', () => {
  const start = new Date(2027, 0, 4).getTime();
  const boundary = new Date(2026, 11, 28, 23, 59, 59, 999).getTime();
  for (const invalid of [undefined, NaN, Infinity, -1, 0, boundary - 1, boundary]) {
    assert.equal(Preview.canPreview(invalid, boundary), false);
  }
  assert.equal(Preview.canPreview(start, boundary), true);
  assert.equal(Preview.canPreview(start, boundary + 1), false);
  assert.equal(Preview.canPreview(start, new Date(2026, 11, 10).getTime()), true);
  assert.equal(Preview.canPreview(new Date(2027, 0, 3, 23, 59).getTime(), boundary), false);
  assert.equal(Preview.canPreview(start, NaN), false);
});

test('uncached teaching terms preserve the server selection code even if another term is current', async () => {
  const provider = new Provider({ async request(s, config, path, options) {
    assert.equal(path, '/component/queryXnxq');
    assert.equal(options.useCache, false);
    return { statusCode: 200, body: JSON.stringify([{ ...termRows[0], sfdqxq: 1 }, termRows[1]]) };
  } });
  const rows = await provider.getShenzhenTeachingTerms(Object.assign(session(), { stuId: 'test-student' }));
  assert.equal(rows.find(term => term.isCurrent).termCode, '1');
  assert.equal(rows.find(term => term.termCode === '2').selectionCode, '2026-2027-2');
});

test('week picker animates to the target and ignores stale or out-of-range choices', () => {
  const page = new Page();
  page.preview = Preview.build(selected([row]), undefined, []);
  page.loading = false;
  let accept;
  page.showPicker = options => { accept = options.onAccept; };
  const jumps = [];
  page.swiper.changeIndex = (index, animated) => jumps.push([index, animated]);
  page.chooseWeek();
  accept({ index: 0 });
  accept({ index: 16 });
  accept({ index: 12 });
  assert.equal(page.targetWeek, 13);
  page.aboutToDisappear();
  accept({ index: 8 });
  assert.deepEqual(jumps, [[12, true]]);
});

test('queryYxkc uses the selected term and leaves import parameters alone', async () => {
  const [first, second] = terms();
  const calls = [];
  const provider = new Provider({ async request(s, config, path, options) {
    assert.equal(path, '/Xsxk/queryYxkc?sf_request_type=ajax');
    assert.equal(options.shenzhenReadOnly, true);
    assert.equal(options.useCache, false);
    assert.equal(options.method, 'POST');
    const fields = new URLSearchParams(options.body);
    assert.equal(fields.get('p_xkfsdm'), '');
    assert.equal(fields.get('p_sfmxzj'), '0');
    calls.push(['p_xn', 'p_xq', 'p_xnxq'].map(key => fields.get(key)));
    return { statusCode: 200, body: JSON.stringify({ yxkcList: [row] }) };
  } });
  for (const term of [first, second]) {
    assert.equal((await provider.getShenzhenSelection(session(), term))[0].name, row.kcmc);
  }
  assert.deepEqual(calls, [['2026-2027', '1', '2026-20271'], ['2026-2027', '2', '2026-2027-2']]);
  const legacy = new URLSearchParams(Provider.shenzhenSelectionBody(session(), second));
  assert.equal(legacy.get('p_xkfsdm'), 'yixuan');
  assert.equal(legacy.get('p_xnxq'), '2026-20272');
});

test('no network request for other campuses, demo accounts or logged out users', async () => {
  const provider = new Provider({ request: () => assert.fail('unexpected network call') });
  for (const changes of [{ campus: EasCampus.BENBU }, { campus: EasCampus.WEIHAI },
    { demoMode: true }, { webCookies: new Map() }]) {
    await assert.rejects(provider.getShenzhenSelection(Object.assign(session(), changes), terms()[0]), /登录深圳教务/);
  }
});

test('distinguishes expired authentication, HTTP failures, invalid data and an empty selection', async () => {
  const request = (statusCode, body = '') => new Provider({ request: async () => ({ statusCode, body }) })
    .getShenzhenSelection(session(), terms()[0]);
  await assert.rejects(request(401), /会话已失效/);
  await assert.rejects(request(403), /拒绝访问/);
  await assert.rejects(request(500), /选课查询失败/);
  for (const body of ['', '{}', '{"data":{"kbjclist":[]}}', '{"yxkcList":[{}]}', '{"success":false,"yxkcList":[]}']) {
    await assert.rejects(request(200, body));
  }
  assert.deepEqual(await request(200, '{"data":{"yxkcList":{"records":[]}}}'), []);
});

test('empty official timetables do not request selection data; invalid responses are not empty lists', async () => {
  const current = Object.assign(session(), { stuId: 'test-student' });
  const paths = [];
  const fetch = (body, statusCode = 200) => new Provider({ async request(s, cfg, path, options) {
    paths.push(path);
    if (path.startsWith('/Xsxk/')) {
      assert.equal(new URLSearchParams(options.body).get('p_xkfsdm'), 'yixuan');
      return { statusCode: 200, body: JSON.stringify({ yxkcList: [row] }) };
    }
    assert.equal(path, '/xszykb/queryxszykbzong');
    return { statusCode, body };
  } }).getTimetableOfTerm(current, terms()[1]);
  for (const body of ['[]', '{"data":{"list":[]}}', '[{"KEY":"bz"}]']) {
    assert.deepEqual(await fetch(body), []);
  }
  assert.deepEqual(paths, Array(3).fill('/xszykb/queryxszykbzong'));
  for (const body of ['', '{}', 'null', 'invalid', '{"success":false,"data":[]}', '{"code":500,"data":[]}',
    '{"other":[]}', '[{"KCMC":"未识别的课次"}]']) await assert.rejects(fetch(body));
  for (const status of [401, 403, 500]) await assert.rejects(fetch('[]', status));
  paths.length = 0;
  const courses = await fetch(JSON.stringify([{ KSJC: 2, JSJC: 3, XQJ: 1, ZC: '2-5', RWH: row.rwh }]));
  assert.deepEqual(paths, ['/xszykb/queryxszykbzong', '/Xsxk/queryYxkc?sf_request_type=ajax']);
  assert.equal(courses[0].name, row.kcmc);
  assert.deepEqual(courses[0].weekNumbers, [2, 3, 4, 5]);
});

test('pkjgmx paragraphs, full-width numbers, multiple intervals and even weeks map to actual periods', () => {
  const courses = selected([row, row]);
  const preview = Preview.build(courses, new Date(2027, 2, 1).getTime(), []);
  assert.equal(preview.courses.length, 1);
  assert.equal(preview.credits, 3.5);
  assert.equal(preview.weeks.length, 16);
  assert.equal(preview.events.length, 8 + 4 + 3);
  assert.equal(preview.hasCalendar, true);
  assert.equal(preview.defaultSchedule, true);
  const first = eventsOfWeek(preview.table, preview.events, 1);
  assert.deepEqual(first.map(e => e.getDow()), [1, 7]);
  assert.equal(first[0].place, 'A&101');
  assert.equal(first[0].teacher, row.dgjsmc);
  assert.equal(first[0].from, new Date(2027, 2, 1, 10, 30).getTime());
  assert.equal(first[0].to, new Date(2027, 2, 1, 12, 15).getTime());
  assert.equal(eventsOfWeek(preview.table, preview.events, 9).length, 0);
  assert.equal(eventsOfWeek(preview.table, preview.events, 10)[0].getDow(), 3);
});

test('missing calendar still renders week one, odd weeks and custom periods', () => {
  const preview = Preview.build(selected([{ ...row, pkjgmx: '1-5单周,星期一第1节' }]),
    undefined, [Period.ofHour(8, 15, 9, 5)]);
  assert.equal(preview.hasCalendar, false);
  assert.equal(preview.defaultSchedule, false);
  assert.deepEqual(preview.events.map(e => preview.table.getWeekNumber(e.from)), [1, 3, 5]);
  assert.ok(timetableEventSpan(preview.table, preview.events[0], 1));
  assert.equal(new Date(preview.events[0].from).getMinutes(), 15);
});

test('incomplete courses stay in the list with credits, not a misleading partial timetable', () => {
  const rows = ['', '34周,星期一第1节', '1周,星期一第13节', '1周,星期二第1节；待定']
    .map((pkjgmx, i) => ({ ...row, rwh: String(i), pkjgmx }));
  const preview = Preview.build(selected(rows), undefined, []);
  assert.deepEqual(preview.incomplete, ['0', '1', '2', '3']);
  assert.equal(preview.credits, 14);
  assert.deepEqual(preview.courses[0].lines, []);
  assert.deepEqual(preview.weeks, []);
});

test('preview and sync use the exact selected semester, date and edited bells without refetching import details', async t => {
  const account = session();
  t.mock.method(EasSessionStore, 'getInstance', () => ({ init: async () => {}, loadPreferred: async () => account }));
  const requested = [];
  const clicked = [];
  const first = parseShenzhenWebTerms(JSON.stringify([
    { xn: '2027-2028', xq: '3', xqmc: '春季学期', xnxq: '2027-2028-3' }
  ]))[0];
  const start = new Date(2028, 2, 6).getTime();
  const calls = ['getShenzhenTeachingTerms', 'getStartDate', 'getShenzhenScheduleStructure']
    .map(name => t.mock.method(Provider.prototype, name, async () => []));
  t.mock.method(Provider.prototype, 'getShenzhenSelection', async (_, term) => {
    requested.push(term);
    return selected([{ ...row, pkjgmx: '1周,星期一第1节 A101' }]);
  });
  const page = new Page();
  const busy = [];
  page.getUIContext = () => ({ getHostContext() {}, getPromptAction: () => ({ showToast() {} }) });
  page.onBusy = value => busy.push(value);
  page.timetableId = 'active';
  page.selectedStartTime = start;
  page.selectedSchedule = [Period.ofHour(10, 45, 11, 35)];
  await page.load();
  assert.equal(page.preview.events.length, 0);
  assert.match(page.error, /学期/);
  page.selectedTerm = first;
  await page.load();
  assert.deepEqual(requested, [first]);
  assert.ok(calls.every(call => call.mock.callCount() === 0));
  assert.equal(page.term.selectionCode, '2027-2028-3');
  assert.equal(page.preview.table.startTime, start);
  assert.equal(page.preview.events[0].from, new Date(2028, 2, 6, 10, 45).getTime());
  const { RdbHelper } = load('common/db/RdbHelper.ets');
  t.mock.method(RdbHelper, 'getInstance', () => ({}));
  t.mock.method(Sync, 'append', async (_, id, term, preview, active) => {
    clicked.push([id, term, preview, active()]);
    return 'ok';
  });
  await page.sync();
  assert.deepEqual(clicked, [['active', first, page.preview, true]]);
  assert.deepEqual(busy, [true, false]);
  page.visible = false;
  await page.sync();
  assert.equal(clicked.length, 1);
  assert.deepEqual(busy, [true, false]);
});

test('late term responses and account changes cannot replace the latest preview', async t => {
  let account = session();
  t.mock.method(EasSessionStore, 'getInstance', () => ({ init: async () => {}, loadPreferred: async () => account }));
  const choices = parseShenzhenWebTerms(JSON.stringify([...termRows, { xn: '2026-2027', xq: '3' }]));
  choices[1].isCurrent = true;
  let finish;
  const slow = new Promise(resolve => { finish = resolve; });
  t.mock.method(Provider.prototype, 'getShenzhenSelection', async (_, term) =>
    term.termCode === '3' ? slow : selected([row]));
  const page = new Page();
  page.getUIContext = () => ({ getHostContext() {} });
  page.selectedTerm = choices[1];
  await page.load();
  assert.equal(page.term, choices[1]);
  page.week = 4;
  await page.load();
  assert.equal(page.week, 4);
  page.selectedTerm = choices[2];
  const pending = page.load();
  await new Promise(resolve => setImmediate(resolve));
  page.selectedTerm = choices[1];
  await page.load();
  finish([]);
  await pending;
  assert.equal(page.loading, false);
  assert.equal(page.week, 1);
  assert.equal(page.preview.courses.length, 1);
  account = undefined;
  await page.checkSession();
  assert.equal(page.preview.courses.length, 0);
  assert.match(page.error, /账号已变化/);
});

function destination() {
  const table = Object.assign(new EasTimetable(), {
    id: 'active', code: 'SHENZHEN:2026-20271', startTime: new Date(2026, 8, 7).getTime(),
    endTime: new Date(2027, 0, 18).getTime() - 1
  });
  const tables = [table];
  const subjects = [];
  const events = [];
  const db = {
    getTimetables: async () => tables,
    getTimetableById: async id => tables.find(t => t.id === id),
    getImportBase: async () => [],
    getEventsOfTimetable: async id => events.filter(e => e.timetableId === id),
    getSubjectsOfTimetable: async id => subjects.filter(s => s.timetableId === id),
    async syncSelectionTerm(plan) {
      assert.equal(plan.target.code, 'SHENZHEN:2026-20272');
      assert.ok(plan.inserts.every(e => e.timetableId === plan.target.id));
      assert.ok(plan.subjects.every(s => s.timetableId === plan.target.id));
      if (plan.create) tables.push(plan.target);
      subjects.push(...plan.subjects);
      events.push(...plan.inserts);
    }
  };
  return { db, table, tables, subjects, events };
}

test('sync appends only missing classes to an existing next term and reuses subjects across refreshes', async () => {
  const { db, events, subjects, tables, table } = destination();
  const term = terms()[1];
  const monday = new Date(2027, 2, 1).getTime();
  const originalEnd = table.endTime;
  tables.push(Object.assign(new EasTimetable(), { id: 'spring', code: 'SHENZHEN:2026-20272', startTime: monday,
    name: '我的春季课表', endTime: monday + 7 * 86400000 - 1 }));
  const rows = selected([{ ...row, pkjgmx: '1-3周,星期一第1节 A101' }, { ...row, rwh: 'pending', pkjgmx: '' }]);
  const preview = Preview.build(rows, monday, []);
  const original = JSON.stringify(preview);
  const manual = { ...preview.events[0], timetableId: 'spring', place: '手动修改', subjectId: 'user' };
  const exam = { ...preview.events[1], timetableId: 'active', type: EasEventType.EXAM };
  events.push(manual, exam);
  assert.match(await Sync.append(db, 'active', term, preview, () => true), /1 门课程.*2 个课次.*跳过 1 门/);
  assert.equal(JSON.stringify(preview), original);
  assert.equal(events[0], manual);
  assert.equal(events[1], exam);
  assert.equal(events[2].timetableId, 'spring');
  assert.equal(events[2].subjectId, subjects[0].id);
  assert.equal(subjects[0].credit, 3.5);
  assert.equal(subjects[0].code, row.kcdm);
  assert.equal(events[2].from, preview.events[1].from);
  assert.equal(events[2].fromNumber, 1);
  assert.match(await Sync.append(db, 'active', term, Preview.build(rows, monday, []), () => true), /均在时间表中/);
  assert.equal(events.length, 4);
  const more = Preview.build(selected([{ ...row, pkjgmx: '1-4周,星期一第1节 B202' }]), monday, []);
  await Sync.append(db, 'active', term, more, () => true);
  assert.equal(events.length, 5);
  assert.equal(subjects.length, 1);
  assert.equal(events[4].subjectId, subjects[0].id);
  assert.equal(events[2].place, 'A101');
  assert.equal(tables.length, 2);
  assert.equal(tables[1].name, '我的春季课表');
  assert.equal(table.endTime, originalEnd);
});

test('sync creates a separate term with its own calendar and schedule even if week one has no classes', async () => {
  const { db, table, tables, events } = destination();
  const previous = JSON.stringify(table);
  const monday = new Date(2027, 2, 1).getTime();
  const preview = Preview.build(selected([{ ...row, pkjgmx: '2-4周,星期二第1节' }]), monday,
    [Period.ofHour(7, 40, 8, 25)]);
  await Sync.append(db, table.id, terms()[1], preview, () => true);
  assert.equal(JSON.stringify(table), previous);
  const spring = tables[1];
  assert.notEqual(spring.id, table.id);
  assert.equal(spring.name, '2026-2027 春季');
  assert.equal(spring.startTime, monday);
  assert.equal(spring.scheduleStructure[0].from.hour, 7);
  assert.equal(spring.getWeekNumber(events[0].from), 2);
  await Sync.append(db, table.id, terms()[1], preview, () => true);
  assert.equal(tables.length, 2);
  assert.equal(events.length, 3);
  spring.startTime += 7 * 86400000;
  assert.match(await Sync.append(db, table.id, terms()[1], preview, () => true), /开学日期不一致/);
  assert.equal(events.length, 3);
});

test('timeline crosses holidays in both directions, isolates other campuses and resolves widget teaching weeks', async () => {
  const { TimetableTimeline } = load('feature/timetable/data/TimetableTimeline.ets');
  const { WidgetWeek } = load('feature/widget/WidgetWeek.ets');
  const { db, table, tables, events } = destination();
  const monday = new Date(2027, 2, 1).getTime();
  const week = 7 * 86400000;
  await Sync.append(db, table.id, terms()[1], Preview.build(selected([row]), monday, []), () => true);
  const spring = tables[1];
  const extra = ['BENBU:2026-20272', 'WEIHAI:2026-20272', 'LOCAL:mine', 'DEMO:SHENZHEN:2026-20272',
    'SHENZHEN:GRAD:2026-20272'].map(code => Object.assign(new EasTimetable(), { code, startTime: monday,
      endTime: monday + 18 * week - 1 }));
  const now = new Date(2026, 11, 25).getTime();
  const timeline = TimetableTimeline.build(table, [...extra, ...tables], now);
  assert.deepEqual(timeline.ids(), [spring.id, table.id]);
  assert.equal(timeline.weekAt(now), 16);
  assert.equal(timeline.weekAt(table.endTime), 19);
  assert.equal(timeline.weekAt(table.endTime + 1), -1);
  assert.equal(timeline.termAt(monday - 1), undefined);
  assert.equal(timeline.weekAt(monday), 1);
  assert.equal(timeline.termAt(monday + week), spring);
  assert.equal(timeline.weekAt(monday + week), 2);
  assert.equal(timeline.weekAt(spring.endTime), 16);
  assert.equal(timeline.weekAt(spring.endTime + 1), -1);
  const across = WidgetWeek.view(WidgetWeek.pack(events, monday, table, timeline), true, 'ready', monday, true);
  assert.equal(across.days[0].teachingWeek, 0);
  assert.equal(across.days[1].teachingWeek, 1);
  assert.ok(across.days[1].hasEvents);
  for (let i = 0; i <= 25; i++) {
    const date = monday - i * week;
    const grid = timeline.gridAt(date);
    assert.equal(grid.startTime + (TimetableTimeline.offset(grid, date) - 1) * week, date);
  }
});

test('exam weeks 18 and 19 keep the displayed term after loading events, even when classes end in week 17', async () => {
  const { TimetableTimeline } = load('feature/timetable/data/TimetableTimeline.ets');
  const { WidgetWeek } = load('feature/widget/WidgetWeek.ets');
  const week = 7 * 86400000;
  const start = new Date(2026, 7, 31).getTime();
  const day = n => start + (n - 1) * week;
  for (const campus of ['WEIHAI', 'BENBU', 'SHENZHEN']) {
    const { table } = destination();
    Object.assign(table, { code: campus + ':2026-20271', startTime: start, endTime: day(20) - 1 });
    const next = Object.assign(new EasTimetable(), { id: 'next', code: campus + ':2026-20272',
      startTime: day(27), endTime: day(45) - 1 });
    const at = (type, n) => ({ id: String(n), timetableId: table.id, type,
      from: day(n) + 8 * 3600000, to: day(n) + 10 * 3600000, name: 'Math', place: '' });
    for (const tables of [[table], [table, next]]) {
      const timeline = TimetableTimeline.build(table, tables, day(17));
      const rows = [at(EasEventType.CLASS, 17), at(EasEventType.EXAM, 19)];
      for (const includeWeek18 of [false, true]) {
        if (includeWeek18) rows.push(at(EasEventType.EXAM, 18));
        assert.deepEqual(await timeline.events({ getTimelineEvents: async () => rows }), rows);
        for (const n of [18, 19]) {
          assert.equal(timeline.termAt(day(n)), table);
          assert.equal(timeline.weekAt(day(n)), n);
          assert.equal(timeline.weekAt(day(n + 1) - 1), n);
        }
        assert.equal(timeline.termAt(day(20)), undefined);
        if (tables.length === 2) assert.equal(timeline.weekAt(day(27)), 1);
        const packed = WidgetWeek.pack(rows, day(19), table, timeline);
        assert.equal(WidgetWeek.view(packed, true, 'ready', day(19), true).days[1].teachingWeek, 19);
      }
    }
  }
});

test('a late exam remains visible in a gap without extending teaching weeks or shadowing the new term', async () => {
  const { TimetableTimeline } = load('feature/timetable/data/TimetableTimeline.ets');
  const { db, table, tables, events } = destination();
  const monday = new Date(2027, 2, 1).getTime();
  await Sync.append(db, table.id, terms()[1], Preview.build(selected([row]), monday, []), () => true);
  const exam = { timetableId: table.id, type: EasEventType.EXAM, from: monday - 5000000, to: monday - 4000000 };
  const last = { timetableId: table.id, type: EasEventType.CLASS, from: table.endTime - 5000000, to: table.endTime - 4000000 };
  table.endTime = monday - 1;
  const timeline = TimetableTimeline.build(table, tables, monday);
  const rows = await timeline.events({ getTimelineEvents: async () => [last, exam, ...events] });
  assert.ok(rows.includes(exam));
  assert.ok(rows.includes(last));
  assert.equal(timeline.weekAt(exam.from), -1);
  assert.equal(timeline.weekAt(monday), 1);
  assert.equal(timeline.termAt(monday).id, tables[1].id);
});

test('a separate resit before spring leaves the autumn finals intact and a reload clears a stale break', async () => {
  const { TimetableTimeline } = load('feature/timetable/data/TimetableTimeline.ets');
  const { table } = destination();
  const week = 7 * 86400000;
  const date = n => table.startTime + (n - 1) * week;
  const spring = Object.assign(new EasTimetable(), { id: 'spring', code: 'SHENZHEN:2026-20272',
    startTime: date(26), endTime: date(44) - 1 });
  table.endTime = spring.startTime - 1;
  const timeline = TimetableTimeline.build(table, [table, spring], date(18));
  const row = (n, type) => ({ timetableId: table.id, type, from: date(n) + 1000, to: date(n) + 2000 });
  const resit = row(25, EasEventType.EXAM);
  const rows = [resit, row(17, EasEventType.CLASS), row(19, EasEventType.EXAM)];
  const db = { getTimelineEvents: async () => rows };
  assert.ok((await timeline.events(db)).includes(resit));
  assert.deepEqual([18, 19, 20, 25, 26].map(n => timeline.weekAt(date(n))), [18, 19, -1, -1, 1]);
  rows.push(row(24, EasEventType.CLASS));
  assert.deepEqual(await timeline.events(db), rows);
  assert.deepEqual([24, 25, 26].map(n => timeline.weekAt(date(n))), [24, 25, 1]);
});

test('sync rejects placeholder and stale dates, changed accounts, other campuses and missing targets', async () => {
  const { db, events, subjects, table } = destination();
  const preview = Preview.build(selected([row]), undefined, []);
  const term = terms()[1];
  await Sync.append(db, 'active', term, preview, () => true);
  preview.hasCalendar = true;
  await Sync.append(db, 'active', term, preview, () => true);
  const valid = Preview.build(selected([row]), new Date(2027, 2, 1).getTime(), []);
  await Sync.append(db, 'missing', term, valid, () => true);
  await Sync.append(db, 'active', term, valid, () => false);
  for (const code of ['WEIHAI:2026-20271', 'BENBU:2026-20271', 'DEMO:sample']) {
    table.code = code;
    await Sync.append(db, 'active', term, valid, () => true);
  }
  assert.deepEqual(events, []);
  assert.deepEqual(subjects, []);
});

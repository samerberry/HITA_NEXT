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
  if (file.endsWith('ShenzhenSelectionPanel.ets') ||
    file.endsWith('CourseSelectionPage.ets')) {
    source = source.slice(0, source.indexOf('  @Builder')) + '}';
    source = source.replace(/^@(Entry|Component)\r?\n/gm, '')
      .replace(/@(State|Prop|StorageProp|Watch)(\([^)]*\))?\s+/g, '')
      .replace(/struct ShenzhenSelectionPanel/, 'class ShenzhenSelectionPanel')
      .replace('struct CourseSelectionPage', 'export class CourseSelectionPage');
  }
  const mod = { exports: {} };
  cache.set(file, mod);
  const req = name => {
    if (name === '@kit.ArkData') return { preferences: {} };
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (name.endsWith('/CourseTextPickerDialog')) return {};
    if (name.endsWith('/common/theme/HitaDesign')) return load('common/theme/HitaDesign.ets');
    if (name.endsWith('/common/theme/HitaColors')) return { HitaColors: { primary: 'primary' } };
    if (name.startsWith('@kit.') || name.includes('/common/theme/')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(file), name + '.ets'));
  };
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', 'SwiperController', 'Curve', '$r', 'Scroller', js)(
    req, mod, mod.exports, class {}, { FastOutSlowIn: 'FastOutSlowIn' }, key => key, class { scrollToIndex() {} });
  return mod.exports;
}

const { parseShenzhenSelection: parse, parseShenzhenWebTerms, selectionCourseTitle } =
  load('feature/eas/data/ShenzhenWebTimetableParser.ets');
const { ShenzhenSelectionPreview: Preview } = load('feature/eas/data/ShenzhenSelectionPreview.ets');
const { ShenzhenSelectionSync: Sync } = load('feature/eas/data/ShenzhenSelectionSync.ets');
const { EasDataProvider: Provider } = load('feature/eas/EasDataProvider.ets');
const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
const { EasTimePeriodInDay: Period, EasTimetable, EasEventType } = load('common/model/timetable/TimetableModels.ets');
const { timetableEventSpan, eventsOfWeek } = load('feature/timetable/views/TimetableWeekDraw.ets');
const { ShenzhenSelectionPanel: Page } = load('feature/timetable/views/ShenzhenSelectionPanel.ets');
const { ShenzhenCoursePlan: Plan, planMeeting } = load('feature/eas/data/ShenzhenCoursePlan.ets');
const { ShenzhenCourseCatalog: Catalog } = load('feature/eas/data/ShenzhenCourseCatalog.ets');
const { ShenzhenSelectionList } = load('feature/eas/data/ShenzhenSelectionList.ets');
const { nextSelectionTerm } = load('feature/eas/data/SelectionTerm.ets');
const { CourseSelectionPage } = load('pages/CourseSelectionPage.ets');
const { TimetableSelectionStore } = load('feature/timetable/data/TimetableSelectionStore.ets');
const { SelectedCourseReader } = load('feature/eas/data/SelectedCourseReader.ets');
const { WeihaiSelectionReader } = load('feature/eas/data/WeihaiSelectionReader.ets');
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

test('深圳仅查询个人课池，先用相同查询条件初始化，不提交选退课', async () => {
  const calls = [];
  const provider = new Provider({ async request(_s, _cfg, path, options) {
    assert.equal(options.method, 'POST');
    assert.equal(options.shenzhenReadOnly, true);
    assert.equal(options.useCache, false);
    calls.push({ path, form: new URLSearchParams(options.body) });
    const list = { list: [row], total: 65, pageSize: 20 };
    const data = path.includes('queryYxkc') ? { yxkcList: [], xkgzszList: [
      { xkfsdm: 'x1', xkfsmc: '选修' }, { XKFSDM: 'x1' }, { xkfsdm: 'yixuan' }
    ] } : { kxrwList: list };
    return { statusCode: 200, body: JSON.stringify(data) };
  } });
  const pools = [];
  await provider.getShenzhenSelection(session(), terms()[1], pools);
  assert.deepEqual(pools.map(p => [p.code, p.name]), [['x1', '选修']]);
  await assert.rejects(provider.getShenzhenCatalog(session(), terms()[1], '数学 & B', 1, ''), /选课类别/);
  const pool = await provider.getShenzhenCatalog(session(), terms()[1], '数学 & B', 4, pools[0].code);
  assert.equal(pool.more, false);
  assert.equal(pool.courses[0].name, row.kcmc);
  assert.deepEqual(calls.map(item => item.path.split('?')[0]), [
    '/Xsxk/queryYxkc', '/Xsxk/queryYxkc', '/Xsxk/queryKxrw'
  ]);
  assert.equal(calls[1].form.toString(), calls[2].form.toString());
  assert.deepEqual(['p_xn', 'p_xq', 'p_xnxq', 'p_gjz', 'p_kc_gjz', 'p_xkfsdm', 'pageNum']
    .map(key => calls[2].form.get(key)), ['2026-2027', '2', '2026-2027-2', '数学 & B', '数学 & B', 'x1', '4']);
});

test('课池初始化取消或拒绝访问时停止，不把已选课程误当成可选教学班', async () => {
  let active = true;
  let calls = 0;
  const p = new Provider({ async request() {
    active = false;
    calls++;
    return { statusCode: 403, body: 'forbidden' };
  } });
  for (const account of [new EasSession(), Object.assign(session(), { demoMode: true }),
    Object.assign(session(), { campus: EasCampus.WEIHAI })]) {
    await assert.rejects(p.getShenzhenCatalog(account, terms()[0], '', 1, 'x1'), /深圳教务/);
  }
  assert.equal(calls, 0);
  await assert.rejects(p.getShenzhenCatalog(session(), terms()[0], '', 1, 'x1', () => active), /取消/);
  await assert.rejects(p.getShenzhenCatalog(session(), terms()[0], '', 1, 'x1'), /拒绝访问/);
  assert.equal(calls, 2);
  assert.throws(() => Catalog.parse('{"yxkcList":[]}', 1, 'x1'), /未读取/);
  assert.throws(() => Catalog.parse('{"jg":-1,"kxrwList":[]}', 1, 'x1'), /查询失败/);
});

test('课池支持二进制周次、单双周、结构化节次和教室，多段排课缺一段时不虚报无冲突', () => {
  const courses = Catalog.parse(JSON.stringify({ rwList: { list: [
    { ...row, pkjgmx: '<p>1-8单周,星期三第3-4节 [T3401]</p>' },
    { ...row, rwh: 'T2', sksjList: [{ xqj: '5', ksjc: '7', jsjc: '8', zc: '101'.padEnd(33, '0'), jasmc: 'B' }] },
    { ...row, rwh: 'T3', sksjList: [{ xqj: '3', ksjc: '5', zc: '1-2' }, { xqj: 8, zc: '1-2' }] }
  ] } }), 1, 'x1').courses;
  const result = Plan.build(courses, 0, []).preview;
  assert.equal(result.events.length, 6);
  assert.equal(result.events[0].place, 'T3401');
  assert.equal(result.events[5].place, 'B');
  assert.equal(result.table.getWeekNumber(result.events[5].from), 3);
  assert.deepEqual(result.incomplete, ['T3']);
});

test('合并预览按周次与节次求交，保持原始课程独立', () => {
  const courses = selected([
    { ...row, pkjgmx: planMeeting('1-4单', 1, 1, 2, '') },
    { ...row, rwh: 'T2', kcdm: 'C2', kcmc: '英语', pkjgmx: planMeeting('1-4', 1, 2, 3, '') },
    { ...row, rwh: 'T3', kcdm: 'C3', kcmc: '物理', pkjgmx: planMeeting('1-4双', 1, 5, 6, '') }
  ]);
  const initial = JSON.stringify(courses);
  const a = Plan.build(courses, 0, []);
  assert.equal(a.conflicts.length, 1);
  assert.equal(a.conflicts[0].detail(), '第 1、3 周 · 周一 · 2 节');
  assert.deepEqual(a.conflictKeys.sort(), ['T1', 'T2']);
  a.preview.courses[1].lines.length = 0;
  assert.equal(JSON.stringify(courses), initial);
});

test('体育项目跟随教学任务展示，个人课池、已选周表和确认框一致，课表同步仍用教务原名', async () => {
  const pe = { ...row, kcmc: '体育D', kcdm: 'PE4', tyxm: '046', tyxmmc: '(乒乓球初级)', id: 'request',
    pkjgmx: '1-4周,星期一第3-4节 综合馆' };
  const other = { ...pe, tyxmmc: null, TYXMMC: ' （网球初级） ', rwh: 'T2', id: 'request-2' };
  const catalog = Catalog.parse(JSON.stringify({ kxrwList: { list: [pe, other] } }), 1, 'sports');
  const courses = selected([pe, other]);
  for (const rows of [catalog.courses, courses]) {
    assert.deepEqual(rows.map(selectionCourseTitle), ['体育D · 乒乓球初级', '体育D · 网球初级']);
    assert.deepEqual(rows.map(course => course.name), ['体育D', '体育D']);
  }
  const plan = Plan.build(courses, 0, []);
  assert.equal(plan.conflicts[0].names, '乒乓球初级 与 网球初级');
  const { events, gridEvents } = plan.preview;
  assert.equal(gridEvents[0].name, '乒乓球初级');
  assert.equal(events[0].name, '体育D');
  assert.deepEqual(gridEvents.map(e => [e.id, e.subjectId, e.from]), events.map(e => [e.id, e.subjectId, e.from]));
  assert.equal(gridEvents[0].getDurationInMinutes(), events[0].getDurationInMinutes());
  const page = new CourseSelectionPage();
  page.alive = true;
  page.terms = terms();
  let prompt;
  page.getUIContext = () => ({ getPromptAction: () => ({
    showDialog: async opts => { prompt = opts; return { index: 0 }; }
  }) });
  assert.equal(await page.confirm(catalog.courses[0]), false);
  assert.match(prompt.message, /体育D · 乒乓球初级/);
  assert.doesNotMatch(prompt.message, /网球初级/);
  assert.equal(selectionCourseTitle(selected([{ ...pe, kcmc: '体育D（乒乓球初级）' }])[0]), '体育D（乒乓球初级）');
  assert.equal(selectionCourseTitle(selected([{ ...pe, tyxmmc: '(网球（提高班）)' }])[0]), '体育D · 网球（提高班）');
  assert.equal(selectionCourseTitle(selected([{ ...pe, tyxmmc: '()' }])[0]), '体育D');
  assert.equal(selectionCourseTitle(selected([{ ...pe, tyxmmc: '', pkjgmx: '1-4周,星期一第3-4节 羽毛球馆' }])[0]), '体育D');
});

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

test('选课在教务功能内独立打开，位于成绩管理和学分查询之间', () => {
  const home = read('pages/Home.ets');
  const academic = home.slice(home.indexOf("this.moreSectionTitle('教务功能')"), home.indexOf('private moreCampusColumn()'));
  const titles = [...academic.matchAll(/HitaListRow\(\{[^}]*?title:\s*([^,]+),/g)].map(match => match[1]);
  const row = academic.slice(academic.indexOf("title: this.sessionInfo?.campus"), academic.indexOf("title: '学分查询'"));
  for (const campus of [EasCampus.SHENZHEN, EasCampus.BENBU, EasCampus.WEIHAI, undefined]) {
    const render = expression => new Function('EasCampus', 'return ' + expression)
      .call({ sessionInfo: campus && { campus } }, EasCampus);
    const labels = titles.map(render);
    const score = labels.indexOf('成绩管理');
    assert.ok(score >= 0);
    const expected = campus === EasCampus.SHENZHEN ? '选课' : '查看已选课程';
    assert.deepEqual(labels.slice(score, score + 3), ['成绩管理', expected, '学分查询']);
    assert.equal(labels.filter(label => label === expected).length, 1);
    const subtitle = render(row.match(/subtitle:\s*([^,]+),/)[1]);
    if (campus === EasCampus.SHENZHEN) assert.match(subtitle, /分类选课/);
    else assert.equal(subtitle, '查看下学期已选课程与周表');
  }
  assert.match(row, /getRouter\(\)\.pushUrl\(\{\s*url:\s*'pages\/CourseSelectionPage'/);
  assert.match(academic, /sys\.symbol\.course'\),\s+title: this\.sessionInfo/);
  assert.doesNotMatch(read('pages/CourseSelectionPage.ets'), /加入清单后逐门选课|个教学班 · /);
  assert.doesNotMatch(row, /openImportTimetableSheet|openAcademicPanel|canPreview|disabled:/);
  const pages = JSON.parse(read('../resources/base/profile/main_pages.json')).src;
  assert.equal(pages.filter(item => item === 'pages/CourseSelectionPage').length, 1);
});

test('从乱序教务列表取下学期，不跳过已提前标为当前的春季，也不虚构未发布的学期', () => {
  const at = new Date(2027, 0, 1).getTime();
  const [fall, spring] = terms();
  const summer = { ...fall, termCode: '3', isCurrent: false };
  const nextFall = { ...fall, yearCode: '2027-2028', termCode: '1', isCurrent: false };
  fall.isCurrent = true;
  spring.isCurrent = false;
  assert.equal(nextSelectionTerm([fall, summer, nextFall, spring], at), 3);
  assert.equal(nextSelectionTerm([fall], at), -1);
  fall.isCurrent = false;
  spring.isCurrent = true;
  assert.equal(nextSelectionTerm([spring, summer, fall], at), 0);
  assert.equal(nextSelectionTerm([summer, nextFall, fall], new Date(2027, 5, 18).getTime()), 1);
});

test('个人课表缺少学分和课程类型时不显示虚假的零学分或重复分类', async () => {
  const page = new Page();
  const courses = selected([{ ...row, xf: '' }, { ...row, rwh: 'T2', xf: '1' }]);
  page.preview = Preview.build(courses, 0, []);
  assert.equal(page.courseSummary(), '2 门');
  assert.deepEqual(page.courseGroups().map(group => group.name), ['']);
  let message = '';
  page.getUIContext = () => ({ getPromptAction: () => ({ showDialog: async options => { message = options.message; } }) });
  await page.detail('T1');
  assert.ok(message.includes(row.dgjsmc));
  assert.doesNotMatch(message, /学分/);
  courses[0].credits = 2;
  courses[0].selectionModeName = '必修';
  page.preview = Preview.build(courses, 0, []);
  assert.equal(page.courseSummary(), '2 门 · 3 学分');
  assert.deepEqual(page.courseGroups().map(group => group.name), ['必修', '其他课程']);
});

test('深圳第三栏直接合并已选与清单，优先采用教务结果，备选班按课号计学分', () => {
  const view = read('pages/CourseSelectionPage.ets');
  assert.match(view, /\['可选课程', '选课清单', '预览课表'\]/);
  assert.doesNotMatch(view, /已选方案|看周表/);
  assert.match(view, /仅看已选/);
  assert.doesNotMatch(view, /备选方案|showMore\(|simulationOnly/);
  const page = new CourseSelectionPage();
  const [official, alt1, alt2] = selected([
    { ...row, pkjgmx: '5-8周,星期一第1-2节' },
    { ...row, kcmc: '体育D', tyxmmc: '乒乓球', kcdm: 'PE', xf: '1', rwh: 'T2', pkjgmx: '3-6周,星期一第1-2节' },
    { ...row, kcmc: '体育D', tyxmmc: '武术', kcdm: 'PE', xf: '1', rwh: 'T3', pkjgmx: '2周,星期二第1-2节' }
  ]);
  page.readOnly = false;
  page.selected = [official];
  page.list.courses = [{ ...official, name: '旧数据' }, alt1, alt2];
  page.updateList();
  assert.deepEqual(page.displayedPreview().courses.map(it => it.name), [row.kcmc, '体育D', '体育D']);
  assert.equal(page.displayedPreview().firstWeek, 2);
  assert.deepEqual(page.plan.pendingKeys, ['T2', 'T3']);
  assert.deepEqual(page.plan.conflictKeys.sort(), ['T1', 'T2']);
  assert.match(page.conflictText('T1'), /乒乓球冲突\n第 5-6/);
  assert.match(page.conflictText('T2'), /高等数学冲突\n第 5-6/);
  assert.equal(page.conflictText('T3'), '');
  assert.equal(Plan.estimatedCredits(page.displayedPreview().courses), 4.5);
  assert.equal(Plan.estimatedCredits([alt1, { ...alt2, credits: 2 }]), undefined);
  assert.equal(Plan.estimatedCredits([{ ...alt1, credits: 0 }]), undefined);
  assert.doesNotMatch(page.totalCredits(), /预计共/);
  page.changeTab(1);
  assert.match(page.totalCredits(), /预计共 4.5 学分/);
  page.selectedOnly = true;
  assert.deepEqual(page.displayedPreview().courses, [official]);
  assert.equal(page.displayedPreview().firstWeek, 5);
  page.clearTerm();
  assert.equal(page.displayedPreview().courses.length, 0);
  assert.equal(page.selectedOnly, false);
  assert.equal(page.plan.conflictKeys.length, 0);
});

test('默认展示首个预选课周次，加入更晚的教学班后切换第三栏可自动定位', async () => {
  const page = new CourseSelectionPage();
  const [a, b, c] = selected([row, { ...row, rwh: 'T2', pkjgmx: '7-10周,星期三第5-6节' },
    { ...row, rwh: 'T3', pkjgmx: '12-14周,星期五第1-2节' }]);
  Object.assign(page, { readOnly: false, selected: [a], tab: 0, alive: true, enrollment: {} });
  page.list.courses = [b];
  page.updateList();
  const panel = new Page();
  Object.assign(panel, { providedPreview: page.displayedPreview(), providedSession: session(),
    pendingKeys: page.plan.pendingKeys, selectedTerm: terms()[1] });
  panel.aboutToAppear();
  assert.equal(panel.week, 7);
  page.list.toggle = async item => { page.list.courses.push(item); };
  await page.toggle(Object.assign(c, { selectionRequestID: 'fixture', selectionModeID: 'pool' }));
  assert.equal(page.tab, 0);
  page.changeTab(2);
  assert.equal(page.tab, 2);
  assert.equal(page.previewWeek, 12);
  assert.equal(page.previewList, false);
  c.teacher = '乙老师';
  c.lines = b.lines.slice();
  page.updateList();
  assert.match(page.conflictText(b.key), /与乙老师的教学班冲突/);
  assert.doesNotMatch(page.conflictText(b.key), /高等数学/);
  page.clearTerm();
  assert.equal(page.previewWeek, 0);
});

test('没有教务已选时也能预览，未排课保留在列表，移出和核对不会改变已选课程', async () => {
  const page = new CourseSelectionPage();
  const [a, b] = selected([{ ...row, pkjgmx: '4-5周,星期三第1-2节' }, { ...row, rwh: 'T2', pkjgmx: '' }]);
  Object.assign(page, { readOnly: false, alive: true, enrollment: {}, tab: 2 });
  page.list.courses = [a, b];
  page.updateList();
  assert.deepEqual(page.displayedPreview().incomplete, ['T2']);
  const panel = new Page();
  Object.assign(panel, { providedPreview: page.displayedPreview(), providedSession: session(),
    pendingKeys: page.plan.pendingKeys, selectedTerm: terms()[1] });
  panel.aboutToAppear();
  assert.equal(panel.week, 4);
  assert.equal(panel.listMode, false);
  const toggled = [];
  page.list.toggle = async row => {
    toggled.push(row.key);
    page.list.courses = page.list.courses.filter(item => item.key !== row.key);
  };
  page.removeFromPreview('missing');
  page.list.receipts = [{ status: 'unknown', key: a.key }];
  page.removeFromPreview(a.key);
  assert.deepEqual(toggled, []);
  page.list.receipts = [];
  page.removeFromPreview(a.key);
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(toggled, [a.key]);
  assert.deepEqual(page.displayedPreview().courses.map(it => it.key), ['T2']);
  assert.deepEqual(page.preview.courses, []);
  page.list.courses = [];
  page.apply({ updated: true, courses: [b], pools: [], message: '' });
  assert.deepEqual(page.displayedPreview().courses.map(it => it.key), ['T2']);
  assert.deepEqual(page.plan.pendingKeys, []);
  page.removeFromPreview(b.key);
  assert.deepEqual(toggled, [a.key]);
});

test('合并周表只能手动另存，正式同步入口不会把预选写入教务课表', async t => {
  const { ShenzhenPreviewTimetable: Snapshot } = load('feature/eas/data/ShenzhenPreviewTimetable.ets');
  const append = t.mock.method(Sync, 'append', async () => 'synced');
  const show = t.mock.method(Snapshot, 'show', async () => 'shown');
  const account = session();
  const page = new Page();
  let answer = 0;
  Object.assign(page, { providedPreview: Preview.build(selected([row]), new Date(2027, 2, 1).getTime(), []),
    providedSession: account, pendingKeys: ['T1'], selectedTerm: terms()[1], timetableId: 'active',
    getUIContext: () => ({ getPromptAction: () => ({ showToast() {}, showDialog: async () => ({ index: answer }) }) }) });
  t.mock.method(EasSessionStore, 'getInstance', () => ({ loadPreferred: async () => account }));
  t.mock.method(load('common/db/RdbHelper.ets').RdbHelper, 'getInstance', () => ({}));
  page.aboutToAppear();
  await page.sync();
  await page.showInTimetable();
  assert.equal(show.mock.callCount(), 0);
  answer = 1;
  await page.showInTimetable();
  assert.equal(append.mock.callCount(), 0);
  assert.equal(show.mock.callCount(), 1);
  assert.equal(show.mock.calls[0].arguments[3], page.providedPreview);
  page.pendingKeys = [];
  await page.sync(true);
  assert.equal(show.mock.callCount(), 1);
});

test('本部和威海进入同一只读页面，直接读取教务下学期，切换学期后旧请求不能覆盖周表', async t => {
  const account = session();
  const current = new Date();
  const year = current.getFullYear() - (current.getMonth() < 7 ? 1 : 0);
  const [fall, spring] = terms();
  fall.yearCode = spring.yearCode = year + '-' + (year + 1);
  fall.termCode = '1';
  fall.isCurrent = true;
  spring.termCode = '2';
  spring.isCurrent = false;
  t.mock.method(EasSessionStore, 'getInstance', () => ({ init: async () => {}, loadPreferred: async () => account }));
  t.mock.method(TimetableSelectionStore, 'getInstance', () => ({ init: async () => {}, load: async () => 'sample' }));
  const calls = [];
  const responses = [];
  for (const [campus, reader] of [[EasCampus.WEIHAI, WeihaiSelectionReader], [EasCampus.BENBU, SelectedCourseReader]]) {
    t.mock.method(reader, 'read', async (_provider, who, term) => {
      calls.push([campus, who.campus, term.termCode]);
      if (term === fall) return new Promise(resolve => responses.push(resolve));
      return selected([row]);
    });
  }
  for (const campus of [EasCampus.BENBU, EasCampus.WEIHAI]) {
    account.campus = campus;
    const page = new CourseSelectionPage();
    page.alive = true;
    page.getUIContext = () => ({ getHostContext: () => ({}) });
    page.provider = { getAllTerms: async () => [fall, spring], getStartDate: async () => 0 };
    await page.open();
    assert.equal(page.error, '');
    assert.equal(page.termIndex, 1);
    assert.deepEqual(calls.at(-1), [campus, campus, '2']);
    assert.equal(page.readOnly, true);
    assert.equal(page.enrollment, undefined);
    assert.equal(page.tab, 2);
    assert.ok(page.preview.weeks.length);
    const oldRequest = page.loadTerm(0);
    await page.loadTerm(1);
    responses.shift()([]);
    await oldRequest;
    assert.deepEqual(page.selected.map(it => it.key), ['T1']);
    assert.equal(page.termIndex, 1);
    page.provider.getAllTerms = async () => [fall];
    await page.open();
    assert.equal(page.termIndex, -1);
    assert.match(page.error, /暂未公布下学期/);
    assert.equal(page.selected.length, 0);
  }
});

test('提交记录只在选课清单学期行显示，关闭回到原清单，清空学期后关闭记录', () => {
  const view = read('pages/CourseSelectionPage.ets');
  const header = view.slice(view.indexOf('private header()'), view.indexOf('private filtersRow()'));
  const bar = view.slice(view.indexOf('private termBar()'), view.indexOf('private history()'));
  assert.doesNotMatch(header, /label: '更多'|label: '提交记录'/);
  assert.match(header, /label: '刷新'/);
  assert.match(bar, /!this\.readOnly && this\.tab === 1\) \{\s*HeaderActionButton\(\{ label: '提交记录'[\s\S]*?this\.showingHistory = true/);
  assert.match(bar, /else if \(!this\.readOnly && this\.tab === 2[\s\S]*?'仅看已选'/);
  const ui = Object.assign(new CourseSelectionPage(), { showingHistory: true, tab: 1, readOnly: false });
  assert.equal(ui.onBackPress(), true);
  assert.equal(ui.showingHistory, false);
  assert.equal(ui.tab, 1);
  assert.equal(ui.onBackPress(), false);
  ui.showingHistory = true;
  ui.clearTerm();
  assert.equal(ui.showingHistory, false);
});

test('预览仅消费所选学期数据，周次、保存操作、视图切换按顺序排列', () => {
  const page = read('feature/timetable/views/ShenzhenSelectionPanel.ets');
  assert.doesNotMatch(page, /@Entry|onPageShow|chooseTerm|nextTerm\(|getShenzhenTeachingTerms\(|刷新选课预览|arrow_clockwise|getRouter\(/);
  assert.doesNotMatch(page, /ShenzhenSimulation|simulationOnly|备选方案|EasDataProvider|\.getShenzhenSelection\(/);
  assert.doesNotMatch(page.slice(page.indexOf('aboutToAppear()'), page.indexOf('private switchView')), /Sync\.append|RdbHelper/);
  const actions = page.slice(page.indexOf('private actions()'), page.indexOf('private courses()'));
  assert.match(actions, /'第 '[\s\S]*?this\.chooseWeek\(\)[\s\S]*?'另存预览'[\s\S]*?this\.showInTimetable\(\)[\s\S]*?'同步已选'[\s\S]*?this\.sync\(\)[\s\S]*?CourseModeSegment\(\{ labels: \['课表', '课程'\]/);
  assert.doesNotMatch(actions, /chevron_down|\.backgroundColor\(|\.border\(/);
});

test('课表导入不再根据学期或校区挂载选课，威海导入实验保留在导入按钮左侧', () => {
  const importer = read('feature/timetable/views/ImportTimetablePanel.ets');
  assert.doesNotMatch(importer, /选课|ShenzhenSelection|ShenzhenSimulation|CourseSelectionPage/);
  assert.match(importer, /label: '导入实验'[\s\S]*?this\.openExperiments\(\)[\s\S]*?label: this\.importing/);
  assert.match(importer, /WeihaiPhysicsPanel\(\{[\s\S]*?onSynced: \(\) => this\.onSynced\(\)/);
});

test('the view toggle animates both directions and preserves the week and selection', () => {
  const page = new Page();
  const animations = [];
  page.getUIContext = () => ({ animateTo(options, run) { animations.push(options); run(); } });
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
  page.syncing = true;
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

test('唯有威海本科能进入实验子页，深圳用户即使在开学前也由独立选课页处理', () => {
  const file = read('feature/timetable/views/ImportTimetablePanel.ets');
  const methods = file.slice(file.indexOf('  private canImportExperiments()'), file.indexOf('  private setBusy('));
  const js = ts.transpileModule('class Importer {' + methods + '}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const page = new Function('EasCampus', js + ';return new Importer()')(EasCampus);
  Object.assign(page, { visible: true, importing: false, closeTimer: -1, showingExperiments: false,
    startTime: Date.now() + 14 * 86400000 });
  const weihai = { campus: EasCampus.WEIHAI, getStudentType: () => '1' };
  for (const user of [session(), { campus: EasCampus.SHENZHEN, demoMode: true }, { campus: EasCampus.BENBU },
    { ...weihai, getStudentType: () => '2' }, { ...weihai, demoMode: true }, undefined]) {
    page.session = user;
    page.openExperiments();
    assert.equal(page.showingExperiments, false);
  }
  page.session = weihai;
  page.openExperiments();
  assert.equal(page.showingExperiments, true);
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
  const parent = new CourseSelectionPage();
  const clicked = [];
  const first = parseShenzhenWebTerms(JSON.stringify([
    { xn: '2027-2028', xq: '3', xqmc: '春季学期', xnxq: '2027-2028-3' }
  ]))[0];
  const start = new Date(2028, 2, 6).getTime();
  const calls = ['getShenzhenTeachingTerms', 'getStartDate', 'getShenzhenScheduleStructure']
    .map(name => t.mock.method(Provider.prototype, name, async () => []));
  const rows = selected([{ ...row, pkjgmx: '1周,星期一第1节 A101' }]);
  Object.assign(parent, { selected: rows, start, readOnly: false, schedule: [Period.ofHour(10, 45, 11, 35)] });
  parent.updateList();
  const page = new Page();
  const busy = [];
  page.getUIContext = () => ({ getHostContext() {}, getPromptAction: () => ({ showToast() {} }) });
  page.onBusy = value => busy.push(value);
  page.timetableId = 'active';
  page.providedSession = account;
  page.providedPreview = parent.displayedPreview();
  page.selectedTerm = first;
  page.aboutToAppear();
  assert.ok(calls.every(call => call.mock.callCount() === 0));
  assert.equal(page.selectedTerm.selectionCode, '2027-2028-3');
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
  page.aboutToDisappear();
  await page.sync();
  assert.equal(clicked.length, 1);
  assert.equal(busy.at(-1), false);
});

test('late term responses and account changes cannot replace the latest preview', async t => {
  let account = session();
  t.mock.method(EasSessionStore, 'getInstance', () => ({ init: async () => {}, loadPreferred: async () => account }));
  const choices = parseShenzhenWebTerms(JSON.stringify([...termRows, { xn: '2026-2027', xq: '3' }]));
  choices[1].isCurrent = true;
  let finish;
  const slow = new Promise(resolve => { finish = resolve; });
  const parent = Object.assign(new CourseSelectionPage(), {
    session: account, alive: true, readOnly: false, terms: choices,
    getUIContext: () => ({ getHostContext() { return {}; } }),
    provider: { getShenzhenSelection: async (_, term) => term.termCode === '3' ? slow : selected([row]) }
  });
  t.mock.method(ShenzhenSelectionList.prototype, 'open', async () => {});
  t.mock.method(parent, 'loadDetails', async () => {});
  const pending = parent.loadTerm(2);
  await new Promise(resolve => setImmediate(resolve));
  await parent.loadTerm(1);
  finish([]);
  await pending;
  assert.equal(parent.loading, false);
  assert.equal(parent.termIndex, 1);
  const page = Object.assign(new Page(), { providedPreview: parent.displayedPreview(), providedSession: account,
    selectedTerm: parent.terms[1] });
  page.aboutToAppear();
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

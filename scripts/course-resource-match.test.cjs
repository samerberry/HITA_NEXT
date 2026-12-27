const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets/feature/resources');
function compile(name) {
  const js = ts.transpileModule(fs.readFileSync(path.join(root, name + '.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const run = new Function('require', 'exports', js);
  return (imports = {}) => {
    const out = {};
    run(key => {
      assert.ok(imports[key], 'unexpected dependency ' + key);
      return imports[key];
    }, out);
    return out;
  };
}

const catalog = compile('CourseCatalog')();
const match = compile('CourseResourceMatch')({ './CourseCatalog': catalog });
const loadStore = compile('CourseResourceStore');
const { CourseResourceMatch: Match, CourseResourceTarget } = match;
const notes = '薪火笔记社';
const hoa = (code, name) => ({ source: 'HOA', name, code, detail: '', aliases: [],
  url: 'https://hoa.moe/docs/2026/26L07/fresh-autumn/' + code });
const fire = (code, name, aliases = []) => ({ source: notes, name, code, aliases, detail: '3 份资料',
  url: 'https://fireworks.jwyihao.top/courses/' + code });
function hitcs(name) {
  const tree = [{ type: 'tree', path: '公共课程/' + name }];
  return { ...catalog.CourseCatalog.parse('HITCS', JSON.stringify({ tree }))[0] };
}
function search(items, course, query = '', source = '', linked = []) {
  return Match.search(items, Object.assign(new CourseResourceTarget(), course), query, source, linked);
}

test('course code outranks the normalized course name, title and related volumes', () => {
  const byCode = hoa('MATH1002', '微积分基础');
  const byName = hitcs('高等数学 Ⅱ');
  const volume = fire('MA101', '高等数学（一）');
  const target = { name: '《高等数学》（二）', code: ' math-1002 ' };
  assert.deepEqual(search([volume, byName, byCode], target), [byCode, byName, volume]);
  assert.deepEqual(search([byName], { name: '课程别名', title: target.name }), [byName]);
  assert.deepEqual(search([byName, byCode], {}), []);
});

test('PE100X covers sports sections but an exact section wins and unrelated codes do not match', () => {
  const generic = hoa('PE100X', '体育');
  const exact = hoa('PE1002', '体育（二）');
  assert.deepEqual(search([generic, exact], { name: '羽毛球', code: 'pe-1002' }), [exact, generic]);
  assert.deepEqual(search([generic], { code: 'PE100A' }), [generic]);
  for (const code of ['PE100', 'PE10023', 'PE2002']) assert.deepEqual(search([generic], { code }), []);
});

test('automatic matches use aliases and related names, while a manual query only searches its own terms', () => {
  const target = { name: '计算机组成原理', code: 'CS2001' };
  const alias = fire('CS203', '计算机组织与设计', ['计组', '计算机组成原理']);
  const related = hitcs('计算机组成原理实验');
  const unrelated = hoa('CS2001', '计算机系统基础');
  const items = [related, hitcs('原理'), alias, unrelated];
  assert.deepEqual(search(items, target), [unrelated, alias, related]);
  assert.deepEqual(search(items, target, '计组'), [alias]);
  assert.deepEqual(search(items, target, 'cs-203'), [alias]);
  assert.deepEqual(new Set(search(items, target, 'S20')), new Set([alias, unrelated]));
  assert.deepEqual(search(items, target, '天文学'), []);
  assert.deepEqual(search(items, target, '  '), [unrelated, alias, related]);
});

const hoaEntry = hoa('CS1001', '离散数学');
const notesEntry = fire('CS1001', '离散数学');

test('same-name materials collapse by repository after ranking, without losing exact code matches', () => {
  const courses = ['MATH001', 'MATH002', 'MATH003', 'MATH004', 'MATH005'].map((code, index) => ({
    code, name: index === 2 ? '离散数学A' : '离散数学', hasMaterial: true,
    repoId: ['shared', 'shared', 'shared', 'different', undefined][index]
  }));
  const rows = catalog.CourseCatalog.parse(notes, JSON.stringify({ courses }));
  const course = { name: '离散数学', code: 'MATH002' };
  const ordered = search(rows, course);
  const compact = Match.distinct(ordered, []);
  assert.equal(ordered.length, 5);
  assert.equal(compact.length, 4);
  assert.equal(compact[0].code, 'MATH002');
  assert.deepEqual(Match.distinct(ordered, [rows[1]]), compact.slice(1));
  assert.deepEqual(search(rows, course, 'math001'), [rows[0]]);
  assert.equal(catalog.CourseCatalog.valid({ ...rows[0], repoId: 'bad key' }), false);
});

test('source selection and local campus ranking keep separate sites but exclude duplicate or linked URLs', () => {
  const folder = hitcs(hoaEntry.name);
  const items = [notesEntry, folder, hoaEntry, { ...hoaEntry }];
  const target = { name: hoaEntry.name };
  assert.deepEqual(new Set(Match.SOURCES), new Set(['HOA', 'HITCS', notes]));
  assert.equal(search(items, { ...target, campus: 'SHENZHEN' })[0], hoaEntry);
  assert.equal(search(items, { ...target, campus: 'BENBU' }).at(-1), hoaEntry);
  for (const item of [hoaEntry, notesEntry, folder]) assert.deepEqual(search(items, target, '', item.source), [item]);
  assert.deepEqual(search(items, target, '数学', '', [{ ...hoaEntry, name: '旧名称' }, notesEntry]), [folder]);
  assert.deepEqual(search(items, target, '', 'HOA', [hoaEntry]), []);
});

const subject = (id, code = 'CS1001', timetableId = 'fall') => ({ timetableId, id, code, name: '离散数学' });

// Preferences writes are visible in memory before flush. Reopening reads only the committed state.
function fixture(subjects = [subject('s')]) {
  const tables = new Map([['fall', { code: 'SHENZHEN:fall' }], ['spring', { code: 'BENBU:spring' }]]);
  const db = {
    init: async () => {},
    getTimetableById: async id => tables.get(id),
    getSubjectsOfTimetable: async id => subjects.filter(s => s.timetableId === id)
  };
  let live = new Map(), committed = new Map(), failure = '';
  const check = op => {
    if (failure !== op) return;
    failure = '';
    throw Error('storage unavailable');
  };
  const prefs = {
    async get(key, fallback) { check('get'); return live.get(key) ?? fallback; },
    async put(key, value) { check('put'); live.set(key, value); },
    async delete(key) { check('delete'); live.delete(key); },
    async flush() { check('flush'); committed = new Map(live); }
  };
  const { CourseResourceStore: Store } = loadStore({
    './CourseCatalog': catalog, './CourseResourceMatch': match,
    '../../common/db/RdbHelper': { RdbHelper: { getInstance: () => db } },
    '@kit.ArkData': { preferences: { getPreferences: async () => prefs } }
  });
  const ctx = {};
  return {
    subjects, tables, prefs,
    target: (id = 's', table = 'fall', title = '离散数学') => Store.target(ctx, table, id, title),
    read: target => Store.read(ctx, target),
    link: (target, item) => Store.update(ctx, target, item, true),
    unlink: (target, item) => Store.update(ctx, target, item, false),
    fail: op => { failure = op; },
    reopen: () => { live = new Map(committed); }
  };
}

test('links survive reopening, refresh metadata by URL, and unlink independently across sources', async () => {
  const h = fixture();
  const target = await h.target();
  assert.deepEqual(await h.link(target, hoaEntry), [hoaEntry]);
  assert.deepEqual(await h.link(target, notesEntry), [notesEntry, hoaEntry]);
  h.reopen();
  const linked = await h.read(target);
  assert.deepEqual(linked, [notesEntry, hoaEntry]);
  const updated = { ...notesEntry, detail: '9 份资料' };
  const added = hitcs(target.name);
  assert.deepEqual(search([updated, hoaEntry, added], target, '', '', linked), [added]);
  assert.deepEqual(await h.link(target, updated), [updated, hoaEntry]);
  h.reopen();
  assert.deepEqual(await h.read(target), [updated, hoaEntry]);
  assert.deepEqual(await h.unlink(target, hoaEntry), [updated]);
  assert.deepEqual(await h.unlink(target, notesEntry), []);
  h.reopen();
  assert.deepEqual(await h.read(target), []);
  assert.deepEqual(search([updated, hoaEntry], target, '', '', await h.read(target)), [hoaEntry, updated]);
});

test('identical subjects on different timetables and same-name subjects on one timetable stay separate', async () => {
  const h = fixture([subject('s'), subject('other', 'CS1002'), subject('s', 'CS1001', 'spring')]);
  const fall = await h.target();
  const spring = await h.target('s', 'spring');
  const other = await h.target('other');
  assert.deepEqual([fall.campus, spring.campus], ['SHENZHEN', 'BENBU']);
  await h.link(fall, hoaEntry);
  await h.link(spring, notesEntry);
  assert.deepEqual(await h.read(fall), [hoaEntry]);
  assert.deepEqual(await h.read(spring), [notesEntry]);
  assert.deepEqual(await h.read(other), []);
  const ambiguous = await h.target('');
  assert.equal(ambiguous.key, '');
  assert.deepEqual(await h.read(ambiguous), []);
  await assert.rejects(h.link(ambiguous, hoaEntry));
});

test('duplicate or empty course codes use subject identity, keeping parallel classes independent', async () => {
  for (const codes of [['CS1001', ' cs1001 '], ['', '']]) {
    const h = fixture([subject('s', codes[0]), subject('other', codes[1])]);
    const first = await h.target();
    const second = await h.target('other');
    await h.link(first, hoaEntry);
    await h.link(second, notesEntry);
    assert.deepEqual(await h.read(first), [hoaEntry]);
    assert.deepEqual(await h.read(second), [notesEntry]);
  }
});

test('a reimport with a new subject ID retains a unique course-code link but invalidates the old editor', async () => {
  const h = fixture([subject('s', ' cs1001 ')]);
  const before = await h.target('');
  assert.equal(before.subjectId, 's');
  await h.link(before, hoaEntry);
  h.subjects[0] = { ...subject('new'), name: '离散数学 A' };
  const after = await h.target('new');
  assert.equal(after.name, '离散数学 A');
  assert.deepEqual(await h.read(after), [hoaEntry]);
  await assert.rejects(h.unlink(before, hoaEntry), /课程已变化/);
  h.subjects[0].code = 'CS1002';
  await assert.rejects(h.link(after, notesEntry), /课程已变化/);
  assert.deepEqual(await h.read(await h.target('new')), []);
  h.subjects[0].code = 'CS1001';
  assert.deepEqual(await h.read(await h.target('new')), [hoaEntry]);
  h.tables.delete('fall');
  await assert.rejects(h.target('new'), /重新打开/);
});

test('invalid links are filtered on read and cannot replace a valid association', async () => {
  const h = fixture();
  const target = await h.target();
  const invalid = { ...hoaEntry, url: 'https://example.invalid/course' };
  await h.prefs.put(target.key, JSON.stringify([null, invalid, hoaEntry]));
  assert.deepEqual(await h.read(target), [hoaEntry]);
  await assert.rejects(h.link(target, invalid));
  assert.deepEqual(await h.read(target), [hoaEntry]);
});

test('failed reads, writes, deletions and flushes preserve the previous in-memory and persisted links', async () => {
  const h = fixture();
  const target = await h.target();
  h.fail('flush');
  await assert.rejects(h.link(target, hoaEntry));
  assert.deepEqual(await h.read(target), []);
  await h.link(target, hoaEntry);
  for (const [op, action, item] of [['get', h.link, notesEntry], ['put', h.link, notesEntry], ['flush', h.link, notesEntry],
    ['delete', h.unlink, hoaEntry], ['flush', h.unlink, hoaEntry]]) {
    h.fail(op);
    await assert.rejects(action(target, item));
    assert.deepEqual(await h.read(target), [hoaEntry], op);
    h.reopen();
    assert.deepEqual(await h.read(target), [hoaEntry], op);
  }
});

function pageWithCatalog(service, store = {}) {
  const pathToPage = path.resolve(root, '../../pages/CourseResourcesPage.ets');
  const raw = fs.readFileSync(pathToPage, 'utf8');
  const source = raw.slice(0, raw.indexOf('\n  @Builder')).replace(/^@(Entry|Component)\r?\n/gm, '')
    .replace(/@(State|StorageProp)(\([^)]*\))?\s+/g, '')
    .replace('struct CourseResourcesPage', 'export class CourseResourcesPage') + '\n}';
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const exports = {};
  new Function('require', 'exports', 'Scroller', js)(name => {
    if (name.endsWith('/CourseResourceMatch')) return match;
    if (name.endsWith('/CourseCatalog')) return catalog;
    if (name.endsWith('/CourseCatalogService')) return { CourseCatalogService: service };
    if (name.endsWith('/CourseResourceStore')) return { CourseResourceStore: store };
    return {};
  }, exports, class {});
  const page = new exports.CourseResourcesPage();
  return page;
}

test('standalone catalog browses every source without reading a course or its saved links', async () => {
  const alias = fire('CS203', '计算机组织与设计', ['计组']);
  const folder = hitcs('计算机网络');
  const groups = new Map([['HOA', [hoaEntry]], ['HITCS', [folder]], [notes, [notesEntry, alias]]]);
  const requests = [];
  const page = pageWithCatalog({
    load: async (...args) => {
      requests.push(args);
      return { items: groups.get(args[0]), savedAt: 1 };
    }
  });
  page.getUIContext = () => ({
    getRouter: () => ({ getParams: () => ({ mode: 'search' }) }),
    getHostContext: () => ({ cacheDir: 'cache' })
  });
  await page.start(false);
  assert.equal(page.error, '');
  assert.equal(page.pending, 0);
  assert.deepEqual(requests, Match.SOURCES.map(source => [source, 'cache', false]));
  assert.equal(page.course.key, '');
  assert.equal(page.course.name, '');
  assert.deepEqual(page.linked, []);
  assert.deepEqual(page.results, [hoaEntry, folder, notesEntry, alias]);
  page.tab = Match.SOURCES.indexOf(notes) + 1;
  page.search();
  assert.deepEqual(page.results, [notesEntry, alias]);
  for (const query of ['计组', 'cs-203', '组织与设计']) {
    page.query = query;
    page.search();
    assert.deepEqual(page.results, [alias]);
  }
  page.tab = Match.SOURCES.indexOf('HOA') + 1;
  page.search();
  assert.deepEqual(page.results, []);
  page.query = '  ';
  page.search();
  assert.deepEqual(page.results, [hoaEntry]);
  assert.equal(requests.length, Match.SOURCES.length);
  await page.start(true);
  assert.deepEqual(page.results, [hoaEntry]);
  assert.deepEqual(requests.slice(Match.SOURCES.length), Match.SOURCES.map(source => [source, 'cache', true]));
});

test('course route keeps recommendations and associations separate from the standalone catalog', async () => {
  const params = { timetableId: 'fall', subjectId: 's', name: '离散数学' };
  const course = Object.assign(new CourseResourceTarget(), params, { key: 'link' });
  const store = {
    target: async (_, ...args) => {
      assert.deepEqual(args, ['fall', 's', '离散数学']);
      return course;
    },
    read: async (_, target) => target === course ? [notesEntry] : []
  };
  const other = hitcs('计算机网络');
  const page = pageWithCatalog({ load: async source => ({
    items: [hoaEntry, notesEntry, other].filter(item => item.source === source), savedAt: 1
  }) }, store);
  page.getUIContext = () => ({
    getRouter: () => ({ getParams: () => params }),
    getHostContext: () => ({ cacheDir: 'cache' })
  });
  await page.start(false);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(page.course.key, 'link');
  assert.deepEqual(page.linked, [notesEntry]);
  assert.deepEqual(page.results, [hoaEntry]);
  page.query = '网络';
  page.search();
  assert.deepEqual(page.results, [other]);
  page.query = '';
  page.search();
  assert.deepEqual(page.results, [hoaEntry]);
});

test('partial catalog updates respect current search and source, and late requests cannot change a closed page', async () => {
  let release;
  const response = new Promise(resolve => { release = resolve; });
  const page = pageWithCatalog({ load: async source => source === notes ? response : { items: [hoaEntry], savedAt: 0 } });
  page.course.name = hoaEntry.name;
  page.pending = 2;
  const slow = page.loadSource(notes, 'cache', false, page.version);
  await page.loadSource('HOA', 'cache', false, page.version);
  assert.deepEqual(page.results, [hoaEntry]);
  assert.match(page.warning, /HOA/);
  assert.equal(page.pending, 1);
  page.query = '物理';
  page.search();
  assert.deepEqual(page.results, []);
  page.query = 'cs1001';
  page.tab = Match.SOURCES.indexOf(notes) + 1;
  release({ items: [notesEntry], savedAt: 10 });
  await slow;
  assert.deepEqual(page.results, [notesEntry]);
  assert.equal(page.pending, 0);
  page.pending = 1;
  page.warning = '';
  const onLeave = page.loadSource('HOA', 'cache', true, page.version);
  page.aboutToDisappear();
  await onLeave;
  assert.equal(page.warning, '');
});

test('standalone search follows the library and only classes offer linked resources beside homework', () => {
  const read = file => fs.readFileSync(path.resolve(root, '../../', file), 'utf8');
  const home = read('pages/Home.ets');
  const campus = home.slice(home.indexOf("this.moreSectionTitle('校园生活')"), home.indexOf("this.moreSectionTitle('设置')"));
  assert.match(campus, /title: '图书馆'[\s\S]*title: '课程资料'[\s\S]*url: 'pages\/CourseResourcesPage', params: \{ mode: 'search' \}/);
  const detail = read('feature/timetable/views/CourseDetailContent.ets');
  assert.match(detail, /DetailActionBar\(\{[\s\S]*?onResources: \(\) => this\.onResources\(\)/);
  assert.doesNotMatch(detail, /label: '课程资料'/);
  const actions = read('common/components/DetailActionBar.ets');
  assert.match(actions, /this\.taskEvent\.type === EasEventType\.CLASS && !!this\.taskEvent\.timetableId\) \{\s*HeaderActionButton\(\{ label: '课程资料', disabled: this\.busy,[\s\S]*?onTap: \(\) => this\.onResources\(\) \}\)\s*\}\s*LearningTaskLink\(/);
  assert.match(read('common/components/HeaderActionButton.ets'), /\.height\(HitaDesign\.compactControlHeight\)/);
});

test('course details in both hosts navigate with only course identifiers, and untrusted sites never open', () => {
  const routes = JSON.parse(fs.readFileSync(path.resolve(root, '../../../resources/base/profile/main_pages.json'), 'utf8'));
  assert.ok(routes.src.includes('pages/CourseResourcesPage'));
  for (const host of ['Home', 'TimetableDetailPage']) {
    const text = fs.readFileSync(path.resolve(root, '../../pages', host + '.ets'), 'utf8');
    assert.match(text, /onResources\s*:/);
    assert.match(text, /url:\s*'pages\/CourseResourcesPage',\s*params:\s*\{\s*timetableId: event\.timetableId, subjectId: event\.subjectId, name: event\.name\s*\}/);
  }
  const page = pageWithCatalog({});
  const routesOpened = [];
  page.getUIContext = () => ({ getRouter: () => ({ pushUrl: async route => routesOpened.push(route) }) });
  page.open({ ...hoaEntry, url: 'https://example.invalid/' });
  page.open(hoaEntry);
  assert.deepEqual(routesOpened, [{ url: 'pages/WebBrowserPage', params: { title: hoaEntry.name, url: hoaEntry.url } }]);
});

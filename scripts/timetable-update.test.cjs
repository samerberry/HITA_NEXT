const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const WEEK = 7 * 24 * 60 * 60 * 1000;

function setup() {
  const cache = new Map();
  const prefs = new Map();
  const state = { termCalls: 0, courseCalls: 0, saves: [], merges: [], events: [], subjects: [], courses: [], terms: [],
    base: [] };
  const preferences = {
    getPreferences: async () => ({
      get: async (key, fallback) => prefs.has(key) ? prefs.get(key) : fallback,
      put: async (key, value) => { prefs.set(key, value); },
      delete: async key => { prefs.delete(key); }, flush: async () => {}
    })
  };
  const appState = new Map();
  global.AppStorage = { get: key => appState.get(key), setOrCreate: (key, value) => appState.set(key, value) };
  const fakes = {
    'common/db/RdbHelper.ets': () => ({ RdbHelper: { getInstance: () => state.rdb } }),
    'feature/eas/EasDataProvider.ets': () => ({
      EasDataProvider: class {
        constructor() { this.importWarnings = []; }
        async getAllTerms() { state.termCalls++; return state.terms; }
        async getTimetableOfTerm() {
          state.courseCalls++;
          this.importWarnings = (state.warnings || []).slice();
          return state.courses.map(course => Object.assign(new EasCourseItem(), course));
        }
        async getLegacyCourseAttributes() { return { rows: [], diag: '' }; }
        async getStartDate() { return state.startDate; }
        async getShenzhenScheduleStructure() { return []; }
      }
    })
  };
  let EasCourseItem;
  function load(file) {
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file).exports;
    const mod = { exports: {} };
    cache.set(file, mod);
    const relative = path.relative(root, file).replace(/\\/g, '/');
    if (fakes[relative]) {
      mod.exports = fakes[relative]();
      return mod.exports;
    }
    const localRequire = name => {
      if (name === '@kit.ArkData') return { preferences };
      if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
      if (name.startsWith('@kit.')) return {};
      assert.ok(name.startsWith('.'), name);
      return load(path.resolve(path.dirname(file), name + '.ets'));
    };
    const output = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    new Function('require', 'module', 'exports', output)(localRequire, mod, mod.exports);
    return mod.exports;
  }
  ({ EasCourseItem } = load('feature/eas/model/EasModels.ets'));
  const { EasTermItem } = load('feature/eas/model/EasModels.ets');
  const models = load('common/model/timetable/TimetableModels.ets');
  const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { EasTimetableImporter } = load('feature/eas/EasTimetableImporter.ets');
  const { TimetableUpdateDiff, TimetableChangeKind } = load('feature/timetable/data/TimetableUpdateDiff.ets');
  const { TimetableUpdateStore } = load('feature/timetable/data/TimetableUpdateStore.ets');

  const timetable = new models.EasTimetable();
  timetable.code = 'SHENZHEN:2026-20271';
  timetable.name = '2026秋季';
  timetable.startTime = models.EasTimetable.mondayMsOf(new Date(2026, 8, 7).getTime());
  timetable.endTime = timetable.startTime + 20 * WEEK - 1;
  timetable.scheduleStructure = models.EasTimetable.getDefaultTimeStructure();
  state.startDate = timetable.startTime;
  state.rdb = {
    init: async () => {},
    getTimetableByEasCode: async code => {
      if (code !== timetable.code) return undefined;
      const copy = Object.assign(new models.EasTimetable(), timetable);
      copy.scheduleStructure = timetable.scheduleStructure;
      return copy;
    },
    getTimetableById: async id => id === timetable.id ? Object.assign(new models.EasTimetable(), timetable) : undefined,
    getSubjectsOfTimetable: async () => state.subjects.slice(),
    getEventsOfTimetable: async () => state.events.map(event => Object.assign(new models.EasEventItem(), event)),
    getImportBase: async () => state.base.slice(),
    saveImportBase: async (id, entries) => { state.base = entries.slice(); },
    saveImportedTimetable: async (t, subjects, events, replace, base = []) => {
      state.saves.push({ t, subjects, events, replace });
      state.events = state.events.filter(event => event.type !== models.EasEventType.CLASS).concat(events);
      state.subjects = subjects.slice();
      if (base.length > 0) state.base = base.slice();
    },
    applyTimetableMerge: async (id, newSubjects, inserts, updates, deletes, base) => {
      state.merges.push({ newSubjects, inserts, updates, deletes });
      const removed = new Set(deletes.map(event => event.id));
      const changed = new Map(updates.map(event => [event.id, event]));
      state.events = state.events.filter(event => !removed.has(event.id))
        .map(event => changed.has(event.id) ? changed.get(event.id) : event).concat(inserts);
      state.subjects = state.subjects.concat(newSubjects);
      state.base = base.slice();
    }
  };
  const term = new EasTermItem();
  term.yearCode = '2026-2027'; term.yearName = '2026'; term.termCode = '1'; term.termName = '秋季'; term.isCurrent = true;
  state.terms = [term];
  const course = (name, day, begin, weeks, classroom = 'A101', teacher = '张老师') => ({
    name, dayOfWeek: day, beginSection: begin, sectionCount: 2, weekNumbers: weeks, classroom, teacher
  });
  async function login(expired = false) {
    const store = EasSessionStore.getInstance();
    await store.init({});
    const s = new EasSession();
    s.campus = EasCampus.SHENZHEN;
    s.webCookies.set('SESSION', 'synthetic');
    await store.save(s);
    if (expired) await store.markExpired(await store.load(EasCampus.SHENZHEN));
  }
  const weekOf = event => Math.floor((models.EasTimetable.mondayMsOf(event.from) - timetable.startTime) / WEEK) + 1;
  const find = (name, week) => state.events.filter(event => event.name === name && weekOf(event) === week);
  return { state, prefs, timetable, course, login, models, EasTimetableImporter, TimetableUpdateDiff,
    TimetableChangeKind, TimetableUpdateStore, find };
}

const range = (from, to) => Array.from({ length: to - from + 1 }, (_, i) => from + i);

function updateHome(mode) {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const method = home.slice(home.indexOf('  private async checkTimetableUpdate('),
    home.indexOf('  private promptTimetableUpdate('));
  const code = ts.transpileModule('class Home {\n' + method + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const calls = [];
  const importer = {
    isEasTimetable: () => true,
    checkForUpdate: async (_ctx, t, interval, manual) => {
      calls.push([t.id, interval, manual]);
      return { timetable: t, canAutoApply: () => true };
    },
    applyUpdate: async () => calls.push('apply')
  };
  const instance = new Function('EasTimetableImporter', 'TimetableUpdateStore', 'TimetableUpdateMode',
    'TIMETABLE_UPDATE_INTERVAL_MS', code + '; return new Home();')(importer,
    { getInstance: () => ({ loadMode: async () => mode }) }, { MANUAL: 'manual', AUTO: 'auto' }, 3600000);
  Object.assign(instance, {
    currentTimetable: { id: 'a', endTime: Date.now() + WEEK }, pageVisible: true,
    canOpenSheet: () => true, getUIContext: () => ({ getHostContext: () => ({}) }),
    refreshSummaries: async () => calls.push('refresh'), updateToast: () => {},
    promptTimetableUpdate: () => calls.push('preview')
  });
  return { instance, calls, importer };
}

test('首页遵守课表更新偏好，点击“检查更新”在自动模式下仍只预览', async () => {
  for (const [mode, expected] of [['manual', []], ['confirm', [['a', 3600000, false], 'preview']],
    ['auto', [['a', 3600000, false], 'apply', 'refresh']]]) {
    const { instance, calls } = updateHome(mode);
    await instance.checkTimetableUpdate();
    assert.deepEqual(calls, expected);
    calls.length = 0;
    await instance.checkTimetableUpdate(true, true);
    assert.deepEqual(calls, [['a', 0, true], 'preview']);
    assert.equal(instance.timetableUpdateChecking, false);
  }
});

test('检查更新按钮保持最小触控区，连续点击仅发起一次检查', async () => {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const settings = home.slice(home.indexOf('  timetableUpdateSettings() {'), home.indexOf('  updateOption(mode:'));
  assert.match(settings, /HitaButton\(\{ label: this\.timetableUpdateChecking \? '检查中' : '检查更新'/);
  assert.match(home, /UPDATE_CHECK_HEIGHT: number = HitaDesign\.compactControlHeight - HitaDesign\.space2xs/);
  assert.match(settings, /buttonHeight: UPDATE_CHECK_HEIGHT[\s\S]+?\.responseRegion\([\s\S]+?height: HitaDesign\.minTouchTarget/);
  assert.match(settings, /disabled: this\.timetableUpdateChecking \|\| this\.updateModeSaving \|\| this\.importing/);
  const { instance, calls } = updateHome('manual');
  await Promise.all([instance.checkTimetableUpdate(true, true), instance.checkTimetableUpdate(true, true)]);
  assert.deepEqual(calls, [['a', 0, true], 'preview']);
  assert.equal(instance.timetableUpdateChecking, false);
});

test('自动检查期间切换课表、遇到冲突或打开其他弹层均不会静默写入', async () => {
  for (const reason of ['switch', 'conflict', 'sheet']) {
    const { instance, calls, importer } = updateHome('auto');
    importer.checkForUpdate = async (_ctx, timetable) => {
      if (reason === 'switch') instance.currentTimetable = { id: 'b' };
      if (reason === 'sheet') instance.canOpenSheet = () => false;
      return { timetable, canAutoApply: () => reason !== 'conflict' };
    };
    await instance.checkTimetableUpdate();
    assert.deepEqual(calls, reason === 'switch' ? [] : ['preview']);
    assert.equal(instance.timetableUpdateChecking, false);
  }
});

test('课表自动更新收起时不在右侧重复显示模式', () => {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const row = home.slice(home.indexOf('  timetableUpdateSettings() {'), home.indexOf('        if (this.updateSettingsExpanded)'));
  assert.match(row, /title: '课表自动更新'/);
  assert.doesNotMatch(row, /先确认|\bvalue:/);
});

test('a school change is applied only to untouched classes; skipped, edited and added classes stay as they are', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('高等数学', 2, 3, range(1, 16)), h.course('大学物理', 4, 1, range(1, 16), 'A201')];
  assert.equal((await h.EasTimetableImporter.importCurrent({})).success, true);
  assert.equal(h.state.events.length, 32);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined);

  // Local changes made in the app: skip a class, edit a class, add a class.
  const skipped = h.find('高等数学', 1)[0];
  h.state.events = h.state.events.filter(event => event.id !== skipped.id);
  h.find('大学物理', 2)[0].place = '我的教室';
  const own = Object.assign(new h.models.EasEventItem(), {
    name: '自习', timetableId: h.timetable.id, from: h.timetable.startTime + 5 * 86400000 + 9 * 3600000,
    to: h.timetable.startTime + 5 * 86400000 + 11 * 3600000, fromNumber: 3, lastNumber: 4
  });
  h.state.events.push(own);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined,
    'local changes alone are never reported as school updates');

  // The school moves 高等数学 to another room, changes 大学物理's teacher and cancels its last week.
  h.state.courses = [h.course('高等数学', 2, 3, range(1, 16), 'B202'),
    h.course('大学物理', 4, 1, range(1, 15), 'A201', '李老师')];
  const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  assert.ok(update);
  const lines = update.changes.map(change => h.TimetableUpdateDiff.describe(change));
  assert.deepEqual(lines, [
    '变更 大学物理 周四 1-2节 第1、3-15周 · 教师 张老师 → 李老师',
    '变更 高等数学 周二 3-4节 第2-16周 · 地点 A101 → B202',
    '取消 大学物理 周四 1-2节 第16周'
  ]);
  await h.EasTimetableImporter.applyUpdate({}, update);
  assert.equal(h.state.saves.length, 1, 'updates never replace the whole timetable');
  assert.equal(h.find('高等数学', 1).length, 0, 'a skipped class does not come back');
  assert.equal(h.find('高等数学', 5)[0].place, 'B202');
  assert.equal(h.find('大学物理', 2)[0].place, '我的教室', 'an edited class keeps the user version');
  assert.equal(h.find('大学物理', 2)[0].teacher, '张老师');
  assert.equal(h.find('大学物理', 3)[0].teacher, '李老师');
  assert.equal(h.find('大学物理', 16).length, 0);
  assert.ok(h.state.events.some(event => event.id === own.id), 'a class added in the app is kept');
  assert.equal(h.state.events.length, 31);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined);

  // The edited class stays the user's version in later updates too.
  h.state.courses[1].classroom = 'C301';
  const later = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  await h.EasTimetableImporter.dismissUpdate({}, later);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined, 'declined versions stay quiet');
  assert.equal(h.find('大学物理', 3)[0].place, 'A201', 'declining writes nothing');
});

test('school additions insert new classes with their new subject, but not a class the user already added', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('线性代数', 1, 1, range(1, 4))];
  await h.EasTimetableImporter.importCurrent({});
  const mine = Object.assign(new h.models.EasEventItem(), h.find('线性代数', 1)[0], { id: 'mine', name: '离散数学' });
  h.state.events.push(mine);
  h.state.courses.push(h.course('离散数学', 1, 1, [1, 2]));
  const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  assert.deepEqual(update.changes.map(change => h.TimetableUpdateDiff.describe(change)),
    ['新增 离散数学 周一 1-2节 第2周 · A101']);
  assert.deepEqual(update.newSubjects.map(subject => subject.name), ['离散数学']);
  await h.EasTimetableImporter.applyUpdate({}, update);
  assert.equal(h.find('离散数学', 1).length, 1, 'the user copy is not duplicated');
  assert.equal(h.find('离散数学', 2).length, 1);
  assert.deepEqual(h.state.subjects.map(subject => subject.name).sort(), ['离散数学', '线性代数']);
});

test('a check with missing laboratory classes proposes nothing until the school data is complete', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('高等数学', 2, 3, range(1, 4)), h.course('电路实验', 5, 1, [2, 3])];
  await h.EasTimetableImporter.importCurrent({});
  h.state.courses = h.state.courses.slice(0, 1);
  h.state.warnings = ['未取得电子实验会话，相关实验课可能缺失，请重新登录教务后导入'];
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined);
  assert.equal(h.find('电路实验', 2).length, 1, 'experiments the school did not return are kept');
  h.state.warnings = [];
  const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  assert.deepEqual(update.changes.map(change => change.kind), [h.TimetableChangeKind.REMOVED],
    'a complete result still reports a real cancellation');
});

test('re-importing a term keeps added and skipped classes and asks before replacing edited ones', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('高等数学', 2, 3, range(1, 4)), h.course('大学物理', 4, 1, range(1, 4), 'A201')];
  await h.EasTimetableImporter.importCurrent({});
  const skipped = h.find('高等数学', 1)[0];
  h.state.events = h.state.events.filter(event => event.id !== skipped.id);
  h.find('大学物理', 2)[0].place = '我的教室';
  h.state.events.push(Object.assign(new h.models.EasEventItem(), h.find('高等数学', 2)[0], { id: 'own', name: '自习' }));
  h.state.courses[0].classroom = 'B202';
  const asked = [];
  const keep = {
    updateEdited: async groups => {
      asked.push(groups.map(g => [g.name, g.weeks, g.field, g.localText, g.remoteText]));
      return [];
    },
    replaceAll: async () => assert.fail('a recorded base never needs a full rebuild')
  };
  const kept = await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, keep);
  assert.equal(kept.success, true, kept.message);
  assert.equal(h.state.saves.length, 1, 're-import never replaces the whole timetable');
  assert.deepEqual(asked, [[['大学物理', [2], '地点', '我的教室', 'A201']]]);
  assert.equal(h.find('高等数学', 1).length, 0, 'a skipped class stays skipped');
  assert.equal(h.find('高等数学', 3)[0].place, 'B202', 'untouched classes follow the school');
  assert.equal(h.find('大学物理', 2)[0].place, '我的教室', 'the edit is kept when the user says so');
  assert.ok(h.state.events.some(event => event.id === 'own'), 'added classes stay');
  const update = { updateEdited: async groups => groups.map(g => g.id), replaceAll: async () => false };
  await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, update);
  assert.equal(h.find('大学物理', 2)[0].place, 'A201', 'the edit follows the school once accepted');
  assert.ok(h.state.events.some(event => event.id === 'own'));
});

test('教务只改了本地改过的课程也需要核对；可只收下新教室并保留自定义教师', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('数学', 1, 1, [1, 2, 3])];
  await h.EasTimetableImporter.importCurrent({});
  h.find('数学', 1)[0].teacher = '本地教师';
  h.find('数学', 2)[0].teacher = '本地教师';
  h.state.courses = [h.course('数学', 1, 1, [1, 2], '新教室', '新教师'), h.course('数学', 1, 1, [3])];
  const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  assert.deepEqual(update.changes, []);
  assert.deepEqual(update.conflicts.map(item => item.field).sort(), ['地点', '教师'].sort());
  assert.equal(update.canAutoApply(), false);
  const ids = [update.conflicts.find(item => item.field === '地点').id];
  await h.EasTimetableImporter.applyUpdate({}, update, ids);
  assert.equal(h.state.merges.length, 1);
  assert.equal(h.state.merges[0].updates.length, 2);
  assert.equal(h.find('数学', 1)[0].teacher, '本地教师');
  assert.equal(h.find('数学', 2)[0].place, '新教室');
  assert.equal(h.find('数学', 3)[0].place, 'A101');
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable, 0, true), undefined);
});

test('自动更新只处理无冲突新增和普通字段调整，调课、删课及考试冲突必须核对', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('数学', 1, 1, [1, 2])];
  await h.EasTimetableImporter.importCurrent({});
  const check = async courses => {
    h.state.courses = courses;
    const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
    assert.ok(update);
    assert.equal(update.canAutoApply(), false, '匿名课表只预览');
    update.plan.owner = 'synthetic-owner';
    return update;
  };
  const room = await check([h.course('数学', 1, 1, [1, 2], 'B302')]);
  assert.equal(room.canAutoApply(), true);
  await h.EasTimetableImporter.dismissUpdate({}, room);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined);
  assert.ok(await h.EasTimetableImporter.checkForUpdate({}, h.timetable, 0, true), '主动检查仍可看到暂不更新的版本');
  for (const [place, teacher] of [['', '张老师'], ['A101', '  ']]) {
    const blank = await check([h.course('数学', 1, 1, [1, 2], place, teacher)]);
    assert.equal(blank.canAutoApply(), false);
    assert.match(blank.reviewReason, /空白/);
  }
  const multiple = await check([h.course('数学', 1, 1, [1, 2]),
    { ...h.course('英语', 2, 3, [1]), code: 'EN1' }, { ...h.course('英语', 4, 3, [1]), code: 'EN2' }]);
  assert.equal(multiple.canAutoApply(), false);
  assert.match(multiple.reviewReason, /英语.*课号/);
  assert.equal((await check([h.course('数学', 1, 1, [1])])).canAutoApply(), false);
  assert.equal((await check([h.course('数学', 3, 1, [1, 2])])).canAutoApply(), false);
  const add = [h.course('数学', 1, 1, [1, 2]), h.course('英语', 2, 3, [1])];
  const next = await check(add);
  assert.equal(next.canAutoApply(), true);
  h.state.events.push(Object.assign(new h.models.EasEventItem(), next.merge.inserts[0],
    { type: h.models.EasEventType.EXAM, id: 'exam', name: '期末' }));
  const clash = await check(add);
  assert.equal(clash.canAutoApply(), false);
  assert.match(clash.reviewReason, /英语.*期末.*重叠/);
});

test('课表的更新偏好独立保留，手动检查区分无登录、未完整读取和无更新', async () => {
  const h = setup();
  let store = h.TimetableUpdateStore.getInstance();
  await store.init({});
  assert.equal(await store.loadMode('a'), 'confirm');
  await store.saveMode('a', 'auto');
  await store.saveMode('b', 'manual');
  h.TimetableUpdateStore.instance = undefined;
  store = h.TimetableUpdateStore.getInstance();
  await store.init({});
  assert.equal(await store.loadMode('b'), 'manual');
  assert.equal(await store.loadMode('a'), 'auto');
  assert.equal(await store.loadMode('c'), 'confirm');
  const check = () => h.EasTimetableImporter.checkForUpdate({}, h.timetable, 0, true);
  await assert.rejects(check(), /请登录/);
  await h.login();
  await assert.rejects(check(), /未完整读取/);
  h.state.courses = [h.course('数学', 1, 1, [1, 2])];
  h.state.warnings = ['缺少实验'];
  await assert.rejects(check(), /未完整读取/);
  assert.equal(h.state.base.length, 0);
});

test('a term without a recorded base is rebuilt only after the user agrees', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('英语', 3, 5, range(1, 4))];
  await h.EasTimetableImporter.importCurrent({});
  h.state.base = [];
  const answer = value => ({ updateEdited: async () => [], replaceAll: async () => value });
  const declined = await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, answer(false));
  assert.equal(declined.cancelled, true);
  assert.equal(h.state.saves.length, 1);
  const unattended = await h.EasTimetableImporter.importCurrent({});
  assert.equal(unattended.success, false, 'an import without a prompt never rebuilds silently');
  assert.equal(h.state.saves.length, 1);
  const agreed = await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, answer(true));
  assert.equal(agreed.success, true, agreed.message);
  assert.equal(h.state.saves.length, 2);
});

test('timetables imported before this version adopt the current school data silently, then follow later changes', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('英语', 3, 5, range(1, 8))];
  await h.EasTimetableImporter.importCurrent({});
  h.state.base = [];
  h.prefs.clear();
  await h.login();
  h.find('英语', 2)[0].teacher = '外教';
  h.state.events = h.state.events.filter(event => weekOfEvent(h, event) !== 3);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined);
  assert.equal(h.state.base.length, 8, 'the current school version becomes the base');
  assert.equal(h.state.merges.length, 0);
  h.state.courses[0].classroom = 'D404';
  const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  assert.deepEqual(update.changes.map(change => h.TimetableUpdateDiff.describe(change)),
    ['变更 英语 周三 5-6节 第1、4-8周 · 地点 A101 → D404']);
});

test('a missing base is recorded even when the school version was already marked as seen', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('英语', 3, 5, range(1, 4))];
  await h.EasTimetableImporter.importCurrent({});
  h.state.base = [];
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined);
  assert.equal(h.state.base.length, 4, 'otherwise the next real school change would be adopted silently');
  h.state.courses[0].classroom = 'D404';
  const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  assert.deepEqual(update.changes.map(change => h.TimetableUpdateDiff.describe(change)),
    ['变更 英语 周三 5-6节 第1-4周 · 地点 A101 → D404']);
});

function weekOfEvent(h, event) {
  return Math.floor((h.models.EasTimetable.mondayMsOf(event.from) - h.timetable.startTime) / WEEK) + 1;
}

test('a timetable imported by hand records its school version and base', async () => {
  const h = setup();
  await h.login();
  h.state.courses = [h.course('线性代数', 1, 1, range(1, 8))];
  const result = await h.EasTimetableImporter.importCurrent({});
  assert.equal(result.success, true, result.message);
  const seenKeys = [...h.prefs.keys()].filter(key => key.startsWith('timetable_remote_seen_'));
  assert.deepEqual(seenKeys, ['timetable_remote_seen_' + h.timetable.id]);
  assert.equal(h.state.base.length, 8);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable), undefined);
  assert.equal(h.state.saves.length, 1);
});

test('the check keeps the local start date and section structure', async () => {
  const h = setup();
  await h.login();
  h.state.base = [new h.models.EasImportBaseEntry('占位', 0, 1, '')];
  h.timetable.startTime += WEEK;
  h.timetable.scheduleStructure = h.timetable.scheduleStructure.slice(0, 6);
  h.state.courses = [h.course('程序设计', 3, 5, [1])];
  const update = await h.EasTimetableImporter.checkForUpdate({}, h.timetable);
  assert.equal(update.plan.timetable.startTime, h.timetable.startTime);
  assert.equal(update.plan.timetable.scheduleStructure.length, 6);
  const event = update.merge.inserts[0];
  assert.equal(h.models.EasTimetable.mondayMsOf(event.from), h.timetable.startTime);
  assert.equal(event.fromNumber, 5);
});

test('no request is made for timetables without a school source or a usable login, and empty results are ignored', async () => {
  const h = setup();
  const manual = Object.assign(new h.models.EasTimetable(), h.timetable);
  manual.code = '';
  await h.login();
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, manual), undefined);
  manual.code = 'ICS:import';
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, manual), undefined);
  assert.equal(h.state.termCalls, 0);

  const expired = setup();
  await expired.login(true);
  assert.equal(await expired.EasTimetableImporter.checkForUpdate({}, expired.timetable), undefined);
  assert.equal(expired.state.termCalls, 0);

  const empty = setup();
  await empty.login();
  empty.state.courses = [];
  assert.equal(await empty.EasTimetableImporter.checkForUpdate({}, empty.timetable), undefined);
  assert.equal(empty.state.courseCalls, 1);
});

test('the check interval survives a restart, while a missing login or a clock moved back never blocks checks', async () => {
  const HOUR = 3600000;
  const realNow = Date.now;
  let now = Date.UTC(2026, 9, 22, 12);
  Date.now = () => now;
  try {
    const anonymous = setup();
    await anonymous.EasTimetableImporter.checkForUpdate({}, anonymous.timetable, HOUR);
    assert.equal(anonymous.prefs.has('timetable_update_checked_' + anonymous.timetable.id), false,
      'without a login nothing is checked, so the next check is not delayed');

    const h = setup();
    await h.login();
    h.state.courses = [h.course('线性代数', 1, 1, range(1, 8))];
    const restart = () => { h.TimetableUpdateStore.instance = undefined; };
    await h.EasTimetableImporter.checkForUpdate({}, h.timetable, HOUR);
    assert.equal(h.state.termCalls, 1);
    assert.equal(h.prefs.get('timetable_update_checked_' + h.timetable.id), now);

    restart();
    now += HOUR - 1;
    assert.equal(await h.EasTimetableImporter.checkForUpdate({}, h.timetable, HOUR), undefined);
    assert.equal(h.state.termCalls, 1, 'a cold start within the hour sends no request');

    restart();
    now += 1;
    await h.EasTimetableImporter.checkForUpdate({}, h.timetable, HOUR);
    assert.equal(h.state.termCalls, 2);

    now -= 5 * HOUR;
    await h.EasTimetableImporter.checkForUpdate({}, h.timetable, HOUR);
    assert.equal(h.state.termCalls, 3, 'a check time in the future does not suppress checks');
  } finally {
    Date.now = realNow;
  }
});

// ---------------------------------------------------------------------------
// Pure merge
// ---------------------------------------------------------------------------

function event(models, name, from, hours = 2, extra = {}) {
  const e = new models.EasEventItem();
  e.type = models.EasEventType.CLASS;
  e.name = name; e.from = from; e.to = from + hours * 3600000;
  e.place = 'A101'; e.teacher = '张老师'; e.fromNumber = 1; e.lastNumber = 2;
  return Object.assign(e, extra);
}

test('merge pairs moved classes, merges weeks and ignores exams and ids', () => {
  const h = setup();
  const { models, TimetableUpdateDiff: Diff, TimetableChangeKind: Kind } = h;
  const start = h.timetable.startTime + 8 * 3600000;
  const local = [];
  const remote = [];
  for (let week = 0; week < 4; week++) {
    local.push(event(models, '英语', start + week * WEEK));
    remote.push(event(models, '英语', start + week * WEEK));
  }
  const base = Diff.baseMap(Diff.baseOf(local));
  assert.deepEqual(Diff.merge(h.timetable.startTime, local, base, remote).changes, []);
  const exam = event(models, '期末考试', start, 2, { type: models.EasEventType.EXAM });
  assert.deepEqual(Diff.merge(h.timetable.startTime, local.concat([exam]), base, remote).changes, []);
  assert.equal(Diff.fingerprint(remote), Diff.fingerprint(remote.slice().reverse().map(e => Object.assign(
    new models.EasEventItem(), e, { id: 'other' }))));

  remote[2] = event(models, '英语', start + 2 * WEEK + 2 * 24 * 3600000, 2, { fromNumber: 3, lastNumber: 4 });
  remote[3].teacher = '李老师';
  const plan = Diff.merge(h.timetable.startTime, local, base, remote);
  assert.deepEqual(plan.changes.map(g => g.kind), [Kind.MOVED, Kind.DETAILS]);
  assert.equal(Diff.describe(plan.changes[0]), '调整 英语 周一 1-2节 → 周三 3-4节 第3周');
  assert.equal(Diff.describe(plan.changes[1]), '变更 英语 周一 1-2节 第4周 · 教师 张老师 → 李老师');
  assert.deepEqual([plan.inserts.length, plan.updates.length, plan.deletes.length], [1, 1, 1]);
  assert.equal(plan.updates[0].id, local[3].id, 'an update keeps the local class id');
  assert.notEqual(Diff.fingerprint(remote), Diff.fingerprint(local));
});

test('merge keeps the user version in every conflict', () => {
  const h = setup();
  const { models, TimetableUpdateDiff: Diff } = h;
  const start = h.timetable.startTime + 8 * 3600000;
  const school = [0, 1, 2, 3].map(week => event(models, '化学', start + week * WEEK));
  const base = Diff.baseMap(Diff.baseOf(school));
  const local = school.map(e => Object.assign(new models.EasEventItem(), e));
  local[0].place = '实验楼';                // week 1: edited by the user
  local.splice(1, 1);                      // week 2: skipped by the user
  const added = event(models, '社团', start + 3 * 3600000);
  local.push(added);                       // added by the user
  const untouched = local.find(e => e.from === school[3].from);
  // The school cancels weeks 1 and 4 and moves the skipped week 2 class to another room.
  const remote = [Object.assign(new models.EasEventItem(), school[1], { place: 'B101' }),
    Object.assign(new models.EasEventItem(), school[2])];
  const plan = Diff.merge(h.timetable.startTime, local, base, remote);
  assert.deepEqual(plan.updates, [], 'a skipped class is not revived by a room change');
  assert.deepEqual(plan.inserts, []);
  assert.deepEqual(plan.deletes.map(e => e.id), [untouched.id],
    'an edited class survives cancellation; only the untouched cancelled class is removed');
  assert.ok(!plan.deletes.includes(added));
  const legacy = Diff.merge(h.timetable.startTime, local, undefined, remote);
  assert.deepEqual([legacy.inserts, legacy.updates, legacy.deletes, legacy.changes], [[], [], [], []]);
  assert.equal(legacy.base.length, 2);
});

test('week ranges and change rows stay readable', () => {
  const h = setup();
  const Diff = h.TimetableUpdateDiff;
  assert.equal(Diff.weeksText([1, 2, 3, 5, 7, 8]), '第1-3、5、7-8周');
  assert.equal(Diff.weeksText([9]), '第9周');
  const removed = { kind: h.TimetableChangeKind.REMOVED, name: 'NULL', slot: '周一 1-2节', newSlot: '', detail: '', weeks: [3, 4] };
  assert.equal(Diff.kindLabel(removed.kind), '取消');
  assert.equal(Diff.displayName(removed.name), '未命名课程');
  assert.equal(Diff.detailText(removed), '周一 1-2节 第3-4周');
  assert.equal(Diff.describe(removed), '取消 未命名课程 周一 1-2节 第3-4周');
});

/** A timetable from an ICS file (or made by hand) that has no school source yet. */
function icsTable(h) {
  const table = Object.assign(new h.models.EasTimetable(), {
    id: 'ics', code: 'ICS:ics', name: '我的课表', startTime: h.timetable.startTime,
    endTime: h.timetable.startTime + 4 * WEEK - 1
  });
  table.scheduleStructure = h.models.EasTimetable.getDefaultTimeStructure();
  const tables = new Map([[table.id, table]]);
  const rdb = h.state.rdb;
  rdb.getTimetableById = async id => tables.get(id);
  rdb.getTimetableByEasCode = async code => [...tables.values()].find(item => item.code === code);
  const merge = rdb.applyTimetableMerge;
  rdb.applyTimetableMerge = async (id, newSubjects, inserts, updates, deletes, base, local, relink) => {
    if (relink !== undefined) {
      Object.assign(tables.get(id), { code: relink.code, startTime: relink.startTime,
        scheduleStructure: relink.scheduleStructure });
      h.state.relinked = relink;
    }
    await merge(id, newSubjects, inserts, updates, deletes, base);
  };
  const slot = (week, day, from, to) => {
    const at = new Date(table.startTime);
    at.setDate(at.getDate() + (week - 1) * 7 + day - 1);
    return [at.getTime() + from * 60000, at.getTime() + to * 60000];
  };
  return { table, tables, slot };
}

test('merging a school term into an ICS timetable replaces matching classes and links it for later updates', async () => {
  const h = setup();
  await h.login();
  const { table, slot } = icsTable(h);
  // Shenzhen default periods 3-4 run 10:30-12:15; the file used 10:30-12:20 for week 1.
  const [from1, to1] = slot(1, 2, 630, 740);
  const [from2, to2] = slot(2, 2, 630, 735);
  const own = Object.assign(new h.models.EasEventItem(), { id: 'own', name: '自习', timetableId: 'ics',
    from: from1 + 7 * 3600000, to: from1 + 9 * 3600000 });
  const exam = Object.assign(new h.models.EasEventItem(), { id: 'exam', type: h.models.EasEventType.EXAM,
    name: '高等数学考试', timetableId: 'ics', from: from1 + 28 * 86400000, to: to1 + 28 * 86400000 });
  h.state.subjects = [Object.assign(new h.models.EasTermSubject(), { id: 'math', timetableId: 'ics', name: '高等数学',
    field: 'ics', type: 'TAG' })];
  h.state.events = [
    Object.assign(new h.models.EasEventItem(), { id: 'w1', name: '高等数学', timetableId: 'ics', subjectId: 'math',
      from: from1, to: to1, place: '旧教室' }),
    Object.assign(new h.models.EasEventItem(), { id: 'w2', name: '高等数学', timetableId: 'ics', subjectId: 'math',
      from: from2, to: to2, place: '旧教室' }),
    own, exam
  ];
  h.state.courses = [Object.assign(h.course('高等数学', 2, 3, range(1, 3), 'B202'), { courseProperty: '必修' }),
    h.course('大学物理', 4, 1, [1])];

  const result = await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, undefined,
    'ics');
  assert.equal(result.success, true, result.message);
  assert.equal(result.timetable.id, 'ics', 'no new timetable is created');
  assert.equal(h.state.saves.length, 0);
  assert.equal(table.code, 'SHENZHEN:2026-20271', 'the timetable is linked to the term');
  assert.equal(h.state.relinked.name, '我的课表', 'the user keeps their timetable name');
  const math = h.find('高等数学', 1);
  assert.deepEqual(math.map(event => [event.id, event.place, event.fromNumber]), [['w1', 'B202', 3]],
    'an overlapping class with the same name is replaced in place, taking the school times');
  assert.equal(h.find('高等数学', 2)[0].id, 'w2');
  assert.equal(h.find('高等数学', 3).length, 1, 'missing weeks are added');
  assert.equal(h.find('大学物理', 1).length, 1);
  assert.ok(h.state.events.some(event => event.id === 'own'), 'other classes stay');
  assert.ok(h.state.events.some(event => event.id === 'exam'), 'exams stay');
  assert.equal(h.state.subjects.find(subject => subject.id === 'math').type, 'COM_A',
    'a placeholder ICS subject takes the school category');
  assert.equal(h.state.subjects.filter(subject => subject.name === '高等数学').length, 1);

  // From now on the merged timetable follows the school like any imported one.
  assert.equal(h.EasTimetableImporter.isEasTimetable(table), true);
  assert.equal(await h.EasTimetableImporter.checkForUpdate({}, table), undefined);
  h.state.courses[0].classroom = 'C303';
  const update = await h.EasTimetableImporter.checkForUpdate({}, table);
  assert.ok(update);
  assert.deepEqual(update.changes.map(change => h.TimetableUpdateDiff.describe(change)),
    ['变更 高等数学 周二 3-4节 第1-3周 · 地点 B202 → C303']);
});

test('merging refuses timetables of another term and terms already imported elsewhere', async () => {
  const h = setup();
  await h.login();
  const { table, tables } = icsTable(h);
  h.state.courses = [h.course('高等数学', 2, 3, [1])];
  table.code = 'BENBU:2025-20262';
  const other = await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, undefined, 'ics');
  assert.equal(other.success, false);
  assert.match(other.message, /其他教务学期/);
  table.code = 'ICS:ics';
  tables.set('eas', Object.assign(new h.models.EasTimetable(), { id: 'eas', name: '2026秋季', code: 'SHENZHEN:2026-20271' }));
  const taken = await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, undefined, 'ics');
  assert.equal(taken.success, false);
  assert.match(taken.message, /已有教务课表/);
  const missing = await h.EasTimetableImporter.importCurrent({}, undefined, undefined, undefined, undefined, undefined, 'gone');
  assert.equal(missing.success, false);
  assert.equal(h.state.merges.length + h.state.saves.length, 0, 'nothing is written');
});

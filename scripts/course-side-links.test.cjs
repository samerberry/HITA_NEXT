const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const view = 'feature/timetable/views/CourseSideLinks.ets';
const source = fs.readFileSync(path.join(root, view), 'utf8');
const tick = () => new Promise(resolve => setImmediate(resolve));
const now = new Date(2026, 9, 27, 14).getTime();
const course = { type: 'CLASS', id: 'event', name: '数学', subjectId: 'a', timetableId: 't' };
const item = { source: 'HOA', name: '数学', code: 'MA101', detail: '', aliases: [],
  url: 'https://hoa.moe/docs/2026/26L07/fresh-autumn/MA101' };

// Exercise the component lifecycle with real matching, homework projection and resource URL checks.
function fixture() {
  const cache = new Map();
  const pushes = [];
  const timers = new Map();
  class Clock extends Date {
    static current = now;
    static now() { return Clock.current; }
  }
  const subjects = [{ id: 'a', name: '数学', code: 'MA101', timetableId: 't' },
    { id: 'b', name: '物理', code: 'PH101', timetableId: 't' }];
  const db = {
    init: async () => {},
    getTimetableById: async id => ({ id, code: 'fall' }),
    getSubjectsOfTimetable: async () => subjects,
    getLearningTasks: async () => []
  };
  const prefs = { get: async () => '[]' };
  const modules = {
    '@kit.ArkData': { preferences: { getPreferences: async () => prefs } },
    RdbHelper: { RdbHelper: { getInstance: () => db } }
  };
  function load(file) {
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file).exports;
    let code = fs.readFileSync(file, 'utf8');
    if (file === path.resolve(root, view)) {
      code = code.slice(0, code.indexOf('  build()')).replace('@Component', '').replace('export struct', 'export class')
        .replace(/@(Prop|State|Watch)(\('[^']+'\))?\s*/g, '') + '\n}';
    }
    const mod = { exports: {} };
    cache.set(file, mod);
    const compiled = ts.transpileModule(code, {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    new Function('require', 'module', 'exports', 'setTimeout', 'clearTimeout', 'Date', compiled)(name =>
      modules[name] ?? modules[path.basename(name)] ?? load(path.resolve(path.dirname(file), name + '.ets')),
    mod, mod.exports, (run, delay) => { timers.set(delay, run); return delay; }, id => timers.delete(id), Clock);
    return mod.exports;
  }
  const panel = new (load(view).CourseSideLinks)();
  panel.event = course;
  panel.getUIContext = () => ({ getHostContext: () => ({}),
    getRouter: () => ({ pushUrl: async target => pushes.push(target) }) });
  const { LearningTask } = load('common/model/learning/LearningTask.ets');
  const task = (id, attrs = {}) => Object.assign(new LearningTask(),
    { id, timetableId: 't', subjectId: 'a', courseName: '数学' }, attrs);
  return { panel, task, db, subjects, prefs, pushes, timers, Clock,
    signal: load('common/util/ScheduleChangeSignal.ets').ScheduleChangeSignal,
    Board: load('feature/learning/platform/HomeworkBoard.ets').HomeworkBoard };
}

test('side links show pending local and connected work, preferring explicit class links over names', async () => {
  const { panel, subjects, task, db, Board, signal } = fixture();
  subjects.push({ ...subjects[0], id: 'c' });
  const remote = { course: '数学', courseId: 'unlinked', title: '小测', dueAt: 0, checkedAt: now };
  const board = new Board('rain', 'account', now, [
    { ...remote, id: 'ambiguous' },
    { ...remote, id: 'bound', courseId: 'linked', course: '另一门课', checkPending: true },
    { ...remote, id: 'hidden', courseId: 'linked', hidden: true },
    { ...remote, id: 'expired', courseId: 'linked', assessment: '考试', dueAt: now - 1 }
  ]);
  board.courseLinks = [{ courseId: 'linked', subjectId: 'a', timetableId: 't', timetableCode: 'fall' }];
  db.getLearningTasks = async include => {
    assert.equal(include, true);
    return [task('done', { completedAt: now }), task('late', { dueAt: now - 60000 }),
      task('wrong', { timetableId: 'other' }), task('other', { kind: 'OTHER' }), ...Board.tasks([board])];
  };
  panel.aboutToAppear();
  await tick();
  assert.deepEqual(panel.tasks.map(t => t.id), ['late', 'remote-rain-account-bound']);
  assert.match(panel.deadline(panel.tasks[0]), /已逾期/);
  assert.match(panel.source(panel.tasks[1]), /雨课堂.*待核对/);
  db.getLearningTasks = async () => [task('done', { completedAt: now })];
  signal.notify();
  await tick();
  assert.equal(panel.taskSummary(), '已全部完成');
  panel.event = { ...course, subjectId: '' };
  panel.refresh();
  await tick();
  assert.equal(panel.subjectId, '');
  assert.equal(panel.taskSummary(), '未关联课程');
  subjects.pop();
  panel.refresh();
  await tick();
  assert.equal(panel.subjectId, 'a');
  panel.aboutToDisappear();
});

test('an open preview drops expired Rain exams but keeps ordinary overdue homework', async () => {
  const { panel, db, task, timers, Clock } = fixture();
  db.getLearningTasks = async () => [
    task('exam', { platform: 'rain', platformKind: '考试', dueAt: now + 100 }),
    task('ordinary', { dueAt: now + 100 }),
    task('later', { dueAt: now + 5000 })
  ];
  panel.aboutToAppear();
  await tick();
  assert.equal(panel.tasks.length, 3);
  Clock.current += 101;
  timers.get(101)();
  await tick();
  assert.deepEqual(panel.tasks.map(t => t.id), ['ordinary', 'later']);
  assert.match(panel.deadline(panel.tasks[0]), /已逾期/);
  assert.equal(timers.size, 1);
  panel.aboutToDisappear();
  assert.equal(timers.size, 0);
});

test('an exam only includes reviews for its own timetable and event without fetching course links', async () => {
  const { panel, task, db, prefs } = fixture();
  panel.event = { ...course, type: 'EXAM', id: 'exam', from: now };
  const review = { kind: 'REVIEW', examId: 'exam', examAt: now };
  let reads = 0;
  prefs.get = async () => { reads++; return '[]'; };
  db.getLearningTasks = async include => {
    assert.equal(include, false);
    return [task('homework'), task('yes', review), task('different', { ...review, examId: 'second' }),
      task('other', { ...review, timetableId: 'x' }), task('done', { ...review, completedAt: now })];
  };
  panel.aboutToAppear();
  await tick();
  assert.equal(reads, 0);
  assert.equal(panel.subjectId, '');
  assert.deepEqual(panel.tasks.map(t => t.id), ['yes']);
  panel.aboutToDisappear();
});

test('late reads cannot replace the selected course or update a disposed view', async () => {
  const { panel, task, db, prefs, signal } = fixture();
  let resolveTasks, resolveResources;
  db.getLearningTasks = () => new Promise(resolve => { resolveTasks = resolve; });
  prefs.get = () => new Promise(resolve => { resolveResources = resolve; });
  panel.aboutToAppear();
  await tick();
  panel.event = { ...course, subjectId: 'b', id: 'event2', name: '物理' };
  db.getLearningTasks = async () => [task('physics', { subjectId: 'b' })];
  prefs.get = async () => '[]';
  panel.refresh();
  await tick();
  resolveTasks([task('math')]);
  resolveResources(JSON.stringify([item]));
  await tick();
  assert.equal(panel.subjectId, 'b');
  assert.deepEqual(panel.tasks.map(t => t.id), ['physics']);
  assert.deepEqual(panel.resources, []);
  const version = panel.generation;
  panel.aboutToDisappear();
  signal.notify();
  assert.equal(panel.generation, version + 1);
});

test('resource preview re-reads local associations, validates URLs and survives a task error', async () => {
  const { panel, prefs, pushes, db } = fixture();
  const invalid = { ...item, url: 'https://example.com/' };
  db.getLearningTasks = async () => { throw new Error('read error'); };
  panel.aboutToAppear();
  await tick();
  assert.deepEqual(panel.resources, []);
  prefs.get = async key => {
    assert.deepEqual(JSON.parse(key), ['t', 'code', 'MA101']);
    return JSON.stringify([invalid, item]);
  };
  panel.refresh();
  await tick();
  assert.equal(panel.taskError, true);
  assert.deepEqual(panel.resources, [item]);
  panel.openResource(invalid);
  panel.openResource(item);
  assert.deepEqual(pushes, [{ url: 'pages/WebBrowserPage', params: { title: item.name, url: item.url } }]);
  panel.aboutToDisappear();
});

test('both entry points reuse the parent and no network or sheet is mounted by the preview', () => {
  assert.match(source, /@Watch\('refresh'\) event:/);
  assert.match(source, /@Watch\('refresh'\) revision:/);
  assert.match(source, /this\.onTasks\(this\.subjectId, task\.id\)/);
  assert.match(source, /this\.onTasks\(this\.subjectId, ''\)/);
  assert.match(source, /this\.onResources\(\)/);
  assert.doesNotMatch(source, /bindSheet|HomeworkService|CourseCatalogService|@kit\.NetworkKit|LearningTasksPanel/);
});

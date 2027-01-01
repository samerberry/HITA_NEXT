const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const compile = source => ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

const cache = new Map();
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file);
  const exports = {};
  cache.set(file, exports);
  const local = name => load(path.resolve(path.dirname(file), name));
  new Function('require', 'exports', compile(fs.readFileSync(file + '.ets', 'utf8')))(local, exports);
  return exports;
}

const { EasTimetable, EasEventType: E, EasEventItem, DAY_MILLIS } = load('common/model/timetable/TimetableModels');
const { CurrentClassSelection } = load('common/model/timetable/CurrentClassSelection');
const { LearningTask, LearningTaskKind, LearningTaskRules } = load('common/model/learning/LearningTask');
const { EasTimeTools } = load('common/util/EasTimeTools');
const { platformName } = load('feature/learning/platform/HomeworkBoard');
const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');

test('今日不设置添加日程或安排自习按钮，时间表加号菜单提供两个入口', () => {
  const today = home.slice(home.indexOf('  tabToday() {'), home.indexOf('  tabTimetable() {'));
  assert.doesNotMatch(today, /添加日程|安排自习|openAcademicPanel\(9\)/);
  assert.match(home, /value: '添加日程'.*\r?\n\s*\{ value: '安排自习', action: \(\) => this\.openAcademicPanel\(9\)/);
});

// Exercise the actual controllers without requiring ArkUI's view builders in Node.
function method(name) {
  const start = home.search(new RegExp('^  private (?:static |async )?' + name + '\\(', 'm'));
  const end = home.indexOf('\n  }', start);
  assert.ok(start >= 0 && end > start, name);
  return home.slice(start, end + 4);
}
const methods = ['startClock', 'updateTodayHighlights', 'completedTodayCount', 'heroDeadline',
  'updateTodayDeadlines', 'heroEvent', 'todayHeroHeight', 'heroTag', 'heroTagTone', 'heroIdleTitle', 'heroMinutesLeft',
  'heroCountdownSuffix', 'tomorrowEvents', 'tomorrowText', 'heroDetailAction', 'heroSubtitle', 'heroTime',
  'canOpenSheet', 'openEventDetail', 'refreshTodayLearningTasks', 'todayTaskTime',
  'todayTaskSubtitle', 'placeTeacher'];
const controller = compile('class Home {\n' + methods.map(method).join('\n') + '\n}');
const at = (hour = 0, minute = 0, day = 0) => new Date(2026, 11, 31 + day, hour, minute).getTime();
const table = (id, monday, weeks) => Object.assign(new EasTimetable(), {
  id, code: 'WEIHAI:' + id, startTime: at(0, 0, monday), endTime: at(0, 0, monday + weeks * 7) - 1
});
const event = (type, name, from, to) => Object.assign(new EasEventItem(), {
  type, id: name, name, from, to, timetableId: 'fall'
});
const task = (id, dueAt, extra = {}) => Object.assign(new LearningTask(), { id, title: id, dueAt }, extra);

function harness(todayItems = [], tasks = []) {
  const storage = new Map(), personal = [], messages = [];
  const db = { getPendingLearningTasks: async () => tasks };
  let now = at(9), tick;
  const scope = {
    CurrentClassSelection, LearningTaskRules, LearningTaskKind, EasTimetable, EasEventType: E, EasTimeTools,
    platformName, DAY_MS: DAY_MILLIS, TAB_TODAY: 0,
    HitaTagTone: { ON_PRIMARY: 'normal', PLAIN_ON_PRIMARY: 'plain' },
    Date: class extends Date { static now() { return now; } },
    RdbHelper: { getInstance: () => db }, AppStorage: { setOrCreate: (k, v) => storage.set(k, v) },
    setInterval: callback => { tick = callback; return 1; }
  };
  const Home = new Function(...Object.keys(scope), controller + '; return Home;')(...Object.values(scope));
  const page = Object.assign(new Home(), {
    nowTick: now, clockTimer: -1, dayKey: EasTimeTools.printDate(now), currentTab: 0,
    todayItems, timetableEvents: todayItems, hasTimetable: true, currentTimetable: table('fall', -10, 5),
    pageVisible: true, todayTaskDeck: [], todayLearningGeneration: 0, resetTodayDeckMotion() {},
    showPersonalEvent: row => personal.push(row.id),
    getUIContext: () => ({ getPromptAction: () => ({ showToast: item => messages.push(item.message) }) })
  });
  page.updateTodayHighlights();
  page.startClock();
  return { page, storage, personal, messages, db, advance: time => { now = time; tick(); } };
}

test('首页按时间显示最近的私人日程、课程和考试，开始与结束边界随时钟切换', () => {
  const exam = event(E.EXAM, '考试', at(14), at(16));
  const course = event(E.CLASS, '课', at(10), at(11));
  const appointment = event(E.OTHER, '预约', at(9, 15), at(9, 50));
  appointment.place = '图书馆';
  const { page, advance, personal } = harness([exam, course, appointment]);
  assert.equal(page.heroTag(), '下一项日程');
  assert.equal(page.heroEvent(), appointment);
  assert.equal(page.heroTime(), '09:15 - 09:50');
  assert.equal(page.heroSubtitle(), '图书馆');
  assert.equal(page.heroMinutesLeft(), 15);
  assert.equal(page.heroCountdownSuffix(), ' 后开始');
  page.heroDetailAction()();
  assert.deepEqual(personal, [appointment.id]);
  advance(at(9, 15));
  assert.equal(page.heroTag(), '进行中');
  assert.equal(page.heroMinutesLeft(), 35);
  advance(at(9, 50));
  assert.equal(page.completedTodayCount(), 1);
  assert.equal(page.heroTag(), '下一节');
  assert.equal(page.heroCountdownSuffix(), ' 后上课');
  advance(at(10));
  assert.equal(page.heroTag(), '上课中');
  assert.equal(page.heroCountdownSuffix(), ' 后下课');
  advance(at(11));
  assert.equal(page.heroTag(), '下一场考试');
  advance(at(14));
  assert.equal(page.heroTag(), '考试中');
  assert.equal(page.heroCountdownSuffix(), ' 后结束');
  page.heroDetailAction()();
  assert.equal(page.selectedCourse, exam);
  advance(at(16));
  assert.equal(page.heroTag(), '已结束');
  assert.equal(page.heroMinutesLeft(), 0);
  assert.equal(page.heroIdleTitle(), '今天的安排已结束');
});

test('今日概览的各状态都无标签底色，保留原有文字色调和下一场考试的左对齐', async () => {
  assert.match(home, /HitaTag\(\{ text: this\.heroTag\(\), tone: this\.heroTagTone\(\), showBackground: false \}\)/);
  const { page, advance } = harness([event(E.EXAM, '考试', at(11), at(12))], [task('作业', at(10))]);
  await page.refreshTodayLearningTasks();
  assert.equal(page.heroTag(), '今日截止');
  assert.equal(page.heroTagTone(), 'normal');
  advance(at(10));
  assert.equal(page.heroTag(), '下一场考试');
  assert.equal(page.heroTagTone(), 'plain');
  advance(at(11));
  assert.equal(page.heroTag(), '考试中');
  assert.equal(page.heroTagTone(), 'normal');
  advance(at(12));
  assert.equal(page.heroTagTone(), 'normal');
});

test('同一时间的优先级为考试、课程、私人日程，忽略标签与无效时段', () => {
  const all = [E.OTHER, E.CLASS, E.EXAM].map(type => event(type, type, at(10), at(11)));
  for (const count of [3, 2, 1]) {
    const { page, advance } = harness([event(E.TAG, 'tag', at(9), at(12)),
      event(E.EXAM, '无效考试', at(9, 5), at(9, 5)), ...all.slice(0, count)]);
    assert.equal(page.heroEvent(), all[count - 1]);
    advance(at(10, 30));
    assert.equal(page.activeTodayEvent, all[count - 1]);
  }
});

test('只提示今天尚未截止且在今日显示的待办，跳转正确条目，过点接续至下一项', async () => {
  const rows = [task('全天', at(), { allDay: true }), task('明天', at(9, 0, 1)), task('未设', 0),
    task('收起', at(9, 5), { showInToday: false }), task('过期', at(8)), task('完成', at(9, 10), { completedAt: at(8) }),
    task('后交', at(12)), task('平台', at(10), { platform: 'grader', courseName: '数据结构' })];
  const { page, advance, storage } = harness([], rows);
  await page.refreshTodayLearningTasks();
  assert.equal(page.remainingToday, 3);
  assert.equal(page.heroTag(), '今日截止');
  assert.equal(page.heroTime(), '10:00');
  assert.equal(page.heroSubtitle(), '2026-12-31 · Grader · 数据结构');
  assert.equal(page.heroCountdownSuffix(), ' 后截止');
  assert.equal(page.heroMinutesLeft(), 60);
  page.heroDetailAction()();
  assert.equal(storage.get('hita_learning_open_task'), '平台');
  advance(at(10));
  assert.equal(page.nextDeadlineToday.id, '后交');
  assert.equal(page.remainingToday, 2);
  advance(at(23, 59));
  assert.equal(page.heroTime(), '全天');
  assert.equal(page.heroMinutesLeft(), 1);
  assert.equal(page.remainingToday, 1);
});

test('安排进行中或与截止同时开始时优先显示安排，间隙提示更早的待办', async () => {
  const { page, advance } = harness([event(E.OTHER, '自习', at(8), at(9, 30)),
    event(E.CLASS, '上课', at(11), at(12))], [task('中间', at(10)), task('同刻', at(11))]);
  await page.refreshTodayLearningTasks();
  assert.equal(page.heroDeadline(), undefined);
  assert.equal(page.heroEvent().name, '自习');
  const activeHeight = page.todayHeroHeight();
  advance(at(9, 30));
  assert.equal(page.heroDeadline().id, '中间');
  assert.ok(page.todayHeroHeight() < activeHeight);
  advance(at(10));
  assert.equal(page.heroDeadline(), undefined);
  assert.equal(page.heroTag(), '下一节');
});

test('今日空闲时跨年预告明天首项及数量，排除标签、无效安排和后天零点', () => {
  const { page } = harness();
  assert.equal(page.heroDetailAction(), undefined);
  assert.equal(page.tomorrowText(), '明天暂无安排');
  const first = event(E.EXAM, '期末', at(8, 30, 1), at(10, 30, 1));
  page.timetableEvents = Object.freeze([event(E.OTHER, '自习', at(11, 0, 1), at(12, 0, 1)),
    event(E.TAG, '元旦', at(0, 0, 1), at(0, 0, 2)), first,
    event(E.CLASS, '后天', at(0, 0, 2), at(1, 0, 2)), event(E.CLASS, '无效', at(7, 0, 1), at(6, 0, 1))]);
  assert.equal(page.heroIdleTitle(), '今天暂无安排');
  assert.equal(page.tomorrowText(), '明天 2 项 · 08:30 期末');
  page.heroDetailAction()();
  assert.equal(page.selectedCourse, first);
});

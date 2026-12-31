const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file);
  const source = fs.readFileSync(file + '.ets', 'utf8');
  const js = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  } }).outputText;
  const exports = {};
  cache.set(file, exports);
  new Function('require', 'exports', js)(name => load(path.resolve(path.dirname(file), name)), exports);
  return exports;
}

const { StudyPlanner, StudyPeriod: P } = load('feature/learning/StudyPlanner');
const { ExamReviewPlan } = load('feature/learning/ExamReviewPlan');
const { EasTimetable, EasEventType: E } = load('common/model/timetable/TimetableModels');
const minute = 60000;
const time = (day, hour = 0, min = 0) => new Date(2026, 11, 29 + day, hour, min).getTime();
const table = (periods = EasTimetable.getWeihaiTimeStructure()) =>
  Object.assign(new EasTimetable(), { startTime: time(-10), endTime: time(20), scheduleStructure: periods });
const event = (type, from, to) => Object.freeze({ type, from, to });
const suggest = StudyPlanner.suggest;

test('考试倒排从考前范围取空档并分散阶段，不受普通推荐最多六条的限制，换时段保持顺序', () => {
  const sheet = table();
  const exam = { id: 'mid', name: '工程数学', timetableId: sheet.id, ...event(E.EXAM, time(16, 10), time(16, 12)) };
  const events = [exam, { timetableId: sheet.id, ...event(E.OTHER, time(9), time(10)) },
    { timetableId: 'other', ...event(E.CLASS, time(10), time(16)) }];
  const tasks = [{ kind: 'REVIEW', title: '期末复习', timetableId: sheet.id, examId: 'other', dueAt: time(10, 9),
    reviewMinutes: 60, completedAt: 0 }];
  const build = () => ExamReviewPlan.build(sheet, exam, events, tasks, time(0), 7, 3, 60);
  const plan = build();
  assert.equal(plan.selected.length, 3);
  assert.ok(plan.candidates.length > 6);
  assert.deepEqual(plan.selected.map(slot => new Date(slot.from).getDate()), [10, 13, 15].map(i => new Date(time(i)).getDate()));
  assert.equal(plan.selected[0].from, time(10, 9, 10));
  assert.ok(plan.candidates.every(slot => slot.from >= time(9) && slot.to <= time(16, 9, 50)));
  const options = plan.options(1);
  assert.ok(options.every(slot => slot.from > plan.selected[0].to && slot.to < plan.selected[2].from));
  plan.selected[1] = options.at(-1);
  const reviews = build().confirm(plan, true);
  assert.equal(new Set(reviews.map(task => task.title)).size, 3);
  assert.ok(reviews.every(row => row.kind === 'REVIEW' && row.examId === exam.id && row.examAt === exam.from &&
    row.dueAt - row.remindAt === 60 * minute && row.reviewMinutes === 60));
  assert.equal(reviews[1].remindAt, plan.selected[1].from);
  plan.selected[1] = plan.selected[2];
  assert.throws(() => build().confirm(plan, false), /变化/);
});

test('倒排计划跳过已安排阶段，拒绝重复、过期、改期和没有空档的预览', () => {
  const sheet = table();
  const exam = { id: 'same', name: '线性代数', timetableId: sheet.id, ...event(E.EXAM, time(5, 10), time(5, 12)) };
  const tasks = [];
  const build = (count = 3, now = time(0), extra = []) =>
    ExamReviewPlan.build(sheet, exam, [exam, ...extra], tasks, now, 7, count, 45);
  assert.match(build(3, time(5, 10)).message, /已开始/);
  const occupied = { timetableId: sheet.id, ...event(E.CLASS, time(0), exam.from) };
  assert.match(build(3, time(0), [occupied]).message, /暂无合适/);
  assert.match(build(3, time(5, 7)).message, /仅有 1 个/);
  const preview = build();
  const first = build().confirm(preview, false);
  assert.ok(first.every(task => task.remindAt === 0));
  first[0].completedAt = time(0, 12);
  tasks.push(...first);
  assert.throws(() => build().confirm(preview, false), /变化/);
  assert.equal(build().selected.length, 0);
  const extra = build(5);
  assert.equal(extra.selected.length, 2);
  const all = [...first, ...build(5).confirm(extra, false)];
  assert.equal(new Set(all.map(task => task.title)).size, 5);
  exam.from += 60 * minute;
  assert.match(build(5).message, /考试已改期/);
});

test('三校区按当前课表作息取首个可用时间，每天上下午和晚上各一项', () => {
  for (const [periods, expected] of [
    [EasTimetable.getDefaultTimeStructure(), [[8, 30], [14, 0], [18, 45]]],
    [EasTimetable.getBenbuTimeStructure(), [[8, 0], [13, 45], [18, 30]]],
    [EasTimetable.getWeihaiTimeStructure(), [[8, 0], [14, 0], [18, 40]]]
  ]) {
    const slots = suggest(table(periods), [], time(0, 7));
    assert.equal(slots.length, 6);
    for (let i = 0; i < slots.length; i++) {
      const row = slots[i];
      assert.equal(row.period, i % 3 + 1);
      assert.equal(row.from, time(Math.floor(i / 3), ...expected[i % 3]));
      assert.equal(row.to - row.from, 60 * minute);
    }
  }
});

test('避开重叠的课程、跨日考试、私人日程及其前后十分钟，忽略标签且保留原输入', () => {
  const events = Object.freeze([
    event(E.OTHER, time(0, 9, 15), time(0, 9, 46)),
    event(E.CLASS, time(0, 8, 5), time(0, 9, 20)),
    event(E.TAG, time(0), time(2)),
    event(E.EXAM, time(-1, 20), time(0, 8, 30)),
    event(E.CLASS, time(0, 9), time(0, 9, 10)),
    event(E.OTHER, time(0, 13, 10), time(0, 14, 5)),
    event(E.EXAM, time(0, 19, 49), time(0, 20, 10))
  ]);
  const slots = suggest(table(), events, time(0, 7), 60, P.ANY, time(1));
  assert.deepEqual(slots.map(s => s.from), [time(0, 10), time(0, 14, 15), time(0, 20, 20)]);
  assert.equal(suggest(table(), [event(E.EXAM, time(0, 9, 10), time(1))], time(0, 7), 60)[0].from,
    time(0, 8), '刚好留足十分钟的窗口也可用');
});

test('从当前时刻留出准备时间并向上取整，开课前过短的间隙不可用', () => {
  const now = time(0, 9, 5) + 1;
  const events = [event(E.CLASS, time(0, 10, 15), time(0, 10, 40))];
  assert.equal(suggest(table(), events, now, 45)[0].from, time(0, 9, 20));
  assert.equal(suggest(table(), events, now, 60)[0].from, time(0, 10, 50));
  assert.equal(suggest(table(), events, now, 90)[0].from, time(0, 14));
});

test('按自然日跨年，七日范围含今天，严格遵循偏好、截止时刻和学期边界', () => {
  const sheet = table();
  const now = time(0, 21, 30);
  const full = suggest(sheet, [], now, 120, P.EVENING);
  assert.deepEqual(full.map(s => s.from), [1, 2, 3, 4, 5, 6].map(day => time(day, 18, 40)));
  assert.equal(suggest(sheet, [event(E.OTHER, time(0), time(7))], now).length, 0);
  sheet.startTime = time(3, 14, 2);
  sheet.endTime = time(4, 15);
  const exact = suggest(sheet, [], now, 60, P.AFTERNOON, time(4, 15));
  assert.deepEqual(exact.map(s => s.to), [time(3, 15, 5), time(4, 15)]);
  assert.equal(suggest(sheet, [], now, 60, P.AFTERNOON, time(3, 15, 5) - 1).length, 0);
  assert.equal(suggest(sheet, [], now, 60, P.EVENING).length, 1);
  assert.equal(suggest(sheet, [], now, 60, P.MORNING).length, 1);
});

test('课表作息缺失时仍留出午饭、晚饭和夜间休息，偏好无空闲时不跨段拼接', () => {
  const sheet = table([]);
  for (const [period, now, end] of [
    [P.MORNING, time(0, 11, 20), time(0, 12)],
    [P.AFTERNOON, time(0, 17, 20), time(0, 18)],
    [P.EVENING, time(0, 21, 20), time(0, 22)]
  ]) {
    assert.deepEqual(suggest(sheet, [], now, 30, period, time(1)).map(s => s.to), [end]);
    assert.equal(suggest(sheet, [], now + 1, 30, period, time(1)).length, 0);
    assert.equal(suggest(sheet, [], now, 45, period, time(1)).length, 0);
  }
});

test('过期目标、无效时长、不可用的课表和不合法的时刻不生成自习安排', () => {
  const now = time(0, 10);
  for (const end of [now - 1, now, -1, NaN, Infinity]) {
    assert.deepEqual(suggest(table(), [], now, 60, P.ANY, end), []);
  }
  for (const duration of [-5, 0, 40, 61, NaN, Infinity]) {
    assert.deepEqual(suggest(table(), [], now, duration), []);
  }
  for (const bounds of [{ startTime: 0 }, { startTime: time(7) }, { startTime: NaN }, { endTime: now }]) {
    assert.deepEqual(suggest(Object.assign(table(), bounds), [], now), []);
  }
  assert.deepEqual(suggest(table(), [], NaN), []);
});

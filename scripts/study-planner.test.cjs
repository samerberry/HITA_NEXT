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
const { EasTimetable, EasEventType: E } = load('common/model/timetable/TimetableModels');
const minute = 60000;
const time = (day, hour = 0, min = 0) => new Date(2026, 11, 29 + day, hour, min).getTime();
const table = (periods = EasTimetable.getWeihaiTimeStructure()) =>
  Object.assign(new EasTimetable(), { startTime: time(-10), endTime: time(20), scheduleStructure: periods });
const event = (type, from, to) => Object.freeze({ type, from, to });
const suggest = StudyPlanner.suggest;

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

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
  const exports = {};
  cache.set(file, exports);
  const source = fs.readFileSync(file + '.ets', 'utf8');
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const req = name => load(path.resolve(path.dirname(file), name));
  new Function('require', 'exports', js)(req, exports);
  return exports;
}

const { ClassroomTarget, ClassroomWindow: Window } = load('feature/eas/classroom/ClassroomWindow');
const { ClassroomAvailability: A, ClassroomRoom } = load('feature/eas/classroom/EmptyClassroomData');
const { EmptyClassroomDisplay } = load('feature/eas/classroom/EmptyClassroomDisplay');
const { EasTimetable, EasTimePeriodInDay: Period, DAY_MILLIS: day, WEEK_MILLIS: week } =
  load('common/model/timetable/TimetableModels');
const wed = Date.parse('2026-12-23T00:00:00+08:00');
const minute = 60000;
const target = (from, to, date = wed) => new ClassroomTarget(date + from * minute, date + to * minute, 'mine');
const period = (...args) => Period.ofHour(...args);
const shape = window => window && [window.day, window.start, window.end];

test('the target carries only local context and renders the Beijing date regardless of device time zone', () => {
  const slot = target(600, 705);
  assert.deepEqual(Object.keys(slot).sort(), ['from', 'timetableId', 'to']);
  assert.equal(Window.label(slot), '12月23日 周三 · 10:00–11:45');
  assert.equal(Window.label(target(5, 65, wed + 4 * day)), '12月27日 周日 · 00:05–01:05');
  assert.deepEqual(shape(Window.match(target(5, 65, wed + 4 * day), [period(0, 0, 1, 5)])), [7, 1, 1]);
});

test('first Monday, term limits and year boundaries use the classroom picker range', () => {
  const first = wed - 2 * day;
  const after = first + EmptyClassroomDisplay.PICKER_WEEKS * week;
  assert.equal(Window.week(first - 1, first), 0);
  assert.equal(Window.week(first, first), 1);
  assert.equal(Window.week(first + week - 1, first), 1);
  assert.equal(Window.week(first + week, first), 2);
  assert.equal(Window.week(first + 2 * week, first + 360 * minute), 3);
  assert.equal(Window.week(after - 1, first), EmptyClassroomDisplay.PICKER_WEEKS);
  assert.equal(Window.week(after, first), 0);
  for (const invalid of [0, -1, NaN, Infinity, 3.5, Number.MAX_SAFE_INTEGER]) {
    assert.equal(Window.week(invalid, first), 0);
    assert.equal(Window.week(first, invalid), 0);
  }
  assert.equal(Window.week(wed, wed), 0);
});

test('same clock span maps to different period ranges on each campus, without using source indices', () => {
  const morning = target(510, 560);
  assert.deepEqual(shape(Window.match(morning, EasTimetable.getDefaultTimeStructure())), [3, 1, 1]);
  assert.deepEqual(shape(Window.match(morning, EasTimetable.getBenbuTimeStructure())), [3, 1, 2]);
  assert.deepEqual(shape(Window.match(morning, EasTimetable.getWeihaiTimeStructure())), [3, 1, 2]);
  assert.deepEqual(shape(Window.match(target(480, 525), EasTimetable.getDefaultTimeStructure())), [3, 1, 1]);
  assert.deepEqual(shape(Window.match(target(600, 705), EasTimetable.getWeihaiTimeStructure())), [3, 3, 4]);
  assert.deepEqual(shape(Window.match(target(600, 705), EasTimetable.getBenbuTimeStructure())), [3, 3, 4]);
});

test('half-open periods exclude adjacent classes and allow an exact 24:00 end, never the following day', () => {
  const adjacent = [period(8, 0, 9, 0), period(9, 0, 10, 0), period(23, 0, 24, 0)];
  assert.deepEqual(shape(Window.match(target(480, 540), adjacent)), [3, 1, 1]);
  assert.deepEqual(shape(Window.match(target(540, 600), adjacent)), [3, 2, 2]);
  const edge = target(480, 540);
  edge.to++;
  assert.deepEqual(shape(Window.match(edge, adjacent)), [3, 1, 2]);
  assert.deepEqual(shape(Window.match(target(1380, 1440), adjacent)), [3, 3, 3]);
  assert.equal(Window.label(target(1380, 1440)), '12月23日 周三 · 23:00–24:00');
  assert.equal(Window.match(target(1380, 1441), adjacent), undefined);
});

test('include each overlapped campus period, never a break alone, lunch or a missing bell', () => {
  const bells = [period(8, 0, 8, 45), period(9, 5, 9, 50), period(10, 11, 11, 0), period(14, 0, 14, 45)];
  assert.deepEqual(shape(Window.match(target(480, 590), bells)), [3, 1, 2]);
  assert.deepEqual(shape(Window.match(target(515, 565), bells)), [3, 1, 2]);
  assert.deepEqual(shape(Window.match(target(480, 545), bells)), [3, 1, 1]);
  assert.deepEqual(shape(Window.match(target(525, 550), bells)), [3, 2, 2]);
  for (const [start, end] of [[455, 480], [525, 545], [530, 540], [545, 660], [659, 842], [885, 925]]) {
    assert.equal(Window.match(target(start, end), bells), undefined);
  }
});

test('a Weihai time span and its exact Shenzhen equivalent check the same three periods', () => {
  const bells = EasTimetable.getDefaultTimeStructure();
  const window = Window.match(target(480, 650), bells);
  assert.deepEqual(shape(window), [3, 1, 3]);
  assert.deepEqual(shape(Window.match(target(510, 680), bells)), [3, 1, 3]);
  assert.deepEqual(bells.slice(window.start - 1, window.end).map(p => [p.from.toString(), p.to.toString()]),
    [['8:30', '9:20'], ['9:25', '10:15'], ['10:30', '11:20']]);
  assert.deepEqual(shape(Window.match(target(540, 585), bells)), [3, 1, 2]);
  const room = new ClassroomRoom();
  room.occupied.push({day:3, period:3});
  assert.equal(window.availability(room), A.OCCUPIED);
});

test('the last date is inclusive without leaking into the following date', () => {
  for (const end of [wed, wed + day - 1]) {
    assert.equal(Window.coversDates(target(480, 525), wed - day, end), true);
    assert.equal(Window.coversDates(target(480, 525, wed + day), wed - day, end), false);
  }
  assert.equal(Window.coversDates(target(480, 525), wed + day, wed + 2 * day), false);
  assert.equal(Window.coversDates(target(480, 525), wed, NaN), false);
});

test('invalid targets, reordered, overlapping, missing or malformed schedule entries never imply availability', () => {
  const valid = period(8, 0, 8, 45);
  const slot = target(480, 525);
  for (const bad of [undefined, null, [], [undefined], [{}], [valid, valid], [valid, period(7, 0, 7, 30)],
    [valid, period(8, 44, 9, 0)], [valid, period(9, 0, 9, 0)], [valid, period(9, 0, 24, 1)],
    [valid, { from: { hour: 9, minute: 60 }, to: { hour: 11, minute: 0 } }]]) {
    assert.equal(Window.match(slot, bad), undefined);
  }
  for (const bad of [undefined, target(525, 480), target(480, 480), target(NaN, 525), target(480, Infinity)]) {
    assert.equal(Window.match(bad, [valid]), undefined);
    assert.equal(Window.label(bad), '');
  }
});

test('entire target range must be free and room status is for the requested weekday only', () => {
  const window = Window.match(target(510, 560), EasTimetable.getWeihaiTimeStructure());
  const room = new ClassroomRoom();
  room.occupied.push({ day: 2, period: 1 }, { day: 3, period: 3 });
  assert.equal(window.availability(room), A.FREE);
  room.unknown.push({ day: 3, period: 1 });
  assert.equal(window.availability(room), A.UNKNOWN);
  room.occupied.push({ day: 3, period: 2 });
  assert.equal(window.availability(room), A.OCCUPIED);
  room.periodCount = 1;
  assert.equal(window.availability(room), A.UNKNOWN);
  assert.equal(window.availability({}), A.UNKNOWN);
});

test('continuous room openings use each campus bell schedule and stop for lunch and dinner', () => {
  const room = new ClassroomRoom();
  for (const [bells, morning, afternoon] of [
    [EasTimetable.getBenbuTimeStructure(), '11:45', '17:30'],
    [EasTimetable.getWeihaiTimeStructure(), '11:50', '17:50'],
    [EasTimetable.getDefaultTimeStructure(), '12:15', '17:45']
  ]) {
    const early = Window.opening(room, 2, bells, 7 * 60 * minute);
    assert.equal(early.from, bells[0].from.toMills(), 'pre-class time should not be counted');
    assert.deepEqual([early.start, early.end, early.fullPeriods, early.until()], [1, 4, 4, morning]);
    const noon = Window.opening(room, 2, bells, 13 * 60 * minute);
    assert.deepEqual([noon.start, noon.end, noon.until()], [5, 8, afternoon]);
    const after = Window.opening(room, 2, bells, bells.at(-1).to.toMills());
    assert.equal(after.duration(), 0);
    assert.equal(after.status, A.UNKNOWN);
    assert.equal(after.until(), '');
  }
});

test('never cross unknown or occupied periods and exclude a partial period from full-period counts', () => {
  const bells = EasTimetable.getWeihaiTimeStructure();
  const room = new ClassroomRoom();
  room.unknown = [{day: 1, period: 3}, {day: 2, period: 1}];
  room.occupied = [{day: 1, period: 4}, {day: 3, period: 2}];
  const opening = (day, time) => Window.opening(room, day, bells, time * minute);
  const partial = opening(1, 510);
  assert.equal(partial.until(), '09:45');
  assert.equal(partial.duration(), 75 * minute);
  assert.equal(partial.fullPeriods, 1);
  assert.equal(opening(1, 525).from, 540 * minute, 'exact end skips forward to the next bell');
  assert.equal(opening(1, 605).status, A.UNKNOWN);
  assert.equal(opening(1, 665).status, A.OCCUPIED);
  assert.equal(opening(2, 480).duration(), 0);
  assert.equal(opening(3, 480).until(), '08:45');
  room.periodCount = 1;
  assert.equal(opening(4, 480).until(), '08:45');
  assert.equal(opening(4, 540).status, A.UNKNOWN);
  const invalidClock = { from: { hour: 8, minute: 0 }, to: { hour: 9, minute: 65 } };
  for (const bad of [[], [undefined], [bells[0], bells[0]], [invalidClock]]) {
    assert.equal(Window.opening(room, 1, bad, 480 * minute).status, A.UNKNOWN);
  }
  assert.equal(opening(8, 480).status, A.UNKNOWN);
  assert.equal(opening(1, NaN).status, A.UNKNOWN);
});

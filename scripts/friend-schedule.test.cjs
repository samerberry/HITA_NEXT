const assert = require('node:assert/strict');
const { randomUUID } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const native = { util: { generateRandomUUID: randomUUID } };
const cache = new Map();
function load(file) {
  if (cache.has(file)) return cache.get(file);
  const src = fs.readFileSync(file + '.ets', 'utf8');
  const js = ts.transpileModule(src, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const exports = {};
  cache.set(file, exports);
  const localRequire = name => name.startsWith('.') ? load(path.resolve(path.dirname(file), name)) : native;
  new Function('require', 'exports', js)(localRequire, exports);
  return exports;
}

const { EasTimetable, EasEventType, EasEventItem, DAY_MILLIS: day, WEEK_MILLIS: week } =
  load(path.join(root, 'common/model/timetable/TimetableModels'));
const { FriendSchedule } = load(path.join(root, 'feature/friends/FriendSchedule'));
const mon = Date.parse('2026-09-07T00:00:00+08:00');
const minute = 60000;
function table() {
  const t = new EasTimetable();
  t.id = 'table-private';
  t.code = 'LOCAL:private';
  t.name = 'private timetable';
  t.startTime = mon;
  t.endTime = mon + 3 * week - 1;
  return t;
}
function event(from = mon + 510 * minute, to = from + 50 * minute, type = EasEventType.CLASS) {
  return Object.assign(new EasEventItem(), {
    from, to, type, name: '高数', place: 'A101', timetableId: 'table-private', teacher: 'private teacher',
    id: 'private event', subjectId: 'private subject', examSource: 'private exam'
  });
}

test('busy sharing never copies labels, timetable identifiers or other schedules into the snapshot', () => {
  const t = table();
  const course = event();
  const exam = event(mon + 2 * day, mon + 2 * day + 60 * minute, EasEventType.EXAM);
  const events = [course, exam, { ...course, timetableId: '' }, { ...course, timetableId: 'other' },
    { ...course, type: EasEventType.OTHER }, { ...course, type: EasEventType.TAG },
    event(mon - day), event(mon + 3 * week)];
  const busy = FriendSchedule.share(t, events, '  隔壁  ');
  assert.match(busy.shareId, /^[a-f0-9-]{36}$/i);
  assert.equal(busy.nickname, '隔壁');
  assert.equal(busy.mode, 'busy');
  assert.equal(busy.occurrences.length, 2);
  assert.deepEqual(busy.courses, []);
  assert.doesNotMatch(JSON.stringify(busy), /private|高数|A101/);
  const full = FriendSchedule.share(t, events, '隔壁', true, busy.shareId);
  assert.equal(full.shareId, busy.shareId);
  assert.equal(full.mode, 'full');
  assert.equal(full.occurrences.length, 2);
  assert.deepEqual(full.courses, ['高数']);
  assert.equal(full.occurrences[0].place, 'A101');
  assert.doesNotMatch(JSON.stringify(full), /private/);
});

test('comparison uses actual class times across campuses and semesters, never matching on period numbers', () => {
  const mine = table();
  const me = FriendSchedule.share(mine, [event(mon + 2 * week)], '我', true);
  const other = table();
  other.startTime -= week;
  other.scheduleStructure = EasTimetable.getWeihaiTimeStructure();
  // Weihai period 2 overlaps both Shenzhen periods 1 and 2.
  const b = FriendSchedule.share(other, [event(mon + 540 * minute, mon + 585 * minute)], '小明', true);
  const hidden = FriendSchedule.share(mine, [event(), event()], '小李');
  const slots = FriendSchedule.week(me, [b, hidden], 1);
  assert.equal(slots.length, 7 * 12);
  assert.deepEqual(slots.slice(0, 3).map(s => s.busy), [['小明', '小李'], ['小明'], []]);
  assert.deepEqual(slots[0].details, ['小明 · 高数 · A101']);
  assert.equal(slots[0].free, false);
  assert.equal(slots[2].free, true);
  assert.equal(slots[0].from, mon + 510 * minute);
  assert.equal(slots[12].day, 2);
  assert.equal(slots[12].period, 1);
  assert.deepEqual(FriendSchedule.week(b, [], 2)[1].busy, ['小明']);
});

test('rescheduled and overlapping lessons count once per person, cancelled and adjacent periods stay free', () => {
  const t = table();
  const moved = event(mon + day + 510 * minute, mon + day + 560 * minute);
  moved.fromNumber = 5;
  const exam = Object.assign(event(moved.from, moved.to, EasEventType.EXAM), { name: '期末' });
  const mine = FriendSchedule.share(t, [moved, exam], '我', true);
  const other = FriendSchedule.share(t, [
    event(mon + 450 * minute, mon + 510 * minute),
    event(mon + 560 * minute, mon + 565 * minute)
  ], '对方');
  const slots = FriendSchedule.week(mine, [other], 1);
  assert.equal(slots[0].free, true);
  assert.equal(slots[1].free, true);
  assert.deepEqual(slots[12].busy, ['我']);
  assert.deepEqual(slots[12].details, ['我 · 高数 · A101', '我 · 期末 · A101']);
  assert.equal(slots[16].free, true);
});

test('unknown term days are not free and weeks start at Monday midnight Beijing time', () => {
  const t = table();
  const own = FriendSchedule.share(t, [event()], '我');
  t.startTime = mon + day;
  t.endTime = mon + week + 2 * day - 1;
  const partial = FriendSchedule.share(t, [event(mon + week)], '小明');
  assert.equal(FriendSchedule.weekCount(partial), 2);
  assert.equal(FriendSchedule.weekOf(partial, mon - week), 1);
  assert.equal(FriendSchedule.weekOf(partial, mon + week - 1), 1);
  assert.equal(FriendSchedule.weekOf(partial, mon + week), 2);
  assert.equal(FriendSchedule.weekOf(partial, mon + 4 * week), 2);
  const first = FriendSchedule.week(own, [partial], 1);
  assert.deepEqual(first[0].unknown, ['小明']);
  assert.equal(first[1].free, false);
  assert.equal(first[12].free, true);
  const second = FriendSchedule.week(own, [partial], 2);
  assert.equal(second[12].free, true);
  assert.deepEqual(second[24].unknown, ['小明']);
  assert.ok(FriendSchedule.week(own, [partial], 3).every(s => !s.free));
  partial.occurrences = [];
  assert.ok(FriendSchedule.week(own, [partial], 1).every(s => !s.free));
});

test('invalid local sources cannot be shared as empty availability', () => {
  assert.throws(() => FriendSchedule.share(table(), [], '我'), /课程或考试/);
  assert.throws(() => FriendSchedule.share(table(), [event()], ' '), /昵称/);
  assert.throws(() => FriendSchedule.share(table(), [event(mon, mon)], '我'), /时间/);
  const t = table();
  t.scheduleStructure[1].from.hour = 8;
  assert.throws(() => FriendSchedule.share(t, [event()], '我'), /节次/);
});

test('classes crossing midnight count at both ends but are clipped to the selected dates', () => {
  const t = table();
  const mine = FriendSchedule.share(t, [
    event(mon - minute, mon + 510 * minute),
    event(mon + 21 * 60 * minute, mon + day + 511 * minute),
    event(mon + 3 * week - minute, mon + 3 * week + minute)
  ], '我');
  assert.equal(mine.occurrences[0].startMillis, mon);
  assert.equal(mine.occurrences[2].endMillis, mon + 3 * week);
  const slots = FriendSchedule.week(mine, [], 1);
  assert.equal(slots[0].free, true);
  assert.equal(slots[11].free, false);
  assert.equal(slots[12].free, false);
  assert.equal(slots[13].free, true);
});

test('each member can only contribute a bounded number of details to a slot', () => {
  const t = table();
  const many = Array.from({length: 100}, (_, i) => ({ ...event(), name: '课程' + i }));
  const own = FriendSchedule.share(t, many, '我', true);
  const friend = FriendSchedule.share(t, [event()], '好友', true);
  const slot = FriendSchedule.week(own, [friend], 1)[0];
  assert.deepEqual(slot.busy, ['我', '好友']);
  assert.equal(slot.details.length, 6);
  assert.equal(slot.details[4], '我 · 另有重叠安排');
  assert.equal(slot.details[5], '好友 · 高数 · A101');
});

test('consecutive selection is limited by 20-minute breaks, unknown intervals, occupied periods and midnight', () => {
  const mine = FriendSchedule.share(table(), [event(mon + week)], '我');
  mine.periods = [[480,525],[545,590],[611,656],[666,711]].map(([startMinute,endMinute]) => ({startMinute,endMinute}));
  const friend = FriendSchedule.share(table(), [event(mon + week)], '好友');
  const slots = FriendSchedule.week(mine,[friend],1);
  const periods = i => FriendSchedule.consecutive(slots,slots[i].from).map(s => s.period);
  assert.deepEqual(periods(0),[1,2]); // Exactly 20 is permitted, 21 is not.
  assert.deepEqual(periods(1),[2]);
  assert.deepEqual(periods(2),[3,4]);
  assert.deepEqual(periods(3),[4]);
  slots[1].busy.push('我');
  assert.deepEqual(periods(0),[1]);
  assert.deepEqual(periods(1),[]);
  slots[3].unknown.push('好友');
  assert.deepEqual(periods(2),[3]);
  assert.deepEqual(periods(3),[]);
  assert.deepEqual(FriendSchedule.consecutive(slots,mon - day),[]);
});

test('an appointment strictly between two individually free slots prevents calling the whole range free', () => {
  const mine = FriendSchedule.share(table(), [event(mon + week)], '我');
  const friend = FriendSchedule.share(table(), [event(mon + 560*minute, mon + 565*minute)], '好友');
  for (const [base,other] of [[mine,friend],[friend,mine]]) {
    const slots = FriendSchedule.week(base,[other],1);
    assert.equal(slots[0].free, true);
    assert.equal(slots[1].free, true);
    assert.equal(slots[1].busyBefore, true);
    assert.deepEqual(FriendSchedule.consecutive(slots,slots[0].from),[slots[0]]);
    assert.equal(FriendSchedule.consecutive(slots,slots[1].from)[0],slots[1]);
  }
});

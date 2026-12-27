const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
function load(file) {
  const absolute = path.resolve(root, file);
  if (cache.has(absolute)) return cache.get(absolute);
  const exports = {};
  cache.set(absolute, exports);
  const compiled = ts.transpileModule(fs.readFileSync(absolute, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'exports', compiled)(name => {
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(absolute), name + '.ets'));
  }, exports);
  return exports;
}

const { TimetableHistory, TimetableSnapshot } = load('feature/timetable/data/TimetableHistory.ets');
const { TimetableUpdateDiff } = load('feature/timetable/data/TimetableUpdateDiff.ets');
const { EasTimetable, EasTermSubject, EasEventItem, EasTimePeriodInDay, EasEventType, EasImportBaseEntry, WEEK_MILLIS } =
  load('common/model/timetable/TimetableModels.ets');
const startTime = new Date(2026, 7, 31).getTime();
const code = 'BENBU:2026-20271';
const timetableId = 'a';
const decode = payload => TimetableHistory.decode(payload, timetableId, code);
const copy = snapshot => decode(TimetableHistory.encode(snapshot));

test('school history follows its campus account across renewal and expiry, with no raw account or cookie in the key', async () => {
  const { createHash } = require('node:crypto');
  const file = path.join(root, 'feature/timetable/data/TimetableHistoryAccount.ets');
  const compiled = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const first = { campus: 'BENBU', stuId: 'student-one', username: '', sessionGeneration: 1, accessToken: 'secret' };
  const other = { ...first, campus: 'SHENZHEN' };
  const sessions = { BENBU: first, SHENZHEN: other };
  const store = { load: async campus => sessions[campus], loadPreferred: async () => other };
  const modules = {
    '@kit.ArkTS': { buffer: Buffer, util: { TextEncoder: class { encodeInto(s) { return Buffer.from(s); } } } },
    '@kit.CryptoArchitectureKit': { cryptoFramework: { createMd(name) {
      const hash = createHash(name);
      return { update: async ({ data }) => hash.update(data), digest: async () => ({ data: hash.digest() }) };
    } } },
    '../../eas/EasSessionStore': { EasSessionStore: { getInstance: () => store } }
  };
  const exports = {};
  new Function('require', 'exports', 'canIUse', compiled)(key => modules[key], exports, () => true);
  const account = exports.TimetableHistoryAccount;
  const key = await account.current(code);
  assert.match(key, /^[0-9a-f]{64}$/);
  first.loginExpired = true;
  first.accessToken = '';
  first.sessionGeneration++;
  assert.equal(await account.current(code), key);
  assert.notEqual(await account.current('SHENZHEN:2026-20271'), key);
  assert.notEqual(await account.current('LOCAL:b'), key);
  first.stuId = 'student-two';
  assert.notEqual(await account.current(code), key);
  assert.equal(await account.current('DEMO:SHENZHEN:2026-20271'), 'demo');
  assert.equal(await account.current('WEIHAI:2026-20271'), '');
});

function snapshot() {
  const data = new TimetableSnapshot();
  Object.assign(data.timetable, {
    id: timetableId, name: '秋季学期', code, startTime, endTime: startTime + 19 * WEEK_MILLIS - 1
  });
  data.subjects.push(Object.assign(new EasTermSubject(), {
    id: 'math', timetableId, name: '高数', color: -1, field: '基础', code: 'M101', credit: 4.5, countInSPA: true
  }));
  for (const week of [1, 2, 3, 19]) {
    const [from, to] = data.timetable.getTimestamps(week, 2, 1, 2);
    data.events.push(Object.assign(new EasEventItem(), {
      id: 'class-' + week, name: '高数', place: 'A101', teacher: '王老师', subjectId: 'math', timetableId,
      from, to, fromNumber: 1, lastNumber: 2
    }));
  }
  data.base = TimetableUpdateDiff.baseOf(data.events);
  return data;
}

test('snapshot preserves class prototypes, section times, metadata and the exact import baseline', () => {
  const data = snapshot();
  data.base[0].signature = '教务基线与当前课次不同';
  data.events[0].displayParts = [data.events[0]];
  const payload = TimetableHistory.encode(data);
  assert.doesNotMatch(payload, /displayParts/);
  const restored = decode(payload);
  assert.ok(restored.timetable instanceof EasTimetable);
  assert.ok(restored.timetable.scheduleStructure[0] instanceof EasTimePeriodInDay);
  assert.ok(restored.events[0] instanceof EasEventItem);
  assert.ok(restored.subjects[0] instanceof EasTermSubject);
  assert.ok(restored.base[0] instanceof EasImportBaseEntry);
  assert.equal(restored.events[0].getDow(), 2);
  assert.equal(restored.timetable.getWeekNumber(restored.events[3].from), 19);
  assert.deepEqual(restored.timetable.getTimestamps(19, 2, 1, 2), [data.events[3].from, data.events[3].to]);
  delete data.events[0].displayParts;
  assert.deepEqual(restored, data);
  assert.equal(TimetableHistory.encode(restored), payload);
  restored.events[0].place = 'B201';
  assert.equal(data.events[0].place, 'A101');
});

test('serialization ignores read order and transient fields without sorting the source in place', () => {
  const data = snapshot();
  data.subjects.push(Object.assign(new EasTermSubject(), { id: 'art', timetableId, name: '艺术' }));
  const original = copy(data);
  const payload = TimetableHistory.encode(original);
  data.events.reverse();
  data.base.reverse();
  data.subjects.reverse();
  data.events[0].transient = 'not persisted';
  assert.equal(TimetableHistory.encode(data), payload);
  assert.equal(data.events[0].id, 'class-19');
  assert.deepEqual(TimetableHistory.diff(data, original).details, []);
  assert.equal(TimetableHistory.diff(data, original).changed, false);
});

test('rejects wrong table, term, malformed fields, duplicated ids, non-class events and foreign subject links', () => {
  const payload = TimetableHistory.encode(snapshot());
  assert.throws(() => TimetableHistory.decode(payload, 'other', code));
  assert.throws(() => TimetableHistory.decode(payload, timetableId, 'WEIHAI:2026-20271'));
  assert.throws(() => decode('not JSON'));
  for (const tamper of [
    s => s.version++, s => delete s.base, s => s.timetable.endTime = 1,
    s => s.timetable.scheduleStructure[0].from.minute = 60,
    s => s.timetable.scheduleStructure[0].to.hour = 0,
    s => s.subjects[0].type = 'NOT_A_TYPE', s => s.subjects[0].credit = 'bad',
    s => s.subjects[0].timetableId = 'x', s => s.subjects.push(s.subjects[0]),
    s => s.events[0].timetableId = 'x', s => s.events[0].id = '',
    s => s.events.push(s.events[0]), s => s.events[0].type = EasEventType.EXAM,
    s => s.events[0].type = EasEventType.OTHER, s => s.events[0].subjectId = 'foreign',
    s => s.events[0].to = s.events[0].from, s => s.events[0].place = null,
    s => s.events[0].fromNumber = -2, s => s.events[0].fromNumber = 4,
    s => s.base[0].to = -1, s => delete s.base[0].signature
  ]) {
    const bad = JSON.parse(payload);
    tamper(bad);
    assert.throws(() => decode(JSON.stringify(bad)), /历史版本/, String(tamper));
  }
  const legacy = snapshot();
  legacy.events[0].subjectId = '';
  assert.equal(copy(legacy).events[0].subjectId, '');
});

test('custom time classes preserve school and manual section sentinels', () => {
  const data = snapshot();
  data.events[0].fromNumber = data.events[0].lastNumber = -1;
  data.events[1].fromNumber = data.events[1].lastNumber = 0;
  const restored = copy(data);
  assert.deepEqual(restored.events, data.events);
  restored.events[0].place = 'C305';
  const diff = TimetableHistory.diff(data, restored);
  assert.equal(diff.placeChanges, 1);
  assert.match(diff.details[0], /周二 8:30-10:15/);
  assert.doesNotMatch(diff.details[0], /-1节/);
});

test('restore preview describes the target direction, with both subject and occurrence counts', () => {
  const current = snapshot();
  const target = copy(current);
  target.subjects[0].id = 'art';
  target.subjects[0].name = '艺术';
  target.subjects[0].code = 'ART';
  target.events = [Object.assign(new EasEventItem(), target.events[0], { name: '艺术', subjectId: 'art', id: 'art1' })];
  const diff = TimetableHistory.diff(current, target);
  assert.equal(diff.addedCourses, 1);
  assert.equal(diff.removedCourses, 1);
  assert.equal(diff.addedClasses, 1);
  assert.equal(diff.removedClasses, 4);
  assert.equal(diff.changed, true);
  assert.ok(diff.details.includes('新增课程 艺术'));
  assert.ok(diff.details.includes('删除课程 高数'));
});

test('matches regenerated IDs and groups repeated place, teacher and time changes by week', () => {
  const current = snapshot();
  const target = copy(current);
  target.subjects[0].id = 'new-math';
  for (const e of target.events) {
    e.id = 'new-' + e.id;
    e.subjectId = 'new-math';
    e.from += 3600000;
    e.to += 3600000;
    e.place = 'B201';
    e.teacher = '李老师';
  }
  const diff = TimetableHistory.diff(current, target);
  assert.equal(diff.addedCourses + diff.removedCourses + diff.addedClasses + diff.removedClasses, 0);
  assert.equal(diff.timeChanges, 4);
  assert.equal(diff.placeChanges, 4);
  assert.equal(diff.details.length, 1);
  assert.match(diff.details[0], /高数.*8:30.*9:30.*A101 → B201.*王老师 → 李老师.*第1-3、19周/);
});

test('preserves concurrent classes and recognizes a moved class across weeks by id', () => {
  const current = snapshot();
  current.events.push(Object.assign(new EasEventItem(), current.events[0], { id: 'also', place: 'A102' }));
  const target = copy(current);
  target.events.find(e => e.id === 'also').place = 'B202';
  target.events.find(e => e.id === 'class-2').from += 2 * WEEK_MILLIS;
  target.events.find(e => e.id === 'class-2').to += 2 * WEEK_MILLIS;
  const diff = TimetableHistory.diff(current, target);
  assert.equal(diff.addedClasses + diff.removedClasses, 0);
  assert.equal(diff.timeChanges, 1);
  assert.equal(diff.placeChanges, 1);
  assert.match(diff.details.join(' '), /A102 → B202/);
});

test('metadata and baseline-only changes are visible even with no class changes', () => {
  const current = snapshot();
  const target = copy(current);
  target.base[0].signature += '-modified';
  const baseline = TimetableHistory.diff(current, target);
  assert.equal(baseline.changed, true);
  assert.deepEqual(baseline.details, ['教务更新基线变更']);
  target.subjects[0].color = 0xff123456;
  target.subjects[0].credit = 2;
  target.timetable.startTime -= WEEK_MILLIS;
  target.timetable.scheduleStructure[0].from.minute = 15;
  const diff = TimetableHistory.diff(current, target);
  const text = diff.details.join(' ');
  assert.match(text, /开学日期/);
  assert.match(text, /节次/);
  assert.match(text, /颜色/);
  assert.match(text, /学分 4.5 → 2/);
});

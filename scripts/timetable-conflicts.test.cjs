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

const { TimetableUpdateDiff: Diff, TimetableMergePlan } = load('feature/timetable/data/TimetableUpdateDiff.ets');
const { EasEventItem, EasEventType, WEEK_MILLIS, DAY_MILLIS } = load('common/model/timetable/TimetableModels.ets');
const start = new Date(2026, 7, 31).getTime();
const hour = 3600000;
function course(week, offset = 0) {
  const from = start + (week - 1) * WEEK_MILLIS + 8 * hour + offset;
  return Object.assign(new EasEventItem(), { name: '离散数学', from, to: from + 100 * 60000,
    fromNumber: 1, lastNumber: 2, teacher: '甲', place: 'A101', timetableId: 'term', subjectId: 'math' });
}
const copy = (event, patch) => Object.assign(new EasEventItem(), event, patch);
const base = rows => Diff.baseMap(Diff.baseOf(rows));
const ids = groups => groups.map(g => g.id);
const changes = (original, local, remote, reimport = false) =>
  Diff.conflicts(start, local, base(original), remote, reimport);

test('自己改教师，教务改地点，自动检查仅列地点；勾选后保留本地其余属性且不修改输入', () => {
  const original = course(1);
  const local = Object.freeze(copy(original, { id: 'local', teacher: '乙', color: 888, createdAt: 42 }));
  const remote = Object.freeze(copy(original, { id: 'remote', subjectId: 'other', place: 'C308', color: 123 }));
  const groups = changes([original], [local], [remote]);
  assert.deepEqual(groups.map(g => [g.field, g.localText, g.remoteText, g.removed]), [['地点', 'A101', 'C308', false]]);
  assert.deepEqual(Diff.resolveConflicts(groups, ['unknown']), new TimetableMergePlan());
  const result = Diff.resolveConflicts(groups, [groups[0].id, groups[0].id]);
  const expected = new TimetableMergePlan();
  expected.updates = [copy(local, { place: 'C308' })];
  assert.deepEqual(result, expected);
  assert.notEqual(result.updates[0], local);
  assert.deepEqual(Diff.merge(start, [local], base([original]), [remote]).updates, []);
  assert.deepEqual(changes([remote], [local], [remote]), [], '记住新版基准后不重复提醒');
});

test('手动重导允许逐项恢复教务值，即使教务没有新改动；不恢复本地删除的课、不建议移除', () => {
  const original = [course(1), course(2), course(3)];
  const local = [copy(original[0], { teacher: '乙', place: '家' }), copy(original[1], { teacher: '丙' })];
  const remote = [original[0], original[2]];
  const groups = changes(original, local, remote, true);
  assert.deepEqual(groups.map(g => [g.field, g.weeks]), [['地点', [1]], ['教师', [1]]]);
  assert.deepEqual(Diff.resolveConflicts(groups, [groups[1].id]).updates, [copy(local[0], { teacher: '甲' })]);
  assert.deepEqual(Diff.resolveConflicts(groups, ids(groups)).updates, [original[0]]);
});

test('同一课次可单独选择多个字段，节次成对修改；重复勾选只写一份本地课次', () => {
  const original = course(1);
  const local = copy(original, { teacher: '乙', place: 'B101' });
  const remote = copy(original, { teacher: '丙', place: '', fromNumber: 3, lastNumber: 4 });
  const groups = changes([original], [local], [remote]);
  assert.deepEqual(groups.map(g => [g.field, g.localText, g.remoteText]),
    [['地点', 'B101', '无'], ['教师', '乙', '丙'], ['节次', '1-2', '3-4']]);
  const plan = Diff.resolveConflicts(groups, ids(groups.slice(1)));
  assert.deepEqual(plan.updates, [copy(local, { teacher: '丙', fromNumber: 3, lastNumber: 4 })]);
  assert.deepEqual(Diff.resolveConflicts(groups, ids(groups)).updates, [remote]);
  assert.deepEqual(Diff.resolveConflicts(groups, []), new TimetableMergePlan());
  assert.notEqual(Diff.fingerprint([original]), Diff.fingerprint([copy(original, { lastNumber: 3 })]));
});

test('归并相同星期、时刻和字段值；不同周次的独立编辑必须分别保留', () => {
  const rows = [course(3), course(1), course(2), course(1, 2 * hour), course(1, DAY_MILLIS)];
  const local = rows.map((row, i) => copy(row, { teacher: '老师' + i }));
  const remote = rows.map((row, i) => copy(row, { place: i === 2 ? 'C109' : 'B101' }));
  const groups = changes(rows, local, remote);
  assert.equal(groups.length, 4);
  assert.equal(new Set(ids(groups)).size, 4);
  assert.ok(ids(groups).every(id => /^\d+$/.test(id)));
  const combined = groups.find(g => g.weeks.length === 2);
  assert.deepEqual(combined.weeks, [1, 3]);
  assert.equal(combined.slot, '周一 8:00-9:40');
  assert.equal(combined.name, '离散数学');
  const plan = Diff.resolveConflicts(groups, [combined.id]);
  assert.deepEqual(plan.updates, local.slice(0, 2).map(row => copy(row, { place: 'B101' })));
});

test('教务移除已改课次时须单独确认；不猜测新时段，不重复处理常规合并已取消的其他课次', () => {
  const rows = [course(1), course(2)];
  const local = [copy(rows[0], { place: 'B101' }), rows[1]];
  const moved = course(1, DAY_MILLIS);
  const standard = Diff.merge(start, local, base(rows), [moved]);
  assert.deepEqual(standard.deletes, [rows[1]]);
  assert.deepEqual(standard.inserts, [moved]);
  const groups = changes(rows, local, [moved]);
  assert.equal(groups.length, 1);
  assert.equal(groups[0].removed, true);
  assert.deepEqual(groups[0].weeks, [1]);
  assert.deepEqual(Diff.resolveConflicts(groups, []), new TimetableMergePlan());
  const result = Diff.resolveConflicts(groups, ids(groups));
  assert.deepEqual(result.deletes, [local[0]]);
  assert.deepEqual(result.updates, []);
  assert.deepEqual(result.inserts, []);
});

test('双方已一致、地点仅空格不同、基准缺失、手动改期、非课程或课次不唯一时没有可选择的覆盖', () => {
  const original = course(1);
  const local = copy(original, { teacher: '乙', place: 'B 101' });
  const remote = copy(original, { place: 'C101' });
  const duplicate = copy(local, { id: 'another' });
  const separate = copy(course(2), { id: local.id });
  for (const reimport of [false, true]) {
    for (const [before, here, school] of [
      [[original], [local], [copy(local, { place: 'B&nbsp; 101' })]],
      [[original], [original], [remote]],
      [[], [local], [remote]],
      [[original], [], [remote]],
      [[original], [course(1, hour)], [remote]],
      [[original], [copy(local, { type: EasEventType.EXAM })], [remote]],
      [[original], [copy(local, { type: EasEventType.OTHER })], [remote]],
      [[original], [local, duplicate], [remote]],
      [[original], [local, duplicate], []],
      [[original], [local], [remote, original]],
      [[original], [local, separate], [remote]]
    ]) assert.deepEqual(changes(before, here, school, reimport), []);
  }
});

test('自动合并跳过任一端无法唯一定位的课次，保留旧基准，歧义消除后能再次收到更新', () => {
  const [a, b] = [course(1), course(2)];
  const old = base([a, b]);
  const nextA = copy(a, { place: 'A305' });
  const nextB = copy(b, { teacher: '乙' });
  const twin = copy(a, { id: 'duplicate' });
  for (const [local, remote] of [
    [[a, twin, b], [nextA, nextB]],
    [[a, b], [nextA, a, nextB]],
    [[a, b], [a, nextA, nextB]],
    [[a, twin, b], [nextB]]
  ]) {
    const first = Diff.merge(start, local, old, remote);
    assert.equal(first.ambiguous, true);
    assert.deepEqual(first.updates, [nextB]);
    assert.deepEqual(first.inserts, []);
    assert.deepEqual(first.deletes, []);
    assert.deepEqual(Diff.baseMap(first.base), base([a, nextB]));
    const retry = Diff.merge(start, [a, nextB], Diff.baseMap(first.base), [nextA, nextB]);
    assert.equal(retry.ambiguous, false);
    assert.deepEqual(retry.updates, [nextA]);
  }
  const blocked = Diff.merge(start, [a, twin, b], old, [b]);
  assert.deepEqual(Diff.merge(start, [a, b], Diff.baseMap(blocked.base), [b]).deletes, [a]);
});

test('教务新增有多个同名同时段的课次时不擅自选取，不影响其他课程和首次基准初始化', () => {
  const a = course(1);
  const b = course(2);
  const remote = [a, copy(a, { id: 'duplicate', teacher: '乙' }), b];
  const initial = Diff.merge(0, [], undefined, remote);
  assert.equal(initial.ambiguous, true);
  assert.deepEqual(initial.inserts, []);
  assert.deepEqual(initial.base, Diff.baseOf([b]));
  assert.deepEqual(Diff.baseOf(remote), initial.base);
  const first = Diff.merge(start, [], new Map(), remote);
  assert.equal(first.ambiguous, true);
  assert.deepEqual(first.inserts, [b]);
  const retry = Diff.merge(start, [b], Diff.baseMap(first.base), [a, b]);
  assert.deepEqual(retry.inserts, [a]);
  assert.equal(retry.ambiguous, false);
  const unrelated = Diff.merge(start, [a, copy(a, { id: 'my-other-copy' })], new Map(), [b]);
  assert.equal(unrelated.ambiguous, false);
  assert.deepEqual(unrelated.inserts, [b]);
});

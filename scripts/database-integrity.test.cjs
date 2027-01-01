const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const { DatabaseSync } = require('node:sqlite');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const compile = source => ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

class Predicates {
  constructor(table) { this.table = table; this.filters = []; this.values = []; this.order = ''; this.limit = ''; }
  equalTo(key, value) { this.filters.push(`${key} = ?`); this.values.push(value); return this; }
  greaterThan(key, value) { this.filters.push(`${key} > ?`); this.values.push(value); return this; }
  in(key, values) {
    this.filters.push(`${key} IN (${values.map(() => '?').join(',')})`);
    this.values.push(...values); return this;
  }
  orderByDesc(key) { this.order = ` ORDER BY ${key} DESC`; return this; }
  orderByAsc(key) { this.order = ` ORDER BY ${key} ASC`; return this; }
  limitAs(value) { this.limit = ` LIMIT ${value}`; return this; }
  where() { return this.filters.length ? ' WHERE ' + this.filters.join(' AND ') : ''; }
}

function load(file, overrides = {}, cache = new Map()) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file).exports;
  const mod = { exports: {} };
  cache.set(file, mod);
  new Function('require', 'module', 'exports', compile(fs.readFileSync(file, 'utf8')))(name => {
    if (overrides[name]) return overrides[name];
    if (name === '@kit.ArkData') return { relationalStore: { RdbPredicates: Predicates } };
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (name.startsWith('@kit.')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(file), name + '.ets'), overrides, cache);
  }, mod, mod.exports);
  return mod.exports;
}

const { RdbHelper } = load('common/db/RdbHelper.ets');
const { EasTimetable, EasTimePeriodInDay, EasTermSubject, EasEventItem, EasEventType, EasImportBaseEntry } =
  load('common/model/timetable/TimetableModels.ets');
const { EasTimetableImporter } = load('feature/eas/EasTimetableImporter.ets');
const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
const { EasCourseItem, EasTermItem } = load('feature/eas/model/EasModels.ets');
const { LearningTask, LearningTaskRules } = load('common/model/learning/LearningTask.ets');
const day = 86400000;
const start = new Date(2026, 7, 31).getTime();
const legacyBenbuTimes = [
  [8, 0, 8, 50], [8, 55, 9, 45], [10, 5, 10, 55], [11, 0, 11, 50],
  [13, 30, 14, 20], [14, 25, 15, 15], [15, 25, 16, 15], [16, 20, 17, 10],
  [17, 20, 18, 10], [18, 30, 19, 20], [19, 30, 20, 20], [20, 30, 21, 20]
];
// Android CampusDefaultSchedule.BENBU_UNDERGRADUATE, checked on 2026-10-14.
const benbuTimes = [
  [8, 0, 8, 50], [8, 55, 9, 45], [10, 0, 10, 50], [10, 55, 11, 45],
  [13, 45, 14, 35], [14, 40, 15, 30], [15, 45, 16, 35], [16, 40, 17, 30],
  [18, 30, 19, 20], [19, 25, 20, 15], [20, 30, 21, 20], [21, 25, 22, 15]
];
const periods = rows => rows.map(row => EasTimePeriodInDay.ofHour(...row));
const periodRows = rows => rows.map(p => [p.from.hour, p.from.minute, p.to.hour, p.to.minute]);

function rowsResult(rows) {
  let index = -1;
  return {
    goToFirstRow: () => { index = 0; return rows.length > 0; },
    goToNextRow: () => ++index < rows.length,
    getColumnIndex: name => name,
    getLong: name => Number(rows[index][name]),
    getDouble: name => Number(rows[index][name]),
    getString: name => String(rows[index][name] ?? ''),
    close() {}
  };
}

function database() {
  const sql = new DatabaseSync(':memory:');
  const source = read('common/db/RdbHelper.ets');
  const schemas = source.slice(source.indexOf('const CREATE_TIMETABLE:'), source.indexOf('export class RdbHelper'));
  for (const schema of new Function(compile(schemas +
    '\nreturn [CREATE_TIMETABLE, CREATE_SUBJECT, CREATE_EVENTS, CREATE_IMPORT_BASE, CREATE_BACKUP_RECEIPT, ' +
    'CREATE_LEARNING_TASK, CREATE_HOMEWORK_PLATFORM, CREATE_STUDY_OPERATION, CREATE_TIMETABLE_HISTORY, CREATE_TIMETABLE_OWNER];'))()) {
    sql.exec(schema);
  }
  const ops = {
    executeSql: async (text, values = []) => { sql.prepare(text).run(...values); },
    insert: async (table, values) => {
      const keys = Object.keys(values);
      return Number(sql.prepare(`INSERT INTO ${table} (${keys.join(',')}) VALUES (${keys.map(() => '?').join(',')})`)
        .run(...keys.map(key => values[key])).lastInsertRowid);
    },
    update: async (values, pred) => {
      const keys = Object.keys(values);
      return sql.prepare(`UPDATE ${pred.table} SET ${keys.map(key => `${key}=?`).join(',')}${pred.where()}`)
        .run(...keys.map(key => values[key]), ...pred.values).changes;
    },
    delete: async pred => sql.prepare(`DELETE FROM ${pred.table}${pred.where()}`).run(...pred.values).changes,
    query: async (pred, columns = ['*']) => rowsResult(sql.prepare(
      `SELECT ${columns.join(',')} FROM ${pred.table}${pred.where()}${pred.order}${pred.limit}`).all(...pred.values)),
    execute: async (text, values = []) => sql.prepare(text).run(...values).changes
  };
  let failCommit = false;
  const db = new RdbHelper();
  db.store = { ...ops, createTransaction: async () => {
    sql.exec('BEGIN IMMEDIATE');
    return {
      ...ops,
      commit: async () => { if (failCommit) throw Error('commit failed'); sql.exec('COMMIT'); },
      rollback: async () => sql.exec('ROLLBACK')
    };
  } };
  db.historyOwner = async () => 'school-a';
  const snapshot = () => ['timetable', 'subject', 'events'].map(table =>
    sql.prepare(`SELECT rowid, * FROM ${table} ORDER BY id`).all());
  return { db, sql, ops, snapshot, rejectCommit: () => { failCommit = true; } };
}

function table(id = 'a') {
  return Object.assign(new EasTimetable(), {
    id, code: id === 'a' ? 'BENBU:2026-20271' : 'LOCAL:' + id,
    name: 'Term ' + id, startTime: start, endTime: start + 21 * day - 1
  });
}
function subject(id = 'math', timetableId = 'a') {
  return Object.assign(new EasTermSubject(), { id, timetableId, name: 'Math', color: 0xff446688, credit: 3 });
}
function event(id, type = EasEventType.CLASS, timetableId = 'a', offset = 0) {
  return Object.assign(new EasEventItem(), {
    id, type, timetableId, subjectId: 'math', name: id, place: 'A101',
    from: start + offset + 8 * 3600000, to: start + offset + 10 * 3600000,
    fromNumber: 1, lastNumber: 2, color: type === EasEventType.EXAM ? 0xffee1111 : 0
  });
}
async function seed(db) {
  await db.saveTimetable(table());
  await db.saveTimetable(table('b'));
  await db.saveSubject(subject());
  await db.saveSubject(subject('other-subject', 'b'));
  for (const item of [
    event('old-one'), event('old-two', EasEventType.CLASS, 'a', day),
    event('exam', EasEventType.EXAM, 'a', 28 * day),
    event('memo', EasEventType.OTHER), event('other-table', EasEventType.CLASS, 'b')
  ]) await db.saveEvent(item);
}

test('strict calendar reads distinguish query, cursor and column failures from empty data', async () => {
  for (const method of ['getTimetableById', 'getEventsOfTimetable']) {
    const db = new RdbHelper();
    db.store = { query: async () => { throw Error('read unavailable'); } };
    await assert.rejects(db[method]('a', true), /read unavailable/);
    db.store.query = async () => ({ goToNextRow() { throw Error('cursor unavailable'); }, close() {} });
    await assert.rejects(db[method]('a', true), /row read failed/);
    db.store.query = async () => ({ goToNextRow: () => true,
      getColumnIndex() { throw Error('column unavailable'); }, close() {} });
    await assert.rejects(db[method]('a', true), /row read failed/);
    db.store.query = async () => rowsResult([]);
    const empty = await db[method]('a', true);
    assert.deepEqual(empty, method === 'getTimetableById' ? undefined : []);
  }
});

test('strict timetable listing preserves query and row failures for callable local tools', async () => {
  const db = new RdbHelper();
  db.store = { query: async () => { throw Error('list unavailable'); } };
  await assert.rejects(db.getTimetables(true), /list unavailable/);
  assert.deepEqual(await db.getTimetables(), []);
  db.store.query = async () => ({ goToNextRow() { throw Error('cursor unavailable'); }, close() {} });
  await assert.rejects(db.getTimetables(true), /row read failed/);
  db.store.query = async () => rowsResult([]);
  assert.deepEqual(await db.getTimetables(true), []);
});

test('failed single-row edits preserve timetable, subject and event identities and contents', async () => {
  for (const [tableName, item, save] of [
    ['timetable', table(), 'saveTimetable'],
    ['subject', subject(), 'saveSubject'],
    ['events', event('old-one'), 'saveEvent']
  ]) {
    const fixture = database();
    try {
      await seed(fixture.db);
      const before = fixture.snapshot();
      item.name = 'Changed';
      fixture.sql.exec(`CREATE TRIGGER fail_write BEFORE UPDATE ON ${tableName} BEGIN SELECT RAISE(ABORT, 'disk full'); END`);
      await assert.rejects(fixture.db[save](item), /disk full/);
      assert.deepEqual(fixture.snapshot(), before);
      fixture.sql.exec('DROP TRIGGER fail_write');
      await fixture.db[save](item);
      const saved = fixture.sql.prepare(`SELECT rowid, name FROM ${tableName} WHERE id=?`).get(item.id);
      assert.equal(saved.name, 'Changed');
      assert.equal(saved.rowid, before[['timetable', 'subject', 'events'].indexOf(tableName)].find(row => row.id === item.id).rowid);
    } finally { fixture.sql.close(); }
  }
});

test('batch timetable deletion rolls back every table on a midway failure', async () => {
  const f = database();
  try {
    await seed(f.db);
    const before = f.snapshot();
    f.sql.exec("CREATE TRIGGER fail_delete BEFORE DELETE ON subject BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(f.db.deleteTimetablesCascade(['a']), /disk full/);
    assert.deepEqual(f.snapshot(), before);
    f.sql.exec('DROP TRIGGER fail_delete');
    await f.db.deleteTimetablesCascade(['a']);
    assert.deepEqual(f.snapshot(), before.map(rows => rows.filter(row =>
      (row.timetableId ?? row.id) !== 'a')));
    await f.db.deleteTimetablesCascade([]);
    assert.equal(f.sql.prepare('SELECT count(*) AS n FROM timetable').get().n, 1);
  } finally { f.sql.close(); }
});

test('re-import rolls back failed writes, then replaces courses without deleting exams or other tables', async () => {
  const f = database();
  try {
    await seed(f.db);
    const before = f.snapshot();
    const history = await f.db.getTimetableHistory('a');
    const incoming = [event('new-one'), event('new-two', EasEventType.CLASS, 'a', 2 * day)];
    const edited = Object.assign(subject(), { credit: 4 });
    f.sql.exec("CREATE TRIGGER fail_import BEFORE INSERT ON events WHEN NEW.id = 'new-two' BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(f.db.saveImportedTimetable(table(), [edited], incoming, true), /disk full/);
    assert.deepEqual(f.snapshot(), before);
    assert.deepEqual(await f.db.getTimetableHistory('a'), history);
    f.sql.exec('DROP TRIGGER fail_import');
    const imported = table();
    await f.db.saveImportedTimetable(imported, [edited], incoming, true);
    const after = f.snapshot();
    assert.deepEqual(after[2].filter(row => ['exam', 'memo', 'other-table'].includes(row.id)),
      before[2].filter(row => ['exam', 'memo', 'other-table'].includes(row.id)));
    assert.deepEqual(after[2].filter(row => row.timetableId === 'a' && row.type === 'CLASS').map(row => row.id),
      ['new-one', 'new-two']);
    assert.equal(after[1].find(row => row.id === 'math').color, subject().color);
    assert.equal(after[1].find(row => row.id === 'math').credit, 4);
    assert.equal(imported.endTime, start + 35 * day - 1, 'retained later exams remain inside the term');
    assert.equal(after[0].find(row => row.id === 'a').endTime, imported.endTime);
  } finally { f.sql.close(); }
});

test('new imports cannot leave partial records, overwrite another term, or report success after commit failure', async () => {
  const f = database();
  try {
    await seed(f.db);
    const before = f.snapshot();
    f.sql.exec("CREATE TRIGGER fail_import BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(f.db.saveImportedTimetable(table('new'), [subject('new-subject', 'new')],
      [event('new-event', EasEventType.CLASS, 'new')], false), /disk full/);
    assert.deepEqual(f.snapshot(), before);
    f.sql.exec('DROP TRIGGER fail_import');
    await assert.rejects(f.db.saveImportedTimetable(table(), [subject()], [event('bad', EasEventType.CLASS, 'b')], true),
      /Invalid timetable/);
    await assert.rejects(f.db.saveImportedTimetable(table('missing'), [], [event('new', EasEventType.EXAM, 'missing')], true),
      /Invalid timetable/);
    await assert.rejects(f.db.saveImportedTimetable(table('missing'), [subject('m', 'missing')],
      [event('new', EasEventType.CLASS, 'missing')], true), /no longer exists/);
    assert.deepEqual(f.snapshot(), before);
    f.rejectCommit();
    await assert.rejects(f.db.saveImportedTimetable(table(), [subject()], [event('new')], true), /commit failed/);
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

const baseRows = sql => sql.prepare('SELECT timetableId, name, fromTime, toTime, signature FROM import_base ' +
  'ORDER BY timetableId, fromTime, name').all().map(row => ({ ...row }));
const entry = (item, signature = 'sig') => new EasImportBaseEntry(item.name, item.from, item.to, signature);

async function seedHistory(db) {
  const first = Object.assign(event('first', EasEventType.CLASS, 'b'), { name: 'Math' });
  await db.saveImportedTimetable(table('b'), [subject('math', 'b')], [first], false, [entry(first, 'original')]);
  return first;
}

test('each course operation saves exactly one pre-change version, including multi-week edits and batch colors', async () => {
  const { db, sql } = database();
  try {
    const first = await seedHistory(db);
    const second = Object.assign(event('second', EasEventType.CLASS, 'b', 7 * day), { name: 'Math' });
    const third = Object.assign(event('third', EasEventType.CLASS, 'b', 14 * day), { name: 'Math' });
    const moved = { ...second, place: 'A302' };
    const read = () => db.getTimetableHistory('b');
    let previous = await read();
    assert.equal(previous.versions.length, 0, 'a new import has no predecessor');
    const change = async write => {
      await write();
      const next = await read();
      assert.equal(next.versions.length, previous.versions.length + 1);
      assert.ok(next.versions[0].reason && next.versions[0].createdAt > 0);
      assert.deepEqual(next.versions[0].snapshot, previous.current);
      previous = next;
    };
    await change(() => db.saveCourseOccurrences(subject('math', 'b'), [second, third], false));
    await change(() => db.replaceCourseOccurrences([second], [moved], 'b'));
    await change(() => db.deleteClassOccurrences(['second', 'third'], 'b'));
    await change(() => db.recolorSubjects('b', previous.current.subjects));
    const revised = { ...first, teacher: 'Li' };
    await change(() => db.applyTimetableMerge('b', [], [], [revised], [], [entry(revised, 'changed')]));
    await change(() => db.shiftTimetableStart('b', start, table('b').endTime, start + 7 * day));
    await change(() => db.deleteCourseWithClasses('math', 'b'));
    assert.deepEqual(previous.current.events, []);
    assert.deepEqual(previous.current.subjects, []);
    assert.deepEqual(await read(), previous, 'reading the history does not create a version');
    const saved = previous.versions[0];
    await db.restoreTimetableHistory('b', saved.id, previous.expectedCurrent);
    assert.deepEqual((await read()).current, saved.snapshot, 'deleted subject, color, shifted class and base return together');
  } finally { sql.close(); }
});

test('restore reverses a re-import and can itself be undone without rewriting exams, notes or tasks', async () => {
  const { db, sql } = database();
  try {
    await seedHistory(db);
    const before = await db.getTimetableHistory('b');
    const replacement = Object.assign(table('b'), { scheduleStructure: periods(benbuTimes) });
    const next = Object.assign(event('new', EasEventType.CLASS, 'b', day), { name: 'Math' });
    await db.saveImportedTimetable(replacement, [{ ...subject('math', 'b'), color: 0xff00aacc }], [next],
      true, [entry(next, 'replacement')]);
    await db.saveEvent(event('exam', EasEventType.EXAM, 'b'));
    await db.saveEvent(event('memo', EasEventType.OTHER, 'b'));
    await db.saveLearningTask(learningTask({ id: 'homework', timetableId: 'b' }), true);
    const independent = () => [
      sql.prepare("SELECT rowid, * FROM events WHERE type != 'CLASS' ORDER BY id").all(),
      sql.prepare('SELECT rowid, * FROM learning_task ORDER BY id').all()
    ];
    const retained = independent();
    const imported = await db.getTimetableHistory('b');
    assert.equal(imported.versions.length, 1);
    assert.deepEqual(imported.versions[0].snapshot, before.current);
    assert.deepEqual(imported.current.events.map(item => item.id), ['new']);
    await db.restoreTimetableHistory('b', imported.versions[0].id, imported.expectedCurrent);
    const restored = await db.getTimetableHistory('b');
    assert.deepEqual(restored.current, before.current);
    assert.deepEqual(restored.versions[0].snapshot, imported.current);
    assert.deepEqual(independent(), retained);
    await db.restoreTimetableHistory('b', restored.versions[0].id, restored.expectedCurrent);
    assert.deepEqual((await db.getTimetableHistory('b')).current, imported.current);
    assert.deepEqual(independent(), retained);
  } finally { sql.close(); }
});

test('history rejects stale previews and foreign versions, and a failed commit rolls back the restore and undo point', async () => {
  const f = database();
  const { db, sql } = f;
  try {
    const first = await seedHistory(db);
    await db.saveTimetable(table('other'));
    await db.deleteClassOccurrences([first.id], 'b');
    const preview = await db.getTimetableHistory('b');
    const id = preview.versions[0].id;
    const other = await db.getTimetableHistory('other');
    await assert.rejects(db.restoreTimetableHistory('other', id, other.expectedCurrent));
    await assert.rejects(db.deleteTimetableHistory('other', id));
    await db.saveCourseColor('math', 'b', 0xffaaccee);
    const afterEdit = await db.getTimetableHistory('b');
    await assert.rejects(db.restoreTimetableHistory('b', id, preview.expectedCurrent));
    assert.deepEqual(await db.getTimetableHistory('b'), afterEdit);
    const state = () => [f.snapshot(), baseRows(sql), sql.prepare('SELECT * FROM timetable_history ORDER BY id').all()];
    const before = state();
    f.rejectCommit();
    await assert.rejects(db.restoreTimetableHistory('b', id, afterEdit.expectedCurrent), /commit failed/);
    assert.deepEqual(state(), before);
  } finally { sql.close(); }
});

test('a class ID now occupied by a private event cannot be overwritten during history restore', async () => {
  const f = database();
  try {
    const first = await seedHistory(f.db);
    await f.db.deleteClassOccurrences([first.id], 'b');
    await f.db.saveEvent(event(first.id, EasEventType.OTHER, 'b'));
    const preview = await f.db.getTimetableHistory('b');
    const before = f.snapshot();
    await assert.rejects(f.db.restoreTimetableHistory('b', preview.versions[0].id, preview.expectedCurrent));
    assert.deepEqual(f.snapshot(), before);
    assert.deepEqual(await f.db.getTimetableHistory('b'), preview);
  } finally { f.sql.close(); }
});

test('switching school accounts blocks listing, restoring and deleting another account’s versions', async () => {
  const f = database();
  const { db, sql } = f;
  try {
    const item = event('first');
    await db.saveImportedTimetable(table(), [subject()], [item], false, [entry(item)]);
    await db.deleteClassOccurrences([item.id], 'a');
    const preview = await db.getTimetableHistory('a');
    const id = preview.versions[0].id;
    const before = f.snapshot();
    db.historyOwner = async () => 'school-b';
    await assert.rejects(db.getTimetableHistory('a'), error => error.message.includes(RdbHelper.HISTORY_SCOPE));
    await assert.rejects(db.restoreTimetableHistory('a', id, preview.expectedCurrent));
    await assert.rejects(db.deleteTimetableHistory('a', id));
    db.historyOwner = async () => 'school-a';
    assert.deepEqual(await db.getTimetableHistory('a'), preview);
    assert.deepEqual(f.snapshot(), before);
  } finally { sql.close(); }
});

test('reading, saving unchanged subject metadata and editing non-course events produce no versions', async () => {
  const { db, sql } = database();
  try {
    const first = await seedHistory(db);
    const original = await db.getTimetableHistory('b');
    const subject = original.current.subjects[0];
    await db.saveCourseColor(subject.id, 'b', subject.color);
    await db.saveSubjectType(subject.id, 'b', subject.type);
    await db.saveEvent(event('memo', EasEventType.OTHER, 'b'));
    await db.saveEvent(event('exam', EasEventType.EXAM, 'b'));
    await db.deleteEvent('exam');
    assert.deepEqual(await db.getTimetableHistory('b'), original);
    await db.deleteEvent(first.id);
    const after = await db.getTimetableHistory('b');
    assert.equal(after.versions.length, 1);
    assert.deepEqual(after.versions[0].snapshot, original.current);
  } finally { sql.close(); }
});

test('invalid history cannot be restored but can be removed independently of good versions', async () => {
  const { db, sql } = database();
  try {
    await seedHistory(db);
    await db.saveCourseColor('math', 'b', 0xff123456);
    await db.saveSubjectType('math', 'b', 'OPT_A');
    const good = await db.getTimetableHistory('b');
    const id = good.versions[0].id;
    sql.prepare("UPDATE timetable_history SET payload = 'invalid' WHERE id = ?").run(id);
    const mixed = await db.getTimetableHistory('b');
    assert.equal(mixed.versions[0].unreadable, true);
    assert.deepEqual(mixed.versions[1], good.versions[1]);
    const rows = () => sql.prepare('SELECT * FROM timetable_history ORDER BY id').all();
    const before = rows();
    await assert.rejects(db.restoreTimetableHistory('b', id, mixed.expectedCurrent));
    assert.deepEqual(rows(), before);
    assert.deepEqual((await db.getTimetableHistory('b')).current, mixed.current);
    await db.deleteTimetableHistory('b', id);
    assert.deepEqual((await db.getTimetableHistory('b')).versions, [good.versions[1]]);
  } finally { sql.close(); }
});

test('a reimport moving the term and changing a room commits just one undo point, including its baseline', async () => {
  const { db, sql } = database();
  try {
    const { TimetableUpdateDiff } = load('feature/timetable/data/TimetableUpdateDiff.ets');
    const first = event('first');
    await db.saveImportedTimetable(table(), [subject()], [first], false, TimetableUpdateDiff.baseOf([first]));
    const original = await db.getTimetableHistory('a');
    const next = table();
    next.startTime += 7 * day;
    next.endTime += 7 * day;
    const moved = Object.assign(event('first', EasEventType.CLASS, 'a', 7 * day), { place: 'B202' });
    const plan = { timetable: next, subjects: [subject()], events: [moved], replaceCourses: true, owner: 'school-a' };
    const run = () => EasTimetableImporter.reimport(db, plan);
    db.historyOwner = async () => 'school-b';
    await assert.rejects(run(), { message: RdbHelper.STALE_MERGE });
    db.historyOwner = async () => 'school-a';
    sql.exec("CREATE TRIGGER fail_merge BEFORE UPDATE OF place ON events BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(run(), /disk full/);
    assert.deepEqual(await db.getTimetableHistory('a'), original);
    sql.exec('DROP TRIGGER fail_merge');
    await run();
    const after = await db.getTimetableHistory('a');
    assert.equal(after.versions.length, 1);
    assert.deepEqual(after.versions[0].snapshot, original.current);
    assert.equal(after.current.events[0].from, moved.from);
    assert.equal(after.current.events[0].place, 'B202');
    await db.restoreTimetableHistory('a', after.versions[0].id, after.expectedCurrent);
    assert.deepEqual((await db.getTimetableHistory('a')).current, original.current);
  } finally { sql.close(); }
});

const physicsModules = new Map();
async function physicsFixture(db) {
  const { WeihaiPhysicsImport } = load('feature/eas/data/WeihaiPhysicsImport.ets', {}, physicsModules);
  const { WeihaiPhysicsParser } = load('feature/eas/data/WeihaiPhysicsParser.ets', {}, physicsModules);
  const { TimetableUpdateDiff } = load('feature/timetable/data/TimetableUpdateDiff.ets', {}, physicsModules);
  const term = Object.assign(table(), { code: 'WEIHAI:2026-20271', scheduleStructure: EasTimetable.getWeihaiTimeStructure() });
  const math = Object.assign(event('math-1', EasEventType.CLASS, 'a', day), { name: 'Math' });
  await db.saveImportedTimetable(term, [subject()], [math], false, TimetableUpdateDiff.baseOf([math]));
  await db.saveEvent(event('exam', EasEventType.EXAM, 'a', 14 * day));
  const prepare = (changes = {}, id = 'a', platform) => {
    const row = { scheduleId: 'l1', subjectName: '声速测量', classDate: '2026-08-31', startTime: '08:00',
      labName: 'A123', tableNo: 3, ...changes };
    const { lessons } = WeihaiPhysicsParser.parse(JSON.stringify({ status: 'ok', rows: [row] }));
    return WeihaiPhysicsImport.prepare(db, id, lessons, 'school-a', platform);
  };
  const apply = (plan, active = () => true) => WeihaiPhysicsImport.apply(db, plan, active);
  return { prepare, apply, term, math, TimetableUpdateDiff };
}

test('Weihai physics adds one undoable lesson without changing existing classes, exams or the school base', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply } = await physicsFixture(db);
    const original = await db.getTimetableHistory('a');
    const exam = await db.getEventById('exam');
    const plan = await prepare();
    assert.equal(plan.inserts.length, 1);
    assert.deepEqual(await db.getTimetableHistory('a'), original, 'preview does not write');
    await apply(plan);
    const after = await db.getTimetableHistory('a');
    assert.equal(after.versions.length, 1);
    assert.deepEqual(after.versions[0].snapshot, original.current);
    assert.deepEqual(after.current.base, original.current.base);
    assert.deepEqual(after.current.subjects.filter(s => s.id === 'math'), original.current.subjects);
    assert.deepEqual(after.current.events.filter(e => e.id === 'math-1'), original.current.events);
    assert.equal(after.current.events.length, 2);
    const lab = after.current.events.find(e => e.id !== 'math-1');
    assert.ok(after.current.subjects.some(s => s.id === lab.subjectId && s.id !== 'math'));
    assert.deepEqual([lab.from, lab.to], [new Date(2026, 7, 31, 7, 45).getTime(), new Date(2026, 7, 31, 9, 30).getTime()]);
    assert.match(lab.place, /A123.*座位 3/);
    assert.deepEqual(await db.getEventById('exam'), exam);
    await db.restoreTimetableHistory('a', after.versions[0].id, after.expectedCurrent);
    assert.deepEqual((await db.getTimetableHistory('a')).current, original.current);
    assert.deepEqual(await db.getEventById('exam'), exam);
  } finally { sql.close(); }
});

test('Weihai physics matches a rescheduled lesson by scheduleId and preserves local changes', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply } = await physicsFixture(db);
    await apply(await prepare());
    const history = await db.getTimetableHistory('a');
    const first = history.current.events.find(e => e.id !== 'math-1');
    const same = await prepare();
    assert.deepEqual([same.inserts.length, same.updates.length], [0, 0]);
    await apply(same);
    assert.deepEqual(await db.getTimetableHistory('a'), history);
    const changes = { classDate: '2026-09-02', labName: 'B206', tableNo: 8 };
    const moved = await prepare(changes);
    assert.deepEqual([moved.inserts.length, moved.updates.length], [0, 1]);
    await apply(moved);
    const saved = await db.getEventById(first.id);
    assert.equal(saved.from, first.from + 2 * day);
    assert.match(saved.place, /B206.*座位 8/);
    assert.equal((await db.getTimetableHistory('a')).current.events.length, 2);
    await db.saveEvent({ ...saved, place: '我的地点' });
    const conflict = await prepare({ ...changes, labName: 'C305' });
    assert.deepEqual([conflict.inserts.length, conflict.updates.length], [0, 0]);
    await apply(conflict);
    assert.equal((await db.getEventById(first.id)).place, '我的地点');
    await db.deleteClassOccurrences([first.id], 'a');
    await apply(await prepare(changes));
    assert.deepEqual((await db.getTimetableHistory('a')).current.events.map(e => e.id), ['math-1']);
  } finally { sql.close(); }
});

test('Weihai platforms isolate identical schedule IDs and topics, including legacy physics and history restore', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply } = await physicsFixture(db);
    const physics = await prepare();
    assert.equal(Object.hasOwn(JSON.parse(physics.subjects[0].key), 'platform'), false);
    assert.equal(physics.inserts[0].name, '大物实验 · 声速测量');
    await apply(physics);
    const names = ['大学物理实验', '计算机科学实验', '工科化学实验'];
    for (const name of names.slice(1)) {
      const plan = await prepare({}, 'a', name);
      assert.deepEqual([plan.inserts.length, plan.updates.length], [1, 0]);
      assert.equal(JSON.parse(plan.subjects[0].key).platform, name);
      assert.equal(plan.inserts[0].name, name + ' · 声速测量');
      assert.ok(plan.rows[0].conflict, 'other platforms conflict without suppressing the new reservation');
      await apply(plan);
    }
    const before = await db.getTimetableHistory('a');
    assert.deepEqual(before.versions.map(v => v.reason), ['工科化学实验导入前', '计算机科学实验导入前', '大物实验导入前']);
    assert.equal(before.current.events.length, 4);
    for (const name of names) {
      const same = await prepare({}, 'a', name);
      assert.deepEqual([same.inserts.length, same.updates.length], [0, 0]);
    }
    const changed = await prepare({ classDate: '2026-09-03', labName: 'B302' }, 'a', '计算机科学实验');
    assert.equal(changed.updates.length, 1);
    assert.equal(changed.rows[0].conflict, '');
    await apply(changed);
    const after = await db.getTimetableHistory('a');
    assert.equal(after.versions[0].reason, '计算机科学实验导入前');
    for (const original of before.current.events) {
      const saved = await db.getEventById(original.id);
      if (original.name.startsWith('计算机科学实验')) {
        assert.equal(saved.from, original.from + 3 * day);
        assert.match(saved.place, /B302/);
      } else assert.deepEqual(saved, original);
    }
    assert.deepEqual(after.current.base, before.current.base);
    await db.restoreTimetableHistory('a', after.versions[0].id, after.expectedCurrent);
    assert.equal((await db.getTimetableHistory('a')).expectedCurrent, before.expectedCurrent);
    await assert.rejects(prepare({}, 'a', '  '), /选择实验平台/);
  } finally { sql.close(); }
});

test('Weihai platform cards match only their own source even if another lesson was renamed locally', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply } = await physicsFixture(db);
    const card = { scheduleId: '' };
    const first = await prepare(card);
    await apply(first);
    const local = { ...first.inserts[0], name: '声速测量', place: '手动修改' };
    await db.saveEvent(local);
    const other = await prepare(card, 'a', '工科化学实验');
    assert.equal(other.inserts.length, 1);
    assert.equal(other.rows[0].conflict, local.name);
    await apply(other);
    const linked = await prepare({ subjectName: '工科化学实验 · 声速测量' }, 'a', '工科化学实验');
    assert.equal(linked.updates[0].id, other.inserts[0].id);
    await apply(linked);
    assert.equal((await db.getEventById(local.id)).place, '手动修改');
    assert.equal((await prepare(card)).rows[0].action, '保留本地修改');
    await db.deleteClassOccurrences([other.inserts[0].id], 'a');
    const skipped = await prepare({}, 'a', '工科化学实验');
    assert.deepEqual([skipped.inserts.length, skipped.updates.length], [0, 0]);
  } finally { sql.close(); }
});

test('Weihai physics rejects other campuses, graduates, switched accounts, inactive or stale previews', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply, math } = await physicsFixture(db);
    for (const code of ['BENBU:2026-20271', 'WEIHAI:GRAD:2026-20271']) {
      await db.saveTimetable(Object.assign(table(code), { code }));
      await assert.rejects(prepare({}, code));
    }
    const plan = await prepare();
    const original = await db.getTimetableHistory('a');
    await assert.rejects(apply(plan, () => false));
    const inserted = sql.prepare("SELECT id FROM events WHERE type = 'CLASS' AND id <> 'math-1'");
    await assert.rejects(apply(plan, () => !inserted.get()), 'leaving during the write must still roll it back');
    db.historyOwner = async () => 'school-b';
    await assert.rejects(apply(plan));
    db.historyOwner = async () => 'school-a';
    assert.deepEqual(await db.getTimetableHistory('a'), original);
    await db.saveEvent({ ...math, place: 'B305' });
    const edited = await db.getTimetableHistory('a');
    await assert.rejects(apply(plan));
    assert.deepEqual(await db.getTimetableHistory('a'), edited);
  } finally { sql.close(); }
});

test('Weihai physics rolls back its subject and undo point when inserting the class fails', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply } = await physicsFixture(db);
    const original = await db.getTimetableHistory('a');
    const plan = await prepare();
    sql.exec("CREATE TRIGGER fail_lab BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(apply(plan), /disk full/);
    assert.deepEqual(await db.getTimetableHistory('a'), original);
  } finally { sql.close(); }
});

test('Weihai physics survives both the school three-way merge and a full replacement of ordinary courses', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply, term, math, TimetableUpdateDiff } = await physicsFixture(db);
    await apply(await prepare());
    const lab = (await db.getTimetableHistory('a')).current.events.find(e => e.id !== math.id);
    const computer = await prepare({}, 'a', '计算机科学实验');
    await apply(computer);
    const second = await db.getEventById(computer.inserts[0].id);
    const revised = { ...math, place: 'C305' };
    await EasTimetableImporter.reimport(db, { timetable: term, subjects: [subject()], events: [revised],
      replaceCourses: true, owner: 'school-a' });
    assert.equal((await db.getEventById(math.id)).place, 'C305');
    assert.deepEqual(await db.getEventById(lab.id), lab);
    assert.deepEqual(await db.getEventById(second.id), second);
    const next = { ...revised, id: 'math-2', place: 'D410' };
    await db.saveImportedTimetable(term, [subject()], [next], true, TimetableUpdateDiff.baseOf([next]));
    assert.equal(await db.getEventById(math.id), undefined);
    assert.equal((await db.getEventById(next.id)).place, 'D410');
    assert.deepEqual(await db.getEventById(lab.id), lab);
    assert.deepEqual(await db.getEventById(second.id), second);
    assert.ok((await db.getSubjectsOfTimetable('a')).some(s => s.id === lab.subjectId));
    assert.deepEqual(baseRows(sql).map(row => row.name), ['Math']);
  } finally { sql.close(); }
});

test('Weihai physics keeps absolute reservations across term moves and blocks cross-account reimports', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply, term, math, TimetableUpdateDiff } = await physicsFixture(db);
    await apply(await prepare({ classDate: '2026-09-10' }));
    const first = (await db.getEventsOfTimetable('a')).find(e => e.place.includes('座位'));
    const changed = { ...term, startTime: term.startTime + 7 * day, endTime: term.endTime + 7 * day };
    const revised = { ...math, from: math.from + 7 * day, to: math.to + 7 * day, place: 'J201' };
    await EasTimetableImporter.reimport(db, { timetable: changed, subjects: [subject()],
      events: [revised], owner: 'school-a', replaceCourses: true });
    assert.equal((await db.getEventById(math.id)).from, revised.from);
    assert.deepEqual(await db.getEventById(first.id), first);
    const before = await db.getTimetableHistory('a');
    db.historyOwner = async () => 'school-b';
    await assert.rejects(db.saveImportedTimetable(changed, [subject()], [{ ...revised, id: 'new' }], true,
      TimetableUpdateDiff.baseOf([revised]), undefined, 'school-b'), { message: RdbHelper.HISTORY_SCOPE });
    db.historyOwner = async () => 'school-a';
    assert.deepEqual(await db.getTimetableHistory('a'), before);
  } finally { sql.close(); }
});

test('Weihai physics reconciles fallback cards with later schedule IDs and previews conflicts', async () => {
  const { db, sql } = database();
  try {
    const { prepare, apply } = await physicsFixture(db);
    const when = { classDate: '2026-09-01' };
    const card = await prepare({ ...when, scheduleId: '' });
    assert.equal(card.rows[0].conflict, 'Math');
    await apply(card);
    const official = await prepare(when);
    assert.equal(official.inserts.length, 0);
    await apply(official);
    await apply(await prepare({ classDate: '2026-09-02', tableNo: 10 }));
    const labs = (await db.getEventsOfTimetable('a')).filter(e => e.place.includes('座位'));
    assert.equal(labs.length, 1);
    assert.equal(labs[0].id, card.inserts[0].id);
    assert.match(labs[0].place, /座位 10/);
    await assert.rejects(prepare({ classDate: '2027-04-01' }));
    await assert.rejects(prepare({ classDate: '2026-09-21', eduWeek: 7 }));
    await apply(await prepare({ classDate: '2026-09-21', eduWeek: 4 }));
    assert.equal((await db.getTimetableById('a')).endTime, start + 28 * day - 1);
  } finally { sql.close(); }
});

test('only the 20 newest versions survive, and manual and cascade deletion leave the right history', async () => {
  const { db, sql } = database();
  try {
    await seedHistory(db);
    const colors = Array.from({ length: 23 }, (_, i) => 0xff000000 + i);
    for (const color of colors) await db.saveCourseColor('math', 'b', color);
    const recent = await db.getTimetableHistory('b');
    assert.deepEqual(recent.versions.map(v => v.snapshot.subjects[0].color), colors.slice(-21, -1).reverse());
    const removed = recent.versions[2].id;
    await db.deleteTimetableHistory('b', removed);
    const remaining = await db.getTimetableHistory('b');
    assert.deepEqual(remaining.versions, recent.versions.filter(v => v.id !== removed));
    await assert.rejects(db.restoreTimetableHistory('b', removed, remaining.expectedCurrent));
    await db.deleteTimetablesCascade(['b']);
    assert.equal(sql.prepare('SELECT count(*) AS n FROM timetable_history').get().n, 0);
    assert.equal(sql.prepare('SELECT count(*) AS n FROM timetable_owner').get().n, 0);
  } finally { sql.close(); }
});

test('Shenzhen future import never falls back to preview or modifies a previously synced term until published', async t => {
  const f = database();
  t.mock.method(Date, 'now', () => new Date(2026, 11, 25).getTime());
  const spring = new Date(2027, 1, 22).getTime();
  const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '2', termName: '春季', isCurrent: true });
  const session = Object.assign(new EasSession(), { campus: EasCampus.SHENZHEN, stuId: 'student' });
  session.webCookies.set('SESSION', 'fixture');
  let selections = 0;
  let official = [];
  class Provider {
    importWarnings = [];
    async getAllTerms() { return [term]; }
    async getTimetableOfTerm() { return official; }
    async getShenzhenSelection() { selections++; throw Error('unexpected preview lookup'); }
  }
  const { EasTimetableImporter: importer } = load('feature/eas/EasTimetableImporter.ets', {
    '../../common/db/RdbHelper': { RdbHelper: { getInstance: () => f.db } },
    '../timetable/data/TimetableHistoryAccount': { TimetableHistoryAccount: {
      isSchool: code => code.startsWith('SHENZHEN:'),
      key: async active => { assert.equal(active.stuId, 'student'); return 'school-a'; }
    } },
    './EasSessionStore': { EasSessionStore: { getInstance: () => ({
      init: async () => {}, loadPreferred: async () => session, load: async () => session
    }) } },
    './EasDataProvider': { EasDataProvider: Provider }
  });
  const schedule = [EasTimePeriodInDay.ofHour(8, 15, 9, 0)];
  const run = (item = term, date = spring, interactive = true) =>
    importer.importCurrent({}, item, date, schedule, undefined, undefined, undefined, interactive);
  try {
    assert.equal((await run(term, spring, false)).success, false);
    assert.equal((await run(term, start)).message, '课表为空，未导入');
    assert.equal((await importer.importCurrent({}, undefined, spring, schedule)).success, false);
    assert.equal(selections, 0);
    const unavailable = await run();
    assert.equal(unavailable.success, false);
    assert.equal(unavailable.message, '课表为空，未导入。可在“更多”里的“选课”查看已选课程');
    assert.equal(selections, 0);
    assert.equal((await f.db.getTimetables()).length, 0);
    const { ShenzhenSelectionPreview } = load('feature/eas/data/ShenzhenSelectionPreview.ets');
    const { ShenzhenSelectionSync } = load('feature/eas/data/ShenzhenSelectionSync.ets');
    await f.db.saveTimetable(Object.assign(table(), { code: 'SHENZHEN:2026-20271' }));
    const preview = ShenzhenSelectionPreview.build([{ key: 'math', name: 'Math', code: 'M', teacher: 'Teacher',
      credits: 3, lines: ['1-3周,星期一第1节 A101'] }], spring, schedule);
    const sync = () => ShenzhenSelectionSync.append(f.db, 'a', term, preview, () => true);
    await sync();
    const synced = await f.db.getTimetableByEasCode('SHENZHEN:2026-20272');
    const id = synced.id;
    assert.equal(synced.startTime, spring);
    const rows = (await f.db.getEventsOfTimetable(id)).sort((a, b) => a.from - b.from);
    assert.equal(rows[0].from, spring + (8 * 60 + 15) * 60000);
    await f.db.deleteEvent(rows[0].id);
    rows[1].place = 'manual';
    await f.db.saveEvent(rows[1]);
    const before = f.snapshot();
    assert.equal((await run()).message, unavailable.message);
    assert.deepEqual(f.snapshot(), before);
    await sync();
    assert.equal(await importer.checkForUpdate({}, synced, 0), undefined);
    assert.deepEqual(f.snapshot(), before);
    assert.equal(selections, 0);
    official = [Object.assign(new EasCourseItem(), { name: 'Math', code: 'M', teacher: 'Teacher', classroom: 'A102',
      weekNumbers: [1, 2, 3, 4], dayOfWeek: 1, beginSection: 1, sectionCount: 1 })];
    const published = await run();
    assert.equal(published.success, true, published.message);
    assert.equal(published.timetable.id, id);
    assert.equal(selections, 0);
    assert.deepEqual((await f.db.getEventsOfTimetable(id)).sort((a, b) => a.from - b.from).map(e => e.place),
      ['manual', 'A102', 'A102']);
  } finally { f.sql.close(); }
});

test('moving a legacy preview to its own term is atomic, preserves linked tasks and can be repeated', async () => {
  const f = database();
  const { ShenzhenSelectionPreview } = load('feature/eas/data/ShenzhenSelectionPreview.ets');
  const { ShenzhenSelectionSync } = load('feature/eas/data/ShenzhenSelectionSync.ets');
  const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '2', termName: '春季' });
  const spring = new Date(2027, 1, 22).getTime();
  const preview = ShenzhenSelectionPreview.build([{ key: 'old', name: 'Math', teacher: '', code: 'M', credits: 3,
    lines: ['1-2周,星期一第1节 A101'] }], spring, []);
  const sync = () => ShenzhenSelectionSync.append(f.db, 'a', term, preview, () => true);
  try {
    await f.db.saveTimetable(Object.assign(table(), { code: 'SHENZHEN:2026-20271', endTime: spring + 7 * day - 1 }));
    await f.db.saveSubject(Object.assign(subject(), { key: 'SZ-SELECT:2026-20272:old' }));
    await f.db.saveSubject(subject('autumn'));
    await f.db.saveEvent(Object.assign(event('keep'), { subjectId: 'autumn' }));
    await f.db.saveEvent(Object.assign(new EasEventItem(), preview.events[0], { id: 'legacy', timetableId: 'a', subjectId: 'math',
      place: 'manual' }));
    await f.db.saveLearningTask(learningTask({ id: 'task' }), true);
    const before = f.snapshot();
    f.sql.exec("CREATE TRIGGER fail_sync BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(sync(), /disk full/);
    assert.deepEqual(f.snapshot(), before);
    assert.equal((await f.db.getLearningTasks())[0].timetableId, 'a');
    f.sql.exec('DROP TRIGGER fail_sync');
    await sync();
    const springTable = await f.db.getTimetableByEasCode('SHENZHEN:2026-20272');
    assert.equal((await f.db.getTimetableById('a')).endTime, start + 7 * day - 1);
    assert.equal((await f.db.getLearningTasks())[0].timetableId, springTable.id);
    assert.equal((await f.db.getSubjectsOfTimetable(springTable.id))[0].color, subject().color);
    assert.equal((await f.db.getEventById('legacy')).place, 'manual');
    assert.equal((await f.db.getEventsOfTimetable(springTable.id)).length, 2);
    const after = f.snapshot();
    await sync();
    assert.deepEqual(f.snapshot(), after);
  } finally { f.sql.close(); }
});

test('merge updates write only the listed classes and roll back as a whole', async () => {
  const f = database();
  try {
    await seed(f.db);
    await f.db.saveImportBase('a', [entry(event('old-one')), entry(event('old-two', EasEventType.CLASS, 'a', day))]);
    await f.db.saveImportBase('b', [entry(event('other-table', EasEventType.CLASS, 'b'))]);
    const before = f.snapshot();
    const baseBefore = baseRows(f.sql);
    const inserted = Object.assign(event('new-one', EasEventType.CLASS, 'a', 30 * day), { subjectId: 'chem' });
    const updated = Object.assign(event('old-one'), { place: 'B202', teacher: 'New teacher' });
    const removed = event('old-two', EasEventType.CLASS, 'a', day);
    const nextBase = [entry(updated, 'next'), entry(inserted, 'next')];
    const apply = () => f.db.applyTimetableMerge('a', [Object.assign(subject('chem'), { name: 'Chemistry' })],
      [inserted], [updated], [removed], nextBase);
    f.sql.exec("CREATE TRIGGER fail_base BEFORE INSERT ON import_base WHEN NEW.signature = 'next' " +
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(apply(), /disk full/);
    assert.deepEqual(f.snapshot(), before);
    assert.deepEqual(baseRows(f.sql), baseBefore);
    f.sql.exec('DROP TRIGGER fail_base');
    await apply();
    const after = f.snapshot();
    const rowOf = id => after[2].find(row => row.id === id);
    assert.equal(rowOf('old-one').place, 'B202');
    assert.equal(rowOf('old-one').rowid, before[2].find(row => row.id === 'old-one').rowid, 'updated in place');
    assert.equal(rowOf('old-two'), undefined);
    assert.ok(rowOf('new-one'));
    for (const id of ['exam', 'memo', 'other-table']) {
      assert.deepEqual(rowOf(id), before[2].find(row => row.id === id));
    }
    assert.deepEqual(after[1].map(row => row.id), ['chem', 'math', 'other-subject']);
    assert.equal(after[1].find(row => row.id === 'math').color, subject().color, 'existing subjects keep user settings');
    assert.equal(after[0].find(row => row.id === 'a').endTime, start + 35 * day - 1, 'a later class extends the term');
    assert.deepEqual(baseRows(f.sql).filter(row => row.timetableId === 'a').map(row => row.signature), ['next', 'next']);
    assert.deepEqual(baseRows(f.sql).filter(row => row.timetableId === 'b'), baseBefore.filter(row => row.timetableId === 'b'));
    await assert.rejects(f.db.applyTimetableMerge('a', [], [event('exam-like', EasEventType.EXAM)], [], [], []),
      /Invalid timetable merge/);
    await assert.rejects(f.db.applyTimetableMerge('missing', [], [], [], [], []), /no longer exists/);
  } finally { f.sql.close(); }
});

test('a merge planned before later local edits is rejected without writing anything', async () => {
  const f = database();
  try {
    await seed(f.db);
    const snapshot = (await f.db.getEventsOfTimetable('a')).filter(item => item.type === EasEventType.CLASS);
    const updated = Object.assign(event('old-one'), { place: 'B202' });
    f.sql.exec("UPDATE events SET place = 'Mine' WHERE id = 'old-two'");
    const before = f.snapshot();
    await assert.rejects(f.db.applyTimetableMerge('a', [], [], [updated], [], [], snapshot), /changed since the update check/);
    assert.deepEqual(f.snapshot(), before);
    const fresh = (await f.db.getEventsOfTimetable('a')).filter(item => item.type === EasEventType.CLASS);
    await f.db.applyTimetableMerge('a', [], [], [updated], [], [], fresh);
    assert.equal(f.snapshot()[2].find(row => row.id === 'old-one').place, 'B202');
  } finally { f.sql.close(); }
});

test('自动新增课程落库前重新核对作息及刚加入的考试和日程', async () => {
  const f = database();
  try {
    await seed(f.db);
    const expectedTable = await f.db.getTimetableById('a', true);
    const classes = (await f.db.getEventsOfTimetable('a', true)).filter(row => row.type === EasEventType.CLASS);
    const apply = (offset, expected = expectedTable) => f.db.applyTimetableMerge('a', [],
      [event('auto', EasEventType.CLASS, 'a', offset)], [], [], [], classes, undefined,
      { expectedTable: expected, requireFreeTime: true });
    await f.db.saveEvent(event('just-added', EasEventType.OTHER, 'a', 3 * day));
    const before = f.snapshot();
    await assert.rejects(apply(3 * day), /changed since the update check/);
    await assert.rejects(apply(28 * day), /changed since the update check/);
    await assert.rejects(apply(4 * day, { ...expectedTable, scheduleStructure: [] }), /changed since the update check/);
    await assert.rejects(apply(4 * day, { ...expectedTable, startTime: start + day }), /changed since the update check/);
    assert.deepEqual(f.snapshot(), before);
    await apply(3 * day + 2 * 3600000);
    assert.ok(f.snapshot()[2].some(row => row.id === 'auto'), '前一个日程刚结束即可加入');
  } finally { f.sql.close(); }
});

test('single event saves extend the term to reach a later exam', async () => {
  const f = database();
  try {
    await f.db.saveTimetable(table());
    await f.db.saveEvent(event('final', EasEventType.EXAM, 'a', 40 * day));
    assert.equal(f.snapshot()[0].find(row => row.id === 'a').endTime, start + 42 * day - 1);
    await f.db.updateEvent(event('final', EasEventType.EXAM, 'a', 50 * day));
    assert.equal(f.snapshot()[0].find(row => row.id === 'a').endTime, start + 56 * day - 1);
  } finally { f.sql.close(); }
});

function personalEvent(id, offset = 0) {
  return Object.assign(new EasEventItem(), { id, type: EasEventType.OTHER, name: '一起自习', place: 'A101',
    timetableId: 'a', from: start + offset + 8 * 3600000, to: start + offset + 10 * 3600000 });
}

test('personal events require valid times and a live timetable, and cannot create classes or overwrite IDs', async t => {
  t.mock.method(Date, 'now', () => start - day);
  const f = database();
  try {
    await f.db.saveTimetable(table());
    const item = personalEvent('study');
    await f.db.addPersonalEvent(item);
    const before = f.snapshot();
    for (const change of [{ type: EasEventType.CLASS }, { type: EasEventType.EXAM }, { type: EasEventType.TAG },
      { name: '  ' }, { timetableId: '' }, { from: NaN }, { to: item.to + 0.5 }, { from: item.to },
      { to: item.from - 1 }, { from: start - 2 * day, to: start - day }]) {
      await assert.rejects(f.db.addPersonalEvent({ ...item, ...change }), /有效的日程时间/);
    }
    await assert.rejects(f.db.addPersonalEvent({ ...item, timetableId: 'missing' }), /课表和日期/);
    await assert.rejects(f.db.addPersonalEvent({ ...item, from: start - 1 }), /课表和日期/);
    await assert.rejects(f.db.addPersonalEvent(personalEvent('study', day)), /UNIQUE/);
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

test('personal event writes recheck overlaps but allow touching endpoints, tags and independent timetables', async t => {
  t.mock.method(Date, 'now', () => start);
  const f = database();
  try {
    await f.db.saveTimetable(table());
    await f.db.saveTimetable(table('b'));
    const item = personalEvent('study');
    await f.db.saveEvent(event('tag', EasEventType.TAG));
    await f.db.saveEvent(event('other', EasEventType.CLASS, 'b'));
    await f.db.saveEvent(event('class', EasEventType.CLASS, 'a', -2 * 3600000));
    await f.db.saveEvent(event('exam', EasEventType.EXAM, 'a', 2 * 3600000));
    const history = await f.db.getTimetableHistory('a');
    await assert.rejects(f.db.addPersonalEvent({ ...item, from: item.from - 1 }), /“class”时间重叠/);
    await assert.rejects(f.db.addPersonalEvent({ ...item, to: item.to + 1 }), /“exam”时间重叠/);
    await f.db.addPersonalEvent(item);
    await assert.rejects(f.db.addPersonalEvent(personalEvent('again')), /“一起自习”时间重叠/);
    assert.equal(await f.db.getEventById('again', true), undefined);
    assert.deepEqual({ ...await f.db.getEventById(item.id, true) }, { ...item });
    assert.deepEqual(await f.db.getTimetableHistory('a'), history);
  } finally { f.sql.close(); }
});

test('a personal event and any term extension commit or roll back together', async t => {
  t.mock.method(Date, 'now', () => start);
  const f = database();
  try {
    await f.db.saveTimetable(table());
    await f.db.addPersonalEvent(personalEvent('study', 23 * day));
    assert.equal((await f.db.getTimetableById('a', true)).endTime, start + 28 * day - 1);
    const before = f.snapshot();
    f.rejectCommit();
    await assert.rejects(f.db.addPersonalEvent(personalEvent('later', 31 * day)), /commit failed/);
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

test('conditional event deletion rejects edited, replaced or already removed reservations', async () => {
  const f = database();
  try {
    await f.db.saveTimetable(table());
    const item = personalEvent('library-booking-notify-one');
    await f.db.saveEvent(item);
    const expected = await f.db.getEventById(item.id, true);
    const before = f.snapshot();
    for (const change of [{ id: 'other' }, { timetableId: 'b' }, { type: EasEventType.CLASS },
      { name: 'edited' }, { place: 'A102' }, { from: item.from + 1 }, { to: item.to - 1 },
      { teacher: 'teacher' }, { subjectId: 'math' }]) {
      await assert.rejects(f.db.deleteEvent(item.id, { ...expected, ...change }), /日程已变更/);
      assert.deepEqual(f.snapshot(), before);
    }
    await f.db.deleteEvent(item.id, expected);
    assert.equal(await f.db.getEventById(item.id, true), undefined);
    await assert.rejects(f.db.deleteEvent(item.id, expected), /日程已变更/);
    assert.deepEqual((await f.db.getTimetableHistory('a')).versions, []);
  } finally { f.sql.close(); }
});

test('personal reminders include only future opted-in events, sorted by start, with strict reads', async () => {
  const f = database();
  try {
    await f.db.saveTimetable(table());
    const now = personalEvent('now').from;
    const prefix = 'library-booking-notify-';
    for (const item of [personalEvent(prefix + 'later', day), personalEvent(prefix + 'started', -1),
      personalEvent(prefix + 'now'), personalEvent('library-booking-silent-one', 1),
      personalEvent('other-' + prefix + 'one', 1), event(prefix + 'exam', EasEventType.EXAM, 'a', day),
      personalEvent(prefix + 'next', 1)]) await f.db.saveEvent(item);
    const study = personalEvent('study-with-reminder', 2000);
    study.personalReminderMinutes = 30;
    await f.db.saveEvent(study);
    assert.equal((await f.db.getEventById(study.id)).personalReminderMinutes, 30);
    assert.deepEqual((await f.db.getUpcomingPersonalReminders(now)).map(item => item.id),
      [prefix + 'next', study.id, prefix + 'later']);
    study.personalReminderMinutes = -1;
    await f.db.updateEvent(study);
    assert.deepEqual((await f.db.getUpcomingPersonalReminders(now)).map(item => item.id),
      [prefix + 'next', prefix + 'later']);
    assert.deepEqual(await f.db.getUpcomingPersonalReminders(now + day), []);
    f.db.store.query = async () => { throw Error('read unavailable'); };
    await assert.rejects(f.db.getUpcomingPersonalReminders(now), /read unavailable/);
  } finally { f.sql.close(); }
});

test('recognized exams check the course again, support review links and deduplicate official results in both directions', async t => {
  t.mock.method(Date, 'now', () => start - day);
  const f = database();
  try {
    await f.db.saveTimetable(table());
    await f.db.saveSubject(subject());
    const item = Object.assign(event('scan', EasEventType.EXAM, 'a', 4 * day), { name: 'Math' });
    for (const change of [{ type: EasEventType.OTHER }, { from: NaN }, { to: item.from }, { name: '' },
      { examSource: 'official' }, { to: item.to + day }]) {
      await assert.rejects(f.db.addRecognizedExam({ ...item, ...change }), /请核对考试/);
    }
    await assert.rejects(f.db.addRecognizedExam({ ...item, timetableId: 'removed' }), /课表和日期/);
    await assert.rejects(f.db.addRecognizedExam({ ...item, subjectId: 'removed' }), /课程已变化/);
    await f.db.addRecognizedExam(item);
    await assert.rejects(f.db.addRecognizedExam({ ...item, id: 'again', place: 'B302' }), /考试已在/);
    const review = Object.assign(new LearningTask(), { kind: 'REVIEW', title: '考前复习', examId: item.id, timetableId: 'a' });
    await f.db.saveLearningTask(review, true);
    const source = 'BENBU:2026-20271/';
    const official = { ...item, id: 'official', subjectId: '', name: 'Ｍａｔｈ ', examSource: source + 'math' };
    const later = { ...official, id: 'later', from: item.from + day, to: item.to + day };
    await f.db.syncExamEvents('a', source, [official, later], [], true);
    assert.deepEqual((await f.db.getUpcomingExams(start)).map(row => row.id).sort(), ['later', 'scan']);
    const linked = (await f.db.getLearningTasks(false)).find(task => task.id === review.id);
    assert.deepEqual([linked.examId, linked.examName, linked.examAt], [item.id, 'Math', item.from]);
    await assert.rejects(f.db.addRecognizedExam({ ...item, id: 'another', from: later.from, to: later.to }), /考试已在/);
    const before = f.snapshot();
    f.rejectCommit();
    await assert.rejects(f.db.addRecognizedExam({ ...item, id: 'failed', from: item.from + 30 * day,
      to: item.to + 30 * day }), /commit failed/);
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

test('exam sync updates rescheduled records, removes cancelled exams and keeps manual events and other scopes', async () => {
  const f = database();
  try {
    const source = 'BENBU:2026-20271/';
    const synced = (id, name, offset, examSource = source + name) =>
      Object.assign(event(id, EasEventType.EXAM, 'a', offset * day), { name, examSource });
    await seed(f.db);
    const math = synced('math-original', '数学', 24);
    const cancelled = synced('cancelled', '取消的考试', 25);
    const pending = synced('pending', '待定的考试', 26);
    const other = synced('different-term', '其他学期', 27, 'BENBU:2025-20261/Math');
    await f.db.syncExamEvents('a', source, [math, cancelled, pending], [], true);
    await f.db.saveEvent(other);
    await f.db.saveExamColor(math.id, 'a', 0xff112233);
    const moved = synced('math-new', math.name, 29);
    moved.place = 'B201';
    const added = synced('new', '新考试', 40);
    await f.db.syncExamEvents('a', source, [moved, added, added], [pending.examSource], false);
    assert.ok(await f.db.getEventById(cancelled.id), 'partial query cannot clear unobserved records');
    await f.db.syncExamEvents('a', source, [moved, added, added], [pending.examSource], true);
    const revised = await f.db.getEventById(math.id);
    assert.equal(revised.from, moved.from);
    assert.equal(revised.place, 'B201');
    assert.equal(revised.color, 0xff112233);
    assert.equal(await f.db.getEventById(moved.id), undefined);
    assert.equal(await f.db.getEventById(cancelled.id), undefined);
    assert.ok(await f.db.getEventById(pending.id));
    assert.ok(await f.db.getEventById(other.id));
    assert.ok(await f.db.getEventById('exam'));
    assert.ok(await f.db.getEventById('old-one'));
    assert.ok(await f.db.getEventById('other-table'));
    assert.ok((await f.db.getTimetableById('a')).endTime >= added.to);
  } finally {
    f.sql.close();
  }
});

test('exam sync updates identifiable older imports and rolls back if any replacement fails', async () => {
  const f = database();
  try {
    await seed(f.db);
    const source = 'BENBU:2026-20271/';
    const older = Object.assign(event('legacy-exam', EasEventType.EXAM, 'a', 18 * day), {
      name: '线性代数', teacher: '期末', color: 0xffb24b63, subjectId: '', fromNumber: 0, lastNumber: 0
    });
    await f.db.saveEvent(older);
    const moved = Object.assign(new EasEventItem(), older, {
      id: 'new-exam', examSource: source + JSON.stringify([older.name, older.teacher]),
      from: older.from + day, to: older.to + day
    });
    const snapshot = f.snapshot();
    const collision = Object.assign(new EasEventItem(), moved, { id: 'old-one', name: 'Other', examSource: source + 'Other' });
    await assert.rejects(f.db.syncExamEvents('a', source, [moved, collision], [], true), /UNIQUE/);
    assert.deepEqual(f.snapshot(), snapshot, 'a failed insert rolls back the earlier reschedule');
    await f.db.syncExamEvents('a', source, [moved], [], true);
    assert.equal((await f.db.getEventById(older.id)).from, moved.from);
    assert.equal((await f.db.getEventById(older.id)).examSource, moved.examSource);
    assert.equal(await f.db.getEventById(moved.id), undefined);
    await f.db.syncExamEvents('a', source, [], [], true);
    assert.equal(await f.db.getEventById(older.id), undefined);
    assert.ok(await f.db.getEventById('exam'));
  } finally {
    f.sql.close();
  }
});

test('imports record the school base, and deleting or shifting a term keeps its base in step', async () => {
  const f = database();
  try {
    await seed(f.db);
    const incoming = [event('new-one'), event('new-two', EasEventType.CLASS, 'a', 7 * day)];
    await f.db.saveImportedTimetable(table(), [subject()], incoming, true, incoming.map(item => entry(item)));
    await f.db.saveImportBase('b', [entry(event('other-table', EasEventType.CLASS, 'b'))]);
    assert.deepEqual((await f.db.getImportBase('a')).map(item => item.name), ['new-one', 'new-two']);

    // A one-week shift moves every row onto the old slot of the next one; no row may collide midway.
    const old = table();
    const term = f.sql.prepare("SELECT startTime, endTime FROM timetable WHERE id='a'").get();
    await f.db.shiftTimetableStart('a', term.startTime, term.endTime, EasTimetable.mondayMsOf(old.startTime) + 7 * day);
    const shifted = await f.db.getImportBase('a');
    assert.deepEqual(shifted.map(item => item.from), incoming.map(item => item.from + 7 * day));
    const events = f.snapshot()[2].filter(row => row.id.startsWith('new-'));
    assert.deepEqual(events.map(row => row.fromTime), shifted.map(item => item.from), 'base and classes stay aligned');

    await f.db.deleteTimetablesCascade(['a']);
    assert.deepEqual(await f.db.getImportBase('a'), []);
    assert.equal((await f.db.getImportBase('b')).length, 1);
  } finally { f.sql.close(); }
});

test('start date changes move classes only, roll back partial shifts and reject stale editor dates', async () => {
  const f = database();
  try {
    await seed(f.db);
    const before = f.snapshot();
    const old = f.sql.prepare("SELECT startTime, endTime FROM timetable WHERE id='a'").get();
    const next = start + 7 * day;
    f.sql.exec("CREATE TRIGGER fail_shift BEFORE UPDATE ON events WHEN OLD.id='old-two' BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(f.db.shiftTimetableStart('a', old.startTime, old.endTime, next), /disk full/);
    assert.deepEqual(f.snapshot(), before);
    f.sql.exec('DROP TRIGGER fail_shift');
    await f.db.shiftTimetableStart('a', old.startTime, old.endTime, next);
    const shifted = f.snapshot();
    assert.equal(shifted[0].find(row => row.id === 'a').startTime, next);
    for (const row of shifted[2]) {
      const original = before[2].find(item => item.id === row.id);
      const moved = row.timetableId === 'a' && row.type === EasEventType.CLASS ? 7 * day : 0;
      assert.deepEqual({ ...row }, { ...original, fromTime: original.fromTime + moved, toTime: original.toTime + moved });
    }
    assert.equal(shifted[2].find(row => row.id === 'exam').fromTime, before[2].find(row => row.id === 'exam').fromTime,
      'exams keep their school dates');
    await assert.rejects(f.db.shiftTimetableStart('a', old.startTime, old.endTime, next + 7 * day), /reload/);
    assert.deepEqual(f.snapshot(), shifted);
  } finally { f.sql.close(); }
});

test('a failed local read cannot turn reimport into a silent full replacement', async () => {
  const f = database();
  try {
    await seed(f.db);
    const before = f.snapshot();
    const plan = { timetable: table(), subjects: [], events: [event('remote')], replaceCourses: true };
    const query = f.db.store.query;
    f.db.store.query = async (pred, ...args) => {
      if (pred.table === 'events') throw Error('read interrupted');
      return query(pred, ...args);
    };
    await assert.rejects(EasTimetableImporter.reimport(f.db, plan), /read interrupted/);
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

test('replacement aborts when another edit arrives while confirmation is open', async () => {
  const f = database();
  try {
    await seed(f.db);
    const plan = { timetable: table(), subjects: [], events: [event('remote')], replaceCourses: true };
    await assert.rejects(EasTimetableImporter.reimport(f.db, plan, {
      replaceAll: async () => { await f.db.saveEvent(event('new-local')); return true; }
    }), {message: RdbHelper.STALE_MERGE});
    assert.ok(await f.db.getEventById('new-local'));
    assert.ok(await f.db.getEventById('old-one'));
    assert.equal(await f.db.getEventById('remote'), undefined);
  } finally { f.sql.close(); }
});

test('a deliberately cleared term stays empty when the same official schedule is reimported', async () => {
  const f = database();
  try {
    await f.db.saveTimetable(table());
    const t = await f.db.getTimetableById('a');
    const { TimetableUpdateDiff } = load('feature/timetable/data/TimetableUpdateDiff.ets');
    const events = [event('old-one')];
    await f.db.saveImportBase('a', TimetableUpdateDiff.baseOf(events));
    await EasTimetableImporter.reimport(f.db, {timetable:t, subjects:[], events, replaceCourses:true});
    assert.deepEqual(await f.db.getEventsOfTimetable('a'), []);
  } finally { f.sql.close(); }
});

test('a failed experiment source cannot remove previously imported classes', async () => {
  const f = database();
  try {
    await seed(f.db);
    const t = await f.db.getTimetableById('a');
    const { TimetableUpdateDiff } = load('feature/timetable/data/TimetableUpdateDiff.ets');
    await f.db.saveImportBase('a', TimetableUpdateDiff.baseOf(await f.db.getEventsOfTimetable('a')));
    const plan = { timetable: t, subjects: [], events: [event('old-one'),event('extra')], replaceCourses: true };
    await EasTimetableImporter.reimport(f.db, plan, undefined, true);
    assert.ok(await f.db.getEventById('old-two'));
    assert.ok(await f.db.getEventById('extra'));
    assert.equal((await f.db.getImportBase('a')).length, 3);
    const before = f.snapshot();
    plan.timetable.startTime += 7 * day;
    await assert.rejects(EasTimetableImporter.reimport(f.db, plan, undefined, true), /未完整/);
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

test('selection additions remember deleted occurrences and ignore stale queued writes', async () => {
  const f = database();
  const { ShenzhenSelectionPreview } = load('feature/eas/data/ShenzhenSelectionPreview.ets');
  const { ShenzhenSelectionSync } = load('feature/eas/data/ShenzhenSelectionSync.ets');
  const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '2', termName: '春季' });
  const spring = new Date(2027, 1, 22).getTime();
  let active = true;
  const sync = weeks => ShenzhenSelectionSync.append(f.db, 'a', term, ShenzhenSelectionPreview.build([
    { key:'math', name:'Math', code:'M', teacher:'Teacher', credits:3, lines:['1-' + weeks + '周,星期一第1节 A101'] }
  ], spring, []), () => active);
  try {
    await f.db.saveTimetable(Object.assign(table(), { code: 'SHENZHEN:2026-20271' }));
    await sync(2);
    await sync(3);
    const id = (await f.db.getTimetableByEasCode('SHENZHEN:2026-20272')).id;
    const latest = (await f.db.getEventsOfTimetable(id)).sort((a,b) => b.from-a.from)[0];
    await f.db.deleteEvent(latest.id);
    await sync(3);
    assert.equal((await f.db.getEventsOfTimetable(id)).length, 2);
    assert.equal((await f.db.getImportBase(id)).length, 3);
    const begin = f.db.store.createTransaction;
    f.db.store.createTransaction = async () => {
      await f.ops.update({place: 'changed locally'}, new Predicates('events').equalTo('timetableId', id));
      return begin();
    };
    await assert.rejects(sync(4), {message: RdbHelper.STALE_MERGE});
    const before = f.snapshot();
    assert.equal((await f.db.getEventsOfTimetable(id)).length, 2);
    f.db.store.createTransaction = async () => { active = false; return begin(); };
    await assert.rejects(sync(4));
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

test('invalid academic courses leave existing data intact and duplicate teaching rows merge before committing', async () => {
  const f = database();
  try {
    await seed(f.db);
    const session = Object.assign(new EasSession(), { campus: EasCampus.BENBU });
    const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '1', yearName: '2026-2027', termName: 'Autumn' });
    const course = () => Object.assign(new EasCourseItem(), {
      name: 'Math', dayOfWeek: 1, beginSection: 1, sectionCount: 2, weekNumbers: [1, 2], teacher: 'Teacher A', classroom: 'A101'
    });
    const before = f.snapshot();
    for (const override of [{ dayOfWeek: 8 }, { beginSection: 99 }, { weekNumbers: [] }, {weekNumbers:[1,0]}]) {
      await assert.rejects(EasTimetableImporter.saveCourses(f.db, session, term, [course(), Object.assign(course(), override)],
        EasTimetableImporter.scheduleStructure(EasCampus.BENBU), start));
      assert.deepEqual(f.snapshot(), before);
      await assert.rejects(EasTimetableImporter.saveCourses(f.db, session, term, [Object.assign(course(), override)],
        EasTimetableImporter.scheduleStructure(EasCampus.BENBU), start));
      assert.deepEqual(f.snapshot(), before);
    }
    await EasTimetableImporter.saveCourses(f.db, session, term,
      [course(), Object.assign(course(), { teacher: 'Teacher B', classroom: 'A102' })],
      EasTimetableImporter.scheduleStructure(EasCampus.BENBU), start);
    const lessons = f.sql.prepare("SELECT * FROM events WHERE timetableId='a' AND type='CLASS'").all();
    assert.equal(lessons.length, 2);
    assert.ok(lessons.every(row => row.teacher === 'Teacher A/Teacher B' && row.place === 'A101/A102'));
    assert.equal(f.sql.prepare("SELECT count(*) AS n FROM events WHERE id='exam'").get().n, 1);
  } finally { f.sql.close(); }
});

test('ICS defaults to academic events, and opt-in personal schedules round-trip without leaking contacts', async () => {
  const f = database();
  try {
    const { IcsExporter, IcsExportScope } = load('common/util/ICSExport.ets');
    const { TimetableIcsImporter } = load('feature/timetable/data/TimetableIcsImporter.ets', {
      '../../../common/db/RdbHelper': { RdbHelper: { getInstance: () => f.db } },
      './TimetableSelectionStore': { TimetableSelectionStore: {
        getInstance: () => ({ init: async () => {}, save: async () => {} })
      } }
    });
    const study = Object.assign(personalEvent('day', 2 * day), {
      name: '小组自习', teacher: '联系人甲', place: '私人地点', personalReminderMinutes: 30
    });
    const items = [Object.assign(event('考试分析课'), { teacher: '李老师' }),
      event('高数期中', EasEventType.EXAM, 'a', day), study, event('私人备忘', EasEventType.TAG)];
    const limited = IcsExporter.fromEvents(items, '日历');
    assert.equal(limited.match(/BEGIN:VEVENT/g).length, 2);
    assert.match(limited, /教师：李老师/);
    assert.doesNotMatch(limited, /小组自习|私人地点|联系人甲|私人备忘/);
    const shared = IcsExporter.fromEvents(items, '日历', IcsExportScope.WITH_SCHEDULES);
    assert.match(shared, /小组自习/);
    assert.doesNotMatch(shared, /联系人甲|私人备忘/);
    const full = IcsExporter.fromEvents(items, '日历', IcsExportScope.WITH_CONTACTS);
    assert.match(full, /联系人：联系人甲/);
    assert.doesNotMatch(full, /教师：联系人甲/);
    const result = await TimetableIcsImporter.importText({}, full, '导入');
    const saved = await f.db.getEventsOfTimetable(result.timetableId);
    assert.deepEqual(saved.map(x => x.type), ['CLASS', 'EXAM', 'OTHER']);
    assert.equal(saved[2].teacher, '联系人甲');
    assert.equal(saved[2].personalReminderMinutes, undefined);
    assert.equal((await f.db.getSubjectsOfTimetable(result.timetableId)).length, 1);
    saved[2].personalReminderMinutes = 15;
    await f.db.updateEvent(saved[2]);
    await TimetableIcsImporter.importText({}, shared.replace('私人地点','新地点'), '新地点', result.timetableId);
    const merged = await f.db.getEventsOfTimetable(result.timetableId);
    assert.equal(merged.length, 3);
    assert.equal(merged[2].place, '新地点');
    assert.equal(merged[2].teacher, '联系人甲');
    assert.equal(merged[2].personalReminderMinutes, 15);
    await f.db.saveTimetable(table('empty'));
    await TimetableIcsImporter.importText({}, shared, '新增', 'empty');
    const added = await f.db.getEventsOfTimetable('empty');
    assert.deepEqual(added.map(x => x.type), ['CLASS', 'EXAM', 'OTHER']);
    assert.equal(added[2].teacher, '');
  } finally { f.sql.close(); }
});

test('ICS imports publish all records before changing the active timetable', async () => {
  for (const fail of [true, false]) {
    const f = database();
    try {
      await seed(f.db);
      const before = f.snapshot();
      const selected = [];
      const { TimetableIcsImporter } = load('feature/timetable/data/TimetableIcsImporter.ets', {
        '../../../common/db/RdbHelper': { RdbHelper: { getInstance: () => f.db } },
        './TimetableSelectionStore': { TimetableSelectionStore: {
          getInstance: () => ({ init: async () => {}, save: async id => selected.push(id) })
        } }
      });
      if (fail) f.sql.exec("CREATE TRIGGER fail_ics BEFORE INSERT ON events WHEN NEW.name='Second' BEGIN SELECT RAISE(ABORT, 'disk full'); END");
      const ics = ['BEGIN:VCALENDAR', 'VERSION:2.0',
        'BEGIN:VEVENT', 'UID:first', 'DTSTART:20260831T080000', 'DTEND:20260831T090000', 'SUMMARY:First', 'END:VEVENT',
        'BEGIN:VEVENT', 'UID:second', 'DTSTART:20260901T080000', 'DTEND:20260901T090000', 'SUMMARY:Second', 'END:VEVENT',
        'END:VCALENDAR'].join('\r\n');
      if (fail) {
        await assert.rejects(TimetableIcsImporter.importText({}, ics, 'Imported'), /disk full/);
        assert.deepEqual(f.snapshot(), before);
        assert.deepEqual(selected, []);
      } else {
        const result = await TimetableIcsImporter.importText({}, ics, 'Imported');
        assert.equal(result.success, true);
        assert.deepEqual(selected, [result.timetableId]);
        assert.equal(f.sql.prepare('SELECT count(*) AS n FROM events WHERE timetableId=?').get(result.timetableId).n, 2);
      }
    } finally { f.sql.close(); }
  }
});

test('Benbu imports convert every section to the undergraduate bell schedule, independently of other campuses', async () => {
  assert.deepEqual(periodRows(EasTimetableImporter.scheduleStructure(EasCampus.BENBU)), benbuTimes);
  assert.deepEqual(periodRows(EasTimetableImporter.scheduleStructure(EasCampus.SHENZHEN)),
    periodRows(EasTimetable.getDefaultTimeStructure()));
  assert.deepEqual(periodRows(EasTimetableImporter.scheduleStructure(EasCampus.WEIHAI)),
    periodRows(EasTimetable.getWeihaiTimeStructure()));
  const modified = EasTimetableImporter.scheduleStructure(EasCampus.BENBU);
  modified[4].from.minute = 0;
  assert.equal(EasTimetableImporter.scheduleStructure(EasCampus.BENBU)[4].from.minute, 45);
  const f = database();
  try {
    const session = Object.assign(new EasSession(), { campus: EasCampus.BENBU });
    const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '1' });
    const courses = benbuTimes.map((_, i) => Object.assign(new EasCourseItem(), {
      name: `Course ${i + 1}`, dayOfWeek: 3, beginSection: i + 1, sectionCount: 1, weekNumbers: [1, 2]
    }));
    await EasTimetableImporter.saveCourses(f.db, session, term, courses,
      EasTimetableImporter.scheduleStructure(EasCampus.BENBU), start);
    const lessons = f.sql.prepare('SELECT * FROM events').all();
    assert.equal(lessons.length, 24);
    for (const lesson of lessons) {
      const time = benbuTimes[lesson.fromNumber - 1];
      const date = new Date(lesson.fromTime);
      assert.equal(date.getDay(), 3);
      assert.deepEqual([date.getHours(), date.getMinutes()], time.slice(0, 2));
      const end = new Date(lesson.toTime);
      assert.deepEqual([end.getHours(), end.getMinutes()], time.slice(2));
    }
  } finally { f.sql.close(); }
});

async function seedLegacyBenbu(db) {
  const timetable = table();
  timetable.scheduleStructure = periods(legacyBenbuTimes);
  await db.saveTimetable(timetable);
  await db.saveSubject(subject());
  for (let i = 0; i < 12; i += 2) {
    const times = timetable.getTimestamps(2, 3, i + 1, i + 2);
    await db.saveEvent(Object.assign(event(`legacy-${i}`), {
      from: times[0], to: times[1], fromNumber: i + 1, lastNumber: i + 2
    }));
  }
  const fifth = timetable.getTimestamps(1, 1, 5, 6);
  await db.saveEvent(Object.assign(event('edited'), {
    from: fifth[0] + 60000, to: fifth[1], fromNumber: 5, lastNumber: 6
  }));
  for (const [id, type] of [['exam', EasEventType.EXAM], ['memo', EasEventType.OTHER]]) {
    await db.saveEvent(Object.assign(event(id, type), {
      from: fifth[0], to: fifth[1], fromNumber: 5, lastNumber: 6
    }));
  }
  await db.saveEvent(Object.assign(event('invalid-section'), { fromNumber: 99, lastNumber: 100 }));
  await db.saveEvent(Object.assign(event('no-section'), { fromNumber: 0, lastNumber: 0 }));
}

test('saved Benbu courses are repaired once while preserving dates, identity, edits and non-course events', async () => {
  const f = database();
  try {
    await seedLegacyBenbu(f.db);
    const before = f.snapshot();
    await f.db.repairLegacyBenbuTimetables();
    const after = f.snapshot();
    const saved = await f.db.getTimetableById('a');
    assert.deepEqual(periodRows(saved.scheduleStructure), benbuTimes);
    assert.deepEqual(after[0].map(row => ({ ...row })), before[0].map(row => ({
      ...row, scheduleStructure: EasTimetable.encodeStructure(periods(benbuTimes))
    })));
    assert.deepEqual(after[1], before[1]);
    for (const row of after[2]) {
      const original = before[2].find(item => item.id === row.id);
      if (!row.id.startsWith('legacy-')) {
        assert.deepEqual(row, original);
        continue;
      }
      const expected = saved.getTimestamps(2, 3, row.fromNumber, row.lastNumber);
      assert.deepEqual({ ...row }, { ...original, fromTime: expected[0], toTime: expected[1] });
    }
    await f.db.repairLegacyBenbuTimetables();
    assert.deepEqual(f.snapshot(), after);
    const source = read('common/db/RdbHelper.ets');
    assert.match(source.slice(source.indexOf('private async openStore('),
      source.indexOf('private async ensureEventColorColumn(')), /await this\.repairLegacyBenbuTimetables\(\)/);
  } finally { f.sql.close(); }
});

test('Benbu repair does not touch other campuses, local timetables or any customized schedule', async () => {
  const f = database();
  try {
    const variants = [
      ['weihai', 'WEIHAI:2026-20271', periods(legacyBenbuTimes)],
      ['shenzhen', 'SHENZHEN:2026-20271', periods(legacyBenbuTimes)],
      ['local', '', periods(legacyBenbuTimes)],
      ['correct', 'BENBU:2025-20261', periods(benbuTimes)],
      ['custom', 'BENBU:2025-20262', periods(legacyBenbuTimes)]
    ];
    variants[4][2][9].from.minute = 35;
    for (const [id, code, scheduleStructure] of variants) {
      await f.db.saveTimetable(Object.assign(table(id), { code, scheduleStructure }));
      await f.db.saveEvent(event(id, EasEventType.CLASS, id));
    }
    const before = f.snapshot();
    await f.db.repairLegacyBenbuTimetables();
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

test('Benbu repair rolls back every timestamp and the schedule if a write or commit fails', async () => {
  for (const failCommit of [false, true]) {
    const f = database();
    try {
      await seedLegacyBenbu(f.db);
      const before = f.snapshot();
      if (failCommit) f.rejectCommit();
      else f.sql.exec("CREATE TRIGGER fail_repair BEFORE UPDATE ON events WHEN OLD.id='legacy-4' BEGIN SELECT RAISE(ABORT, 'disk full'); END");
      await assert.rejects(f.db.repairLegacyBenbuTimetables(), failCommit ? /commit failed/ : /disk full/);
      assert.deepEqual(f.snapshot(), before);
      if (!failCommit) {
        f.sql.exec('DROP TRIGGER fail_repair');
        await f.db.repairLegacyBenbuTimetables();
        assert.deepEqual(periodRows((await f.db.getTimetableById('a')).scheduleStructure), benbuTimes);
      }
    } finally { f.sql.close(); }
  }
});


test('backup snapshot reads all tables strictly and restore keeps original identities intact', async () => {
  const f = database();
  try {
    await seed(f.db);
    await f.db.saveImportedTimetable(table(), [subject()], [event('base-event')], true,
      [new EasImportBaseEntry('Math', start, start + 3600000, 'signature')]);
    const before = f.snapshot();
    const history = await f.db.getTimetableHistory('a');
    assert.ok(history.versions.length > 0);
    const snapshot = await f.db.createBackupSnapshot();
    assert.equal(snapshot.length, 2);
    assert.equal(snapshot.find(s => s.timetable.id === 'a').importBase[0].signature, 'signature');
    assert.deepEqual(f.snapshot(), before);
    // Fresh IDs are the service's validated remapping; the DB must never upsert over existing records.
    const copy = structuredClone(snapshot);
    for (const item of copy) {
      const id = item.timetable.id + '-restored';
      item.timetable.id = id;
      for (const s of item.subjects) { s.id += '-restored'; s.timetableId = id; }
      for (const e of item.events) { e.id += '-restored'; e.timetableId = id; e.subjectId += '-restored'; }
    }
    let applied = 0;
    await f.db.restoreBackup(copy, 'receipt', async () => { applied++; });
    assert.equal(applied, 1);
    assert.deepEqual(await f.db.getTimetableHistory('a'), history);
    assert.deepEqual((await f.db.getTimetableHistory('a-restored')).versions, []);
    assert.equal(await f.db.hasBackupReceipt('receipt'), true);
    const after = f.snapshot();
    for (let i = 0; i < after.length; i++) {
      assert.deepEqual(after[i].filter(r => !r.id.endsWith('-restored')), before[i]);
      assert.equal(after[i].length, before[i].length * 2);
    }
    assert.equal(f.sql.prepare("SELECT signature FROM import_base WHERE timetableId='a-restored'").get().signature, 'signature');
    await assert.rejects(f.db.restoreBackup(copy, 'duplicate', async () => {}), /UNIQUE/);
    assert.deepEqual(f.snapshot(), after);
    assert.equal(await f.db.hasBackupReceipt('duplicate'), false);
  } finally { f.sql.close(); }
});

test('backup restore rolls back every table and receipt on side effects or commit failure, including empty backups', async () => {
  for (const failure of ['settings', 'commit']) {
    const f = database();
    try {
      await seed(f.db);
      const before = f.snapshot();
      const item = { timetable: table('fresh'), subjects: [subject('fresh-subject', 'fresh')], events: [], importBase: [] };
      if (failure === 'commit') f.rejectCommit();
      await assert.rejects(f.db.restoreBackup([item], 'failed', async () => {
        if (failure === 'settings') throw Error('settings failed');
      }), /failed/);
      assert.deepEqual(f.snapshot(), before);
      assert.equal(await f.db.hasBackupReceipt('failed'), false);
    } finally { f.sql.close(); }
  }
  const f = database();
  try {
    await f.db.restoreBackup([], 'settings-only', async () => {});
    assert.equal(await f.db.hasBackupReceipt('settings-only'), true);
    assert.equal((await f.db.createBackupSnapshot()).length, 0);
  } finally { f.sql.close(); }
});

test('backup snapshot refuses cursor failures instead of exporting partial data', async () => {
  const f = database();
  try {
    await seed(f.db);
    const create = f.db.store.createTransaction;
    f.db.store.createTransaction = async () => {
      const tx = await create();
      const query = tx.query;
      tx.query = async pred => pred.table === 'subject' ? {
        goToNextRow() { throw Error('cursor failed'); }, close() {}
      } : query(pred);
      return tx;
    };
    await assert.rejects(f.db.createBackupSnapshot(), /row read failed/);
    assert.equal(f.sql.isTransaction, false);
  } finally { f.sql.close(); }
});
function learningTask(values = {}) {
  return Object.assign(new LearningTask(), { title: 'Exercises', timetableId: 'a', subjectId: 'math', courseName: 'Math' }, values);
}

test('platform tasks merge with Today and matched courses, without changing local tasks or leaking across sources', async () => {
  const f = database();
  try {
    await seed(f.db);
    await f.db.saveLearningTask(learningTask({ id: 'manual' }), true);
    const row = { id: '1', title: 'Online HW', course: 'Math', courseId: '55', dueAt: Date.now() + day, link: '' };
    const board = { platform: 'grader', binding: 'grader-one', parts: 1, updatedAt: Date.now(), items: [row], warning: '' };
    await f.db.storeHomeworkBoard(board);
    await f.db.storeHomeworkBoard({ ...board, items: [{ ...row, title: 'Updated' }] });
    await f.db.storeHomeworkBoard({ ...board, platform: 'rain', binding: 'rain-two' });
    const tasks = await f.db.getLearningTasks(true);
    assert.equal(tasks.length, 3);
    assert.equal(new Set(tasks.map(t => t.id)).size, 3);
    assert.equal((await f.db.getPendingLearningTasks()).length, 3);
    assert.deepEqual((await f.db.getLearningTasks()).map(t => t.id), ['manual']);
    const t = tasks.find(t => t.platform === 'grader');
    assert.equal(t.title, 'Updated');
    assert.ok(LearningTaskRules.storedValidation(t));
    const data = { subjects: [subject(), subject('other', 'b')] };
    assert.ok(LearningTaskRules.belongsToSubject(t, data, 'a', 'math'));
    data.subjects.push(subject('ambiguous', 'a'));
    assert.equal(LearningTaskRules.belongsToSubject(t, data, 'a', 'math'), false);
    assert.ok(LearningTaskRules.belongsToSubject(tasks.find(item => item.id === 'manual'), data, 'a', 'math'));
    await f.db.removeHomeworkBoard('rain');
    assert.equal((await f.db.getPendingLearningTasks()).length, 2);
    await f.db.storeHomeworkBoard({ ...board, items: [] });
    assert.deepEqual((await f.db.getPendingLearningTasks()).map(t => t.id), ['manual']);
  } finally { f.sql.close(); }
});

test('platform batch changes commit together and notify projections only once, after a successful statement', async () => {
  const f = database();
  try {
    let changes = 0;
    const db = new (load('common/db/RdbHelper.ets', {
      '../util/ScheduleChangeSignal': { ScheduleChangeSignal: { notify: () => changes++ } }
    }).RdbHelper)();
    db.store = f.db.store;
    const batch = hidden => ['genius', 'grader', 'rain'].map(platform => ({
      platform, binding: platform + '-account', parts: 1, updatedAt: Date.now(), warning: '',
      items: [{ id: '1', courseId: 'c', course: 'Math', title: 'Math homework', dueAt: 0, link: '', hidden }]
    }));
    await db.storeHomeworkBoards([]);
    assert.equal(changes, 0);
    await db.storeHomeworkBoards(batch(false));
    assert.equal(changes, 1);
    assert.equal((await db.getPendingLearningTasks()).length, 3);
    f.sql.exec("CREATE TRIGGER no_rain BEFORE INSERT ON homework_platform WHEN NEW.platform='rain' " +
      "BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(db.storeHomeworkBoards(batch(true)), /disk full/);
    assert.equal(changes, 1);
    assert.equal((await db.getPendingLearningTasks()).length, 3);
    f.sql.exec('DROP TRIGGER no_rain');
    await db.storeHomeworkBoards(batch(true));
    assert.equal(changes, 2);
    assert.equal((await db.getPendingLearningTasks()).length, 0);
  } finally { f.sql.close(); }
});

test('倒排复习按整批保存，复核考试与冲突，旧表、已有手动任务和失败回滚保持可用', async () => {
  const { ExamReviewPlan } = load('feature/learning/ExamReviewPlan.ets');
  const f = database();
  try {
    await seed(f.db);
    const midnight = new Date().setHours(0, 0, 0, 0);
    const t = Object.assign(table('review'), { startTime: midnight - day, endTime: midnight + 12 * day });
    const exam = Object.assign(event('future-exam', EasEventType.EXAM, t.id), {
      name: '流体力学', from: midnight + 9 * day + 9 * 3600000, to: midnight + 9 * day + 11 * 3600000
    });
    await f.db.saveTimetable(t);
    await f.db.saveEvent(exam);
    await f.db.saveLearningTask(learningTask({ id: 'written', kind: 'REVIEW', title: '记公式', timetableId: t.id,
      subjectId: '', examId: exam.id, examName: exam.name, examAt: exam.from }), true);
    f.sql.exec('ALTER TABLE learning_task DROP COLUMN reviewMinutes');
    f.db.store.querySql = async text => rowsResult(f.sql.prepare(text).all());
    await f.db.ensureReviewMinutesColumn();
    await f.db.ensureReviewMinutesColumn();
    const [manual] = await f.db.getLearningTasks();
    assert.equal(manual.reviewMinutes, 0);
    const plan = ExamReviewPlan.build(t, exam, [exam], [manual], Date.now(), 7, 3, 60);
    assert.equal(plan.selected.length, 3);
    const conflict = Object.assign(event('collision', EasEventType.OTHER, t.id), plan.selected[0]);
    await f.db.saveEvent(conflict);
    await assert.rejects(f.db.saveExamReviewPlan(plan, true), /时段已变化/);
    f.sql.exec("DELETE FROM events WHERE id='collision'");
    await assert.rejects(f.db.saveExamReviewPlan({ ...plan, examAt: exam.from + 1 }, false), /考试已变化/);
    f.sql.exec("CREATE TRIGGER fail_review BEFORE INSERT ON learning_task WHEN (SELECT count(*) FROM learning_task) = 2 BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(f.db.saveExamReviewPlan(plan, true), /disk full/);
    assert.deepEqual(await f.db.getLearningTasks(), [manual]);
    f.sql.exec('DROP TRIGGER fail_review');
    await f.db.saveExamReviewPlan(plan, true);
    const after = await f.db.getLearningTasks();
    assert.equal(after.length, 4);
    assert.deepEqual(after.find(row => row.id === 'written'), manual);
    assert.equal(after.filter(row => row.examId === exam.id && row.dueAt - row.remindAt === 3600000 &&
      row.reviewMinutes === 60).length, 3);
    await assert.rejects(f.db.saveExamReviewPlan(plan, true), /复习安排已变化/);
    assert.deepEqual(await f.db.getLearningTasks(), after);
  } finally { f.sql.close(); }
});

test('upgraded learning tasks default to Today and support hiding independently of notifications', async () => {
  const f = database();
  try {
    await seed(f.db);
    const dueAt = Date.now() + day;
    const remindAt = dueAt - 60000;
    await f.db.saveLearningTask(learningTask({ id: 'legacy', dueAt, remindAt }), true);
    f.sql.exec('ALTER TABLE learning_task DROP COLUMN showInToday');
    f.db.store.querySql = async text => rowsResult(f.sql.prepare(text).all());
    f.db.store.executeSql = async text => f.sql.exec(text);
    await f.db.ensureLearningTaskTodayColumn();
    await f.db.ensureLearningTaskTodayColumn();
    await f.db.saveLearningTask(learningTask({ id: 'hidden', showInToday: false }), true);
    await f.db.saveLearningTask(learningTask({ id: 'other', timetableId: 'b', subjectId: 'other-subject' }), true);
    await f.db.saveLearningTask(learningTask({ id: 'review', kind: 'REVIEW', examId: 'exam', examName: 'Math' }), true);
    const tasks = await f.db.getPendingLearningTasks();
    assert.deepEqual(tasks.map(task => task.id), ['legacy', 'hidden', 'other', 'review']);
    assert.equal(LearningTaskRules.firstForToday(tasks).id, 'legacy');
    const legacy = tasks.find(task => task.id === 'legacy');
    assert.equal(legacy.showInToday, true);
    legacy.showInToday = false;
    await f.db.saveLearningTask(legacy, false);
    const review = tasks.find(task => task.id === 'review');
    await f.db.setLearningTaskCompleted(review.id, true);
    const pending = await f.db.getPendingLearningTasks();
    assert.deepEqual(pending.map(task => task.id), ['legacy', 'hidden', 'other']);
    assert.equal(LearningTaskRules.firstForToday(pending).id, 'other');
    await f.db.setLearningTaskCompleted('other', true);
    assert.equal(LearningTaskRules.firstForToday(await f.db.getPendingLearningTasks()), undefined);
    assert.equal((await f.db.getLearningTasks()).find(task => task.id === 'legacy').remindAt, remindAt);
  } finally { f.sql.close(); }
});

function studyTools(f) {
  const state = { selected: 'a', cancelled: [] };
  const overrides = {
    '../../common/db/RdbHelper': { RdbHelper: { getInstance: () => f.db } },
    '../timetable/data/TimetableSelectionStore': { TimetableSelectionStore: { loadForQuery: async () => state.selected } },
    '../learning/LearningTaskReminders': { LearningTaskReminders: { cancel: async id => state.cancelled.push(id) } }
  };
  const { StudyAssistantService: service, StudyInputError } = load('feature/assistant/StudyAssistantService.ets', overrides);
  const request = extra => ({ requestKey: 'homework_request_001', courseName: 'Math', title: 'Exercises', dueDate: '2099-11-10', ...extra });
  return { service, state, request, StudyInputError };
}

function scheduleTools(f) {
  return load('feature/assistant/ScheduleAssistant.ets', {
    '../../common/db/RdbHelper': { RdbHelper: { getInstance: () => f.db } },
    '../timetable/data/TimetableSelectionStore': { TimetableSelectionStore: { loadForQuery: async () => 'a' } },
    '../learning/LearningTaskReminders': { LearningTaskReminders: {} }
  }).ScheduleAssistant;
}

const scheduleRequest = extra => ({ kind: 'schedule', requestKey: 'appointment_001', date: '明天',
  startTime: '14:00', endTime: '15:00', title: '组会', place: 'A103', ...extra });

test('小艺按日查个人日程，保留跨日和独立事项，不混入其他课表、课程及私人联系人', async t => {
  t.mock.method(Date, 'now', () => start);
  const f = database();
  try {
    await seed(f.db);
    const s = scheduleTools(f);
    await f.db.saveEvent(Object.assign(event('overnight', EasEventType.OTHER, ''), {
      from: start - 3600000, to: start + 3600000, teacher: 'private', place: 'H106' }));
    await f.db.saveEvent(event('other', EasEventType.OTHER, 'b'));
    const first = await s.query({}, { action: 'schedule', limit: 1 });
    assert.equal(first.total, 2);
    assert.equal(first.records[0].name, 'overnight');
    assert.equal(first.records[0].date, '2026-08-30');
    assert.equal(first.records[0].endDate, '2026-08-31');
    assert.doesNotMatch(JSON.stringify(first), /private|teacher|subjectId/);
    assert.equal((await s.query({}, { action: 'schedule', offset: first.nextOffset })).records[0].name, 'memo');
    assert.equal((await s.query({}, { action: 'schedule', keyword: 'h106' })).total, 1);
    await assert.rejects(s.query({}, { action: 'schedule', dueDate: '下周' }));
    await assert.rejects(s.query({}, { action: 'schedule', limit: -1 }));
  } finally { f.sql.close(); }
});

test('小艺个人日程仅在本机确认时写入，复用同一草稿，拦截重复、串用编号和伪造确认', async t => {
  t.mock.method(Date, 'now', () => start);
  const f = database();
  try {
    await seed(f.db);
    const s = scheduleTools(f), before = f.snapshot();
    const preview = await s.prepare({}, scheduleRequest({ confirm: true }));
    assert.equal(preview.status, 'needs_confirmation');
    assert.equal(preview.kind, 'create_schedule');
    assert.equal(preview.event.date, '2026-09-01');
    assert.equal(preview.task, undefined);
    assert.equal((await s.prepare({}, scheduleRequest({ requestKey: 'appointment_002' }))).operationId, preview.operationId);
    const conflict = await s.prepare({}, scheduleRequest({ title: '另一场会议' }));
    assert.equal(conflict.status, 'request_key_conflict');
    assert.equal(conflict.operationId, undefined);
    assert.deepEqual(f.snapshot(), before);
    const h = studyTools(f);
    assert.equal((await h.service.finish({}, preview.operationId, true)).status, 'saved');
    await h.service.finish({}, preview.operationId, true);
    const saved = await s.query({}, { action: 'schedule', dueDate: '明天' });
    assert.deepEqual(saved.records, [preview.event]);
    assert.equal((await s.prepare({}, scheduleRequest({ requestKey: 'appointment_003' }))).status, 'already_exists');
    assert.equal((await s.prepare({}, scheduleRequest({ title: '新会议', requestKey: 'appointment_004' }))).status, 'conflict');
    assert.equal((await f.db.getLearningTasks()).length, 0);
  } finally { f.sql.close(); }
});

test('小艺自习沿用时间表推荐，避开课次、独立事项、复习和十分钟间隔，确认前再次复核', async t => {
  t.mock.method(Date, 'now', () => start);
  const f = database();
  try {
    await seed(f.db);
    const s = scheduleTools(f), service = studyTools(f).service;
    const slots = await s.query({}, { action: 'study', keyword: '上午', minutes: '45' });
    assert.equal(slots.total, 1);
    assert.equal(slots.records[0].period, '上午');
    assert.equal(slots.records[0].startTime, '10:10');
    const request = { kind: 'study', minutes: 45, keyword: '上午', requestKey: 'today_study' };
    const draft = await s.prepare({}, request);
    assert.equal(draft.kind, 'create_study');
    assert.equal(draft.event.name, '自习');
    assert.equal(draft.event.startTime, slots.records[0].startTime);
    assert.equal(draft.event.endTime, '10:55');
    await f.db.saveLearningTask(learningTask({ kind: 'REVIEW', examId: 'exam', subjectId: '',
      title: '复习课件', dueAt: start + 11 * 3600000, allDay: false, reviewMinutes: 60 }), true);
    await assert.rejects(service.finish({}, draft.operationId, true), /复习课件/);
    assert.equal((await s.prepare({}, request)).operationId, draft.operationId);
    assert.equal((await s.prepare({}, { ...request, minutes: 90, requestKey: 'long_study' })).status, 'no_slot');
    const exact = { ...request, requestKey: 'exact_study', date: '明天', startTime: '10:05', endTime: '11:05' };
    assert.equal((await s.prepare({}, exact)).status, 'conflict');
    const another = await s.prepare({}, { ...exact, startTime: '10:10' });
    await f.db.saveEvent(Object.assign(event('独立考试', EasEventType.EXAM, '', day), {
      from: start + day + 11 * 3600000 + 10 * 60000, to: start + day + 12 * 3600000 }));
    await assert.rejects(service.finish({}, another.operationId, true), /间隔不足/);
    assert.equal((await service.finish({}, another.operationId, false)).status, 'cancelled');
    assert.equal((await service.finish({}, another.operationId, true)).status, 'cancelled');
    assert.equal((await s.query({}, { action: 'schedule', dueDate: '明天' })).total, 0);
    const evening = await s.prepare({}, { ...request, keyword: '晚上', requestKey: 'evening_study' });
    assert.equal((await service.finish({}, evening.operationId, true)).status, 'saved');
    assert.equal((await s.query({}, { action: 'schedule', keyword: '自习' })).total, 1);
  } finally { f.sql.close(); }
});

test('小艺标注每个候选的时段，仅按明确给出的自习时长推算同日结束时间', async t => {
  t.mock.method(Date, 'now', () => start);
  const f = database();
  try {
    await seed(f.db);
    const s = scheduleTools(f);
    const slots = await s.query({}, { action: 'study', dueDate: '明天', minutes: 45 });
    assert.deepEqual(slots.records.map(row => row.period), ['上午', '下午', '晚上']);
    const request = { kind: 'study', requestKey: 'start_and_minutes', date: '明天', startTime: '18:40' };
    for (const minutes of [undefined, null, '', ' ', 0, 35, 45.5, '45分钟']) {
      await assert.rejects(s.prepare({}, { ...request, minutes }));
    }
    for (const time of ['23:15', '23:50', '25:00']) {
      await assert.rejects(s.prepare({}, { ...request, startTime: time, minutes: 45 }));
    }
    await assert.rejects(s.prepare({}, { ...request, kind: 'schedule', title: '组会', minutes: 45 }));
    assert.equal(f.sql.prepare('SELECT count(*) n FROM assistant_study_operation').get().n, 0);
    const draft = await s.prepare({}, { ...request, minutes: 45 });
    assert.equal(draft.status, 'needs_confirmation');
    assert.equal(draft.event.endTime, '19:25');
    assert.equal((await s.prepare({}, { ...request, minutes: '45' })).operationId, draft.operationId);
    assert.equal((await s.prepare({}, { ...request, endTime: '19:25', minutes: 60 })).operationId, draft.operationId);
    assert.equal((await s.prepare({}, { ...request, minutes: 60 })).status, 'request_key_conflict');
  } finally { f.sql.close(); }
});

test('小艺不接受无效日程，回执失败时回滚事件和学期延长', async t => {
  t.mock.method(Date, 'now', () => start);
  const f = database();
  try {
    await seed(f.db);
    const s = scheduleTools(f), service = studyTools(f).service;
    for (const bad of [{ kind: 'course' }, { date: '' }, { date: '昨天' }, { title: '' }, { endTime: '' },
      { startTime: '25:00' }, { endTime: '13:00' }, { kind: 'study', startTime: '' }, { requestKey: 'short' }]) {
      await assert.rejects(s.prepare({}, scheduleRequest(bad)));
    }
    await assert.rejects(s.query({}, { action: 'study', minutes: 20 }));
    assert.equal(f.sql.prepare('SELECT count(*) n FROM assistant_study_operation').get().n, 0);
    const before = f.snapshot();
    const draft = await s.prepare({}, scheduleRequest({ date: '2026-10-31' }));
    f.sql.exec("CREATE TRIGGER fail_operation BEFORE UPDATE ON assistant_study_operation BEGIN SELECT RAISE(ABORT, 'failed'); END");
    await assert.rejects(service.finish({}, draft.operationId, true), /failed/);
    assert.equal((await f.db.getStudyOperation(draft.operationId)).status, 'pending');
    assert.deepEqual(f.snapshot(), before);
  } finally { f.sql.close(); }
});

const courseRequest = extra => ({ requestKey: 'course_request_001', courseName: '集成运算放大器的应用电路',
  date: '2026-11-11', startTime: '13:00', endTime: '15:45', place: 'H702', ...extra });

test('course drafts allow a brand-new subject and save a dated CLASS plus receipt exactly once', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f), before = f.snapshot();
    const draft = await h.service.prepare({}, 'create_course', courseRequest());
    assert.equal(draft.status, 'needs_confirmation'); assert.equal(draft.kind, 'create_course');
    assert.equal(draft.course.name, '集成运算放大器的应用电路');
    assert.equal(draft.course.date, '2026-11-11'); assert.equal(draft.course.startTime, '13:00');
    assert.equal(draft.course.endTime, '15:45'); assert.equal(draft.course.place, 'H702');
    assert.equal(draft.task, undefined); assert.deepEqual(f.snapshot(), before);
    assert.equal((await h.service.prepare({}, 'create_course', courseRequest())).operationId, draft.operationId);
    assert.equal((await h.service.prepare({}, 'create_course', courseRequest({ requestKey: 'new_course_key_002' }))).operationId, draft.operationId);
    // Reopening the confirmation after a process restart must still use the persisted course payload.
    const reloaded = studyTools(f);
    assert.equal((await reloaded.service.operation({}, draft.operationId)).course.event.name, draft.course.name);
    assert.equal((await reloaded.service.finish({}, draft.operationId, true)).status, 'saved');
    const saved = f.snapshot();
    await reloaded.service.finish({}, draft.operationId, true); assert.deepEqual(f.snapshot(), saved);
    const row = f.sql.prepare('SELECT * FROM events WHERE id=?').get(draft.course.eventId);
    assert.equal(row.type, 'CLASS'); assert.equal(row.fromNumber, 0); assert.equal(row.lastNumber, 0);
    assert.equal(row.fromTime, new Date(2026, 10, 11, 13).getTime());
    assert.equal(row.toTime, new Date(2026, 10, 11, 15, 45).getTime());
    assert.equal(f.sql.prepare('SELECT name FROM subject WHERE id=?').get(row.subjectId).name, draft.course.name);
    assert.ok(f.sql.prepare("SELECT endTime FROM timetable WHERE id='a'").get().endTime >= row.toTime);
    assert.equal((await f.db.getLearningTasks()).length, 0);
    assert.equal((await h.service.prepare({}, 'create_course', courseRequest({ requestKey: 'saved_course_key_003' }))).status, 'already_exists');
    assert.equal((await h.service.query({}, { action: 'courses', keyword: draft.course.name })).total, 1);
    const { LocalTimetableApi } = load('feature/assistant/LocalTimetableApi.ets', {
      '../timetable/data/LocalTimetableReader': { LocalTimetableReader: { load: async () => ({
        timetable: await f.db.getTimetableById('a', true), events: await f.db.getEventsOfTimetable('a', true)
      }) } }
    });
    const queried = await LocalTimetableApi.query({}, { startDate: '2026-11-11', queryMode: 'range' });
    assert.equal(queried.code, 0); assert.equal(queried.result.courses.length, 1);
    assert.equal(queried.result.courses[0].id, draft.course.eventId);
    assert.equal(queried.result.courses[0].type, 'CLASS'); assert.equal(queried.result.courses[0].place, 'H702');
  } finally { f.sql.close(); }
});

test('course exact-name association preserves subjects and ambiguous names require a real selected ID', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    const draft = await h.service.prepare({}, 'create_course', courseRequest({ courseName: ' math ' }));
    assert.equal(draft.course.subjectId, 'math');
    await h.service.finish({}, draft.operationId, true);
    assert.equal(f.sql.prepare("SELECT count(*) n FROM subject WHERE timetableId='a'").get().n, 1);
    await f.db.saveSubject(Object.assign(subject('math-two'), { code: 'M2' }));
    const request = courseRequest({ courseName: 'Math', date: '2026-11-12', requestKey: 'ambiguous_course_001' });
    const ambiguous = await h.service.prepare({}, 'create_course', request);
    assert.equal(ambiguous.status, 'needs_selection'); assert.equal(ambiguous.candidates.length, 2);
    assert.equal(ambiguous.operationId, undefined);
    const chosen = await h.service.prepare({}, 'create_course', { ...request, subjectId: 'math-two' });
    assert.equal(chosen.course.subjectId, 'math-two');
    await h.service.finish({}, chosen.operationId, true);
    const near = await h.service.prepare({}, 'create_course', courseRequest({ courseName: 'Math Lab', requestKey: 'new_lab_course_001' }));
    assert.notEqual(near.course.subjectId, 'math');
    await h.service.finish({}, near.operationId, true);
    assert.equal(f.sql.prepare("SELECT count(*) n FROM subject WHERE timetableId='a'").get().n, 3);
  } finally { f.sql.close(); }
});

test('course validation rejects missing, malformed and cross-term input without creating course or draft', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f), before = f.snapshot();
    for (const extra of [ { courseName: '' }, { date: '' }, { startTime: '' }, { endTime: '' },
      { date: '2026-02-30' }, { date: '下周' }, { startTime: '25:00' }, { endTime: '12:59' },
      { endTime: '13:00' }, { date: '2026-08-30' }, { subjectId: 'missing' }, { subjectId: 'other-subject' },
      { subjectId: 'math' }, { requestKey: 'bad' }, { place: 'x'.repeat(121) }, { teacher: 123 } ]) {
      await assert.rejects(h.service.prepare({}, 'create_course', courseRequest(extra)), JSON.stringify(extra));
    }
    assert.deepEqual(f.snapshot(), before);
    assert.equal(f.sql.prepare('SELECT count(*) n FROM assistant_study_operation').get().n, 0);
  } finally { f.sql.close(); }
});

test('course dates use the local relative date resolver and key conflicts never reveal another operation', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    const tomorrow = new Date(); tomorrow.setDate(tomorrow.getDate() + 1);
    const draft = await h.service.prepare({}, 'create_course', courseRequest({ date: '明天' }));
    assert.equal(draft.course.date, h.service.date(tomorrow.getTime()));
    const conflict = await h.service.prepare({}, 'create_course', courseRequest({ date: '下周一' }));
    assert.equal(conflict.status, 'request_key_conflict'); assert.equal(conflict.operationId, undefined);
    assert.equal(conflict.course, undefined);
    const homework = await h.service.prepare({}, 'create', h.request({ requestKey: 'course_request_001' }));
    assert.equal(homework.status, 'request_key_conflict'); assert.equal(homework.operationId, undefined);
    const monday = await h.service.prepare({}, 'create_course', courseRequest({ date: '下周一', requestKey: 'next_monday_001' }));
    assert.equal(new Date(monday.course.date + 'T00:00:00').getDay(), 1);
  } finally { f.sql.close(); }
});

test('course cancellation, expiry and failed writes never leave a subject, event or saved receipt', async () => {
  for (const mode of ['cancel', 'expire', 'event', 'term-end', 'receipt', 'commit']) {
    const f = database();
    try {
      await seed(f.db); const h = studyTools(f);
      const draft = await h.service.prepare({}, 'create_course', courseRequest()); const before = f.snapshot();
      if (mode === 'expire') {
        const op = await f.db.getStudyOperation(draft.operationId); op.createdAt -= 31 * 60000;
        f.sql.prepare('UPDATE assistant_study_operation SET body=? WHERE id=?').run(JSON.stringify(op), op.id);
      }
      if (mode === 'event') f.sql.exec("CREATE TRIGGER fail_event BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT, 'event failed'); END");
      if (mode === 'term-end') f.sql.exec("CREATE TRIGGER fail_term BEFORE UPDATE OF endTime ON timetable BEGIN SELECT RAISE(IGNORE); END");
      if (mode === 'receipt') f.sql.exec("CREATE TRIGGER fail_receipt BEFORE UPDATE ON assistant_study_operation BEGIN SELECT RAISE(ABORT, 'receipt failed'); END");
      if (mode === 'commit') f.rejectCommit();
      if (mode === 'cancel') assert.equal((await h.service.finish({}, draft.operationId, false)).status, 'cancelled');
      else await assert.rejects(h.service.finish({}, draft.operationId, true));
      assert.deepEqual(f.snapshot(), before);
      assert.notEqual((await f.db.getStudyOperation(draft.operationId)).status, 'saved');
    } finally { f.sql.close(); }
  }
});

test('course confirmation rechecks deleted or edited targets and manual additions without overwriting changes', async () => {
  for (const mode of ['delete-table', 'term-start', 'delete-subject', 'rename-subject', 'same-name', 'duplicate']) {
    const f = database();
    try {
      await seed(f.db); const h = studyTools(f);
      const draft = await h.service.prepare({}, 'create_course', courseRequest({ courseName: mode.includes('subject') ? 'Math' : 'New class' }));
      const op = await f.db.getStudyOperation(draft.operationId);
      if (mode === 'delete-table') f.sql.prepare("DELETE FROM timetable WHERE id='a'").run();
      if (mode === 'term-start') f.sql.prepare("UPDATE timetable SET startTime=startTime+86400000 WHERE id='a'").run();
      if (mode === 'delete-subject') f.sql.prepare("DELETE FROM subject WHERE id='math'").run();
      if (mode === 'rename-subject') f.sql.prepare("UPDATE subject SET name='Changed Math' WHERE id='math'").run();
      if (mode === 'same-name') await f.db.saveSubject(Object.assign(subject('manual'), { name: 'New class' }));
      if (mode === 'duplicate') await f.db.saveEvent(Object.assign(new EasEventItem(), op.course.event, { id: 'manual-event' }));
      const before = f.snapshot();
      await assert.rejects(h.service.finish({}, draft.operationId, true), mode);
      assert.deepEqual(f.snapshot(), before);
      assert.equal((await f.db.getStudyOperation(draft.operationId)).status, 'pending');
    } finally { f.sql.close(); }
  }
});

test('study tools find courses only in the active term and ask for a choice on ambiguous names', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    let courses = await h.service.query({}, { action: 'courses', keyword: ' Math ', limit: 1 });
    assert.deepEqual(courses.records.map(x => x.subjectId), ['math']);
    assert.equal(courses.total, 1);
    await f.db.saveSubject(Object.assign(subject('math-two'), { name: 'Math' }));
    const ambiguous = await h.service.prepare({}, 'create', h.request());
    assert.equal(ambiguous.status, 'needs_selection');
    assert.equal(ambiguous.candidates.length, 2);
    assert.equal((await f.db.getLearningTasks()).length, 0);
    assert.equal(f.sql.prepare('SELECT count(*) n FROM assistant_study_operation').get().n, 0);
    const missing = await h.service.prepare({}, 'create', h.request({ subjectId: 'other-subject' }));
    assert.equal(missing.status, 'course_not_found');
    courses = await h.service.query({}, { action: 'courses', keyword: 'Math', offset: 1, limit: '1' });
    assert.equal(courses.returned, 1); assert.equal(courses.hasMore, false);
    h.state.selected = 'b';
    assert.equal((await h.service.query({}, { action: 'courses' })).records[0].subjectId, 'other-subject');
  } finally { f.sql.close(); }
});

test('homework preparation creates an all-day draft without a location/time and confirmation writes exactly once', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    const draft = await h.service.prepare({}, 'create', h.request({ title: '' }));
    assert.equal(draft.status, 'needs_confirmation'); assert.equal(draft.task.title, 'Math作业');
    assert.equal(draft.task.dueDate, '2099-11-10'); assert.equal(draft.task.allDay, true);
    assert.equal(draft.task.dueTime, ''); assert.equal((await f.db.getLearningTasks()).length, 0);
    assert.equal((await h.service.prepare({}, 'create', h.request({ title: '' }))).operationId, draft.operationId);
    assert.equal((await h.service.prepare({}, 'create', h.request({ title: '', requestKey: 'another_key_001' }))).operationId, draft.operationId);
    const op = await h.service.finish({}, draft.operationId, true);
    assert.equal(op.status, 'saved');
    assert.equal((await f.db.getLearningTasks())[0].id, draft.task.taskId);
    await h.service.finish({}, draft.operationId, true);
    assert.equal((await f.db.getLearningTasks()).length, 1);
    assert.equal((await h.service.prepare({}, 'create', h.request({ title: '' }))).status, 'saved');
    assert.equal((await h.service.prepare({}, 'create', h.request({ title: '', requestKey: 'another_key_002' }))).status, 'already_exists');
    const snapshot = () => ['learning_task', 'assistant_study_operation'].map(table =>
      f.sql.prepare(`SELECT * FROM ${table} ORDER BY id`).all());
    const before = snapshot();
    const conflict = await h.service.prepare({}, 'create', h.request({ title: 'Different homework' }));
    assert.equal(conflict.status, 'request_key_conflict');
    assert.equal(conflict.operationId, undefined, 'a conflict must never point at the previous operation');
    assert.equal(conflict.task, undefined, 'a conflict must not reveal a different request body');
    assert.deepEqual(snapshot(), before, 'conflict must not alter tasks or operation receipts');
  } finally { f.sql.close(); }
});

test('a conflicting homework key returns a recoverable result and a fresh key prepares only the new content', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    const original = await h.service.prepare({}, 'create', h.request());
    const conflict = await h.service.prepare({}, 'create', h.request({ title: 'New homework' }));
    assert.equal(conflict.status, 'request_key_conflict');
    assert.match(conflict.message, /新的 requestKey/);
    assert.equal(conflict.operationId, undefined);
    assert.equal((await h.service.operation({}, original.operationId)).task.title, 'Exercises');
    assert.equal((await f.db.getLearningTasks()).length, 0);
    const recovered = await h.service.prepare({}, 'create', h.request({ title: 'New homework', requestKey: 'recovered_request_001' }));
    assert.equal(recovered.status, 'needs_confirmation');
    assert.notEqual(recovered.operationId, original.operationId);
    assert.equal(recovered.task.title, 'New homework');
    await h.service.finish({}, recovered.operationId, true);
    assert.deepEqual((await f.db.getLearningTasks()).map(task => task.title), ['New homework']);
    assert.equal((await h.service.operation({}, original.operationId)).status, 'pending');
    const completion = await h.service.prepare({}, 'complete', {
      requestKey: 'homework_request_001', taskId: recovered.task.taskId
    });
    assert.equal(completion.status, 'request_key_conflict');
    assert.equal((await f.db.getLearningTasks())[0].completedAt, 0);
  } finally { f.sql.close(); }
});

test('study drafts survive reload, cancel/expiry never save, and a failed commit rolls back task and receipt', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    const first = await h.service.prepare({}, 'create', h.request());
    const reloaded = studyTools(f);
    assert.equal((await reloaded.service.operation({}, first.operationId)).status, 'pending');
    const cancelled = reloaded.service.operationView(await reloaded.service.finish({}, first.operationId, false));
    assert.equal(cancelled.status, 'cancelled');
    assert.match(cancelled.message, /已取消/);
    assert.doesNotMatch(cancelled.message, /过期/);
    assert.equal((await h.service.finish({}, first.operationId, true)).status, 'cancelled');
    const expired = await h.service.prepare({}, 'create', h.request({ requestKey: 'expired_key_001' }));
    const body = JSON.parse(f.sql.prepare('SELECT body FROM assistant_study_operation WHERE id=?').get(expired.operationId).body);
    body.createdAt -= 31 * 60000;
    f.sql.prepare('UPDATE assistant_study_operation SET body=? WHERE id=?').run(JSON.stringify(body), body.id);
    const receipt = h.service.operationView(await h.service.operation({}, body.id));
    assert.equal(receipt.status, 'expired');
    assert.match(receipt.message, /已过期/);
    assert.doesNotMatch(receipt.message, /取消/);
    await assert.rejects(h.service.finish({}, body.id, true), /过期/);
    const failed = await h.service.prepare({}, 'create', h.request({ requestKey: 'failed_key_001' }));
    f.rejectCommit();
    await assert.rejects(h.service.finish({}, failed.operationId, true), /commit failed/);
    assert.equal((await f.db.getLearningTasks()).length, 0);
    assert.equal((await h.service.operation({}, failed.operationId)).status, 'pending');
  } finally { f.sql.close(); }
});

test('homework confirm rechecks a deleted/renamed course, deadline and duplicates made after preview', async () => {
  for (const mode of ['delete', 'rename', 'duplicate', 'deadline', 'reminder']) {
    const f = database();
    try {
      await seed(f.db); const h = studyTools(f);
      const draft = await h.service.prepare({}, 'create', h.request());
      if (mode === 'delete') f.sql.prepare('DELETE FROM subject WHERE id=?').run('math');
      if (mode === 'rename') f.sql.prepare('UPDATE subject SET name=? WHERE id=?').run('New Math', 'math');
      if (mode === 'duplicate') {
        const op = await h.service.operation({}, draft.operationId);
        await f.db.saveLearningTask({ ...op.task, id: 'manual-task' }, true);
      }
      if (mode === 'deadline' || mode === 'reminder') {
        const op = await h.service.operation({}, draft.operationId);
        if (mode === 'deadline') { op.task.allDay = false; op.task.dueAt = Date.now() - 1; }
        else op.task.remindAt = Date.now() - 1;
        f.sql.prepare('UPDATE assistant_study_operation SET body=? WHERE id=?').run(JSON.stringify(op), op.id);
      }
      await assert.rejects(h.service.finish({}, draft.operationId, true), /课程已变化|相同作业|截止时间已过|提醒时间已过/);
      assert.equal((await h.service.operation({}, draft.operationId)).status, 'pending');
      assert.equal((await f.db.getLearningTasks()).length, mode === 'duplicate' ? 1 : 0);
    } finally { f.sql.close(); }
  }
});

test('平台任务手动关联后在课程详情和小艺指向同一门课，重名、跨学期不串课', async () => {
  const f = database();
  try {
    await seed(f.db);
    const h = studyTools(f);
    await f.db.saveSubject(subject('math-also'));
    const link = { courseId: 'C', timetableId: 'a', timetableCode: table().code, subjectId: 'math',
      subjectName: 'Math', subjectCode: '' };
    await f.db.storeHomeworkBoard({ platform: 'rain', binding: 'local', updatedAt: Date.now(), parts: 1,
      courseLinks: [link], items: [{ id: '1', title: '习题', course: '离散-005', courseId: 'C', dueAt: 0, link: '' }] });
    const [task] = await f.db.getLearningTasks(true);
    const data = await f.db.getLearningContext();
    assert.ok(LearningTaskRules.belongsToSubject(task, data, 'a', 'math'));
    assert.equal(LearningTaskRules.belongsToSubject(task, data, 'a', 'math-also'), false);
    assert.equal(LearningTaskRules.belongsToSubject(task, data, 'b', 'other-subject'), false);
    for (const keyword of ['Math', '离散-005']) {
      const rows = await h.service.query({}, { action: 'tasks', subjectId: 'math', keyword });
      assert.equal(rows.total, 1);
      assert.deepEqual([rows.records[0].courseName, rows.records[0].subjectId, rows.records[0].readOnly], ['Math', 'math', true]);
      assert.ok(!JSON.stringify(rows).includes('platformCourseLink'));
    }
    assert.equal((await h.service.query({}, { action: 'tasks', subjectId: 'math-also' })).total, 0);
    h.state.selected = 'b';
    assert.equal((await h.service.query({}, { action: 'tasks' })).total, 0);
    data.timetables.find(t => t.id === 'a').code = 'BENBU:2026-20272';
    assert.equal(LearningTaskRules.belongsToSubject(task, data, 'a', 'math'), false);
    assert.equal((await f.db.getLearningTasks(true))[0].courseName, '离散-005');
  } finally { f.sql.close(); }
});

test('assistant queries visible platform summaries without links or permission to mark them complete', async () => {
  const f = database();
  try {
    await seed(f.db);
    const h = studyTools(f);
    const item = { id: 'unit', course: 'Math', courseId: 'c', title: '数理逻辑', dueAt: Date.now() + day,
      assessment: '考试', link: 'https://example.invalid/private' };
    f.db.getHomeworkBoards = async () => [{ platform: 'rain', binding: 'demo', updatedAt: Date.now(),
      items: [item, { ...item, id: 'expired', dueAt: Date.now() - 1 }, { ...item, id: 'hidden', hidden: true }] }];
    const list = await h.service.query({}, { action: 'tasks', subjectId: 'math' });
    assert.equal(list.total, 1);
    const row = list.records[0];
    assert.equal(row.readOnly, true);
    assert.equal(row.platform, 'rain');
    assert.equal(row.title, '数理逻辑');
    assert.ok(!JSON.stringify(list).includes(item.link));
    await assert.rejects(h.service.prepare({}, 'complete', { requestKey: 'complete_platform_01', taskId: row.taskId }), /平台作业/);
    await f.db.saveSubject(subject('math-also'));
    assert.equal((await h.service.query({}, { action: 'tasks', subjectId: 'math' })).total, 0);
    assert.equal((await h.service.query({}, { action: 'tasks' })).total, 1);
  } finally { f.sql.close(); }
});

test('task query distinguishes completion, deadline and active term and paginates actual tasks', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    await f.db.saveLearningTask(learningTask({ id: 'one', dueAt: h.service.day('2099-11-10'), allDay: true }), true);
    await f.db.saveLearningTask(learningTask({ id: 'two' }), true);
    await f.db.saveLearningTask(learningTask({ id: 'foreign', timetableId: 'b', subjectId: 'other-subject' }), true);
    await f.db.setLearningTaskCompleted('two', true);
    const due = await h.service.query({}, { action: 'tasks', dueDate: '2099-11-10' });
    assert.deepEqual(due.records.map(x => x.taskId), ['one']);
    const completed = await h.service.query({}, { action: 'tasks', status: 'completed', keyword: 'Math' });
    assert.deepEqual(completed.records.map(x => x.taskId), ['two']);
    const all = await h.service.query({}, { action: 'tasks', status: 'all', limit: 1 });
    assert.equal(all.total, 2); assert.equal(all.hasMore, true); assert.equal(all.nextOffset, 1);
    assert.equal((await h.service.query({}, { action: 'tasks', status: 'all', offset: 1, limit: 1 })).returned, 1);
    await assert.rejects(h.service.query({}, { action: 'tasks', status: 'invented' }), /status/);
  } finally { f.sql.close(); }
});

test('completion requires a current task ID and confirmation, cancels reminders, and cannot overwrite a later edit', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f);
    await f.db.saveLearningTask(learningTask({ id: 'one', remindAt: Date.now() + day }), true);
    const first = await h.service.prepare({}, 'complete', { requestKey: 'complete_key_001', taskId: 'one' });
    assert.equal((await f.db.getLearningTasks())[0].completedAt, 0);
    await f.db.saveLearningTask({ ...(await f.db.getLearningTasks())[0], title: 'Edited' }, false);
    await assert.rejects(h.service.finish({}, first.operationId, true), /已被修改/);
    assert.equal((await f.db.getLearningTasks())[0].completedAt, 0);
    const next = await h.service.prepare({}, 'complete', { requestKey: 'complete_key_002', taskId: 'one' });
    assert.equal((await h.service.finish({}, next.operationId, true)).status, 'saved');
    assert.ok((await f.db.getLearningTasks())[0].completedAt > 0);
    assert.deepEqual(h.state.cancelled, ['one']);
    const oldCompletion = (await f.db.getLearningTasks())[0].completedAt;
    await h.service.finish({}, next.operationId, true);
    assert.equal((await f.db.getLearningTasks())[0].completedAt, oldCompletion);
    assert.equal((await h.service.prepare({}, 'complete', { requestKey: 'complete_key_003', taskId: 'one' })).status, 'already_completed');
    await assert.rejects(h.service.prepare({}, 'complete', { requestKey: 'complete_key_004', taskId: 'missing' }), /找不到/);
  } finally { f.sql.close(); }
});

test('study deadlines use local dates, all-day semantics, relative weekdays and strict time validation', async () => {
  const f = database();
  try {
    await seed(f.db); const h = studyTools(f), now = new Date(2026, 9, 31, 4).getTime();
    assert.equal(h.service.date(h.service.day('11月10日', now)), '2026-11-10');
    assert.equal(h.service.date(h.service.day('01-02', now)), '2027-01-02');
    assert.equal(h.service.date(h.service.day('下周一', now)), '2026-11-02');
    assert.equal(h.service.date(h.service.day('tomorrow', now)), '2026-11-01');
    for (const value of ['2026-02-30', '2月30日', '下周', '0000-01-01']) assert.throws(() => h.service.day(value, now));
    for (const extra of [{ dueTime: '24:00' }, { dueDate: '', dueTime: '10:00' }, { remindDate: '2099-11-10' },
      { remindDate: '2099-11-11', remindTime: '12:00' }, { dueDate: '2000-01-01' }]) {
      await assert.rejects(h.service.prepare({}, 'create', h.request(extra)));
    }
    const timed = await h.service.prepare({}, 'create', h.request({ dueTime: '22:30', remindDate: '2099-11-10', remindTime: '20:00' }));
    assert.equal(timed.task.allDay, false); assert.equal(timed.task.dueTime, '22:30');
    assert.ok(timed.task.remindAt < timed.task.dueAt);
  } finally { f.sql.close(); }
});

test('task writes reject stale edits and resurrection, preserve delivered reminders, and use monotonic completion revisions', async () => {
  const f = database();
  try {
    await seed(f.db);
    const input = learningTask({ id: 'homework', remindAt: start, dueAt: start + day });
    await f.db.saveLearningTask(input, true);
    const saved = (await f.db.getLearningTasks())[0];
    await f.db.markLearningTaskNotified(saved.id, saved.remindAt);
    await f.db.saveLearningTask({ ...saved, title: 'Changed' }, false);
    const notified = (await f.db.getLearningTasks())[0];
    assert.equal(notified.notifiedAt, saved.remindAt);
    assert.equal(notified.title, 'Changed');
    await assert.rejects(f.db.saveLearningTask(saved, false), /待办已变化/);
    // Even two writes in the same clock tick must invalidate an editor snapshot.
    const clock = Date.now;
    Date.now = () => notified.updatedAt;
    try { await f.db.setLearningTaskCompleted(saved.id, true); } finally { Date.now = clock; }
    const done = (await f.db.getLearningTasks())[0];
    assert.equal(done.updatedAt, notified.updatedAt + 1);
    assert.ok(done.completedAt > 0);
    await assert.rejects(f.db.saveLearningTask(notified, false), /待办已变化/);
    await f.db.setLearningTaskCompleted(saved.id, false);
    assert.equal((await f.db.getLearningTasks())[0].completedAt, 0);
    await f.db.deleteLearningTask(saved.id);
    await assert.rejects(f.db.saveLearningTask(done, false), /不存在/);
    await assert.rejects(f.db.setLearningTaskCompleted(saved.id, true), /不存在/);
    assert.deepEqual(await f.db.getLearningTasks(), []);
  } finally { f.sql.close(); }
});

test('task creation validates associations atomically; deleting a class or timetable preserves existing task contents', async () => {
  const f = database();
  try {
    await seed(f.db);
    await assert.rejects(f.db.saveLearningTask(learningTask({ subjectId: 'other-subject' }), true), /课程已变化/);
    await assert.rejects(f.db.saveLearningTask(learningTask({ kind: 'REVIEW', examId: 'old-one' }), true), /考试已变化/);
    await assert.rejects(f.db.saveLearningTask(learningTask({ timetableId: 'removed' }), true), /课表已变化/);
    await f.db.saveLearningTask(learningTask({ id: 'retained' }), true);
    const before = await f.db.getLearningTasks();
    await f.db.deleteEvent('old-one');
    assert.deepEqual(await f.db.getLearningTasks(), before);
    await f.db.deleteTimetablesCascade(['a']);
    assert.deepEqual(await f.db.getLearningTasks(), before);
    await f.db.saveLearningTask({ ...before[0], title: 'Still editable' }, false);
    assert.equal((await f.db.getLearningTasks())[0].title, 'Still editable');
  } finally { f.sql.close(); }
});

test('exam rescheduling moves only pending associated tasks and rolls back the entire batch on failure', async () => {
  const f = database();
  try {
    await seed(f.db);
    const exam = (await f.db.getLearningContext()).events.find(e => e.id === 'exam');
    for (const id of ['pending-a', 'pending-b', 'completed']) {
      await f.db.saveLearningTask(learningTask({ id, kind: 'REVIEW', examId: exam.id,
        dueAt: exam.from - day, remindAt: exam.from - day - 3600000 }), true);
    }
    await f.db.setLearningTaskCompleted('completed', true);
    const before = await f.db.getLearningTasks();
    exam.from += 2 * day; exam.to += 2 * day;
    await f.db.saveEvent(exam);
    await assert.rejects(f.db.shiftLearningTasksForExam(exam.id, exam.from - 1), /考试已变化/);
    f.sql.exec("CREATE TRIGGER fail_shift BEFORE UPDATE ON learning_task WHEN OLD.id='pending-b' BEGIN SELECT RAISE(ABORT, 'disk full'); END");
    await assert.rejects(f.db.shiftLearningTasksForExam(exam.id, exam.from), /disk full/);
    assert.deepEqual(await f.db.getLearningTasks(), before);
    f.sql.exec('DROP TRIGGER fail_shift');
    await f.db.shiftLearningTasksForExam(exam.id, exam.from);
    const after = await f.db.getLearningTasks();
    for (const task of after) {
      const original = before.find(t => t.id === task.id);
      if (task.completedAt) assert.deepEqual(task, original);
      else {
        assert.equal(task.dueAt, original.dueAt + 2 * day);
        assert.equal(task.remindAt, original.remindAt + 2 * day);
        assert.equal(task.examAt, exam.from);
      }
    }
    await f.db.shiftLearningTasksForExam(exam.id, exam.from);
    assert.deepEqual(await f.db.getLearningTasks(), after);
  } finally { f.sql.close(); }
});

test('task backup is a strict snapshot and restore rolls task rows back alongside schedules and settings', async () => {
  const f = database();
  try {
    await seed(f.db);
    await f.db.saveLearningTask(learningTask({ id: 'original' }), true);
    const tasks = [];
    await f.db.createBackupSnapshot(tasks);
    assert.equal(tasks[0].id, 'original');
    const restoreTask = { ...tasks[0], id: 'restored-task', timetableId: 'restored-table', subjectId: '' };
    const schedule = { timetable: table('restored-table'), subjects: [], events: [], importBase: [] };
    await assert.rejects(f.db.restoreBackup([schedule], 'failed-task', async () => { throw Error('settings failed'); }, [restoreTask]), /settings failed/);
    assert.equal(await f.db.getTimetableById('restored-table'), undefined);
    assert.deepEqual(await f.db.getLearningTasks(), tasks);
    assert.equal(await f.db.hasBackupReceipt('failed-task'), false);
    await f.db.restoreBackup([schedule], 'tasks-restored', async () => {}, [restoreTask]);
    assert.equal((await f.db.getLearningTasks()).length, 2);
    assert.equal(await f.db.hasBackupReceipt('tasks-restored'), true);
    const create = f.db.store.createTransaction;
    f.db.store.createTransaction = async () => {
      const tx = await create(); const query = tx.query;
      tx.query = async pred => pred.table === 'learning_task' ? { goToNextRow() { throw Error('cursor failed'); }, close() {} } : query(pred);
      return tx;
    };
    const exported = [];
    await assert.rejects(f.db.createBackupSnapshot(exported), /row read failed/);
    assert.deepEqual(exported, []);
  } finally { f.sql.close(); }
});

test('an ICS file merged into a timetable updates same-name same-time entries in place and adds the rest', async () => {
  const f = database();
  try {
    await seed(f.db);
    const selected = [];
    const { TimetableIcsImporter } = load('feature/timetable/data/TimetableIcsImporter.ets', {
      '../../../common/db/RdbHelper': { RdbHelper: { getInstance: () => f.db } },
      './TimetableSelectionStore': { TimetableSelectionStore: {
        getInstance: () => ({ init: async () => {}, save: async id => selected.push(id) })
      } }
    });
    f.sql.exec("UPDATE events SET name = 'Math' WHERE id = 'old-one'");
    const before = f.snapshot();
    const history = await f.db.getTimetableHistory('a');
    const stamp = ms => { const d = new Date(ms); const p = n => String(n).padStart(2, '0');
      return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}T${p(d.getHours())}${p(d.getMinutes())}00`; };
    const vevent = (uid, from, to, summary, extra = []) => ['BEGIN:VEVENT', 'UID:' + uid, 'DTSTART:' + stamp(from),
      'DTEND:' + stamp(to), 'SUMMARY:' + summary, ...extra, 'END:VEVENT'];
    const old = event('old-one');
    const ics = ['BEGIN:VCALENDAR', 'VERSION:2.0',
      ...vevent('a', old.from, old.to, 'Math', ['LOCATION:B202', 'DESCRIPTION:教师：Li']),
      ...vevent('b', old.from + 7 * day, old.to + 7 * day, 'Math'),
      ...vevent('c', old.from + 2 * day, old.to + 2 * day, 'Physics'),
      'END:VCALENDAR'].join('\r\n');
    const result = await TimetableIcsImporter.importText({}, ics, 'Imported', 'a');
    assert.equal(result.success, true, result.message);
    assert.equal(result.timetableId, 'a');
    assert.deepEqual(selected, [], 'merging keeps the current timetable selection');
    const merged = await f.db.getTimetableHistory('a');
    assert.deepEqual(merged.versions[0].snapshot, history.current);
    const after = f.snapshot();
    assert.equal(after[0].length, before[0].length, 'no timetable is created');
    const replaced = after[2].find(row => row.id === 'old-one');
    assert.equal(replaced.place, 'B202');
    assert.equal(replaced.teacher, 'Li');
    assert.equal(replaced.rowid, before[2].find(row => row.id === 'old-one').rowid, 'updated in place');
    assert.equal(replaced.subjectId, 'math', 'the user subject is kept');
    for (const id of ['old-two', 'exam', 'memo', 'other-table']) {
      assert.deepEqual(after[2].find(row => row.id === id), before[2].find(row => row.id === id));
    }
    const added = after[2].filter(row => !before[2].some(old => old.id === row.id));
    assert.deepEqual(added.map(row => row.name).sort(), ['Math', 'Physics']);
    assert.equal(added.find(row => row.name === 'Math').subjectId, 'math', 'an existing subject is reused by name');
    assert.deepEqual(after[1].filter(row => row.timetableId === 'a').map(row => row.name).sort(), ['Math', 'Physics']);
    const again = await TimetableIcsImporter.importText({}, ics, 'Imported', 'a');
    assert.equal(again.eventCount, 0, 'importing the same file twice changes nothing');
    assert.deepEqual(await f.db.getTimetableHistory('a'), merged);
    assert.equal(f.snapshot()[2].length, after[2].length);
  } finally { f.sql.close(); }
});

test('linking a timetable to a term updates it with the merge and refuses a term held by another timetable', async () => {
  const f = database();
  try {
    await seed(f.db);
    const link = Object.assign(table('b'), { code: 'SHENZHEN:2026-20271', startTime: start + 7 * day,
      endTime: start + 70 * day - 1 });
    link.scheduleStructure = periods(benbuTimes);
    const inserted = event('school', EasEventType.CLASS, 'b', 14 * day);
    await f.db.applyTimetableMerge('b', [], [inserted], [], [], [entry(inserted)], undefined, link);
    const row = f.sql.prepare('SELECT * FROM timetable WHERE id = ?').get('b');
    assert.equal(row.code, 'SHENZHEN:2026-20271');
    assert.equal(row.startTime, start + 7 * day);
    assert.equal(row.endTime, start + 70 * day - 1);
    assert.equal(row.name, 'Term b', 'the name stays');
    assert.deepEqual(periodRows(EasTimetable.decodeStructure(row.scheduleStructure)), benbuTimes);
    const before = f.snapshot();
    const taken = Object.assign(table('b'), { code: 'BENBU:2026-20271' });
    await assert.rejects(f.db.applyTimetableMerge('b', [], [event('x', EasEventType.CLASS, 'b', 21 * day)], [], [], [],
      undefined, taken), /already holds this term/);
    assert.deepEqual(f.snapshot(), before, 'a refused link writes nothing');
  } finally { f.sql.close(); }
});

test('demo import persists all subjects and sessions for the recent detail page using real SQL', async () => {
  const f = database();
  try {
    const { DemoAccount } = load('feature/eas/demo/DemoAccount.ets');
    const { DemoTimetableData: data } = load('feature/eas/demo/DemoTimetableData.ets');
    const { TimetableResolver } = load('feature/timetable/data/TimetableResolver.ets');
    await f.db.saveTimetable(Object.assign(table('real'), {
      code: 'SHENZHEN:2026-20271', startTime: new Date(2026, 8, 7).getTime()
    }));
    const plan = await EasTimetableImporter.buildImport(f.db, DemoAccount.createSession(), data.term(),
      data.courses(data.term()), data.schedule(), data.startDate());
    await EasTimetableImporter.savePlan(f.db, plan);
    const recent = await TimetableResolver.getRecent(f.db, new Date(2026, 10, 16).getTime(), data.CODE);
    assert.equal(recent.id, plan.timetable.id);
    const restored = await f.db.getTimetableById(recent.id, true);
    const subjects = await f.db.getSubjectsOfTimetable(restored.id);
    assert.equal(subjects.length, 21);
    let sessions = 0;
    for (const subject of subjects) sessions += (await f.db.getClassesOfSubject(subject.id)).length;
    assert.equal(sessions, 193);
    assert.equal((await f.db.getEventsOfTimetable(restored.id, true)).length, 193);
    assert.equal((await f.db.getTimetables()).length, 2);
  } finally { f.sql.close(); }
});

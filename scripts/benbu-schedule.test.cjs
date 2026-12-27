const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
class Predicates {
  constructor(table) { this.table = table; this.filters = {}; }
  equalTo(key, value) { this.filters[key] = value; return this; }
}
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file);
  const out = {};
  cache.set(file, out);
  const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'exports', js)(name => {
    if (name === '@kit.ArkData') return { relationalStore: { RdbPredicates: Predicates } };
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (name.startsWith('@kit.')) return {};
    return load(path.resolve(path.dirname(file), name + '.ets'));
  }, out);
  return out;
}
const { EasTimetable } = load('common/model/timetable/TimetableModels.ets');
const { RdbHelper } = load('common/db/RdbHelper.ets');
const { EasTimetableImporter } = load('feature/eas/EasTimetableImporter.ets');
const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
const { EasCourseItem, EasTermItem } = load('feature/eas/model/EasModels.ets');
const code = 'BENBU:2026-20271';
const full = EasTimetable.getBenbuTimeStructure();
const prefix = count => EasTimetable.getBenbuTimeStructure().slice(0, count);

test('only exact prefixes of the Benbu undergraduate schedule are completed', () => {
  for (let count = 1; count < 12; count++) {
    const short = prefix(count);
    assert.deepEqual(EasTimetable.completeBenbuSchedule(code, short), full);
    assert.equal(short.length, count);
    short[count - 1].to.minute++;
    assert.equal(EasTimetable.completeBenbuSchedule(code, short), undefined);
  }
  for (const other of ['', 'LOCAL:my', 'DEMO:' + code, 'BENBU:custom', 'BENBU:2025-20271',
    'BENBU:GRAD:2026-20271', 'WEIHAI:2026-20271', 'SHENZHEN:2026-20271']) {
    assert.equal(EasTimetable.completeBenbuSchedule(other, prefix(4)), undefined, other);
  }
  for (const schedule of [[], full, [...full, full[0]], full.slice(1)]) {
    assert.equal(EasTimetable.completeBenbuSchedule(code, schedule), undefined);
  }
});

test('repair only updates the untouched schedule, retaining event times and concurrent edits', async () => {
  const db = new RdbHelper();
  const short = EasTimetable.encodeStructure(prefix(8));
  const rows = ['unchanged', 'edited'].map(id => ({ id, code, scheduleStructure: short }));
  db.getTimetables = async () => rows.map(row => ({
    ...row, scheduleStructure: EasTimetable.decodeStructure(row.scheduleStructure)
  }));
  let changes = 0;
  const edited = prefix(8);
  edited[3].from.minute--;
  db.store = { update: async (patch, predicate) => {
    assert.equal(predicate.table, 'timetable');
    assert.deepEqual(Object.keys(patch), ['scheduleStructure']);
    assert.equal(predicate.filters.code, code);
    rows[1].scheduleStructure = EasTimetable.encodeStructure(edited);
    const entry = rows.find(row => Object.entries(predicate.filters).every(([key, value]) => row[key] === value));
    if (!entry) return 0;
    Object.assign(entry, patch);
    return ++changes;
  } };
  await db.repairLegacyBenbuTimetables();
  assert.equal(rows[0].scheduleStructure, EasTimetable.encodeStructure(full));
  assert.equal(rows[1].scheduleStructure, EasTimetable.encodeStructure(edited));
  await db.repairLegacyBenbuTimetables();
  assert.equal(changes, 1);
});

test('a short Benbu schedule can import newly announced periods 11 and 12 without truncating an evening class', async () => {
  const session = Object.assign(new EasSession(), { campus: EasCampus.BENBU });
  const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '1' });
  const course = Object.assign(new EasCourseItem(), {
    name: '晚课', dayOfWeek: 1, beginSection: 11, sectionCount: 2, weekNumbers: [1]
  });
  const db = { getTimetableByEasCode: async () => undefined, getSubjectsOfTimetable: async () => [] };
  const plan = await EasTimetableImporter.buildImport(db, session, term, [course], prefix(8), new Date(2026, 7, 31).getTime());
  assert.deepEqual(plan.timetable.scheduleStructure, full);
  assert.equal(plan.events.length, 1);
  assert.equal(plan.events[0].from, new Date(2026, 7, 31, 20, 30).getTime());
  assert.equal(plan.events[0].to, new Date(2026, 7, 31, 22, 15).getTime());
});

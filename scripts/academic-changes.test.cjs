const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const modules = new Map();
const files = new Map();
const accounts = new Map();
let current;
let interruptWrite;
let shortWrite = false;
const io = {
  accessSync: file => files.has(file),
  stat: async file => ({ size: Buffer.byteLength(files.get(file)) }),
  readText: async file => files.get(file),
  OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
  open: async file => ({ fd: file }),
  async write(file, bytes) {
    files.set(file, Buffer.from(bytes).toString());
    interruptWrite?.();
    return bytes.byteLength - (shortWrite ? 1 : 0);
  },
  close: async () => {},
  renameSync: (file, target) => { files.set(target, files.get(file)); files.delete(file); },
  unlinkSync: file => files.delete(file)
};
function load(file) {
  file = path.resolve(root, file);
  if (modules.has(file)) return modules.get(file);
  const output = {};
  modules.set(file, output);
  const source = fs.readFileSync(file, 'utf8');
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const req = name => {
    if (name === '@kit.CoreFileKit') return { fileIo: io };
    if (name === '@kit.ArkTS') return { util: { TextEncoder: class {
      encodeInto(value) { return new TextEncoder().encode(value); }
    } } };
    if (name.endsWith('/TimetableHistoryAccount')) return { TimetableHistoryAccount: {
      async key(session) {
        const id = session.stuId || session.username;
        if (!accounts.has(id)) accounts.set(id, 'owner' + accounts.size);
        return accounts.get(id);
      }
    } };
    if (name.endsWith('/EasSessionStore')) return { EasSessionStore: {
      getInstance: () => ({ load: async () => current })
    } };
    return load(path.resolve(path.dirname(file), name + '.ets'));
  };
  new Function('exports', 'require', js)(output, req);
  return output;
}
const { EasExamItem, EasCourseScoreItem } = load('feature/eas/model/EasModels.ets');
const { AcademicChanges: changes } = load('feature/eas/data/AcademicChanges.ets');
const { AcademicChangeStore: store } = load('feature/eas/AcademicChangeStore.ets');
const score = (text, code = 'C01', term = '秋') => Object.assign(new EasCourseScoreItem(), {
  finalScoresText: text, courseCode: code, courseName: '合成课程', termName: term
});
const exam = (date = '2026-12-20', room = 'A101', type = '期末', time = '09:00-11:00') =>
  Object.assign(new EasExamItem(), { courseCode: 'C01', courseName: '合成课程', examDate: date,
    examTime: time, examType: type, examLocation: room });
const scoreList = (...items) => changes.scores(items, false);
const compareExams = (a, b) => changes.compare(changes.exams(a), changes.exams(b), true);
const term = { yearCode: '2026-2027', termCode: '1' };
const user = (id, campus = 'SHENZHEN', type = '1') => ({
  stuId: id, campus, username: 'private-login', getStudentType: () => type, isLogin: () => true, sessionGeneration: 1
});
const record = (rows, kind = 'NORMAL', selected = term, session = current, active = () => true) =>
  store.record({ cacheDir: 'app-cache' }, session, selected, kind, rows, active);
test.beforeEach(() => {
  files.clear();
  current = user('private-student-id');
  interruptWrite = undefined;
  shortWrite = false;
});

test('first successful query is silent, pending grades are ignored and later values are reported once', async () => {
  assert.deepEqual(await record(scoreList(score('72'), score('待定', 'C02'))), []);
  const rows = scoreList(score('0', 'C02'), score('81'), score('通过', 'C03'), score('—', 'C04'));
  const result = await record(rows);
  assert.deepEqual(result.map(r => [r.index, r.label, r.detail]), [
    [0, '新成绩', '0'], [1, '成绩更正', '72 → 81'], [2, '新成绩', '通过']
  ]);
  assert.deepEqual(await record(rows), []);
  assert.deepEqual(await record(scoreList(score('通过', 'C03'), score('81.0'), score('0', 'C02'))), []);
  assert.equal(files.size, 1);
  assert.doesNotMatch(JSON.stringify([...files]), /private-student-id|private-login/);
});

test('an empty baseline differs from no baseline, and account, campus, program, term and type are isolated', async () => {
  const first = current;
  assert.deepEqual(await record([]), []);
  const rows = scoreList(score('80'));
  assert.deepEqual(await record(rows, 'MIDTERM'), []);
  assert.deepEqual(await record(rows, 'NORMAL', { ...term, termCode: '2' }), []);
  for (current of [user('second'), user(first.stuId, 'WEIHAI'), user(first.stuId, 'SHENZHEN', '2')]) {
    assert.deepEqual(await record(rows), []);
  }
  current = { ...first, sessionGeneration: 2 };
  assert.equal((await record(rows))[0].label, '新成绩');
  assert.equal((await record(scoreList(score('90')), 'MIDTERM'))[0].detail, '80 → 90');
  assert.equal(files.size, 6);
});

test('all-term grades distinguish retakes and resolve reordered rows before comparing changed results', () => {
  const before = changes.scores([score('78'), score('83', 'C01', '春'), score('60')], true);
  const after = changes.scores([score('83', 'C01', '春'), score('60'), score('80')], true);
  const diffs = changes.compare(before, after, false);
  assert.equal(diffs.length, 1);
  assert.equal(diffs[0].detail, '78 → 80');
  assert.equal(diffs[0].title, '合成课程 · 秋');
  assert.deepEqual(changes.compare(scoreList(score('71'), score('80')), scoreList(score('82'), score('83')), false), []);
});

test('exam changes include pending to confirmed, date and time moves, room updates and a new exam category', () => {
  const before = [exam('', '待定', '期末', ''), exam('2026-12-20', 'A101', '期中')];
  const after = [exam(), exam('2026-12-21', 'B202', '期中', '13:30–15:00'), exam('2026-12-22', 'A103', '补考')];
  const rows = compareExams(before, after);
  assert.deepEqual(rows.map(row => row.label), ['时间已定', '考试改期', '新增考试']);
  assert.match(rows[0].detail, /待定 → 2026-12-20 09:00–11:00\n待定 → A101/);
  assert.match(rows[1].detail, /2026-12-20 09:00–11:00 → 2026-12-21 13:30–15:00\nA101 → B202/);
  assert.equal(rows[2].title, '合成课程 · 补考');
  assert.equal(compareExams([exam()], [exam(undefined, 'B102')])[0].label, '考场变更');
  assert.deepEqual(compareExams([exam()], [exam('2026年12月20日', ' A101 ', '期末', '9：00至11：00')]), []);
  assert.deepEqual(compareExams([exam()], []), []);
});

test('exam changes preserve the original query index across multiple sittings of one course', () => {
  const rows = compareExams([exam(), exam('2026-12-21')], [exam('2026-12-21'), exam('2026-12-23')]);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].index, 1);
  assert.match(rows[0].detail, /^2026-12-20 .* → 2026-12-23/);
});

test('demo, unverified accounts and expired or replaced sessions cannot write the baseline', async () => {
  const first = current;
  const baseline = scoreList(score('60'));
  await record(baseline);
  for (const saved of [{ ...first, sessionGeneration: 2 }, user('other'), undefined,
    { ...first, loginExpired: true }, { ...first, demoMode: true }]) {
    current = saved;
    assert.deepEqual(await record(scoreList(score('80')), 'NORMAL', term, first), []);
  }
  current = first;
  assert.deepEqual(await record([], 'NORMAL', term, { ...first, demoMode: true }), []);
  assert.deepEqual(await record([], 'NORMAL', term, { ...first, stuId: '', username: '' }), []);
  assert.equal(files.size, 1);
  assert.equal((await record(scoreList(score('88'))))[0].detail, '60 → 88');
});

test('a late response or incomplete cache write cannot replace a valid baseline, bad cache resets quietly', async () => {
  await record(scoreList(score('60')));
  let active = true;
  interruptWrite = () => { active = false; };
  assert.deepEqual(await record(scoreList(score('80')), 'NORMAL', term, current, () => active), []);
  interruptWrite = undefined;
  shortWrite = true;
  assert.deepEqual(await record(scoreList(score('82'))), []);
  shortWrite = false;
  assert.equal(files.size, 1);
  assert.equal((await record(scoreList(score('90'))))[0].detail, '60 → 90');
  files.set([...files.keys()][0], '{broken');
  assert.deepEqual(await record(scoreList(score('75'))), []);
  assert.equal((await record(scoreList(score('76'))))[0].detail, '75 → 76');
});

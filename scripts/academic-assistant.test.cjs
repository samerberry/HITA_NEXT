const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

// Exercise the same models, term selection and credit calculations as the app. No account or network is used.
const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
function load(name) {
  const file = path.resolve(root, name + '.ets');
  if (cache.has(file)) return cache.get(file).exports;
  const mod = { exports: {} };
  cache.set(file, mod);
  const compiled = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', compiled)(id => {
    if (id.startsWith('@kit.') || id.includes('/theme/')) return {};
    assert.ok(id.startsWith('.'), id);
    return load(path.resolve(path.dirname(file), id));
  }, mod, mod.exports);
  return mod.exports;
}

const { AcademicAssistant } = load('feature/assistant/AcademicAssistant');
const { EasSession, EasCampus } = load('feature/eas/EasSession');
const { EasTermItem, EasCourseScoreItem } = load('feature/eas/model/EasModels');
const { EasDataProvider } = load('feature/eas/EasDataProvider');
const { EasSessionStore } = load('feature/eas/EasSessionStore');
const { ScoreService } = load('feature/eas/ScoreService');
const { CreditService } = load('feature/credit/CreditService');
const { OfficialCreditProgress } = load('feature/credit/CreditModels');
const { WeihaiPlanService, WeihaiStudyPlan } = load('feature/credit/WeihaiStudyPlan');
const { CreditGoalStore } = load('feature/credit/CreditGoalStore');
const { TimetableHistoryAccount } = load('feature/timetable/data/TimetableHistoryAccount');
const { TimetableSelectionStore } = load('feature/timetable/data/TimetableSelectionStore');
const { EasTermSubject } = load('common/model/timetable/TimetableModels');
const { RdbHelper } = load('common/db/RdbHelper');
const query = (action, params = {}) => AcademicAssistant.query({}, { action, ...params });
const score = (courseCode, courseName, finalScoresText) =>
  Object.assign(new EasCourseScoreItem(), { courseCode, courseName, finalScoresText, schoolName: 'private', credits: 3 });
const terms = [
  { yearCode: '2026-2027', termCode: '2', yearName: '2027', termName: '春' },
  { yearCode: '2025-2026', termCode: '2', yearName: '2026', termName: '春' },
  { yearCode: '2026-2027', termCode: '1', yearName: '2026', termName: '秋', isCurrent: true }
].map(row => Object.assign(new EasTermItem(), row));

function harness(t, campus = EasCampus.WEIHAI) {
  const session = Object.assign(new EasSession(), { campus, sessionGeneration: 2, username: 'private-user',
    stuId: 'private-id', webCookies: new Map([['session', 'private-cookie']]) });
  const state = { session, latest: session, terms: 0 };
  const store = EasSessionStore.getInstance();
  t.mock.method(store, 'init', async () => {});
  t.mock.method(store, 'loadPreferred', async () => state.latest);
  t.mock.method(EasDataProvider.prototype, 'getAllTerms', async () => { state.terms++; return terms; });
  t.mock.method(EasDataProvider.prototype, 'getShenzhenTeachingTerms', async () => { state.terms++; return terms; });
  return state;
}

test('grades filter before pagination, retain repeats and raw grade text, and never expose session or unrelated fields', async t => {
  harness(t);
  const calls = t.mock.method(ScoreService.prototype, 'query', async () => ({
    items: [score('A1', '其他', '90'), score('M1', '高数', '通过'), score('M1', '高数', '0')], summary: 'private'
  }));
  const first = await query('grades', { keyword: ' ｍ１ ', limit: 1 });
  assert.equal(first.campus, '威海');
  assert.equal(first.term, '2026秋');
  assert.deepEqual(first.records, [{ courseName: '高数', courseCode: 'M1', score: '通过' }]);
  assert.deepEqual([first.total, first.returned, first.hasMore, first.nextOffset], [2, 1, true, 1]);
  const last = await query('grades', { keyword: '高 数', offset: first.nextOffset });
  assert.equal(last.records[0].score, '0');
  assert.deepEqual([last.hasMore, last.nextOffset], [false, -1]);
  assert.doesNotMatch(JSON.stringify(first), /private|username|webCookies|stuId/);
  assert.deepEqual(calls.mock.calls[0].arguments.slice(1), [terms[2], 'NORMAL', false]);
});

test('explicit semesters and previous term use school terms, not the system year or next enrolment term', async t => {
  harness(t);
  const calls = t.mock.method(ScoreService.prototype, 'query', async () => ({ items: [] }));
  const reply = await query('grades', { term: '上学期', status: 'midterm' });
  assert.deepEqual([reply.status, reply.term, reply.scope, reply.total], ['success', '2026春', '期中成绩', 0]);
  assert.deepEqual(calls.mock.calls[0].arguments.slice(1), [terms[1], 'MIDTERM', false]);
  assert.equal((await query('grades', { term: '2026年秋季学期' })).term, '2026秋');
  assert.equal((await query('grades', { term: '1999春' })).status, 'unavailable');
  assert.equal(calls.mock.callCount(), 2);
});

test('invalid input and expired or missing sessions do not issue school requests', async t => {
  const state = harness(t);
  for (const params of [{ keyword: {} }, { status: 'tasks' }, { offset: -1 }, { limit: '1.5' }, { limit: 51 }]) {
    assert.equal((await query('grades', params)).status, 'invalid_params');
  }
  state.session.loginExpired = true;
  assert.equal((await query('grades')).status, 'login_required');
  state.latest = undefined;
  assert.equal((await query('credits')).status, 'login_required');
  assert.equal(state.terms, 0);
});

test('account changes and school errors never produce stale data, false empty results or raw errors', async t => {
  const state = harness(t);
  let error = '';
  t.mock.method(ScoreService.prototype, 'query', async () => {
    if (error) throw Error(error);
    state.latest = Object.assign(new EasSession(), state.session, { stuId: 'new-user' });
    return { items: [score('X', 'private', '99')] };
  });
  const stale = await query('grades');
  assert.equal(stale.status, 'unavailable');
  assert.equal(stale.records, undefined);
  error = 'private-auth-header';
  const failure = await query('grades');
  assert.equal(failure.status, 'unavailable');
  assert.doesNotMatch(JSON.stringify(failure), /private/);
  error = '教务会话已失效，请重新登录';
  assert.equal((await query('grades')).status, 'login_required');
});

test('Shenzhen uses the credit endpoint current term, omits unknown credits, and excludes current groups from historical results', async t => {
  const state = harness(t, EasCampus.SHENZHEN);
  t.mock.method(CreditService.prototype, 'query', async (_session, term) => Object.assign(new OfficialCreditProgress(), {
    context: { planId: 'private' }, records: [{ name: 'private' }], term: term?.getCode() || 'now', currentTerm: 'now',
    completed: 45, required: 160, categories: [{ name: '限选', required: 8, remainingKnown: false, completed: 0, remaining: 0 }],
    groups: [{ name: '数学', required: 4, creditsKnown: true, completed: 2 }]
  }));
  const result = await query('credits');
  assert.deepEqual(result.summary, { completed: 45, required: 160 });
  assert.deepEqual(result.records, [{ category: '限选', required: 8 }, { group: '数学', required: 4, completed: 2 }]);
  assert.equal(state.terms, 0);
  assert.doesNotMatch(JSON.stringify(result), /private|planId/);
  const past = await query('credits', { term: '上学期' });
  assert.equal(past.records.length, 1);
  assert.equal(past.term, '2026春');
});

test('Shenzhen grades do not switch to the next term during course enrolment', async t => {
  harness(t, EasCampus.SHENZHEN);
  t.mock.method(ScoreService.prototype, 'query', async () => ({ items: [] }));
  const result = await query('grades');
  assert.equal(result.term, '2026秋');
  assert.equal(EasDataProvider.prototype.getAllTerms.mock.callCount(), 0);
  assert.equal(EasDataProvider.prototype.getShenzhenTeachingTerms.mock.callCount(), 1);
});

test('Weihai estimates only from matched credits and distinguishes local targets and claims', async t => {
  harness(t);
  const plan = new WeihaiStudyPlan();
  plan.profileKey = 'private';
  plan.groups = ['数学'];
  plan.groupTargets.set('数学', 10);
  plan.reconcile([score('M', '数学课', '通过'), score('X', '外部课', '85')]);
  t.mock.method(WeihaiPlanService.prototype, 'query', async () => plan);
  t.mock.method(TimetableHistoryAccount, 'key', async () => 'test');
  t.mock.method(CreditGoalStore.prototype, 'init', async () => {});
  t.mock.method(CreditGoalStore.prototype, 'planTarget', async key => key === '2:private' ? 150 : 0);
  t.mock.method(CreditGoalStore.prototype, 'loadClaims', async key =>
    key === CreditGoalStore.claimKey('test', 'private') ? [{ source: 'M', target: 'group:数学' }] : []);
  const result = await query('credits', { keyword: '数学' });
  assert.deepEqual(result.summary, { earned: 6, matched: 3, manualTarget: 150, estimatedRemaining: 147 });
  assert.ok(result.notices.join().includes('手动关联'));
  assert.deepEqual(result.records.at(-1), { group: '数学', required: 10, matched: 3 });
  assert.doesNotMatch(JSON.stringify(result), /private|外部课|85/);
  assert.equal((await query('credits', { term: '上学期' })).status, 'invalid_params');
  plan.scoresReady = false;
  const incomplete = await query('credits');
  assert.equal(incomplete.summary.earned, undefined);
  assert.equal(incomplete.summary.estimatedRemaining, undefined);
  assert.match(incomplete.notices.join(), /无法计算/);
});

test('local timetable statistics are scoped to the selected timetable and cannot be mistaken for earned credits', async t => {
  harness(t, EasCampus.BENBU);
  const db = RdbHelper.getInstance();
  const timetable = { code: 'BENBU:2026-20271' };
  t.mock.method(TimetableSelectionStore, 'loadForQuery', async () => 'selected');
  t.mock.method(db, 'init', async () => {});
  t.mock.method(db, 'getTimetableHistory', async id => {
    assert.equal(id, 'selected');
    return { current: { timetable, subjects: [Object.assign(new EasTermSubject(), { name: 'private', credit: 3 })] } };
  });
  const result = await query('credits');
  assert.deepEqual(result.summary, { scheduled: 3 });
  assert.match(result.scope, /预计学分.*不代表已获/);
  assert.doesNotMatch(JSON.stringify(result), /private/);
  timetable.code = 'WEIHAI:2026-20271';
  assert.equal((await query('credits')).status, 'unavailable');
});

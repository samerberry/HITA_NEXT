const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main');
const read = file => fs.readFileSync(path.resolve(root, file), 'utf8');
const profile = JSON.parse(read('resources/base/profile/insight_intent.json')).insightIntents;

function load(file, deps) {
  const mod = { exports: {} };
  const compiled = ts.transpileModule(read(file), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', compiled)(id => {
    const key = path.basename(id);
    assert.ok(Object.hasOwn(deps, key), 'Unexpected executor dependency ' + id);
    return deps[key];
  }, mod, mod.exports);
  return mod.exports;
}

function harness() {
  const calls = [];
  const logs = [];
  const state = { reply: { status: 'success', records: [] } };
  const ctx = {};
  class StudyInputError extends Error {}
  const log = (...args) => logs.push(args);
  const deps = {
    '@kit.AbilityKit': { InsightIntentExecutor: class {} },
    '@kit.PerformanceAnalysisKit': { hilog: { info: log, error: log } },
    StudyAssistantService: { StudyInputError }
  };
  const execution = load('ets/feature/assistant/TimetableExecutionContext.ets', deps);
  deps.TimetableExecutionContext = execution;
  const context = execution.TimetableExecutionContext;
  context.attach(ctx, Promise.resolve());
  context.current().setStudyOpener(async () => calls.push(['unexpected confirmation']));
  const mock = label => async (host, params) => {
    calls.push([label, host, params]);
    if (state.switchContext) context.attach({}, Promise.resolve());
    if (state.error) throw state.error;
    return state.reply;
  };
  deps.AcademicAssistant = { AcademicAssistant: { query: mock('academic') } };
  deps.ContactAssistant = { ContactAssistant: { query: mock('contacts') } };
  deps.RoomAssistant = { RoomAssistant: { query: mock('rooms') } };
  deps.ScheduleAssistant = { ScheduleAssistant: { query: mock('agenda'), prepare: mock('draft') } };
  const Executor = load('ets/entryability/CampusIntentExecutor.ets', deps).default;
  const executor = new Executor();
  const run = async (name, params, foreground = false) => {
    const raw = foreground ? await executor.onExecuteInUIAbilityForegroundMode(name, params, {}) :
      await executor.onExecuteInUIAbilityBackgroundMode(name, params);
    assert.equal(typeof raw.result.data, 'string');
    return { code: raw.code, data: JSON.parse(raw.result.data) };
  };
  return { state, ctx, context, calls, logs, run, StudyInputError };
}

test('the two campus intents share a background-only executor and reuse the existing foreground confirmation', () => {
  assert.equal(profile.length, 10);
  assert.equal(new Set(profile.map(tool => tool.intentName)).size, 10);
  for (const name of ['CampusQuery', 'PrepareSchedule']) {
    const item = profile.find(tool => tool.intentName === name);
    assert.equal(item.domain, 'hita');
    assert.equal(item.intentVersion, '0.1.0');
    assert.equal(item.srcEntry, './ets/entryability/CampusIntentExecutor.ets');
    assert.deepEqual(item.uiAbility, { ability: 'EntryAbility', executeMode: ['background'] });
  }
  assert.deepEqual(profile.filter(tool => tool.uiAbility.executeMode.includes('foreground'))
    .map(tool => tool.intentName), ['ConfirmLearningOperation', 'OpenCampusService']);
  assert.equal(profile.find(tool => tool.intentName === 'OpenCampusService').srcEntry,
    './ets/entryability/CampusServiceIntentExecutor.ets');
});

test('CampusQuery forwards all six read actions without preparing or opening anything', async () => {
  const h = harness();
  for (const [action, destination] of Object.entries({
    grades: 'academic', credits: 'academic', rooms: 'rooms', study: 'agenda', schedule: 'agenda', contacts: 'contacts'
  })) {
    const params = { action, keyword: 'private', offset: 5, limit: 10, kind: 'study', confirm: true };
    assert.deepEqual(await h.run('CampusQuery', params), { code: 0, data: h.state.reply });
    assert.deepEqual(h.calls.splice(0), [[destination, h.ctx, params]]);
  }
  assert.doesNotMatch(JSON.stringify(h.logs), /private/);
});

test('PrepareSchedule only creates drafts, retaining the operation ID needed for native confirmation', async () => {
  const h = harness();
  h.state.reply = { status: 'needs_confirmation', operationId: 'op1' };
  for (const kind of ['study', 'schedule']) {
    const params = { kind, requestKey: 'request-1', title: 'private', action: 'grades', confirm: true };
    assert.deepEqual(await h.run('PrepareSchedule', params), { code: 0, data: h.state.reply });
    assert.deepEqual(h.calls.splice(0), [['draft', h.ctx, params]]);
  }
  for (const kind of ['create', 'complete', 'grades', '', undefined, ['study']]) {
    assert.equal((await h.run('PrepareSchedule', { kind, confirm: true })).code, 2);
  }
  assert.deepEqual(h.calls, []);
});

test('invalid actions, foreground requests, writes and confirmation attempts are all refused', async () => {
  const h = harness();
  for (const action of [null, undefined, 'submit', 'create_course', 'confirm', ['grades']]) {
    assert.equal((await h.run('CampusQuery', { action })).code, 2);
  }
  for (const name of ['LearningOperation', 'ConfirmLearningOperation', 'OpenCampusService', 'PrepareHomework', 'unknown']) {
    assert.equal((await h.run(name, { action: 'study', kind: 'study' })).code, 4);
  }
  for (const name of ['CampusQuery', 'PrepareSchedule']) {
    assert.equal((await h.run(name, { action: 'study', kind: 'study' }, true)).code, 4);
  }
  assert.deepEqual(h.calls, []);
});

test('selection, scheduling conflicts and request-key collisions preserve their business statuses', async () => {
  const h = harness();
  for (const status of ['needs_selection', 'no_slot', 'conflict', 'request_key_conflict', 'already_exists']) {
    h.state.reply = { status, message: '请检查' };
    const reply = status === 'needs_selection' ? await h.run('CampusQuery', { action: 'rooms' }) :
      await h.run('PrepareSchedule', { kind: 'study' });
    assert.deepEqual(reply, { code: 0, data: h.state.reply });
  }
});

test('invalid inputs, login expiry and read failures never look like valid empty lists or reveal raw exceptions', async () => {
  const h = harness();
  const params = { action: 'grades', keyword: 'private' };
  for (const status of ['invalid_params', 'login_required', 'unavailable', 'error']) {
    h.state.reply = { status, message: '请检查' };
    assert.deepEqual(await h.run('CampusQuery', params), { code: status === 'invalid_params' ? 2 : 3, data: h.state.reply });
  }
  h.state.error = new h.StudyInputError('请选择日期');
  const invalid = await h.run('PrepareSchedule', { kind: 'schedule' });
  assert.equal(invalid.code, 2);
  assert.equal(invalid.data.message, '请选择日期');
  h.state.error = Error('private endpoint with credentials');
  const failed = await h.run('CampusQuery', params);
  assert.equal(failed.code, 3);
  assert.equal(failed.data.records, undefined);
  assert.doesNotMatch(JSON.stringify([failed, h.logs]), /private|credentials/);
});

test('startup must complete in the same app instance and results from a replaced context are discarded', async () => {
  const h = harness();
  const run = () => h.run('CampusQuery', { action: 'grades' });
  h.context.detach(h.ctx);
  assert.equal((await run()).code, 3);
  let ready;
  h.context.attach(h.ctx, new Promise(resolve => { ready = resolve; }));
  const pending = run();
  assert.deepEqual(h.calls, []);
  h.context.attach({}, Promise.resolve());
  ready();
  assert.equal((await pending).code, 3);
  assert.deepEqual(h.calls, []);
  h.state.reply = { status: 'success', records: [{ courseName: 'private' }] };
  h.state.switchContext = true;
  const stale = await run();
  assert.equal(stale.code, 3);
  assert.doesNotMatch(JSON.stringify(stale), /private/);
});

test('HitaCampus diagnostics contain only the allowlisted route, result code and app status', async () => {
  const h = harness();
  h.state.reply = { status: 'success', total: 843, records: [{ score: 'private-score' }] };
  await h.run('CampusQuery', { action: 'grades', keyword: 'private-course', offset: 43 });
  h.state.reply = { status: 'needs_confirmation', operationId: 'private-id', event: { name: 'private-title' } };
  await h.run('PrepareSchedule', { kind: 'study', requestKey: 'private-key', place: 'private-place' });
  h.state.reply = { status: 'private-status' };
  await h.run('CampusQuery', { action: 'rooms' });
  h.state.error = new h.StudyInputError('private-validation');
  await h.run('PrepareSchedule', { kind: 'schedule' });
  h.state.error = Error('private-server');
  await h.run('CampusQuery', { action: 'credits' });
  await h.run('CampusQuery', { action: 'private-action' });
  await h.run('PrepareSchedule', { kind: 'private-kind' });
  await h.run('private-tool', { action: 'private' });
  const expected = [
    ['CampusQuery action=grades', 0, 'success'], ['PrepareSchedule kind=study', 0, 'needs_confirmation'],
    ['CampusQuery action=rooms', 0, 'unknown'], ['PrepareSchedule kind=schedule', 2, 'error'],
    ['CampusQuery action=credits', 3, 'error'], ['CampusQuery action=unknown', 2, 'error'],
    ['PrepareSchedule kind=unknown', 2, 'error']
  ];
  assert.deepEqual(h.logs.filter(entry => entry[1] === 'HitaCampus'), expected.flatMap(([route, code, status]) => [
    [0, 'HitaCampus', 'begin tool=%{public}s', route],
    [0, 'HitaCampus', 'return tool=%{public}s code=%{public}d status=%{public}s', route, code, status]
  ]));
  assert.doesNotMatch(JSON.stringify(h.logs), /private|843/);
});

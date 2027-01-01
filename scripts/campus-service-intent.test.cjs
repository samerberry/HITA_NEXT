const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main');
const read = file => fs.readFileSync(path.resolve(root, file), 'utf8');
const pages = JSON.parse(read('resources/base/profile/main_pages.json')).src;
const routes = {
  contacts: 'pages/CampusContactsPage',
  venue: 'pages/VenueBorrowingPage',
  mailbox: 'pages/PresidentMailboxPage',
  finance: 'pages/FinancePage',
  evaluation: 'pages/TeachingEvaluationPage'
};
const js = ts.transpileModule(read('ets/entryability/CampusServiceIntentExecutor.ets'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

function harness() {
  const ctx = { context: {}, startup: Promise.resolve() };
  const state = { ctx, page: { name: 'Home' }, calls: [], startupTicks: 0, reads: 0 };
  const router = {
    getStackSize: () => state.startupTicks-- > 0 ? 0 : 1,
    getState: () => state.page,
    pushUrl: async options => {
      if (state.pushError) throw new Error('private URL and user info');
      state.calls.push(options);
      state.page = { name: path.basename(options.url), params: options.params };
      if (state.detachOnPush) state.ctx = undefined;
    }
  };
  const stage = {
    getMainWindowSync: () => {
      if (state.stageUnavailable) throw new Error('private window error');
      return { getUIContext: () => ({ getRouter: () => router }) };
    }
  };
  const store = {
    async init(context) { assert.equal(context, ctx.context); },
    async loadPreferred() {
      state.reads++;
      if (state.detachOnRead) state.ctx = undefined;
      return state.session;
    }
  };
  const deps = {
    '@kit.AbilityKit': { InsightIntentExecutor: class {} },
    TimetableExecutionContext: { TimetableExecutionContext: { current: () => state.ctx } },
    EasSession: { EasCampus: { SHENZHEN: 'SHENZHEN', BENBU: 'BENBU', WEIHAI: 'WEIHAI' } },
    EasSessionStore: { EasSessionStore: { getInstance: () => store } }
  };
  const exports = {};
  new Function('require', 'exports', 'setTimeout', js)(id => {
    const key = path.basename(id);
    assert.ok(Object.hasOwn(deps, key), 'Unexpected dependency ' + id);
    return deps[key];
  }, exports, callback => queueMicrotask(callback));
  const executor = new exports.default();
  const run = async (params, name = 'OpenCampusService', background = false) => {
    const raw = background ? await executor.onExecuteInUIAbilityBackgroundMode(name, params) :
      await executor.onExecuteInUIAbilityForegroundMode(name, params, stage);
    assert.equal(typeof raw.result.data, 'string');
    assert.doesNotMatch(JSON.stringify(raw), /private|WEIHAI|BENBU|SHENZHEN|studentType/);
    return { code: raw.code, ...JSON.parse(raw.result.data) };
  };
  return { run, state };
}

test('the five service links navigate only to registered pages with locally derived campus and study level', async () => {
  for (const campus of ['SHENZHEN', 'BENBU', 'WEIHAI', undefined]) {
    const { run, state } = harness();
    if (campus) state.session = { campus, stuId: 'private', getStudentType: () => '2' };
    for (const [service, url] of Object.entries(routes)) {
      assert.ok(pages.includes(url));
      const response = await run({ service, campus: 'private', studentType: 'private',
        submit: true, url: 'private', code: 'private', letter: 'private' });
      assert.deepEqual(response, { code: 0, status: 'opened' });
      const params = { campus: campus ?? 'SHENZHEN' };
      if (service === 'evaluation') params.studentType = campus ? '2' : '1';
      assert.deepEqual(state.calls.splice(0), [service === 'venue' ? { url } : { url, params }]);
    }
  }
});

test('only the exact foreground intent and service allowlist reach the router or session', async () => {
  const { run, state } = harness();
  for (const service of [undefined, null, 'pages/FinancePage', 'mailbox/send', 'private', '__proto__',
    ' contacts ', ['finance'], 1, { service: 'venue' }]) {
    assert.equal((await run({ service })).code, 2);
  }
  assert.equal((await run(undefined)).code, 2);
  assert.equal((await run({ service: 'finance' }, 'CampusQuery')).code, 4);
  assert.equal((await run({ service: 'finance' }, undefined, true)).code, 4);
  assert.equal(state.reads, 0);
  assert.deepEqual(state.calls, []);
});

test('reopening a page preserves the current form but a different campus or study level opens its own page', async () => {
  const { run, state } = harness();
  const school = { campus: 'BENBU', getStudentType: () => '1' };
  state.session = school;
  for (const service of Object.keys(routes)) {
    await run({ service });
    await run({ service });
    assert.equal(state.calls.splice(0).length, 1);
  }
  school.getStudentType = () => '2';
  await run({ service: 'evaluation' });
  school.campus = 'WEIHAI';
  await run({ service: 'evaluation' });
  assert.deepEqual(state.calls.map(options => options.params), [
    { campus: 'BENBU', studentType: '2' }, { campus: 'WEIHAI', studentType: '2' }
  ]);
});

test('evaluation preserves the score page demo restriction', async () => {
  const { run, state } = harness();
  state.session = { campus: 'SHENZHEN', demoMode: true };
  assert.equal((await run({ service: 'evaluation' })).status, 'unavailable');
  assert.deepEqual(state.calls, []);
});

test('cold startup waits for real page content and never treats an unavailable window or failed push as opened', async () => {
  const { run, state } = harness();
  const startup = Promise.withResolvers();
  state.ctx.startup = startup.promise;
  state.startupTicks = 3;
  const first = run({ service: 'contacts' });
  assert.equal(state.reads, 0);
  startup.resolve();
  assert.equal((await first).status, 'opened');
  assert.equal(state.startupTicks, -1);
  state.pushError = true;
  assert.equal((await run({ service: 'mailbox' })).code, 3);
  state.stageUnavailable = true;
  assert.equal((await run({ service: 'contacts' })).code, 3);
  assert.equal(state.calls.length, 1);
});

test('detached or replaced ability contexts cannot open another window or report success', async () => {
  for (const flag of ['detachOnRead', 'detachOnPush', 'replaceOnStart', 'detached']) {
    const { run, state } = harness();
    state[flag] = true;
    if (state.detached) state.ctx = undefined;
    const request = run({ service: 'venue' });
    if (state.replaceOnStart) state.ctx = {};
    assert.equal((await request).code, 3);
    assert.equal(state.calls.length, state.detachOnPush ? 1 : 0);
  }
});

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const view = fs.readFileSync(path.join(root, 'feature/timetable/views/WeihaiPhysicsPanel.ets'), 'utf8');
const logic = view.slice(view.indexOf('  private sessionChanged('), view.indexOf('  @Builder'));

function fixture(campus = 'WEIHAI', type = '1', demoMode = false) {
  const calls = [];
  const db = { init: async () => {}, getTimetables: async () => [{ id: 'older' }, { id: 'active' }] };
  const session = { campus, getStudentType: () => type, demoMode };
  const service = {
    tables: all => all, targets: all => all,
    prepare: async (store, id, lessons, owner, platform) => {
      assert.equal(store, db);
      assert.equal(owner, 'owner');
      assert.equal(platform, '大学物理实验');
      calls.push(['preview', id]);
      return { table: { id }, inserts: lessons, updates: [] };
    },
    apply: async (store, plan, active) => {
      assert.equal(store, db);
      assert.ok(active());
      calls.push(['save', plan.table.id]);
    }
  };
  const globals = {
    EasCampus: { WEIHAI: 'WEIHAI' },
    EasSessionStore: { getInstance: () => ({ loadPreferred: async () => session }) },
    TimetableHistoryAccount: { key: async () => 'owner' },
    RdbHelper: { getInstance: () => db, STALE_MERGE: 'stale', HISTORY_SCOPE: 'account' },
    WeihaiPhysicsPlan: class {}, WeihaiPhysicsImport: service
  };
  const js = ts.transpileModule('class Panel { ' + logic + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const page = new Function(...Object.keys(globals), js + '; return new Panel();')(...Object.values(globals));
  Object.assign(page, {
    visible: true, generation: 0, saving: false, timetableId: 'active', platform: '大学物理实验教学中心',
    getUIContext: () => ({ getHostContext: () => ({}), getPromptAction: () => ({ showToast() {} }) }),
    onClose: () => calls.push('close'), onSynced: () => calls.push('refresh'), onBusy: busy => calls.push(busy)
  });
  return { page, db, calls, service };
}

test('only the Weihai undergraduate import header exposes experiments, before the ordinary import action', () => {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const importer = fs.readFileSync(path.join(root, 'feature/timetable/views/ImportTimetablePanel.ets'), 'utf8');
  assert.doesNotMatch(home, /title:\s*'(大物实验|导入实验)'|WeihaiPhysicsPanel\(\{/);
  assert.match(importer, /campus === EasCampus\.WEIHAI && !session\.demoMode &&\s*session\.getStudentType\(\) === '1'/);
  assert.match(importer, /if \(this\.canImportExperiments\(\)\)[\s\S]*?HeaderActionButton\(\{\s*label:\s*'导入实验'[\s\S]*?HeaderActionButton\(\{\s*label:\s*this\.importing/);
  assert.match(importer, /WeihaiPhysicsPanel\(\{/);
  assert.match(view, /HitaListRow\(\{ title: name\.replace\(.*?\), showIcon: false/);
  assert.doesNotMatch(view, /sys\.symbol\.calendar/);
});

test('only Weihai undergraduate sessions can open the portal, after importing a term', async () => {
  for (const args of [['BENBU'], ['SHENZHEN'], ['WEIHAI', '2'], ['WEIHAI', '1', true]]) {
    const { page } = fixture(...args);
    await page.start(false);
    assert.equal(page.phase, 'error');
  }
  const { page, db } = fixture();
  db.getTimetables = async () => [];
  await page.start(false);
  assert.equal(page.phase, 'error');
  assert.match(page.error, /先导入/);
});

test('OpenLab returns a preview for the current term, confirmation writes once and refreshes Home', async () => {
  const { page, calls } = fixture();
  await page.start(false);
  assert.equal(page.phase, 'web');
  await page.received(page.generation, { lessons: [{}] }, '');
  assert.equal(page.phase, 'preview');
  assert.deepEqual(calls, [['preview', 'active']]);
  await Promise.all([page.save(), page.save()]);
  assert.deepEqual(calls.slice(1), [true, ['save', 'active'], false, 'refresh', 'close']);
});

test('closing, changing accounts, stale callbacks and empty responses cannot write any lessons', async () => {
  const { page, calls } = fixture();
  await page.start(false);
  const old = page.generation;
  await page.start(true);
  await page.received(old, { lessons: [{}] }, '');
  assert.equal(page.phase, 'web');
  await page.received(page.generation, { lessons: [] }, '');
  assert.equal(page.phase, 'error');
  await page.start(false);
  const active = page.generation;
  page.sessionChanged();
  await page.received(active, { lessons: [{}] }, '');
  page.visible = false;
  await page.save();
  assert.deepEqual(calls, ['close']);
});

test('a changed timetable clears the busy state without reporting a successful physics import', async () => {
  const { page, calls, service } = fixture();
  await page.start(false);
  await page.received(page.generation, { lessons: [{}] }, '');
  service.apply = async () => { throw Error('stale'); };
  await page.save();
  assert.equal(page.phase, 'error');
  assert.match(page.error, /重新确认/);
  assert.deepEqual(calls, [['preview', 'active'], true, false]);
});

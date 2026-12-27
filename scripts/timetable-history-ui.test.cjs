const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const dir = path.join(__dirname, '../entry/src/main/ets/feature/timetable/views');
const source = name => fs.readFileSync(path.join(dir, name + '.ets'), 'utf8');
const panel = source('TimetableHistoryPanel');

function harness(methods, globals) {
  const js = ts.transpileModule('class Panel { ' + methods + ' }', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  return new Function(...Object.keys(globals), js + '; return new Panel();')(...Object.values(globals));
}

const history = () => ({
  current: { events: [{ id: 'current' }] }, expectedCurrent: 'original',
  versions: [{ id: 'history', createdAt: 1000, snapshot: { events: [{ id: 'earlier' }] } }]
});

function setup() {
  const actions = [];
  const db = {
    getTimetableHistory: async () => history(),
    restoreTimetableHistory: async (...args) => actions.push(['restore', ...args]),
    deleteTimetableHistory: async (...args) => actions.push(['delete', ...args])
  };
  const prompt = { showDialog: async () => ({ index: 1 }), showToast() {} };
  const page = harness(panel.slice(panel.indexOf('  private sessionChanged('), panel.indexOf('  @Builder')), {
    RdbHelper: { getInstance: () => db, STALE_MERGE: 'stale', HISTORY_SCOPE: 'wrong account' },
    TimetableHistoryList: class { versions = []; }, TimetableHistoryDiff: class {},
    TimetableHistory: { diff: (current, target) => ({ changed: current.events[0].id !== target.events[0].id }) },
    HitaColors: {}, $r: () => '', EasTimeTools: { printDate: () => 'date', printTime: () => 'time' }
  });
  Object.assign(page, {
    generation: 0, timetableId: 'fall', visible: true, busy: false, history: history(),
    getUIContext: () => ({ getPromptAction: () => prompt }),
    onRestored: () => actions.push(['refresh'])
  });
  return { actions, db, prompt, page };
}

test('closing the sheet retains content during exit, then drops late results on reopening', async () => {
  const { db, page } = setup();
  assert.match(panel, /\.bindSheet\(\$\$this\.visible,/);
  assert.match(panel, /onWillDisappear: \(\) => \{ this\.visible = false; \}/);
  assert.match(panel, /onDisappear: \(\) => \{ this\.reset\(\); \}/);
  let finish;
  db.getTimetableHistory = () => new Promise(resolve => { finish = resolve; });
  const pending = page.load();
  page.visible = false;
  page.reset();
  db.getTimetableHistory = async () => history();
  page.visible = true;
  await page.load();
  finish({ versions: [], expectedCurrent: 'old' });
  await pending;
  assert.equal(page.history.expectedCurrent, 'original');
  assert.equal(page.loading, false);
});

test('restore requires a changed version and confirmation, serializes taps, then refreshes', async () => {
  const { page, actions, prompt } = setup();
  page.select({ snapshot: page.history.current });
  await page.confirm(true);
  assert.deepEqual(actions, []);
  page.select(page.history.versions[0]);
  prompt.showDialog = async () => ({ index: 0 });
  await page.confirm(true);
  assert.deepEqual(actions, []);
  prompt.showDialog = async () => ({ index: 1 });
  await Promise.all([page.confirm(true), page.confirm(true), page.confirm(false)]);
  assert.deepEqual(actions, [['restore', 'fall', 'history', 'original'], ['refresh']]);
  assert.equal(page.visible, false);
  assert.equal(page.selected.id, 'history');
  page.reset();
  assert.equal(page.selected, undefined);
});

test('account changes invalidate a pending dialog, and a stale comparison reloads without auto-retry', async () => {
  const { page, prompt, db, actions } = setup();
  page.select(page.history.versions[0]);
  prompt.showDialog = async () => { page.sessionChanged(); return { index: 1 }; };
  await page.confirm(true);
  assert.deepEqual(actions, []);
  assert.equal(page.visible, false);
  page.reset();
  page.visible = true;
  await page.load();
  page.select(page.history.versions[0]);
  prompt.showDialog = async () => ({ index: 1 });
  db.restoreTimetableHistory = async () => { throw new Error('stale'); };
  db.getTimetableHistory = async () => ({ versions: [], expectedCurrent: 'updated' });
  await page.confirm(true);
  assert.equal(page.visible, true);
  assert.equal(page.selected, undefined);
  assert.equal(page.history.expectedCurrent, 'updated');
  assert.deepEqual(actions, []);
});

test('corrupt snapshots are unavailable for preview or restore but can be removed individually', async () => {
  const { page, actions } = setup();
  assert.match(panel, /this\.preview && !this\.selected\?\.unreadable/);
  page.select({ id: 'bad', unreadable: true, createdAt: 100 });
  await page.confirm(true);
  assert.deepEqual(actions, []);
  await page.confirm(false);
  assert.deepEqual(actions, [['delete', 'fall', 'bad']]);
  assert.equal(page.visible, true);
  assert.equal(page.selected, undefined);
});

test('weekly preview uses archived subject colors on copies, including lessons beyond an old term end', () => {
  const week = 7 * 86400000;
  const preview = source('TimetableHistoryPreview');
  const view = harness(preview.slice(preview.indexOf('  aboutToAppear('), preview.indexOf('  private chooseWeek(')), {
    WEEK_MILLIS: week, CourseBatchEdit: { copy: event => ({ ...event }) },
    CourseDateSelection: { weekCount: () => 17, numbers: count => Array.from({ length: count }, (_, i) => i + 1) }
  });
  const table = { startTime: new Date(2020, 0, 6).getTime() };
  const event = { subjectId: 'math', from: table.startTime + 18 * week, color: 0 };
  view.snapshot = { timetable: table, subjects: [{ id: 'math', color: 123 }], events: [event] };
  view.aboutToAppear();
  assert.equal(view.weeks[view.index], 19);
  assert.equal(view.preview.events[0].color, 123);
  assert.equal(event.color, 0);
});

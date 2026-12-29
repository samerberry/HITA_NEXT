const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main');
const action = 'ohos.want.action.sendData';

test('only the main ability accepts single-image and plain text shares, separately from reminders', () => {
  const config = ts.parseConfigFileTextToJson('module.json5',
    fs.readFileSync(path.join(root, 'module.json5'), 'utf8')).config.module;
  const receivers = config.abilities.filter(a => a.skills?.some(s => s.actions.includes(action)));
  assert.deepEqual(receivers.map(a => a.name), ['EntryAbility']);
  const skill = receivers[0].skills.find(s => s.actions.includes(action));
  assert.deepEqual(skill.actions, [action]);
  assert.deepEqual(skill.uris.map(u => [u.scheme, u.utd, u.maxFileSupported]).sort(),
    [['file', 'general.image', 1], ['file', 'general.plain-text', 1]]);
  const entry = fs.readFileSync(path.join(root, 'ets/entryability/EntryAbility.ets'), 'utf8');
  assert.match(entry, /if \(!this.studyShares.receive\(want\)\) this.captureReminderWant\(want\)/);
  assert.match(entry, /if \(this.studyShares.receive\(want\)\) return;\s*this.captureReminderWant\(want\)/);
});

// Drive the actual lifecycle code, controlling both callbacks of the asynchronous ArkUI sheet.
function setup() {
  const file = fs.readFileSync(path.join(root, 'ets/feature/learning/StudySharePresenter.ets'), 'utf8');
  const src = file.slice(file.indexOf('class ShareSession'), file.indexOf('@Component')) +
    file.slice(file.indexOf('export class StudySharePresenter'));
  const js = ts.transpileModule(src, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  } }).outputText;
  const open = [], closed = [], messages = [], changes = [];
  const ui = {
    getPromptAction: () => ({ showToast: ({ message }) => messages.push(message) }),
    openBindSheet: (content, options) => new Promise((resolve, reject) => {
      open.push({ content, options, session: content.session, reject, resolve });
    }),
    closeBindSheet: async content => { closed.push(content); }
  };
  const stubs = {
    exports: {}, StudyShareReader: { accepts: want => want.action === action },
    ComponentContent: class {
      constructor(ui, builder, session) { this.session = session; this.disposed = 0; }
      dispose() { this.disposed++; }
    },
    wrapBuilder: fn => fn, sharedStudySheet() {}, CompatibleSheetMaterial: { options: opts => opts },
    SheetSize: {}, SheetType: {}, $r: id => id,
    AppStorage: { setOrCreate: (key, value) => changes.push([key, value]) }
  };
  new Function(...Object.keys(stubs), js)(...Object.values(stubs));
  return { presenter: new stubs.exports.StudySharePresenter(), ui, open, messages, changes, closed };
}

test('cold and warm launches wait for a visible window and consume each share only once', () => {
  for (const attachFirst of [false, true]) {
    const { presenter, ui, open } = setup();
    const first = { action }, next = { action };
    assert.equal(presenter.receive({ action: 'action.system.home' }), false);
    assert.equal(presenter.receive(first), true);
    if (attachFirst) presenter.attach(ui);
    else presenter.foreground(true);
    assert.equal(open.length, 0);
    presenter.attach(ui);
    presenter.foreground(true);
    assert.equal(open[0].session.want, first);
    open[0].options.onDisappear();
    presenter.foreground(false);
    presenter.receive(next);
    assert.equal(open.length, 1);
    presenter.foreground(true);
    presenter.foreground(true);
    assert.equal(open.length, 2);
    assert.equal(open[1].session.want, next);
  }
});

test('a later share waits for dismissal, keeps the current draft and never surfaces private data globally', () => {
  const { presenter, ui, open, closed, messages, changes } = setup();
  presenter.attach(ui);
  presenter.foreground(true);
  const first = { action, text: 'private' }, next = { action, text: 'second' };
  presenter.receive(first);
  const { session, content, options } = open[0];
  session.busy = true;
  options.shouldDismiss({ dismiss: () => assert.fail('dismissed while writing') });
  presenter.receive(next);
  presenter.receive({ action, text: 'third' });
  assert.equal(messages.length, 2);
  assert.equal(open.length, 1);
  assert.equal(session.want, first);
  session.busy = false;
  session.eventChanged = true;
  session.close();
  assert.deepEqual(closed, [content]);
  assert.equal(content.disposed, 0);
  options.onDisappear();
  assert.equal(content.disposed, 1);
  assert.equal(open[1].session.want, next);
  options.onDisappear();
  session.close();
  assert.equal(closed.length, 1);
  open[1].options.shouldDismiss({ dismiss: open[1].options.onDisappear });
  assert.equal(changes.length, 1);
  assert.equal(changes[0][0], 'hita_share_event_revision');
  assert.equal(typeof changes[0][1], 'number');
});

test('destroying the window discards queued content and ignores stale callbacks and failed opens', async () => {
  const { presenter, ui, open, changes, messages } = setup();
  presenter.foreground(true);
  presenter.attach(ui);
  presenter.receive({ action });
  presenter.receive({ action });
  presenter.detach();
  presenter.attach(ui);
  assert.equal(open.length, 1);
  presenter.receive({ action });
  open[0].session.eventChanged = true;
  open[0].options.onDisappear();
  open[0].reject(new Error('old window'));
  await Promise.resolve();
  assert.equal(open[0].content.disposed, 1);
  assert.equal(open[1].content.disposed, 0);
  assert.deepEqual(changes, []);
  open[1].reject(new Error('failed to open'));
  await Promise.resolve();
  assert.match(messages.at(-1), /重新分享/);
  assert.equal(open[1].content.disposed, 1);
  presenter.receive({ action });
  assert.equal(open.length, 3);
});

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const ts = require('typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/friends/FriendShare.ets'), 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const context = { windowStage: { getMainWindowSync: () => ({ getWindowProperties: () => ({ id: 23 }) }) } };
const token = 'HITA1:Abc_-23';
const drain = () => new Promise(resolve => setImmediate(resolve));

function setup() {
  const state = { active: [], removed: [], rejected: [], sent: [], errors: 0, enabled: true,
    docs: ['file://docs/test.txt'], input: Buffer.from(token), closed: 0 };
  const kits = {
    '@kit.ArkTS': { buffer: Buffer },
    '@kit.ArkData': { uniformTypeDescriptor: { UniformDataType: { TEXT: 'general.text' } } },
    '@kit.ShareKit': {
      systemShare: {
        SharedData: class { constructor(record) { this.record = record; } },
        SelectionMode: { SINGLE: 0 },
        ShareController: class {
          constructor(data) { this.data = data; }
          async show(ctx, options) {
            if (state.fail) throw Error('share panel failed');
            state.shown = [ctx, options, this.data.record];
          }
        }
      },
      harmonyShare: {
        SharableErrorCode: { NO_CONTENT_ERROR: 1 },
        on: (...args) => { state.active.push(args); if (state.fail) throw Error('unavailable'); },
        off: (...args) => { state.removed.push(args); if (state.fail) throw Error('unavailable'); }
      }
    },
    '@kit.CoreFileKit': {
      picker: {
        DocumentSelectOptions: class {},
        DocumentViewPicker: class { async select(options) { state.options = options; return state.docs; } }
      },
      fileIo: {
        OpenMode: { READ_ONLY: 0 },
        open: async (uri, mode) => { assert.equal(uri, state.docs[0]); assert.equal(mode, 0); return { fd: 1 }; },
        close: async () => { state.closed++; },
        stat: async () => ({ isFile: () => !state.directory, size: state.input.length }),
        read: async (fd, into) => { new Uint8Array(into).set(state.input); return into.byteLength - (state.short ? 1 : 0); }
      }
    }
  };
  const api = {};
  new Function('require', 'exports', 'canIUse', compiled)(name => kits[name], api, () => state.enabled);
  state.api = api.FriendShare;
  state.share = new api.FriendShare();
  state.target = {
    share: async data => state.sent.push(data.record),
    reject: async code => state.rejected.push(code)
  };
  state.enable = value => state.share.enable(context, value, () => { state.errors++; });
  return state;
}

test('system sharing and knock send just the generated token as one text record', async () => {
  const h = setup();
  assert.equal(await h.api.show(context, token), true);
  assert.equal(h.active.length, 0);
  const [ctx, options, record] = h.shown;
  assert.equal(ctx, context);
  assert.equal(options.selectionMode, 0);
  assert.equal(record.utd, 'general.text');
  assert.equal(record.content, token);
  assert.deepEqual(Object.keys(record).sort(), ['content', 'description', 'title', 'utd']);
  assert.equal(h.enable(token), true);
  const [kind, registration, callback] = h.active[0];
  assert.equal(kind, 'knockShare');
  assert.equal(registration.windowId, 23);
  assert.equal(h.sent.length, 0);
  callback(h.target);
  await drain();
  assert.deepEqual(h.sent, [record]);
});

test('replacing and closing the preview revoke the exact callback before delayed events', async () => {
  const h = setup();
  h.enable(token);
  h.enable(token + 'A');
  assert.deepEqual(h.removed, [h.active[0]]);
  h.active[0][2](h.target);
  h.active[1][2](h.target);
  h.share.disable();
  h.share.disable();
  h.active[1][2](h.target);
  await drain();
  assert.deepEqual(h.sent.map(x => x.content), [token + 'A']);
  assert.deepEqual(h.rejected, [1, 1]);
  assert.deepEqual(h.removed, h.active);
});

test('unavailable sharing, failed subscriptions and invalid tokens never send stale data', async () => {
  const h = setup();
  for (const value of ['', 'test', token + ' other', token + 'a'.repeat(65536)]) {
    assert.equal(h.enable(value), false);
    assert.equal(await h.api.show(context, value), false);
  }
  h.enabled = false;
  assert.equal(h.enable(token), false);
  assert.equal(await h.api.show(context, token), false);
  assert.equal(h.active.length, 0);
  h.enabled = true;
  h.fail = true;
  assert.equal(await h.api.show(context, token), false);
  assert.equal(h.enable(token), false);
  h.active[0][2](h.target);
  await drain();
  assert.equal(h.sent.length, 0);
  assert.equal(h.rejected.length, 1);
});

test('knock failures reach the active preview only', async () => {
  const h = setup();
  h.enable(token);
  const target = { share: async () => { throw Error('failed'); } };
  h.active[0][2](target);
  await drain();
  assert.equal(h.errors, 1);
  h.active[0][2](target);
  h.share.disable();
  await drain();
  assert.equal(h.errors, 1);
});

test('document picker returns only one bounded UTF-8 token and closes on failure', async () => {
  const h = setup();
  h.input = Buffer.from('\ufeff' + token + '\r\n');
  assert.equal(await h.api.pickToken(context), token);
  assert.equal(h.options.maxSelectNumber, 1);
  assert.match(h.options.fileSuffixFilters[0], /\.txt$/);
  for (const data of [Buffer.alloc(0), Buffer.alloc(70000), Buffer.from(token + '\n' + token)]) {
    h.input = data;
    await assert.rejects(h.api.pickToken(context));
  }
  h.input = Buffer.from(token);
  h.short = true;
  await assert.rejects(h.api.pickToken(context));
  h.docs = [];
  assert.equal(await h.api.pickToken(context), '');
  assert.equal(h.closed, 5);
});

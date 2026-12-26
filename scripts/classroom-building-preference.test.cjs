const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

function load(file, imports = {}, canIUse) {
  const source = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/feature/eas', file + '.ets'), 'utf8');
  const exports = {};
  new Function('require', 'exports', 'canIUse', ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText)(name => imports[name], exports, canIUse);
  return exports;
}
const sessions = load('EasSession');
const { EasSession, EasCampus, EasStudentType } = sessions;
const demo = load('demo/DemoAccount', { '../EasSession': sessions });
const account = (changes = {}) => Object.assign(new EasSession(), { stuId: 'student-01' }, changes);
const building = (area, id, name = '教学楼') => ({ area, id, name });
const choices = [building('1', '01'), building('2', '01'), building('2', '1'), building('', '01')];

function setup(canIUse = capability => capability === 'SystemCapability.Security.CryptoFramework.MessageDigest') {
  const data = new Map();
  const names = new Set();
  const store = {
    async get(key, fallback) { return data.get(key) ?? fallback; },
    async put(key, value) { data.set(key, value); },
    async flush() {}
  };
  const preferences = {
    async getPreferences(context, options) { names.add(options.name); return store; }
  };
  const cryptoFramework = {
    createMd(algorithm) {
      const hash = createHash(algorithm);
      return { update({ data }) { hash.update(data); }, digest() { return { data: hash.digest() }; } };
    }
  };
  const { ClassroomBuildingPreference: pref } = load('classroom/ClassroomBuildingPreference', {
    '../demo/DemoAccount': demo, '@kit.ArkData': { preferences }, '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.ArkTS': { buffer: Buffer, util: { TextEncoder: class { encodeInto(s) { return Buffer.from(s); } } } }
  }, canIUse);
  return { data, names, store, preferences, cryptoFramework,
    save: (session, selected) => pref.save({}, session, selected),
    read: (session, list = choices) => pref.load({}, session, list) };
}

test('matches exact area and ID after reordering or renaming, including an empty area', async () => {
  const { save, read } = setup();
  const session = account();
  assert.equal(await read(session), 0);
  await save(session, choices[1]);
  assert.equal(await read(session, [choices[0], choices[2], building('2', '01', '新楼名')]), 2);
  assert.equal(await read(session, [choices[0], choices[2]]), 0);
  assert.equal(await read(session, []), 0);
  await save(session, choices[3]);
  assert.equal(await read(session), 3);
  await save(session, building('a/b', 'c'));
  assert.equal(await read(session, [choices[0], building('a', 'b/c'), building('a/b', 'c')]), 2);
});

test('scopes the selection by account, campus, student type and demo independently of login renewal', async () => {
  const { save, read } = setup();
  await save(account(), choices[1]);
  assert.equal(await read(account({ sessionGeneration: 8 })), 1);
  assert.equal(await read(account({ stuId: 'student-02' })), 0);
  assert.equal(await read(account({ campus: EasCampus.WEIHAI })), 0);
  assert.equal(await read(account({ stutype: EasStudentType.GRAD })), 0);
  const fallback = account({ stuId: ' ', username: 'alternate-user' });
  await save(fallback, choices[2]);
  assert.equal(await read(fallback), 2);
  assert.equal(await read(account({ stuId: '', username: 'another-user' })), 0);
  const local = demo.DemoAccount.createSession();
  await save(local, choices[3]);
  assert.equal(await read(demo.DemoAccount.createSession()), 3);
  assert.equal(await read(demo.DemoAccount.createSession(EasCampus.BENBU)), 0);
  assert.equal(await read(account({ stuId: 'demo' })), 0);
  assert.equal(await read(account()), 1);
});

test('keeps only one choice per account outside the classroom cache with no raw identity or credentials', async () => {
  const { data, names, save, read } = setup();
  const session = account({ password: 'private-password', username: 'private-login', accessToken: 'private-token' });
  session.webCookies.set('SESSION', 'private-cookie');
  await save(new EasSession(), choices[1]);
  await save(session, building('1', '  '));
  assert.equal(data.size, 0);
  const first = save(session, choices[1]);
  const last = save(session, { ...choices[2], rooms: ['private-room'] });
  session.stuId = 'another-id';
  await Promise.all([first, last]);
  assert.equal(await read(account()), 2);
  assert.equal(await read(session), 0);
  assert.equal(names.size, 1);
  assert.ok(!names.has('hita_classroom_cache_v1'));
  assert.equal(data.size, 1);
  assert.doesNotMatch(JSON.stringify([...data]), /private-|student-01|教学楼/);
});

test('corrupt or unavailable preferences fall back and failed writes do not block later selections', async () => {
  const { data, store, preferences, save, read } = setup();
  const session = account();
  await save(session, choices[1]);
  const [key] = data.keys();
  for (const invalid of ['{', 42, '["2"]']) {
    data.set(key, invalid);
    assert.equal(await read(session), 0);
  }
  for (const [target, method] of [[store, 'put'], [store, 'flush'], [store, 'get'], [preferences, 'getPreferences']]) {
    const original = target[method];
    target[method] = async () => { throw new Error('Storage unavailable'); };
    await save(session, choices[1]);
    if (method.startsWith('get')) assert.equal(await read(session), 0);
    target[method] = original;
    await save(session, choices[2]);
    assert.equal(await read(session), 2);
  }
});

test('missing message digest capability skips the native API and all preference access', async () => {
  const { cryptoFramework, names, save, read } = setup(() => false);
  let calls = 0;
  cryptoFramework.createMd = () => { calls++; throw new Error('Unsupported'); };
  await save(account(), choices[1]);
  assert.equal(await read(account()), 0);
  assert.equal(calls, 0);
  assert.equal(names.size, 0);
});

test('digest failures or an invalid digest never produce a shared or raw key', async () => {
  const { cryptoFramework, names, save, read } = setup();
  const original = cryptoFramework.createMd;
  const fail = () => { throw new Error('Digest failed'); };
  for (const factory of [
    fail,
    () => ({ update: async () => fail() }),
    () => ({ update() {}, digest: async () => fail() }),
    () => ({ update() {}, digest: () => ({ data: Buffer.alloc(0) }) }),
    () => ({ update() {}, digest: () => ({ data: Buffer.alloc(8) }) })
  ]) {
    cryptoFramework.createMd = factory;
    await save(account(), choices[1]);
    assert.equal(await read(account()), 0);
    assert.equal(names.size, 0);
  }
  cryptoFramework.createMd = original;
  await save(account(), choices[2]);
  assert.equal(await read(account()), 2);
});

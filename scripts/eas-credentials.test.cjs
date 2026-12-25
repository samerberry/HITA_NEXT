const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const NOT_FOUND = 24000002;
const CREDENTIAL_ALIAS_PREFIX = 'hita.eas.credentials.v1.';

function platformError(message, code) {
  return Object.assign(new Error(message), { code });
}

function cloneAssetMap(source) {
  const copy = new Map();
  for (const [key, value] of source.entries()) {
    copy.set(key, value instanceof Uint8Array ? Uint8Array.from(value) : value);
  }
  return copy;
}

function harness() {
  const state = {
    records: new Map(),
    calls: { add: [], query: [], remove: [], hmac: [] },
    hooks: {},
    hmacError: ''
  };
  const asset = {
    Tag: {
      ALIAS: 0x01,
      ACCESSIBILITY: 0x02,
      SYNC_TYPE: 0x03,
      CONFLICT_RESOLUTION: 0x44,
      SECRET: 0x05,
      RETURN_TYPE: 0x40,
      IS_PERSISTENT: 0x11,
      WRAP_TYPE: 0x49
    },
    Accessibility: { DEVICE_UNLOCKED: 2 },
    SyncType: { NEVER: 0 },
    ConflictResolution: { OVERWRITE: 0 },
    ReturnType: { ALL: 0 },
    WrapType: { NEVER: 0 },
    ErrorCode: { NOT_FOUND },
    async add(attributes) {
      state.calls.add.push(attributes);
      if (state.hooks.add) await state.hooks.add(attributes);
      const alias = Buffer.from(attributes.get(asset.Tag.ALIAS)).toString('utf8');
      state.records.set(alias, cloneAssetMap(attributes));
    },
    async query(query) {
      state.calls.query.push(query);
      if (state.hooks.query) await state.hooks.query(query);
      const alias = Buffer.from(query.get(asset.Tag.ALIAS)).toString('utf8');
      if (!state.records.has(alias)) {
        throw platformError('synthetic storage detail for missing alias', NOT_FOUND);
      }
      return [cloneAssetMap(state.records.get(alias))];
    },
    async remove(query) {
      state.calls.remove.push(query);
      if (state.hooks.remove) await state.hooks.remove(query);
      const alias = Buffer.from(query.get(asset.Tag.ALIAS)).toString('utf8');
      if (!state.records.has(alias)) {
        throw platformError('synthetic storage detail for missing removal', NOT_FOUND);
      }
      state.records.delete(alias);
    }
  };
  const cryptoFramework = {
    createSymKeyGenerator(algorithm) {
      state.calls.hmac.push(['keygen', algorithm]);
      return {
        async convertKey(blob) {
          state.calls.hmac.push(['convertKey', blob.data.length]);
          return { data: Uint8Array.from(blob.data) };
        }
      };
    },
    createMac(spec) {
      state.calls.hmac.push(['mac', spec.algName, spec.mdName]);
      if (state.hmacError) throw new Error(state.hmacError);
      let mac;
      return {
        async init(key) {
          state.calls.hmac.push(['init', key.data.length]);
          mac = crypto.createHmac('sha1', Buffer.from(key.data));
        },
        async update(blob) {
          mac.update(Buffer.from(blob.data));
        },
        async doFinal() {
          return { data: new Uint8Array(mac.digest()) };
        }
      };
    }
  };
  const modules = {
    '@kit.AssetStoreKit': { asset },
    '@kit.ArkTS': {
      buffer: Buffer,
      util: { TextEncoder: class { encodeInto(value) { return Buffer.from(value, 'utf8'); } } }
    },
    '@kit.BasicServicesKit': {},
    '@kit.CryptoArchitectureKit': { cryptoFramework }
  };
  const cache = new Map();
  function load(file) {
    let absolute = path.isAbsolute(file) ? file : path.join(root, file);
    if (!absolute.endsWith('.ets')) absolute += '.ets';
    if (cache.has(absolute)) return cache.get(absolute).exports;
    const module = { exports: {} };
    cache.set(absolute, module);
    const compiled = ts.transpileModule(fs.readFileSync(absolute, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    new Function('require', 'module', 'exports', compiled)(name => {
      if (Object.prototype.hasOwnProperty.call(modules, name)) return modules[name];
      if (name.startsWith('@kit.')) return {};
      return load(path.resolve(path.dirname(absolute), name));
    }, module, module.exports);
    return module.exports;
  }
  return { state, asset, load };
}

test('only Shenzhen credentials can be saved and loaded by exact student id', async () => {
  const h = harness();
  const { EasCampus } = h.load('feature/eas/EasSession');
  const { EasCredentials, EasCredentialStore } = h.load('feature/eas/auth/EasCredentialStore');
  const shenzhen = new EasCredentials('synthetic-sz-001', 'synthetic-password-a', 'synthetic-totp-a');
  const benbu = new EasCredentials('synthetic-bb-002', 'synthetic-password-b', 'synthetic-totp-b');

  await EasCredentialStore.save(EasCampus.SHENZHEN, shenzhen);
  for (const campus of [EasCampus.BENBU, EasCampus.WEIHAI]) {
    await assert.rejects(EasCredentialStore.save(campus, benbu), /教务凭据保存失败/);
    await assert.rejects(EasCredentialStore.load(campus, shenzhen.studentId), /教务凭据读取失败/);
    await assert.rejects(EasCredentialStore.clear(campus), /教务凭据清除失败/);
  }
  assert.deepEqual([...h.state.records.keys()], [CREDENTIAL_ALIAS_PREFIX + String(EasCampus.SHENZHEN)]);
  for (const attributes of h.state.records.values()) {
    assert.equal(attributes.get(h.asset.Tag.ACCESSIBILITY), h.asset.Accessibility.DEVICE_UNLOCKED);
    assert.equal(attributes.get(h.asset.Tag.SYNC_TYPE), h.asset.SyncType.NEVER);
    assert.equal(attributes.get(h.asset.Tag.WRAP_TYPE), h.asset.WrapType.NEVER);
    assert.equal(attributes.get(h.asset.Tag.CONFLICT_RESOLUTION), h.asset.ConflictResolution.OVERWRITE);
    assert.equal(attributes.has(h.asset.Tag.IS_PERSISTENT), false);
    assert.equal(JSON.parse(Buffer.from(attributes.get(h.asset.Tag.SECRET)).toString('utf8')).version, 1);
  }
  assert.ok(h.state.calls.query.every(query =>
    !query.has(h.asset.Tag.RETURN_TYPE) ||
    query.get(h.asset.Tag.RETURN_TYPE) === h.asset.ReturnType.ALL));

  const loaded = await EasCredentialStore.load(EasCampus.SHENZHEN, 'synthetic-sz-001');
  assert.ok(loaded instanceof EasCredentials);
  assert.deepEqual(loaded, shenzhen);
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, 'synthetic-bb-002'), undefined);
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, ''), undefined);
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, '   '), undefined);

  await EasCredentialStore.save(EasCampus.SHENZHEN,
    new EasCredentials('synthetic-sz-003', 'synthetic-password-c', ''));
  assert.equal(h.state.records.size, 1);
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, 'synthetic-sz-001'), undefined);
  assert.deepEqual(await EasCredentialStore.load(EasCampus.SHENZHEN, 'synthetic-sz-003'),
    new EasCredentials('synthetic-sz-003', 'synthetic-password-c', ''));
  assert.ok(h.state.calls.query.every(query => query.get(h.asset.Tag.RETURN_TYPE) === h.asset.ReturnType.ALL));

  await EasCredentialStore.clear(EasCampus.SHENZHEN);
  await EasCredentialStore.clear(EasCampus.SHENZHEN);
  assert.equal(h.state.records.size, 0);
});

test('empty passwords are rejected without writing or replacing credentials', async () => {
  const h = harness();
  const { EasCampus } = h.load('feature/eas/EasSession');
  const { EasCredentials, EasCredentialStore } = h.load('feature/eas/auth/EasCredentialStore');
  const rejected = new EasCredentials(
    'synthetic-empty-password-student', '', 'synthetic-empty-password-totp');

  await assert.rejects(EasCredentialStore.save(EasCampus.SHENZHEN, rejected), error => {
    assert.match(error.message, /教务凭据保存失败/);
    assert.equal(error.message.includes(rejected.studentId), false);
    assert.equal(error.message.includes(rejected.totpSecret), false);
    return true;
  });
  assert.equal(h.state.calls.add.length, 0);
  assert.equal(h.state.records.size, 0);

  const existing = new EasCredentials('synthetic-existing-student', 'synthetic-existing-password',
    'synthetic-existing-totp');
  await EasCredentialStore.save(EasCampus.SHENZHEN, existing);
  await assert.rejects(EasCredentialStore.save(EasCampus.SHENZHEN, rejected),
    /教务凭据保存失败/);

  assert.equal(h.state.calls.add.length, 1);
  assert.equal(h.state.records.size, 1);
  assert.deepEqual(await EasCredentialStore.load(EasCampus.SHENZHEN, existing.studentId), existing);
});

test('storage errors stay generic, failed writes do not block later work and corrupt records are unusable', async () => {
  const h = harness();
  const { EasCampus } = h.load('feature/eas/EasSession');
  const { EasCredentials, EasCredentialStore } = h.load('feature/eas/auth/EasCredentialStore');
  const credentials = new EasCredentials('synthetic-student-secret', 'synthetic-password-secret',
    'synthetic-totp-secret');
  const sensitive = [credentials.studentId, credentials.password, credentials.totpSecret];
  const assertGeneric = (pattern) => error => {
    assert.match(error.message, pattern);
    for (const value of sensitive) assert.equal(error.message.includes(value), false);
    assert.equal(error.message.includes('synthetic storage detail'), false);
    return true;
  };

  h.state.hooks.add = async () => {
    throw platformError('synthetic storage detail ' + sensitive.join(' '), 24000008);
  };
  await assert.rejects(EasCredentialStore.save(EasCampus.SHENZHEN, credentials),
    assertGeneric(/教务凭据保存失败/));

  h.state.hooks.add = undefined;
  await EasCredentialStore.save(EasCampus.SHENZHEN, credentials);
  assert.deepEqual(await EasCredentialStore.load(EasCampus.SHENZHEN, credentials.studentId), credentials);

  h.state.hooks.query = async () => {
    throw platformError('synthetic storage detail ' + sensitive.join(' '), 24000001);
  };
  await assert.rejects(EasCredentialStore.load(EasCampus.SHENZHEN, credentials.studentId),
    assertGeneric(/教务凭据读取失败/));

  h.state.hooks.query = undefined;
  const stored = [...h.state.records.values()][0];
  stored.set(h.asset.Tag.SECRET, Buffer.from('{"version":1,"studentId":', 'utf8'));
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, credentials.studentId), undefined);

  stored.set(h.asset.Tag.SECRET, Buffer.from(JSON.stringify({
    version: 2,
    studentId: credentials.studentId,
    password: credentials.password,
    totpSecret: credentials.totpSecret
  }), 'utf8'));
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, credentials.studentId), undefined);

  stored.set(h.asset.Tag.SECRET, Buffer.from(JSON.stringify({
    version: 1,
    studentId: credentials.studentId,
    password: '',
    totpSecret: credentials.totpSecret
  }), 'utf8'));
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, credentials.studentId), undefined);

  h.state.hooks.remove = async () => {
    throw platformError('synthetic storage detail ' + credentials.studentId, 24000008);
  };
  await assert.rejects(EasCredentialStore.clear(EasCampus.SHENZHEN), assertGeneric(/教务凭据清除失败/));
  h.state.hooks.remove = undefined;
  await EasCredentialStore.clear(EasCampus.SHENZHEN);
});

test('serialization prevents an in-flight save from recreating a logged-out credential', async () => {
  const h = harness();
  const { EasCampus } = h.load('feature/eas/EasSession');
  const { EasCredentials, EasCredentialStore } = h.load('feature/eas/auth/EasCredentialStore');
  let releaseAdd;
  let enteredAdd;
  const addEntered = new Promise(resolve => { enteredAdd = resolve; });
  const addGate = new Promise(resolve => { releaseAdd = resolve; });
  h.state.hooks.add = async () => {
    enteredAdd();
    await addGate;
  };

  const saving = EasCredentialStore.save(EasCampus.SHENZHEN,
    new EasCredentials('synthetic-student', 'synthetic-password', ''));
  await addEntered;
  const clearing = EasCredentialStore.clear(EasCampus.SHENZHEN);
  await Promise.resolve();
  assert.equal(h.state.calls.remove.length, 0);

  releaseAdd();
  await Promise.all([saving, clearing]);
  assert.equal(h.state.calls.add.length, 1);
  assert.equal(h.state.calls.remove.length, 1);
  assert.equal(h.state.records.size, 0);
  assert.equal(await EasCredentialStore.load(EasCampus.SHENZHEN, 'synthetic-student'), undefined);
});

test('TOTP validates canonical Base32 secrets with optional compliant padding and case', () => {
  const h = harness();
  const { isValidTotpSecret } = h.load('feature/eas/auth/EasTotp');
  for (const secret of [
    'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
    'mzxw6ytboi',
    'MY======',
    'my',
    'MZXW6===',
    'MZXW6'
  ]) {
    assert.equal(isValidTotpSecret(secret), true, secret);
  }
  for (const secret of [
    '', ' ', 'A', 'ABC', 'A=======', 'MZXW6==', 'MZXW6====', 'MZXW6===X',
    'MZ======', 'MZXW!===', 'MZXW 6===', '0189', '======', 'A'.repeat(6561)
  ]) {
    assert.equal(isValidTotpSecret(secret), false, secret);
  }
  assert.equal(isValidTotpSecret(null), false);
});

test('TOTP uses platform HMAC-SHA1, matches RFC 6238 vectors and rotates every 30 seconds', async () => {
  const h = harness();
  const { generateTotp } = h.load('feature/eas/auth/EasTotp');
  const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
  const vectors = [
    [59, '287082'],
    [1111111109, '081804'],
    [1111111111, '050471'],
    [1234567890, '005924'],
    [2000000000, '279037'],
    [20000000000, '353130']
  ];
  for (const [seconds, expected] of vectors) {
    assert.equal(await generateTotp(secret, seconds * 1000), expected);
  }
  assert.deepEqual(h.state.calls.hmac.slice(0, 3), [
    ['keygen', 'HMAC'],
    ['convertKey', 20],
    ['mac', 'HMAC', 'SHA1']
  ]);
  assert.equal(await generateTotp(secret.toLowerCase(), 59000), '287082');
  assert.equal(await generateTotp('MY======', 0), await generateTotp('my', 0));
  assert.equal(await generateTotp(secret, 29999), await generateTotp(secret, 0));
  assert.notEqual(await generateTotp(secret, 30000), await generateTotp(secret, 0));
  assert.equal(await generateTotp(secret, 30000), await generateTotp(secret, 59999));
});

test('TOTP rejects invalid secrets and times and sanitizes platform failures', async () => {
  const h = harness();
  const { generateTotp } = h.load('feature/eas/auth/EasTotp');
  const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
  for (const invalid of ['', 'ABC', 'not-base32!', 'MZXW6==']) {
    await assert.rejects(generateTotp(invalid, 0), error => {
      assert.equal(error.message.includes(invalid) && invalid.length > 0, false);
      return true;
    });
  }
  for (const invalidTime of [Number.NaN, Number.POSITIVE_INFINITY, -1, '0']) {
    await assert.rejects(generateTotp(secret, invalidTime));
  }
  h.state.hmacError = 'synthetic platform failure ' + secret;
  await assert.rejects(generateTotp(secret, 59000), error => {
    assert.equal(error.message.includes(secret), false);
    assert.match(error.message, /动态验证码生成失败/);
    return true;
  });
});

function integrationHarness() {
  const base = harness();
  const prefData = new Map();
  const appState = new Map();
  const prefHooks = {};
  const cache = new Map();
  global.AppStorage = {
    get: key => appState.get(key),
    setOrCreate: (key, value) => appState.set(key, value)
  };
  const preferences = {
    getPreferences: async () => ({
      get: async (key, fallback) => prefData.has(key) ? prefData.get(key) : fallback,
      put: async (key, value) => {
        if (prefHooks.put) await prefHooks.put(key, value);
        prefData.set(key, value);
      },
      delete: async key => {
        if (prefHooks.delete) await prefHooks.delete(key);
        prefData.delete(key);
      },
      flush: async () => {
        if (prefHooks.flush) await prefHooks.flush();
      }
    })
  };
  const modules = {
    '@kit.AssetStoreKit': { asset: base.asset },
    '@kit.ArkData': { preferences },
    '@kit.ArkTS': {
      buffer: Buffer,
      util: { TextEncoder: class { encodeInto(value) { return Buffer.from(value, 'utf8'); } } },
      url: { URL: Object.assign(URL, { parseURL: URL.parse }) }
    },
    '@kit.BasicServicesKit': {},
    '@kit.CryptoArchitectureKit': { cryptoFramework: {
      createSymKeyGenerator: () => ({ convertKey: async blob => ({ data: Uint8Array.from(blob.data) }) }),
      createMac: () => {
        let mac;
        return {
          init: async key => { mac = crypto.createHmac('sha1', Buffer.from(key.data)); },
          update: async blob => { mac.update(Buffer.from(blob.data)); },
          doFinal: async () => ({ data: new Uint8Array(mac.digest()) })
        };
      }
    } }
  };
  function load(file) {
    let absolute = path.isAbsolute(file) ? file : path.join(root, file);
    if (!absolute.endsWith('.ets')) absolute += '.ets';
    if (cache.has(absolute)) return cache.get(absolute).exports;
    const mod = { exports: {} };
    cache.set(absolute, mod);
    const compiled = ts.transpileModule(fs.readFileSync(absolute, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    new Function('require', 'module', 'exports', compiled)(name => {
      if (Object.prototype.hasOwnProperty.call(modules, name)) return modules[name];
      if (name.startsWith('@kit.')) return {};
      return load(path.resolve(path.dirname(absolute), name));
    }, mod, mod.exports);
    return mod.exports;
  }
  const { EasCampus, EasSession } = load('feature/eas/EasSession');
  const { EasSessionStore } = load('feature/eas/EasSessionStore');
  const { EasCredentials, EasCredentialStore } = load('feature/eas/auth/EasCredentialStore');
  const { EasAccess } = load('feature/eas/auth/EasAccess');
  const { EasCas } = load('feature/eas/auth/EasCas');
  const store = EasSessionStore.getInstance();
  EasSessionStore.instance = store;
  store.bindCredentialRemoval(
    campus => EasCredentialStore.clear(campus),
    async (campus, studentId) => {
      const saved = await EasCredentialStore.load(campus, studentId);
      return saved !== undefined ? () => EasCredentialStore.save(campus, saved) : undefined;
    }
  );
  const initSession = async (opts = {}) => {
    await store.init({});
    const s = new EasSession();
    s.campus = opts.campus ?? EasCampus.SHENZHEN;
    s.stuId = opts.stuId ?? 'synthetic-sz-100';
    s.webBaseUrl = opts.webBaseUrl ?? 'https://jw.hitsz.edu.cn';
    s.demoMode = opts.demoMode ?? false;
    s.webCookies.set('JSESSIONID', 'synthetic-session');
    s.webCookies.set('route', 'synthetic-route');
    await store.save(s);
    return store.load(s.campus);
  };
  return {
    state: base.state,
    prefData,
    prefHooks,
    store,
    EasCampus,
    EasSession,
    EasCredentials,
    EasCredentialStore,
    EasAccess,
    EasCas,
    initSession
  };
}

test('first-time credential save rolls back AssetStore and Preferences on add, put, or flush failure', async () => {
  for (const mode of ['add', 'put', 'flush']) {
    const h = integrationHarness();
    const session = await h.initSession();
    const creds = new h.EasCredentials(session.stuId, 'first-pass', 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
    if (mode === 'add') {
      h.state.hooks.add = async () => { throw platformError('add failed', 24000008); };
    } else {
      h.prefHooks[mode] = async () => { throw new Error(mode + ' failed'); };
    }
    await assert.rejects(
      h.store.configureCredentials(session, () => h.EasCredentialStore.save(session.campus, creds), true),
      mode === 'add' ? /教务凭据保存失败/ : /本机设置未能保存/
    );
    h.state.hooks.add = undefined;
    h.prefHooks[mode] = undefined;
    assert.equal(h.state.records.size, 0, mode + ': AssetStore must stay empty');
    const after = await h.store.load(h.EasCampus.SHENZHEN);
    assert.equal(after.credentialRevision, 0, mode);
    assert.equal(after.trustDevice, false, mode);
  }
});

test('updating credentials preserves original AssetStore and Preferences on read, add, put, or flush failure', async () => {
  for (const mode of ['read', 'add', 'put', 'flush']) {
    const h = integrationHarness();
    const session = await h.initSession();
    const original = new h.EasCredentials(session.stuId, 'original-pass', 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
    const updated = new h.EasCredentials(session.stuId, 'updated-pass', 'MZXW6YTBOI');
    await h.store.configureCredentials(session, () => h.EasCredentialStore.save(session.campus, original), false);
    const saved = await h.store.load(h.EasCampus.SHENZHEN);
    assert.ok(saved.credentialRevision > 0);

    if (mode === 'read') {
      h.state.hooks.query = async () => { throw platformError('query failed', 24000001); };
    } else if (mode === 'add') {
      h.state.hooks.add = async () => { throw platformError('add failed', 24000008); };
    } else if (mode === 'flush') {
      h.prefHooks.flush = async () => {
        h.prefHooks.flush = undefined;
        throw new Error('flush failed');
      };
    } else {
      h.prefHooks.put = async key => {
        if (key === 'eas_session_SHENZHEN') {
          h.prefHooks.put = undefined;
          throw new Error('put failed');
        }
      };
    }

    await assert.rejects(
      h.store.configureCredentials(saved, () => h.EasCredentialStore.save(saved.campus, updated), true),
      mode === 'read' ? /教务凭据读取失败/ : mode === 'add' ? /教务凭据保存失败/ : /本机设置未能保存/
    );
    h.state.hooks.query = undefined;
    h.state.hooks.add = undefined;
    h.prefHooks[mode] = undefined;

    const afterCreds = await h.EasCredentialStore.load(h.EasCampus.SHENZHEN, session.stuId);
    assert.deepEqual(afterCreds, original, mode + ': original credentials must be preserved');
    const afterSession = await h.store.load(h.EasCampus.SHENZHEN);
    assert.equal(afterSession.credentialRevision, saved.credentialRevision, mode);
    assert.equal(afterSession.trustDevice, false, mode);
  }
});

test('deleting credentials preserves original AssetStore and Preferences on remove, put, or flush failure', async () => {
  for (const mode of ['remove', 'put', 'flush']) {
    const h = integrationHarness();
    const session = await h.initSession();
    const original = new h.EasCredentials(session.stuId, 'original-pass', 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
    await h.store.configureCredentials(session, () => h.EasCredentialStore.save(session.campus, original), true);
    const saved = await h.store.load(h.EasCampus.SHENZHEN);
    assert.equal(saved.trustDevice, true);

    if (mode === 'remove') {
      h.state.hooks.remove = async () => { throw platformError('remove failed', 24000008); };
    } else if (mode === 'flush') {
      h.prefHooks.flush = async () => {
        h.prefHooks.flush = undefined;
        throw new Error('flush failed');
      };
    } else {
      h.prefHooks.put = async key => {
        if (key === 'eas_session_SHENZHEN') {
          h.prefHooks.put = undefined;
          throw new Error('put failed');
        }
      };
    }

    await assert.rejects(
      h.store.configureCredentials(saved, undefined),
      mode === 'remove' ? /教务凭据清除失败/ : /本机设置未能保存/
    );
    h.state.hooks.remove = undefined;
    h.prefHooks[mode] = undefined;

    const afterCreds = await h.EasCredentialStore.load(h.EasCampus.SHENZHEN, session.stuId);
    assert.deepEqual(afterCreds, original, mode + ': deleted credentials must be restored');
    const afterSession = await h.store.load(h.EasCampus.SHENZHEN);
    assert.equal(afterSession.credentialRevision, saved.credentialRevision, mode);
    assert.equal(afterSession.trustDevice, true, mode);
  }
});

test('updateCredentialTrustDevice bumps revision without rewriting AssetStore and rolls back on put/flush failure', async () => {
  const h = integrationHarness();
  const session = await h.initSession();
  const original = new h.EasCredentials(session.stuId, 'original-pass', 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
  await h.store.configureCredentials(session, () => h.EasCredentialStore.save(session.campus, original), false);
  const saved = await h.store.load(h.EasCampus.SHENZHEN);
  const addsBefore = h.state.calls.add.length;

  await h.store.updateCredentialTrustDevice(saved, true);
  assert.equal(h.state.calls.add.length, addsBefore, 'AssetStore must not be rewritten');
  const enabled = await h.store.load(h.EasCampus.SHENZHEN);
  assert.equal(enabled.trustDevice, true);
  assert.ok(enabled.credentialRevision > saved.credentialRevision);

  for (const mode of ['put', 'flush']) {
    h.prefHooks[mode] = async () => {
      h.prefHooks[mode] = undefined;
      throw new Error(mode + ' failed');
    };
    await assert.rejects(h.store.updateCredentialTrustDevice(enabled, false), /本机设置未能保存/);
    const afterFail = await h.store.load(h.EasCampus.SHENZHEN);
    assert.equal(afterFail.credentialRevision, enabled.credentialRevision, mode);
    assert.equal(afterFail.trustDevice, true, mode);
    assert.equal(h.state.calls.add.length, addsBefore, mode);
  }
});

test('EasSession trustDevice defaults to false, persists only for configured Shenzhen sessions, and resets on account change', async () => {
  const h = integrationHarness();
  const sz = await h.initSession();
  assert.equal(sz.trustDevice, false);
  const creds = new h.EasCredentials(sz.stuId, 'pass-1', '');
  await h.store.configureCredentials(sz, () => h.EasCredentialStore.save(sz.campus, creds), true);
  const saved = await h.store.load(h.EasCampus.SHENZHEN);
  assert.equal(saved.trustDevice, true);

  // Silent renewal inherits trustDevice for the same account.
  const renewed = h.EasSession.decode(saved.encode());
  renewed.webCookies.set('JSESSIONID', 'renewed');
  assert.equal(await h.store.save(renewed, saved), true);
  assert.equal((await h.store.load(h.EasCampus.SHENZHEN)).trustDevice, true);

  // Non-Shenzhen, demo, or unconfigured sessions never serialize or restore trustDevice.
  const rawBenbu = JSON.parse(saved.encode());
  rawBenbu.campus = h.EasCampus.BENBU;
  assert.equal(h.EasSession.decode(JSON.stringify(rawBenbu)).trustDevice, false);
  const rawDemo = JSON.parse(saved.encode());
  rawDemo.demoMode = true;
  assert.equal(h.EasSession.decode(JSON.stringify(rawDemo)).trustDevice, false);
  const rawNoRev = JSON.parse(saved.encode());
  delete rawNoRev.credentialRevision;
  assert.equal(h.EasSession.decode(JSON.stringify(rawNoRev)).trustDevice, false);

  // Switching student id clears binding and resets trustDevice.
  const other = new h.EasSession();
  other.campus = h.EasCampus.SHENZHEN;
  other.stuId = 'other-student';
  other.webBaseUrl = 'https://jw.hitsz.edu.cn';
  other.webCookies.set('JSESSIONID', 'other');
  assert.equal(await h.store.save(other), true);
  const loadedOther = await h.store.load(h.EasCampus.SHENZHEN);
  assert.equal(loadedOther.credentialRevision, 0);
  assert.equal(loadedOther.trustDevice, false);
});

function runTrustDialogScript(script, address, bodyText, buttons) {
  const makeEl = (label, form = null) => ({
    innerText: label,
    textContent: label,
    value: '',
    disabled: false,
    readOnly: false,
    form,
    clicked: 0,
    getClientRects: () => [{}],
    getAttribute: () => null,
    hasAttribute: () => false,
    matches: () => false,
    click() { this.clicked++; }
  });
  const buttonEls = buttons.map(label => makeEl(label));
  const dialog = {
    innerText: bodyText,
    textContent: bodyText,
    getClientRects: () => [{}],
    querySelectorAll: selector => selector.includes('button') ? buttonEls : []
  };
  const doc = {
    baseURI: address,
    body: { innerText: bodyText },
    querySelectorAll: selector => {
      if (selector.includes('trust-device-content')) return buttons.length > 0 ? [dialog] : [];
      return [];
    }
  };
  const pageUrl = new URL(address);
  const win = { top: null };
  win.top = win;
  const result = new Function('window', 'location', 'document', 'getComputedStyle', 'URL', 'Event',
    'return ' + script)(
    win,
    { href: address, pathname: pageUrl.pathname, origin: pageUrl.origin },
    doc,
    () => ({ visibility: 'visible' }),
    URL,
    class {}
  );
  return { result, clicks: buttonEls.map(b => b.clicked) };
}

test('EasCas stops on trust dialogs when trustDevice is false and clicks only after OTP when true', async () => {
  const address = 'https://ids.hit.edu.cn/authserver/reAuthCheck/reAuthLoginView.do';
  const makeWeb = (onScript) => ({
    getUrl: () => address,
    runJavaScript: async script => JSON.stringify(onScript(script))
  });

  // trustDevice = false: stops immediately on trust dialog and on body text without clicking.
  {
    const h = integrationHarness();
    h.EasAccess.visible(true);
    const session = await h.initSession();
    const creds = new h.EasCredentials(session.stuId, 'pass-1', 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
    await h.store.configureCredentials(session, () => h.EasCredentialStore.save(session.campus, creds), false);
    const saved = await h.store.load(h.EasCampus.SHENZHEN);
    const active = h.EasAccess.capture(h.EasCampus.SHENZHEN);
    const cas = new h.EasCas(saved, active);
    cas.origin = 'https://ids.hit.edu.cn';
    cas.attempted.add('otp');
    const clicksSeen = [];
    const web = makeWeb(script => {
      const outcome = runTrustDialogScript(script, address, '是否信任此设备？', ['信任此设备', '不信任']);
      clicksSeen.push(outcome.clicks);
      return outcome.result;
    });
    assert.equal(await cas.advance(web, address, () => true), false);
    assert.deepEqual(clicksSeen, [[0, 0]]);

    const textOnlyOutcome = [];
    const textWeb = makeWeb(script => {
      const outcome = runTrustDialogScript(script, address, '是否信任此设备？', []);
      textOnlyOutcome.push(outcome.result);
      return outcome.result;
    });
    assert.equal(await cas.advance(textWeb, address, () => true), false);
    assert.deepEqual(textOnlyOutcome, ['stop']);
  }

  // trustDevice = true: never clicks before OTP; clicks unique trust button once after OTP.
  {
    const h = integrationHarness();
    h.EasAccess.visible(true);
    const session = await h.initSession();
    const creds = new h.EasCredentials(session.stuId, 'pass-1', 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ');
    await h.store.configureCredentials(session, () => h.EasCredentialStore.save(session.campus, creds), true);
    const saved = await h.store.load(h.EasCampus.SHENZHEN);
    const active = h.EasAccess.capture(h.EasCampus.SHENZHEN);
    const cas = new h.EasCas(saved, active);
    cas.origin = 'https://ids.hit.edu.cn';
    const buttonClicks = [0, 0];
    const web = makeWeb(script => {
      const outcome = runTrustDialogScript(script, address, '是否信任此设备？', ['信任此设备', '不信任']);
      outcome.clicks.forEach((c, idx) => { buttonClicks[idx] += c; });
      return outcome.result;
    });
    // Before OTP submission: must refuse.
    assert.equal(await cas.advance(web, address, () => true), false);
    assert.deepEqual(buttonClicks, [0, 0]);
    // After OTP submission: clicks the unique trust button once.
    cas.attempted.add('otp');
    assert.equal(await cas.advance(web, address, () => true), true);
    assert.deepEqual(buttonClicks, [1, 0]);
    // If store's trustDevice changes mid-flow to false, refuses to click.
    const cas2 = new h.EasCas(saved, active);
    cas2.origin = 'https://ids.hit.edu.cn';
    cas2.attempted.add('otp');
    await h.store.updateCredentialTrustDevice(saved, false);
    const active2 = h.EasAccess.capture(h.EasCampus.SHENZHEN);
    const cas3 = new h.EasCas(saved, active2);
    cas3.origin = 'https://ids.hit.edu.cn';
    cas3.attempted.add('otp');
    assert.equal(await cas3.advance(web, address, () => true), false);
    assert.deepEqual(buttonClicks, [1, 0]);
  }
});

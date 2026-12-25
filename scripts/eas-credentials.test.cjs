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

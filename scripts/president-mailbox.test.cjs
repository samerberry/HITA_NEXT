const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const source = name => fs.readFileSync(path.join(root, 'feature/mailbox', name + '.ets'), 'utf8');
function load(name, mocks = {}) {
  const mod = { exports: {} };
  const compiled = ts.transpileModule(source(name), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', 'canIUse', compiled)(key => {
    assert.ok(Object.hasOwn(mocks, key), 'Unmocked dependency ' + key);
    return mocks[key];
  }, mod, mod.exports, mocks.canIUse ?? (() => true));
  return mod.exports;
}

const models = load('MailboxLetter');
const { MailboxLetter, MailboxOptions, mailboxChoices, validMailboxPhone } = models;
function filled() {
  return Object.assign(new MailboxLetter(), {
    title: ' 意见 & 建议 ', content: ' 测试\n第二行 ', name: ' 示例 ', gender: '1',
    phone: '13000000000', email: 'example_test@example.org', topic: '建议', sender: '学生'
  });
}

const api = 'https://www.hitsz.edu.cn/_web/_customize/hitsz/leadermail/';
const sms = { result: '{"isSuccess":true}', cookies: 'JSESSIONID=local-test; Path=/; HttpOnly' };
function fakeClient(steps = [], demo = false) {
  const calls = [];
  const http = {
    RequestMethod: { GET: 'GET', POST: 'POST' }, HttpDataType: { STRING: 1 },
    createHttp() {
      return {
        request: async (url, options) => {
          calls.push({ url, ...options });
          const item = steps.shift();
          if (item instanceof Error) throw item;
          const reply = typeof item === 'string' ? { result: item } : item;
          return { responseCode: 200, header: {}, ...reply };
        },
        destroy() {}
      };
    }
  };
  const { MailboxClient } = load('MailboxClient', { '@kit.NetworkKit': { http }, './MailboxLetter': models });
  return { client: new MailboxClient(demo), calls };
}

test('official options, mandatory fields and letter bounds follow the Shenzhen form', () => {
  assert.deepEqual(mailboxChoices(' ["学生",{"value":"学生","label":"其他"},{"code":"家长"},{"name":" 校外人员 "},{"label":"教职工"},null,""] '),
    ['学生', '家长', '校外人员', '教职工']);
  assert.deepEqual(mailboxChoices('{}'), []);
  assert.equal(validMailboxPhone('10000000000'), false);
  const options = new MailboxOptions();
  assert.equal(filled().issue(options), '');
  for (const [field, value] of [['email', 'broken'], ['title', ' '], ['title', 'a'.repeat(256)], ['content', ''],
    ['content', 'a'.repeat(65536)], ['name', 'a'.repeat(51)], ['gender', '2'], ['sender', '非法'], ['topic', '非法'],
    ['phone', '+8613000000000']]) {
    const letter = filled();
    letter[field] = value;
    assert.ok(letter.issue(options), field);
  }
  assert.equal(Object.assign(filled(), { content: '文'.repeat(65535) }).issue(options), '');
});

test('sequential options + SMS + user confirmation + code check + one commit use the same private session', async () => {
  const steps = [
    { result: '["建议"]', header: { 'set-cookie': ['other=x; Path=/', 'JSESSIONID=first; Path=/; HttpOnly'] } },
    '[{"label":"学生"}]', sms, '  "success" ', '\uFEFFsuccess'
  ];
  const { client, calls } = fakeClient(steps);
  const letter = filled();
  const choices = await client.loadOptions();
  assert.deepEqual(choices.topics, ['建议']);
  assert.deepEqual(choices.senders, ['学生']);
  assert.equal(calls[1].header.Cookie, 'JSESSIONID=first');
  assert.equal(await client.sendCode(letter.phone), '');
  assert.ok(client.remaining() > 0 && client.remaining() <= 120);
  assert.ok(await client.sendCode(letter.phone));
  assert.equal(calls.length, 3);
  let confirmed = 0;
  assert.equal(await client.submit(letter, '12&3=4', async () => {
    confirmed++;
    assert.equal(calls.length, 3);
    letter.title = '确认之后改变编辑器不改变已确认信件';
    return true;
  }), '');
  assert.equal(confirmed, 1);
  assert.deepEqual(calls.map(c => c.url), ['form/api/newTypes.rst', 'form/api/fromTypes.rst',
    'sms/api/sendSms.rst?phone=13000000000', 'sms/api/checkSms.rst', 'form/api/commit.rst'].map(p => api + p));
  assert.deepEqual(calls.map(c => c.method), ['GET', 'GET', 'POST', 'POST', 'POST']);
  assert.ok(calls.every(c => !c.usingCache && c.maxRedirects === 0 && c.header.Referer === models.SZ_FORM));
  assert.equal(calls[3].header.Cookie, 'JSESSIONID=local-test');
  assert.equal(calls[4].header.Cookie, 'JSESSIONID=local-test');
  assert.equal(calls[3].extraData, 'inputCode=12%263%3D4&phone=13000000000');
  assert.deepEqual(JSON.parse(calls[4].extraData), {
    leaderName: '书记', title: '意见 & 建议', senderName: '示例', gender: '1', senderPhone: '13000000000',
    senderEmail: 'example_test@example.org', fromType: '学生', newType: '建议', content: '测试\n第二行', localeCH: true
  });
  assert.match(calls[4].header['Content-Type'], /^application\/json/);
  assert.ok(await client.submit(letter, '12345', async () => true));
  assert.equal(calls.length, 5);
});

test('no request without an eligible session, valid number, matching SMS and explicit confirmation', async () => {
  const demo = fakeClient([], true);
  const letter = filled();
  await demo.client.loadOptions();
  assert.ok(await demo.client.sendCode(letter.phone));
  assert.ok(await demo.client.submit(letter, '123', async () => true));
  assert.deepEqual(demo.calls, []);
  const { client, calls } = fakeClient([sms]);
  assert.ok(await client.sendCode('1234'));
  assert.ok(await client.submit(letter, '123', async () => true));
  assert.equal(calls.length, 0);
  assert.equal(await client.sendCode(letter.phone), '');
  assert.ok(await client.submit(letter, '', async () => true));
  assert.ok(await client.submit(Object.assign(filled(), { phone: '13100000000' }), '123', async () => true));
  assert.equal(await client.submit(letter, '123', async () => false), '已取消');
  assert.equal(calls.length, 1);
  let resolve;
  const pending = client.submit(letter, '123', () => new Promise(r => { resolve = r; }));
  assert.ok(await client.submit(letter, '123', async () => true));
  client.close();
  resolve(true);
  assert.ok(await pending);
  assert.equal(calls.length, 1);
});

test('missing cookies, failed SMS or failed verification never dispatch a letter', async () => {
  const letter = filled();
  for (const reply of ['{"isSuccess":true}', '{"isSuccess":"true"}', '{"isSuccess":false}', 'html', { responseCode: 302 }]) {
    const { client, calls } = fakeClient([reply]);
    assert.ok(await client.sendCode(letter.phone));
    assert.ok(await client.submit(letter, '123', async () => true));
    assert.equal(calls.length, 1);
  }
  for (const reply of ['验证码错误', 'unsuccessful', '<html>success</html>', { result: 'success', responseCode: 503 },
    { result: 'success', cookies: 'JSESSIONID=; Path=/' }, new Error('offline')]) {
    const { client, calls } = fakeClient([sms, reply]);
    assert.equal(await client.sendCode(letter.phone), '');
    assert.ok(await client.submit(letter, '123', async () => true));
    assert.equal(calls.length, 2);
  }
});

test('ambiguous commit or rejection never retries automatically or reuses an authorization', async () => {
  for (const reply of [new Error('timeout'), { responseCode: 500, result: 'success' }, '<html>success</html>', '拒绝']) {
    const { client, calls } = fakeClient([sms, 'success', reply]);
    const letter = filled();
    assert.equal(await client.sendCode(letter.phone), '');
    assert.ok(await client.submit(letter, '123', async () => true));
    assert.ok(await client.submit(letter, '123', async () => true));
    assert.equal(calls.length, 3);
  }
});

test('main campus opens a mail draft only and encoded text cannot inject extra recipients', () => {
  const letter = new MailboxLetter();
  assert.equal(letter.mailto(), 'mailto:xzxx@hit.edu.cn');
  letter.secretary = true;
  letter.title = '测试\r\nBcc: x&cc=a+b@example.org';
  letter.content = 'a #b ?c=1&to=bad';
  const url = new URL(letter.mailto());
  assert.equal(url.pathname, 'sjxx@hit.edu.cn');
  assert.deepEqual([...url.searchParams.keys()], ['subject', 'body']);
  assert.equal(url.searchParams.get('subject'), letter.title.replace('\r\n', ' '));
  assert.equal(url.searchParams.get('body'), letter.content);
  const page = fs.readFileSync(path.join(root, 'pages/PresidentMailboxPage.ets'), 'utf8');
  assert.match(page, /this\.client\.submit\(letter, this\.code, \(\) => this\.confirm/);
  assert.match(page, /choice\.index === 1/);
  assert.match(page, /startAbility\(\{ action: 'ohos.want.action.viewData', uri: letter\.mailto\(\)/);
  assert.match(page, /openSite\(WH_MAILBOX/);
  assert.match(page, /openSite\(WH_VPN/);
  assert.match(page, /call\.makeCall\(WH_OFFICE/);
});

function fakeStorage(hasDigest = true) {
  const files = new Map();
  const fileIo = {
    accessSync: p => files.has(p), readTextSync: p => files.get(p), openSync: p => ({ fd: p }),
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 }, closeSync() {}, unlinkSync: p => files.delete(p),
    writeSync: (p, bytes) => { files.set(p, Buffer.from(bytes).toString()); return bytes.byteLength; },
    renameSync: (a, b) => { files.set(b, files.get(a)); files.delete(a); }
  };
  const util = { generateRandomUUID: crypto.randomUUID, TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } } };
  const cryptoFramework = { createMd() {
    const digest = crypto.createHash('sha256');
    return { update: ({ data }) => digest.update(data), digest: () => ({ data: digest.digest() }) };
  } };
  const { MailboxStore } = load('MailboxStore', {
    './MailboxLetter': models, '@kit.ArkTS': { util, buffer: Buffer }, '@kit.CoreFileKit': { fileIo },
    '@kit.CryptoArchitectureKit': { cryptoFramework }, canIUse: () => hasDigest
  });
  return { files, fileIo, open: async id => {
    const store = new MailboxStore();
    await store.init({ filesDir: 'private' }, id ? { campus: 'test', demoMode: false, stuId: id } : undefined);
    return store;
  } };
}

test('local drafts resume per account and campus, keep multiple letters, and never persist the SMS or cookie', async () => {
  const { files, open } = fakeStorage();
  const store = await open('school-account');
  const folder = store.folder(0);
  const first = Object.assign(filled(), { smsCode: 'unused-code', cookie: 'never-save' });
  folder.save(first);
  const second = Object.assign(filled(), { title: '第二封', content: '字'.repeat(65535) });
  folder.save(second);
  assert.equal(folder.drafts.length, 2);
  assert.equal(store.flush(0), true);
  assert.doesNotMatch(JSON.stringify([...files]), /school-account|unused-code|never-save/);
  for (const id of ['different', undefined]) {
    const other = await open(id);
    assert.equal(other.load(0), true);
    assert.equal(other.folder(0).drafts.length, 0);
  }
  const restored = await open('school-account');
  assert.ok(restored.load(0) && restored.load(1));
  assert.equal(restored.folder(1).drafts.length, 0);
  const saved = restored.folder(0);
  const current = saved.current();
  assert.equal(current.content.length, 65535);
  current.title = '修改后';
  saved.save(current);
  assert.equal(saved.drafts.length, 2);
  saved.delivered(current);
  assert.equal(saved.sent[0].title, '修改后');
  assert.equal(saved.current().empty(), true);
  assert.equal(saved.drafts.length, 1);
  saved.remember(first);
  saved.remember(Object.assign(filled(), { email: 'update@example.org' }));
  assert.equal(saved.contacts.length, 1);
  assert.equal(saved.contacts[0].email, 'update@example.org');
  assert.doesNotMatch(JSON.stringify(saved.contacts), /unused-code|never-save|content|title/);
});

test('a device without digest support never writes an authenticated user draft into guest storage', async () => {
  const { files, open } = fakeStorage(false);
  const store = await open('private-account');
  assert.equal(store.load(0), false);
  store.folder(0).save(filled());
  assert.equal(store.flush(0), false);
  assert.equal(files.size, 0);
});

test('incomplete writes and corrupt local records do not overwrite a previous draft', async () => {
  const { files, fileIo, open } = fakeStorage();
  const store = await open('owner');
  store.folder(1).save(filled());
  assert.ok(store.flush(1));
  const before = [...files];
  fileIo.writeSync = () => 0;
  assert.equal(store.flush(1), false);
  assert.deepEqual([...files], before);
  files.set(before[0][0], 'corrupt');
  const restored = await open('owner');
  assert.equal(restored.load(1), false);
  assert.equal(restored.flush(1), false);
  assert.equal(files.get(before[0][0]), 'corrupt');
});

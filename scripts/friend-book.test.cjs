const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const source = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/feature/friends/FriendBook.ets'), 'utf8');
const js = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

function setup() {
  const dir = '/private';
  const file = dir + '/friend-timetables-v1.json';
  const files = new Map();
  const openFiles = new Set();
  const state = { fail: '' };
  const io = {
    OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
    accessSync: p => files.has(p),
    stat: async p => ({ size: Buffer.byteLength(files.get(p)) }),
    readText: async p => files.get(p),
    open: async (p, mode) => {
      assert.equal(p, file + '.tmp');
      assert.equal(mode, 7);
      if (state.fail === 'open') throw Error('open');
      files.set(p, '');
      openFiles.add(p);
      return { fd: p };
    },
    write: async (fd, buffer) => {
      assert.ok(openFiles.has(fd));
      if (state.fail === 'write') throw Error('write');
      const bytes = Buffer.from(buffer);
      const length = bytes.length - Number(state.fail === 'short');
      files.set(fd, bytes.toString('utf8', 0, length));
      return length;
    },
    close: async ({ fd }) => {
      assert.ok(openFiles.delete(fd));
      if (state.fail === 'close') throw Error('close');
    },
    rename: async (temp, dest) => {
      assert.equal(dest, file);
      assert.ok(!openFiles.has(temp));
      if (state.fail === 'rename') throw Error('rename');
      files.set(dest, files.get(temp));
      files.delete(temp);
    },
    unlinkSync: p => { assert.equal(p, file + '.tmp'); files.delete(p); }
  };
  const kits = {
    '@kit.CoreFileKit': { fileIo: io },
    '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } } } },
    './FriendCodec': { FriendCodec: { async decode(token) {
      if (!/^HITA1:[a-z]+-[0-9]+$/.test(token)) throw Error('bad token');
      return { shareId: token.split(':')[1].split('-')[0], nickname: '原昵称' };
    } } }
  };
  const mod = {};
  new Function('require', 'exports', js)(id => kits[id], mod);
  const record = (id, alias, version = 1) => new mod.FriendRecord(
    { shareId: id, nickname: alias }, 'HITA1:' + id + '-' + version, 1700000000000 + version);
  return { state, file, files, openFiles, record, check: mod.FriendBook.check, book: () => new mod.FriendBook(dir) };
}

test('friend book reloads local aliases, updates only the chosen record and persists deletion', async () => {
  const h = setup();
  const book = h.book();
  assert.deepEqual(await book.load(), []);
  const a = h.record('a', '一组 🌿');
  const b = h.record('b', '同桌');
  await book.save([a, b]);
  assert.deepEqual(JSON.parse(h.files.get(h.file)), [
    { alias: '一组 🌿', token: a.token, imported: a.imported },
    { alias: '同桌', token: b.token, imported: b.imported }
  ]);
  const restored = h.book();
  const items = await restored.load();
  assert.deepEqual(items, [a, b]);
  const next = h.record('a', '改名', 2);
  h.check(items, next, next.table.nickname, 'a');
  await restored.save([next, items[1]]);
  assert.deepEqual(await h.book().load(), [next, b]);
  await restored.save([b]);
  assert.deepEqual(await h.book().load(), [b]);
  await restored.save([]);
  assert.deepEqual(await h.book().load(), []);
  assert.deepEqual([...h.files.keys()], [h.file]);
});

test('duplicate identities, tokens and aliases are rejected, including updates that collide with another record', () => {
  const { check, record } = setup();
  const records = [record('a', '甲'), record('b', '乙')];
  const other = record('c', '丙');
  assert.throws(() => check(records, record('a', '新昵称', 2), '新昵称', ''), /已添加/);
  assert.throws(() => check(records, { ...other, token: records[1].token }, '丙', ''), /已添加/);
  assert.throws(() => check(records, other, '甲', ''), /备注已使用/);
  assert.throws(() => check(records, records[1], '丙', 'a'), /已添加/);
  assert.throws(() => check(records, other, '乙', 'a'), /备注已使用/);
  assert.throws(() => check(records, other, '丙', 'missing'), /已移除/);
  for (const alias of ['', '我', ' A', '名字\n换行', '小\u202e王', '李'.repeat(41)]) {
    assert.throws(() => check(records, other, alias, ''), /备注/);
  }
  const full = Array.from({ length: 20 }, (_, i) => record(String.fromCharCode(97 + i), String(i)));
  assert.throws(() => check(full, record('z', '新'), '新', ''), /最多/);
  assert.doesNotThrow(() => check(full, record('z', '新'), '新', 'a'));
});

test('unreadable, invalid or duplicated records never get replaced by an empty list', async () => {
  const h = setup();
  const row = { alias: '甲', token: 'HITA1:a-1', imported: 1 };
  for (const text of ['', '{', '{}', 'x'.repeat(1500001), JSON.stringify([row, row]),
    JSON.stringify([{ ...row, imported: '1' }]), JSON.stringify([{ ...row, token: 'invalid' }])]) {
    const book = h.book();
    h.files.set(h.file, text);
    await assert.rejects(book.load());
    await assert.rejects(book.save([]));
    assert.equal(h.files.get(h.file), text);
    assert.equal(h.files.size, 1);
  }
});

test('only one write proceeds and a stale page cannot overwrite a newer friend book', async () => {
  const h = setup();
  const first = h.book();
  const second = h.book();
  await first.load();
  await second.load();
  const a = h.record('a', '甲');
  const pending = first.save([a]);
  await assert.rejects(second.save([]), /正在保存/);
  await pending;
  await assert.rejects(second.save([]), /已更新/);
  assert.deepEqual(await second.load(), [a]);
  await second.save([]);
  await assert.rejects(first.save([a]), /已更新/);
  assert.deepEqual(await h.book().load(), []);
});

for (const failure of ['open', 'write', 'short', 'close', 'rename']) {
  test('friend book keeps old data, releases resources and permits retry on ' + failure + ' failure', async () => {
    const h = setup();
    const book = h.book();
    const a = h.record('a', '甲');
    await book.save([a]);
    const before = h.files.get(h.file);
    h.state.fail = failure;
    await assert.rejects(book.save([]), failure === 'short' ? /未完整保存/ : new RegExp(failure));
    assert.equal(h.openFiles.size, 0);
    assert.deepEqual([...h.files], [[h.file, before]]);
    assert.deepEqual(await h.book().load(), [a]);
    h.state.fail = '';
    await book.save([]);
    assert.deepEqual(await h.book().load(), []);
  });
}

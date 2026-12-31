const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets/feature/learning/platform');
const compiled = new Map();
const origin = 'https://geniusta.hitsz.edu.cn:10086';
const login = origin + '/api/v1/auth/login';
const courses = origin + '/api/v1/courses';
const alias = map => Buffer.from(map.get('ALIAS')).toString();
const missing = () => Object.assign(new Error('missing fixture'), { code: 24000002 });

// No platform accounts, network, real application database or device storage are used.
function harness() {
  const state = { now: 1000000, active: true, calls: [], closed: 0, entries: new Map(), queries: [], removed: [],
    boards: new Map(), reads: 0, batches: 0 };
  const rcp = {
    Request: class {
      constructor(url, method, headers, body) { Object.assign(this, { url, method, headers, body }); }
    },
    createSession: config => ({
      async fetch(request) {
        state.calls.push({ transfer: config.requestConfiguration.transfer, request });
        return state.respond(request);
      },
      close() { state.closed++; }
    })
  };
  const asset = {
    Tag: { ALIAS: 'ALIAS', SECRET: 'SECRET', SYNC_TYPE: 'SYNC', ACCESSIBILITY: 'ACCESS', RETURN_TYPE: 'RETURN' },
    Accessibility: { DEVICE_UNLOCKED: 6 }, SyncType: { NEVER: 7 }, ReturnType: { ALL: 8 },
    async add(map) {
      const key = alias(map);
      if (key === state.failKey || state.entries.has(key)) throw new Error('cannot save fixture');
      state.entries.set(key, new Map(map));
      if (state.cancelAfterSave) state.active = false;
    },
    async query(map) {
      state.queries.push(map);
      if (state.locked) throw Object.assign(new Error('locked'), { code: 24000003 });
      const value = state.entries.get(alias(map));
      if (!value) throw missing();
      return [new Map(value)];
    },
    async remove(map) {
      state.removed.push(alias(map));
      if (!state.entries.delete(alias(map))) throw missing();
    }
  };
  const db = {
    async getLearningContext() { return state.context; },
    async getHomeworkBoards() {
      const { HomeworkBoard } = load(path.join(root, 'HomeworkBoard.ets'));
      return Array.from(state.boards.values(), raw => HomeworkBoard.decode(raw)).filter(Boolean);
    },
    async storeHomeworkBoard(board) {
      if (state.failCommit) throw new Error('failed commit');
      state.boards.set(board.platform, JSON.stringify(board));
    },
    async storeHomeworkBoards(boards) {
      if (state.failCommit) throw new Error('failed commit');
      for (const board of boards) state.boards.set(board.platform, JSON.stringify(board));
      state.batches++;
    },
    async removeHomeworkBoard(platform) { state.boards.delete(platform); }
  };
  const read = async auth => { state.reads++; return state.remote(auth); };
  const kits = {
    '@kit.ArkTS': { buffer: Buffer, util: { TextEncoder: class { encodeInto(s) { return new TextEncoder().encode(s); } } } },
    '@kit.RemoteCommunicationKit': { rcp }, '@kit.AssetStoreKit': { asset }, '@kit.BasicServicesKit': {},
    '../../../common/db/RdbHelper': { RdbHelper: { getInstance: () => db } },
    './GeniusTa': { GeniusTa: { ORIGIN: origin, read, login: async accountId => ({
      platform: 'genius', origin, cookie: 'fixture-credential', accountId, expiresAt: 0
    }) } },
    './Grader': { Grader: { read, DIRECT: 'https://grader.hitsz.edu.cn', GATEWAY: 'https://grader-hitsz-edu-cn-s.hitsz.edu.cn' } },
    './RainClass': { RainClass: { read, ORIGIN: 'https://www.yuketang.cn' } }
  };
  const clock = class extends Date { static now() { return state.now; } };
  const modules = new Map();
  function load(file) {
    if (modules.has(file)) return modules.get(file);
    const mod = {};
    modules.set(file, mod);
    if (!compiled.has(file)) {
      const { outputText } = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
        compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
      });
      compiled.set(file, new Function('require', 'exports', 'Date', outputText));
    }
    compiled.get(file)(name => {
      if (name in kits) return kits[name];
      assert.ok(name.startsWith('.'), name);
      return load(path.resolve(path.dirname(file), name + '.ets'));
    }, mod, clock);
    return mod;
  }
  return Object.assign({ state }, ...['HomeworkTypes', 'HomeworkTransport', 'HomeworkVault', 'HomeworkBoard', 'HomeworkService']
    .map(name => load(path.join(root, name + '.ets'))));
}

test('homework transport returns just the first hop, including repeated cookies, without caching or forwarding', async () => {
  const { HomeworkTransport, state } = harness();
  const http = new HomeworkTransport(origin, () => state.active);
  const cookies = ['a=x; Secure; HttpOnly', 'b=y; Expires=Wed, 01 Jan 2031 00:00:00 GMT'];
  const location = 'https://example.invalid/next';
  state.respond = () => ({ statusCode: 302, headers: { 'SET-Cookie': cookies, LOCATION: location }, toString: () => 'hop' });
  const result = await http.request(courses, new Map([['Cookie', 'a=fixture']]));
  assert.deepEqual([result.status, result.body, result.cookies, result.location], [302, 'hop', cookies, location]);
  assert.equal(state.calls.length, 1);
  const { transfer, request } = state.calls[0];
  assert.equal(transfer.autoRedirect, false);
  assert.deepEqual(transfer.timeout, { connectMs: 9000, transferMs: 20000 });
  assert.deepEqual([request.url, request.method, request.body], [courses, 'GET', undefined]);
  assert.equal(request.headers.Cookie, 'a=fixture');
  assert.match(request.headers['Cache-Control'], /no-store/);
  state.respond = () => ({ statusCode: 200, headers: { 'Set-Cookie': cookies[0] }, toString: () => '{}' });
  assert.deepEqual((await http.request(login, new Map(), '{}')).cookies, [cookies[0]]);
  assert.equal(state.calls[1].request.method, 'POST');
  assert.equal(state.calls[1].request.body, '{}');
  assert.equal(state.closed, 2);
});

test('homework transport checks HTTPS, origin, headers and the sole POST endpoint before opening a session', async () => {
  const { HomeworkTransport, state } = harness();
  const http = new HomeworkTransport(origin, () => true);
  const plain = origin.replace('https:', 'http:');
  await assert.rejects(new HomeworkTransport(plain, () => true).request(plain + '/', new Map()), { reason: 'access' });
  for (const url of [plain + '/', 'https://grader.hitsz.edu.cn/home', origin + '.invalid/', origin + '@invalid/',
    origin + ':443/', origin + '/x\\y', origin + '/x\nz', origin + '/x y']) {
    await assert.rejects(http.request(url, new Map()), { reason: 'access' });
  }
  for (const url of [courses, login + '?next=1', login + '/', login + '#fragment']) {
    await assert.rejects(http.request(url, new Map(), ''), { reason: 'access' });
  }
  for (const header of [['HoSt', 'invalid'], ['A B', 'x'], ['Cookie', 'x\r\nX: x']]) {
    await assert.rejects(http.request(courses, new Map([header])), { reason: 'format' });
  }
  assert.equal(state.calls.length, 0);
});

test('homework transport cancels before and during a query, closes failures and respects the shared deadline', async () => {
  const { HomeworkTransport, state } = harness();
  const http = new HomeworkTransport(origin, () => state.active);
  const query = () => http.request(courses, new Map());
  state.active = false;
  await assert.rejects(query(), { reason: 'cancel' });
  assert.equal(state.calls.length, 0);
  state.active = true;
  state.respond = () => { state.active = false; return { statusCode: 200 }; };
  await assert.rejects(query(), { reason: 'cancel' });
  state.active = true;
  state.respond = () => ({ statusCode: 200, toString: () => 'a'.repeat(8 * 1024 * 1024 + 1) });
  await assert.rejects(query(), { reason: 'format' });
  state.now += 88000;
  state.respond = () => { throw new Error('fixture transport failure'); };
  await assert.rejects(query(), { reason: 'network' });
  assert.deepEqual(state.calls.at(-1).transfer.timeout, { transferMs: 2000, connectMs: 2000 });
  state.now += 2000;
  await assert.rejects(query(), { reason: 'network' });
  assert.equal(state.calls.length, 3);
  assert.equal(state.closed, 3);
});

test('homework vault splits by UTF-8 bytes, supports split Unicode and marks every part unlocked and never synced', async () => {
  const { HomeworkVault, HomeworkAuth, state } = harness();
  const auth = new HomeworkAuth('genius', origin, 'PLACEHOLDER', '学生甲', 123456789);
  const prefix = Buffer.byteLength(JSON.stringify(auth).split('PLACEHOLDER')[0]);
  auth.cookie = 'x'.repeat(899 - prefix) + '学🎓' + 'z'.repeat(1500);
  const parts = await HomeworkVault.save('group1', auth);
  assert.equal(parts, 3);
  assert.equal(state.entries.size, parts);
  const entries = Array.from(state.entries.values());
  assert.equal(entries[0].get('SECRET').at(-1), Buffer.from('学')[0]);
  for (const [i, entry] of entries.entries()) {
    assert.equal(alias(entry), 'hita.homework.v1.group1.' + i);
    assert.equal(entry.get('ACCESS'), 6);
    assert.equal(entry.get('SYNC'), 7);
    assert.ok(entry.get('SECRET').byteLength <= 900);
  }
  assert.deepEqual(await HomeworkVault.read('group1', parts), { ...auth });
  assert.ok(state.queries.every(q => q.get('RETURN') === 8));
  await HomeworkVault.remove('group1', parts);
  assert.equal(state.entries.size, 0);
  await HomeworkVault.remove('group1', parts);
  await assert.rejects(HomeworkVault.read('group1', parts), { reason: 'auth' });
});

test('failed vault writes roll back only newly saved parts and never displace a previous binding', async () => {
  const { HomeworkVault, HomeworkAuth, state } = harness();
  const old = new HomeworkAuth('grader', 'https://grader.hitsz.edu.cn', 'sessionid=test', 'one');
  await HomeworkVault.save('previous', old);
  state.failKey = 'hita.homework.v1.next.2';
  const next = new HomeworkAuth('grader', origin, 'b'.repeat(3000), 'two');
  await assert.rejects(HomeworkVault.save('next', next), { reason: 'storage' });
  assert.deepEqual(state.removed.sort(), ['hita.homework.v1.next.0', 'hita.homework.v1.next.1']);
  assert.deepEqual(await HomeworkVault.read('previous', 1), { ...old });
  assert.equal(state.entries.size, 1);
  next.cookie = 'a'.repeat(24 * 900);
  await assert.rejects(HomeworkVault.save('oversized', next), { reason: 'storage' });
  assert.equal(state.entries.size, 1);
});

test('vault distinguishes unavailable storage from absent or invalid credentials', async () => {
  const { HomeworkVault, HomeworkAuth, state } = harness();
  const auth = new HomeworkAuth('grader', origin, 'sessionid=synthetic', 'account');
  const count = await HomeworkVault.save('test', auth);
  for (const parts of [0, 0.5, 25, NaN]) {
    await assert.rejects(HomeworkVault.read('test', parts), { reason: 'auth' });
  }
  assert.equal(state.queries.length, 0);
  state.locked = true;
  await assert.rejects(HomeworkVault.read('test', count), { reason: 'storage' });
  state.locked = false;
  const part = state.entries.values().next().value;
  for (const content of [Buffer.alloc(0), Buffer.alloc(901), Buffer.from('{}'), Buffer.from('broken'), Buffer.from('null'),
    Buffer.from(JSON.stringify({ ...auth, cookie: true })), Buffer.from(JSON.stringify({ ...auth, accountId: 1 }))]) {
    part.set('SECRET', content);
    await assert.rejects(HomeworkVault.read('test', count), { reason: 'auth' });
  }
});

test('board retains only failed courses on partial refresh, prefers new rows and accepts an empty successful list', () => {
  const { HomeworkBoard, HomeworkSnapshot, HomeworkItem } = harness();
  const row = (id, course) => new HomeworkItem(id, '任务' + id, course, 1, course);
  const previous = new HomeworkBoard('genius', 'current', 1, [row('a', '1'), row('b', '2'), row('c', '2')]);
  const fresh = new HomeworkSnapshot('fixture-account', [row('c', '3'), row('d', '3')], ['2']);
  const partial = HomeworkBoard.merge('genius', 'current', fresh, previous);
  assert.equal(partial.warning, 'partial');
  assert.deepEqual(partial.items.map(r => [r.id, r.courseId]), [['c', '3'], ['d', '3'], ['b', '2']]);
  assert.equal(previous.items.length, 3);
  assert.equal(fresh.items.length, 2);
  const empty = HomeworkBoard.merge('genius', 'current', new HomeworkSnapshot('fixture-account', []), partial);
  assert.deepEqual(empty.items, []);
  assert.equal(empty.warning, '');
});

test('board excludes stale bindings, other platforms, invalid records and duplicate IDs', () => {
  const { HomeworkBoard, HomeworkSnapshot, HomeworkItem } = harness();
  const row = new HomeworkItem('1', '题目', '课程', 12345, '42');
  const old = new HomeworkBoard('grader', 'first', 1234, [row]);
  old.parts = 1;
  const failed = new HomeworkSnapshot('another-account', [], ['42']);
  for (const [platform, binding] of [['grader', 'second'], ['rain', 'first']]) {
    assert.deepEqual(HomeworkBoard.merge(platform, binding, failed, old).items, []);
  }
  for (const items of [[row, row], [{ ...row, dueAt: -1 }], [{ ...row, title: ' ' }], [null]]) {
    assert.throws(() => HomeworkBoard.merge('grader', 'first', new HomeworkSnapshot('account', items)), { reason: 'format' });
  }
  for (const corrupt of ['{', 'null', JSON.stringify({ ...old, platform: 'other' }), JSON.stringify({ ...old, items: [{}] }),
    JSON.stringify({ ...old, taskScope: 2 }), JSON.stringify({ ...old, taskScope: '' }),
    JSON.stringify({ ...old, binding: 2 }), JSON.stringify({ ...old, parts: 0 }), JSON.stringify({ ...old, parts: 25 })]) {
    assert.equal(HomeworkBoard.decode(corrupt), undefined);
  }
});

test('board projects stable per-account tasks without leaking account credentials or editing cached records', () => {
  const { HomeworkBoard, HomeworkSnapshot, HomeworkItem, platformName } = harness();
  const row = new HomeworkItem('same', '报告', '课程', 123456, 'course', origin + '/courses/');
  const snapshot = new HomeworkSnapshot('private-account', [row]);
  const boards = [['genius', 'a'], ['rain', 'b'], ['grader', 'c'], ['grader', 'd']].map(([source, binding]) => {
    const board = HomeworkBoard.merge(source, binding, snapshot);
    board.parts = 2;
    const raw = JSON.stringify(board);
    assert.doesNotMatch(raw, /private-account|accountId|cookie/);
    return HomeworkBoard.decode(raw);
  });
  const tasks = HomeworkBoard.tasks(boards);
  assert.deepEqual(tasks.map(t => platformName(t.platform)), ['GeniusTA', '雨课堂', 'Grader', 'Grader']);
  assert.equal(new Set(tasks.map(t => t.id)).size, 4);
  assert.deepEqual(tasks.map(t => t.id), HomeworkBoard.tasks(boards).map(t => t.id));
  for (const task of tasks) {
    assert.equal(task.kind, 'HOMEWORK');
    assert.equal(task.courseName, row.course);
    assert.equal(task.dueAt, row.dueAt);
    assert.equal(task.platformLink, row.link);
    assert.equal(task.showInToday, true);
    assert.equal(task.completedAt, 0);
  }
  tasks[0].title = '改名';
  assert.equal(boards[0].items[0].title, '报告');
});

test('reconnecting checks the old vault identity before keeping any failed courses, and replaces the old binding', async () => {
  const { state, HomeworkService, HomeworkVault, HomeworkSnapshot, HomeworkItem } = harness();
  const connect = user => HomeworkService.connectGenius(user, 'synthetic', () => true);
  const row = new HomeworkItem('old', '报告', '实验', 123, 'class');
  state.remote = auth => new HomeworkSnapshot(auth.accountId, [row]);
  await connect('account-one');
  const [first] = await HomeworkService.boards();
  assert.doesNotMatch(state.boards.get('genius'), /account-one|fixture-credential|synthetic/);
  state.remote = auth => new HomeworkSnapshot(auth.accountId, [], ['class']);
  await connect('account-one');
  const [second] = await HomeworkService.boards();
  assert.notEqual(second.binding, first.binding);
  assert.deepEqual(second.items.map(i => i.id), ['old']);
  assert.equal(second.warning, 'partial');
  await assert.rejects(HomeworkVault.read(first.binding, first.parts), { reason: 'auth' });
  await connect('account-two');
  const [third] = await HomeworkService.boards();
  assert.deepEqual(third.items, []);
  assert.equal((await HomeworkVault.read(third.binding, third.parts)).accountId, 'account-two');
  assert.equal(state.entries.size, third.parts);
});

test('reconnecting after a reminder fired retains its identity only for the verified account', async () => {
  const { state, HomeworkService, HomeworkBoard, HomeworkSnapshot, HomeworkItem } = harness();
  const connect = account => HomeworkService.connectGenius(account, 'fixture', () => true);
  const current = async () => HomeworkBoard.tasks(await HomeworkService.boards())[0];
  const due = state.now + 120 * 60000;
  const row = new HomeworkItem('report', '实验报告', '模拟实验课', due, 'lab');
  state.remote = auth => new HomeworkSnapshot(auth.accountId, [row]);
  await connect('first');
  await HomeworkService.setReminder('genius', (await current()).id, due, 60);
  // Legacy boards used the credential binding as the task scope.
  const legacy = JSON.parse(state.boards.get('genius'));
  delete legacy.taskScope;
  state.boards.set('genius', JSON.stringify(legacy));
  const fired = await current();
  assert.equal(fired.id, 'remote-genius-' + legacy.binding + '-report');
  state.now = fired.remindAt + 10 * 60000;
  for (const action of [() => connect('first'), () => HomeworkService.refresh('genius'), () => connect('first')]) {
    await action();
    assert.notEqual((await HomeworkService.boards())[0].binding, legacy.binding);
    const renewed = await current();
    assert.equal(renewed.id, fired.id);
    assert.equal(renewed.remindAt, fired.remindAt);
  }
  await connect('second');
  assert.notEqual((await current()).id, fired.id);
  assert.equal((await current()).remindAt, 0);
  await assert.rejects(HomeworkService.setReminder('genius', fired.id, due, 15), { reason: 'changed' });
  const second = await current();
  await HomeworkService.setReminder('genius', second.id, due, 15);
  state.entries.clear(); // No stored credentials to verify this reconnect against.
  await connect('second');
  assert.notEqual((await current()).id, second.id);
  assert.equal((await current()).remindAt, 0);
});

test('homework reminders follow deadline changes only for the same assignment, course and account', async () => {
  const { state, HomeworkService, HomeworkBoard, HomeworkSnapshot, HomeworkItem } = harness();
  const minute = 60000;
  let due = state.now + 120 * minute;
  let course = 'c1';
  const connect = account => HomeworkService.connectGenius(account, 'fixture', () => true);
  const current = async () => HomeworkBoard.tasks(await HomeworkService.boards())[0];
  state.remote = auth => new HomeworkSnapshot(auth.accountId,
    [Object.assign(new HomeworkItem('a1', '单元测验', '模拟课', due, course), { reminderMinutes: 15 })]);
  await connect('first');
  const initial = await current();
  assert.equal(initial.remindAt, 0, 'server data cannot opt in');
  const set = (task, minutes) => HomeworkService.setReminder('genius', task.id, task.dueAt, minutes);
  await assert.rejects(set(initial, 180), { reason: 'time' });
  await assert.rejects(set(initial, 14), { reason: 'time' });
  await set(initial, 60);
  assert.equal((await current()).remindAt, due - 60 * minute);
  due += 5 * minute;
  await HomeworkService.refresh('genius');
  assert.equal((await current()).remindAt, due - 60 * minute);
  await assert.rejects(set(initial, 15), { reason: 'changed' });
  await connect('first');
  const renewed = await current();
  assert.equal(renewed.remindAt, due - 60 * minute);
  await set(renewed, 0);
  assert.equal((await current()).remindAt, due);
  await set(renewed, undefined);
  assert.equal((await current()).remindAt, 0);
  await set(renewed, 15);
  course = 'c2';
  await HomeworkService.refresh('genius');
  assert.equal((await current()).remindAt, 0);
  await set(await current(), 60);
  await connect('second');
  assert.equal((await current()).remindAt, 0);
  await assert.rejects(set(renewed, 15), { reason: 'changed' });
  await set(await current(), 15);
  state.remote = auth => new HomeworkSnapshot(auth.accountId, []);
  await HomeworkService.refresh('genius');
  assert.equal(await current(), undefined);
  await HomeworkService.disconnect('genius');
  assert.deepEqual(await HomeworkService.boards(), []);
});

test('local hiding suspends reminders, survives a verified reconnect, and resets on a new deadline or identity', async () => {
  const { state, HomeworkService, HomeworkBoard, HomeworkSnapshot, HomeworkItem } = harness();
  const minute = 60000;
  let due = state.now + 90 * minute, course = 'c1';
  const connect = account => HomeworkService.connectGenius(account, 'fixture', () => true);
  const current = async (hidden = false) => HomeworkBoard.tasks(await HomeworkService.boards(), state.now, hidden)[0];
  state.remote = auth => new HomeworkSnapshot(auth.accountId,
    [Object.assign(new HomeworkItem('a1', '单元作业', '模拟课', due, course), { hidden: true, checkedAt: 999 })]);
  await connect('first');
  const first = await current();
  assert.equal(first.platformCheckedAt, state.now, 'the server cannot set user choices or the local check time');
  await HomeworkService.setReminder('genius', first.id, due, 60);
  const reads = state.reads;
  await HomeworkService.setHidden(first, true);
  assert.equal(state.reads, reads);
  assert.equal(await current(), undefined);
  assert.equal((await current(true)).remindAt, 0);
  assert.equal((await current(true)).completedAt, 0);
  await assert.rejects(HomeworkService.setReminder('genius', first.id, due, 0), { reason: 'changed' });
  await HomeworkService.refresh('genius');
  await connect('first');
  assert.equal(await current(), undefined);
  await HomeworkService.setHidden(await current(true), false);
  assert.equal((await current()).remindAt, due - 60 * minute);
  await HomeworkService.setHidden(first, true);
  due += minute;
  await HomeworkService.refresh('genius');
  assert.equal(await current(true), undefined);
  assert.equal((await current()).remindAt, due - 60 * minute);
  await assert.rejects(HomeworkService.setHidden(first, true), { reason: 'changed' });
  const moved = await current();
  await HomeworkService.setHidden(moved, true);
  state.now = due - 5 * minute;
  await HomeworkService.setHidden(moved, false);
  assert.equal((await current()).remindAt, 0, 'no late notification on restore');
  await HomeworkService.setHidden(moved, true);
  course = 'c2';
  await HomeworkService.refresh('genius');
  assert.equal((await current()).platformCourseId, course);
  await assert.rejects(HomeworkService.setHidden(moved, true), { reason: 'changed' });
  const previous = await current();
  await HomeworkService.setHidden(previous, true);
  await connect('first');
  assert.equal(await current(), undefined, 'hidden without a reminder also survives a reconnect');
  await connect('second');
  assert.notEqual((await current()).id, previous.id);
  assert.equal(await current(true), undefined);
  await assert.rejects(HomeworkService.setHidden(previous, true), { reason: 'changed' });
  await HomeworkService.setHidden(await current(), true);
  state.remote = auth => new HomeworkSnapshot(auth.accountId, []);
  await HomeworkService.refresh('genius');
  assert.equal(await current(true), undefined, 'submitted assignments disappear from both lists');
});

test('手动关联按平台账号和课号隔离，保留到下次发布，换号或断开清除', async () => {
  const { state, HomeworkService: service, HomeworkBoard, HomeworkSnapshot, HomeworkItem, HomeworkAuth } = harness();
  const target = { courseId: 'ID', timetableId: 't', timetableCode: 'term', subjectId: 's',
    subjectName: '数学', subjectCode: 'M' };
  state.context = { timetables: [{ id: 't', code: 'term' }], subjects: [{ id: 's', name: '数学', code: 'M', timetableId: 't' }] };
  const row = (id, course = 'ID') => new HomeworkItem(id, id, '数学-005', state.now + 3600000, course);
  let items = [row('A'), row('B'), row('C', 'other')];
  state.remote = auth => new HomeworkSnapshot(auth.accountId || 'grader', items);
  const connect = id => service.connectGenius(id, 'fixture', () => true);
  const tasks = async (platform = 'genius', hidden = false) =>
    HomeworkBoard.tasks(await service.boards(), state.now, hidden).filter(task => task.platform === platform);
  await connect('first');
  await service.connectWeb(new HomeworkAuth('grader', 'https://grader.hitsz.edu.cn', 'sessionid=x', ''), () => true);
  const [original] = await tasks();
  await service.setReminder('genius', original.id, original.dueAt, 15);
  const reads = state.reads;
  for (const diff of [{ subjectName: '其他课程' }, { subjectId: 'deleted' }, { timetableCode: 'newTerm' }, { courseId: 'other' }]) {
    await assert.rejects(service.setCourse(original, { ...target, ...diff }), { reason: 'course' });
  }
  state.failCommit = true;
  await assert.rejects(service.setCourse(original, target), /failed commit/);
  state.failCommit = false;
  await service.setCourse(original, target);
  assert.equal(state.reads, reads);
  assert.deepEqual((await tasks()).map(t => t.platformCourseLink), [target, target, undefined]);
  assert.ok((await tasks('grader')).every(t => !t.platformCourseLink));
  assert.equal((await tasks())[0].remindAt, original.dueAt - 900000);
  await assert.rejects(service.setCourse(original), { reason: 'changed' });
  await service.setHidden((await tasks())[0], true);
  assert.deepEqual((await tasks('genius', true))[0].platformCourseLink, target);
  items = [];
  await service.refresh('genius');
  items = [row('new')];
  await connect('first');
  const [next] = await tasks();
  assert.deepEqual(next.platformCourseLink, target);
  await service.setCourse(next);
  assert.equal((await tasks())[0].platformCourseLink, undefined);
  await service.setCourse((await tasks())[0], target);
  await connect('second');
  assert.equal((await tasks())[0].platformCourseLink, undefined);
  await assert.rejects(service.setCourse(next), { reason: 'changed' });
  await service.setCourse((await tasks())[0], target);
  await service.disconnect('genius');
  await connect('second');
  assert.equal((await tasks())[0].platformCourseLink, undefined);
});

test('试卷过期和平台登录失效时不写入新关联', async () => {
  const { state, HomeworkService, HomeworkBoard, HomeworkSnapshot, HomeworkItem, HomeworkAuth } = harness();
  const target = { courseId: 'ID', timetableId: 't', timetableCode: 'term', subjectId: 's',
    subjectName: '数学', subjectCode: 'M' };
  state.context = { timetables: [{ id: 't', code: 'term' }], subjects: [{ id: 's', name: '数学', code: 'M', timetableId: 't' }] };
  const item = Object.assign(new HomeworkItem('A', '测验', '数学-1', state.now + 60000, 'ID'), { assessment: '测验' });
  state.remote = () => new HomeworkSnapshot('first', [item]);
  await HomeworkService.connectWeb(new HomeworkAuth('rain', 'https://www.yuketang.cn', 'sessionid=x', ''), () => true);
  const [task] = HomeworkBoard.tasks(await HomeworkService.boards(), state.now);
  const initial = state.boards.get('rain');
  state.boards.set('rain', JSON.stringify({ ...JSON.parse(initial), warning: 'auth' }));
  await assert.rejects(HomeworkService.setCourse(task, target), { reason: 'auth' });
  state.boards.set('rain', initial);
  state.now = task.dueAt;
  await assert.rejects(HomeworkService.setCourse(task, target), { reason: 'changed' });
  assert.equal(state.boards.get('rain'), initial);
});

test('batch hide and restore across platforms changes local visibility in one write and only restores future reminders', async () => {
  const { state, HomeworkService, HomeworkBoard, HomeworkSnapshot, HomeworkItem, HomeworkAuth } = harness();
  const deadline = state.now + 90 * 60000;
  state.remote = auth => new HomeworkSnapshot(auth.platform, [new HomeworkItem('id', '习题', '数学', deadline, 'course'),
    new HomeworkItem('keep', '讨论', '物理', 0, 'second')]);
  await HomeworkService.connectGenius('genius', 'fixture', () => true);
  await HomeworkService.connectWeb(new HomeworkAuth('grader', 'https://grader.hitsz.edu.cn', 'sessionid=x', ''), () => true);
  const tasks = async (hidden = false) => HomeworkBoard.tasks(await HomeworkService.boards(), state.now, hidden);
  const selected = (await tasks()).filter(task => task.title === '习题');
  assert.equal(selected.length, 2);
  for (const task of selected) await HomeworkService.setReminder(task.platform, task.id, deadline,
    task.platform === 'genius' ? 60 : 15);
  const reads = state.reads;
  await HomeworkService.setHiddenBatch([...selected, selected[0]], true);
  assert.equal(state.batches, 1);
  assert.deepEqual((await tasks()).map(t => t.title), ['讨论', '讨论']);
  assert.deepEqual((await tasks(true)).map(t => t.remindAt), [0, 0]);
  await HomeworkService.setHiddenBatch(selected, true);
  assert.equal(state.batches, 1, 'no extra writes when already hidden');
  state.now += 45 * 60000;
  await HomeworkService.setHiddenBatch(await tasks(true), false);
  assert.equal(state.batches, 2);
  assert.deepEqual((await tasks()).filter(t => t.title === '习题').map(t => t.remindAt), [0, deadline - 15 * 60000]);
  assert.equal(state.reads, reads);
  assert.equal(state.calls.length, 0);
});

test('a stale, expired, busy or failed selection does not partly hide other courses or platforms', async () => {
  const { state, HomeworkService, HomeworkBoard, HomeworkSnapshot, HomeworkItem, HomeworkAuth } = harness();
  const deadline = state.now + 60000;
  const snapshot = platform => new HomeworkSnapshot(platform,
    [Object.assign(new HomeworkItem('id', '测验', '数学', deadline, 'course'), { assessment: '考试' })]);
  state.remote = auth => snapshot(auth.platform);
  await HomeworkService.connectGenius('genius', 'fixture', () => true);
  await HomeworkService.connectWeb(new HomeworkAuth('rain', 'https://www.yuketang.cn', 'sessionid=x', ''), () => true);
  const selected = HomeworkBoard.tasks(await HomeworkService.boards(), state.now);
  const hide = tasks => HomeworkService.setHiddenBatch(tasks, true);
  for (const diff of [{ dueAt: 0 }, { platformCourseId: 'new' }, { title: '重发' }, { platformKind: '作业' },
    { id: 'remote-rain-other-account' }]) {
    await assert.rejects(hide([selected[0], { ...selected[1], ...diff }]), { reason: 'changed' });
  }
  let finish;
  state.remote = () => new Promise(resolve => { finish = resolve; });
  const updating = HomeworkService.refresh('rain');
  await assert.rejects(hide(selected), { reason: 'busy' });
  await new Promise(resolve => setImmediate(resolve));
  finish(snapshot('rain'));
  await updating;
  state.failCommit = true;
  await assert.rejects(hide(selected), /failed commit/);
  state.failCommit = false;
  state.now = deadline;
  await assert.rejects(hide(selected), { reason: 'changed' });
  assert.equal(state.batches, 0);
  assert.ok((await HomeworkService.boards()).every(board => board.items.every(item => !item.hidden)));
  await hide([selected[0]]);
  assert.equal(state.batches, 1);
});

test('partial updates keep each course’s own check time; cached Rain papers expire offline without touching homework', () => {
  const { state, HomeworkBoard, HomeworkSnapshot, HomeworkItem } = harness();
  const due = new Date(2026, 11, 31, 23, 59).getTime();
  state.now = due - 60000;
  const item = (id, kind, end = due) => Object.assign(new HomeworkItem(id, id, '离散数学', end, id), { assessment: kind });
  const merge = (items, failed, old) => HomeworkBoard.merge('rain', 'local', new HomeworkSnapshot('account', items, failed), old);
  const original = merge([item('exam', '考试'), item('quiz', '测验'), item('work', undefined)], []);
  const originalAt = state.now;
  state.now += 1000;
  const current = merge([Object.assign(item('quiz', '测验'), { checkPending: true }), item('work', undefined),
    item('no-end', '考试', 0)], ['exam'], original);
  const tasks = HomeworkBoard.tasks([current]);
  assert.equal(tasks.length, 4);
  for (const key of ['exam', 'quiz']) {
    const task = tasks.find(t => t.title === key);
    assert.equal(task.platformCheckPending, true);
    assert.equal(task.platformCheckedAt, originalAt);
  }
  assert.equal(tasks.find(t => t.title === 'work').platformCheckPending, false);
  assert.equal(tasks.find(t => t.title === 'work').platformCheckedAt, state.now);
  assert.equal(original.items[0].checkPending, undefined);
  current.items.find(t => t.id === 'quiz').hidden = true;
  assert.equal(HomeworkBoard.tasks([current], due - 1, true).length, 1);
  assert.equal(HomeworkBoard.tasks([current], due, true).length, 0);
  for (const now of [due, due + 120000]) {
    assert.deepEqual(HomeworkBoard.tasks([current], now).map(t => t.title), ['work', 'no-end']);
  }
  current.warning = 'network';
  assert.equal(HomeworkBoard.tasks([current], due)[0].platformCheckPending, true);
});

test('a failed board commit or cancelled bind rolls back the new secret without losing the previous board', async () => {
  const { state, HomeworkService, HomeworkAuth, HomeworkSnapshot } = harness();
  const connect = () => HomeworkService.connectWeb(
    new HomeworkAuth('grader', 'https://grader.hitsz.edu.cn', 'b'.repeat(2500), ''), () => state.active);
  state.remote = () => new HomeworkSnapshot('account', []);
  await connect();
  const first = state.boards.get('grader');
  const previous = Array.from(state.entries.keys());
  assert.ok(previous.length > 1);
  state.failCommit = true;
  await assert.rejects(connect(), /failed commit/);
  assert.equal(state.boards.get('grader'), first);
  assert.deepEqual(Array.from(state.entries.keys()), previous);
  state.failCommit = false;
  state.cancelAfterSave = true;
  await assert.rejects(connect(), { reason: 'cancel' });
  assert.equal(state.boards.get('grader'), first);
  assert.deepEqual(Array.from(state.entries.keys()), previous);
  await HomeworkService.disconnect('grader');
  assert.equal(state.boards.size, 0);
  assert.equal(state.entries.size, 0);
});

test('automatic sync is throttled, avoids expired credentials and never replaces a cache with another identity', async () => {
  const { state, HomeworkService, HomeworkSnapshot, HomeworkItem } = harness();
  state.remote = () => new HomeworkSnapshot('account', [new HomeworkItem('old', '报告', '实验', 123, '42')]);
  await HomeworkService.connectGenius('account', 'synthetic', () => true);
  await HomeworkService.refresh('genius', true);
  assert.equal(state.reads, 1);
  state.now += 11 * 60 * 1000;
  state.remote = () => new HomeworkSnapshot('other', []);
  await assert.rejects(HomeworkService.refresh('genius', true), { reason: 'auth' });
  const [failed] = await HomeworkService.boards();
  assert.equal(failed.warning, 'auth');
  assert.deepEqual(failed.items.map(item => item.id), ['old']);
  state.now += 11 * 60 * 1000;
  await HomeworkService.refresh('genius', true);
  assert.equal(state.reads, 2);
  state.remote = () => new HomeworkSnapshot('account', []);
  await HomeworkService.refresh('genius');
  const [fresh] = await HomeworkService.boards();
  assert.deepEqual(fresh.items, []);
  assert.equal(fresh.warning, '');
  assert.equal(fresh.binding, failed.binding);
  assert.equal(fresh.parts, failed.parts);
});

test('same-platform operations are serialized while another platform can still connect and disconnect', async () => {
  const { state, HomeworkService, HomeworkAuth, HomeworkSnapshot } = harness();
  let finish;
  const pending = new Promise(resolve => { finish = resolve; });
  state.remote = auth => auth.platform === 'genius' ? pending : new HomeworkSnapshot('fixture-grader', []);
  const connecting = HomeworkService.connectGenius('fixture-genius', 'synthetic', () => true);
  await assert.rejects(HomeworkService.refresh('genius'), { reason: 'busy' });
  await assert.rejects(HomeworkService.disconnect('genius'), { reason: 'busy' });
  await HomeworkService.connectWeb(new HomeworkAuth('grader', 'https://grader.hitsz.edu.cn', 'sessionid=x', ''), () => true);
  finish(new HomeworkSnapshot('fixture-genius', []));
  await connecting;
  assert.equal(state.boards.size, 2);
  await HomeworkService.disconnect('grader');
  assert.deepEqual(Array.from(state.boards.keys()), ['genius']);
  assert.equal(state.entries.size, 1);
});

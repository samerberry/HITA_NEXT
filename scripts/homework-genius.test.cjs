const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const modules = new Map();
function load(name) {
  if (modules.has(name)) return modules.get(name);
  const file = path.resolve(__dirname, '../entry/src/main/ets/feature/learning/platform', name + '.ets');
  const code = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const exports = {};
  new Function('require', 'exports', code)(load, exports);
  modules.set(name, exports);
  return exports;
}
const { GeniusTa } = load('./GeniusTa');
const { HomeworkAuth, HomeworkFailure } = load('./HomeworkTypes');
const origin = 'https://geniusta.hitsz.edu.cn:10086';
const api = origin + '/api/v1/';
const user = { public_id: 'student-1', role: 'student' };
const cookie = 'gta_prod_session_demo=signed_fixture=';
const setCookie = cookie + '; HttpOnly; Secure; Path=/';
const session = { id: 'demo', expires_at: '2099-07-01T12:00:00Z' };
const auth = () => new HomeworkAuth('genius', origin, cookie, user.public_id, Date.parse(session.expires_at));
const course = (id, group) => ({ public_id: id, current_user_section_id: group, name: '课程' + id, current_user_role: 'student' });
const task = (id, overrides = {}) => ({
  public_id: id, title: '作业' + id, due_date: '2026-04-09T00:00:00Z', is_released: true,
  submission_state: { status: 'not_submitted' }, ...overrides
});
const reply = (data, cookies = []) => ({ status: 200, cookies, body: JSON.stringify({ data }) });
const failure = reason => error => error instanceof HomeworkFailure && error.reason === reason;
function transport(...results) {
  const calls = [];
  return { calls, request: async (url, headers, body) => {
    calls.push({ url, headers: new Map(headers), body });
    assert.ok(results.length, 'unexpected network request');
    const current = results.shift();
    if (current instanceof Error) throw current;
    return current;
  } };
}

test('GeniusTA login sends credentials only to its own endpoint and binds one expiring secure cookie', async () => {
  const h = transport(reply({ user, session }, [
    'other=abc; Path=/', setCookie + '; Domain=.geniusta.hitsz.edu.cn; Max-Age=120'
  ]));
  const before = Date.now();
  const connection = await GeniusTa.login(' demo ', ' key"两 ', h);
  assert.equal(GeniusTa.ORIGIN, origin);
  assert.equal(h.calls.length, 1);
  const { url, headers, body } = h.calls[0];
  assert.equal(url, api + 'auth/login');
  assert.equal(headers.get('Origin'), origin);
  assert.equal(headers.get('Referer'), origin + '/login');
  assert.equal(headers.has('Cookie'), false);
  assert.deepEqual(JSON.parse(body), { username: 'demo', password: ' key"两 ' });
  assert.ok(connection.expiresAt >= before + 120000 && connection.expiresAt <= Date.now() + 120000);
  assert.deepEqual(connection, new HomeworkAuth('genius', origin, cookie, user.public_id, connection.expiresAt));
});

test('GeniusTA rejects missing, ambiguous, expired or mis-scoped sessions, and refuses login redirects', async () => {
  const attempt = (...cookies) => GeniusTa.login('demo', 'fixture', transport(reply({ user, session }, cookies)));
  for (const bad of [setCookie.replace('Secure;', ''), setCookie.replace('HttpOnly;', ''), setCookie + 'other',
    setCookie + '; Domain=hitsz.edu.cn', setCookie.replace('demo', 'foreign'), setCookie.replace('signed', 'sig ned')]) {
    await assert.rejects(attempt(bad), failure('format'));
  }
  await assert.rejects(attempt(), failure('format'));
  await assert.rejects(attempt(setCookie, setCookie), failure('format'));
  await assert.rejects(attempt(setCookie + '; Max-Age=0'), failure('auth'));
  await assert.rejects(attempt(setCookie + '; Expires=Thu, 01 Jan 1970 00:00:00 GMT'), failure('auth'));
  const h = transport({ status: 302, location: 'https://unrelated.example' });
  await assert.rejects(GeniusTa.login('demo', 'fixture', h), failure('format'));
  assert.equal(h.calls.length, 1);
  await assert.rejects(GeniusTa.login('demo', 'fixture', transport({ status: 422 })), failure('auth'));
});

test('GeniusTA validates identity, role, origin and session before reading courses', async () => {
  for (const patch of [{ cookie: 'gta_prod_session_demo' }, { platform: 'other' }, { origin: origin + '.invalid' },
    { cookie: cookie + '; extra=1' }, { expiresAt: 0 }]) {
    const h = transport();
    await assert.rejects(GeniusTa.read(Object.assign(auth(), patch), h), failure('auth'));
    assert.equal(h.calls.length, 0);
  }
  for (const result of [reply({ ...user, public_id: 'other' }), reply({ ...user, role: 'teacher' }), { status: 401 }]) {
    const h = transport(result);
    await assert.rejects(GeniusTa.read(auth(), h), failure('auth'));
    assert.equal(h.calls.length, 1);
  }
});

test('GeniusTA reads enrolled student courses with numeric, string and ungrouped deadlines in the given time zone', async () => {
  const grouped = '2026-04-04T00:15:00+08:00';
  const overrides = { section_schedules: [{ section_id: '42', due_date: grouped }, { section_id: 'other', due_date: null }],
    ungrouped_schedule: { due_date: '2026-04-05T12:30:00.234Z' } };
  const h = transport(reply(user), reply([course('a', 42), course('b'), { current_user_role: 'teacher' }]),
    reply([task('a1', overrides), task('a2', { section_schedules: [{ section_id: 'not-42', due_date: null }] }),
      task('a3', { section_schedules: [{ section_id: 42, due_date: null }] })]),
    reply([task('b1', overrides), task('b2', { ungrouped_schedule: { due_date: null } })]));
  const snapshot = await GeniusTa.read(auth(), h);
  assert.deepEqual(h.calls.map(r => r.url), ['auth/me', 'courses', 'courses/a/assignments', 'courses/b/assignments'].map(p => api + p));
  for (const call of h.calls) {
    assert.equal(call.body, undefined);
    assert.equal(call.headers.get('X-GeniusTA-Session'), 'demo');
    assert.equal(call.headers.get('Cookie'), cookie);
  }
  assert.equal(snapshot.accountId, user.public_id);
  assert.deepEqual(snapshot.failedCourses, []);
  assert.deepEqual(snapshot.items.map(item => [item.id, item.title, item.course, item.courseId, item.dueAt]), [
    ['a1', '作业a1', '课程a', 'a', Date.parse('2026-04-03T16:15:00Z')],
    ['a2', '作业a2', '课程a', 'a', Date.parse('2026-04-09T00:00:00Z')],
    ['b1', '作业b1', '课程b', 'b', Date.parse('2026-04-05T12:30:00.234Z')]
  ]);
  assert.ok(snapshot.items.every(item => item.link === origin + '/'));
});

test('GeniusTA filters unpublished, submitted, undated and unrecognized work without dropping overdue work', async () => {
  const statuses = ['not_submitted', 'late_unsubmitted', 'makeup_unsubmitted', 'closed_unsubmitted',
    'submitted', 'late', 'makeup', 'update_required', 'unknown', null];
  const rows = statuses.map((status, i) => task('x' + i, { submission_state: { status }, due_date: '2001-01-01T00:00:00Z' }));
  rows.push(task('hidden', { is_released: false }), task('undated', { due_date: null }), task('missing', { submission_state: null }));
  const h = transport(reply(user), reply([course('a')]), reply(rows));
  assert.deepEqual((await GeniusTa.read(auth(), h)).items.map(item => item.id), ['x0', 'x1', 'x2', 'x3']);
});

test('GeniusTA malformed responses, unsafe paths and ambiguous schedules never look like an empty refresh', async () => {
  for (const invalid of [reply([course('../bad')]), reply([course('same'), course('same')]), reply('bad'),
    { status: 200, body: '{data:[]}' }, { status: 200, body: '{"data":[], "x":' + '['.repeat(70) + ']'.repeat(70) + '}' }]) {
    await assert.rejects(GeniusTa.read(auth(), transport(reply(user), invalid)), failure('format'));
  }
  for (const patch of [{ due_date: '2026-04-03T12:00:00' }, { due_date: '2026-02-30T10:00:00Z' },
    { section_schedules: {} }, { section_schedules: [{ section_id: 1.5 }] }, { section_schedules: [{ section_id: 42 }] },
    { section_schedules: [{ section_id: 42 }, { section_id: '42' }] }]) {
    const h = transport(reply(user), reply([course('a', 42)]), reply([task('a1', patch)]));
    await assert.rejects(GeniusTa.read(auth(), h), failure('format'));
  }
  const duplicate = transport(reply(user), reply([course('a'), course('b')]), reply([task('a1')]), reply([task('a1')]));
  await assert.rejects(GeniusTa.read(auth(), duplicate), failure('format'));
});

test('GeniusTA partial refresh identifies every unread course and stops after a rate limit or timeout', async () => {
  const courses = reply(['a', 'b', 'c', 'd', 'e'].map(id => course(id)));
  for (const interruption of [{ status: 429 }, new HomeworkFailure('network')]) {
    const h = transport(reply(user), courses, { status: 403 }, { status: 500 }, reply([task('c1')]), interruption);
    const result = await GeniusTa.read(auth(), h);
    assert.deepEqual(result.failedCourses, ['a', 'b', 'd', 'e']);
    assert.deepEqual(result.items.map(t => t.id), ['c1']);
    assert.equal(h.calls.length, 6);
  }
  const blocked = transport(reply(user), courses, { status: 429 });
  await assert.rejects(GeniusTa.read(auth(), blocked), failure('limit'));
  const denied = transport(reply(user), reply([course('only')]), { status: 403 });
  await assert.rejects(GeniusTa.read(auth(), denied), failure('access'));
  const expired = transport(reply(user), courses, reply([task('a1')]), { status: 401 });
  await assert.rejects(GeniusTa.read(auth(), expired), failure('auth'));
});

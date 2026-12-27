const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets/feature/learning/platform');
const modules = new Map();
function load(name) {
  if (modules.has(name)) return modules.get(name);
  const mod = {};
  modules.set(name, mod);
  const source = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  new Function('require', 'exports', outputText)(load, mod);
  return mod;
}
const { Grader } = load('./Grader');
const { HomeworkFailure } = load('./HomeworkTypes');
const direct = 'https://grader.hitsz.edu.cn';
const gateway = 'https://grader-hitsz-edu-cn-s.hitsz.edu.cn';
const me = '/api/auth/current_user/';
const courses = '/api/courses/?all=true';
const jobs = '/api/assignments/?course=3';
const submissions = '/api/submissions/';

function mock(origin = direct) {
  const calls = [];
  const due = '2026-11-08T00:00:00+08:00';
  const row = { id: 11, course: 3, title: '实验报告', due_time: due, published: true, submit_count: null };
  const fixtures = new Map([
    [me, { id: 100, username: 'fixture' }],
    [courses, [{ id: 3, title: '程序设计' }]],
    [jobs, [row]],
    [submissions, []]
  ]);
  const auth = Grader.connection(origin, 'SESSION=gateway; sessionid=fixture; csrftoken=c1');
  const request = async (url, headers, body) => {
    assert.equal(body, undefined, 'read-only requests must never post');
    assert.equal(new URL(url).origin, origin);
    assert.equal(headers.get('Cookie'), auth.cookie);
    assert.equal(headers.get('Accept'), 'application/json');
    const key = url.slice(origin.length);
    calls.push(key);
    assert.ok(fixtures.has(key), key);
    const data = fixtures.get(key);
    return data?.status ? data : { status: 200, body: JSON.stringify(data) };
  };
  return { calls, row, fixtures, auth, read: () => Grader.read(auth, { request }) };
}

test('Grader requires the exact entry and a root, home or courses landing page', () => {
  assert.equal(Grader.startUrl(direct), direct + '/api/login/sso');
  assert.equal(Grader.startUrl(gateway), gateway + '/home');
  assert.equal(Grader.startUrl('https://invalid.example'), '');
  for (const origin of [direct, gateway]) {
    for (const path of ['', '/', '/?a=b', '/home', ':443/home#app', '/courses/42', '/home/check']) {
      assert.equal(Grader.isCandidatePage(origin, origin + path), true, path);
    }
    for (const url of [origin.replace('https:', 'http:'), origin.replace('https://', 'https://user@'),
      origin + '@invalid.example/home', origin + '.invalid/home', origin + ':8443/home', origin + '/api/auth/callback',
      origin + '/home-login', origin + '/api/auth/current_user/', origin === direct ? gateway : direct]) {
      assert.equal(Grader.isCandidatePage(origin, url), false, url);
    }
  }
});

test('Grader scopes the cookie to its entry and rejects ambiguous credentials', () => {
  const header = 'SESSION=g1; csrftoken=c1; sessionid=s1; sdp_user_token=xyz==';
  assert.equal(Grader.connection(direct, header).cookie, 'sessionid=s1; csrftoken=c1');
  assert.equal(Grader.connection(gateway, header).cookie, header);
  for (const origin of [direct, gateway]) {
    for (const value of ['JSESSIONID=s1', 'sessionid=', 'sessionid=a; sessionid=b',
      'sessionid=ab cd', 'sessionid=ab\\cd', 'sessionid=a,b', 'sessionid=abc\r\nx=y']) {
      assert.equal(Grader.connection(origin, value), undefined);
    }
  }
  assert.equal(Grader.connection(gateway, 'sessionid=a; broken'), undefined);
  assert.equal(Grader.connection(gateway, 'sessionid=a; key=' + 'x'.repeat(4096)), undefined);
  assert.equal(Grader.connection(direct, 'sessionid=a; csrftoken=b; csrftoken=c'), undefined);
  assert.equal(Grader.connection(direct + '.invalid', header), undefined);
});

test('Grader aggregates published, dated assignments including overdue items, excluding submissions by ID', async () => {
  for (const origin of [direct, gateway]) {
    const h = mock(origin);
    h.fixtures.get(courses).push({ id: 7, title: '操作系统' });
    h.fixtures.set(jobs, [
      h.row, h.row, { ...h.row, id: 12, published: false }, { ...h.row, id: 13, due_time: null },
      { ...h.row, id: 14, due_time: 'invalid' }, { ...h.row, id: 15, due_time: '2026-02-29T00:00:00Z' },
      { ...h.row, id: 16, due_time: '2026-10-02T08:00:00' }, { ...h.row, id: 17, submit_count: null }
    ]);
    h.fixtures.set('/api/assignments/?course=7', [
      { ...h.row, id: 21, course: 7, due_time: '2020-01-02T07:00:00.123456Z', submit_count: 5 }
    ]);
    h.fixtures.set(submissions, [{ assignment: 17 }, { assignment: 17 }, { assignment: 99 }]);
    const result = await h.read();
    assert.equal(result.accountId, '100');
    assert.deepEqual(result.failedCourses, []);
    assert.deepEqual(result.items.map(item => [item.id, item.courseId, item.course, item.dueAt, item.link]), [
      ['11', '3', '程序设计', Date.UTC(2026, 10, 7, 16), origin + '/courses/3'],
      ['21', '7', '操作系统', Date.UTC(2020, 0, 2, 7, 0, 0, 123), origin + '/courses/7']
    ]);
    assert.deepEqual(h.calls, [me, courses, jobs, '/api/assignments/?course=7', submissions]);
  }
});

test('Grader never reads another account or forwards an invalid persisted session', async () => {
  for (const change of [{ origin: direct + '.invalid' }, { platform: 'other' }, { expiresAt: 1 }, { cookie: '' }]) {
    const h = mock();
    Object.assign(h.auth, change);
    await assert.rejects(h.read(), { reason: 'auth' });
    assert.deepEqual(h.calls, []);
  }
  const h = mock();
  h.auth.accountId = '101';
  await assert.rejects(h.read(), { reason: 'auth' });
  assert.deepEqual(h.calls, [me]);
});

test('Grader rejects malformed identities, memberships, duplicate conflicts and incomplete submission data', async () => {
  const { row } = mock();
  for (const [key, response] of [
    [me, { id: '42', username: 'test' }], [me, { id: 42, username: ' ' }],
    [courses, [{ id: '42&next=1', title: 'x' }]], [courses, [{ id: 3, title: 'x' }, { id: 3, title: 'x' }]],
    [jobs, [null]], [jobs, [{ ...row, course: 123 }]], [jobs, [{ ...row, published: 'false' }]],
    [jobs, [row, { ...row, title: 'conflict' }]], [submissions, [{ assignment: null }]],
    [submissions, [{ assignment: 1.2 }]], [submissions, { status: 200, body: '<html>error</html>' }]
  ]) {
    const h = mock();
    h.fixtures.set(key, response);
    await assert.rejects(h.read(), { reason: 'format' });
    assert.equal(h.calls.at(-1), key);
  }
});

test('Grader fails a snapshot on login redirects, rate limits or server errors without following redirects', async () => {
  for (const [status, reason] of [[302, 'auth'], [401, 'auth'], [403, 'auth'], [429, 'limit'], [500, 'network']]) {
    const h = mock(gateway);
    h.fixtures.set(jobs, { status, location: 'https://example.org/redirect', body: '' });
    await assert.rejects(h.read(), error => error instanceof HomeworkFailure && error.reason === reason);
    assert.deepEqual(h.calls, [me, courses, jobs]);
  }
});

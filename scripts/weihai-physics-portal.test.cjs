const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const modules = new Map();
const model = '../../../common/model/timetable/TimetableModels';
const models = {};
new Function('exports', ts.transpileModule(fs.readFileSync(path.resolve(__dirname,
  '../entry/src/main/ets/common/model/timetable/TimetableModels.ets'), 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText)(models);
modules.set(model, models);
for (const name of ['WeihaiPhysicsReader', 'WeihaiPhysicsParser', 'WeihaiPhysicsPortal']) {
  const file = path.resolve(__dirname, '../entry/src/main/ets/feature/eas/data', name + '.ets');
  const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const out = {};
  new Function('require', 'exports', js)(dependency => {
    assert.ok(modules.has(dependency), dependency);
    return modules.get(dependency);
  }, out);
  modules.set('./' + name, out);
}
const { WeihaiPhysicsPortal: Portal } = modules.get('./WeihaiPhysicsPortal');
const { WeihaiPhysicsReader: Reader } = modules.get('./WeihaiPhysicsReader');
const openlab = 'http://openlab.hitwh.edu.cn';
const booking = openlab + '/dxwl/booking/#/lesson';
const callback = openlab + '/lmsAuthApi/auth/cas/loginSuccess';
const login = 'https://ids.hit.edu.cn/authserver/login?service=' + encodeURIComponent(callback);
const success = JSON.stringify({ status: 'ok', rows: [
  { subjectName: '声速测量', classDate: '2026-08-31', startTime: '08:00' }
] });
const auth = JSON.stringify({ status: 'auth' });

test.beforeEach(t => t.mock.timers.enable({ apis: ['setTimeout', 'Date'] }));

function fixture(loginTried = false, name = '大学物理实验教学中心', showDirectory) {
  const loads = [], reads = [], visible = [], results = [];
  const web = {
    url: '', response: 'pending',
    getUrl() { return this.url; },
    loadUrl(...args) { loads.push(args); },
    runJavaScript(script) {
      const op = script === Reader.script('read') ? 'read' : script === Reader.script('final') ? 'final' :
        script === Reader.enterCenter('大学物理实验教学中心') ? 'physics' :
        script === Reader.enterLessons() ? 'lessons' : script === Reader.directory() ? 'directory' : 'unexpected';
      reads.push([this.url, op]);
      return Promise.resolve(this.response);
    }
  };
  const portal = new Portal(web, loginTried, show => visible.push(show),
    (result, error) => results.push({ result, error }), name, showDirectory);
  async function visit(url, response = 'pending') {
    web.url = url;
    web.response = response;
    portal.begin(url);
    portal.end(url);
    await Promise.resolve();
  }
  return { portal, web, loads, reads, visible, results, visit };
}

test('the portal allows only OpenLab and HTTPS CAS with exact hostnames and no embedded credentials', async () => {
  for (const url of [login, booking, callback, 'https://OPENLAB.HITWH.EDU.CN/dxwl/booking/']) {
    assert.equal(Portal.allowed(url), true, url);
  }
  assert.equal(Portal.isCas(login), true);
  assert.equal(Portal.isCas(callback), false);
  for (const url of [
    'http://ids.hit.edu.cn/authserver/login', 'https://ids.hit.edu.cn.example.org/', 'https://ids.hit.edu.cn:8443/',
    'https://user:pass@ids.hit.edu.cn/', 'https://ids.hit.edu.cn@example.org/', 'https://example.org/?next=' + login,
    openlab + '.example.org/', openlab + '@example.org/', openlab + ':8080/', 'http://user@openlab.hitwh.edu.cn/',
    'file://openlab.hitwh.edu.cn/dxwl/booking/#/lesson', 'javascript:void(0)'
  ]) {
    assert.equal(Portal.allowed(url), false, url);
    assert.equal(Portal.isCas(url), false, url);
    const h = fixture();
    await h.visit(url, success);
    assert.deepEqual(h.reads, []);
    assert.deepEqual(h.loads, []);
    assert.equal(h.visible.includes(true), false);
  }
});

test('auth opens visible CAS without a manual-login deadline, then only reads the booking page', async t => {
  const h = fixture();
  await h.visit(booking, auth);
  t.mock.timers.tick(0);
  assert.deepEqual(h.loads, [[login]]);
  await h.visit(login);
  assert.equal(h.visible.at(-1), true);
  t.mock.timers.tick(120000);
  assert.deepEqual(h.results, []);
  await h.visit(callback + '?ticket=private');
  t.mock.timers.tick(0);
  assert.equal(h.visible.at(-1), false);
  assert.deepEqual(h.loads, [[login], [booking]], 'no forwarded ticket, cookie or custom headers');
  await h.visit(booking, success);
  assert.deepEqual(h.reads, [[booking, 'read'], [booking, 'read']]);
  assert.equal(h.results[0].error, '');
  assert.equal(h.results[0].result.lessons[0].name, '声速测量');
  h.portal.failed(403);
  t.mock.timers.tick(30000);
  assert.equal(h.results.length, 1);
  assert.equal(h.loads.length, 2);
});

test('after CAS, use the physics center and its timetable tab once, even if the SPA never ends the page', async t => {
  const h = fixture();
  const directory = openlab + '/?x=example#/index';
  const home = openlab + '/dxwl/booking/#/home';
  await h.visit(booking, auth);
  t.mock.timers.tick(0);
  await h.visit(login);
  await h.visit(directory, 'pending');
  h.web.response = '"entered"';
  t.mock.timers.tick(250);
  await Promise.resolve();
  t.mock.timers.tick(750);
  assert.deepEqual(h.loads, [[login]]);
  assert.deepEqual(h.reads, [[booking, 'read'], [directory, 'physics'], [directory, 'physics']]);
  await h.visit(home, 'entered');
  t.mock.timers.tick(500);
  h.web.url = booking;
  h.web.response = success;
  t.mock.timers.tick(250);
  await Promise.resolve();
  assert.deepEqual(h.reads.slice(3), [[home, 'lessons'], [booking, 'read']]);
  assert.equal(h.results[0].result.lessons.length, 1);
  assert.equal(h.results[0].error, '');
});

test('no repeated click when an OpenLab menu does not navigate, nor after the sheet closes', async t => {
  const directory = openlab + '/index';
  const h = fixture(true);
  await h.visit(directory, 'entered');
  t.mock.timers.tick(9000);
  assert.deepEqual(h.reads, [[directory, 'physics']]);
  assert.match(h.results[0].error, /权限/);
  const closed = fixture(true);
  const delayed = Promise.withResolvers();
  await closed.visit(directory, delayed.promise);
  closed.portal.stop();
  delayed.resolve('pending');
  await Promise.resolve();
  t.mock.timers.tick(30000);
  assert.deepEqual(closed.results, []);
  assert.deepEqual(closed.reads, [[directory, 'physics']]);
});

test('the school directory waits for a real choice and binds the response to that center', async t => {
  const lists = [];
  const h = fixture(true, '', names => lists.push(names));
  const center = '电工电子实验教学中心';
  const names = [center, '大学物理实验教学中心'];
  const directory = openlab + '/index';
  await h.visit(directory, JSON.stringify(names));
  assert.deepEqual(lists, [names]);
  t.mock.timers.tick(90000);
  assert.deepEqual(h.results, []);
  assert.equal(h.portal.choose('其他实验'), false);
  assert.equal(h.portal.choose(center), true);
  assert.equal(h.portal.choose(names[1]), false);
  assert.deepEqual(lists.at(-1), []);
  await h.visit(openlab + '/dgdz/booking/#/home', 'entered');
  h.web.url = openlab + '/dgdz/booking/#/lesson';
  h.web.response = success;
  t.mock.timers.tick(250);
  await Promise.resolve();
  assert.equal(h.results[0].error, '');
  assert.equal(new Date(h.results[0].result.lessons[0].from).getHours(), 8);
  assert.equal(h.portal.choose(center), false);
  const other = fixture(true, '', () => {});
  await other.visit(directory, JSON.stringify(names));
  assert.ok(other.portal.choose(center));
  await other.visit(openlab + '/dgdz/booking/#/home', 'entered');
  await other.visit(booking, success);
  assert.match(other.results[0].error, /重新选择/);
  assert.equal(other.results[0].result.lessons.length, 0);
});

test('login retries are bounded for HTTP errors, a login page, or repeated OpenLab redirects', async t => {
  for (const status of [401, 403]) {
    const h = fixture();
    h.portal.failed(status);
    t.mock.timers.tick(0);
    assert.deepEqual(h.loads, [[login]]);
    await h.visit(openlab + '/dxwl/login');
    t.mock.timers.tick(0);
    assert.equal(h.loads.length, 1);
    assert.match(h.results[0].error, /重新登录/);
  }
  const manual = fixture(true);
  await manual.visit(booking, auth);
  assert.match(manual.results[0].error, /重新登录/);
  const loop = fixture();
  for (let i = 0; i < 6; i++) {
    await loop.visit(openlab + '/index');
    t.mock.timers.tick(0);
  }
  assert.deepEqual(loop.loads, Array(4).fill([booking]));
  assert.equal(loop.results.length, 1);
  assert.match(loop.results[0].error, /重新登录/);
});

test('empty schedules, platform errors and network failures do not disclose page content or start login', async t => {
  for (const [status, message] of [['ok', /暂无已选实验/], ['ok_page', /暂无已选实验/],
    ['server_501', /平台返回错误/], ['network', /校园网/]]) {
    const h = fixture();
    await h.visit(booking, JSON.stringify({ status, rows: [], message: 'private' }));
    t.mock.timers.tick(30000);
    assert.equal(h.results.length, 1);
    assert.match(h.results[0].error, message);
    assert.doesNotMatch(JSON.stringify(h.results), /private/);
    assert.deepEqual(h.results[0].result.lessons, []);
    assert.deepEqual(h.loads, []);
  }
  const h = fixture();
  h.portal.failed(503);
  assert.match(h.results[0].error, /校园网/);
  assert.deepEqual(h.loads, []);
  const crashed = fixture();
  await crashed.visit(booking, Promise.reject(Error('private')));
  assert.match(crashed.results[0].error, /刷新重试/);
  assert.doesNotMatch(crashed.results[0].error, /private/);
});

test('a late page end or asynchronous result from an earlier visit cannot complete a new visit', async t => {
  const h = fixture();
  const old = Promise.withResolvers();
  const current = Promise.withResolvers();
  await h.visit(booking, old.promise);
  await h.visit(booking, current.promise);
  h.portal.end(login);
  old.resolve(success);
  await Promise.resolve();
  assert.deepEqual(h.results, []);
  current.resolve(auth);
  await Promise.resolve();
  t.mock.timers.tick(0);
  assert.deepEqual(h.loads, [[login]], 'the latest visit still controls navigation');
  assert.deepEqual(h.results, []);
  assert.equal(h.visible.includes(true), false);
  h.portal.stop();
});

test('an expired OpenLab certificate redirects to CAS once even without a hash-change page callback', async t => {
  const expired = openlab + '/dxwl/booking/#/login?next=/lesson';
  for (const when of ['end', 'poll', 'reading']) {
    const h = fixture();
    const response = Promise.withResolvers();
    if (when === 'end') await h.visit(expired);
    else {
      await h.visit(booking, when === 'poll' ? 'pending' : response.promise);
      h.web.url = expired;
      response.resolve(success);
      await Promise.resolve();
      t.mock.timers.tick(300);
    }
    t.mock.timers.tick(0);
    assert.deepEqual(h.loads, [[login]], when);
    assert.deepEqual(h.results, []);
    h.portal.stop();
  }
});

test('navigating away from the lesson route invalidates its pending result before the next page callback', async () => {
  const h = fixture();
  const delayed = Promise.withResolvers();
  await h.visit(booking, delayed.promise);
  h.web.url = openlab + '/dxwl/booking/#/home';
  delayed.resolve(success);
  await Promise.resolve();
  assert.deepEqual(h.results, []);
  await h.visit(booking, success.replace('"ok"', '"ok_page"'));
  assert.equal(h.results.length, 1);
  assert.equal(h.results[0].result.status, 'ok_page');
  assert.equal(h.results[0].error, '');
});

test('stopping cancels pending navigation, polling and in-flight reads without notifying a closed page', async t => {
  for (const response of [auth, 'pending', null]) {
    const h = fixture();
    const delayed = Promise.withResolvers();
    await h.visit(booking, response ?? delayed.promise);
    h.portal.stop();
    delayed.resolve(success);
    await Promise.resolve();
    h.portal.failed(401);
    await h.visit(login);
    t.mock.timers.tick(30000);
    assert.deepEqual(h.reads, [[booking, 'read']]);
    assert.deepEqual(h.loads, []);
    assert.deepEqual(h.results, []);
    assert.equal(h.visible.includes(true), false);
  }
});

test('polls a pending document then makes a final read, rejecting malformed content safely', async t => {
  const h = fixture();
  await h.visit(booking);
  t.mock.timers.tick(299);
  assert.equal(h.reads.length, 1);
  t.mock.timers.tick(1);
  await Promise.resolve();
  h.web.response = '<html>private</html>';
  t.mock.timers.tick(8000);
  await Promise.resolve();
  assert.deepEqual(h.reads.map(r => r[1]), ['read', 'read', 'final']);
  assert.match(h.results[0].error, /刷新重试/);
  assert.doesNotMatch(h.results[0].error, /private/);
});

test('same-document transitions to the lesson hash need no extra page-end and ignore older HTTP failures', async t => {
  const h = fixture();
  await h.visit(openlab + '/dxwl/booking/#/home');
  t.mock.timers.tick(0);
  assert.deepEqual(h.loads, [[booking]]);
  h.web.url = booking;
  h.web.response = success;
  h.portal.failed(403, login);
  t.mock.timers.tick(350);
  await Promise.resolve();
  assert.deepEqual(h.reads, [[booking, 'read']]);
  assert.equal(h.results[0].result.lessons.length, 1);
});

test('page and script timeouts are independent, and a late script cannot overwrite the timeout', async t => {
  const page = fixture();
  t.mock.timers.tick(19999);
  assert.deepEqual(page.results, []);
  t.mock.timers.tick(1);
  assert.match(page.results[0].error, /校园网/);
  const script = fixture();
  const delayed = Promise.withResolvers();
  await script.visit(booking, delayed.promise);
  t.mock.timers.tick(10999);
  assert.deepEqual(script.results, []);
  t.mock.timers.tick(1);
  delayed.resolve(success);
  await Promise.resolve();
  assert.equal(script.results.length, 1);
  assert.match(script.results[0].error, /刷新重试/);
});

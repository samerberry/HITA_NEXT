const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');
const ts = require('typescript');

const file = path.resolve(__dirname, '../entry/src/main/ets/feature/eas/data/WeihaiPhysicsReader.ets');
const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
}).outputText;
const mod = {};
new Function('exports', js)(mod);
const { WeihaiPhysicsReader: reader } = mod;
const origin = 'http://openlab.hitwh.edu.cn';
const api = '/dxwl/StuApi/view/lesson/ckkb';
const lesson = origin + '/dxwl/booking/#/lesson';
const row = { scheduleId: 17, subjectName: '测量折射率', classDate: '2026-12-10', startTime: '13:45:00',
  labName: '光学实验室', labAddress: 'B205', tableNo: '03', eduWeek: 14 };
const card = '实验名称：测量折射率\n上课时间: 2026-12-10 13:45:00 第14周 星期四\n' +
  '实验室名称 光学实验室\n实验室地址： B205\n座位号：03 免预考核';
// 前七项按校方目录排列。除 dgdz、dxwl 外的代码及第八项用于模拟目录扩展。
const centers = [
  ['电工电子实验教学中心', 'dgdz'], ['计算科学实验教学中心', 'lab_02'],
  ['大学物理实验教学中心', 'dxwl'], ['工科化学实验教学中心', 'lab_04'],
  ['机械原理实验教学中心', 'lab_05'], ['工程力学实验教学中心', 'lab_06'],
  ['工程训练教学中心', 'lab_07'], ['新增教学中心（模拟）', 'lab_08']
];
const bookingUrl = code => origin + '/' + code + '/booking/';
const timetableApi = code => '/' + code + '/StuApi/view/lesson/ckkb';

function page(url = lesson) {
  const state = { now: 0, reads: 0, calls: [], text: '', dom: 0 };
  const location = new URL(url);
  const document = {
    get baseURI() { return location.href; },
    body: { get innerText() { state.dom++; return state.text; } },
    get cookie() { throw new Error('unexpected cookie access'); }
  };
  class XHR extends EventTarget {
    open(...args) { state.calls.push(args); }
    send(...args) { state.calls.push(args); }
    get responseText() { state.reads++; return this.data; }
    get response() { state.reads++; return this.data; }
    finish(data, responseType = 'json', status = 200, responseURL = origin + api) {
      Object.assign(this, { data, responseType, status, responseURL });
      this.dispatchEvent(new Event('loadend'));
    }
  }
  const window = { XMLHttpRequest: XHR, location, document, URL, TextDecoder, Date: { now: () => state.now },
    fetch(...args) { state.calls.push(args); return state.promise; } };
  window.top = window.window = window;
  const context = vm.createContext(window);
  const run = (operation, code) => vm.runInContext(reader.script(operation, code), context);
  const start = (method = 'POST', address = api) => {
    const xhr = new XHR();
    xhr.open(method, address);
    xhr.send();
    return xhr;
  };
  return { window, state, run, start, final: code => JSON.parse(run('final', code)) };
}

function menu(url, nested = false) {
  const { window } = page(url);
  if (nested) window.top = {};
  const nodes = [], clicks = [];
  window.document.querySelectorAll = () => nodes;
  function add(textContent, visible = true) {
    nodes.push({ textContent, getClientRects: () => visible ? [{}] : [],
      click() { clicks.push(visible ? textContent : 'hidden'); } });
  }
  return { add, clicks, run: script => vm.runInContext(script, window) };
}

test('directory extracts visible center names in DOM order and enters the exact selected name', () => {
  const directory = menu(origin + '/index');
  assert.deepEqual(reader.platforms(directory.run(reader.directory())), []);
  directory.add('开放式实验教学平台');
  directory.add('未开放的中心 点击进入', false);
  directory.add('其他中心点击进入还有说明');
  directory.add('实验一点击进入实验二点击进入');
  directory.add('点击进入');
  for (const [name] of centers) {
    directory.add(name + '\n点击进入');
    directory.add(' ' + name + ' 点击进入 ');
    directory.add(name);
  }
  const raw = directory.run(reader.directory());
  const names = centers.map(([name]) => name);
  assert.deepEqual(reader.platforms(raw), names);
  assert.deepEqual(reader.platforms(JSON.stringify(raw)), names, 'ArkWeb may quote a script result');
  assert.deepEqual(directory.clicks, []);
  assert.equal(directory.run(reader.enterCenter('大学物理实验')), 'pending', 'no partial name matching');
  for (const name of names) assert.equal(directory.run(reader.enterCenter(name)), 'entered');
  assert.deepEqual(directory.clicks, names);
});

test('platform parsing rejects malformed or oversized lists and filters unsafe names and duplicates', () => {
  for (const raw of ['skip', 'pending', '{', 'null', '"not a list"', '{}', JSON.stringify(Array(33).fill('实验中心'))]) {
    assert.deepEqual(reader.platforms(raw), []);
  }
  const valid = ['大学物理实验教学中心', '实验中心(C-2)', '工程训练·实验'];
  assert.deepEqual(reader.platforms(JSON.stringify([
    '', '物', '物'.repeat(33), null, 42, {}, ['实验'], '<链接>', '/dxwl', '登录?x=1', ...valid, ...valid
  ])), valid);
});

test('each of eight booking menus accepts its own code and refuses every other center', () => {
  for (const [, code] of centers) {
    const address = bookingUrl(code) + '#/home';
    const m = menu(address);
    m.add('查看课表');
    assert.equal(reader.centerCode(address), code);
    assert.ok(reader.isBooking(address, code));
    assert.ok(reader.isLesson(bookingUrl(code) + '#/lesson?term=2', code));
    assert.ok(reader.isLogin(origin + '/' + code + '/login'));
    for (const [, other] of centers) {
      if (other === code) continue;
      assert.equal(reader.isBooking(address, other), false);
      assert.equal(m.run(reader.enterLessons(other)), 'skip');
    }
    assert.equal(m.run(reader.enterLessons(code)), 'entered');
    assert.deepEqual(m.clicks, ['查看课表']);
  }
});

test('invalid center codes cannot turn the directory or nested paths into a booking menu', () => {
  for (const code of ['', 'a/b', 'a', '0abc', 'a'.repeat(21)]) {
    const url = code ? bookingUrl(code) : origin + '/index';
    const m = menu(url);
    m.add('查看课表');
    assert.equal(reader.centerCode(url), '');
    assert.equal(m.run(reader.enterLessons(code)), 'skip');
    assert.deepEqual(m.clicks, []);
  }
});

test('document-start observation exposes only POST results for the active center and its exact final URL', () => {
  for (const [name, code] of centers) {
    const { window, state, run, start, final } = page(bookingUrl(code) + '#/lesson');
    const target = timetableApi(code);
    const other = code === 'dxwl' ? 'dgdz' : 'dxwl';
    const before = window.fetch;
    assert.equal(run('install', other), 'pending');
    assert.equal(window.fetch, before);
    assert.equal(run('install', ''), 'pending');
    const data = { ...row, subjectName: name, endTime: '15:30:00' };
    for (const [, sibling] of centers) {
      if (sibling === code) continue;
      start('POST', timetableApi(sibling)).finish({ code: 0, result: [row] }, 'json', 200, origin + target);
    }
    start('GET', target).finish({}, 'json', 200, origin + target);
    start('POST', target).finish({}, 'json', 200, origin + timetableApi(other));
    assert.equal(state.reads, 0);
    assert.deepEqual(final(code), { status: 'network' });
    start('POST', target).finish({ code: 0, result: [data] }, 'json', 200, origin + target);
    assert.equal(state.reads, 1);
    assert.deepEqual(JSON.parse(run('read', code)), { status: 'ok', rows: [data] });
    const dom = state.dom;
    state.text = card;
    assert.equal(run('read', ''), 'pending');
    assert.equal(run('final', other), 'pending');
    assert.equal(state.dom, dom, 'a mismatched reader must not inspect fallback cards');
  }
});

test('a late fetch cannot publish the previous center’s results after a same-document change', async () => {
  const { window, state, run, final } = page(bookingUrl('dgdz') + '#/lesson');
  run('install', 'dgdz');
  const data = { ...row, subjectName: '电路测量' };
  state.promise = Promise.resolve({ status: 200, url: origin + timetableApi('dgdz'), clone() {
    state.reads++;
    return { text: async () => JSON.stringify({ code: 0, result: [data] }) };
  } });
  window.fetch(timetableApi('dxwl'), { method: 'POST' });
  window.fetch(timetableApi('dgdz'), { method: 'POST' });
  window.location.href = lesson;
  run('install', 'dxwl');
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(state.reads, 0);
  assert.equal(run('final', 'dxwl'), 'pending');
  window.location.href = bookingUrl('dgdz') + '#/lesson';
  assert.equal(run('final', 'dgdz'), 'pending');
  window.fetch(timetableApi('dgdz'), { method: 'POST' });
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(state.reads, 1);
  assert.deepEqual(final('dgdz'), { status: 'ok', rows: [data] });
});

test('the OpenLab directory waits for the visible physics entry and ignores unrelated labs', () => {
  for (const url of [origin + '/', 'https://openlab.hitwh.edu.cn/index?from=cas']) {
    const m = menu(url);
    m.add('大学物理实验', false);
    m.add('大学化学实验');
    m.add('大学物理实验安全考试');
    m.add('查看课表');
    assert.equal(m.run(reader.enterCenter('大学物理实验')), 'pending');
    assert.deepEqual(m.clicks, []);
    m.add('大学物理实验');
    m.add('大学物理实验', false);
    assert.equal(m.run(reader.enterCenter('大学物理实验')), 'entered');
    assert.deepEqual(m.clicks, ['大学物理实验']);
  }
});

test('the physics booking menu opens only the visible timetable action', () => {
  for (const url of [origin + '/dxwl/booking', 'https://openlab.hitwh.edu.cn/dxwl/booking/#/home']) {
    const m = menu(url);
    m.add('查看课表', false);
    m.add('大学物理实验');
    m.add('查看课表说明');
    m.add('预约实验');
    assert.equal(m.run(reader.enterLessons()), 'pending');
    assert.deepEqual(m.clicks, []);
    m.add('查看课表');
    m.add('查看课表', false);
    assert.equal(m.run(reader.enterLessons()), 'entered');
    assert.deepEqual(m.clicks, ['查看课表']);
  }
});

test('the directory and both entry scripts skip other paths, login, foreign origins and nested frames', () => {
  const booking = '/dxwl/booking/';
  for (const [script, path, wrong] of [[reader.directory(), '/index', booking],
    [reader.enterCenter('大学物理实验'), '/index', booking], [reader.enterLessons(), booking, '/index']]) {
    for (const url of [origin + wrong, origin + path + 'other', origin + '/dxwl/login', reader.LOGIN,
      origin + path + '#/login?next=/home', origin + path + '#/lesson?term=2',
      origin + '.invalid' + path, origin + ':8080' + path, 'https://user@openlab.hitwh.edu.cn' + path,
      'file://openlab.hitwh.edu.cn' + path, origin + path]) {
      const m = menu(url, url === origin + path);
      m.add('大学物理实验');
      m.add('查看课表');
      assert.equal(m.run(script), 'skip', url);
      assert.deepEqual(m.clicks, [], url);
    }
  }
});

test('URLs match exact OpenLab paths and distinguish SPA routing from CAS login', () => {
  assert.equal(reader.BOOKING, lesson);
  assert.equal(new URL(reader.LOGIN).searchParams.get('service'), origin + '/lmsAuthApi/auth/cas/loginSuccess');
  for (const path of ['', '/', '/index', '/dxwl/', '/lmsAuthApi/auth/cas/loginSuccess?x=1']) {
    assert.ok(reader.isLanding(origin + path));
  }
  for (const path of ['/login?next=/index', '/dxwl/login/#/home']) assert.ok(reader.isLogin(origin + path));
  assert.ok(reader.isLogin(origin + '/dxwl/booking/#/login?redirect=/lesson'));
  assert.equal(reader.isLogin('https://example.com/dxwl/booking/#/login'), false);
  assert.equal(reader.isLogin(origin + '/dxwl/booking/#/lesson?redirect=#/login'), false);
  assert.ok(reader.isLesson('https://openlab.hitwh.edu.cn/dxwl/booking?a=1#/lesson?b=2'));
  for (const hash of ['', '#/index', '#/lesson/list', '#/lesson#more', '#/other#/lesson']) {
    const address = origin + '/dxwl/booking/' + hash;
    assert.ok(reader.isBooking(address));
    assert.equal(reader.isLesson(address), false);
  }
  for (const host of [origin + '.invalid', origin + ':80', origin + ':9000', origin + '@example.org',
    'https://user@openlab.hitwh.edu.cn', 'file://openlab.hitwh.edu.cn']) {
    assert.equal(reader.isBooking(host + '/dxwl/booking/#/lesson'), false);
    assert.equal(reader.isLogin(host + '/login'), false);
    assert.equal(reader.isLanding(host + '/index'), false);
  }
});

test('no installation on login, other origins, other paths or nested frames', () => {
  for (const url of [reader.LOGIN, origin + '/login', origin + ':8080/dxwl/booking/#/lesson',
    origin + '.invalid/dxwl/booking/#/lesson', origin + '/dxwl/booking/more/#/lesson', lesson]) {
    const { window, state, run } = page(url);
    if (url === lesson) window.top = {};
    const { fetch, XMLHttpRequest: { prototype: { open, send } } } = window;
    assert.equal(run('install'), 'pending');
    assert.equal(run('final'), 'pending');
    assert.equal(window.fetch, fetch);
    assert.equal(window.XMLHttpRequest.prototype.open, open);
    assert.equal(window.XMLHttpRequest.prototype.send, send);
    assert.equal(state.dom, 0);
    assert.deepEqual(state.calls, []);
  }
});

test('install is idempotent, forwards page arguments untouched and exposes only timetable fields', () => {
  const { window, state, run } = page();
  assert.equal(run('install'), 'pending');
  const send = window.XMLHttpRequest.prototype.send;
  run('install');
  assert.equal(window.XMLHttpRequest.prototype.send, send);
  const xhr = new window.XMLHttpRequest();
  const body = {};
  xhr.open('post', api + '?v=1', true);
  xhr.send(body);
  xhr.finish({ code: '0', result: [{ ...row, get privateField() { throw Error('unexpected field'); } }] });
  assert.deepEqual(JSON.parse(run('read')), { status: 'ok', rows: [row] });
  assert.equal(state.reads, 1);
  assert.equal(state.dom, 0);
  assert.deepEqual(state.calls, [['post', api + '?v=1', true], [body]]);
});

test('skips unrelated requests, reused XHRs and responses received after leaving the lesson route', () => {
  const { window, state, run, start } = page(origin + '/dxwl/booking/#/home');
  run('install');
  start().finish({});
  assert.equal(run('final'), 'pending');
  assert.equal(state.dom, 0);
  window.location.hash = '#/lesson';
  start('GET').finish({});
  for (const address of ['https://example.org' + api, 'https://openlab.hitwh.edu.cn' + api,
    origin + ':80' + api, origin + ':8080' + api, api + '2', '/other?next=' + api]) {
    start('POST', address).finish({});
  }
  const xhr = start();
  window.location.hash = '#/other';
  xhr.finish({});
  window.location.hash = '#/lesson';
  xhr.open('POST', '/other');
  xhr.send();
  xhr.finish({});
  assert.equal(state.reads, 0);
  assert.equal(run('final'), 'pending');
});

test('redirects and failed HTTP responses are classified without inspecting response bodies', () => {
  const { state, run, start, final } = page();
  run('install');
  for (const [status, url, expected] of [
    [200, origin + '/login', 'auth'], [200, reader.LOGIN, 'auth'], [200, 'https://example.org' + api, 'network'],
    [200, '', 'network'], [200, origin + '/other', 'network'], [401, origin + api, 'auth'],
    [403, origin + api, 'auth'], [0, '', 'network'], [502, origin + api, 'network']
  ]) {
    start().finish('', 'text', status, url);
    assert.equal(run('read'), 'pending');
    assert.deepEqual(final(), { status: expected });
  }
  assert.equal(state.reads, 0);
});

test('business errors and malformed or oversized data are bounded, a later request wins', () => {
  const { state, run, start, final } = page();
  run('install');
  for (const [body, expected] of [
    [{ code: 1003 }, 'auth'], [{ code: '-3' }, 'server_-3'], [{ code: 'err' }, 'invalid'],
    [{ code: 1234567890 }, 'invalid'], [{ code: 0, result: [null] }, 'invalid'],
    [{ code: 0, result: Array(301).fill(row) }, 'invalid'], [{}, 'invalid'],
    ['{', 'invalid'], [' '.repeat(1000001) + '{"code":0,"result":[]}', 'invalid']
  ]) {
    start().finish(body, typeof body === 'string' ? 'text' : 'json');
    assert.deepEqual(final(), { status: expected });
  }
  const earlier = start();
  start().finish('{"code":0,"result":[]}', '');
  earlier.finish({ code: 0, result: [row] });
  assert.equal(run('read'), 'pending');
  state.now += 700;
  assert.deepEqual(JSON.parse(run('read')), { status: 'ok', rows: [] });
  start().finish({ code: 0, result: [{ ...row, labAddress: 'x'.repeat(999) }] });
  assert.equal(final().rows[0].labAddress.length, 240);
});

test('fetch keeps the original promise and clones only the same-origin POST response', async () => {
  const { window, state, run, final } = page();
  run('install');
  const response = { url: origin + api, status: 200, clone() {
    state.reads++;
    return { text: async () => JSON.stringify({ code: 0, result: [row] }) };
  } };
  const options = { method: 'POST', get body() { throw Error('unexpected body access'); },
    get headers() { throw Error('unexpected header access'); } };
  const flush = () => new Promise(resolve => setImmediate(resolve));
  state.promise = Promise.resolve(response);
  window.fetch(api);
  window.fetch('/other', options);
  assert.equal(window.fetch(api, options), state.promise);
  await flush();
  assert.equal(state.calls.length, 3);
  assert.equal(state.calls[2][1], options);
  assert.equal(state.reads, 1);
  assert.deepEqual(final(), { status: 'ok', rows: [row] });
  state.promise = Promise.resolve({ ...response, redirected: true });
  window.fetch({ url: origin + api, method: 'POST' });
  await flush();
  assert.deepEqual(final(), { status: 'network' });
  assert.equal(state.reads, 1);
  state.promise = Promise.reject(Error('offline'));
  window.fetch(api, options);
  await flush();
  assert.deepEqual(final(), { status: 'network' });
});

test('streaming fetch handles split UTF-8 and cancels just the oversized copy', async () => {
  const { window, state, run, final } = page(lesson.replace('http:', 'https:'));
  run('install');
  const data = JSON.stringify({ code: 0, result: [row] });
  const encoded = Buffer.from(data);
  const split = encoded.indexOf('测') + 1;
  let chunks = [encoded.subarray(0, split), encoded.subarray(split)];
  let cancelled = 0;
  const response = {
    status: 200, url: window.location.origin + api,
    clone: () => ({ body: { getReader: () => ({
      read: async () => ({ done: !chunks.length, value: chunks.shift() }),
      cancel: async () => { cancelled++; }
    }) } })
  };
  state.promise = Promise.resolve(response);
  window.fetch(api, { method: 'POST' });
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(final(), { status: 'ok', rows: [row] });
  assert.equal(cancelled, 0);
  chunks = [Buffer.alloc(1000001), encoded];
  window.fetch(api, { method: 'POST' });
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(final(), { status: 'invalid' });
  assert.equal(cancelled, 1);
  assert.equal(chunks.length, 1);
});

test('the OpenLab certificate-expired page and expired API session take priority over cached cards', () => {
  const { state, run, start, final } = page();
  run('install');
  state.text = '大学物理实验教学中心\n登录证书失效, 请重新登录\n返回开放式实验系统';
  state.now = 800;
  assert.deepEqual(JSON.parse(run('read')), { status: 'auth' });
  state.text = card;
  start().finish({ code: 1003 });
  assert.equal(run('read'), 'pending');
  assert.deepEqual(final(), { status: 'auth' });
});

test('DOM fallback allows the API to settle and refuses partial or oversized card sets', () => {
  const { state, run, start, final } = page();
  run('install');
  state.text = '我的课表\n' + card;
  assert.equal(run('read'), 'pending');
  state.now = 700;
  const { scheduleId, ...shown } = row;
  assert.deepEqual(JSON.parse(run('read')), { status: 'ok_page', rows: [shown] });
  state.text += '\n' + card.replace('13:45:00 第14周', '19:00');
  assert.equal(final().rows.length, 2);
  assert.equal(final().rows[1].eduWeek, 0);
  for (const bad of [card + '实验名称 缺少时间', card.replace('13:45', '24:00'), card.replace(row.subjectName, ''), card.repeat(301),
    card + 'x'.repeat(250000)]) {
    state.text = bad;
    assert.equal(run('final'), 'pending');
  }
  state.text = card;
  start().finish({ code: 0, result: [] });
  assert.equal(final().status, 'ok_page');
  start().finish({ code: 0, result: [row] });
  assert.equal(final().status, 'ok');
});

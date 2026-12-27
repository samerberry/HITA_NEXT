const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets/feature/resources');
function compile(name) {
  const text = fs.readFileSync(path.join(root, name + '.ets'), 'utf8').replace(/^@Concurrent\s*$/m, '');
  return new Function('require', 'exports', 'Date', ts.transpileModule(text, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText);
}
const catalog = {};
compile('CourseCatalog')(undefined, catalog, Date);
const service = compile('CourseCatalogService');
const docs = 'https://hoa.moe/docs/';
const tree = 'https://api.github.com/repos/radiant-abyss/HITCS/git/trees/main?recursive=1';
const notes = 'https://fireworks.jwyihao.top/course-catalog.json';
const reply = data => ({ responseCode: 200, result: JSON.stringify(data) });
const hoa = name => reply({ type: 'page', name, url: '/docs/2026/26L07/fresh-autumn/MATH1002', raw: 'unused-field' });
const responses = new Map([
  [docs, hoa('代数与几何')],
  [tree, reply({ tree: [{ type: 'tree', path: '专业课/计算机网络' }] })],
  [notes, reply({ courses: [{ code: 'CS1001', name: '离散数学', hasMaterial: true }] })]
]);
const directory = '/local/private-course-cache';
const unavailable = { message: '资料目录暂不可用' };

function fixture() {
  const files = new Map();
  const handles = new Map();
  let fd = 0;
  const h = {
    files, handles, jobs: [], requests: [], destroyed: 0, now: Date.UTC(2026, 8, 1),
    respond: url => responses.get(url)
  };
  const fileIo = {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    statSync(file) {
      if (!files.has(file)) throw Error('file not found');
      return { size: Buffer.byteLength(files.get(file)) };
    },
    readTextSync: file => files.get(file),
    openSync(file) {
      files.set(file, '');
      handles.set(++fd, file);
      return { fd };
    },
    writeSync(id, text) {
      const written = h.shortWrite ? text.slice(0, -1) : text;
      files.set(handles.get(id), written);
      return Buffer.byteLength(written);
    },
    closeSync: file => handles.delete(file.fd),
    renameSync(from, to) {
      if (h.renameError) throw Error('rename failed');
      files.set(to, files.get(from));
      files.delete(from);
    },
    unlinkSync: file => files.delete(file)
  };
  const http = {
    RequestMethod: { GET: 'GET' }, HttpDataType: { STRING: 'string' },
    createHttp() {
      if (h.createError) throw Error('internal request error');
      return {
        request(url, options) {
          h.requests.push({ url, options });
          return h.respond(url);
        },
        destroy() { h.destroyed++; }
      };
    }
  };
  const taskpool = {
    execute(fn, ...args) {
      h.jobs.push(args);
      if (h.queueError) throw Error('private scheduling failure');
      if (h.workerError) return Promise.reject(Error('private worker failure'));
      return fn(...structuredClone(args)).then(index => structuredClone(index));
    }
  };
  const dependencies = {
    '@kit.CoreFileKit': { fileIo }, '@kit.NetworkKit': { http }, '@kit.ArkTS': { taskpool }, './CourseCatalog': catalog
  };
  const out = {};
  service(key => {
    assert.ok(dependencies[key], 'unexpected service dependency: ' + key);
    return dependencies[key];
  }, out, { now: () => h.now });
  h.load = (source = 'HOA', refresh = false, dir = directory) => out.CourseCatalogService.load(source, dir, refresh);
  return h;
}

test('workers issue anonymous public GETs without forwarding the local directory, queries or school credentials', async () => {
  const h = fixture();
  const sources = ['HOA', 'HITCS', '薪火笔记社'];
  const results = await Promise.all(sources.map(source => h.load(source)));
  assert.deepEqual(results.map(index => index.items[0].name), ['代数与几何', '计算机网络', '离散数学']);
  assert.deepEqual(h.jobs, sources.map(source => [source, directory, false]));
  assert.deepEqual(h.requests.map(request => request.url), [docs, tree, notes]);
  for (const { options } of h.requests) {
    assert.equal(options.method, 'GET');
    assert.equal(options.usingCache, false);
    assert.equal(options.extraData, undefined);
    assert.ok(Object.keys(options.header).every(key => /^(user-agent|accept)$/i.test(key)));
  }
  assert.doesNotMatch(JSON.stringify(h.requests), /private-course-cache|cookie|authorization|token|离散数学/i);
  assert.equal(h.files.size, 3);
  assert.doesNotMatch([...h.files.values()].join(''), /unused-field/);
  assert.equal(h.destroyed, 3);
  await assert.rejects(h.load('https://example.invalid/?student=private'));
  assert.equal(h.requests.length, 3);
  assert.equal(h.files.size, 3);
});

test('cache hits skip HTTP until one day has elapsed and a successful forced refresh replaces old content', async () => {
  const h = fixture();
  const original = await h.load();
  assert.equal(original.savedAt, h.now);
  h.now += 86400000 - 1;
  assert.deepEqual(await h.load(), original);
  assert.equal(h.requests.length, 1);
  h.now++;
  h.respond = () => hoa('自动刷新');
  assert.equal((await h.load()).items[0].name, '自动刷新');
  h.respond = () => hoa('手动刷新');
  const refreshed = await h.load('HOA', true);
  assert.equal(refreshed.items[0].name, '手动刷新');
  assert.deepEqual(await h.load(), refreshed);
  assert.equal(h.requests.length, 3);
  assert.equal(h.files.size, 1);
  assert.equal(h.handles.size, 0);
});

test('failed refreshes mark fallback results stale without changing the last good cache or its timestamp', async () => {
  const h = fixture();
  const original = await h.load();
  const saved = new Map(h.files);
  for (const respond of [
    () => { throw Error('network unavailable'); },
    () => ({ responseCode: 503, result: 'private response' }),
    () => ({ responseCode: 200, result: null }),
    () => reply([]), () => ({ responseCode: 200, result: '<html>login</html>' })
  ]) {
    h.respond = respond;
    assert.deepEqual(await h.load('HOA', true), { ...original, savedAt: 0 });
    assert.deepEqual(h.files, saved);
    assert.equal(h.destroyed, h.requests.length);
  }
  assert.deepEqual(await h.load(), original);
  h.now += 86400000;
  h.createError = true;
  assert.deepEqual(await h.load(), { ...original, savedAt: 0 });
  assert.deepEqual(h.files, saved);
});

test('invalid, oversized, future, or mixed-source files cannot be used even as offline fallbacks', async () => {
  const h = fixture();
  const valid = await h.load();
  const [cache] = h.files.keys();
  const other = (await h.load('HITCS')).items[0];
  h.respond = () => { throw Error('offline'); };
  for (const content of [
    '{', JSON.stringify(valid) + ' '.repeat(4 * 1024 * 1024),
    ...[{ savedAt: h.now + 1 }, { savedAt: String(h.now) }, { savedAt: 0 }, { source: 'HITCS' },
      { items: [] }, { items: [...valid.items, other] },
      { items: [{ ...valid.items[0], url: 'https://example.invalid/' }] }]
      .map(change => JSON.stringify({ ...valid, ...change }))
  ]) {
    h.files.set(cache, content);
    await assert.rejects(h.load(), unavailable);
  }
  assert.equal(h.destroyed, h.requests.length);
});

test('a short write or failed rename never replaces a complete cache or discards fresh network results', async () => {
  const h = fixture();
  const original = await h.load();
  const saved = new Map(h.files);
  h.respond = () => hoa('新目录');
  for (const failure of ['shortWrite', 'renameError']) {
    h[failure] = true;
    assert.equal((await h.load('HOA', true)).items[0].name, '新目录');
    h[failure] = false;
    assert.deepEqual(h.files, saved);
    assert.equal(h.handles.size, 0);
    assert.deepEqual(await h.load(), original);
  }
});

test('concurrent loads share a live download only for the same source and directory', async () => {
  const h = fixture();
  const delayed = Promise.withResolvers();
  h.respond = url => url === docs ? delayed.promise : responses.get(url);
  const first = h.load();
  const refresh = h.load('HOA', true);
  const second = h.load();
  const independent = h.load('HOA', false, '/other');
  assert.equal((await h.load('HITCS')).source, 'HITCS');
  delayed.resolve(hoa('并发下载'));
  const indexes = await Promise.all([first, refresh, second, independent]);
  assert.ok(indexes.every(index => index.items[0].name === '并发下载'));
  assert.equal(h.requests.length, 3);
  assert.equal(h.jobs.length, 3);
  assert.equal(h.files.size, 3);
});

test('refreshes arriving during a cache hit share one additional download', async () => {
  const h = fixture();
  const original = await h.load();
  h.respond = () => hoa('更新版');
  const [cached, first, second] = await Promise.all([h.load(), h.load('HOA', true), h.load('HOA', true)]);
  assert.deepEqual(cached, original);
  assert.equal(first.items[0].name, '更新版');
  assert.deepEqual(second, first);
  assert.deepEqual(await h.load(), first);
  assert.equal(h.requests.length, 2);
});

test('queue, worker and shared request failures are sanitized and never lock out retries', async () => {
  const h = fixture();
  h.queueError = true;
  await assert.rejects(h.load(), unavailable);
  h.queueError = false;
  h.workerError = true;
  await Promise.all([assert.rejects(h.load(), unavailable), assert.rejects(h.load(), unavailable)]);
  h.workerError = false;
  h.respond = () => Promise.reject(Error('private network failure'));
  await Promise.all([assert.rejects(h.load(), unavailable), assert.rejects(h.load(), unavailable)]);
  assert.equal(h.requests.length, 1);
  assert.equal(h.files.size, 0);
  h.respond = () => hoa('成功重试');
  assert.equal((await h.load()).items[0].name, '成功重试');
  assert.equal(h.destroyed, 2);
});

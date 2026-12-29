const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const action = 'ohos.want.action.sendData';
const uri = 'file://media/Photo/8/IMG_20270101/考试安排.png';
const text = '离散数学期末考试\n2027年1月8日 14:00–16:00\n考场：A302';
const image = { utd: 'general.png', uri };
const plain = { utd: 'general.plain-text', content: text };
const nativeError = new Error('读取失败 ' + uri + ' 个人信息');
const root = path.resolve(__dirname, '../entry/src/main/ets/feature/learning');

function harness() {
  const state = { calls: [], records: [plain], reads: 0, enabled: true, size: 1000, regular: true,
    dimensions: { width: 2000, height: 4000 }, ocr: '  ' + text + '  ', init: true };
  const modules = {
    '@kit.AbilityKit': { bundleManager: { BundleFlag: { GET_BUNDLE_INFO_DEFAULT: 0 },
      getBundleInfoForSelf: async () => ({ name: 'cn.berry.hitanext' }) } },
    '@kit.ShareKit': { systemShare: { getSharedData: async want => {
      state.reads++;
      if (state.shareFailed || want.action !== action) throw nativeError;
      return { getRecords: () => state.records };
    } } },
    '@kit.ArkData': { uniformTypeDescriptor: {
      UniformDataType: { IMAGE: 'general.image', TEXT: 'general.text', PLAIN_TEXT: 'general.plain-text' },
      getTypeDescriptor: utd => {
        if (utd === 'unknown') throw nativeError;
        return { belongsTo: parent => parent === 'general.image' && ['general.png', 'general.jpeg', 'public.heic'].includes(utd) };
      }
    } },
    '@kit.CoreFileKit': { fileIo: { OpenMode: { READ_ONLY: 0 },
      open: async (value, mode) => {
        state.calls.push([value, mode]);
        if (state.denied) throw nativeError;
        return { fd: 19 };
      },
      stat: async fd => ({ size: state.size, isFile: () => fd === 19 && state.regular }),
      close: async file => state.calls.push('closed ' + file.fd)
    } },
    '@kit.MediaLibraryKit': { photoAccessHelper: { PhotoSelectOptions: class {},
      PhotoViewMIMETypes: { IMAGE_TYPE: 'image' }, PhotoViewPicker: class {
        async select() { state.calls.push('picker'); return { photoUris: [] }; }
      }
    } },
    '@kit.ImageKit': { image: { PixelMapFormat: { RGBA_8888: 1 }, createImageSource(fd) {
      state.calls.push('source ' + fd);
      return { getImageInfo: async () => ({ size: state.dimensions }),
        createPixelMap: async options => {
          state.calls.push(options.desiredSize);
          return { release: async () => state.calls.push('pixels released') };
        },
        release: async () => state.calls.push('source released') };
    } } },
    '../../common/util/ImageOrientation': { ImageOrientation: {
      orientation: async () => 6, applyOrientation: async (_, direction) => state.calls.push('orientation ' + direction)
    } },
    '@kit.CoreVisionKit': { textRecognition: { init: async () => state.init,
      recognizeText: async () => {
        if (state.pending) await state.pending;
        if (state.ocrFailed) throw nativeError;
        return { value: state.ocr };
      },
      release: async () => state.calls.push('ocr released') } }
  };
  function load(name) {
    const src = fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
    const js = ts.transpileModule(src, { compilerOptions: {
      module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
    } }).outputText;
    const mod = { exports: {} };
    new Function('require', 'exports', 'module', 'canIUse', js)(
      key => { if (!modules[key]) throw Error('unexpected import ' + key); return modules[key]; },
      mod.exports, mod, key => state.enabled && key === 'SystemCapability.Collaboration.SystemShare');
    return mod.exports;
  }
  modules['./TaskPhotoReader'] = load('TaskPhotoReader');
  const { StudyShareReader: reader } = load('StudyShareReader');
  return { state, reader, photo: modules['./TaskPhotoReader'].TaskPhotoReader, read: () => reader.read({ action }) };
}

test('only sendData is accepted, native parser runs once, text is sourced from content only', async () => {
  const { reader, state } = harness();
  const want = { action, parameters: { text: 'untrusted', uri: 'file:///sandbox' } };
  assert.equal(reader.accepts(want), true);
  for (const other of [{}, { action: 'action.system.home' }, { action: 'ohos.want.action.viewData' }]) {
    assert.equal(reader.accepts(other), false);
    await assert.rejects(reader.read(other), /系统分享/);
  }
  state.enabled = false;
  await assert.rejects(reader.read(want), /不支持/);
  assert.equal(state.reads, 0);
  state.enabled = true;
  for (const utd of ['general.text', 'general.plain-text']) {
    state.records = [{ utd, title: '忽略标题', description: '忽略描述', content: '\n' + text + ' ' }];
    assert.equal(await reader.read(want), text);
  }
  assert.equal(state.reads, 2);
  assert.deepEqual(state.calls, []);
});

test('empty, multiple, link, arbitrary file, and malformed records cannot be treated as notices', async () => {
  const { state, read } = harness();
  for (const records of [undefined, [], [null], [{}], [plain, image], [image, image],
    [{ utd: 'general.text', title: '通知', uri }], [{ ...plain, content: '  ' }], [{ ...image, uri: '' }],
    ...['general.hyperlink', 'general.html', 'general.file', 'unknown'].map(utd => [{ utd, uri, content: text }])]) {
    state.records = records;
    await assert.rejects(read(), e => /分享|文字/.test(e.message) && !e.message.includes('个人信息'));
  }
  state.shareFailed = true;
  await assert.rejects(read(), { message: '无法读取分享内容，请重新分享' });
  assert.deepEqual(state.calls, []);
});

test('shared images use granted file URIs and release OCR, pixel map, source and descriptor without a picker', async () => {
  const { state, read } = harness();
  for (const utd of ['general.image', 'general.png', 'general.jpeg', 'public.heic']) {
    for (const value of [uri, 'file://docs/storage/Users/currentUser/Download/test%20photo.jpeg',
      'file://other.app/data/storage/el2/base/files/share.jpg']) {
      state.records = [{ utd, uri: value }];
      assert.equal(await read(), text);
      assert.deepEqual(state.calls.splice(0), [[value, 0], 'source 19', { width: 1600, height: 3200 },
        'orientation 6', 'ocr released', 'pixels released', 'source released', 'closed 19']);
    }
  }
});

test('rejects network, sandbox, malformed authority and traversal paths before opening any file', async () => {
  const { state, read } = harness();
  for (const path of ['https://example.org/p.png', 'data:image/png,test', '/data/storage/private.png',
    'file:///data/storage/private.png', 'file://cn.berry.hitanext/data/storage/el2/private.png',
    'file://CN.BERRY.HITANEXT/private.png', 'file://cn.berry.hitanext@docs/a.png', 'file://localhost/a.png',
    'file://127.0.0.1/a.png', 'file://docs/../secret', 'file://media/%2e%2e/secret', 'file://media/%252e%252e/secret',
    'file://docs/%00file', 'file://docs/test?redirect=x', 'file://docs/%x', 'file://docs/' + 'x'.repeat(4096)]) {
    state.records = [{ ...image, uri: path }];
    await assert.rejects(read(), /图片/);
  }
  assert.deepEqual(state.calls, []);
});

test('shared image resource limits are enforced before decoding, and every failure closes resources', async () => {
  const { state, read } = harness();
  state.records = [image];
  for (const size of [0, -1, NaN, 20 * 1024 * 1024 + 1]) {
    state.size = size;
    await assert.rejects(read(), /图片/);
    assert.deepEqual(state.calls.splice(0), [[uri, 0], 'closed 19']);
  }
  state.size = 20 * 1024 * 1024;
  state.regular = false;
  await assert.rejects(read(), /无效/);
  assert.deepEqual(state.calls.splice(0), [[uri, 0], 'closed 19']);
  state.regular = true;
  for (const width of [0, NaN, 8001]) {
    state.dimensions = { width, height: 8000 };
    await assert.rejects(read(), /尺寸/);
    assert.deepEqual(state.calls.splice(0), [[uri, 0], 'source 19', 'source released', 'closed 19']);
  }
  state.dimensions = { width: 8000, height: 8000 };
  assert.equal(await read(), text);
});

test('sanitizes errors even when the SDK reports the private URI in Chinese', async () => {
  const { state, read } = harness();
  state.records = [image];
  state.denied = true;
  await assert.rejects(read(), { message: '图片识别失败，请换一张图片或粘贴文字' });
  state.denied = false;
  state.init = false;
  await assert.rejects(read(), /不可用/);
  assert.deepEqual(state.calls.slice(-3), ['pixels released', 'source released', 'closed 19']);
  state.init = true;
  state.ocrFailed = true;
  await assert.rejects(read(), { message: '图片识别失败，请换一张图片或粘贴文字' });
  assert.deepEqual(state.calls.slice(-4), ['ocr released', 'pixels released', 'source released', 'closed 19']);
  state.ocrFailed = false;
  state.ocr = '  ';
  await assert.rejects(read(), /未识别到文字/);
});

test('text and OCR enforce the same 8000 character limit without truncation', async () => {
  const { state, read } = harness();
  for (const length of [8000, 8001]) {
    const raw = '字'.repeat(length);
    state.ocr = raw;
    for (const row of [image, { ...plain, content: raw }]) {
      state.records = [row];
      if (length === 8000) assert.equal(await read(), raw);
      else await assert.rejects(read(), /8000/);
    }
  }
});

test('shared and manually selected images never compete for the OCR engine', async () => {
  const { state, read, photo } = harness();
  let resume;
  state.pending = new Promise(resolve => { resume = resolve; });
  state.records = [image];
  const first = read();
  await new Promise(resolve => setImmediate(resolve));
  const second = read();
  await assert.rejects(photo.pick(), /上一次识别/);
  assert.equal(state.calls.filter(call => call === 'source 19').length, 1);
  resume();
  assert.equal(await first, text);
  assert.equal(await second, text);
  assert.ok(state.calls.indexOf('closed 19') < state.calls.lastIndexOf('source 19'));
  assert.equal(await photo.pick(), '');
  assert.equal(state.calls.filter(call => call === 'picker').length, 1);
});

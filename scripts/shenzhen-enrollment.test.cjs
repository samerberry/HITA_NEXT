const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

// Run the real list, enrollment, submission, account-key and API code. No network or disk preferences.
const directory = path.resolve(__dirname, '../entry/src/main/ets/feature/eas');
const cache = new Map();
function load(name) {
  const file = path.resolve(directory, name);
  if (cache.has(file)) return cache.get(file).exports;
  const mod = { exports: {} };
  cache.set(file, mod);
  const req = dependency => {
    if (dependency === '@kit.ArkData') return { preferences: { getPreferences: async context => context } };
    if (dependency === '@kit.ArkTS') return { buffer: Buffer, util: {
      TextEncoder: class { encodeInto(text) { return Buffer.from(text); } }
    } };
    if (dependency === '@kit.CryptoArchitectureKit') return { cryptoFramework: { createMd(algorithm) {
      const hash = createHash(algorithm);
      return { update: ({ data }) => hash.update(data), digest: () => ({ data: hash.digest() }) };
    } } };
    if (dependency === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (dependency.startsWith('@kit.')) return {};
    assert.ok(dependency.startsWith('.'), dependency);
    return load(path.resolve(path.dirname(file), dependency + '.ets'));
  };
  const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', 'canIUse', js)(req, mod, mod.exports, () => true);
  return mod.exports;
}

const { ShenzhenEnrollment: Enrollment } = load('data/ShenzhenEnrollment.ets');
const { ShenzhenSelectionList: List, receiptTitle } = load('data/ShenzhenSelectionList.ets');
const { ShenzhenCourseCatalog: Catalog } = load('data/ShenzhenCourseCatalog.ets');
const { parseShenzhenWebTerms, ShenzhenWebTerm, selectionCourseTitle } = load('data/ShenzhenWebTimetableParser.ets');
const { planCourseCopy } = load('data/ShenzhenCoursePlan.ets');
const { EasSession, EasCampus } = load('EasSession.ets');
const { EasApiClient } = load('EasApiClient.ets');
const { EasSessionStore } = load('EasSessionStore.ets');
const { EasAccess } = load('auth/EasAccess.ets');
const { EasCampusUrls } = load('webLogin/EasWebLoginConfig.ets');

class Preferences {
  values = new Map();
  fail = '';
  check(action) {
    if (this.fail !== action) return;
    this.fail = '';
    throw new Error('storage ' + action);
  }
  async get(key, initial) {
    this.check('get');
    return (this.values.get(key) ?? initial).slice();
  }
  async put(key, rows) {
    this.check('put');
    this.values.set(key, rows.slice());
  }
  async flush() { this.check('flush'); }
}

const term = (xq = '2') => parseShenzhenWebTerms(JSON.stringify([{
  xn: '2026-2027', xq, xnxq: '2026-2027-' + xq
}]))[0];
function account(id = 'fixture-A', type = '1') {
  const user = new EasSession();
  user.stuId = id;
  user.setStudentType(type);
  user.sessionGeneration = 3;
  user.webBaseUrl = EasCampusUrls.SHENZHEN_PROXY_BASE;
  user.webCookies.set('SESSION', 'synthetic');
  return user;
}
const row = { kcmc: '力学', rwh: 'task-1', kcdm: 'ME1', bjh: '01', xf: '3.5', dgjsmc: '甲',
  pkjgmx: '1-4周,星期一第1-2节 A101', xkfsdm: 'pool', id: 'PRIVATE-original', kclbmc: '专业课' };
const sports = { kcmc: '体育D', kcdm: 'PED', tyxmmc: '乒乓球', kclbmc: '体育课' };
const course = (fields = {}) => Catalog.parse(JSON.stringify({ kxrwList: [{ ...row, ...fields }] }),
  1, 'pool').courses[0];
async function open(store, user = account(), semester = term()) {
  const list = new List();
  await list.open(store, user, semester);
  return list;
}
const reply = content => ({ body: JSON.stringify({ code: 200, content }), statusCode: 200, cookies: '', location: '' });
async function scenario(fields = {}) {
  EasAccess.visible(true);
  const store = new Preferences();
  const user = account();
  const semester = term();
  const list = await open(store, user, semester);
  await list.toggle(course(fields));
  const state = {
    user, semester, store, list, saved: list.courses[0], fresh: course({ ...fields, id: 'PRIVATE-fresh' }),
    visible: true, preferred: account(), selected: [], queries: [], writes: [], confirmations: 0, reads: 0,
    outcome: reply({ jg: '1', message: '请求已受理' })
  };
  const provider = {
    async getShenzhenCatalog(_session, _term, keyword, page, pool) {
      state.queries.push({ keyword, page, pool });
      return state.catalog?.(page) ?? { courses: [state.fresh], availability: {}, more: false };
    },
    async getShenzhenSelection(_session, _term, pools) {
      state.reads++;
      pools.push({ code: 'pool' });
      if (state.readError) throw new Error('offline');
      return state.selected;
    }
  };
  state.client = new Enrollment(provider, user, semester, list);
  state.active = () => state.visible;
  state.run = (confirm, saved = state.saved) => state.client.enroll(saved, async item => {
    state.confirmations++;
    return confirm ? confirm(item) : true;
  }, state.active);
  EasSessionStore.getInstance = () => ({ load: async () => account(), loadPreferred: async () => state.preferred });
  EasApiClient.setDefaultReloginHandler(async () => false);
  EasApiClient.doHttp = async (url, _method, _headers, body) => {
    const route = url.slice(user.webBaseUrl.length);
    if (route === '/user/me') return reply({ yhdm: user.stuId, rolecode: ['01'] });
    if (route === '/Xsxk/queryYxkc') return reply({
      xsxkPage: { p_dqxn: '2026-2027', p_dqxq: '1' }, yxkcList: { list: [], total: 0 }
    });
    if (route !== '/Xsxk/addGouwuche') throw new Error('Unexpected route');
    state.writes.push(new URLSearchParams(body));
    await state.dispatched?.();
    return state.outcome;
  };
  return state;
}

test('list and receipts are account, student-type and term scoped and never persist the private request ID', async () => {
  const s = await scenario();
  assert.ok(!s.saved.selectionRequestID);
  await s.run();
  assert.equal(s.writes.length, 1);
  const raw = JSON.stringify([...s.store.values]);
  assert.doesNotMatch(raw, /selectionRequestID|PRIVATE-|fixture-A|synthetic/);
  for (const other of [await open(s.store, account('fixture-B')), await open(s.store, account('fixture-A', '2')),
    await open(s.store, account(), term('1'))]) {
    assert.deepEqual(other.courses, []);
    assert.deepEqual(other.receipts, []);
  }
  const restored = await open(s.store, Object.assign(account(), { sessionGeneration: 8 }));
  assert.equal(restored.courses[0].selectionModeID, 'pool');
  assert.ok(!restored.courses[0].selectionRequestID);
  assert.equal(restored.pending(row.rwh), true);
  await assert.rejects(restored.toggle(course()));
});

test('tyxmmc survives a list restart and decorates confirmation and receipts without renaming the course', async () => {
  for (const value of ['乒乓球', '', '未指定']) {
    const project = value === '未指定' ? '' : value;
    const s = await scenario({ ...sports, tyxmmc: value });
    await s.list.open(s.store, s.user, s.semester);
    s.saved = s.list.courses[0];
    const title = project ? '体育D · 乒乓球' : '体育D';
    assert.equal(s.saved.name, '体育D');
    assert.equal(s.saved.sportsProject || '', project);
    assert.equal(selectionCourseTitle(s.saved), title);
    await s.run(fresh => {
      assert.equal(fresh.name, '体育D');
      assert.equal(fresh.key, row.rwh);
      assert.equal(fresh.sportsProject || '', project);
      assert.equal(selectionCourseTitle(fresh), title);
      return true;
    });
    assert.deepEqual(s.queries, [{ keyword: 'PED', page: 1, pool: 'pool' }]);
    assert.equal(s.writes.length, 1);
    assert.equal(s.writes[0].get('p_id'), 'PRIVATE-fresh');
    assert.equal(s.list.receipts[0].name, title);
    assert.equal(s.list.courses[0].name, '体育D');
    s.selected = [planCourseCopy(s.fresh)];
    await s.client.refresh(s.active, row.rwh);
    const restored = await open(s.store);
    assert.equal(restored.courses.length, 0);
    assert.equal(restored.receipts[0].name, title);
    assert.equal(restored.receipts[0].status, 'verified');
  }
});

test('a known sports project may neither change nor disappear under the same task ID before confirmation', async () => {
  const s = await scenario(sports);
  for (const project of ['羽毛球', undefined, '', '未指定']) {
    s.fresh = course({ ...sports, tyxmmc: project, id: 'PRIVATE-new' });
    await s.run();
    assert.equal(s.confirmations + s.writes.length + s.list.receipts.length, 0);
    assert.equal(s.list.courses[0].sportsProject, '乒乓球');
  }
  s.fresh = course({ ...sports, id: 'PRIVATE-fresh' });
  s.selected = [planCourseCopy(s.fresh)];
  const result = await s.run();
  assert.equal(result.message, '已选上“体育D · 乒乓球”');
  assert.equal(s.writes.length, 1);
});

test('legacy rows without a sports field resolve by the original course name and require a live project confirmation', async () => {
  const s = await scenario({ ...sports, kcdm: '' });
  const [[key, entries]] = s.store.values;
  const legacy = JSON.parse(entries[1].slice(1));
  delete legacy.sportsProject;
  s.store.values.set(key, ['v1', 'C' + JSON.stringify(legacy)]);
  await s.list.open(s.store, s.user, s.semester);
  s.saved = s.list.courses[0];
  assert.equal(selectionCourseTitle(s.saved), '体育D');
  await s.run(fresh => {
    assert.equal(fresh.name, '体育D');
    assert.equal(selectionCourseTitle(fresh), '体育D · 乒乓球');
    return false;
  });
  assert.equal(s.confirmations, 1);
  assert.equal(s.writes.length + s.list.receipts.length, 0);
  await s.run(fresh => selectionCourseTitle(fresh) === '体育D · 乒乓球');
  assert.deepEqual(s.queries.map(query => query.keyword), ['体育D', '体育D']);
  assert.equal(s.confirmations, 2);
  assert.equal(s.writes.length, 1);
  assert.equal((await open(s.store)).receipts[0].name, '体育D · 乒乓球');
});

test('anonymous, demo, wrong-campus, draft and unlisted courses cannot enter the write path', async () => {
  const s = await scenario();
  for (const user of [account(''), Object.assign(account(), { demoMode: true }),
    Object.assign(account(), { campus: EasCampus.BENBU })]) await assert.rejects(open(s.store, user));
  const empty = await open(new Preferences());
  for (const item of [planCourseCopy(course()), course({ id: '' }), { ...course(), selectionModeID: '' }]) {
    await assert.rejects(empty.toggle(item));
  }
  await s.run(null, course({ rwh: 'unlisted' }));
  await s.run(null, { ...s.saved, selectionModeID: 'other' });
  assert.equal(s.queries.length + s.confirmations + s.writes.length, 0);
});

test('缺少提交参数的个人教学班可单独预览，重开后仍不允许提交或生成回执', async () => {
  const s = await scenario();
  const local = course({ id: '', rwh: 'local-only' });
  await s.list.addPreviewOnly(local);
  await assert.rejects(s.list.addPreviewOnly(local));
  await assert.rejects(s.list.addPreviewOnly(planCourseCopy(course())));
  await assert.rejects(s.list.addPreviewOnly(course({ rwh: 'regular' })));
  const restored = await open(s.store);
  const preview = restored.courses.find(c => c.key === local.key);
  assert.equal(preview.previewOnly, true);
  assert.equal(restored.courses[0].previewOnly, false);
  const fresh = course({ rwh: 'local-only', id: 'fresh' });
  s.fresh = fresh;
  await s.run(null, preview);
  await s.run(null, fresh);
  await assert.rejects(restored.start(fresh));
  assert.equal(s.queries.length + s.confirmations + s.writes.length, 0);
  assert.equal(restored.receipts.length, 0);
  await restored.toggle(preview);
  assert.deepEqual((await open(s.store)).courses.map(c => c.key), [row.rwh]);
});

test('withdrawn, closed or changed teaching classes cannot be silently substituted', async () => {
  const s = await scenario();
  for (const change of [{ key: 'other' }, { name: '力学 II' }, { teacher: '乙' }, { code: 'ME2' }, { section: '02' },
    { lines: ['3周,星期二第1节 A101'] }, { credits: 2 }, { selectionModeID: 'new-pool' },
    { selectionRequestID: '' }, { allowsSelection: false }]) {
    s.catalog = () => ({ courses: [{ ...s.fresh, ...change }], availability: {}, more: false });
    await s.run();
  }
  s.catalog = () => ({ courses: [s.fresh], availability: { allowsSelection: false } });
  await s.run();
  s.catalog = () => ({ courses: [course({ rwh: 'other' })], availability: {}, more: true });
  const before = s.queries.length;
  await s.run();
  assert.equal(s.queries.length - before, 10);
  assert.equal(s.confirmations + s.writes.length + s.list.receipts.length, 0);
});

test('cancel, leave and reenter before confirmation never dispatch; one explicit confirmation uses the new ID', async () => {
  const s = await scenario();
  s.catalog = page => ({ courses: page === 1 ? [course({ rwh: 'other' })] : [s.fresh], availability: {}, more: page === 1 });
  await s.run(async () => { await s.run(); return false; });
  assert.deepEqual(s.queries, [1, 2].map(page => ({ page, keyword: row.kcdm, pool: 'pool' })));
  assert.equal(s.confirmations, 1);
  await s.run(() => { s.visible = false; return true; });
  await s.run();
  assert.equal(s.confirmations, 2);
  assert.equal(s.writes.length + s.list.receipts.length, 0);
  s.visible = true;
  await s.run(item => item.selectionRequestID === 'PRIVATE-fresh');
  assert.equal(s.writes.length, 1);
  assert.equal(s.writes[0].get('p_id'), 'PRIVATE-fresh');
});

test('changing the preferred session after confirmation blocks delivery without retry', async () => {
  for (const next of [account('fixture-B'), Object.assign(account(), { sessionGeneration: 4 })]) {
    const s = await scenario();
    await s.run(() => { s.preferred = next; return true; });
    assert.equal(s.confirmations, 1);
    assert.equal(s.writes.length + s.reads, 0);
    assert.equal(s.list.pending(row.rwh), false);
    assert.equal(s.list.receipts[0]?.status, 'blocked');
  }
});

test('in-place session or semester changes invalidate the confirmation before even creating a receipt', async () => {
  for (const mutate of [s => s.user.sessionGeneration++, s => s.user.stuId = 'fixture-B',
    s => s.user.setStudentType('2'), s => s.user.campus = EasCampus.WEIHAI, s => s.user.demoMode = true,
    s => s.semester.yearCode = '2027-2028', s => s.semester.termCode = '1']) {
    const s = await scenario();
    await s.run(() => { mutate(s); return true; });
    assert.equal(s.confirmations, 1);
    assert.equal(s.list.receipts.length + s.writes.length, 0);
  }
});

test('swapping just the Shenzhen selection term or the live request ID invalidates the displayed confirmation', async () => {
  for (const mutate of [s => s.semester.selectionCode = '2026-2027-1', s => s.fresh.selectionRequestID = 'other']) {
    const s = await scenario();
    assert.ok(s.semester instanceof ShenzhenWebTerm);
    assert.equal(s.semester.selectionCode, '2026-2027-2');
    await s.run(() => { mutate(s); return true; });
    assert.equal(s.confirmations, 1);
    assert.equal(s.list.receipts.length + s.writes.length, 0);
  }
});

test('removing a saved class while the dialog is open makes confirmation invalid', async () => {
  const s = await scenario();
  await assert.rejects(s.run(async fresh => {
    await s.list.toggle(fresh);
    return true;
  }), /教学班已变化/);
  assert.equal(s.list.receipts.length + s.writes.length, 0);
});

test('acceptance alone remains pending through restart and normal refresh until that exact task is selected', async () => {
  const s = await scenario();
  s.selected = [course({ rwh: 'other' })];
  const result = await s.run();
  assert.equal(result.updated, true);
  assert.equal(result.pools.length, 1);
  assert.equal(s.list.receipts[0].status, 'accepted');
  assert.match(receiptTitle('accepted'), /待核对/);
  await s.run();
  assert.equal(s.confirmations, 1);
  const restored = await open(s.store);
  assert.equal(restored.pending(row.rwh), true);
  await s.client.refresh(s.active);
  assert.equal(s.list.pending(row.rwh), true);
  s.selected = [planCourseCopy(course())];
  await s.client.refresh(s.active, row.rwh);
  assert.equal(s.list.courses.length, 0);
  assert.equal((await open(s.store)).receipts[0].status, 'verified');
  assert.equal(s.writes.length, 1);
});

test('confirmed business rejection leaves the list intact and requires another confirmation before retry', async () => {
  const s = await scenario();
  s.outcome = reply({ jg: '-1', message: '容量已满' });
  const result = await s.run();
  assert.equal(result.message, '容量已满');
  assert.equal(s.reads, 0);
  assert.equal(s.list.courses.length, 1);
  assert.equal((await open(s.store)).receipts[0].status, 'rejected');
  assert.equal(s.writes.length, 1);
  s.outcome = reply({ jg: '1' });
  s.selected = [planCourseCopy(course())];
  await s.run();
  assert.equal(s.confirmations, 2);
  assert.deepEqual(s.list.receipts.map(item => item.status), ['verified', 'rejected']);
});

test('unknown delivery and failed refresh stay pending; only explicit review can release a still missing task', async () => {
  const s = await scenario();
  s.outcome = reply({ message: '操作成功' });
  s.readError = true;
  const result = await s.run();
  assert.equal(result.updated, false);
  assert.equal((await open(s.store)).receipts[0].status, 'unknown');
  await assert.rejects(s.client.refresh(s.active, row.rwh));
  s.readError = false;
  await s.client.refresh(() => false, row.rwh);
  await s.client.refresh(s.active, 'other');
  await s.run();
  assert.equal(s.writes.length, 1);
  assert.equal(s.list.pending(row.rwh), true);
  await s.client.refresh(s.active, row.rwh);
  assert.equal((await open(s.store)).receipts[0].status, 'checked');
  assert.equal(s.list.pending(row.rwh), false);
  assert.equal(s.list.courses.length, 1);
});

test('pending marker exists before dispatch; a transport interruption or backgrounding cannot cause automatic resubmission', async () => {
  const s = await scenario();
  let marker;
  s.dispatched = async () => {
    marker = (await open(s.store)).receipts[0]?.status;
    s.visible = false;
    throw new Error('connection lost');
  };
  await s.run();
  assert.equal(marker, 'unknown');
  assert.equal(s.reads, 0);
  assert.equal((await open(s.store)).pending(row.rwh), true);
  s.visible = true;
  await s.run();
  assert.equal(s.writes.length, 1);
});

test('catalog and confirmation exceptions release the in-flight lock without submitting', async () => {
  const s = await scenario();
  s.catalog = () => { throw new Error('offline'); };
  await assert.rejects(s.run());
  s.catalog = undefined;
  await assert.rejects(s.run(() => { throw new Error('dialog'); }));
  assert.equal(s.writes.length + s.list.receipts.length, 0);
  await s.run();
  assert.equal(s.writes.length, 1);
});

test('storage errors before dispatch prevent all writes; failure after dispatch preserves an unresolved receipt', async () => {
  for (const action of ['put', 'flush']) {
    const s = await scenario();
    s.store.fail = action;
    await assert.rejects(s.run(), /无法保存选课清单/);
    assert.equal(s.writes.length, 0);
  }
  const s = await scenario();
  s.dispatched = () => { s.store.fail = 'put'; };
  await assert.rejects(s.run(), /无法保存选课清单/);
  assert.equal(s.list.pending(row.rwh), true);
  assert.equal((await open(s.store)).receipts[0].status, 'unknown');
  await s.run();
  assert.equal(s.writes.length, 1);
});

test('failed account switch clears old in-memory rows, receipts and writable state while leaving disk intact', async () => {
  const s = await scenario();
  await s.run();
  const persisted = JSON.stringify([...s.store.values]);
  s.store.fail = 'get';
  await assert.rejects(s.list.open(s.store, account('fixture-B'), term()), /无法读取选课清单/);
  assert.deepEqual(s.list.courses, []);
  assert.deepEqual(s.list.receipts, []);
  await assert.rejects(s.list.toggle(course()));
  assert.equal(JSON.stringify([...s.store.values]), persisted);
  await s.list.open(s.store, account(), term());
  assert.equal(s.list.pending(row.rwh), true);
});

test('bad preferences never replace the stored list or restore a previously cached request ID', async () => {
  const s = await scenario();
  const [[key, good]] = s.store.values;
  const invalidStatus = { key: row.rwh, name: row.kcmc, section: '01', time: 1000, status: 'invalid', message: '' };
  for (const corrupted of [['bad-version'], ['v1', 'C{'], ['v1', 'C{}'], ['v1', 'R{}'], ['v1', 'other'],
    ['v1', 'R' + JSON.stringify(invalidStatus)]]) {
    s.store.values.set(key, corrupted);
    await assert.rejects(open(s.store), /无法读取/);
    assert.deepEqual(s.store.values.get(key), corrupted);
  }
  const stale = JSON.parse(good[1].slice(1));
  stale.selectionRequestID = 'PRIVATE-stale';
  const receipt = { ...invalidStatus, status: 'rejected', selectionRequestID: 'PRIVATE-stale' };
  s.store.values.set(key, ['v1', 'C' + JSON.stringify(stale), 'R' + JSON.stringify(receipt)]);
  const list = await open(s.store);
  assert.ok(!list.courses[0].selectionRequestID);
  await list.toggle(course({ rwh: 'extra' }));
  assert.doesNotMatch(JSON.stringify([...s.store.values]), /selectionRequestID|PRIVATE-/);
});

test('receipt trimming never discards unresolved attempts, and reviewing one does not release others', async () => {
  const s = await scenario();
  await s.list.start(s.fresh);
  const extra = course({ rwh: 'extra' });
  await s.list.toggle(extra);
  for (let i = 0; i < 101; i++) {
    await s.list.finish(await s.list.start(extra), 'rejected', '容量已满');
  }
  await s.list.start(extra);
  const restored = await open(s.store);
  assert.equal(restored.receipts.length, 101);
  assert.equal(restored.pending(row.rwh), true);
  assert.equal(restored.pending('extra'), true);
  await restored.reconcile([], 'extra');
  assert.equal(restored.pending(row.rwh), true);
  assert.equal(restored.pending('extra'), false);
});

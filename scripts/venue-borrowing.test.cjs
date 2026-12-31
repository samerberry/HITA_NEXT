const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const source = name => fs.readFileSync(path.join(root, name + '.ets'), 'utf8');
const binaries = new Map();
function compile(name, modules) {
  if (!binaries.has(name)) {
    const code = ts.transpileModule(source('feature/venue/' + name), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    binaries.set(name, new Function('require', 'exports', code));
  }
  const output = {};
  binaries.get(name)(key => {
    assert.ok(modules[key], 'Unexpected dependency ' + key);
    return modules[key];
  }, output);
  return output;
}
const { VenueSlot, VenueData, venueDate } = compile('VenueData', {});
const campus = { SHENZHEN: 'SHENZHEN', WEIHAI: 'WEIHAI', BENBU: 'BENBU' };
const direct = 'https://jw.hitsz.edu.cn';
const gateway = 'https://jw-hitsz-edu-cn.hitsz.edu.cn';
const term = { yearCode: '2026', termCode: '1', isCurrent: true };
const slotPath = '/component/queryZcByRiQiAndXqj';
const roomPath = '/component/queryDiDian';
const submitPath = '/cdjy/addChangDiJieYongShenQing/1';
const user = { yhdm: 'example', xm: '示例', bmdm: 'D', bmmc: '测试学院', lxdh: '13000000000' };
const mask = '001'.padEnd(34, '0');
function setup() {
  const calls = [];
  const reply = {
    '/cdjy/fhz': { content: { jsdm: '01' } },
    '/user/me': { data: user },
    '/cdjy/queryKgzt': { content: { KGZT: 1 } },
    '/sgpk/queryKbjg': [{ xj: '2' }, { XJ: '1', KSSJ: '08:30', JSSJ: '09:20' }],
    '/component/queryJxrlKsJsRq': [{ KSRQ: '2026-09-01', JSRQ: '2027-01-01' }],
    [slotPath]: { content: [mask] },
    [roomPath]: { content: { list: [] } },
    '/cdjy/yzkg': { code: 200, content: true },
    [submitPath]: { code: 200 }
  };
  class FakeClient {
    async request(session, config, route, options) {
      assert.ok(route in reply, 'Unexpected endpoint ' + route);
      calls.push({ route, options, fields: new URLSearchParams(options.body) });
      const item = reply[route];
      const obj = typeof item === 'function' ? await item(calls.at(-1).fields) : item;
      return { statusCode: 200, body: typeof obj === 'string' ? obj : JSON.stringify(obj) };
    }
  }
  class Provider {
    async getShenzhenTeachingTerms() { return [term]; }
  }
  const api = compile('VenueService', {
    './VenueData': compile('VenueData', {}),
    '../eas/EasSession': { EasCampus: campus },
    '../eas/EasApiClient': {
      EasApiClient: FakeClient, EasApiClientOptions: class { extraHeaders = new Map(); }, EasHttpMethod: { POST: 'POST' }
    },
    '../eas/webLogin/EasWebLoginConfig': {
      EasCampusUrls: { SHENZHEN_DIRECT_BASE: direct }, easWebLoginConfigFor: () => ({}),
      shenzhenTeachingBase: url => [gateway, direct].includes(url) ? url : ''
    },
    '../eas/EasDataProvider': { EasDataProvider: Provider }
  });
  const account = { campus: campus.SHENZHEN, webBaseUrl: gateway, stuId: user.yhdm, getStudentType: () => '1' };
  const service = new api.VenueService(account);
  const slot = new VenueSlot(term.yearCode, term.termCode, venueDate(3), 3, 4);
  slot.week = mask;
  return { ...api, account, calls, reply, service, slot };
}

async function validDraft(service) {
  const draft = await service.draft();
  draft.count = '15';
  draft.reason = '示例活动';
  draft.reviewer = { code: 'T', name: '审核人' };
  return draft;
}

test('the home empty-classroom sheet links to venues, except when choosing a shared study room', () => {
  const empty = source('pages/EmptyClassroomPage');
  assert.match(source('pages/Home'), /EmptyClassroomPage\(\{ presentedAsSheet: true, onClose:/);
  assert.match(source('feature/friends/FriendTimetablePanel'), /EmptyClassroomPage\(\{ presentedAsSheet: true, target:/);
  const header = empty.slice(empty.indexOf('ImmersiveHeader({'), empty.indexOf("accessibilityText('刷新空教室')"));
  assert.match(header, /if \(!this\.target\) \{\s*HeaderActionButton\(\{ label: '场地借用'/);
  assert.match(header, /if \(this\.presentedAsSheet\) this\.onClose\(\);\s*ui\.getRouter\(\)\.pushUrl\(\{ url: 'pages\/VenueBorrowingPage'/);
  const { VenueService, venuePortal, account } = setup();
  assert.equal(venuePortal(campus.BENBU), 'https://booking.hit.edu.cn/');
  assert.equal(venuePortal(campus.WEIHAI), 'https://space.hit.edu.cn/cdyygl');
  assert.equal(venuePortal(campus.SHENZHEN, gateway), gateway + '/cdjy/query/1/sq');
  assert.equal(venuePortal(campus.SHENZHEN, 'https://other.invalid'), direct + '/cdjy/query/1/sq');
  for (const patch of [{ demoMode: true }, { campus: campus.BENBU }, { campus: campus.WEIHAI }, { stuId: '' }]) {
    assert.throws(() => new VenueService({ ...account, ...patch }), /登录/);
  }
});

test('teaching calendar uses teaching term, sorts sections, enforces bounds and requires an explicit open flag', async () => {
  const { service, reply, calls } = setup();
  assert.deepEqual(await service.terms(), [term]);
  const calendar = await service.calendar(term);
  assert.equal(calendar.open, true);
  assert.equal(calendar.includes('2026-09-01'), true);
  assert.equal(calendar.includes('2027-01-02'), false);
  assert.equal(calendar.periods[0].start, '08:30');
  // Scalar content is used in the web-session fixtures in HITACampusKit.
  assert.equal(VenueData.role(VenueData.unwrap('{"content":"02"}')), '02');
  reply['/cdjy/queryKgzt'] = { code: 200, content: '1' };
  assert.equal((await service.calendar(term)).open, true);
  reply['/cdjy/queryKgzt'] = { code: 200, content: '0' };
  assert.equal((await service.calendar(term)).open, false);
  reply['/cdjy/queryKgzt'] = {};
  assert.equal((await service.calendar(term)).open, false);
  assert.ok(calls.every(c => c.options.shenzhenReadOnly && !c.options.useCache));
  assert.ok(calls.every(c => c.options.extraHeaders.get('Referer') === gateway + '/cdjy/query/1/sq'));
});

test('a single date must resolve to exactly one school week before requesting rooms', async () => {
  assert.equal(VenueData.week({ ZC: '001' }), mask);
  assert.equal(VenueData.week('001'), mask);
  for (const date of ['2026-02-30', 'not a date']) {
    assert.throws(() => new VenueSlot('2026', '1', date, 1, 2).weekday(), /日期/);
  }
  const { service, reply, calls, slot } = setup();
  for (const invalid of [[], '000', '0011', 'corrupt', '1'.repeat(35)]) {
    reply[slotPath] = { content: invalid };
    await assert.rejects(service.search(slot, () => true), /教学周/);
  }
  assert.ok(calls.every(c => c.route === slotPath));
});

test('query follows iOS web form, deduplicates pages and excludes closed or incompatible rooms', async () => {
  const { service, reply, calls, slot } = setup();
  slot.date = '2026-12-27';
  const item = { dm: 'T1', mc: 'T101', jxlmc: '一教', lbmc: '普通教室', zws: '40', sfdmt: 1, kxzc: mask };
  reply[roomPath] = args => ({ data: { pages: 2, list: args.get('pageNum') === '1' ?
    [item, { dm: 'T2', kgzt: 0 }, { dm: 'T3', kxzc: '010' }] : [item, { cddm: 'A', cdmc: 'A102' }] } });
  const result = await service.search(slot, () => true);
  assert.deepEqual(result.rooms.map(r => r.code), ['T1', 'A']);
  assert.equal(calls[0].fields.get('xqjList'), '[7]');
  const form = calls[1].fields;
  assert.equal(form.get('sysj[0][zc]'), mask);
  assert.equal(form.get('sysj[0][xqj]'), '7');
  assert.equal(form.get('sysj[0][ksjc]'), '3');
  assert.equal(form.get('sysj[0][jsjc]'), '4');
  assert.equal(form.get('enabled_cdsjkg'), '1');
  assert.equal(form.get('jsrq'), slot.date);
  assert.equal(form.get('ksrq'), slot.date);
  assert.ok(result.rooms[0].matches('一教', '普通教室', 40, true, ' t10 '));
  assert.ok(!result.rooms[0].matches('一教', '', 41, false, ''));
  assert.ok(!result.rooms[1].matches('', '', 0, true, ''));
  assert.ok(!result.rooms[1].matches('一教', '', 0, false, ''));
  assert.ok(!result.rooms[1].matches('', '普通教室', 0, false, ''));
  assert.ok(calls.every(c => c.options.shenzhenReadOnly));
});

test('failure and stale queries do not return borrowed or guessed data', async () => {
  const { service, reply, calls, slot } = setup();
  await service.search(slot, () => false);
  assert.equal(calls.length, 1);
  reply[roomPath] = { code: 403, content: { list: [] } };
  await assert.rejects(service.search(slot, () => true), /无权/);
  reply[roomPath] = { code: 200, content: {} };
  await assert.rejects(service.search(slot, () => true), /列表/);
  reply[roomPath] = '<html>login</html>';
  await assert.rejects(service.search(slot, () => true));
});

test('reviewer search reads only permitted fields, matches the account and validates required inputs', async () => {
  const { service, reply, calls, slot } = setup();
  reply['/component/queryTeacher'] = { list: [{ zgh: 'T', xm: '示例', glyxmc: '学院', dzyx: 'private', lxdh: 'private' }] };
  reply['/component/queryYuanXi'] = { content: { list: [{ yxdm: 'X', yxmc: '单位' }] } };
  assert.deepEqual(await service.lookup(' ', true), []);
  const teachers = await service.lookup('A&B', true);
  assert.equal(calls[0].fields.get('key'), 'A&B');
  assert.equal(teachers[0].code, 'T');
  assert.ok(!JSON.stringify(teachers).includes('private'));
  assert.equal((await service.lookup('单位', false))[0].code, 'X');
  const draft = await validDraft(service);
  draft.reviewer.code = '';
  assert.throws(() => draft.payload(slot, true), /审核教师/);
  draft.reason = ' ';
  assert.throws(() => draft.payload(slot, false), /原因/);
  reply['/user/me'] = { ...user, yhdm: 'other' };
  await assert.rejects(service.draft(), /申请人/);
  assert.ok(calls.every(c => c.route !== submitPath));
});

test('explicit confirmation posts one unassigned application with no conflict override or transport retry', async () => {
  const { service, calls, slot, VenueOutcome } = setup();
  const draft = await validDraft(service);
  const pending = service.submit(draft, slot, () => true);
  await assert.rejects(service.submit(draft, slot, () => true), /重复/);
  assert.equal(await pending, VenueOutcome.SUBMITTED);
  const writes = calls.filter(c => !c.options.shenzhenReadOnly);
  assert.equal(writes.length, 1);
  assert.equal(writes[0].route, submitPath);
  assert.equal(writes[0].options.followRedirects, false);
  const body = JSON.parse(writes[0].options.body);
  assert.equal(body.sqr, user.xm);
  assert.equal(body.syrzgh, user.yhdm);
  assert.equal(body.shjs, 'T');
  assert.equal(body.syrdwdm, 'D');
  assert.equal(body.hlddct, false);
  assert.equal(body.cdjymxlist.length, 1);
  const detail = body.cdjymxlist[0];
  assert.equal(detail.hlddct, false);
  assert.equal(detail.cddm, '');
  assert.equal(detail.qsjsz, '3');
  assert.equal(detail.zc, mask);
  assert.equal(detail.rs, 15);
  const page = source('feature/venue/VenueApplication');
  assert.match(page, /showAlertDialog\([\s\S]*?value: '确认提交'[\s\S]*?this\.send\(\)/);
  assert.equal(page.match(/this\.send\(\)/g).length, 1);
});

test('closing, a changed week, blocked applications or an account change cancel before writing', async () => {
  for (const reason of ['closed', 'week', 'gate', 'user']) {
    const { service, reply, calls, slot } = setup();
    const draft = await validDraft(service);
    if (reason === 'week') reply[slotPath] = ['01'];
    if (reason === 'gate') reply['/cdjy/yzkg'] = { kgzt: 0 };
    if (reason === 'user') reply['/user/me'] = { ...user, yhdm: 'other' };
    let active = true;
    await assert.rejects(service.submit(draft, slot, () => {
      const current = active;
      if (reason === 'closed') active = false;
      return current;
    }));
    assert.ok(calls.every(c => c.route !== submitPath));
  }
});

test('ambiguous response, timeout, rejection and conflict never trigger replay or claim success', async () => {
  for (const [response, expected] of [
    ['', 'UNKNOWN'], [{}, 'UNKNOWN'], [() => { throw new Error('timeout'); }, 'UNKNOWN'],
    [{ code: 100500 }, 'CONFLICT'], [{ code: 500 }, 'REJECTED'], [{ code: 200, success: false }, 'REJECTED']
  ]) {
    const { service, reply, calls, slot, VenueOutcome } = setup();
    reply[submitPath] = response;
    assert.equal(await service.submit(await validDraft(service), slot, () => true), VenueOutcome[expected]);
    assert.equal(calls.filter(c => c.route === submitPath).length, 1);
  }
});

test('application list uses server status and assigned rooms rather than inventing approval', () => {
  const records = VenueData.records({ list: [{ id: 1, yshjdztxsmc: '待审核', xuhs: [{ ksrq: '2026-10-10',
    sjs: [{ ksjc: 1, jsjc: 2 }], cds: [{ cdmc: 'A101' }], jyyy: '示例活动' }] }, { id: 2 }] });
  assert.equal(records[0].purpose, '示例活动');
  assert.equal(records[0].status, '待审核');
  assert.match(records[0].time, /第1–2节 A101/);
  assert.equal(records[1].status, '状态待核对');
});

test('a missing application detail can only be hydrated from the same record of the same term', async () => {
  const { service, reply } = setup();
  reply['/cdjy/queryChangDiJieYong/1'] = form => {
    assert.equal(form.get('xn'), term.yearCode);
    assert.equal(form.get('xq'), term.termCode);
    assert.equal(form.get('myorder'), 'hlntnODrjkXdrJDVt1/EOA==');
    return { list: form.get('shzt') === 'A' ? [{ id: 1, yshjdztxsmc: '待审核' }, { id: 2 }] :
      [{ id: 3, xuhs: [{ cdmc: '错误教室' }] }, { id: 1, xuhs: [{ cdmc: 'A101' }] }] };
  };
  const records = await service.records(term);
  assert.equal(records[0].time, 'A101');
  assert.equal(records[0].status, '待审核');
  assert.equal(records[1].time, '');
});

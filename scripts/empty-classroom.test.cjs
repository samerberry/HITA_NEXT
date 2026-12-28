const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
function load(file, mocks = {}, cache = new Map()) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file).exports;
  let source = fs.readFileSync(file, 'utf8');
  if (file.endsWith('EmptyClassroomPage.ets')) {
    source = source.slice(0, source.indexOf('\n  build()')) + '\n}';
    source = source.replace(/^@(Entry|Component)\r?\n/gm, '')
      .replace(/@(State|Prop|StorageProp)(\([^)]*\))?\s+/g, '')
      .replace(/(?:export\s+)?struct EmptyClassroomPage/, 'export class EmptyClassroomPage');
  }
  const mod = { exports: {} };
  cache.set(file, mod);
  const req = name => {
    if (name in mocks) return mocks[name];
    if (name.startsWith('@kit.')) return {};
    if (name.includes('/common/components/') || name.includes('/common/theme/')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(file), name + '.ets'), mocks, cache);
  };
  const js = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', js)(req, mod, mod.exports);
  return mod.exports;
}
global.$r = name => name;
const { EmptyClassroomDisplay: display } = load('feature/eas/classroom/EmptyClassroomDisplay.ets');
const { EmptyClassroomCache: Cache } = load('feature/eas/classroom/EmptyClassroomCache.ets');
const { EasTimePeriodInDay: Period } = load('common/model/timetable/TimetableModels.ets');
const modules = new Map();
const { EmptyClassroomData: data, ClassroomBuilding, ClassroomRoom, ClassroomAvailability: A } =
  load('feature/eas/classroom/EmptyClassroomData.ets', {}, modules);
const { EmptyClassroomService: Service } = load('feature/eas/classroom/EmptyClassroomService.ets', {}, modules);
const { EasCampus: C, EasSession } = load('feature/eas/EasSession.ets', {}, modules);
const { EasTermItem } = load('feature/eas/model/EasModels.ets', {}, modules);
const { DemoAccount } = load('feature/eas/demo/DemoAccount.ets', {}, modules);
function session(campus = C.SHENZHEN) {
  const s = new EasSession();
  s.campus = campus;
  s.webCookies.set('SESSION', 'fixture-not-a-real-cookie');
  s.webBaseUrl = 'https://jw-hitsz-edu-cn.hitsz.edu.cn';
  return s;
}
const term = () => Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '1' });
const building = (id = '01', area = '') => Object.assign(new ClassroomBuilding(), { id, area, name: '教学楼' });
const roomBody = JSON.stringify({ content: { list: [{ DM: 'a1', MC: 'A-101', ZWS: '80' }], total: 1 } });
const json = value => JSON.stringify(value);
const response = (body, statusCode = 200) => ({ body: typeof body === 'string' ? body : json(body), statusCode });
function legacy(cells = new Map(), name = '正心101') {
  return '<table class="dataTable"><tr><th>教室名称</th><th>人数</th></tr><tr><td>' + name +
    '</td><td>80人</td>' + Array.from({ length: 42 }, (_, i) => '<td>' + (cells.get(i) ?? '&nbsp;') + '</td>').join('') +
    '</tr></table>';
}

test('demo classroom service stays offline and only includes rooms observed in the supplied recording', async () => {
  const api = { request: async () => { assert.fail('demo must not contact the school'); } };
  const service = new Service(api);
  const s = DemoAccount.createSession();
  assert.equal(s.webCookies.size, 0);
  const buildings = await service.getBuildings(s);
  assert.equal(buildings.length, 23);
  const expected = new Map([
    ['A楼', ['A103', 'A109', 'A405', 'A416']], ['G楼', ['G707']],
    ['经管楼', ['M701', 'M702', 'M802', 'M806', 'M807', 'M808']],
    ['教学楼II', ['T2304', 'T2306', 'T2307', 'T2309', 'T2313', 'T2407', 'T2803']],
    ['教学楼III', ['T3201', 'T3202', 'T3401', 'T3402', 'T3501', 'T3502']],
    ['教学楼IV', ['T4402']],
    ['教学楼V', ['T5204', 'T5205', 'T5206', 'T5304', 'T5305', 'T5306', 'T5404', 'T5405',
      'T5406', 'T5503', 'T5505', 'T5506', 'T5507', 'T5603', 'T5605', 'T5606']],
    ['教学楼VI', ['T6401', 'T6404', 'T6405', 'T6406']],
    ['主楼', ['H301', 'H302', 'H303', 'H304', 'H307', 'H308', 'H311', 'H312', 'H313',
      'H401', 'H402', 'H403', 'H404', 'H407', 'H408', 'H411', 'H412', 'H413',
      'H501', 'H502', 'H503', 'H504', 'H507', 'H508', 'H509', 'H512', 'H513']]
  ]);
  for (const b of buildings) {
    const rooms = await service.query(s, term(), b, 1);
    assert.deepEqual(rooms.map(r => r.name), expected.get(b.name) ?? []);
    assert.deepEqual(await service.query(s, term(), b, 1), rooms, 'refresh must be deterministic');
    for (const r of rooms) {
      assert.equal(r.periodCount, 12, 'align with the demo ICS bell schedule');
      assert.ok(r.occupied.length > 0);
      assert.ok(r.occupied.every(slot => slot.day >= 1 && slot.day <= 5 && slot.period >= 1 && slot.period <= 10));
      assert.equal(data.availability(r, 7, 1, 2), A.FREE);
      assert.equal(data.availability(r, r.occupied[0].day, r.occupied[0].period, r.occupied[0].period), A.OCCUPIED);
    }
  }
  assert.deepEqual(await service.query(s, term(), building('unseen'), 1), []);
  assert.deepEqual(await service.query(s, Object.assign(term(), { termCode: '2' }), buildings[0], 1), []);
  await assert.rejects(service.query(s, term(), buildings[0], 0), e => e.kind === 'INPUT');
  const changed = await service.query(s, term(), buildings[0], 2);
  assert.notDeepEqual(changed[0].occupied, (await service.query(s, term(), buildings[0], 1))[0].occupied);
  for (const campus of [C.BENBU, C.WEIHAI]) {
    const local = DemoAccount.createSession(campus);
    assert.deepEqual(await service.getBuildings(local), buildings);
    assert.deepEqual(await service.query(local, term(), buildings[0], 2), changed);
  }
  const signedOut = Object.assign(new EasSession(), { campus: C.BENBU });
  await assert.rejects(service.getBuildings(signedOut), e => e.kind === 'AUTH');
});

test('demo classroom cache cannot overlap a real session using the same student number', () => {
  const demo = DemoAccount.createSession();
  const real = session(); real.username = demo.username; real.stuId = demo.stuId;
  assert.notEqual(Cache.key(demo, term(), building(), 1), Cache.key(real, term(), building(), 1));
});

test('building identifiers preserve leading zeroes and areas; accepted response wrappers include empty arrays', () => {
  for (const body of [[{ DM: '001', MC: 'A楼' }], { data: { list: [{ dm: '001', mc: 'A楼' }] } }]) {
    const [b] = data.parseBuildings(json(body), '01');
    assert.equal(b.id, '001');
    assert.equal(b.key(), '01/001');
    assert.equal(b.name, 'A楼');
  }
  assert.deepEqual(data.parseBuildings('{"data":{"list":[]}}'), []);
});

test('malformed, error and unrecognized JSON are failures, never empty success', () => {
  for (const body of ['<html>login</html>', '{}', 'null', '1', '{"code":500,"data":[]}',
    '{"success":false,"list":[]}', '[null]', '[1]', '[{}]']) {
    assert.throws(() => data.parseBuildings(body));
  }
  assert.throws(() => data.parseBuildings('{"code":401,"list":[]}'), e => e.kind === 'AUTH');
});

test('Shenzhen room and occupancy responses join by ID, including borrowing flags and mixed key case', () => {
  const page = data.parseShenzhenRooms(roomBody);
  assert.equal(page.total, 1);
  assert.equal(page.rooms[0].capacity, 80);
  data.applyShenzhenOccupancy(page.rooms, json({ rows: [
    { CDDM: 'a1', XQJ: 2, XJ: 3, PKBJ: '1' },
    { cddm: 'a1', xqj: '2', xj: '4', pkbj: '0', jybj: '是' },
    { CDDM: 'a1', XQJ: 2, XJ: 5, PKBJ: false, JYBJ: '否', PKJYBJ: '0' },
    { CDDM: 'a1', XQJ: 2, XJ: 3, PKBJ: '1' }
  ] }));
  const r = page.rooms[0];
  assert.equal(r.occupied.length, 2);
  assert.equal(data.availability(r, 2, 2, 4), A.OCCUPIED);
  assert.equal(data.availability(r, 2, 5, 6), A.FREE);
  assert.equal(data.availability(r, 1, 3, 4), A.FREE);
});

test('incomplete or invalid occupancy cannot manufacture availability', () => {
  const rooms = data.parseShenzhenRooms(roomBody).rooms;
  for (const body of ['{}', '<html/>', json([{ CDDM: 'a1', XQJ: 2, XJ: 3 }]),
    json([{ CDDM: 'a1', XQJ: 8, XJ: 3, PKBJ: 1 }]), json([{ CDDM: 'a1', XQJ: 2, XJ: 17, PKBJ: 1 }])]) {
    assert.throws(() => data.applyShenzhenOccupancy(rooms, body));
  }
  data.applyShenzhenOccupancy(rooms, '[]');
  assert.equal(data.availability(rooms[0], 7, 15, 16), A.FREE);
});

test('legacy six blocks map to the correct days and BOTH periods, including Sunday evening', () => {
  const occupied = '<div class="kjs_icon kjs_icon01"></div>';
  const [r] = data.parseLegacyRooms(legacy(new Map([[0, occupied], [6, occupied], [41, occupied]])));
  assert.equal(r.capacity, 80);
  for (const [d, s, e] of [[1, 1, 2], [2, 1, 2], [7, 11, 12]]) {
    assert.equal(data.availability(r, d, s, e), A.OCCUPIED);
  }
  assert.equal(data.availability(r, 1, 3, 12), A.FREE);
  assert.equal(data.availability(r, 7, 9, 10), A.FREE);
});

test('legacy metadata column counts vary; HTML spaces are free but unexplained text is unknown', () => {
  const html = legacy(new Map([[0, '&amp;nbsp;'], [1, '待确认']])).replace('<td>80人</td>', '');
  const [r] = data.parseLegacyRooms(html);
  assert.equal(r.capacity, 0);
  assert.equal(data.availability(r, 1, 1, 2), A.FREE);
  assert.equal(data.availability(r, 1, 3, 4), A.UNKNOWN);


});

test('legacy parser distinguishes explicit empty results from malformed tables/login/partial rows', () => {
  assert.deepEqual(data.parseLegacyRooms('<table class="dataTable"><tr><td colspan="44">暂无数据</td></tr></table>'), []);
  for (const html of ['<html>login</html>', '<table class="dataTable"></table>',
    '<table class="dataTable"><tr><td>A101</td><td>broken</td></tr></table>',
    legacy().replace('<td>&nbsp;</td>', '')]) {
    assert.throws(() => data.parseLegacyRooms(html));
  }
});

test('legacy parser selects the widest data table and excludes unknown icon states from availability', () => {
  const unrelated = '<table class="dataTable"><tr><td>导航</td><td>链接</td></tr></table>';
  const [r] = data.parseLegacyRooms(unrelated + legacy(new Map([[0, '<i class="kjs_icon03"></i>']])));
  assert.equal(r.name, '正心101');
  assert.equal(data.availability(r, 1, 1, 2), A.UNKNOWN);
  assert.equal(data.availability(r, 1, 3, 4), A.FREE);
});

test('Shenzhen queries both responses with the exact one-hot week mask and selected building', async () => {
  const calls = [];
  const api = { request: async (s, c, p, o) => {
    calls.push({ s, p, form: new URLSearchParams(o.body), headers: o.extraHeaders });
    return response(p.includes('left') ? roomBody : []);
  } };
  const rooms = await new Service(api).query(session(), term(), building('001'), 34);
  assert.equal(rooms.length, 1);
  assert.equal(calls.length, 2);
  assert.equal(calls[0].form.get('zc'), '0'.repeat(33) + '1');
  assert.equal(calls[0].form.get('jxl'), '001');
  assert.equal(calls[0].form.get('pxn'), '2026-2027');
  assert.equal(calls[1].form.has('pageNum'), false);
  assert.equal(calls[1].headers.get('Referer'), 'https://jw-hitsz-edu-cn.hitsz.edu.cn/cdkb/querycdzy');
  assert.equal(calls[1].headers.get('RoleCode'), '01');
});

test('Shenzhen pagination follows reported totals and rejects repeated/incomplete pages', async () => {
  const run = async repeated => {
    const api = { request: async (s, c, p, o) => {
      if (p.includes('right')) return response([]);
      const n = new URLSearchParams(o.body).get('pageNum');
      return response({ total: 2, list: [{ DM: repeated || n === '1' ? 'a' : 'b', MC: 'Room' }] });
    } };
    return new Service(api).query(session(), term(), building(), 1);
  };
  assert.equal((await run(false)).length, 2);
  await assert.rejects(run(true), e => e.kind === 'DATA');
  const api = { request: async () => response({ total: 4, list: [] }) };
  await assert.rejects(new Service(api).query(session(), term(), building(), 1), e => e.kind === 'DATA');
});

test('Shenzhen initializes classroom context before getting real buildings', async () => {
  const paths = [];
  const api = { request: async (s, c, p) => { paths.push(p); return response([{ DM: '001', MC: 'A' }]); } };
  assert.equal((await new Service(api).getBuildings(session()))[0].id, '001');
  assert.deepEqual(paths, ['/pksd/queryxiaoquList', '/pksd/querycdlbList', '/kbfbsz/querydqxnxq', '/pksd/queryjxlList']);
});

test('Benbu merges BOTH areas without confusing duplicate building IDs', async () => {
  const api = { request: async () => response([{ DM: '01', MC: '教学楼' }]) };
  const buildings = await new Service(api).getBuildings(session(C.BENBU));
  assert.deepEqual(buildings.map(b => b.key()), ['1/01', '2/01']);
});

test('Weihai first uses campus 01 and only falls back to 1/2 when it returns an empty list', async () => {
  const areas = [];
  const api = { request: async (s, c, p, o) => {
    const area = new URLSearchParams(o.body).get('id'); areas.push(area);
    return response(area === '01' ? [] : [{ DM: '09', MC: 'M' }]);
  } };
  const buildings = await new Service(api).getBuildings(session(C.WEIHAI));
  assert.deepEqual(areas, ['01', '1', '2']);
  assert.deepEqual(buildings.map(b => b.key()), ['1/09', '2/09']);
});

for (const campus of [C.BENBU, C.WEIHAI]) {
  test(`${campus} query uses Android campus parameters and parses the weekly HTML`, async () => {
    let captured;
    const api = { request: async (s, c, p, o) => { if (p.includes('queryJxl')) return response([]); captured = { p, o }; return response(legacy()); } };
    const rooms = await new Service(api).query(session(campus), term(), building('009', '01'), 3);
    assert.equal(rooms.length, 1);
    const form = new URLSearchParams(captured.o.body);
    assert.equal(form.get('pageXnxq'), '2026-20271');
    assert.equal(form.get('pageZc1'), '3');
    assert.equal(form.get('pageZc2'), '3');
    assert.equal(form.get('pageLhdm'), '009');
    assert.equal(form.get('pageXiaoqu'), campus === C.WEIHAI ? '01' : '');
    if (campus === C.WEIHAI) {
      assert.match(captured.p, /vpn-12-o1-jwts.hitwh.edu.cn/);
      assert.equal(captured.o.extraHeaders.get('Origin'), 'https://webvpn.hitwh.edu.cn');
    }
  });
}

test('Weihai empty-selector fallback never broadens the requested building', async () => {
  const forms = [];
  const api = { request: async (s, c, p, o) => {
    if (p.includes('queryJxl')) return response([]);
    forms.push(new URLSearchParams(o.body));
    return response(forms.length === 1 ? '<table class="dataTable"><tr><td>暂无数据</td></tr></table>' : legacy());
  } };
  assert.equal((await new Service(api).query(session(C.WEIHAI), term(), building('001', '01'), 1)).length, 1);
  assert.deepEqual(forms.map(f => f.get('pageCddm')), ['，', '']);
  assert.deepEqual(forms.map(f => f.get('pageLhdm')), ['001', '001']);
});

test('HTTP, network, auth and invalid data failures are distinguished and never returned as free classrooms', async () => {
  for (const [res, kind] of [[response('', 0), 'NETWORK'], [response('', 500), 'HTTP'],
    [response('', 401), 'AUTH'], [response('<form><input name="password"></form>'), 'AUTH'],
    [response({ code: 403, list: [] }), 'AUTH'], [response('{}'), 'DATA']]) {
    let count = 0;
    const api = { request: async () => { count++; return res; } };
    await assert.rejects(new Service(api).query(session(), term(), building(), 1), e => e.kind === kind);
    assert.equal(count, 1);
  }
  assert.equal(Service.isLoginResponse('<a href="loginCAS">教务</a>'), false);
});

test('input and unsupported sessions fail before making network calls', async () => {
  const api = { request: async () => { assert.fail('should not request'); } };
  for (const week of [0, 35, 1.5]) {
    await assert.rejects(new Service(api).query(session(), term(), building(), week), e => e.kind === 'INPUT');
  }
  const guest = new EasSession();
  await assert.rejects(new Service(api).getBuildings(guest), e => e.kind === 'AUTH');
  const grad = session(C.BENBU); grad.setStudentType('2');
  await assert.rejects(new Service(api).getBuildings(grad), e => e.kind === 'UNSUPPORTED');
});

test('Android classroom chips: occupied now, occupied next, free, unknown, and weekday isolation', () => {
  const r = Object.assign(new ClassroomRoom(), { occupied: [{ day: 1, period: 2 }] });
  assert.equal(display.state(r, 1, 20, true), '被占');
  assert.equal(display.state(r, 1, 15, true), '将占');
  assert.equal(display.state(r, 1, 10, true), '将占');
  assert.equal(display.state(r, 2, 20, true), '空闲');
  assert.equal(display.state(r, 1, 5, true), '空闲');
  assert.equal(display.state(r, 1, 20, false), '未知');
  r.unknown = [{ day: 1, period: 3 }];
  assert.equal(display.state(r, 1, 30, true), '未知');
});

test('Android detail rows follow the supplied bell schedule and day, including paired legacy occupancy', () => {
  const [r] = data.parseLegacyRooms(legacy(new Map([[0, '<i class="kjs_icon01"></i>']])));
  const schedule = [Period.ofHour(8, 0, 8, 50), Period.ofHour(8, 55, 9, 45), Period.ofHour(10, 5, 10, 55)];
  const rows = display.rows(r, 1, schedule);
  assert.deepEqual(rows.map(r => [r.number, r.time, r.state]), [
    [1, '8:00 - 8:50', '占用'], [2, '8:55 - 9:45', '占用'], [3, '10:05 - 10:55', '空']
  ]);
  assert.deepEqual(display.rows(r, 7, schedule).map(r => r.state), ['空', '空', '空']);
});

test('Android term display/current-year filtering and enrollment filtering preserve term codes', () => {
  const terms = [term(), Object.assign(new EasTermItem(), { yearCode: '2025-2026', termCode: '2', isCurrent: true }),
    Object.assign(new EasTermItem(), { yearCode: '2024-2025', termCode: '1' })];
  const now = new Date(2026, 3, 1);
  assert.equal(display.termName(terms[0]), '2026-2027 秋季');
  assert.equal(display.currentYearTerms(terms, now).length, 2);
  assert.deepEqual(display.pickerTerms(terms, '2025级', now).map(t => t.getCode()), ['2025-20262']);
  assert.equal(display.PICKER_WEEKS, 20);
});

function memoryCache() {
  const values = new Map();
  const cache = new Cache();
  cache.store = { get: async (k, d) => values.get(k) ?? d, put: async (k, v) => values.set(k, v),
    delete: async k => values.delete(k), getAll: async () => Object.fromEntries(values), flush: async () => {} };
  return { cache, values };
}

test('cache separates accounts, campuses, buildings and weeks; retains empty results and prunes old data', async () => {
  const { cache, values } = memoryCache();
  const s = session(); s.stuId = 'fixture-user-a';
  const key = Cache.key(s, term(), building(), 1);
  const keys = new Set([key, Cache.key(s, term(), building(), 2), Cache.key(s, term(), building('02'), 1)]);
  s.stuId = 'fixture-user-b'; keys.add(Cache.key(s, term(), building(), 1));
  s.campus = C.BENBU; keys.add(Cache.key(s, term(), building(), 1));
  assert.equal(keys.size, 5);
  values.set('expired', json({ savedAt: Date.now() - Cache.MAX_AGE - 1, rooms: [] }));
  values.set('broken', 'invalid json');
  await cache.write(key, []);
  assert.deepEqual((await cache.read(key)).rooms, []);
  assert.equal(values.has('expired'), false);
  assert.equal(values.has('broken'), false);
  await cache.write(key, data.parseLegacyRooms(legacy()));
  assert.equal((await cache.read(key)).rooms[0].name, '正心101');
});

function deferred() { let resolve; const promise = new Promise(r => { resolve = r; }); return { promise, resolve }; }
function pageWithService(service, mocks = {}) {
  const { EmptyClassroomPage } = load('pages/EmptyClassroomPage.ets', {
    '../feature/eas/classroom/EmptyClassroomService': { EmptyClassroomService: service }, ...mocks
  });
  const page = new EmptyClassroomPage();
  Object.assign(page, { session: session(), terms: [term()], buildings: [building()], loading: false,
    getUIContext: () => ({ getHostContext: () => ({}) }) });
  return page;
}

test('demo classroom week uses its isolated timetable and the demo bell schedule', async () => {
  const codes = [];
  const schedule = [Period.ofHour(8, 0, 8, 45), Period.ofHour(8, 55, 9, 40)];
  const page = pageWithService(class {}, {
    '../common/db/RdbHelper': { RdbHelper: { getInstance: () => ({
      init: async () => {}, getTimetableByEasCode: async code => {
        codes.push(code); return { getWeekNumber: () => 12 };
      }
    }) } },
    '../feature/eas/EasDataProvider': { EasDataProvider: class {
      async getShenzhenScheduleStructure(s) { assert.ok(s.isDemoSession()); return schedule; }
    } }
  });
  page.session = DemoAccount.createSession(C.BENBU);
  page.getUIContext = () => ({ getHostContext: () => ({}) });
  await page.loadTermContext(page.generation);
  assert.deepEqual(codes, ['DEMO:SHENZHEN:2026-20271']);
  assert.equal(page.selectedWeek, 12);
  assert.equal(page.schedule, schedule);
});

test('changing week automatically queries and ignores a late response for the previous week', async () => {
  const pending = deferred(); const calls = [];
  const page = pageWithService(class { query(s, t, b, w) {
    calls.push(w); return w === 1 ? pending.promise : Promise.resolve([Object.assign(new ClassroomRoom(), { id: 'new' })]);
  } });
  const old = page.query();
  await Promise.resolve();
  await page.changeWeek(2);
  pending.resolve([Object.assign(new ClassroomRoom(), { id: 'old' })]);
  await old;
  assert.deepEqual(calls, [1, 2]);
  assert.equal(page.rooms[0].id, 'new');
  assert.equal(page.querying, false);
});

test('building and term selections query automatically; same selection does not query again', async () => {
  const calls = [];
  const page = pageWithService(class { async query(s, t, b, w) { calls.push([t.getCode(), b.id, w]); return []; } });
  page.buildings.push(building('02'));
  page.terms.push(Object.assign(term(), { termCode: '2' }));
  page.loadTermContext = async () => { page.selectedWeek = 4; };
  await page.changeBuilding(1);
  await page.changeBuilding(1);
  await page.changeTerm(1);
  await page.changeWeek(21);
  assert.deepEqual(calls, [['2026-20271', '02', 1], ['2026-20272', '02', 4]]);
});

test('leaving the page prevents late results; an error without cache leaves no rooms', async () => {
  const pending = deferred();
  const page = pageWithService(class { query() { return pending.promise; } });
  const query = page.query(); await Promise.resolve();
  page.onPageHide(); pending.resolve([new ClassroomRoom()]); await query;
  assert.equal(page.rooms.length, 0);
  const failed = pageWithService(class { async query() { throw new Error('network failed'); } });
  failed.rooms = [new ClassroomRoom()];
  await failed.query();
  assert.equal(failed.rooms.length, 0);
  assert.equal(failed.queried, false);
  assert.ok(failed.error.length > 0);
});

test('Android cache-then-network keeps marked cache on failure and replaces it on successful empty results', async () => {
  const { cache } = memoryCache();
  const page = pageWithService(class { async query() { throw new Error('network failed'); } });
  page.cache = cache;
  const key = Cache.key(page.session, page.terms[0], page.buildings[0], 1);
  await cache.write(key, [Object.assign(new ClassroomRoom(), { name: 'A101' })]);
  await page.query();
  assert.equal(page.rooms[0].name, 'A101');
  assert.ok(page.cachedAt > 0);
  const fresh = pageWithService(class { async query() { return []; } }); fresh.cache = cache;
  await fresh.query();
  assert.equal(fresh.rooms.length, 0);
  assert.equal(fresh.cachedAt, 0);
  assert.equal(fresh.queried, true);
});

test('detail opens on today and changes weekday without querying the server', () => {
  const page = pageWithService(class { query() { assert.fail('detail must use weekly data'); } });
  page.schedule = [Period.ofHour(8, 0, 8, 50)];
  page.openDetail(Object.assign(new ClassroomRoom(), { occupied: [{ day: 1, period: 1 }] }));
  assert.equal(page.sheetVisible, true);
  assert.equal(page.detailDay, new Date().getDay() || 7);
  page.selectDay(1); assert.equal(page.detailRows[0].state, '占用');
  page.selectDay(2); assert.equal(page.detailRows[0].state, '空');
});

test('network refresh updates an already open cached detail and preserves its selected weekday', async () => {
  const pending = deferred(); const { cache } = memoryCache();
  const page = pageWithService(class { query() { return pending.promise; } }); page.cache = cache;
  page.schedule = [Period.ofHour(8, 0, 8, 50)];
  const cached = Object.assign(new ClassroomRoom(), { id: 'a', name: 'A101' });
  await cache.write(Cache.key(page.session, page.terms[0], page.buildings[0], 1), [cached]);
  const query = page.query();
  await new Promise(resolve => setImmediate(resolve));
  page.openDetail(page.rooms[0]); page.selectDay(1);
  assert.equal(page.detailRows[0].state, '空');
  pending.resolve([Object.assign(new ClassroomRoom(), { id: 'a', name: 'A101', occupied: [{ day: 1, period: 1 }] })]);
  await query;
  assert.equal(page.detailDay, 1);
  assert.equal(page.detailRows[0].state, '占用');
  assert.equal(page.cachedAt, 0);
});

test('Weihai resolves Android building code variants but never queries all buildings', async () => {
  const forms = [];
  const api = { request: async (s, c, p, o) => {
    const form = new URLSearchParams(o.body);
    if (p.includes('queryJxl')) return response([{ DM: '1', MC: '教学楼' }]);
    forms.push(form);
    return response(form.get('pageXiaoqu') === '1' && form.get('pageLhdm') === '1' ? legacy() :
      '<table class="dataTable"><tr><td>暂无数据</td></tr></table>');
  } };
  assert.equal((await new Service(api).query(session(C.WEIHAI), term(), building('001'), 1)).length, 1);
  assert.ok(forms.some(f => f.get('pageXiaoqu') === '01'));
  assert.ok(forms.some(f => f.get('pageXiaoqu') === '1'));
  assert.ok(forms.every(f => f.get('pageLhdm').length > 0));
});

for (const campus of [C.SHENZHEN, C.BENBU, C.WEIHAI]) {
  test(`${campus} entry uses preferred account and automatically queries current term/first building/local week`, async () => {
    const s = session(campus); const calls = [];
    const current = Object.assign(term(), { isCurrent: true });
    const provider = class { async getAllTerms() { return [Object.assign(term(), { termCode: '2' }), current]; } };
    const page = pageWithService(class {
      static assertSession() {}
      async getBuildings() { return [building('01'), building('02')]; }
      async query(account, t, b, w) { calls.push([account.campus, t.getCode(), b.id, w]); return []; }
    }, {
      '../feature/eas/EasDataProvider': { EasDataProvider: provider },
      '../feature/eas/EasSessionStore': { EasSessionStore: { getInstance: () => ({
        init: async () => {}, loadPreferred: async () => s
      }) } }
    });
    page.getUIContext = () => ({ getHostContext: () => ({}) });
    page.loadTermContext = async () => { page.selectedWeek = 6; };
    await page.loadOptions();
    assert.deepEqual(calls, [[campus, current.getCode(), '01', 6]]);
    assert.equal(page.loading, false);
    assert.equal(page.querying, false);
  });
}

// The target comes from the local comparison, not the clock or a friend's week number.
function linkedRoom(id, occupied = [], unknown = []) {
  return Object.assign(new ClassroomRoom(), { id, name:id, occupied, unknown });
}

test('standalone classroom day, duration and start filters sort locally while leaving weekly data intact', () => {
  const { EasTimetable } = load('common/model/timetable/TimetableModels.ets', {}, modules);
  const page = pageWithService(class {});
  page.schedule = EasTimetable.getWeihaiTimeStructure();
  page.browseDay = 1;
  const rooms = [linkedRoom('busy', [{day: 1, period: 1}]), linkedRoom('short', [{day: 1, period: 2}]),
    linkedRoom('unknown', [], [{day: 1, period: 1}]), linkedRoom('two', [], [{day: 1, period: 3}]),
    linkedRoom('long', [{day: 2, period: 2}])];
  page.displayRooms(rooms);
  const ids = () => page.rooms.map(r => r.id);
  assert.deepEqual(ids(), ['long', 'two', 'short', 'busy', 'unknown']);
  assert.deepEqual(rooms.map(r => r.id), ['busy', 'short', 'unknown', 'two', 'long']);
  assert.equal(page.roomState(rooms[2]), '未知');
  assert.equal(page.roomState(rooms[0]), '占用');
  assert.equal(page.filterLabel(4), '08:00 起');
  const select = (kind, title) => {
    page.getUIContext = () => ({showTextPickerDialog: opts => {
      const index = opts.range.findIndex(label => label.startsWith(title));
      assert.ok(index >= 0, title);
      opts.onAccept({index});
    }});
    page.chooseFilter(kind);
  };
  select(5, '至少90分钟');
  assert.deepEqual(ids(), ['long', 'two']);
  select(5, '连续3整节');
  assert.deepEqual(ids(), ['long']);
  select(4, '第 3 节');
  assert.deepEqual(ids(), []);
  assert.match(page.emptyMessage, /没有符合条件/);
  select(5, '仅看空闲');
  assert.deepEqual(ids(), ['busy', 'short', 'unknown', 'long']);
  assert.equal(page.filterLabel(4), '10:05 起');
  page.openDetail(page.rooms[0]);
  assert.deepEqual(page.detailRows.filter(row => page.inSelection(row)).map(row => row.number), [3, 4]);
  page.selectDay(2);
  assert.ok(page.detailRows.every(row => !page.inSelection(row)));
  select(3, '周二');
  assert.deepEqual(ids(), ['busy', 'short', 'unknown', 'two', 'long']);
  page.openDetail(page.rooms[0]);
  assert.equal(page.detailDay, 2);
  assert.equal(page.studyDraft(Date.now()), undefined, 'no matching table');
});

test('study draft uses the matched campus timetable, remaining minutes, and fresh free room only', async () => {
  const { EasTimetable, DAY_MILLIS } = load('common/model/timetable/TimetableModels.ets', {}, modules);
  const page = pageWithService(class {});
  const monday = new Date(2026, 7, 31).getTime();
  const when = (hour, minute) => new Date(2026, 8, 9, hour, minute).getTime(); // week 2, Wednesday
  const now = when(8, 39) + 1234;
  page.weekTable = Object.assign(new EasTimetable(), {
    id: 'mine', code: C.SHENZHEN + ':' + term().getCode(), startTime: monday, endTime: monday + 126 * DAY_MILLIS
  });
  page.schedule = EasTimetable.getDefaultTimeStructure();
  page.browseDay = 3;
  page.selectedWeek = 2;
  assert.equal(page.liveStart(now), (8 * 60 + 39) * 60000);
  assert.equal(page.liveStart(when(9, 20)), (9 * 60 + 25) * 60000);
  assert.equal(page.liveStart(when(22, 30)), -1);
  page.displayRooms([linkedRoom('A101', [], [{day: 3, period: 3}])]);
  page.openDetail(page.rooms[0]);
  const draft = page.studyDraft(now);
  assert.deepEqual({...draft}, { type: 'OTHER', timetableId: 'mine', studyCode: page.weekTable.code,
    studyPlace: '教学楼 A101', studyFrom: when(8, 40), studyTo: when(10, 15) });
  let route;
  page.getUIContext = () => ({getRouter: () => ({pushUrl: async params => { route = params; }})});
  await page.openStudy(draft);
  assert.equal(route.url, 'pages/AddEventPage');
  assert.equal(route.params, draft);
  assert.equal(page.studyDraft(when(9, 21)).studyFrom, when(9, 25));
  assert.equal(page.studyDraft(when(10, 15)), undefined);
  for (const [field, value] of [['cachedAt', now], ['querying', true], ['error', '未刷新'], ['detailDay', 4]]) {
    const previous = page[field];
    page[field] = value;
    assert.equal(page.studyDraft(now), undefined, field);
    page[field] = previous;
  }
  page.weekTable.code = C.WEIHAI + ':' + term().getCode();
  assert.equal(page.studyDraft(now), undefined, 'different campus');
});

function linkedQuery(campus = C.SHENZHEN, overrides = {}) {
  const account = session(campus);
  const chosen = Object.assign(term(),{yearCode:'2024-2025'});
  const other = Object.assign(term(),{isCurrent:true});
  const start = new Date(2024, 8, 2).getTime(); // Local midnight, as returned by the EAS calendar parser.
  const target = {
    from: Date.parse('2024-09-18T08:00:00+08:00'), // Wednesday in week 3.
    to: Date.parse('2024-09-18T09:45:00+08:00'), timetableId:'mine'
  };
  const timetable = {id:target.timetableId, code:campus + ':' + chosen.getCode(),
    startTime:start, endTime:start + 110 * 86400000};
  const tables = [timetable];
  const calls = [], saved = [];
  const db = { init: async () => {}, getTimetables: async () => tables,
    getTimetableByEasCode: async code => tables.find(t => t.code === code) };
  const provider = class {
    async getAllTerms() { return [other,chosen]; }
    async getStartDate(s,t) { return overrides.calendar ? overrides.calendar(s,t) :
      (t === chosen ? start : new Date(2026,7,31).getTime()); }
    async getShenzhenScheduleStructure() { return overrides.periods ?? [
      Period.ofHour(8,0,8,45),Period.ofHour(8,55,9,45),Period.ofHour(10,0,10,50)]; }
  };
  const service = class {
    static assertSession() {}
    async getBuildings() { return [building('01','A'), building('01','B')]; }
    async query(s, t, b, w) {
      calls.push([s.campus, t.getCode(), b.key(), w]);
      return overrides.query ? overrides.query(s,t,b,w) : [
        linkedRoom('A', [{day:1,period:1}]), linkedRoom('B', [{day:3,period:2}]),
        linkedRoom('C', [], [{day:3,period:1}]), linkedRoom('D', [{day:3,period:3}])];
    }
  };
  const page = pageWithService(service, {
    '../feature/eas/EasSessionStore': { EasSessionStore: {getInstance: () => ({
      init:async()=>{},loadPreferred:async()=>account
    })}},
    '../common/db/RdbHelper': { RdbHelper: { getInstance: () => db } },
    '../feature/eas/EasDataProvider': { EasDataProvider: provider },
    '../feature/eas/classroom/ClassroomBuildingPreference': {ClassroomBuildingPreference: {
      load: async () => 1, save:async (_ctx, s, b) => saved.push([s.campus,b.key()])
    }}
  });
  const {cache} = memoryCache();
  cache.init = async () => {};
  Object.assign(page, {presentedAsSheet:true,target,cache});
  return {page,account,chosen,cache,calls,saved,tables,target,start};
}

for (const campus of [C.BENBU,C.WEIHAI,C.SHENZHEN]) {
  test(campus + ' linked lookup uses the selected semester, day and every period; detail opens on that day', async () => {
    const {page,account,cache,calls,saved,chosen} = linkedQuery(campus);
    await page.aboutToAppear();
    assert.equal(page.error, '');
    assert.deepEqual(calls, [[campus,chosen.getCode(),'B/01',3]]);
    assert.deepEqual(page.rooms.map(r=>r.id), ['A','D']);
    assert.equal(page.roomState(page.rooms[0]),'空闲');
    assert.equal(page.periodLabel(),'第 1–2 节');
    const snapshot = await cache.read(Cache.key(account,chosen,page.buildings[1],3));
    assert.equal(snapshot.rooms.length,4, 'keep the full weekly result for the standalone classroom page');
    page.openDetail(page.rooms[0]);
    assert.equal(page.detailDay,3);
    assert.equal(page.inSelection(page.detailRows[1]),true);
    assert.equal(page.inSelection(page.detailRows[2]),false);
    page.selectDay(1);
    assert.equal(page.inSelection(page.detailRows[0]),false);
    await page.changeWeek(1);
    assert.equal(calls.length,1);
    await page.changeBuilding(0);
    assert.deepEqual(saved, [[campus,'A/01']]);
    assert.deepEqual(calls.at(-1),[campus,chosen.getCode(),'A/01',3]);
    await page.loadOptions(true);
    assert.deepEqual(calls.at(-1),[campus,chosen.getCode(),'A/01',3]);
    await page.changeTerm(0);
    assert.equal(page.selectedWeek,0);
    assert.equal(page.rooms.length,0);
    assert.equal(page.queried,false);
    assert.match(page.error,/核对学期/);
  });
}
test('unmapped calendar requires an explicit week and an invalid bell schedule cannot leak weekly results', async () => {
  const {page,calls,tables} = linkedQuery(C.BENBU, {calendar: () => undefined});
  tables[0].code = 'LOCAL:abc';
  await page.loadOptions();
  assert.equal(page.selectedWeek,0);
  assert.equal(page.manualWeek,true);
  assert.equal(calls.length,0);
  await page.changeWeek(4);
  assert.equal(calls.length,1);
  assert.equal(calls[0][3],4);
  for (const periods of [[],[Period.ofHour(9,45,10,35)]]) {
    const missing = linkedQuery(C.SHENZHEN,{periods});
    await missing.page.loadOptions();
    await missing.page.changeBuilding(0);
    assert.equal(missing.calls.length,0);
    assert.equal(missing.page.queried,false);
    assert.ok(missing.page.error);
  }
});
test('a linked lookup uses the school calendar even when the local comparison starts a week early', async () => {
  const {page,tables,calls} = linkedQuery(C.WEIHAI);
  tables[0].startTime -= 7*86400000;
  await page.loadOptions();
  assert.equal(calls[0][3],3);
  const stale = linkedQuery();
  stale.tables.splice(0);
  await stale.page.loadOptions();
  assert.equal(stale.calls.length,0);
  assert.match(stale.page.error,/重新选择/);
  await stale.page.changeTerm(1);
  assert.equal(stale.calls.length,0);
  const ended = linkedQuery();
  ended.tables[0].endTime = Date.parse('2024-09-17T23:59:59.999+08:00');
  await ended.page.loadOptions();
  assert.equal(ended.calls.length,0);
  assert.match(ended.page.error,/重新选择/);
});

test('when timetables differ the query checks every overlapping period on the signed-in campus', async () => {
  const {page,target} = linkedQuery(C.SHENZHEN, {periods:[
    Period.ofHour(8,30,9,20), Period.ofHour(9,25,10,15), Period.ofHour(10,30,11,20)]});
  target.to = Date.parse('2024-09-18T10:50:00+08:00');
  await page.loadOptions();
  assert.deepEqual([page.slot.day, page.slot.start, page.slot.end], [3, 1, 3]);
  assert.deepEqual(page.rooms.map(r=>r.id), ['A']);
  assert.equal(page.periodLabel(), '第 1–3 节');
  page.openDetail(page.rooms[0]);
  assert.deepEqual(page.detailRows.filter(row => page.inSelection(row)).map(row => [row.number, row.time]),
    [[1, '8:30 - 9:20'], [2, '9:25 - 10:15'], [3, '10:30 - 11:20']]);
});
test('a cached free room disappears and its detail closes once refresh finds an occupied period', async () => {
  const pending = deferred();
  const {page,cache,account,chosen} = linkedQuery(C.SHENZHEN,{query:()=>pending.promise});
  const key = Cache.key(account,chosen,building('01','B'),3);
  await cache.write(key,[linkedRoom('A'), linkedRoom('B',[],[{day:3,period:2}])]);
  const load = page.loadOptions();
  await new Promise(resolve=>setImmediate(resolve));
  assert.deepEqual(page.rooms.map(r=>r.id),['A']);
  assert.ok(page.cachedAt);
  page.openDetail(page.rooms[0]);
  pending.resolve([linkedRoom('A',[{day:3,period:2}])]);
  await load;
  assert.equal(page.sheetVisible,false);
  assert.equal(page.rooms.length,0);
  assert.equal(page.cachedAt,0);
  assert.match(page.emptyMessage,/没有空教室/);
  page.displayRooms([linkedRoom('X',[],[{day:3,period:1}])]);
  assert.match(page.emptyMessage,/确认空闲/);
  page.displayRooms([]);
  assert.match(page.emptyMessage,/暂无教室数据/);
});
test('returning to the friend sheet while the calendar loads prevents a late room query', async () => {
  const pending = deferred();
  const {page,calls,start} = linkedQuery(C.BENBU,{calendar:()=>pending.promise});
  const load = page.aboutToAppear();
  await new Promise(resolve=>setImmediate(resolve));
  page.aboutToDisappear();
  pending.resolve(start);
  await load;
  assert.equal(calls.length,0);
  assert.equal(page.rooms.length,0);
});

test('offline demo links a real two-person grid through the term calendar and room service to Saturday details', async () => {
  const { FriendSchedule } = load('feature/friends/FriendSchedule.ets', {}, modules);
  const { ClassroomTarget } = load('feature/eas/classroom/ClassroomWindow.ets', {}, modules);
  const { DemoTimetableData: demo } = load('feature/eas/demo/DemoTimetableData.ets', {}, modules);
  const { EasEventType, EasTimetable } = load('common/model/timetable/TimetableModels.ets', {}, modules);
  const startTime = Date.parse('2026-08-31T00:00:00+08:00');
  const table = { id:'local', code:demo.CODE, startTime, endTime:startTime + 133*86400000 - 1,
    scheduleStructure:EasTimetable.getWeihaiTimeStructure() };
  const share = (name, day) => {
    const from = startTime + day*86400000 + 8*3600000;
    return FriendSchedule.share(table, [{timetableId: table.id, type:EasEventType.CLASS,
      from, to:from + 45*60000}], name, false, name);
  };
  const grid = FriendSchedule.week(share('self', 0), [share('friend', 1)], 17);
  const sat = grid.find(s => s.day === 6 && s.period === 1);
  const range = FriendSchedule.consecutive(grid, sat.from);
  const account = DemoAccount.createSession(C.SHENZHEN);
  const page = pageWithService(Service, {
    '../feature/eas/EasSessionStore': {EasSessionStore:{getInstance:()=>({
      init:async()=>{}, loadPreferred:async()=>account
    })}},
    '../common/db/RdbHelper': {RdbHelper:{getInstance:()=>({
      init:async()=>{}, getTimetables:async()=>[table]
    })}}
  });
  const {cache} = memoryCache();
  cache.init = async () => {};
  Object.assign(page, {cache, presentedAsSheet:true,
    target:new ClassroomTarget(range[0].from, range[2].to, table.id)});
  await page.aboutToAppear();
  assert.equal(page.error, '');
  assert.equal(page.selectedWeek, 17);
  assert.equal(page.periodLabel(), '第 1–3 节');
  assert.deepEqual(page.rooms.map(r=>r.name), ['A103','A109','A405','A416']);
  page.openDetail(page.rooms[0]);
  assert.equal(page.detailDay,6);
  assert.deepEqual(page.detailRows.filter(row=>page.inSelection(row)).map(row=>row.number), [1,2,3]);
});

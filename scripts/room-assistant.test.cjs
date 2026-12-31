const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const modules = new Map();

// Keep real term/date/occupancy rules. Stub only the device, database and remote boundary.
function setup() {
  const cache = new Map();
  const state = {
    now: Date.parse('2026-12-30T08:10:00+08:00'),
    session: { campus: '深圳', stuId: 'private_student', webCookies: 'private_session', getStudentType: () => '1' },
    campus: { BENBU: '本部', SHENZHEN: '深圳', WEIHAI: '威海' },
    terms: [{ code: 'fall', isCurrent: true }], tables: [], calls: [], schedules: [],
    monday: new Date(2026, 11, 28).getTime(), preferred: 1
  };
  class Clock extends Date { static now() { return state.now; } }
  const provider = class {
    async getAllTerms() { return state.terms; }
    async getShenzhenScheduleStructure(_session, _term, strict) {
      state.schedules.push(['shenzhen', strict]); return state.schedule;
    }
    async getWeihaiGraduateSchedule() { state.schedules.push(['graduate']); return state.schedule; }
  };
  const service = class {
    static assertSession() {}
    async getBuildings() { return state.buildings; }
    async query(session, term, building, week) {
      state.calls.push([session.campus, term.code, building.name, week]);
      if (state.fail) throw state.fail;
      state.onQuery?.();
      return state.rooms;
    }
  };
  const mocks = {
    EasApiClient: { EasApiClient: class {} }, EasDataProvider: { EasDataProvider: provider },
    EasSession: { EasCampus: state.campus },
    EasSessionStore: { EasSessionStore: { getInstance: () => ({ init: async () => {}, loadPreferred: async () => state.session }) } },
    RdbHelper: { RdbHelper: { getInstance: () => ({ init: async () => {}, getTimetables: async () => state.tables }) } },
    EasTimetableImporter: { EasTimetableImporter: {
      loadStartDate: async () => ({ startTime: state.monday }), timetableCode: (_session, term) => term.code,
      scheduleStructure: campus => { state.schedules.push([campus]); return state.schedule; }
    } },
    ClassroomBuildingPreference: { ClassroomBuildingPreference: { load: async () => state.preferred } },
    DemoAccount: { DemoAccount: { isSession: session => !!session.demoMode } },
    WeihaiGraduateTimetable: { isWeihaiGraduate: session => session.graduate },
    EmptyClassroomService: { EmptyClassroomService: service }, LocalTimetableReader: {}
  };
  function load(file) {
    const mock = mocks[path.basename(file)];
    if (mock) return mock;
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file);
    if (!modules.has(file)) {
      const code = ts.transpileModule(fs.readFileSync(file + '.ets', 'utf8'), {
        compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
      }).outputText;
      modules.set(file, new Function('require', 'exports', 'Date', code));
    }
    const exports = {};
    cache.set(file, exports);
    modules.get(file)(name => name.startsWith('@kit.') ? {} : load(path.resolve(path.dirname(file), name)), exports, Clock);
    return exports;
  }
  const { RoomAssistant } = load('feature/assistant/RoomAssistant');
  const { EasTimePeriodInDay: P } = load('common/model/timetable/TimetableModels');
  const { ClassroomRoom, ClassroomQueryError } = load('feature/eas/classroom/EmptyClassroomData');
  state.schedule = [P.ofHour(8, 0, 8, 45), P.ofHour(8, 55, 9, 40), P.ofHour(10, 0, 10, 45), P.ofHour(14, 0, 14, 45)];
  state.buildings = ['主楼', 'A楼', '教学楼II', '教学楼III'].map((name, index) => ({ name, id: String(index), area: '' }));
  state.rooms = ['A201', 'A203', 'A202', 'A205', 'A206'].map(name => Object.assign(new ClassroomRoom(), { id: 'private_id', name }));
  state.rooms[0].occupied = [{ day: 3, period: 2 }];
  state.rooms[3].unknown = [{ day: 3, period: 1 }];
  state.rooms[4].unknown = [{ day: 3, period: 2 }];
  return { state, ClassroomQueryError, query: params => RoomAssistant.query({}, { action: 'rooms', ...params }) };
}

test('defaults to the saved building and the Beijing clock, stops at unknown slots and long breaks', async () => {
  const { state, query } = setup();
  const result = await query({ limit: 2 });
  assert.deepEqual(state.calls, [['深圳', 'fall', 'A楼', 1]]);
  assert.deepEqual(state.schedules, [['shenzhen', true]]);
  assert.equal(result.date, '2026-12-30');
  assert.equal(result.total, 4);
  assert.equal(result.unknown, 1);
  assert.deepEqual(result.records.map(r => r.name), ['A202', 'A203']);
  assert.deepEqual(result.records[0], { name: 'A202', startTime: '08:10', endTime: '10:45', minutes: 155, fullPeriods: 2 });
  assert.equal(result.hasMore, true);
  const remaining = await query({ offset: result.nextOffset, limit: '2' });
  assert.deepEqual(remaining.records.map(r => r.endTime), ['08:45', '08:45']);
  assert.equal(remaining.hasMore, false);
  assert.equal(remaining.nextOffset, -1);
  assert.doesNotMatch(JSON.stringify(result), /private_/);
});

test('explicit default-building phrases behave like an omitted keyword and preserve the current preference', async () => {
  const { state, query } = setup();
  const baseline = await query({});
  for (const keyword of ['默认', '默认楼', '默认教学楼', '常用楼', '常用教学楼', '默认的教学楼', '常用的楼', 'default', ' DEFAULT ']) {
    assert.deepEqual(await query({ keyword }), baseline, keyword);
  }
  state.preferred = 2;
  assert.equal((await query({ keyword: '默认教学楼' })).building, '教学楼II');
});

test('default aliases do not override real buildings, room numbers or unknown building requests', async () => {
  const { state, query } = setup();
  for (const keyword of ['默认教学楼2号楼', '常用楼北区', 'default202', '其他教学楼']) {
    assert.equal((await query({ keyword })).status, 'needs_selection', keyword);
  }
  assert.equal(state.calls.length, 0);
  state.buildings.push({ name: '常用楼', area: '' });
  assert.equal((await query({ keyword: '常用楼' })).building, '常用楼');
  assert.equal((await query({ keyword: '常用楼202' })).total, 1);
  assert.equal((await query({ keyword: '202' })).total, 1);
  assert.deepEqual(state.calls.map(call => call[2]), ['常用楼', '常用楼', 'A楼']);
});

test('checks every overlapping period and separates occupied, unknown and missing records', async () => {
  const { state, query } = setup();
  const range = { startTime: '08:15', endTime: '09:40' };
  const answer = await query(range);
  assert.deepEqual(answer.records.map(r => r.name), ['A202', 'A203']);
  assert.equal(answer.unknown, 2);
  assert.equal((await query({ ...range, keyword: 'A楼201' })).total, 0);
  assert.equal((await query({ ...range, keyword: 'A-202' })).total, 1);
  assert.match((await query({ ...range, keyword: '206' })).message, /未知/);
  assert.match((await query({ ...range, keyword: 'A209' })).message, /未找到/);
  state.rooms = [];
  assert.match((await query(range)).message, /暂无排课数据/);
});

test('compares school dates across years, handles class breaks, and does not silently query week one', async () => {
  const { state, query } = setup();
  assert.equal((await query({ dueDate: '明天' })).date, '2026-12-31');
  assert.equal((await query({ dueDate: '下周一' })).date, '2027-01-04');
  assert.equal((await query({ dueDate: '1月4日' })).week, 2);
  assert.equal((await query({ dueDate: '2027-01-04' })).startTime, '08:00');
  state.now = Date.parse('2026-12-30T12:00:00+08:00');
  assert.equal((await query({})).startTime, '14:00');
  state.now = Date.parse('2026-12-30T23:15:00+08:00');
  assert.match((await query({})).message, /节次/);
  state.monday = 0;
  assert.match((await query({ dueDate: '下周一' })).message, /教学周/);
  assert.equal(state.calls.length, 5);
});

test('ambiguous buildings require a choice and cannot be silently replaced by the saved building', async () => {
  const { state, query } = setup();
  const pick = await query({ keyword: '教学楼' });
  assert.equal(pick.status, 'needs_selection');
  assert.deepEqual(pick.candidates, ['教学楼II', '教学楼III']);
  assert.equal(state.calls.length, 0);
  await query({ keyword: '教学楼II' });
  assert.equal(state.calls[0][2], '教学楼II');
  state.buildings = [{ name: '主楼', area: '1' }, { name: '主楼', area: '2' }];
  assert.deepEqual((await query({ keyword: '主楼' })).candidates, ['主楼（区域1）', '主楼（区域2）']);
  assert.equal((await query({ keyword: '主楼（区域2）' })).building, '主楼（区域2）');
});

test('non-covering and malformed requests cannot produce an apparently free room', async () => {
  const { state, query } = setup();
  for (const params of [{ startTime: '08:20', endTime: '14:20' }, { startTime: '12:00', endTime: '13:00' },
    { startTime: '08:50', endTime: '09:20' }, { startTime: '08:00', endTime: '08:50' },
    { startTime: '08:00', endTime: '07:59' }, { keyword: 53 }, { dueDate: '下周' }, { dueDate: '2026-02-29' },
    { startTime: '24:35' }, { offset: -1 }, { limit: 51 }]) {
    assert.equal((await query(params)).status, 'invalid_params', JSON.stringify(params));
  }
  assert.equal((await query({ dueDate: '2027-10-01' })).status, 'error');
  state.schedule = [];
  assert.match((await query({})).message, /作息/);
  assert.equal(state.calls.length, 0);
});

test('same campus-specific bell sources as the page, exact term and demo designation', async () => {
  const { state, query } = setup();
  state.session.campus = '威海';
  state.terms.push({ code: 'other' });
  state.tables.push({ code: 'other', startTime: new Date(2026, 11, 28).getTime(), endTime: new Date(2027, 0, 10).getTime() });
  assert.equal((await query({})).campus, '威海');
  assert.equal(state.calls[0][1], 'other');
  state.session.graduate = true;
  await query({});
  state.session.graduate = false;
  state.session.campus = '本部';
  await query({});
  state.session.demoMode = true;
  assert.equal((await query({})).demo, true);
  assert.deepEqual(state.schedules, [['威海'], ['graduate'], ['本部'], ['shenzhen', true]]);
});

test('expired sessions request login before fetching terms, schedules or room availability', async () => {
  const { state, query } = setup();
  state.session.loginExpired = true;
  const result = await query({});
  assert.equal(result.status, 'login_required');
  assert.match(result.message, /登录/);
  assert.deepEqual(state.schedules, []);
  assert.deepEqual(state.calls, []);
  assert.equal(result.records, undefined);
});

test('account changes and request failures never yield records, logins or internal server errors', async () => {
  const { state, query, ClassroomQueryError } = setup();
  state.fail = new Error('private_path');
  const result = await query({});
  assert.equal(result.status, 'error');
  assert.doesNotMatch(JSON.stringify(result), /private_|records/);
  state.fail = new ClassroomQueryError('AUTH', '教务登录已过期，请重新登录后重试');
  assert.equal((await query({})).status, 'login_required');
  assert.match((await query({})).message, /登录/);
  state.fail = undefined;
  state.onQuery = () => { state.session = { ...state.session, sessionGeneration: 2 }; };
  assert.match((await query({})).message, /变更/);
  state.onQuery = () => { state.session = { ...state.session, stuId: 'different' }; };
  assert.match((await query({})).message, /变更/);
  state.session = undefined;
  assert.match((await query({})).message, /登录/);
});

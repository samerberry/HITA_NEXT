const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
function setup() {
  const data = new Map();
  const reads = [];
  const cache = new Map();
  const preferences = {
    getPreferences: async () => ({
      get: async (key, fallback) => {
        reads.push(key);
        return data.has(key) ? data.get(key) : fallback;
      },
      put: async () => assert.fail('Session selection must not write preferences'),
      delete: async () => assert.fail('Session selection must not delete preferences')
    })
  };
  function load(file) {
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file).exports;
    const mod = { exports: {} };
    cache.set(file, mod);
    const output = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    const requireLocal = name => {
      if (name === '@kit.ArkData') return { preferences };
      assert.ok(name.startsWith('.'), name);
      return load(path.resolve(path.dirname(file), name + '.ets'));
    };
    new Function('require', 'module', 'exports', output)(requireLocal, mod, mod.exports);
    return mod.exports;
  }
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
  return { data, reads, store: new EasSessionStore(), EasSession, EasCampus };
}

test('uninitialized and empty session stores do not invent a logged-in session', async () => {
  const { store, data } = setup();
  assert.equal(await store.loadPreferred(), undefined);
  await store.init({});
  assert.equal(await store.loadPreferred(), undefined);
  assert.equal(data.size, 0);
});

test('preferred session matches the old priority for every campus and login combination', async () => {
  const { data, reads, store, EasSession, EasCampus } = setup();
  await store.init({});
  const campuses = [EasCampus.BENBU, EasCampus.WEIHAI, EasCampus.SHENZHEN];
  for (const preferred of [undefined, ...campuses]) {
    for (let mask = 0; mask < 8; mask++) {
      data.clear();
      reads.length = 0;
      if (preferred !== undefined) data.set('eas_last_campus', preferred);
      for (const [index, campus] of campuses.entries()) {
        const session = new EasSession();
        session.campus = campus;
        if (mask & (1 << index)) session.webCookies.set('JSESSIONID', 'test-session');
        data.set('eas_session_' + campus, session.encode());
      }
      const order = preferred === undefined ? campuses :
        [preferred, ...campuses.filter(campus => campus !== preferred)];
      const expected = order.find(campus => mask & (1 << campuses.indexOf(campus)));
      assert.equal((await store.loadPreferred())?.campus, expected,
        `preferred=${preferred}, logged-in mask=${mask}`);
      const checked = reads.filter(key => key.startsWith('eas_session_'));
      assert.equal(new Set(checked).size, checked.length, 'each campus is checked at most once');
    }
  }
});

test('missing, corrupt and logged-out preferred sessions fall back without overwriting saved data', async () => {
  const { data, store, EasSession, EasCampus } = setup();
  await store.init({});
  const weihai = new EasSession();
  weihai.campus = EasCampus.WEIHAI;
  weihai.cookies.set('session', 'test-session');
  const loggedOut = new EasSession();
  loggedOut.campus = EasCampus.BENBU;
  data.set('eas_session_WEIHAI', weihai.encode());
  for (const preferred of ['BENBU', 'SHENZHEN', 'invalid']) {
    data.set('eas_last_campus', preferred);
    for (const raw of ['', '{invalid', loggedOut.encode()]) {
      data.set('eas_session_BENBU', raw);
      assert.equal((await store.loadPreferred()).campus, EasCampus.WEIHAI);
      assert.equal(data.get('eas_last_campus'), preferred);
      assert.equal(data.get('eas_session_BENBU'), raw);
    }
  }
});

test('all existing authentication forms and student types keep their serialized behavior', async () => {
  const { data, store, EasSession, EasCampus } = setup();
  await store.init({});
  for (const auth of ['accessToken', 'cookies', 'webCookies']) {
    for (const [input, expected] of [['1', '1'], ['2', '2'], [' 2 ', '2'], ['', '1']]) {
      const session = new EasSession();
      session.campus = EasCampus.SHENZHEN;
      session.setStudentType(input);
      if (auth === 'accessToken') session.accessToken = 'test-token';
      else session[auth].set('session', 'test-session');
      data.set('eas_session_SHENZHEN', session.encode());
      const loaded = await store.loadPreferred();
      assert.equal(loaded.campus, EasCampus.SHENZHEN);
      assert.equal(loaded.getStudentType(), expected);
      assert.equal(loaded.encode(), session.encode());
    }
  }
});

test('home and timetable import share session selection; active timetable actions remain wired', () => {
  const read = file => fs.readFileSync(path.join(root, file), 'utf8');
  for (const file of ['pages/Home.ets', 'feature/eas/EasTimetableImporter.ets']) {
    const source = read(file);
    assert.match(source, /await EasSessionStore\.getInstance\(\)\.loadPreferred\(\)/);
    assert.doesNotMatch(source, /const order: EasCampus\[\]/);
  }
  const home = read('pages/Home.ets');
  assert.doesNotMatch(home, /sessionText|gotoCurrentTimetableWeek|TAB_MORE/);
  assert.match(home, /Blank\(\)\.height\(this\.dockPageInset\(\) \+ HitaDesign\.spaceLg\)/);
  const manager = read('pages/TimetableManagerPage.ets');
  const card = manager.slice(manager.indexOf('  private addCard()'));
  for (const action of ['createEmptyTimetable', 'openImportPage', 'chooseIcsTarget']) {
    assert.ok(card.includes(`this.${action}();`), action);
  }
  // The ICS row asks for a target first, then imports into a new timetable or the current one.
  const chooser = manager.slice(manager.indexOf('  private chooseIcsTarget()'), manager.indexOf('  private async importIcs('));
  assert.match(chooser, /this\.importIcs\(undefined\)/);
  assert.match(chooser, /this\.importIcs\(ret\.index === 1 \? current\.id : undefined\)/);
  assert.match(read('pages/TimetableDetailPage.ets'), /this\.confirmDeleteCourse\(row\)/);
});

function writableSetup() {
  const data = new Map();
  const appState = new Map();
  const cache = new Map();
  global.AppStorage = {
    get: key => appState.get(key),
    setOrCreate: (key, value) => appState.set(key, value)
  };
  const preferences = {
    getPreferences: async () => ({
      get: async (key, fallback) => data.has(key) ? data.get(key) : fallback,
      put: async (key, value) => { data.set(key, value); },
      delete: async key => { data.delete(key); },
      flush: async () => {}
    })
  };
  function load(file) {
    file = path.resolve(root, file);
    if (cache.has(file)) return cache.get(file).exports;
    const mod = { exports: {} };
    cache.set(file, mod);
    const output = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
      compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
    }).outputText;
    const requireLocal = name => {
      if (name === '@kit.ArkData') return { preferences };
      assert.ok(name.startsWith('.'), name);
      return load(path.resolve(path.dirname(file), name + '.ets'));
    };
    new Function('require', 'module', 'exports', output)(requireLocal, mod, mod.exports);
    return mod.exports;
  }
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
  return { data, store: new EasSessionStore(), EasSession, EasCampus };
}

test('sheet campus selection never overrides last logged-in campus or timetable import session', async () => {
  const { data, store, EasSession, EasCampus } = writableSetup();
  await store.init({});
  const sz = new EasSession();
  sz.campus = EasCampus.SHENZHEN;
  sz.stuId = 'sz-student';
  sz.webBaseUrl = 'https://jw.hitsz.edu.cn';
  sz.webCookies.set('JSESSIONID', 'sz-cookie');
  assert.equal(await store.save(sz), true);

  await store.setSheetCampus(EasCampus.WEIHAI);
  assert.equal(data.get('eas_last_campus'), EasCampus.SHENZHEN);
  assert.equal(data.get('eas_sheet_campus'), EasCampus.WEIHAI);
  assert.equal(await store.loadLastCampus(), EasCampus.SHENZHEN);
  assert.equal(await store.loadSheetCampus(), EasCampus.WEIHAI);
  assert.equal((await store.loadPreferred())?.campus, EasCampus.SHENZHEN);
  // Mirrors ImportTimetablePanel.load()
  const importCampus = await store.loadLastCampus();
  assert.equal(importCampus, EasCampus.SHENZHEN);
  const importSession = await store.load(importCampus);
  assert.equal(importSession?.isLogin(), true);
  assert.equal(importSession?.campus, EasCampus.SHENZHEN);
});

test('multi-campus coexistence keeps last login campus, sheet campus, renewal and logout semantics independent', async () => {
  const { data, store, EasSession, EasCampus } = writableSetup();
  await store.init({});
  // Legacy store with only eas_last_campus falls back cleanly in loadSheetCampus().
  data.set('eas_last_campus', EasCampus.BENBU);
  assert.equal(await store.loadSheetCampus(), EasCampus.BENBU);

  const make = (campus, cookie, stuId = '') => {
    const s = new EasSession();
    s.campus = campus;
    s.stuId = stuId;
    if (campus === EasCampus.SHENZHEN) s.webBaseUrl = 'https://jw.hitsz.edu.cn';
    s.webCookies.set('JSESSIONID', cookie);
    return s;
  };
  const benbu = make(EasCampus.BENBU, 'bb-1');
  const sz = make(EasCampus.SHENZHEN, 'sz-1', 'sz-student');
  assert.equal(await store.save(benbu), true);
  assert.equal(await store.save(sz), true);
  assert.equal(await store.loadLastCampus(), EasCampus.SHENZHEN);
  assert.equal(await store.loadSheetCampus(), EasCampus.SHENZHEN);

  // Switch sheet to Weihai without logging in; silent renewal of Shenzhen touches neither key.
  await store.setSheetCampus(EasCampus.WEIHAI);
  const renewed = make(EasCampus.SHENZHEN, 'sz-2', 'sz-student');
  assert.equal(await store.save(renewed, sz), true);
  assert.equal(await store.loadLastCampus(), EasCampus.SHENZHEN);
  assert.equal(await store.loadSheetCampus(), EasCampus.WEIHAI);

  // Logging out a non-last campus leaves last campus and sheet campus intact.
  await store.clear(EasCampus.BENBU);
  assert.equal(await store.loadLastCampus(), EasCampus.SHENZHEN);
  assert.equal(await store.loadSheetCampus(), EasCampus.WEIHAI);

  // Logging out the last campus deletes eas_last_campus (origin/main behavior) while retaining sheet campus.
  const weihai = make(EasCampus.WEIHAI, 'wh-1');
  assert.equal(await store.save(weihai), true);
  assert.equal(await store.loadLastCampus(), EasCampus.WEIHAI);
  await store.clear(EasCampus.WEIHAI);
  assert.equal(data.has('eas_last_campus'), false);
  assert.equal(await store.loadLastCampus(), undefined);
  assert.equal(await store.loadSheetCampus(), EasCampus.WEIHAI);
  assert.equal((await store.loadPreferred())?.campus, EasCampus.SHENZHEN);

  // Logging out the last remaining campus clears last campus and preserves it for quick re-login.
  await store.save(renewed);
  await store.clear(EasCampus.SHENZHEN);
  assert.equal(data.has('eas_last_campus'), false);
  assert.equal(await store.loadSheetCampus(), EasCampus.SHENZHEN);
  assert.equal(await store.loadPreferred(), undefined);
});

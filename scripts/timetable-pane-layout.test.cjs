const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
function load(moduleName, mocks = {}) {
  const source = fs.readFileSync(path.join(root, moduleName + '.ets'), 'utf8');
  const output = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const exports = {};
  new Function('require', 'exports', 'canIUse', output)(name => {
    assert.ok(mocks[name], name);
    return mocks[name];
  }, exports, capability => capability === 'SystemCapability.Window.SessionManager');
  return exports;
}

const design = load('common/theme/HitaDesign');
const { DOCK_RAIL_INSET } = load('common/util/DockHandedness');
const gap = design.HitaDesign.gap;
const deviceInfo = { deviceType: 'phone' };
const screen = { id: 0, width: 2210, height: 2416, densityPixels: 500 / 160, rotation: 0 };
const display = {
  FoldStatus: { FOLD_STATUS_EXPANDED: 1, FOLD_STATUS_HALF_FOLDED: 3, FOLD_STATUS_EXPANDED_WITH_SECOND_EXPANDED: 11,
    FOLD_STATUS_EXPANDED_WITH_SECOND_HALF_FOLDED: 21, FOLD_STATUS_FOLDED_WITH_SECOND_HALF_FOLDED: 22,
    FOLD_STATUS_HALF_FOLDED_WITH_SECOND_EXPANDED: 13 },
  FoldDisplayMode: { FOLD_DISPLAY_MODE_UNKNOWN: 0, FOLD_DISPLAY_MODE_FULL: 1,
    FOLD_DISPLAY_MODE_MAIN: 2, FOLD_DISPLAY_MODE_SUB: 3, FOLD_DISPLAY_MODE_COORDINATION: 4 },
  isFoldable: () => true, getFoldStatus: () => 1, getFoldDisplayMode: () => 1,
  getDefaultDisplaySync: () => screen
};
const { timetableInnerScreen: inner, timetablePaneWidth: pane, timetableHinge: hinge } =
  load('feature/timetable/views/TimetablePaneLayout', {
    '@kit.ArkUI': { display }, '@kit.BasicServicesKit': { deviceInfo }, '../../../common/theme/HitaDesign': design
});

test.beforeEach(() => {
  deviceInfo.deviceType = 'phone';
  display.isFoldable = () => true;
  display.getFoldStatus = () => 3;
  display.getFoldDisplayMode = () => 1;
  Object.assign(screen, { width: 2210, height: 2416, densityPixels: 3.125, rotation: 0 });
  delete screen.getLiveCreaseRegion;
  delete display.getCurrentFoldCreaseRegion;
});

test('inner panel is re-evaluated through unfolding, rotation, half-fold and cover transitions', () => {
  for (const [status, mode, short, long, expected] of [
    [2, 2, 1080, 2444, false], [3, 1, 2210, 2416, false], [1, 1, 2210, 2416, true], // Mate X7
    [1, 1, 1828, 2584, true], [1, 1, 1320, 2120, true], [2, 2, 1264, 1848, false], // wide folds
    [1, 1, 2048, 2232, true], [21, 1, 2232, 3184, false], [11, 5, 2232, 3184, true], // tri-fold
    [11, 1, 2232, 3184, true], [11, 3, 2232, 3184, false], [2, 2, 1008, 2232, false],
    [1, 2, 1136, 2690, false], [1, 1, 1136, 2690, false], [1, 3, 480, 480, false], // flip
    [0, 1, 2210, 2416, false], [1, 0, 2210, 2416, false], [1, 4, 2210, 2416, false],
    [1, 1, 0, 0, false], [1, 1, NaN, 1800, false]
  ]) {
    display.getFoldStatus = () => status;
    display.getFoldDisplayMode = () => mode;
    for (const [width, height] of [[short, long], [long, short]]) {
      Object.assign(screen, { width, height });
      assert.equal(inner(), expected, [status, mode, width, height].join('/'));
    }
  }
  display.isFoldable = () => false;
  display.getFoldStatus = () => { throw Error('unavailable'); };
  assert.equal(inner(), false);
  display.isFoldable = () => true;
  assert.equal(inner(), false);
});

test('deployed emulator panel dimensions leave a usable week after rail insets and the pane gap', () => {
  // Widths and densities match the emulator profiles, not a fixed list of devices in application code.
  for (const [width, height, dpi, hasRail, expected] of [
    [2210, 2416, 500, false, 248], [2416, 2210, 500, false, 248], // Mate X7
    [2048, 2232, 460, false, 248], [3184, 2232, 460, true, 284], // Mate XT
    [2584, 1828, 440, true, 248], [1828, 2584, 440, false, 248], // Pura X Max
    [2120, 1320, 480, true, 0] // small wide fold cannot accommodate both panes and the rail
  ]) {
    const available = width * 160 / dpi - (hasRail ? DOCK_RAIL_INSET * 2 : 0);
    const result = pane(false, true, available, height * 160 / dpi - 40);
    assert.equal(result, expected);
    if (result) assert.ok(available - result - gap >= 360);
  }
});

test('tablet portrait and square windows stay full width, while a portrait fold can still show its pane', () => {
  const wide = 2880 / 2 - DOCK_RAIL_INSET * 2;
  assert.equal(pane(true, false, wide, 1920 / 2 - 40), 384);
  assert.equal(pane(true, false, 1920 / 2, 2880 / 2 - 40), 0);
  assert.equal(pane(true, false, 950, 950), 0);
  assert.equal(pane(true, false, 950, 920, false), 0, 'system insets must not turn portrait into landscape');
  assert.equal(pane(true, false, 800, 840, true), 320, 'the dock can reduce usable width');
  assert.equal(pane(false, true, 707, 734, false), 248);
  assert.equal(pane(true, false, 2400, 1280), 400);
  assert.equal(pane(true, true, 1200, 800), 360);
});

test('small, invalid or phone windows stay single-column while resizing across the minimum', () => {
  for (const size of [0, -1, NaN, Infinity, -Infinity]) {
    assert.equal(pane(true, false, size, 800), 0);
    assert.equal(pane(false, true, 900, size), 0);
  }
  assert.equal(pane(false, false, 1440, 960), 0);
  assert.equal(pane(false, true, 1000, 359), 0);
  for (const [tablet, min] of [[true, 320], [false, 248]]) {
    const threshold = 360 + gap + min;
    assert.equal(pane(tablet, !tablet, threshold - 0.1, 640), 0);
    assert.equal(pane(tablet, !tablet, threshold, 640), min);
    for (let width = threshold; width <= 1800; width++) {
      const side = pane(tablet, !tablet, width, 480);
      assert.ok(side >= min && side <= 400 && width - gap - side >= 360);
      assert.equal(side % 4, 0);
    }
  }
});

const region = (...creaseRects) => ({ displayId: 0, creaseRects });
const vertical = { left: 1090, top: 0, width: 30, height: 2416 };
const horizontal = { left: 0, top: 1090, width: 2416, height: 30 };

test('live display pixels map to padded vp bounds in both orientations without rotating twice', () => {
  display.getCurrentFoldCreaseRegion = () => region({ ...vertical, left: 1050 });
  screen.getLiveCreaseRegion = () => region(vertical);
  assert.deepEqual({ ...hinge(707.2, 773.12) }, { horizontal: false, start: 340, end: 367 });
  Object.assign(screen, { width: 2416, height: 2210, rotation: 1 });
  screen.getLiveCreaseRegion = () => region(horizontal);
  assert.deepEqual({ ...hinge(773.12, 707.2) }, { horizontal: true, start: 321, end: 386 });
  screen.rotation = 3;
  assert.deepEqual({ ...hinge(773.12, 707.2) }, { horizontal: true, start: 321, end: 386 });
});

test('unrotated legacy geometry follows 90 and 270 degree rotations, with room on both sides', () => {
  screen.getLiveCreaseRegion = () => { throw Error('not supported'); };
  display.getCurrentFoldCreaseRegion = () => region({ ...vertical, left: 1050 });
  Object.assign(screen, { width: 2416, height: 2210, rotation: 1 });
  assert.deepEqual({ ...hinge(773, 707) }, { horizontal: true, start: 308, end: 373 });
  screen.rotation = 3;
  assert.deepEqual({ ...hinge(773, 707) }, { horizontal: true, start: 334, end: 399 });
  Object.assign(screen, { width: 2210, height: 2416, rotation: 0 });
  display.getCurrentFoldCreaseRegion = () => region({ ...vertical, left: 1000 });
  assert.equal(hinge(707, 773), undefined, '320vp before padding is not enough for the week');
  display.getCurrentFoldCreaseRegion = () => region({ ...vertical, left: 1800 });
  assert.equal(hinge(707, 773), undefined, 'the secondary pane must fit too');
});

test('missing crease data uses the physical midpoint, including root areas shortened by system bars', () => {
  assert.deepEqual({ ...hinge(707.2, 734.08) }, { horizontal: false, start: 345, end: 362 });
  screen.getLiveCreaseRegion = () => ({ displayId: 5, creaseRects: [vertical] });
  display.getCurrentFoldCreaseRegion = () => region();
  Object.assign(screen, { width: 2416, height: 2210, rotation: 1 });
  assert.deepEqual({ ...hinge(773, 668) }, { horizontal: true, start: 321, end: 386 });
  display.getCurrentFoldCreaseRegion = () => { throw Error('unavailable'); };
  assert.equal(hinge(773, 707).horizontal, true);
  Object.assign(screen, { width: 2120, height: 1320, rotation: 0, densityPixels: 3 });
  assert.equal(hinge(2120 / 3, 440), undefined, 'no guessed crease on compact screens');
});

test('hover is disabled on covers, half-width or half-height windows, flips, tablets and other postures', () => {
  for (const [width, height] of [[350, 773], [707, 380], [620, 570], [680, 773], [707, 690], [0, 0],
    [NaN, 773], [707, Infinity], [773, 707]]) assert.equal(hinge(width, height), undefined);
  for (const status of [0, 1, 2, 11, 12, 23]) {
    display.getFoldStatus = () => status;
    assert.equal(hinge(707, 773), undefined);
  }
  display.getFoldStatus = () => 3;
  for (const mode of [0, 2, 3, 4]) {
    display.getFoldDisplayMode = () => mode;
    assert.equal(hinge(707, 773), undefined);
  }
  display.getFoldDisplayMode = () => 1;
  Object.assign(screen, { width: 1136, height: 2690 });
  assert.equal(hinge(1136 / 3.125, 2690 / 3.125), undefined);
  deviceInfo.deviceType = 'tablet';
  let calls = 0;
  display.getFoldDisplayMode = () => { calls++; return 1; };
  assert.equal(hinge(707, 773), undefined);
  display.getFoldStatus = () => 1;
  assert.equal(inner(), false);
  assert.equal(calls, 0);
});

test('on a tri-fold only the bent axis is selected; unfolding restores the normal pane', () => {
  Object.assign(screen, { width: 3184, height: 2232, densityPixels: 2.875 });
  display.getFoldDisplayMode = () => 5;
  screen.getLiveCreaseRegion = () => region({ left: 2100, top: 0, width: 32, height: 2232 },
    { left: 1052, top: 0, width: 32, height: 2232 });
  display.getFoldStatus = () => 21;
  const second = hinge(1107.5, 776.3);
  assert.ok(second.start >= 320 && second.end < 400);
  display.getFoldStatus = () => 13;
  assert.ok(hinge(1107.5, 776.3).start > 700);
  screen.rotation = 2;
  assert.deepEqual(hinge(1107.5, 776.3), second);
  display.getFoldStatus = () => 11;
  assert.equal(hinge(1107.5, 776.3), undefined);
  assert.equal(inner(), true);
});

function homeFixture() {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const methods = home.slice(home.indexOf('  private availablePaneWidth('), home.indexOf('  private adaptiveGridWidth('));
  const rotation = home.slice(home.indexOf('  private syncFoldRotation('), home.indexOf('  private syncDockLayout('));
  const js = ts.transpileModule(`class Home {
    homeWidth = 773; homeHeight = 707; currentTimetable = {}; timetableInner = false;
    statusBarInset = 39; navBarInset = 14; currentTab = 1; pageVisible = true;
    paneHidden = false; foldRotationActive = false;
    railGutter() { return 0; }
    ${methods}
    ${rotation}
  }`, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText;
  return new Function('deviceInfo', 'timetablePaneWidth', 'HitaDesign', 'window', 'TAB_TIMETABLE', 'canIUse',
    js + '; return new Home()')(deviceInfo, pane, design.HitaDesign,
    { Orientation: { UNSPECIFIED: 0, AUTO_ROTATION_RESTRICTED: 8 } }, 1, () => true);
}

test('hover keeps a right sidebar, and only a vertical crease overrides collapse', () => {
  const page = homeFixture();
  page.hinge = { horizontal: true, start: 321, end: 386 };
  assert.equal(page.paneWidth(), 248);
  assert.equal(page.paneSpace(), 248 + gap);
  page.paneHidden = true;
  assert.equal(page.paneSpace(), 0);
  Object.assign(page, { homeWidth: 707, homeHeight: 773, hinge: { horizontal: false, start: 345, end: 362 } });
  assert.equal(page.homeWidth - page.paneSpace(), 345);
  assert.equal(page.homeWidth - page.paneWidth(), 362);
  page.hinge = undefined;
  page.timetableInner = true;
  assert.equal(page.paneSpace(), 0);
  page.paneHidden = false;
  assert.equal(page.paneWidth(), 248);
  page.timetableInner = false;
  deviceInfo.deviceType = 'tablet';
  assert.equal(page.paneWidth(), 0);
  Object.assign(page, { homeWidth: 1440, homeHeight: 960 });
  assert.equal(page.paneWidth(), 400);
  Object.assign(page, { homeWidth: 960, homeHeight: 1440 });
  assert.equal(page.availablePaneWidth(), 0);
});

test('fold rotation follows the system lock only on the inner timetable and restores the host setting', () => {
  const page = homeFixture();
  let current = 0;
  const calls = [];
  const main = {
    getPreferredOrientation: () => current,
    setPreferredOrientation: async mode => { current = mode; calls.push(mode); }
  };
  page.getUIContext = () => ({ getHostContext: () => ({ windowStage: { getMainWindowSync: () => main } }) });
  page.syncFoldRotation();
  page.timetableInner = true;
  page.syncFoldRotation();
  page.syncFoldRotation();
  page.timetableInner = false;
  page.hinge = { horizontal: true };
  page.syncFoldRotation();
  assert.deepEqual(calls, [8]);
  page.currentTab = 0;
  page.syncFoldRotation();
  assert.deepEqual(calls, [8, 0]);
  page.currentTab = 1;
  current = 3;
  page.syncFoldRotation();
  assert.equal(current, 3);
  current = 0;
  page.syncFoldRotation();
  page.hinge = undefined;
  page.syncFoldRotation();
  assert.deepEqual(calls, [8, 0, 8, 0]);
});

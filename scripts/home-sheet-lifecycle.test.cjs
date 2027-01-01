const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const home = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/pages/Home.ets'), 'utf8')
  .replace(/\r\n/g, '\n');
function slice(start, end) {
  const from = home.indexOf(start);
  const to = home.indexOf(end, from);
  assert.ok(from >= 0 && to > from, start);
  return home.slice(from, to);
}
function deferred() {
  let resolve;
  const promise = new Promise(done => { resolve = done; });
  return { promise, resolve };
}
const flush = async () => { for (let i = 0; i < 10; i++) await Promise.resolve(); };
const Status = { SAVED: 'saved', CHECKING: 'checking', CONNECTED: 'connected', EXPIRED: 'expired', UNKNOWN: 'unknown' };

function tapLocalDataLoginIcon(page, count = 7) {
  for (let tap = 0; tap < count; tap++) page.onLocalDataLoginIconTap();
}

function harness() {
  const state = {
    lastReads: 0, reads: 0, toasts: [], topPage: 'AssistantPage', webCleared: 0, refreshes: 0,
    keyboardModes: [], cardCleared: 0,
    loadLast: async () => 'WEIHAI',
    load: async campus => ({ campus, name: 'Current session' }),
    clear: async () => {},
    checks: [],
    verify: async () => Status.CONNECTED
  };
  const store = {
    async loadLastCampus() { assert.fail('Home sheet must not read eas_last_campus'); },
    async setLastCampus() { assert.fail('Home sheet must not mutate eas_last_campus'); },
    async loadSheetCampus() { state.lastReads++; return state.loadLast(); },
    async setSheetCampus(campus) { state.sheetSet = campus; },
    async load(campus) { state.reads++; return state.load(campus); },
    async clear(campus) { return state.clear(campus); }
  };
  const context = {
    setKeyboardAvoidMode(mode) { state.keyboardModes.push(mode); },
    refreshSummaries() { state.refreshes++; },
    getPromptAction: () => ({ showToast: item => state.toasts.push(item.message) }),
    getRouter: () => ({ getState: () => ({ name: state.topPage }) })
  };
  const binding = slice('.bindSheet($$this.activeSheetVisible,', '\n  @Builder\n  activeSheet()');
  const sheetLayout = binding.slice(binding.indexOf('height:'), binding.indexOf('dragBar:'));
  const dismissal = binding.slice(binding.indexOf('onWillDismiss:'), binding.indexOf('onWillDisappear:'));
  const callback = name => {
    const match = binding.match(new RegExp(`${name}: \\(\\) => \\{([\\s\\S]*?)\\n      \\}`));
    assert.ok(match, name);
    return match[1];
  };
  const animation = home.match(/\.onAnimationStart\([^\n]+=> \{([\s\S]*?)\n    \}\)/);
  assert.ok(animation);
  const showPage = slice('  async onPageShow(): Promise<void> {', '    this.widgetBackgroundSet =');
  const code = `
    const DAY_MS = 86400000;
    const DismissReason = { PRESS_BACK: 'back' };
    class Home {
      pageVisible = true;
      currentTab = 2;
      selectedNav = 2;
      tabTransitionRunning = false;
      activeSheetVisible = false;
      sessionSheetOpen = false;
      sessionDemoVisible = false;
      localDataLoginTaps = 0;
      campusWebsiteNoticeOpen = false;
      sessionWebVisible = false;
      courseSheetOpen = false;
      calendarExportSheetOpen = false;
      sessionSheetLoading = false;
      sheetRequestGeneration = 0;
      sessionSheetCampus = 'WEIHAI';
      sessionSheetStudentType = '1';
      sessionStudentTypeManuallySelected = false;
      sessionSheetInfo;
      sessionSheetStatus = Status.UNKNOWN;
      sessionInfo;
      selectedCourse;
      calendarExportTimetable;
      courseDeleteEffects = { resume() {}, pause() {} };
      finishCourseSheetDismissal() {}
      resetDockInteraction() {}
      ${slice('  private stopTodayDeckAnimator()', '  private beginTodayDeckDrag(')}
      dockHandObserver = { stop() {} };
      syncDockLayout() {}
      getUIContext() { return context; }
      stopTimetableMarquee() {}
      startTimetableMarquee() {}
      stopClock() {}
      startClock() {}
      async refreshSummaries() { context.refreshSummaries(); }
      onPageShow() { ${showPage.slice(showPage.indexOf('{') + 1)} }
      sheetLayout() { return { ${sheetLayout} }; }
      dismissal() { return { ${dismissal} }; }
      willDisappear() { ${callback('onWillDisappear')} }
      didDisappear() { ${callback('onDisappear')} }
      startTabAnimation(index, targetIndex) { ${animation[1]} }
      ${slice('  onPageHide()', '  private onAppearanceChanged()')}
      ${slice('  private selectTab(', '  private dockPageInset()')}
      ${slice('  private pageWeek(', '  private setTimelineMonday(')}
      ${slice('  private holidayWeek()', '  private weekInRange(')}
      ${slice('  private openTimetableEntry(', '  private requestCalendarExport()')}
      ${slice('  private static campusName(', '  build()')}
    }
  `;
  const compiled = ts.transpileModule(code, {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const page = new Function('context', 'EasSessionStore', 'EasCampus', 'KeyboardAvoidMode',
    'TAB_TIMETABLE', 'EasSessionStatus', 'EasDataProvider', 'EasApiClient', 'Status', 'EasWebLoginState',
    'SheetSize', 'ScrollSizeMode', 'SheetKeyboardAvoidMode', 'HitaDesign', 'EasStudentType', 'CampusCardClient',
    compiled + '; return new Home();')(
    context, { getInstance: () => store },
    { WEIHAI: 'WEIHAI', BENBU: 'BENBU', SHENZHEN: 'SHENZHEN' }, { OFFSET: 'offset', NONE: 'none' }, 1,
    Status, class {
      async checkSessionStatus(session) { state.checks.push(session); return state.verify(session); }
    }, class {}, Status, { clear: async campus => { state.webCleared++; state.clearedCampus = campus; } },
    { FIT_CONTENT: 'fit', MEDIUM: 'medium', LARGE: 'large' }, { CONTINUOUS: 'continuous' },
    { TRANSLATE_AND_SCROLL: 'translate-and-scroll', TRANSLATE_AND_RESIZE: 'translate-and-resize', NONE: 'none' }, { spaceLg: 24 }, { GRAD: 'GRAD' },
    { clearShenzhenLogin: async () => { state.cardCleared++; } });
  return { page, state };
}

test('campus account panel restores the saved student type only for Weihai and Benbu', async () => {
  const { page, state } = harness();
  state.load = async campus => ({ campus, stutype: 'GRAD' });
  await page.openSessionSheet();
  assert.equal(page.sessionSheetCampus, 'WEIHAI');
  assert.equal(page.sessionSheetStudentType, '2');
  await page.selectSessionCampus('BENBU');
  assert.equal(page.sessionSheetStudentType, '2');
  await page.selectSessionCampus('SHENZHEN');
  assert.equal(page.sessionSheetStudentType, '1');
  const panel = slice('  sessionSheet()', '  sessionCampusSelector(');
  assert.match(panel, /if \(this\.sessionSheetCampus !== 'SHENZHEN'\) \{\s*Column\(\) \{\s*CourseModeSegment\(\{\s*labels: \['本科', '研究生'\],\s*selectedIndex: this\.sessionSheetStudentType === '2' \? 1 : 0,\s*onSelect: \(index: number\) => this\.selectSessionStudentType\(index\)/);
});

test('a manual student type selection survives a pending campus account load', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  const pending = deferred();
  state.load = campus => campus === 'BENBU' ? pending.promise : Promise.resolve({ campus, stutype: 'GRAD' });
  const selecting = page.selectSessionCampus('BENBU');
  assert.equal(page.sessionSheetLoading, true);
  page.selectSessionStudentType(1);
  assert.equal(page.sessionSheetStudentType, '2');
  page.selectSessionStudentType(0);
  assert.equal(page.sessionSheetStudentType, '1');
  pending.resolve({ campus: 'BENBU', stutype: 'GRAD' });
  await selecting;
  assert.equal(page.sessionSheetStudentType, '1');
  await page.selectSessionCampus('WEIHAI');
  assert.equal(page.sessionSheetStudentType, '2');
});

test('native dismissal synchronizes visibility immediately and has no default session-sheet fallback', () => {
  assert.match(home, /\.bindSheet\(\$\$this\.activeSheetVisible,/);
  const active = slice('  activeSheet()', '  calendarExportConfirmationSheet(');
  assert.match(active, /else if \(this\.sessionSheetOpen\) \{\s*this\.sessionSheet\(\)/);
  assert.doesNotMatch(active, /else \{\s*this\.sessionSheet\(\)/);
  assert.match(slice('  aboutToDisappear()', '  private startClock()'), /this\.closeActiveSheet\(\)/);
  assert.match(slice('  private openCourseAt(', '  private eventDetailEndTime('), /!this\.canOpenSheet\(\)/);
});

test('closing any sheet cannot flash it on a tab change, while its exit content stays stable', () => {
  for (const kind of ['session', 'course', 'calendarExport']) {
    const { page } = harness();
    page[`${kind}SheetOpen`] = true;
    page.activeSheetVisible = true;
    const course = { id: 'course' };
    const timetable = { id: 'timetable' };
    page.selectedCourse = course;
    page.calendarExportTimetable = timetable;
    page.willDisappear();
    assert.equal(page.activeSheetVisible, false);
    assert.equal(page[`${kind}SheetOpen`], true);
    assert.equal(page.selectedCourse, course);
    assert.equal(page.canOpenSheet(), false, 'do not reopen while the old sheet is closing');
    page.selectTab(1);
    assert.equal(page.activeSheetVisible, false);
    page.didDisappear();
    for (const flag of ['session', 'course', 'calendarExport']) {
      assert.equal(page[`${flag}SheetOpen`], false);
    }
    assert.equal(page.selectedCourse, undefined);
    assert.equal(page.calendarExportTimetable, undefined);
    page.selectTab(2);
    page.selectTab(1);
    assert.equal(page.activeSheetVisible, false);
    assert.equal(page.canOpenSheet(), true, 'a fresh user action can open a new sheet');
  }
});

test('the timetable plus menu opens the course, exam and personal event editors on the viewed week', () => {
  const plus = slice("SymbolGlyph($r('sys.symbol.plus'))", 'placement: Placement.BottomRight');
  const menu = plus.match(/\.bindMenu\((\[[\s\S]*?\]),/);
  assert.ok(menu);
  const { page } = harness();
  const types = { CLASS: 'CLASS', EXAM: 'EXAM', OTHER: 'OTHER' };
  const entries = new Function('EasEventType', 'return ' + menu[1]).call(page, types);
  assert.deepEqual(entries.map(entry => entry.value), ['添加课程', '添加考试', '添加日程', '安排自习']);
  page.currentTimetable = { id: 'selected' };
  page.timetableWeek = 19;
  for (const [index, type] of Object.values(types).entries()) {
    entries[index].action();
    assert.deepEqual(page.timetableEntry, { type, timetableId: 'selected', week: 19 });
    page.willDisappear();
    page.didDisappear();
  }
  const editor = slice('EventEditorForm({', 'onCancel: () => this.closeActiveSheet()');
  assert.match(editor, /initialType: this\.timetableEntry\.type/);
  assert.match(editor, /targetTimetableId: this\.timetableEntry\.timetableId/);
  assert.match(editor, /targetWeek: this\.timetableEntry\.week/);
  entries[3].action();
  assert.equal(page.academicPanelKind, 9);
  assert.equal(page.sheetLayout().height, 'large');
  page.willDisappear();
  page.didDisappear();
  assert.equal(page.canOpenSheet(), true);
});

test('timetable additions retain the displayed week, editor type and detents until dismissal finishes', () => {
  const { page } = harness();
  page.currentTimetable = { id: 'viewed' };
  page.timetableWeek = 7;
  for (const type of ['CLASS', 'EXAM', 'OTHER']) {
    page.openTimetableEntry(type);
    assert.equal(page.activeSheetVisible, true);
    assert.deepEqual(page.timetableEntry, { type, timetableId: 'viewed', week: 7 });
    const layout = page.sheetLayout();
    assert.equal(layout.height, 'medium');
    assert.deepEqual(layout.detents, ['medium', 'large']);
    page.willDisappear();
    page.openTimetableEntry('other');
    assert.equal(page.timetableEntry.type, type);
    assert.deepEqual(page.sheetLayout(), layout);
    page.didDisappear();
    assert.equal(page.timetableEntry, undefined);
    assert.equal(page.canOpenSheet(), true);
  }
});

test('a holiday uses the adjacent grid without writing a new class into that term', () => {
  const { page, state } = harness();
  const start = new Date(2026, 7, 31).getTime();
  page.currentTimetable = { id: 'autumn', startTime: start };
  page.timetableWeek = 21;
  page.timeline = { termAt(monday) {
    assert.equal(monday, start + 20 * 7 * 86400000);
    return undefined;
  } };
  page.openTimetableEntry('CLASS');
  assert.equal(page.activeSheetVisible, false);
  assert.equal(page.timetableEntry, undefined);
  assert.match(state.toasts[0], /假期/);
});

test('switching away and back invalidates a pending last-campus read instead of reopening More', async () => {
  const { page, state } = harness();
  const pending = deferred();
  state.loadLast = () => pending.promise;
  const opening = page.openSessionSheet();
  page.selectTab(1);
  page.selectTab(2);
  pending.resolve('BENBU');
  await opening;
  assert.equal(page.activeSheetVisible, false);
  assert.equal(page.sessionSheetOpen, false);
  assert.equal(state.reads, 0);
  state.loadLast = async () => 'WEIHAI';
  await page.openSessionSheet();
  assert.equal(page.sessionSheetOpen, true);
});

test('late session data cannot present a popup after tab animation or route hiding', async () => {
  for (const leave of [page => page.startTabAnimation(2, 1), page => page.onPageHide()]) {
    const { page, state } = harness();
    const pending = deferred();
    state.load = () => pending.promise;
    const opening = page.openSessionSheet();
    await flush();
    assert.equal(state.reads, 1);
    leave(page);
    pending.resolve({ campus: 'WEIHAI', name: 'Late' });
    await opening;
    assert.equal(page.activeSheetVisible, false);
    assert.equal(page.sessionSheetInfo, undefined);
    assert.equal(page.sessionSheetLoading, false);
  }
});

test('rapid taps use one request, and a stale request cannot unlock or overwrite a later one', async () => {
  const { page, state } = harness();
  const old = deferred();
  const fresh = deferred();
  state.load = () => old.promise;
  const first = page.openSessionSheet();
  await flush();
  await page.openSessionSheet();
  assert.equal(state.lastReads, 1);
  page.selectTab(1);
  page.selectTab(2);
  state.load = () => fresh.promise;
  const second = page.openSessionSheet();
  await flush();
  old.resolve({ campus: 'BENBU', name: 'Old' });
  await first;
  assert.equal(page.activeSheetVisible, false);
  assert.equal(page.sessionSheetLoading, true);
  fresh.resolve({ campus: 'WEIHAI', name: 'New' });
  await second;
  assert.equal(page.sessionSheetInfo.name, 'New');
  assert.equal(page.sessionSheetLoading, false);
  assert.equal(page.activeSheetVisible, true);
});

test('session read failure stays closed and the next attempt remains usable', async () => {
  const { page, state } = harness();
  state.load = async () => { throw Error('Unavailable'); };
  await page.openSessionSheet();
  assert.equal(page.activeSheetVisible, false);
  assert.equal(page.sessionSheetLoading, false);
  assert.equal(state.toasts.length, 1);
  state.load = async () => undefined;
  await page.openSessionSheet();
  assert.equal(page.activeSheetVisible, true);
  page.beginSessionLogin();
  assert.equal(page.sessionWebVisible, true);
  assert.equal(page.sessionSheetOpen, true);
  assert.equal(page.activeSheetVisible, true);
});

test('late campus selection and login clicks cannot update or reopen a dismissed session sheet', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  const pending = deferred();
  state.load = () => pending.promise;
  const selecting = page.selectSessionCampus('BENBU');
  page.willDisappear();
  page.beginSessionLogin();
  assert.equal(page.activeSheetVisible, false);
  assert.equal(page.sessionWebVisible, false);
  page.didDisappear();
  pending.resolve({ campus: 'BENBU', name: 'Late' });
  await selecting;
  assert.equal(page.sessionSheetInfo, undefined);
});

test('going to the background keeps an open sheet, while a pushed page still closes it', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  state.topPage = 'Home';
  page.onPageHide();
  assert.equal(page.activeSheetVisible, true, 'reading an SMS code must not end the login');
  state.topPage = 'AssistantPage';
  page.onPageHide();
  assert.equal(page.activeSheetVisible, false);
});

test('logout signs the web views out and only Shenzhen logout clears the direct card login', async () => {
  for (const campus of ['WEIHAI', 'BENBU', 'SHENZHEN']) {
    const { page, state } = harness();
    state.loadLast = async () => campus;
    await page.openSessionSheet();
    await page.logoutSession();
    assert.equal(state.webCleared, 1);
    assert.equal(state.clearedCampus, campus);
    assert.equal(state.cardCleared, campus === 'SHENZHEN' ? 1 : 0);
  }
});

test('a late logout does not close a newly opened course detail', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  const pending = deferred();
  state.clear = () => pending.promise;
  const logout = page.logoutSession();
  page.willDisappear();
  page.didDisappear();
  page.selectTab(1);
  page.courseSheetOpen = true;
  page.selectedCourse = { id: 'current-course' };
  page.activeSheetVisible = true;
  pending.resolve();
  await logout;
  assert.equal(page.activeSheetVisible, true);
  assert.equal(page.courseSheetOpen, true);
});

test('switching campus ignores out-of-order results and recovers from a failed read', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  const old = deferred();
  state.load = () => old.promise;
  const selecting = page.selectSessionCampus('BENBU');
  state.load = async () => { throw Error('Read failed'); };
  await page.selectSessionCampus('SHENZHEN');
  old.resolve({ campus: 'BENBU' });
  await selecting;
  assert.equal(page.sessionSheetCampus, 'SHENZHEN');
  assert.equal(page.sessionSheetInfo, undefined);
  assert.equal(page.activeSheetVisible, true);
  assert.equal(state.toasts.length, 1);
  state.load = async campus => ({ campus });
  await page.selectSessionCampus('BENBU');
  assert.equal(page.sessionSheetInfo.campus, 'BENBU');
});


test('display settings keep their close guard until dismissal finishes', () => {
  const { page } = harness();
  page.timetableDisplayOpen = true;
  page.activeSheetVisible = true;
  page.willDisappear();
  assert.equal(page.canOpenSheet(), false);
  assert.equal(page.timetableDisplayOpen, true);
  page.didDisappear();
  assert.equal(page.timetableDisplayOpen, false);
  assert.equal(page.canOpenSheet(), true);
});

test('opening and reopening account sheet reads saved expiry without network probes or clearing data', async () => {
  const { page, state } = harness();
  let clears = 0;
  state.clear = async () => { clears++; };
  state.verify = () => { assert.fail('account sheet must not probe'); };
  state.load = async campus => ({ campus, name: 'Current session', loginExpired: true });
  await page.openSessionSheet();
  assert.equal(page.activeSheetVisible, true);
  assert.equal(page.sessionSheetStatus, Status.EXPIRED);
  assert.equal(page.sessionSheetInfo.name, 'Current session');
  page.willDisappear(); page.didDisappear();
  await page.openSessionSheet();
  assert.equal(page.sessionSheetStatus, Status.EXPIRED);
  assert.equal(clears, 0);
  assert.equal(state.checks.length, 0);
});

test('account sheet displays independent saved campus states and ignores late reads', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  assert.equal(page.sessionSheetStatus, Status.SAVED);
  const old = deferred();
  state.load = () => old.promise;
  const pending = page.selectSessionCampus('BENBU');
  state.load = async campus => ({ campus, loginExpired: false });
  await page.selectSessionCampus('SHENZHEN');
  old.resolve({ campus: 'BENBU', loginExpired: true }); await pending;
  assert.equal(page.sessionSheetCampus, 'SHENZHEN');
  assert.equal(page.sessionSheetStatus, Status.SAVED);
  assert.equal(state.checks.length, 0);
});

test('missing session and completed relogin use local state without automatic validation', async () => {
  const { page, state } = harness();
  state.load = async () => undefined;
  await page.openSessionSheet();
  assert.equal(page.sessionSheetInfo, undefined);
  assert.equal(page.sessionWebVisible, false);
  page.beginSessionLogin();
  assert.equal(page.sessionWebVisible, true);
  page.willDisappear(); page.didDisappear();
  state.load = async campus => ({ campus, loginExpired: false });
  await page.openSessionSheet();
  assert.equal(page.sessionSheetStatus, Status.SAVED);
  assert.equal(page.sessionWebVisible, false);
  assert.equal(state.checks.length, 0);
  assert.doesNotMatch(home, /checkSessionStatus\(|verifySessionSheet\(/);
});

test('campus notice is reachable before selecting a campus and normal login opens the genuine Web', () => {
  const account = slice('  sessionSheet()', '  sessionCampusSelector(');
  assert.match(account, /if \(this\.sessionWebVisible\) \{\s*EasLoginPage\(/);
  assert.match(account, /active: this\.activeSheetVisible && this\.sessionSheetOpen/);
  assert.match(account, /label: '网页登录'[\s\S]*this\.beginSessionLogin\(\)/);
  assert.match(account, /title: '说明'[\s\S]*showCampusWebsiteNotice\(\)[\s\S]*Text\('认证校区'\)/);
  assert.match(home, /title: '校方网页访问说明'/);
  assert.match(account, /if \(this\.sessionDemoVisible\) \{\s*EasLocalDataConfirmation\([\s\S]*onConfirmed:[^\n]*this\.onSessionLoggedIn/);
  assert.match(account, /SymbolGlyph\(\$r\('sys\.symbol\.lock_shield'\)\)[^}]*\}\s*[^{}]*\.onClick\(\(\) => this\.onLocalDataLoginIconTap\(\)\);\s*Column\(\) \{\s*Text\('登录教务系统'\)/);
  assert.doesNotMatch(account, /label: '使用本地数据'/);
  assert.match(account, /Text\(this\.sessionSheetInfo\.demoMode \? '本地数据'/);
  assert.match(home, /this\.sessionInfo\.demoMode \? '本地数据'/);
});

test('friend timetable opens at medium height, avoids the keyboard and restores the dock policy on dismissal', () => {
  const { page, state } = harness();
  page.openAcademicPanel(7);
  const layout = page.sheetLayout();
  assert.equal(layout.height, 'medium');
  assert.deepEqual(layout.detents, ['medium', 'large']);
  assert.equal(layout.keyboardAvoidMode, 'translate-and-resize');
  assert.equal(state.keyboardModes.at(-1), 'offset');
  page.friendPanelBack = () => true;
  page.willDisappear();
  page.didDisappear();
  assert.equal(page.friendPanelBack, undefined);
  assert.equal(state.keyboardModes.at(-1), 'none');
  page.openImportTimetableSheet();
  assert.equal(page.sheetLayout().height, 'large');
  assert.equal(page.sheetLayout().keyboardAvoidMode, undefined);
});

test('自习预览按返回键回到推荐，保存期间阻止返回、滑动和遮罩退出', () => {
  for (const reason of ['back', 'swipe', 'mask']) {
    const { page } = harness();
    page.openAcademicPanel(9);
    let preview = true;
    page.studyPanelBack = () => { const consumed = preview; preview = false; return consumed; };
    const sheet = page.dismissal();
    assert.equal(sheet.shouldDismiss, undefined);
    const action = { reason, dismiss: () => page.willDisappear() };
    page.learningBusy = true;
    sheet.onWillDismiss(action);
    assert.equal(page.activeSheetVisible, true);
    assert.equal(preview, true);
    page.learningBusy = false;
    sheet.onWillDismiss(action);
    if (reason === 'back') {
      assert.equal(preview, false);
      assert.equal(page.activeSheetVisible, true);
      sheet.onWillDismiss(action);
    }
    assert.equal(page.activeSheetVisible, false);
    page.didDisappear();
    assert.equal(page.studyPanelBack, undefined);
  }
});

test('import handles back inside a subview, while swipe and mask close the entire sheet', () => {
  for (const reason of ['back', 'swipe', 'mask']) {
    const { page } = harness();
    page.openImportTimetableSheet();
    let inside = true;
    page.importPanelBack = () => {
      if (!inside) return false;
      inside = false;
      return true;
    };
    const action = { reason, dismiss: () => page.willDisappear() };
    page.dismissal().onWillDismiss(action);
    if (reason === 'back') {
      assert.equal(inside, false);
      assert.equal(page.activeSheetVisible, true);
      page.dismissal().onWillDismiss(action);
    } else {
      assert.equal(inside, true, 'do not replace the closing content with the import form');
    }
    assert.equal(page.activeSheetVisible, false);
    assert.equal(page.importTimetableSheetOpen, true);
    assert.equal(page.sheetLayout().height, 'large');
    page.didDisappear();
    assert.equal(page.importTimetableSheetOpen, false);
    assert.equal(page.importPanelBack, undefined);
    page.openImportTimetableSheet();
    assert.equal(page.activeSheetVisible, true);
    page.dismissal().onWillDismiss(action);
    assert.equal(page.activeSheetVisible, false);
  }
});

test('saving from the importer blocks every dismissal path and a drag springs back', () => {
  const { page } = harness();
  for (const removed of [6, 8]) {
    page.openAcademicPanel(removed);
    assert.equal(page.activeSheetVisible, false);
  }
  page.openImportTimetableSheet();
  page.importPanelBusy = true;
  page.importPanelBack = () => assert.fail('the active import must remain visible');
  const sheet = page.dismissal();
  for (const reason of ['back', 'swipe', 'mask']) {
    sheet.onWillDismiss({ reason, dismiss: () => assert.fail('must not dismiss while saving') });
  }
  let rebounds = 0;
  sheet.onWillSpringBackWhenDismiss({ springBack: () => { rebounds++; } });
  assert.equal(rebounds, 1);
  page.closeActiveSheet();
  assert.equal(page.activeSheetVisible, true);
  page.importPanelBusy = false;
  sheet.onWillDismiss({ reason: 'swipe', dismiss: () => page.willDisappear() });
  assert.equal(page.activeSheetVisible, false);
  page.didDisappear();
  assert.equal(page.canOpenSheet(), true);
});

test('standalone import uses the saved table, preserves the form on experiment return and never opens selection', async () => {
  const root = path.resolve(__dirname, '../entry/src/main/ets');
  const panel = fs.readFileSync(path.join(root, 'feature/timetable/views/ImportTimetablePanel.ets'), 'utf8');
  const route = fs.readFileSync(path.join(root, 'pages/ImportTimetablePage.ets'), 'utf8');
  assert.doesNotMatch(panel, /\.bindSheet\(/);
  const code = 'class Panel {' +
    panel.slice(panel.indexOf('  async aboutToAppear()'), panel.indexOf('  private closeTimer:')) +
    panel.slice(panel.indexOf('  private selectedTerm()'), panel.indexOf('  private selectedTermLabel()')) +
    '} class Route {' + route.slice(route.indexOf('  onBackPress()'), route.indexOf('  build()')) + '}';
  const js = ts.transpileModule(code, { compilerOptions: { target: ts.ScriptTarget.ES2020 } }).outputText;
  const session = { campus: 'WEIHAI', isLogin: () => true, getStudentType: () => '1' };
  const mocks = {
    EasCampus: { WEIHAI: 'WEIHAI', SHENZHEN: 'SHENZHEN' },
    EasSessionStore: { getInstance: () => ({ init() {}, loadLastCampus: () => session.campus, load: () => session }) },
    TimetableSelectionStore: { getInstance: () => ({ init() {}, load: () => 'saved' }) },
    RdbHelper: { getInstance: () => ({ init() {}, getTimetableById: () => undefined }) },
    isBenbuGraduate: () => false, EasApiClient: class {},
    EasDataProvider: class { async getAllTerms() { throw Error('term service unavailable'); } },
    EasUserMessages: { fromError: message => message }
  };
  const [view, page] = new Function(...Object.keys(mocks), js + '; return [new Panel(), new Route()];')(
    ...Object.values(mocks));
  const busy = [];
  Object.assign(view, { visible: true, importing: false, showingExperiments: false, presentedAsSheet: false, terms: [],
    selectedTermIndex: -1, closeTimer: -1, getUIContext: () => ({ getHostContext: () => ({}) }),
    onBusy: value => busy.push(value), onBackReady: handler => { page.importPanelBack = handler; } });
  await view.aboutToAppear();
  assert.equal(view.error, 'term service unavailable');
  assert.equal(view.timetableId, 'saved');
  view.openExperiments();
  assert.equal(view.showingExperiments, true, 'no term or calendar required');
  view.setBusy(true);
  assert.equal(page.onBackPress(), true);
  assert.equal(view.showingExperiments, true);
  view.setBusy(false);
  assert.deepEqual(busy, [true, false]);
  assert.equal(page.onBackPress(), true);
  assert.equal(view.showingExperiments, false);
  const term = {}, schedule = [{ from: '08:30' }], startTime = Date.now() + 20 * 86400000;
  Object.assign(view, { terms: [term], selectedTermIndex: 0, startTime, schedule, mergeIntoCurrent: true });
  view.openExperiments();
  assert.equal(view.showingExperiments, true);
  assert.equal(page.onBackPress(), true);
  assert.equal(view.showingExperiments, false);
  assert.equal(view.selectedTerm(), term);
  assert.equal(view.schedule, schedule);
  assert.equal(view.startTime, startTime);
  assert.equal(view.mergeIntoCurrent, true);
  session.campus = 'SHENZHEN';
  view.openExperiments();
  assert.equal(view.showingExperiments, false);
  assert.equal(page.onBackPress(), false);
});

test('the account panel stays compact and does not change Home keyboard avoidance', async () => {
  for (const dismiss of [page => page.closeActiveSheet(), page => page.willDisappear()]) {
    const { page, state } = harness();
    state.load = async () => undefined;
    page.onPageShow();
    assert.equal(state.keyboardModes.at(-1), 'none');
    await page.openSessionSheet();
    assert.equal(state.keyboardModes.at(-1), 'none');
    assert.equal(page.sheetLayout().keyboardAvoidMode, 'none');
    assert.equal(page.sheetLayout().height, 'fit');
    dismiss(page);
    assert.equal(state.keyboardModes.at(-1), 'none', 'do not reintroduce automatic avoidance during exit');
    page.didDisappear();
    assert.equal(state.keyboardModes.at(-1), 'none', 'restore the unchanged Home/dock policy');
  }
});

test('returning from the background retains account-sheet keyboard avoidance', async () => {
  const { page, state } = harness();
  state.topPage = 'Home';
  await page.openSessionSheet();
  page.onPageHide();
  assert.equal(page.sessionSheetOpen, true);
  assert.equal(page.activeSheetVisible, true);
  page.onPageShow();
  assert.equal(state.keyboardModes.at(-1), 'none', 'the compact account panel retains Home avoidance');
  page.beginSessionLogin();
  page.onPageHide();
  page.onPageShow();
  assert.equal(state.keyboardModes.at(-1), 'offset', 'the real web stage keeps the same avoidance scope');
});

test('local data confirmation uses the compact sheet and Home keyboard policy', async () => {
  const { page, state } = harness();
  state.load = async () => undefined;
  await page.openSessionSheet();
  tapLocalDataLoginIcon(page);
  assert.equal(page.sessionDemoVisible, true);
  assert.equal(page.sheetLayout().height, 'fit');
  assert.equal(page.sheetLayout().keyboardAvoidMode, 'none');
  assert.equal(state.keyboardModes.at(-1), 'none');
});

test('the shield counts taps within a sheet and works from every campus', async () => {
  const { page, state } = harness();
  state.load = async () => undefined;
  await page.openSessionSheet();
  tapLocalDataLoginIcon(page, 6);
  assert.equal(page.sessionDemoVisible, false);
  await page.selectSessionCampus('SHENZHEN');
  tapLocalDataLoginIcon(page, 6);
  assert.equal(page.sessionDemoVisible, false, 'switching campus resets the previous taps');
  page.willDisappear();
  page.didDisappear();
  for (const campus of ['SHENZHEN', 'WEIHAI', 'BENBU']) {
    state.loadLast = async () => campus;
    await page.openSessionSheet();
    tapLocalDataLoginIcon(page, 6);
    assert.equal(page.sessionDemoVisible, false);
    page.onLocalDataLoginIconTap();
    assert.equal(page.sessionDemoVisible, true);
    assert.equal(page.sessionSheetCampus, campus);
    assert.equal(page.sessionWebVisible, false);
    page.beginSessionLogin();
    assert.equal(page.sessionWebVisible, false, 'local confirmation stays in the account panel');
    page.willDisappear();
    page.didDisappear();
  }
});

test('local data confirmation stays mounted during dismissal and resets after exit', async () => {
  for (const dismiss of [page => page.closeActiveSheet(), page => {
    page.activeSheetVisible = false; // Native $$ binding updates before onWillDisappear.
    page.willDisappear();
  }]) {
    const { page, state } = harness();
    state.load = async () => undefined;
    await page.openSessionSheet();
    await page.selectSessionCampus('SHENZHEN');
    tapLocalDataLoginIcon(page);
    dismiss(page);
    assert.equal(page.activeSheetVisible && page.sessionSheetOpen, false, 'disable confirmation during exit');
    assert.equal(page.sessionDemoVisible, true, 'keep the confirmation panel during exit');
    page.didDisappear();
    await page.openSessionSheet();
    assert.equal(page.sessionDemoVisible, false);
  }
});

test('a late sheet dismissal cannot change the keyboard mode of a new routed page', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  page.onPageHide();
  assert.equal(page.activeSheetVisible, false);
  assert.equal(state.keyboardModes.at(-1), 'offset');
  const calls = state.keyboardModes.length;
  page.didDisappear();
  assert.equal(state.keyboardModes.length, calls, 'hidden Home must not write the next page keyboard policy');
  page.onPageShow();
  assert.equal(state.keyboardModes.at(-1), 'none');
});

test('failed and cancelled account-sheet opens do not change keyboard policy', async () => {
  const { page, state } = harness();
  page.onPageShow();
  const calls = state.keyboardModes.length;
  state.load = async () => { throw Error('Unavailable'); };
  await page.openSessionSheet();
  assert.equal(state.keyboardModes.length, calls);
  const pending = deferred();
  state.load = () => pending.promise;
  const opening = page.openSessionSheet();
  await flush();
  page.selectTab(1);
  pending.resolve(undefined);
  await opening;
  assert.equal(state.keyboardModes.length, calls);
});

test('a single login click opens the selected campus Web and keeps its height through exit', async () => {
  const { page, state } = harness();
  state.load = async () => undefined;
  page.beginSessionLogin();
  assert.equal(page.sessionWebVisible, false);
  await page.openSessionSheet();
  await page.selectSessionCampus('BENBU');
  assert.equal(page.sessionSheetCampus, 'BENBU');
  assert.equal(page.sheetLayout().height, 'fit');
  assert.equal(page.sheetLayout().detents, undefined);
  page.beginSessionLogin();
  assert.equal(page.sessionWebVisible, true);
  assert.equal(page.sessionDemoVisible, false);
  assert.equal(page.sheetLayout().height, 'large');
  assert.deepEqual(page.sheetLayout().detents, ['large', 'medium']);
  assert.equal(page.sheetLayout().scrollSizeMode, 'continuous');
  assert.equal(page.sheetLayout().keyboardAvoidMode, 'translate-and-scroll');
  page.willDisappear();
  assert.equal(page.sessionWebVisible, true);
  assert.equal(page.sheetLayout().height, 'large');
  page.didDisappear();
  assert.equal(page.sessionWebVisible, false);
  await page.openSessionSheet();
  assert.equal(page.sheetLayout().height, 'fit');
});

test('requesting relogin changes the existing sheet without network work and retains its mode until exit', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  const previous = page.sessionSheetInfo;
  const reads = state.reads;
  const generation = page.sheetRequestGeneration;
  page.beginSessionLogin();
  assert.equal(page.sessionWebVisible, true);
  assert.equal(page.sessionSheetInfo, previous);
  assert.equal(page.sessionSheetOpen, true);
  assert.equal(page.activeSheetVisible, true);
  assert.equal(page.sheetRequestGeneration, generation + 1);
  assert.equal(state.reads, reads);
  assert.equal(state.checks.length, 0);
  assert.equal(state.webCleared, 0);
  page.willDisappear();
  assert.equal(page.sessionWebVisible, true);
  assert.equal(page.sessionSheetOpen, true);
  assert.equal(page.activeSheetVisible, false);
  page.didDisappear();
  assert.equal(page.sessionWebVisible, false);
  assert.equal(page.sessionSheetOpen, false);
});

test('tapping the selected campus preserves the current input instance and outstanding local read', async () => {
  const { page, state } = harness();
  state.load = async () => undefined;
  await page.openSessionSheet();
  let generation = page.sheetRequestGeneration;
  let reads = state.reads;
  await page.selectSessionCampus('WEIHAI');
  assert.equal(page.sheetRequestGeneration, generation);
  assert.equal(page.sessionWebVisible, false);
  assert.equal(state.reads, reads);
  const pending = deferred();
  state.load = () => pending.promise;
  const selecting = page.selectSessionCampus('BENBU');
  generation = page.sheetRequestGeneration;
  reads = state.reads;
  await page.selectSessionCampus('BENBU');
  assert.equal(page.sheetRequestGeneration, generation);
  assert.equal(page.sessionSheetLoading, true);
  assert.equal(state.reads, reads);
  pending.resolve(undefined);
  await selecting;
  assert.equal(page.sessionWebVisible, false);
  assert.equal(page.sessionSheetLoading, false);
});

test('campus changes hide the previous form until the current local read completes', async () => {
  const { page, state } = harness();
  state.load = async () => undefined;
  await page.openSessionSheet();
  const old = deferred();
  const fresh = deferred();
  state.load = () => old.promise;
  const first = page.selectSessionCampus('BENBU');
  assert.equal(page.sessionSheetLoading, true);
  assert.equal(page.sessionWebVisible, false);
  state.load = () => fresh.promise;
  const second = page.selectSessionCampus('SHENZHEN');
  old.resolve(undefined);
  await first;
  assert.equal(page.sessionSheetCampus, 'SHENZHEN');
  assert.equal(page.sessionSheetLoading, true);
  assert.equal(page.sessionWebVisible, false);
  fresh.resolve(undefined);
  await second;
  assert.equal(page.sessionSheetLoading, false);
  assert.equal(page.sessionWebVisible, false);
  assert.equal(page.activeSheetVisible, true);
  assert.equal(state.webCleared, 0);
  assert.equal(state.checks.length, 0);
});

test('closing during a campus read preserves loading height and ignores the late result on reopen', async () => {
  const { page, state } = harness();
  await page.openSessionSheet();
  const old = deferred();
  state.load = () => old.promise;
  const selecting = page.selectSessionCampus('BENBU');
  page.willDisappear();
  assert.equal(page.sessionSheetLoading, true);
  assert.equal(page.sessionWebVisible, false);
  assert.equal(page.activeSheetVisible, false);
  page.didDisappear();
  assert.equal(page.sessionSheetLoading, false);
  state.load = async () => undefined;
  await page.openSessionSheet();
  old.resolve({ campus: 'BENBU', name: 'Old result' });
  await selecting;
  assert.equal(page.sessionSheetCampus, 'WEIHAI');
  assert.equal(page.sessionSheetInfo, undefined);
  assert.equal(page.sessionWebVisible, false);
  assert.equal(page.activeSheetVisible, true);
  assert.equal(page.sessionSheetLoading, false);
});

test('only a verified result for the visible selected campus closes the account sheet', async () => {
  const { page, state } = harness();
  state.load = async () => undefined;
  await page.openSessionSheet();
  await page.selectSessionCampus('BENBU');
  page.beginSessionLogin();
  page.onSessionLoggedIn('WEIHAI', { campus: 'WEIHAI' });
  page.onSessionLoggedIn('BENBU', { campus: 'WEIHAI' });
  assert.equal(page.activeSheetVisible, true);
  assert.equal(state.refreshes, 0);
  page.onSessionLoggedIn('BENBU', { campus: 'BENBU' });
  assert.equal(page.activeSheetVisible, false);
  assert.equal(state.refreshes, 1);
  page.onSessionLoggedIn('BENBU', { campus: 'BENBU' });
  assert.equal(state.refreshes, 1);
});

test('successful demo login closes the account sheet and imports its local timetable once', () => {
  const { page } = harness();
  page.sessionSheetCampus = 'WEIHAI';
  page.sessionDemoVisible = true;
  page.sessionSheetOpen = true;
  page.activeSheetVisible = true;
  let imports = 0;
  page.importTimetable = async () => { imports++; };
  page.onSessionLoggedIn('WEIHAI', { campus: 'WEIHAI', demoMode: true });
  assert.equal(page.activeSheetVisible, false);
  assert.equal(imports, 1);
  page.onSessionLoggedIn('WEIHAI', { campus: 'WEIHAI', demoMode: true });
  assert.equal(imports, 1);
});

test('switching campus in the account sheet uses sheet preference without touching last logged-in campus', async () => {
  const { page, state } = harness();
  state.load = async campus => campus === 'SHENZHEN' ? { campus, name: 'Shenzhen' } : undefined;
  page.sessionInfo = { campus: 'SHENZHEN', name: 'Shenzhen' };
  await page.openSessionSheet();
  assert.equal(page.sessionSheetCampus, 'SHENZHEN');
  await page.selectSessionCampus('WEIHAI');
  assert.equal(state.sheetSet, 'WEIHAI');
  await page.selectSessionCampus('BENBU');
  assert.equal(state.sheetSet, 'BENBU');
  page.willDisappear();
  page.didDisappear();
  await page.openSessionSheet();
  assert.equal(page.sessionSheetCampus, 'SHENZHEN');
  assert.equal(page.sessionSheetInfo.campus, 'SHENZHEN');
  page.willDisappear();
  page.didDisappear();
  page.sessionInfo = undefined;
  state.loadLast = async () => 'WEIHAI';
  await page.openSessionSheet();
  assert.equal(page.sessionSheetCampus, 'WEIHAI');
});

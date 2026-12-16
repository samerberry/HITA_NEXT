const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const pages = ['NoticesPage', 'ScorePage', 'ExamPage',
  'ImportTimetablePage', 'TimetableManagerPage', 'TimetableDetailPage', 'AddEventPage',
  'NewsPage', 'PortalsPage'];

test('all more pages use the shared navigation button, not text glyphs', () => {
  for (const page of pages) {
    const source = read(page === 'ImportTimetablePage' ? 'feature/timetable/views/ImportTimetablePanel.ets' : `pages/${page}.ets`);
    assert.match(source, /import \{ HeaderBackButton \}/, page);
    assert.match(source, /HeaderBackButton\(\{/, page);
    assert.doesNotMatch(source, /Text\(['"][<‹×]['"]\)/, page);
  }
  const home = read('pages/Home.ets');
  assert.equal((home.match(/HeaderBackButton\(\{/g) || []).length, 1);
  assert.doesNotMatch(home, /sheetCloseButton/);
});

test('the shared button keeps the reference style and accessible click target', () => {
  const source = read('common/components/HeaderBackButton.ets');
  assert.match(source, /ButtonType\.Circle/);
  assert.match(source, /sys\.symbol\.chevron_left/);
  assert.match(source, /\.width\(44\)[\s\S]*\.height\(44\)/);
  assert.match(source, /\.flexShrink\(0\)/);
  assert.match(source, /\.backgroundColor\(\$r\('app\.color\.hita_control'\)\)/);
  const colors = JSON.parse(read('../resources/base/element/color.json')).color;
  assert.equal(colors.find(item => item.name === 'hita_control').value, '#F2F4F7');
  assert.match(source, /\.accessibilityText\(this\.accessibilityLabel\)/);
  assert.match(source, /\.onClick\(\(\) => \{\s*this\.onBack\(\);/);
});

test('page and sheet header back buttons stay on the leading side', () => {
  for (const page of pages) {
    const source = read(page === 'ImportTimetablePage' ? 'feature/timetable/views/ImportTimetablePanel.ets' : `pages/${page}.ets`);
    const header = source.slice(source.indexOf('  build()'));
    assert.match(header, /Row\(\s*(?:\{[^{}\n]*\}\s*)?\)\s*\{\s*HeaderBackButton\(\{/, page);
  }
  const home = read('pages/Home.ets');
  const session = home.slice(home.indexOf('  sessionSheet()'));
  assert.match(session, /Column\(\) \{\s*ImmersiveHeader\(\{[^\n]+\}\) \{\s*Row\(\) \{\s*HeaderBackButton\(\{/);
  const login = read('feature/eas/webLogin/EasLoginPage.ets');
  assert.match(login, /Row\(\{ space: 8 \}\) \{\s*HeaderBackButton\(\{/);
});

test('timetable detail uses an aligned color circle instead of the old back button and stripe', () => {
  const home = read('pages/Home.ets');
  const content = read('feature/timetable/views/CourseDetailContent.ets');
  const header = content.slice(content.indexOf('  build() {'), content.indexOf('      if (this.courseColorEditing) {'));
  const row = content.slice(content.indexOf('  courseDetailRow(symbol'), content.indexOf('  private static canvasColorCss('));
  // Detail headers and rows share the list icon size used across the app.
  assert.match(content, /const COURSE_DETAIL_ICON_SIZE: number = HitaDesign\.listIconSize;/);
  assert.match(read('pages/ExamPage.ets'), /const DETAIL_ICON_SIZE: number = HitaDesign\.listIconSize;/);
  assert.match(content, /const COURSE_DETAIL_TEXT_GAP: number = 12;/);
  assert.match(header, /Row\(\) \{\s*Circle\(\)/);
  assert.doesNotMatch(header, /HeaderBackButton|\.width\(7\)|\.height\(50\)/);
  for (const section of [header, row]) {
    assert.match(section, /\.width\(COURSE_DETAIL_ICON_SIZE\)/);
    assert.match(section, /\.height\(COURSE_DETAIL_ICON_SIZE\)/);
    assert.match(section, /\.flexShrink\(0\)/);
    assert.match(section, /\.margin\(\{ left: COURSE_DETAIL_TEXT_GAP \}\)/);
    assert.match(section, /\.alignItems\(HorizontalAlign\.Start\)/);
  }
  assert.match(header, /CirclePaintModifier\(CourseDetailContent\.canvasColorCss\(timetableBlockColor\(\s*this\.courseColorEditing \? this\.courseColorPreview : this\.event\.color\)\)\)/);
  assert.match(header, /this\.event\.type === EasEventType\.EXAM \? '考试详情' : '课程详情'/);
  assert.match(home, /\.bindSheet\(\$\$this\.activeSheetVisible,[\s\S]*?dragBar: true/);
});

test('exam details align color circles; editable exams show a live palette preview', () => {
  const page = read('pages/ExamPage.ets');
  assert.doesNotMatch(page, /教务返回|Text\('教务查询'\)/);
  assert.match(page, /Text\(this\.queryContext\)/);
  const local = page.slice(page.indexOf('  private examDetailSheet('), page.indexOf('  private remoteDetailSheet('));
  const remote = page.slice(page.indexOf('  private remoteDetailSheet('), page.indexOf('  private examColorButton('));
  for (const detail of [local, remote]) {
    assert.match(detail, /Circle\(\)\s*\.width\(DETAIL_ICON_SIZE\)\s*\.height\(DETAIL_ICON_SIZE\)/);
    assert.match(detail, /\.margin\(\{ left: DETAIL_TEXT_GAP \}\)/);
    assert.doesNotMatch(detail, /HeaderBackButton|\.width\(7\)|\.height\(50\)/);
  }
  assert.match(local, /onPreview: \(color: number\) => \{ this\.examColorPreview = color; \}/);
  assert.match(local, /this\.examColorEditing \? this\.examColorPreview/);
  assert.match(remote, /CirclePaintModifier\(ExamPage\.colorCss\(DEFAULT_EXAM_COLOR\)\)/);
  assert.doesNotMatch(remote, /CourseColorEditor|examColorButton|examColorPreview/);
  assert.match(read('feature/timetable/views/CourseDetailContent.ets'), /onPreview: \(color: number\) => \{ this\.courseColorPreview = color; \}/);
});

test('login uses one app-return button and no overlapping system close control', () => {
  const home = read('pages/Home.ets');
  const source = read('feature/eas/webLogin/EasLoginPage.ets');
  assert.match(home, /\.bindSheet\(\$\$this\.activeSheetVisible,/);
  assert.match(home, /showClose: false/);
  assert.doesNotMatch(home, /showClose: this\.loginSheetOpen/);
  assert.equal((source.match(/HeaderBackButton\(\{/g) || []).length, 1);
  assert.match(source, /onBack: \(\) => this\.cancelLogin\(\)/);
  assert.match(source, /private cancelLogin\(\): void \{\s*this\.deactivate\(\);\s*this\.onCancel\(\);/);
  assert.match(source, /private deactivate\(\): void \{\s*if \(!this\.pageActive\) return;\s*this\.loginController\.stop\(\);\s*try \{ this\.webController\.stop\(\);/);
  assert.match(source, /private navigateWebBack\(\): void \{[\s\S]*?this\.webController\.backward\(\)/);
  assert.match(source, /\.enabled\(this\.canGoBack\)/);
  assert.match(source, /this\.webController\.refresh\(\)/);
});

test('sheet dismissal preserves the active content until onDisappear', () => {
  const home = read('pages/Home.ets');
  const login = home.slice(home.indexOf('  sessionSheet()'), home.indexOf('  sessionAccountPanel()'));
  const close = home.slice(home.indexOf('  private closeActiveSheet()'), home.indexOf('  private openWidgetBackgroundSheet()'));
  assert.match(login, /if \(this\.sessionWebVisible\) \{\s*EasLoginPage\([\s\S]*onCancel: \(\) => this\.closeActiveSheet\(\)/);
  assert.match(close, /this\.activeSheetVisible = false/);
  for (const section of [login, close]) {
    assert.doesNotMatch(section, /this\.(?:sessionSheetOpen|sessionWebVisible) = false|this\.selectedCourse = undefined/);
  }
  assert.match(home, /onDisappear: \(\) => \{[\s\S]*?this\.sessionSheetOpen = false;[\s\S]*?this\.sessionWebVisible = false;[\s\S]*?this\.selectedCourse = undefined;/);
});

test('manager selection cancel and course editor cancel keep their behavior', () => {
  const manager = read('pages/TimetableManagerPage.ets');
  assert.match(manager, /HeaderBackButton\(\{[\s\S]*?if \(this\.selectionMode\) \{[\s\S]*?this\.selectedIds = \[\];[\s\S]*?this\.selectionMode = false;[\s\S]*?getRouter\(\)\.back\(\)/);
  const editor = read('pages/AddEventPage.ets');
  assert.match(editor, /HeaderBackButton\(\{\s*onBack: \(\) => this\.leaveEditor\(\)/);
  assert.match(editor, /if \(this\.sheetMode\) \{[\s\S]*?this\.onCancel\(\);/);
  assert.match(editor, /HeaderBackButton\(\{\s*onBack: \(\) => this\.getUIContext\(\)\.getRouter\(\)\.back\(\)/);
  const detail = read('pages/TimetableDetailPage.ets');
  const sheet = detail.slice(detail.indexOf('  private courseDetailSheet('),
    detail.indexOf('  private courseProgressText('));
  assert.doesNotMatch(sheet, /HeaderBackButton|confirmDeleteEvent|删除课程|\.width\(7\)|\.height\(50\)/);
  // 详情布局已抽取为共享组件，与管理页之外的时间表详情保持同构。
  assert.match(sheet, /CourseDetailContent\(\{/);
  assert.match(sheet, /this\.openEditEvent\(event\)/);
  assert.match(detail, /\.bindSheet\(\$\$this\.sheetVisible,[\s\S]*?dragBar: true/);
});

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
const compile = source => ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

function compatible(api, supported = true) {
  const calls = [];
  const interactions = [];
  const native = {};
  Object.defineProperty(native, 'SheetMaterial', { get() {
    assert.equal(api, 26, 'other APIs must not evaluate the native sheet module');
    return {
      supported: () => supported,
      options: (options, interactive) => {
        calls.push(options); interactions.push(interactive);
        return { ...options, immersive: true };
      }
    };
  } });
  const source = read('ets/common/theme/CompatibleSheetMaterial.ets');
  assert.match(source, /import lazy \{ SheetMaterial \}/);
  const mod = { exports: {} };
  new Function('require', 'module', 'exports', 'Color', '$r', compile(source.replace('import lazy ', 'import ')))(
    name => name === '@kit.BasicServicesKit' ? { deviceInfo: {
      apiAvailable: version => api >= Number(version.split('.')[0])
    } } : native, mod, mod.exports, { Transparent: 'transparent' }, name => name);
  return { Sheet: mod.exports.CompatibleSheetMaterial, calls, interactions };
}

function nativeMaterial(overrides = {}) {
  const uiMaterial = {
    isImmersiveMaterialSupported: () => true,
    ImmersiveStyle: { THICK: 'thick' },
    ImmersiveMaterial: class { constructor(options) { Object.assign(this, options); } },
    ...overrides
  };
  const mod = { exports: {} };
  new Function('require', 'module', 'exports', 'Color',
    compile(read('ets/common/theme/ImmersiveSheetMaterial.ets')))(
    name => name === '@kit.BasicServicesKit' ? { Available: () => value => value } : { uiMaterial },
    mod, mod.exports, { White: 'white', Transparent: 'transparent' });
  return mod.exports.SheetMaterial;
}

test('new sheet effects are exclusive to API 26, with no native evaluation on any other API', () => {
  for (const api of [23, 24, 25, 27, 28]) {
    const { Sheet, calls } = compatible(api);
    const options = Object.freeze({ backgroundColor: 'legacy', height: 'fit-content', showClose: false });
    assert.equal(Sheet.isEnabled(), false);
    assert.equal(Sheet.options(options), options);
    assert.equal(Sheet.options(options, false), options);
    assert.equal(Sheet.bodyColor('legacy'), 'legacy');
    assert.equal(Sheet.cardColor('legacy-card'), 'legacy-card');
    assert.deepEqual(calls, []);
  }
});

test('API 26 opts into requested sheets, while unsupported hardware retains opaque legacy surfaces', () => {
  for (const supported of [true, false]) {
    const { Sheet, calls } = compatible(26, supported);
    const options = { backgroundColor: 'legacy', height: 'large' };
    assert.equal(Sheet.isEnabled(), supported);
    assert.equal(Sheet.options(options, false), options, 'unrequested surfaces are not opted in');
    assert.deepEqual(calls, []);
    assert.equal(Sheet.bodyColor('legacy'), supported ? 'transparent' : 'legacy');
    assert.equal(Sheet.cardColor('legacy-card'), supported ? 'app.color.hita_immersive_sheet_card' : 'legacy-card');
    const result = Sheet.options(options);
    if (supported) {
      assert.equal(result.immersive, true);
      assert.deepEqual(calls, [options]);
    } else {
      assert.equal(result, options);
      assert.deepEqual(calls, []);
    }
  }
});

test('sheet material retains sizing, mask, dismissal and callback identities without inverting color previews', () => {
  const onDisappear = () => {}, onWillDisappear = () => {};
  const retained = { height: 'fit-content', dragBar: true, showClose: false, preferType: 'bottom',
    maskColor: 'mask', onDisappear, onWillDisappear };
  const result = nativeMaterial().options({ ...retained, backgroundColor: 'legacy' });
  assert.equal(result.backgroundColor, 'transparent');
  assert.deepEqual({ ...result.systemMaterial }, {
    style: 'thick', colorInvert: false, interactive: true, lightEffect: null
  });
  for (const [key, value] of Object.entries(retained)) assert.equal(result[key], value, key);
});

test('display settings keep sheet material without deforming switches and sliders', () => {
  const { Sheet, interactions } = compatible(26);
  const input = { height: 'fit-content', dragBar: true };
  Sheet.options(input, true, false);
  assert.deepEqual(interactions, [false]);
  const output = nativeMaterial().options({ ...input }, false);
  assert.equal(output.systemMaterial.interactive, false);
  assert.equal(output.height, input.height);
  const home = read('ets/pages/Home.ets');
  const display = home.slice(home.indexOf('        TimetableDisplaySettings({'),
    home.indexOf('      } else if (this.courseSheetOpen && this.selectedCourse'));
  assert.doesNotMatch(display, /CompatibleLightModifier/);
  assert.match(read('ets/feature/timetable/views/TimetableDisplaySettings.ets'), /CompatibleMaterialModifier/);
});

test('unavailable capability and constructor failures preserve sheet fallback options', () => {
  assert.equal(nativeMaterial({ isImmersiveMaterialSupported: () => false }).supported(), false);
  assert.equal(nativeMaterial({ isImmersiveMaterialSupported() { throw Error('unavailable'); } }).supported(), false);
  const options = Object.freeze({ height: 'large', backgroundColor: 'legacy', dragBar: true });
  const native = nativeMaterial({ ImmersiveMaterial: class { constructor() { throw Error('unavailable'); } } });
  assert.equal(native.options(options), options);
});

test('authentication cards use translucent theme backgrounds below the documented 60 percent limit', () => {
  for (const theme of ['base', 'dark']) {
    const colors = JSON.parse(read('resources/' + theme + '/element/color.json')).color;
    const color = colors.find(item => item.name === 'hita_immersive_sheet_card').value;
    assert.match(color, /^#[0-9A-F]{8}$/);
    assert.ok(parseInt(color.slice(1, 3), 16) / 255 < 0.6);
    assert.ok(parseInt(color.slice(1, 3), 16) / 255 > 0.5);
  }
  const login = read('ets/feature/eas/webLogin/EasLoginPage.ets');
  assert.equal((login.match(/CompatibleSheetMaterial.bodyColor/g) || []).length, 2);
  assert.match(login, /\.forceDarkAccess\(false\)/);
  const home = read('ets/pages/Home.ets');
  const account = home.slice(home.indexOf('  sessionAccountPanel()'), home.indexOf('  sessionCampusSelector()'));
  assert.match(account, /title: '说明'[^}]+\}[\s\S]*?\.backgroundColor\(CompatibleSheetMaterial\.cardColor\(/);
  assert.match(account, /HitaTag\(\{ text: this\.sessionSheetStatus,[\s\S]*?\.backgroundColor\(CompatibleSheetMaterial\.cardColor\(/);
  assert.match(account, /HitaButton\(\{ label: '网页登录',[\s\S]*?\.backgroundColor\(CompatibleSheetMaterial\.cardColor\(/);
});

test('Home shares the main sheet lifecycle and gives linked tasks their own material sheet', () => {
  const home = read('ets/pages/Home.ets');
  assert.match(home, /\.bindSheet\(\$\$this.activeSheetVisible, this.activeSheet\(\), CompatibleSheetMaterial.options\(\{/);
  const main = home.slice(home.indexOf('.bindSheet($$this.activeSheetVisible,'), home.indexOf('  compatibleDock()'));
  assert.match(main, /\}, this\.sessionSheetOpen \|\| this\.courseSheetOpen \|\| this\.timetableDisplayOpen \|\|\s*this\.calendarExportSheetOpen \|\| this\.widgetBackgroundSheetOpen \|\| this\.importTimetableSheetOpen \|\|\s*this\.academicPanelOpen \|\| this\.backupSheetOpen,\s*!this\.timetableDisplayOpen\)\)/);
  assert.match(main, /showClose: false/);
  assert.match(main, /height: this\.backupSheetOpen \? SheetSize\.MEDIUM :\s*this\.widgetBackgroundSheetOpen \|\| this\.importTimetableSheetOpen \|\| this\.academicPanelOpen \|\| this\.sessionWebVisible \? SheetSize\.LARGE :\s*SheetSize\.FIT_CONTENT/);
  assert.match(main, /onWillDisappear: \(\) => \{\s*this\.closeActiveSheet\(\)/);
  assert.deepEqual([...home.matchAll(/\.bindSheet\(\$\$this\.(\w+)/g)].map(match => match[1]),
    ['activeSheetVisible', 'linkedTaskSheetVisible']);
  const linked = home.slice(home.indexOf('  private linkedTaskAnchor()'), home.indexOf('  private learningPanel('));
  assert.match(linked, /\.bindSheet\(\$\$this\.linkedTaskSheetVisible, this\.linkedTaskSheet\(\), CompatibleSheetMaterial\.options\(\{/);
  assert.match(linked, /onDisappear: \(\) => \{\s*this\.linkedTaskSheetVisible = false;\s*this\.linkedTaskSheetExiting = false;/);
  const detail = read('ets/pages/TimetableDetailPage.ets');
  assert.match(detail, /\.bindSheet\(\$\$this\.sheetVisible, this\.eventSheetContent\(\), CompatibleSheetMaterial.options\(\{/);
  assert.doesNotMatch(detail, /\}, this\.eventSheetMode === 2\)\)/);
  const exam = read('ets/pages/ExamPage.ets');
  assert.match(exam, /\.bindSheet\(\$\$this\.sheetVisible, this\.examSheetContent\(\), CompatibleSheetMaterial.options\(\{/);
  assert.match(exam, /new CompatibleLightModifier\(24, CompatibleSheetMaterial.isEnabled\(\), true\)/);
  assert.match(exam, /onWillDisappear: \(\) => \{\s*this.closeSheet\(\)/);
  assert.match(exam, /onDisappear: \(\) => \{\s*this.sheetVisible = false;\s*this.resetSheetState\(\)/);
});

test('more opens the reusable timetable importer as an expanded sheet while preserving its standalone route', () => {
  const home = read('ets/pages/Home.ets');
  const more = home.slice(home.indexOf('  tabMine()'), home.indexOf('  userCard()'));
  assert.match(more, /'导入课表',[\s\S]*?this\.openImportTimetableSheet\(\)/);
  assert.match(home, /private openImportTimetableSheet\(\): void \{\s*if \(!this\.canOpenSheet\(\)\) \{\s*return;\s*\}\s*this\.importTimetableSheetOpen = true;\s*this\.activeSheetVisible = true;/);
  assert.match(home, /ImportTimetablePanel\(\{\s*presentedAsSheet: true,[\s\S]*?onClose: \(\) => this\.closeActiveSheet\(\),[\s\S]*?onImported: \(\) => \{ void this\.refreshSummaries\(\); \}/);
  const panel = read('ets/feature/timetable/views/ImportTimetablePanel.ets');
  assert.match(panel, /\.padding\(\{ top: this\.presentedAsSheet \? 0 : this\.statusBarInset \}\)/);
  assert.match(panel, /CompatibleSheetMaterial\.bodyColor\(PAGE_BG\)/);
  assert.match(panel, /new CompatibleLightModifier\(24, this\.presentedAsSheet &&\s*CompatibleSheetMaterial\.isEnabled\(\), true\)/);
  assert.match(panel, /ImmersiveHeader\(\{ barHeight: HEADER_HEIGHT, materialEnabled: !this\.presentedAsSheet \|\|\s*CompatibleSheetMaterial\.isEnabled\(\) \}\)/);
  // The import action is the shared header action, with material only where its header hosts one.
  assert.match(panel, /HeaderActionButton\(\{ label: this\.importing \? '导入中' : '导入',[\s\S]*?materialEnabled: !this\.presentedAsSheet \|\| CompatibleSheetMaterial\.isEnabled\(\), onTap: \(\) => this\.import\(\) \}\)/);
  assert.match(read('ets/pages/ImportTimetablePage.ets'), /ImportTimetablePanel\(\{ presentedAsSheet: false \}\)/);
});

test('calendar confirmation keeps its export and cancel controls on solid fills', () => {
  const home = read('ets/pages/Home.ets');
  const sheet = home.slice(home.indexOf('  calendarExportConfirmationSheet('), home.indexOf('  tabToday('));
  assert.match(sheet, /Text\('同步至手机日历'\)/);
  assert.match(sheet, /Toggle\(\{ type: ToggleType\.Switch, isOn: this\.calendarExportSyncEnabled \}\)/);
  // Save is the only primary action; both buttons use HitaButton's solid fills, so no material host is needed.
  assert.match(sheet, /HitaButton\(\{ label: '取消', variant: HitaButtonVariant\.NEUTRAL, disabled: this\.calendarExporting,\s*onTap: \(\) => this\.cancelCalendarExport\(\) \}\)/);
  assert.match(sheet, /HitaButton\(\{ label: '保存', variant: HitaButtonVariant\.PRIMARY, disabled: this\.calendarExporting,\s*onTap: \(\) => this\.exportToCalendar\(\) \}\)/);
  assert.equal((sheet.match(/\.enabled\(!this\.calendarExporting\)/g) || []).length, 1);
  assert.doesNotMatch(sheet, /\.backgroundColor\(COLOR_SURFACE\)|systemMaterial|CompatibleMaterialModifier/);
});

test('course palette button keeps a stable circle host, original preview and toggle callbacks', () => {
  const home = read('ets/pages/Home.ets');
  const content = read('ets/feature/timetable/views/CourseDetailContent.ets');
  const course = content.slice(content.indexOf('  build() {'), content.indexOf('      if (this.courseColorEditing) {'));
  assert.match(course, /ImmersiveHeader\(\{ barHeight: 44, materialEnabled: CompatibleSheetMaterial\.isEnabled\(\) \}\)/);
  assert.match(course, /\.width\(44\).height\(44\).padding\(0\).flexShrink\(0\)/);
  assert.match(course, /\.width\(44\).height\(44\).flexShrink\(0\)/);
  assert.match(course, /new CompatibleMaterialModifier\(COLOR_NAV_ACTIVE, false, CompatibleSheetMaterial\.isEnabled\(\)\)/);
  assert.match(course, /this\.courseColorPreview = this\.event\.color;\s*this\.courseColorEditing = !this\.courseColorEditing/);
  assert.match(home, /onSaveColor: async \(color: number\) => \{ await this\.saveCourseColor\(event, color\)/);
  assert.match(content, /onCancel: \(\) => \{ this\.courseColorEditing = false/);
});

test('course and timetable text color actions share the material footer while retaining the legacy fallback', () => {
  const content = read('ets/feature/timetable/views/CourseDetailContent.ets');
  assert.equal((content.match(/immersiveControls: true/g) || []).length, 1);
  assert.match(content, /initialColor: this\.event\.color,\s*immersiveControls: true/);
  const display = read('ets/feature/timetable/views/TimetableDisplaySettings.ets');
  assert.match(display, /textMode: this\.editing === 'text',[\s\S]*immersiveControls: true/);
  assert.match(display, /new CompatibleMaterialModifier/);
  const exam = read('ets/pages/ExamPage.ets');
  const localExam = exam.slice(exam.indexOf('  private examDetailSheet('), exam.indexOf('  private remoteDetailSheet('));
  assert.match(localExam, /CourseColorEditor\(\{\s*initialColor: ExamPage\.examColor\(event\),\s*immersiveControls: true/);
  const editor = read('ets/feature/timetable/views/CourseColorEditor.ets');
  assert.match(editor, /@Prop immersiveControls: boolean = false/);
  assert.match(editor, /if \(this.immersiveControls && CompatibleSheetMaterial.isEnabled\(\)\) \{\s*ImmersiveHeader/);
  const footer = editor.slice(editor.indexOf('      if (this.immersiveControls'));
  assert.equal((footer.match(/new CompatibleMaterialModifier/g) || []).length, 2);
  assert.equal((footer.match(/\.enabled\(!this.saving\)/g) || []).length, 4);
  assert.equal((footer.match(/onClick\(\(\) => this.onCancel\(\)\)/g) || []).length, 2);
  assert.equal((footer.match(/onClick\(\(\) => this.save\(\)\)/g) || []).length, 2);
  assert.match(footer, /else \{\s*Row\(\{ space: 12 \}\)/);
  assert.match(editor, /timetableBlockColor\(this.color\(\)\)/);
});

test('Add Course uses one labeled accessible action with gated material and no negative layout margins', () => {
  const detail = read('ets/pages/TimetableDetailPage.ets');
  const info = detail.slice(detail.indexOf('  private infoCard('), detail.indexOf('  private subjectCard('));
  assert.match(info, /ImmersiveHeader\(\{ barHeight: 56, materialEnabled: CompatibleSheetMaterial.isEnabled\(\)/);
  assert.match(info, /Button\('添加课程'[\s\S]*\.height\(HitaDesign.buttonHeight\)/);
  assert.match(info, /new CompatibleMaterialModifier[\s\S]*CompatibleSheetMaterial.isEnabled\(\)/);
  assert.doesNotMatch(info, /margin\(\{[^}]*-\d/);
  assert.equal((info.match(/this.openAddEvent\(\)/g) || []).length, 1);
});

test('appearance options keep selection, accessibility and saving guards with exact API 26 material gating', () => {
  const home = read('ets/pages/Home.ets');
  const appearance = home.slice(home.indexOf('  appearanceSettings()'), home.indexOf('  userCard()'));
  const choice = home.slice(home.indexOf('struct MoreSettingChoice'), home.indexOf('@Entry'));
  assert.match(appearance, /ImmersiveHeader\(\{ barHeight: 60, materialEnabled: CompatibleSheetMaterial\.isEnabled\(\) \}\)/);
  assert.match(appearance, /MoreSettingChoice\(\{ group: 'appearance_mode', value: mode, label: label, accessibilityLabel: '深色模式：' \+ label,\s*selected: this\.appearanceMode === mode, available: !this\.appearanceBusy,\s*onSelect: \(\) => \{ void this\.selectAppearance\(mode\)/);
  assert.match(choice, /Radio\(\{ value: this\.value, group: this\.group \}\)\s*\.checked\(this\.selected\)/);
  assert.match(choice, /\.enabled\(this\.available\)\s*\.accessibilityText\(this\.accessibilityLabel\)/);
  assert.match(choice, /new CompatibleMaterialModifier\([\s\S]*?false, CompatibleSheetMaterial\.isEnabled\(\)\)/);
  assert.match(choice, /\.enabled\(this\.available\)\s*\.onClick\(\(\) => this\.onSelect\(\)\)/);
});

test('session sheet login actions keep solid fills so white text stays readable in light mode', () => {
  const home = read('ets/pages/Home.ets');
  const sheet = home.slice(home.indexOf('  sessionSheet()'), home.indexOf('  sessionCampusSelector('));
  for (const [label, variant] of [['网页登录', 'PRIMARY'], ['重新登录', 'SECONDARY'], ['退出登录', 'DANGER']]) {
    const start = sheet.indexOf(`HitaButton({ label: '${label}'`);
    assert.ok(start >= 0, label);
    const button = sheet.slice(start, sheet.indexOf('})', start));
    assert.match(button, new RegExp(`variant: HitaButtonVariant\\.${variant}`), label);
    // Inside the material sheet a nested material hides the fill in both themes.
    assert.doesNotMatch(button, /attributeModifier|CompatibleMaterialModifier/, label);
  }
  assert.doesNotMatch(sheet, /\bButton\(/);
  // The shared button only paints solid fills, and white text appears only on the primary fill.
  const component = read('ets/common/components/HitaButton.ets');
  assert.doesNotMatch(component, /CompatibleMaterialModifier|systemMaterial/);
  assert.match(component, /@Extend\(Button\)\s*function hitaButtonStyle\([\s\S]*?\.fontColor\(HitaButton\.foreground\(variant\)\)\s*\.backgroundColor\(HitaButton\.fill\(variant\)\)/);
  const buttonStyles = [...component.matchAll(/Button\(this\.label, \{ type: ButtonType\.Capsule \}\)([\s\S]*?)\.onClick/g)];
  assert.equal(buttonStyles.length, 2);
  for (const [, chain] of buttonStyles) assert.match(chain, /\.hitaButtonStyle\(this\.variant, this\.buttonHeight, this\.disabled\)/);
  assert.match(component, /if \(variant === HitaButtonVariant\.PRIMARY\) return HitaColors\.onPrimary;/);
  assert.match(component, /if \(variant === HitaButtonVariant\.PRIMARY\) return HitaColors\.primaryFill;/);
  assert.equal((component.match(/HitaColors\.onPrimary/g) || []).length, 1);
});

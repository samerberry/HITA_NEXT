const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');

test('the native dock applies material and handedness on supported versions', () => {
  const calls = [];
  const source = read('common/theme/CompatibleDockModifier.ets');
  const output = ts.transpileModule(source.replace('import lazy ', 'import '), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const material = { DockBarMaterial: {
    floatingStyle: (...args) => { calls.push(['material', ...args]); return 'native-style'; }
  } };
  const mod = { exports: {} };
  new Function('require', 'module', 'exports', output)(name => {
    assert.equal(name, './ImmersiveDockModifier');
    return material;
  }, mod, mod.exports);
  const instance = { barFloatingStyle: value => calls.push(['native', value]) };
  new mod.exports.CompatibleDockModifier(36, true, true).applyNormalAttribute(instance);
  assert.deepEqual(calls, [['material', 36, true, true, 0, false], ['native', 'native-style']]);
  calls.length = 0;
  new mod.exports.CompatibleDockModifier(36, false, false, true).applyNormalAttribute(instance);
  assert.deepEqual(calls[0], ['material', 36, false, false, 0, true]);
});

test('both products require HarmonyOS 7 and target API 26', () => {
  const profile = JSON.parse(fs.readFileSync(path.resolve(__dirname, '../build-profile.json5'), 'utf8').trimStart());
  assert.equal(profile.app.products.length, 2);
  for (const product of profile.app.products) {
    assert.equal(product.compatibleSdkVersion, '26.0.0');
    assert.equal(product.targetSdkVersion, '26.0.0');
    assert.equal(product.compileSdkVersion, '26.0.0');
  }
});

test('HarmonyOS 7 uses native navigation and URL-scoped cookies exclusively', () => {
  const home = read('pages/Home.ets');
  assert.match(home, /this\.homeTabs\(\);[\s\S]*this\.dockRail\(\);[\s\S]*this\.splitDock\(\);/);
  assert.doesNotMatch(home, /FrostedDock|compatibleDock/);
  const login = read('feature/eas/webLogin/EasWebLoginController.ets');
  assert.match(login, /fetchCookie\(url, false, true\)/);
  assert.doesNotMatch(login, /fetchAllCookies|LegacyCookieReader/);
});

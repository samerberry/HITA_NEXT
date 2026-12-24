const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');

const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8');
function load(source, deps = {}) {
  const js = ts.transpileModule(source, {compilerOptions: {
    module:ts.ModuleKind.CommonJS, target:ts.ScriptTarget.ES2020
  }}).outputText;
  const result = {};
  new Function('require', 'exports', js)(() => deps, result);
  return result;
}
const {PortalBrowser} = load(read('feature/portal/PortalBrowser'));
test('library segments keep the original back button and reserve home for their web pages', () => {
  for (const name of ['CampusLibraryPage', 'ShenzhenLibraryPage']) {
    const page = read('pages/' + name);
    assert.match(page, /HeaderBackButton\(\{/);
    assert.doesNotMatch(page, /HeaderHomeButton/);
    assert.match(page, /this\.browser\.takeHomeRequest/);
    assert.match(page, /this\.tab = 0;[\s\S]*this\.pageScroller\.scrollEdge\(Edge\.Top\)/);
  }
});
const source = read('pages/WebBrowserPage');
const {Browser} = load(source.slice(0,source.indexOf('@Entry')) + 'export class Browser {' +
  source.slice(source.indexOf('  aboutToAppear'),source.indexOf('  build()')) + '}', {PortalBrowser, FrameCallback:class {}});
global.Curve = {FastOutSlowIn:1, EaseIn:2};

for (const home of [PortalBrowser.LIBRARY, PortalBrowser.SHENZHEN_LIBRARY, PortalBrowser.CARD]) {
  test(`${home} home bypasses web history once; ordinary back still navigates one step`, () => {
    let params, history = 3, returned;
    const router = {
      pushUrl:route => { params = route.params; }, getParams:() => params,
      back:route => { returned = route; params = route?.params; }
    };
    let finish;
    const ctx = {getRouter:() => router, postFrameCallback:frame => frame.onFrame(),
      animateTo:(options, change) => { change(); finish = options.onFinish; }};
    const owner = new PortalBrowser(home);
    owner.open(ctx, '详情', 'https://example.org');
    const open = () => {
      const page = Object.assign(new Browser(), {getUIContext:() => ctx,
        controller:{accessBackward:() => history > 0, backward:() => history--}});
      page.aboutToAppear();
      page.revealHome();
      return page;
    };
    const page = open();
    assert.equal(page.homeVisible, true);
    assert.equal(PortalBrowser.homeLabel(page.portalHome), home === PortalBrowser.CARD ? '回到校园卡主页' : '回到图书馆主页');
    page.goBack();
    assert.equal(page.onBackPress(), true);
    assert.equal(history, 1);
    assert.equal(returned, undefined);
    page.leaveBrowser(true);
    assert.equal(page.homeVisible, false);
    assert.equal(page.onBackPress(), true);
    assert.equal(returned, undefined);
    finish();
    assert.equal(history, 1);
    assert.equal(returned.url, home);
    assert.equal(owner.takeHomeRequest(ctx), true);
    assert.equal(owner.takeHomeRequest(ctx), false);
    owner.open(ctx, '详情', 'https://example.org');
    const next = open();
    history = 0;
    next.goBack();
    finish();
    assert.equal(owner.takeHomeRequest(ctx), false);
  });
}

test('ordinary browser pages do not offer a portal shortcut or accept an unrelated target', () => {
  for (const portalHome of [undefined, 'pages/Home', 'https://example.org']) {
    const router = {getParams:() => ({portalHome,portalVisit:'123'}), back:() => assert.fail('unexpected return')};
    const page = Object.assign(new Browser(), {getUIContext:() => ({getRouter:() => router})});
    page.aboutToAppear();
    assert.equal(PortalBrowser.homeLabel(page.portalHome), '');
    page.revealHome();
    page.leaveBrowser(true);
  }
});

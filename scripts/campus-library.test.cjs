const test = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const fs = require('node:fs');
const path = require('node:path');
const src = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/portal/LibraryInfo.ets'), 'utf8');
const code = ts.transpileModule(src, {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
const mod = {};
new Function('require','exports',code)(()=>({}),mod);
const article = body => '<div class="wp_articlecontent">' + body + '</div>';
test('library schedules distinguish Weihai holiday hours and Benbu locations',()=>{
  const wh=mod.hoursFromPage(article('<p>１.服务时间：</p><p>非假期：08:00-22:00</p><p>假期：08:00-17:30</p><p>2.借阅：</p><p>8:00--22:00</p>'),true);
  assert.equal(wh.length,2);
  assert.equal(wh[0].detail,'非假期：08:00-22:00\n假期：08:00-17:30');
  const bb=mod.hoursFromPage(article('<tr><td>一区</td><td>自习区</td><td>6:00--23:00</td></tr>'),false);
  assert.equal(bb[0].title,'一区 · 自习区');
  assert.deepEqual(mod.hoursFromPage('<html>login</html>',false),[]);
});
test('notices accept only matching campus article paths and deduplicate',()=>{
  const site='https://lib.hitwh.edu.cn/';
  const link='<a href="/2026/1211/c3547a222/page.htm"><span>通知</span><span>[日期]</span></a>';
  const html=link+link+link.replace('c3547','c14793')+link.replace('/2026','https://example.org/2026');
  assert.deepEqual(mod.noticesFromPage(html,site,true),[{title:'通知',detail:'2026-12-11',url:site+'2026/1211/c3547a222/page.htm'}]);
  assert.equal(mod.noticesFromPage(html,'https://lib.hit.edu.cn/',false).length,1);
});
test('search follows the campus form without allowing extra query parameters',()=>{
  for(const wh of [true,false]){
    const url=new URL(mod.searchUrl('https://example.org/',wh,' 高数 &a=1 '));
    assert.equal(url.searchParams.get(wh?'q0':'strText'),'高数 &a=1');
    assert.equal(url.searchParams.has('a'),false);
  }
});

test('debug library menu replaces the current page in all six directions and respects cancellation', async () => {
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/portal/LibraryCampusSwitch.ets'), 'utf8');
  const body = source.slice(source.indexOf('  private title('), source.indexOf('  build()'));
  const js = ts.transpileModule('class Switch {\n' + body + '\n}', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const campus = { BENBU: 'BENBU', WEIHAI: 'WEIHAI', SHENZHEN: 'SHENZHEN' };
  const labels = { BENBU: '本部图书馆', WEIHAI: '威海校区图书馆', SHENZHEN: '深圳大学城图书馆' };
  const create = debug => new Function('DEBUG', 'EasCampus', '$r', js + ';return new Switch()')(debug, campus, x => x);
  for (const current of Object.values(campus)) {
    const destinations = Object.values(campus).filter(value => value !== current);
    for (const index of [0, 1, -1]) {
      const item = create(true);
      item.campus = current;
      const routes = [];
      let buttons;
      item.getUIContext = () => ({
        getPromptAction: () => ({ showActionMenu: async menu => {
          buttons = menu.buttons.map(button => button.text);
          if (index < 0) throw Error('cancel');
          return { index };
        } }),
        getRouter: () => ({ replaceUrl: route => routes.push(route) })
      });
      await item.choose();
      assert.deepEqual(buttons, destinations.map(value => labels[value]));
      const dest = destinations[index];
      assert.deepEqual(routes, index < 0 ? [] : [dest === campus.SHENZHEN ?
        {url: 'pages/ShenzhenLibraryPage'} : {url: 'pages/CampusLibraryPage', params: {campus: dest}}]);
    }
  }
  await create(false).choose();
  const disabled = create(true);
  disabled.disabled = true;
  await disabled.choose();
});

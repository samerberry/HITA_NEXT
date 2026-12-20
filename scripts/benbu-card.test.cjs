const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const vm = require('node:vm');
const src = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/portal/BenbuCard.ets'), 'utf8');
const js = ts.transpileModule(src, {compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
}}).outputText;
const api = {};
new Function('exports', js)(api);
const {parseBenbuCard, isBenbuCardPage, BENBU_CARD_URL, BENBU_CARD_SCRIPT} = api;

test('only the HTTPS main campus card detail route is eligible', () => {
  assert.ok(isBenbuCardPage(BENBU_CARD_URL + '/?from=home'));
  for (const url of ['https://i.hit.edu.cn.example.org/portal/card/detail',
    'https://ids.hit.edu.cn/authserver/login', BENBU_CARD_URL + 's', BENBU_CARD_URL.replace('https:', 'http:')]) {
    assert.equal(isBenbuCardPage(url), false);
  }
});

test('portal yuan amounts support formatting and zero without converting missing fields to zero', () => {
  const balance = value => parseBenbuCard(JSON.stringify(['abc', value]), 'abc')?.amount;
  assert.equal(balance('1,234.50'), '1234.50');
  assert.equal(balance('0'), '0.00');
  assert.equal(balance('￥ 3.1 元'), '3.10');
  for (const bad of ['', '￥', '--', '1,00', '1.999', '未加载', null, 0]) assert.equal(balance(bad), undefined);
  for (const bad of ['', 'null', '[]', 'not json', '["","2"]']) assert.equal(parseBenbuCard(bad, 'abc'), undefined);
  assert.equal(parseBenbuCard('["abc","12.80"]', '').status, '当前门户账号');
  assert.equal(parseBenbuCard('["","12.80"]', ''), undefined);
  assert.throws(() => parseBenbuCard('["other","12.80"]', 'abc'), /不一致/);
});

test('only a rendered card with an account label is read, including double-encoded ArkWeb output', () => {
  const visible = innerText => ({innerText, getClientRects: () => [1]});
  const owner = {...visible('编号'), parentElement: {nextElementSibling: visible('abc')}};
  const card = {querySelector: () => null, querySelectorAll: () => [owner]};
  const label = {...visible('卡内余额'), nextElementSibling: visible('26.50'), closest: () => card};
  const ctx = {location: new URL(BENBU_CARD_URL), document: {querySelectorAll: () => [label]}};
  const read = () => vm.runInNewContext(BENBU_CARD_SCRIPT, ctx);
  assert.equal(parseBenbuCard(JSON.stringify(read()), 'abc').amount, '26.50');
  owner.innerText = '卡号';
  assert.equal(read(), '');
  owner.innerText = '编号';
  card.querySelector = () => ({});
  assert.equal(read(), '');
  ctx.location = new URL('https://other.example/portal/card/detail');
  ctx.document = undefined;
  assert.equal(read(), '');
});

test('portal home matches only the official landing page', () => {
  for (const path of ['/portal', '/portal/', '/portal/home', '/portal/home/?from=login']) {
    assert.ok(api.isBenbuHome('https://i.hit.edu.cn' + path));
  }
  for (const url of [BENBU_CARD_URL, 'https://ids.hit.edu.cn/authserver/login',
    'https://i.hit.edu.cn/portal/homepage', 'https://i.hit.edu.cn.example.org/portal/home',
    'http://i.hit.edu.cn/portal/home']) assert.equal(api.isBenbuHome(url), false);
});

test('ArkWeb quoted replies keep the request pending until the balance arrives', () => {
  for (const value of ['', 'missing', 'failed']) {
    assert.equal(api.normalizeBalanceReply(JSON.stringify(value)), value);
  }
});

const stats = {};
const spendingSource = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/portal/BenbuSpending.ets'), 'utf8');
new Function('exports', ts.transpileModule(spendingSource, {compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
}}).outputText)(stats);

async function runStats(pages, records, details = false) {
  class TestDate extends Date { static now() {return Date.parse('2026-02-01T16:05:00Z');} }
  const calls = [];
  const resources = [];
  const next = { click() {
    calls.push('query');
    resources.push({name:'https://i.hit.edu.cn/portal_api/ykt/query_trans'});
  }};
  const choice = {...next,textContent:'近一个月',querySelector:()=>({checked:false})};
  const table = {
    querySelector: () => ({textContent:'消费金额'}),
    querySelectorAll: sel => sel === 'thead th' ?
      ['交易名称','交易时间','消费金额'].map(textContent=>({textContent})) :
      pages[calls.length-1].map(row=>({className:'',cells:[row.tranname,row.occtime,row.tranamt].map(textContent=>({textContent}))}))
  };
  const document = {querySelectorAll:sel=>sel==='label'?[choice]:[table],
    querySelector:sel=>sel.includes('total')?{textContent:'共 '+records+' 条'}:next};
  const ctx = vm.createContext({location:new URL(api.BENBU_CARD_URL),window:{},AbortController,Date:TestDate,
    setTimeout:(cb,ms)=>ms===160?queueMicrotask(cb):setTimeout(cb,ms),clearTimeout,document,
    performance:{getEntriesByType:()=>resources}});
  const poll = () => vm.runInContext(stats.spendingScript(1, details),ctx);
  assert.equal(poll(),'');
  await new Promise(resolve=>setImmediate(resolve));
  const reply = poll();
  return {calls, reply, result: stats.parseSpending(reply)};
}

test('spending aggregates pages in cents, skipping deposits and refunds', async () => {
  const today = '2026-02-02';
  const row = (tranname,tranamt,occtime=today) => ({tranname,tranamt,occtime});
  const {calls,result} = await runStats([[row('消费','-0.10'),row('充值',500),row('消费退款',20)],
    [row('食堂消费','0.20'),row('消费',-2,'20260201')]],5);
  assert.deepEqual(calls,['query','query']);
  assert.deepEqual(result,{count:3,skipped:0,total:'2.30',today:'0.30',week:'0.30',month:'2.30',daily:[0,0,0,0,0,200,30]});
});

test('empty, incomplete and malformed spending pages are distinct',async () => {
  assert.equal((await runStats([[]],0)).result.count,0);
  assert.equal((await runStats([[]],1)).result,undefined);
  assert.equal((await runStats([[{tranamt:null,tranname:'消费'}]],1)).result,undefined);
  assert.equal(stats.parseSpending('[2,10,100,0]'),undefined);
});

test('unrecognized positive rows are flagged without losing recognized purchases', async () => {
  const purchase = {tranname:'消费', tranamt:'−8.90', occtime: '2026/2/2 00:01'};
  const other = {tranname:'其他业务',tranamt:'10'};
  const {result} = await runStats([[purchase, other]], 2);
  assert.equal(result.total,'8.90');
  assert.equal(result.skipped,1);
  assert.equal((await runStats([[other]],1)).reply,'type');
  assert.equal((await runStats([[{...purchase, occtime:''}]],1)).reply,'date');
  assert.equal((await runStats([[]],1)).reply,'incomplete');
  assert.equal(stats.spendingError('"http-403"'),'流水请求失败（HTTP 403）');
});

test('seven days can cross a month without adding January bills to February',async () => {
  const rows = ['20260126','20260127','20260131','20260202'].map(occtime => ({occtime,tranamt:1,tranname:'支付'}));
  const {result} = await runStats([rows],4);
  assert.equal(result.month,'1.00');
  assert.equal(result.total,'3.00');
  assert.deepEqual(result.daily,[100,0,0,0,100,0,100]);
});

test('verified main campus purchases keep time and cents across pages, excluding deposits', async () => {
  const row = {tranname:'消费', tranamt:'3.20', occtime:'2026-02-01 08:05:02'};
  const {result} = await runStats([[row,{...row, tranname:'充值'}],[row]],3,true);
  assert.equal(result.rows.length,2);
  assert.equal(result.rows[0].effectdate,'20260201080502');
  assert.equal(result.rows[0].tranamt,-320);
  assert.equal((await runStats([[row]],1)).result.rows, undefined);
  assert.deepEqual((await runStats([[]],0,true)).result.rows,[]);
});

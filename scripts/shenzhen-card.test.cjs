const { test } = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const fs = require('node:fs');
const path = require('node:path');

function load(file, rewrite = s => s, dependencies = {}) {
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/', file + '.ets'), 'utf8');
  const js = ts.transpileModule(rewrite(source), {compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  }}).outputText;
  const api = {};
  new Function('exports', 'require', 'isBenbuHome', 'isBenbuCardPage', 'BENBU_CARD_URL',js)(
    api, () => dependencies, dependencies.isBenbuHome, dependencies.isBenbuCardPage, dependencies.BENBU_CARD_URL);
  return api;
}

test('Shenzhen uses the authenticated summary endpoint with yuan totals and cent balance', async () => {
  const calls = [];
  const { CampusCardClient } = load('feature/portal/CampusCard', undefined, {
    EasHttpMethod: {GET:'GET'}, EasApiClient: {requestFirstHop: async (url,method,headers) => {
      calls.push([new URL(url).pathname,method,headers.get('token')]);
      const data = url.includes('ssologin') ? 'example' : url.includes('getCountYkt') ?
        {yesterdayAmount:'12.00',weekAmount:'45.00',monthAmount:'199.00'} : {cardbalance:'1250'};
      return {statusCode:200,body:JSON.stringify({code:0,data})};
    }}
  });
  const client = new CampusCardClient();
  await assert.rejects(client.spending());
  await client.login('test');
  assert.equal((await client.balance('')).amount,'12.50');
  assert.deepEqual(await client.spending(), {yesterday:'12.00',week:'45.00',month:'199.00'});
  assert.deepEqual(calls.at(-1),['/portal-api/index/getCountYkt','GET','example']);
});

test('unavailable Shenzhen totals stay blank and actual zero is preserved', () => {
  const { parseShenzhenSpending } = load('feature/portal/CampusCard');
  assert.deepEqual(parseShenzhenSpending({yesterdayAmount:0,weekAmount:'--',monthAmount:'1,234.5'}),
    {yesterday:'0.00',week:'',month:'1234.50'});
  assert.throws(() => parseShenzhenSpending({weekAmount:null,monthAmount:'unknown'}));
});

function cardPage() {
  const portal = load("feature/portal/BenbuCard");
  const { Page } = load('pages/CampusCardPage', source => 'export class Page {' +
    source.slice(source.indexOf('  private stopCardRead'), source.indexOf('  @Builder')) + '}', portal);
  return Object.assign(new Page(), {phase:'login', pageRevision:1, deadline:-1, readTimer:-1,
    balanceFailures:0, manualBalance:false, benbu:true, spendingRevision:0});
}

test('main campus automatic failures stay quiet, explicit retries show errors', async () => {
  const page = cardPage();
  page.showBalanceError('timeout');
  assert.equal(page.offerDetail,true);
  assert.equal(page.balanceHint,'');
  page.manualBalance = true;
  page.showBalanceError('timeout');
  assert.equal(page.balanceHint,'timeout');
});

test('a stale Shenzhen summary cannot replace the new account', async () => {
  const page = cardPage();
  let finish;
  page.client = {spending: () => new Promise(resolve => {finish=resolve;})};
  const old = page.loadShenzhenSpending(0);
  page.stopSpending();
  finish({week:'123.00'});
  await old;
  assert.equal(page.shenzhenSpending,undefined);
});

test('Shenzhen trend uses cents, excludes deposits and fills empty dates across month boundary', async () => {
  const rows = [
    {tranamt:'-920',effectdate:'2026/01/29 08:00:00',tranname:'食堂'},
    {tranamt:'8000',effectdate:'20260129090000',tranname:'充值'},
    {tranamt:200,effectdate:'2026-02-02',tranname:'消费'},
    {tranamt:'-30',effectdate:'20260126120000'}
  ];
  const {CampusCardClient} = load('feature/portal/CampusCard',undefined, {
    EasHttpMethod:{GET:'GET'}, EasApiClient:{requestFirstHop: async url=>{
      if (url.includes('ssologin')) return {statusCode:200,body:JSON.stringify({code:0,data:'mock'})};
      const params = new URL(url).searchParams;
      assert.equal(params.get('beginTime'),'2026/01/27 00:00:00');
      assert.equal(params.get('endTime'),'2026/02/02 00:05:00');
      const first = params.get('pageNum') === '1';
      return {statusCode:200,body:JSON.stringify({code:0,total:4,rows:first?rows.slice(0,2):rows.slice(2)})};
    }}
  });
  const client = new CampusCardClient();
  await client.login('mock');
  assert.deepEqual(await client.trend(Date.parse('2026-02-01T16:05:00Z'),()=>true),[0,0,920,0,0,0,200]);
});

test('Benbu login waits for portal home, then opens card details exactly once', async () => {
  const page = cardPage();
  const urls = [];
  let url = 'https://ids.hit.edu.cn/authserver/login';
  page.controller = { getUrl: () => url, loadUrl: value => urls.push(value) };
  await page.readBenbuCard(page.pageRevision,40);
  assert.equal(urls.length,0);
  url = 'https://i.hit.edu.cn/portal/home/';
  await page.readBenbuCard(page.pageRevision,40);
  await page.readBenbuCard(page.pageRevision,40);
  assert.deepEqual(urls,['https://i.hit.edu.cn/portal/card/detail']);
  assert.equal(page.offerDetail,true);
});

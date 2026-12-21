const { test } = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const fs = require('node:fs');
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');

function load(file, rewrite = s => s, dependencies = {}) {
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/', file + '.ets'), 'utf8');
  const js = ts.transpileModule(rewrite(source), {compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  }}).outputText;
  const api = {};
  new Function('exports', 'require', js)(api, () => dependencies);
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

const { EasCampus } = load('feature/eas/EasSession');

function cardPage(overrides = {}) {
  const portal = {...load("feature/portal/BenbuCard"), ...load("feature/portal/CampusCard"),
    EasCampus, webview:{WebviewController:class {}}, ...overrides};
  const { Page } = load('pages/CampusCardPage', source =>
    source.slice(0, source.indexOf('const CARD_TEXT_INSET')) + 'export class Page {' +
    source.slice(source.indexOf('  aboutToAppear'), source.indexOf('  @Builder')) +
    source.slice(source.indexOf('  private dayValue'), source.indexOf('  private barHeight')) + '}', portal);
  return Object.assign(new Page(), {phase:'login', pageRevision:1, deadline:-1, readTimer:-1,
    manualBalance:false, campus:EasCampus.BENBU, spendingRevision:0, trendRevision:0, generation:0, trendDays:[],
    portalAction:'', loginTimer:-1, loginPending:false});
}

test('opening the card runs the campus-specific query instead of leaving the page loading', async () => {
  let campus = EasCampus.SHENZHEN;
  let queries = 0;
  const page = cardPage({
    EasSessionStore:{getInstance:() => ({loadPreferred:async () => ({campus,stuId:'student',sessionGeneration:1})})},
    CampusPortal:{canUseCampusCard:session => session.campus !== EasCampus.WEIHAI},
    EasWebLoginController:{configureWebCookies() {}},
    ShenzhenLedger:class {},
    ShenzhenLedgerStore:class { async open() {} },
    CampusCardClient:class {
      bind() { assert.equal(campus, EasCampus.SHENZHEN); }
      async balance() { queries++; throw Error('offline'); }
    }
  });
  page.getUIContext = () => ({getHostContext:() => ({})});
  await page.reset();
  assert.equal(queries, 1);
  assert.equal(page.phase, 'failed');
  assert.equal(page.errorText, 'offline');
  assert.equal(page.balanceBusy, false);
  campus = EasCampus.BENBU;
  await page.reset();
  assert.equal(page.phase, 'login');
  assert.equal(page.loginPending, false);
  campus = EasCampus.WEIHAI;
  await page.reset();
  assert.equal(page.phase, 'blocked');
  assert.equal(queries, 1);
});

test('Benbu and Weihai cannot enter the Shenzhen refresh or re-login flow', async () => {
  const { CARD_LOGIN_REQUIRED } = load('feature/portal/CampusCard');
  for (const campus of [EasCampus.BENBU, EasCampus.WEIHAI]) {
    const page = Object.assign(cardPage(), {campus, phase:'ready'});
    assert.equal(page.offerPortalLogin(CARD_LOGIN_REQUIRED), false);
    assert.equal(page.portalAction, '');
    page.portalAction = '重新登录';
    page.openPortalLogin();
    await page.refresh();
    assert.equal(page.phase, 'ready');
    assert.equal(page.loginPending, false);
    assert.equal(page.generation, 0);
  }
});

test('Shenzhen refresh failures keep the last card, charts and history until the user chooses login', async () => {
  const { CARD_LOGIN_REQUIRED, CARD_NETWORK_ERROR } = load('feature/portal/CampusCard');
  const card = {amount:'1.00'}, history = {count:2}, daily = [1,2,3,4,5,6,7], summary = {week:'0.28'};
  const page = Object.assign(cardPage(), {campus:EasCampus.SHENZHEN, phase:'ready', card, history,
    ledger:{state:{balanceAt:Date.now()}}, trendDays:daily, shenzhenSpending:summary});
  let error = CARD_NETWORK_ERROR;
  page.client = {balance:async () => { throw Error(error); }};
  await page.refresh();
  assert.equal(page.portalAction, '');
  assert.equal(page.phase, 'ready');
  assert.match(page.errorText, /校园网/);
  error = CARD_LOGIN_REQUIRED;
  await page.refresh();
  assert.equal(page.phase, 'ready');
  assert.equal(page.portalAction, '重新登录');
  assert.equal(page.loginPending, false);
  page.openPortalLogin();
  assert.equal(page.phase, 'login');
  page.failLogin(page.generation, '门户加载超时');
  assert.equal(page.phase, 'ready');
  assert.equal(page.card, card);
  assert.equal(page.history, history);
  assert.equal(page.trendDays, daily);
  assert.equal(page.shenzhenSpending, summary);
  page.client = {login:async () => {}, balance:async () => card};
  page.loadSpending = () => {};
  await page.refresh('manual');
  assert.equal(page.phase, 'ready');
  assert.equal(page.portalAction, '');
  assert.equal(page.errorText, '');
});

test('first refresh and ledger expiry never navigate to the login page themselves', async () => {
  const { CARD_LOGIN_REQUIRED } = load('feature/portal/CampusCard');
  const page = Object.assign(cardPage(), {campus:EasCampus.SHENZHEN, phase:'loading'});
  const expired = async () => { throw Error(CARD_LOGIN_REQUIRED); };
  page.client = {balance:async () => { throw Error('timeout'); }};
  await page.refresh();
  assert.equal(page.phase, 'failed');
  assert.equal(page.portalAction, '');
  page.client.balance = expired;
  await page.refresh();
  assert.equal(page.phase, 'ready');
  assert.equal(page.portalAction, '重新登录');
  page.portalAction = '';
  page.ledger = {sync:expired};
  await page.syncLedger(page.ledger, page.spendingRevision);
  assert.equal(page.phase, 'ready');
  assert.equal(page.portalAction, '重新登录');
  assert.equal(page.loginPending, false);
  const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/pages/CampusCardPage.ets'), 'utf8');
  const button = source.indexOf('HitaButton({ label: this.portalAction');
  assert.ok(source.indexOf('校园卡余额（元）') < button && button < source.indexOf('消费统计（已同步部分）'));
});

test('only Shenzhen opens the card hall in the in-app browser without passing credentials', () => {
  const page = cardPage();
  const calls = [];
  page.getUIContext = () => ({ getRouter: () => ({ pushUrl: route => calls.push(route) }) });
  page.openShenzhenCardHall();
  assert.equal(calls.length, 0);
  page.campus = EasCampus.SHENZHEN;
  page.openShenzhenCardHall();
  assert.deepEqual(calls, [{
    url: 'pages/WebBrowserPage',
    params: { title: '一卡通服务大厅', url: 'https://yktdt.utsz.edu.cn/plat/shouyeUser' }
  }]);
});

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

test('switching campuses clears the pending trend and ignores the previous account result', async () => {
  const page = cardPage();
  let finish;
  page.campus = EasCampus.SHENZHEN;
  page.client = {trend: () => new Promise(resolve => {finish = resolve;})};
  const pending = page.loadTrend();
  assert.equal(page.trendBusy, true);
  page.clearSpending();
  page.campus = EasCampus.BENBU;
  assert.equal(page.trendBusy, false);
  page.trendDays = [0, 0, 0, 0, 0, 0, 100];
  finish({daily:[0, 0, 0, 0, 0, 0, 200],summary:{month:'2.00'}});
  await pending;
  assert.equal(page.trendDays[6], 100);
  assert.equal(page.shenzhenSpending, undefined);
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
      assert.equal(params.get('status'),'1');
      assert.equal(params.has('beginTime'),false);
      assert.equal(params.has('endTime'),false);
      const first = params.get('pageNum') === '1';
      return {statusCode:200,body:JSON.stringify({code:0,total:4,rows:first?rows.slice(0,2):rows.slice(2)})};
    }}
  });
  const client = new CampusCardClient();
  await client.login('mock');
  const bills = await client.trend(Date.parse('2026-02-01T16:05:00Z'),()=>true);
  assert.deepEqual(bills.daily,[0,0,920,0,0,0,200]);
  assert.deepEqual(bills.summary,{yesterday:'0.00',week:'2.00',month:'2.00'});
});

async function billClient(response) {
  const {CampusCardClient} = load('feature/portal/CampusCard',undefined, {
    EasHttpMethod:{GET:'GET'}, EasApiClient:{requestFirstHop: async url => {
      const reply = url.includes('ssologin') ? {data:'mock'} : response(new URL(url).searchParams);
      return {statusCode:200,body:JSON.stringify({code:0,...reply})};
    }}
  });
  const client = new CampusCardClient();
  await client.login('mock');
  return client;
}

test('recent bills supply both calendar totals and the seven-day chart in Shanghai time', async () => {
  const client = await billClient(params => {
    assert.equal(params.get('status'),'1');
    assert.equal(params.get('pageSize'),'100');
    return {data:{total:'6',rows:[
      {effectdate:20261201070500,tranamt:320},
      {effectdate:'2026-12-13',tranamt:'-103'},
      {effectdate:'2026/12/14 09:00',tranamt:300},
      {effectdate:Date.parse('2026-12-17T16:02:00Z'),tranamt:'-1050.00'},
      {effectdate:'2026-12-18',tranamt:-1300,tranname:'消费退款'},
      {effectdate:'2026-12-19',tranamt:10000,tranname:'充值'}
    ]}};
  });
  const bills = await client.trend(Date.parse('2026-12-19T09:00:00Z'),()=>true);
  assert.deepEqual(bills.daily,[103,300,0,0,0,1050,0]);
  assert.equal(bills.latestDay, '2026/12/19');
  assert.deepEqual(bills.summary,{yesterday:'10.50',week:'13.50',month:'17.73'});
});

test('a newer balance date makes a missing day pending, not a zero or an inferred purchase', () => {
  const page = cardPage();
  page.trendTime = Date.parse('2026-12-18T16:01:00Z');
  page.card = {processedAt:'2026-12-19 00:00:02'};
  const bills = {daily:[0,0,0,0,0,210,0],latestDay:'2026/12/18',summary:{yesterday:'2.10'}};
  page.showBills(bills);
  assert.equal(page.dayValue(6),'待同步');
  assert.equal(page.dayValue(5),'¥ 2.10');
  page.showBills({...bills,latestDay:'2026/12/19'});
  assert.equal(page.dayValue(6),'¥ 0.00');
  page.showBills({...bills,latestDay:'2026/12/19',daily:[0,0,0,0,0,210,199]});
  assert.equal(page.dayValue(6),'¥ 1.99');
  page.card = {processedAt:'20261218234900'};
  page.showBills(bills);
  assert.equal(page.dayValue(6),'¥ 0.00');
});

test('only verified same-session, same-day bills can be reused; changed postings force a recheck', async () => {
  let sno = '332026000001', procdatetime = '2026/12/19 14:00:00';
  const {CampusCardClient} = load('feature/portal/CampusCard',undefined,{
    EasHttpMethod:{GET:'GET'}, EasApiClient:{requestFirstHop: async (url, method, headers) => {
      assert.match(headers.get('Cache-Control'),/no-cache/);
      const result = url.includes('ssologin') ? {data:'mock'} : url.includes('getBillSummary') ?
        {data:{sno,procdatetime,cardbalance:'100'}} : {rows:[{effectdate:'2026/12/18',tranamt:120}],total:1};
      return {statusCode:200, body:JSON.stringify({code:0,...result})};
    }}
  });
  const first = new CampusCardClient();
  const now = Date.parse('2026-12-19T15:59:40Z');
  await first.login('first');
  await first.balance('2026000001',3);
  const result = await first.trend(now,()=>true);
  assert.equal(result.latestDay,'2026/12/18');
  const client = new CampusCardClient();
  await client.login('second');
  assert.equal(client.cachedBills(now),undefined);
  await client.balance('2026000001',3);
  assert.deepEqual(client.cachedBills(now+1000,true),result);
  assert.equal(client.cachedBills(now+20000),undefined);
  procdatetime = '2026/12/19 23:59:50';
  await client.balance('2026000001',3);
  assert.equal(client.cachedBills(now+10000,true),undefined);
  assert.deepEqual(client.cachedBills(now+10000),result);
  await client.balance('2026000001',4);
  assert.equal(client.cachedBills(now),undefined);
  sno = '332026000002';
  await client.balance('2026000002',3);
  assert.equal(client.cachedBills(now),undefined);
  await assert.rejects(client.balance('2026000001',3),/账号/);
  assert.equal(client.cachedBills(now),undefined);
});

test('a warm entry skips a redundant query, manual updates keep the chart visible and coalesce taps', async () => {
  const page = cardPage();
  page.campus = EasCampus.SHENZHEN;
  let calls = 0, finish;
  const cached = {daily:[0,0,0,0,0,200,0],latestDay:'',summary:{yesterday:'2.00'}};
  page.client = {login: async()=>{}, balance: async()=>({processedAt:''}), cachedBills:()=>cached, cachedTime:()=>'12:00',
    trend:()=>new Promise(resolve=>{calls++;finish=resolve;})};
  await page.refresh('test');
  assert.equal(calls,0);
  assert.equal(page.spendingBusy,false);
  page.selectedDay = 5;
  await Promise.all([page.refresh(),page.refresh()]);
  assert.equal(page.phase,'ready');
  assert.equal(calls,1);
  assert.equal(page.spendingBusy,true);
  assert.match(page.spendingMessage,/12:00/);
  assert.deepEqual(page.shenzhenSpending,cached.summary);
  assert.deepEqual(page.trendDays,cached.daily);
  assert.equal(page.selectedDay,5);
  finish({...cached,daily:[0,0,0,0,0,200,125]});
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(page.spendingBusy,false);
  assert.equal(page.spendingMessage,'');
  assert.equal(page.dayValue(6),'¥ 1.25');
  page.client.trend = async()=>{throw Error('timeout')};
  await page.refresh();
  await new Promise(resolve=>setImmediate(resolve));
  assert.match(page.spendingMessage,/上次结果/);
  assert.deepEqual(page.trendDays,cached.daily);
  assert.equal(page.spendingBusy,false);
});

test('reopening shares the pending request only for the same verified login and saves no raw bills', async () => {
  let saved, finish, requests = 0;
  const waiting = new Promise(resolve=>{finish=resolve;});
  const asset = {
    Tag:{ALIAS:1,ACCESSIBILITY:2,SYNC_TYPE:3,CONFLICT_RESOLUTION:4,SECRET:5,RETURN_TYPE:6},
    Accessibility:{DEVICE_UNLOCKED:2},SyncType:{NEVER:0},ConflictResolution:{OVERWRITE:0},ReturnType:{ALL:0},
    add:async attrs=>{saved=attrs;},query:async()=>saved?[saved]:[]
  };
  const deps = {asset,buffer:Buffer,util:{TextEncoder:class {encodeInto(s){return Buffer.from(s);}}},
    EasHttpMethod:{GET:'GET'},EasApiClient:{requestFirstHop:async url=>{
      if (url.includes('getBillDetailList')) {
        requests++;
        await waiting;
        return {statusCode:200,body:JSON.stringify({code:0,total:1,rows:[
          {effectdate:'2026/12/18',tranamt:750,mercname:'merchant'}
        ]})};
      }
      const data=url.includes('ssologin')?'test-token':{sno:'2026000001',cardbalance:98765,procdatetime:'20261219110000'};
      return {statusCode:200,body:JSON.stringify({code:0,data})};
    }}};
  const module = () => load('feature/portal/CampusCard',undefined,deps).CampusCardClient;
  async function open(Client,generation) {
    const client = new Client();
    await client.login('mock');
    await client.balance('2026000001',generation);
    return client;
  }
  const Client = module();
  const now=Date.parse('2026-12-19T09:00:00Z');
  const first=await open(Client,3), next=await open(Client,3), other=await open(Client,4);
  let current=true;
  const old=first.trend(now,()=>current);
  current=false;
  const fresh=next.trend(now+500,()=>true);
  let otherActive=true;
  const cancelled=other.trend(now+500,()=>otherActive);
  otherActive=false;
  assert.equal(requests,2);
  finish();
  await Promise.all([assert.rejects(old,/取消/),assert.rejects(cancelled,/取消/)]);
  const result=await fresh;
  assert.equal(saved.get(asset.Tag.ACCESSIBILITY),2);
  assert.equal(saved.get(asset.Tag.SYNC_TYPE),0);
  assert.doesNotMatch(saved.get(asset.Tag.SECRET).toString(),/merchant|98765|test-token|tranamt/);
  assert.deepEqual((await open(module(),3)).cachedBills(now+3000),result);
  assert.equal((await open(module(),4)).cachedBills(now+3000),undefined);
  assert.equal((await open(module(),3)).cachedBills(now+65000,true),undefined);
  saved.set(asset.Tag.SECRET,Buffer.from('{'));
  assert.equal((await open(module(),3)).cachedBills(now+3000),undefined);
});

test('newest-first pages stop after covering the month and the last seven days', async () => {
  const calls = [];
  const client = await billClient(params => {
    calls.push(params.get('pageNum'));
    return {total:2000,rows:[
      {effectdate:'2026-12-19',tranamt:-120},
      {effectdate:'2026-12-01',tranamt:-160},
      {effectdate:'2026-11-30',tranamt:-280}
    ]};
  });
  const bills = await client.trend(Date.parse('2026-12-19T09:00:00Z'),()=>true);
  assert.deepEqual(bills.summary,{yesterday:'0.00',week:'1.20',month:'2.80'});
  assert.deepEqual(calls,['1']);
});

test('a verified zero is shown, but an all-zero fallback is marked unverified after a detail failure', async () => {
  const page = cardPage();
  page.campus = EasCampus.SHENZHEN;
  const zeros = {yesterday:'0.00',week:'0.00',month:'0.00'};
  const daily = Array(7).fill(0);
  page.client = {trend: async () => ({daily,summary:zeros})};
  page.loadSpending();
  await new Promise(resolve=>setImmediate(resolve));
  assert.deepEqual(page.trendDays,daily);
  assert.deepEqual(page.shenzhenSpending,zeros);
  assert.equal(page.spendingBusy,false);
  page.client = {trend:async()=>{ throw Error('消费明细查询超时'); },spending:async()=>zeros};
  page.loadSpending();
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(page.shenzhenSpending,undefined);
  assert.match(page.spendingMessage,/核对/);
  assert.match(page.trendMessage,/超时/);
  assert.equal(page.trendBusy,false);
  assert.equal(page.spendingBusy,false);
});

test('an empty bill is zero but missing pages and invalid fields never become zero spending', async () => {
  const now = Date.parse('2026-12-19T09:00:00Z');
  const empty = await billClient(() => ({total:'0',rows:[]}));
  assert.deepEqual((await empty.trend(now,()=>true)).summary,{yesterday:'0.00',week:'0.00',month:'0.00'});
  for (const reply of [{total:1,rows:[]}, {total:2,rows:[{effectdate:'20261217',tranamt:5}]},
    {total:1,rows:[{effectdate:'2026-12-34',tranamt:100}]}, {total:1,rows:[{effectdate:'20261218'}]}]) {
    const client = await billClient(params => params.get('pageNum') === '1' ? reply : {total:reply.total,rows:[]});
    await assert.rejects(client.trend(now,()=>true),/消费/);
  }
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

test('rolling main campus snapshots keep old months and repeated payments without doubling on refresh', () => {
  const card = load('feature/portal/CampusCard');
  const {ShenzhenLedger,HistoryRange,HistoryView} = load('feature/portal/ShenzhenLedger', s=>s,card);
  const now = Date.parse('2026-02-02T04:00:00Z');
  const ledger = new ShenzhenLedger();
  const balance = {amount:'24.00',processedAt:'',status:''};
  const row = {effectdate:'20260201080502',tranamt:-320,tranname:'消费'};
  const old = {...row,effectdate:'20251226080500'};
  const first = ledger.mergeMonth(balance,[old],now);
  const second = ledger.mergeMonth(balance,[row,row],now);
  const restored = new ShenzhenLedger();
  restored.restore(ledger.state,first.concat(second));
  restored.mergeMonth(balance,[row,row],now);
  const view = new HistoryView();
  assert.equal(restored.query(view,now).amount,'6.40');
  view.range = HistoryRange.YEAR;
  view.year = 2025;
  assert.equal(restored.query(view,now).amount,'3.20');
  view.range = HistoryRange.ALL;
  assert.equal(restored.query(view,now).count,3);
  assert.equal(restored.query(view,now).amount,'9.60');
  assert.throws(()=>restored.mergeMonth(balance,[row,{...row,effectdate:'bad'}],now));
  assert.equal(restored.query(view,now).count,3);
});

function ledgerFixture(t) {
  const sql = new DatabaseSync(':memory:');
  t.after(() => sql.close());
  const db = {
    executeSql:async (query, args = []) => sql.prepare(query).run(...args),
    querySql:async (query, args) => {
      const rows = sql.prepare(query).all(...args);
      let i = -1;
      return {goToNextRow:() => ++i < rows.length, getString:col => Object.values(rows[i])[col], close() {}};
    }
  };
  const {ShenzhenLedgerStore} = load('feature/portal/ShenzhenLedgerStore', undefined, {
    EasCampus,
    relationalStore:{SecurityLevel:{S3:3}, getRdbStore:async (_,config) => {
      assert.equal(config.encrypt, true);
      assert.equal(config.securityLevel, 3);
      return db;
    }}
  });
  const card = load('feature/portal/CampusCard');
  const {ShenzhenLedger,HistoryView,HistoryRange} = load('feature/portal/ShenzhenLedger', undefined, card);
  const all = Object.assign(new HistoryView(), {range:HistoryRange.ALL});
  return async (student, revision, campus = EasCampus.SHENZHEN) => {
    const store = new ShenzhenLedgerStore(student, revision, campus);
    const ledger = new ShenzhenLedger();
    await store.open({}, ledger);
    return {store, ledger, history:() => ledger.query(all, Date.now())};
  };
}

test('Benbu keeps the original ledger key and does not inherit Shenzhen cross-login retention', async t => {
  const open = ledgerFixture(t);
  const main = await open('student', 1, EasCampus.BENBU);
  assert.equal(main.store.student, 'benbu:student');
  const rows = main.ledger.mergeMonth({amount:'2.00', processedAt:'', status:''},
    [{effectdate:Date.now(), tranamt:-10}], Date.now());
  await main.store.save(main.ledger.state, rows);
  assert.equal((await open('student', 1, EasCampus.BENBU)).history().count, 1);
  assert.equal((await open('student', 2, EasCampus.BENBU)).ledger.state, undefined);
  assert.equal((await open('student', 2)).ledger.state, undefined);
});

test('the encrypted Shenzhen ledger survives re-login and old writes cannot replace a new account snapshot', async t => {
  const open = ledgerFixture(t);
  const balance = {amount:'2.00', processedAt:'', status:''};
  const when = Date.parse('2025-01-02T00:00:00Z');
  const payment = {effectdate:when, tranamt:-130};
  const first = await open('student', 1);
  first.ledger.begin(balance, when);
  const batch = first.ledger.accept({rows:[payment,payment],total:2}, when);
  await first.store.save(first.ledger.state, batch);
  assert.equal((await open('other', 2)).ledger.state, undefined);
  assert.equal((await open('student', 2, EasCampus.BENBU)).ledger.state, undefined);
  const next = await open('student', 2);
  assert.deepEqual(next.ledger.state.card, balance);
  assert.equal(next.history().count, 2);
  await first.store.save({...first.ledger.state,card:{...balance,amount:'9.00'}}, []);
  const current = await open('student', 2);
  assert.deepEqual(current.ledger.state.card, balance);
  current.ledger.begin(balance, Date.now());
  const recent = {effectdate:Date.now() - 1000, tranamt:-20};
  const added = current.ledger.accept({rows:[recent,payment,payment],total:3}, Date.now());
  await current.store.save(current.ledger.state, added);
  const restored = await open('student', 3);
  assert.equal(restored.history().count, 3);
  assert.equal(restored.history().amount, '2.80');
});

test('a changed first download retains the old prefix offline and replays without losing or doubling payments', async t => {
  const open = ledgerFixture(t);
  const balance = {amount:'1.00', processedAt:'', status:''};
  const now = Date.now();
  const rows = Array.from({length:42}, (_,i) => ({effectdate:now - i * 1000, tranamt:-10}));
  const first = await open('student', 1);
  first.ledger.begin(balance, now);
  const prefix = first.ledger.accept({rows:rows.slice(1,21), total:41}, now);
  await first.store.save(first.ledger.state, prefix);
  const next = await open('student', 2);
  next.ledger.begin(balance, now);
  const pages = [];
  await assert.rejects(next.ledger.sync({historyPage:async page => {
    pages.push(page);
    if (pages.length === 3) throw Error('offline');
    return {rows:rows.slice((page-1)*20, page*20), total:42};
  }}, () => true, (state, batch) => next.store.save(state, batch)), /offline/);
  assert.deepEqual(pages, [2,1,2]);
  const restored = await open('student', 3);
  assert.equal(restored.history().count, 21);
  restored.ledger.begin(balance, now);
  await restored.ledger.sync({historyPage:async page => ({
    rows:rows.slice((page-1)*20, page*20), total:42
  })}, () => true, (state, batch) => restored.store.save(state, batch));
  const final = await open('student', 4);
  assert.equal(final.history().count, 42);
  assert.equal(final.history().amount, '4.20');
  assert.equal(final.history().complete, true);
});

function portalFixture() {
  const state = { student: '2026000001', active: true, tickets: 0, exchanges: 0, requests: [], reject: '' };
  const { CampusCardClient } = load('feature/portal/CampusCard', undefined, {
    EasHttpMethod: { GET: 'GET' },
    EasApiClient: { requestFirstHop: async (url, method, headers) => {
      const token = headers.get('token');
      const ok = data => ({ statusCode: 200, body: JSON.stringify({ code: 200, data }) });
      if (url.includes('/ssologin?')) {
        assert.equal(token, undefined);
        return ok('fixture' + ++state.exchanges);
      }
      state.requests.push([new URL(url).pathname.split('/').pop(), token]);
      if (state.reject === 'all' || state.reject === token) return { statusCode: 401 };
      if (state.reject === 'network') return { statusCode: 0 };
      if (url.includes('getBillSummaryBySno')) return ok({ sno: state.student, cardbalance: 123 });
      return ok({ rows: [], total: 0 });
    } }
  });
  state.client = (generation = 1, isolated = false) => {
    const client = new CampusCardClient();
    client.bind('2026000001', generation, async () => 'callback' + ++state.tickets,
      async () => state.active, isolated);
    return client;
  };
  return state;
}

test('Shenzhen card shares verified memory tokens across pages, renews at ten hours and isolates login generations', async () => {
  const f = portalFixture();
  const now = Date.now;
  let time = now();
  Date.now = () => time;
  try {
    const balance = client => client.balance(f.student, 1);
    await Promise.all([balance(f.client()), balance(f.client())]);
    assert.equal(f.exchanges, 1);
    time += 36000000 - 1;
    await balance(f.client());
    assert.equal(f.exchanges, 1);
    time++;
    await balance(f.client());
    assert.equal(f.exchanges, 2);
    await f.client(2).balance(f.student, 2);
    assert.equal(f.exchanges, 3);
    const privateClient = f.client(2, true);
    await privateClient.login('manual');
    await privateClient.balance(f.student, 2);
    assert.equal(f.exchanges, 4);
    assert.equal(f.tickets, 3);
  } finally { Date.now = now; }
});

test('concurrent card expiry coalesces reauthentication and verifies the account before retrying bills', async () => {
  const f = portalFixture(), client = f.client();
  await client.balance(f.student, 1);
  f.reject = 'fixture1';
  await Promise.all([1, 2].map(page => client.historyPage(page, 0, Date.now())));
  assert.equal(f.exchanges, 2);
  assert.deepEqual(f.requests.filter(x => x[1] === 'fixture2').map(x => x[0]),
    ['getBillSummaryBySno', 'getBillDetailList', 'getBillDetailList']);
  f.reject = 'fixture2';
  f.student = '2026000002';
  await assert.rejects(client.historyPage(1, 0, Date.now()), /账号不一致/);
  assert.deepEqual(f.requests.filter(x => x[1] === 'fixture3').map(x => x[0]), ['getBillSummaryBySno']);
});

test('card recovery stops after one renewal, ignores network faults and blocks logged-out clients', async () => {
  const f = portalFixture(), client = f.client();
  await client.balance(f.student, 1);
  f.reject = 'network';
  await assert.rejects(client.balance(f.student, 1), /超时/);
  assert.equal(f.exchanges, 1);
  f.reject = 'all';
  await assert.rejects(client.balance(f.student, 1), /已失效/);
  assert.equal(f.exchanges, 2);
  f.active = false;
  await assert.rejects(client.balance(f.student, 1), /账号已变化/);
  assert.equal(f.tickets, 2);
});

test('only explicit portal authentication errors require interactive login', async () => {
  let response;
  const { CampusCardClient, CARD_LOGIN_REQUIRED, CARD_REFRESH_FAILED } = load('feature/portal/CampusCard', undefined, {
    EasHttpMethod: {GET:'GET'}, EasApiClient: {requestFirstHop:async () => response}
  });
  let ticket = '';
  const client = new CampusCardClient();
  client.bind('student', 1, async () => ticket, async () => true, false);
  const balance = () => client.balance('student', 1);
  await assert.rejects(balance(), { message: CARD_REFRESH_FAILED });
  ticket = 'callback';
  for (response of [
    {statusCode:503}, {statusCode:403}, {statusCode:200, body:'<html>maintenance</html>'},
    {statusCode:200, body:JSON.stringify({code:200, data:''})},
    ...['参数缺失', 'token 服务不可用', '登录接口错误'].map(msg =>
      ({statusCode:200, body:JSON.stringify({code:500, msg})}))
  ]) await assert.rejects(balance(), error => !/登录/.test(error.message));
  for (response of [
    {statusCode:401}, {statusCode:302, location:'https://ids.hit.edu.cn/authserver/login?service=test'},
    {statusCode:200, body:JSON.stringify({code:401})},
    {statusCode:200, body:JSON.stringify({code:500, msg:'token已失效'})}
  ]) await assert.rejects(balance(), { message: CARD_LOGIN_REQUIRED });
});

test('silent CAS distinguishes timeouts and unexpected pages from an actual sign-in prompt', async () => {
  let response = {statusCode:0};
  const card = load('feature/portal/CampusCard');
  const { silentCardTicket } = load('feature/portal/ShenzhenCardLogin', undefined, {
    ...card, ...load('feature/eas/EasSessionStatus'), url: { URL: Object.assign(URL, {parseURL:URL.parse}) },
    cookiesFor:async () => new Map(), rememberCookies() {}, EasSession:{buildCookieHeader:() => ''},
    EasHttpMethod:{GET:'GET'}, EasApiClient:{requestFirstHop:async () => response}
  });
  await assert.rejects(silentCardTicket(), {message:card.CARD_NETWORK_ERROR});
  response = {statusCode:200, body:'<p>维护中</p>'};
  assert.equal(await silentCardTicket(), '');
  response = {statusCode:503, body:'<input type="password">'};
  assert.equal(await silentCardTicket(), '');
  response = {statusCode:200, body:'<form action="/authserver/login"><input type="password"></form>'};
  await assert.rejects(silentCardTicket(), {message:card.CARD_LOGIN_REQUIRED});
  response = {statusCode:302, location:'/authserver/reauthcheck/index.html'};
  await assert.rejects(silentCardTicket(), {message:card.CARD_LOGIN_REQUIRED});
});

test('silent card SSO limits redirects to CAS and the portal with separate cookie headers', async () => {
  const card = load('feature/portal/CampusCard');
  const calls = [];
  let next = 'https://dxcdp.hitsz.edu.cn/portal-api/login_cas?ticket=fixture';
  const { silentCardTicket } = load('feature/portal/ShenzhenCardLogin', undefined, {
    ...card, url: { URL: Object.assign(URL, { parseURL: URL.parse }) },
    cookiesFor: async target => new Map([['scope', target.host]]), rememberCookies() {},
    EasSession: { buildCookieHeader: jar => jar.get('scope') }, EasHttpMethod: { GET: 'GET' },
    EasApiClient: { requestFirstHop: async (url, method, headers) => {
      const host = new URL(url).host;
      assert.equal(headers.get('Cookie'), host);
      calls.push(host);
      return { statusCode: 302, location: host.startsWith('ids.') ? next : '/portal/#/?t=fixture' };
    } }
  });
  assert.equal(await silentCardTicket(), 'fixture');
  next = 'https://other.example/portal-api/login_cas';
  assert.equal(await silentCardTicket(), '');
  assert.deepEqual(calls, ['ids.hit.edu.cn', 'dxcdp.hitsz.edu.cn', 'ids.hit.edu.cn']);
});

test('a delayed portal exchange cannot issue authenticated requests after switching account', async () => {
  const f = portalFixture(), original = f.client();
  let resume;
  original.bind(f.student, 9, () => new Promise(resolve => { resume = resolve; }), async () => true, false);
  const pending = original.balance(f.student, 9);
  await new Promise(resolve => setImmediate(resolve));
  f.client(10);
  resume('late');
  await assert.rejects(pending, /账号已变化/);
  assert.equal(f.exchanges, 0);
  assert.equal(f.requests.length, 0);
});

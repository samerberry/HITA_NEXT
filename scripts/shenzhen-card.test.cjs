const { test } = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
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
const { PortalBrowser } = load('feature/portal/PortalBrowser');

function cardPage(overrides = {}) {
  const portal = {...load("feature/portal/BenbuCard"), ...load("feature/portal/WeihaiCard"), ...load("feature/portal/CampusCard"),
    EasCampus, webview:{WebviewController:class {}}, canReachCardPortal:async () => true,
    watchCardNetwork:() => () => {}, ...overrides};
  const { Page } = load('pages/CampusCardPage', source =>
    source.slice(0, source.indexOf('const CARD_TEXT_INSET')) + 'export class Page {' +
    source.slice(source.indexOf('  aboutToAppear'), source.indexOf('  @Builder')) +
    source.slice(source.indexOf('  private dayValue'), source.indexOf('  private barHeight')) + '}', portal);
  return Object.assign(new Page(), {phase:'login', pageRevision:1, deadline:-1, readTimer:-1,
    manualBalance:false, campus:EasCampus.BENBU, spendingRevision:0, trendRevision:0, generation:0, trendDays:[],
    browser:new PortalBrowser(PortalBrowser.CARD), routeRevision:0, pageHidden:false, cardWebVPN:false,
    portalAction:'', loginTimer:-1, loginPending:false, hallMounted:false, hallVisible:false,
    hallSession:{prepare:async () => {}, dispose:() => {}}});
}

test('opening the card runs the campus-specific query instead of leaving the page loading', async () => {
  let campus = EasCampus.SHENZHEN;
  let queries = 0, probes = 0;
  const page = cardPage({
    canReachCardPortal:async () => { probes++; return true; },
    EasSessionStore:{getInstance:() => ({loadPreferred:async () => ({campus,stuId:'student',sessionGeneration:1})})},
    CampusPortal:{canUseCampusCard:() => true},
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
  assert.equal(page.phase, 'login');
  assert.equal(page.loginPending, true);
  page.stopCardRead();
  assert.equal(queries, 1);
  assert.equal(probes, 1);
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

test('only Shenzhen mounts the card hall and keeps it alive when returning home', async () => {
  const page = cardPage();
  let opens = 0;
  page.hallSession.prepare = async () => { opens++; };
  await page.openShenzhenCardHall();
  assert.equal(page.hallMounted, false);
  assert.equal(page.hallVisible, false);
  page.campus = EasCampus.SHENZHEN;
  await page.openShenzhenCardHall();
  assert.equal(page.hallMounted, true);
  assert.equal(page.hallVisible, true);
  assert.equal(opens, 1);
  page.closeShenzhenCardHall();
  assert.equal(page.hallMounted, true);
  assert.equal(page.hallVisible, false);
  await page.openShenzhenCardHall();
  assert.equal(page.hallMounted, true);
  assert.equal(page.hallVisible, true);
});

test('card hall back uses web history before hiding the persistent hall', () => {
  const page = Object.assign(cardPage(), {
    campus:EasCampus.SHENZHEN, hallMounted:true, hallVisible:true
  });
  let history = 1;
  page.hallController = {
    accessBackward: () => history > 0,
    backward: () => { history--; }
  };
  assert.equal(page.onBackPress(), true);
  assert.equal(history, 0);
  assert.equal(page.hallVisible, true);
  assert.equal(page.onBackPress(), true);
  assert.equal(page.hallVisible, false);
  assert.equal(page.hallMounted, true);
});

test('returning home from portal login ignores late callbacks and preserves card data and retry action', () => {
  const card = {amount:'1.00'};
  const page = Object.assign(cardPage(), {campus:EasCampus.SHENZHEN, phase:'ready', card, portalAction:'重新登录'});
  page.openPortalLogin();
  const attempt = page.loginAttempt;
  assert.equal(page.isLoggingIn(attempt), true);
  page.leavePortalLogin();
  page.failLogin(attempt, 'late');
  assert.equal(page.phase, 'ready');
  assert.equal(page.isLoggingIn(attempt), false);
  assert.equal(page.loginPending, false);
  assert.equal(page.card, card);
  assert.equal(page.portalAction, '重新登录');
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

function coldStartFixture() {
  const state = { tickets: 0, summaries: [], status: 200, sno: 'student', blocked: false };
  const records = new Map();
  const asset = {
    Tag: {ALIAS:1, ACCESSIBILITY:2, SYNC_TYPE:3, CONFLICT_RESOLUTION:4, SECRET:5, RETURN_TYPE:6},
    Accessibility: {DEVICE_UNLOCKED:2}, SyncType: {NEVER:0}, ConflictResolution: {OVERWRITE:0}, ReturnType: {ALL:0},
    async add(attrs) {
      if (state.blocked) throw Error('locked');
      if (state.beforeWrite) await state.beforeWrite();
      records.set(attrs.get(this.Tag.ALIAS).toString(), attrs);
    },
    async query(attrs) {
      if (state.blocked) throw Error('locked');
      const saved = records.get(attrs.get(this.Tag.ALIAS).toString());
      return saved ? [saved] : [];
    },
    async remove(attrs) { records.delete(attrs.get(this.Tag.ALIAS).toString()); }
  };
  const requestFirstHop = async (target, method, headers) => {
    const path = new URL(target).pathname;
    if (path.endsWith('ssologin')) return {statusCode:200, body:JSON.stringify({code:0, data:'grant' + state.tickets})};
    assert.ok(path.endsWith('getBillSummaryBySno'));
    state.summaries.push(headers.get('token'));
    const statusCode = state.status;
    state.status = 200;
    return {statusCode, body:JSON.stringify({code:0, data:{sno:state.sno, cardbalance:123}})};
  };
  state.portal = () => load('feature/portal/CampusCard', undefined, {
    asset, buffer: Buffer, util: {TextEncoder:class {encodeInto(s) { return Buffer.from(s); }}},
    EasHttpMethod:{GET:'GET'}, EasApiClient:{requestFirstHop}
  });
  state.restart = ({student = 'student', generation = 1, isolated = false, vpn = false} = {}) => {
    const { CampusCardClient } = state.portal();
    const gateway = {request:(target, headers) => requestFirstHop(target, 'GET', headers), reset() {}};
    const client = new CampusCardClient(vpn ? gateway : undefined);
    client.bind(student, generation, async () => 'ticket' + ++state.tickets, async () => true, isolated);
    return {balance:() => client.balance(student, generation), logout:() => CampusCardClient.clearShenzhenLogin()};
  };
  state.saved = () => {
    const attrs = records.get('hita.shenzhen.card.direct.v1');
    if (!attrs) return undefined;
    assert.equal(attrs.get(asset.Tag.ACCESSIBILITY), asset.Accessibility.DEVICE_UNLOCKED);
    assert.equal(attrs.get(asset.Tag.SYNC_TYPE), asset.SyncType.NEVER);
    return JSON.parse(attrs.get(asset.Tag.SECRET).toString());
  };
  return state;
}

test('hall document startup restores only its own sign-in, including after a process restart', async () => {
  const f = coldStartFixture();
  const now = Date.now();
  let core = f.portal();
  const create = async (student = 'student') => {
    const hall = load('feature/portal/ShenzhenCardHall', undefined, core);
    let frame = hall.CARD_HALL_URL;
    const bridge = new hall.ShenzhenCardHallSession({getLastJavascriptProxyCallingFrameUrl: () => frame});
    await bridge.prepare(student, 1);
    return {hall, bridge, frame: value => { frame = value; }};
  };
  const document = ({hall, bridge}, href = hall.CARD_HALL_URL, main = true) => {
    const location = new URL(href);
    const window = {[hall.CARD_HALL_BRIDGE]: bridge};
    window.top = main ? window : {};
    const context = vm.createContext({location, window, queueMicrotask});
    vm.runInContext(`
      class Storage {
        values = new Map();
        setItem(key, value) { this.values.set(key, value); }
        getItem(key) { return this.values.get(key) ?? null; }
        removeItem(key) { this.values.delete(key); }
        clear() { this.values.clear(); }
      }
      const sessionStorage = new Storage();
      const localStorage = new Storage();
    `, context);
    vm.runInContext(hall.CARD_HALL_SCRIPT, context);
    return code => vm.runInContext(code, context);
  };
  const first = await create();
  const login = document(first);
  login(`sessionStorage.setItem('visitor_token', 'guest');
    sessionStorage.setItem('userInfo', 'private-data');`);
  await Promise.resolve();
  assert.equal(await core.loadShenzhenCardHallSession('student', 1), undefined);
  login(`sessionStorage.setItem('access_token', 'hall-grant');
    sessionStorage.setItem('token_type', 'bearer');`);
  await Promise.resolve();
  const saved = await core.loadShenzhenCardHallSession('student', 1);
  assert.equal(saved.token, 'hall-grant');
  assert.ok(saved.savedAt >= now);
  assert.doesNotMatch(JSON.stringify(saved), /private-data|guest/);

  core = f.portal();
  const cold = await create();
  cold.frame(cold.hall.CARD_HALL_ORIGIN + '.example/plat/shouyeUser');
  assert.equal(cold.bridge.take(), '');
  cold.bridge.record('foreign', 'bearer');
  cold.frame(cold.hall.CARD_HALL_URL);
  assert.equal(document(cold, cold.hall.CARD_HALL_URL, false)(`sessionStorage.getItem('access_token')`), null);
  assert.equal(document(await create('different'))(`sessionStorage.getItem('access_token')`), null);
  const reopened = document(cold);
  assert.equal(reopened(`sessionStorage.getItem('access_token')`), 'hall-grant');
  await Promise.resolve();
  assert.equal((await core.loadShenzhenCardHallSession('student', 1)).savedAt, saved.savedAt);
  assert.equal(cold.bridge.take(), '');
  assert.equal(await core.loadShenzhenCardHallSession('student', 2), undefined);
  reopened(`sessionStorage.clear()`);
  await Promise.resolve();
  assert.equal(await core.loadShenzhenCardHallSession('student', 1), undefined);
  assert.equal(document(await create())(`sessionStorage.getItem('access_token')`), null);
});

test('direct card login survives a cold start, verifies a fresh balance and never extends its lifetime', async () => {
  const f = coldStartFixture(), now = Date.now;
  let time = now();
  Date.now = () => time;
  try {
    await f.restart().balance();
    assert.deepEqual(f.saved(), {student:'student', generation:1, token:'grant1', issuedAt:time});
    time += 36000000 - 1;
    const reopened = f.restart();
    await Promise.all([reopened.balance(), reopened.balance()]);
    assert.deepEqual(f.summaries, ['grant1', 'grant1']);
    assert.equal(f.tickets, 1);
    time++;
    await f.restart().balance();
    assert.deepEqual(f.summaries, ['grant1', 'grant1', 'grant2']);
    time--;
    await f.restart().balance();
    assert.equal(f.tickets, 3, 'clock rollback must not revive a future grant');
  } finally { Date.now = now; }
});

test('a cold start keeps a valid direct login offline, renews a rejected one once and blocks a mismatched card', async () => {
  const f = coldStartFixture();
  await f.restart().balance();
  for (f.status of [0, 403, 503]) {
    await assert.rejects(f.restart().balance(), /超时|暂时无法访问/);
    assert.equal(f.saved().token, 'grant1');
    assert.equal(f.tickets, 1);
  }
  f.status = 401;
  await f.restart().balance();
  assert.deepEqual(f.summaries.slice(-2), ['grant1', 'grant2']);
  assert.equal(f.saved().token, 'grant2');
  f.sno = 'other';
  await assert.rejects(f.restart().balance(), /账号不一致/);
  assert.equal(f.saved(), undefined);
  assert.equal(f.tickets, 2);
});

test('direct grants stay separate from WebVPN, private login, replacement logins and other students', async () => {
  const f = coldStartFixture();
  await f.restart().balance();
  await f.restart({vpn:true}).balance();
  await f.restart({isolated:true}).balance();
  await f.restart().balance();
  assert.deepEqual(f.summaries, ['grant1', 'grant2', 'grant3', 'grant1']);
  await f.restart({generation:2}).balance();
  f.sno = 'other';
  const other = f.restart({student:'other', generation:2});
  await other.balance();
  assert.deepEqual(f.summaries.slice(-2), ['grant4', 'grant5']);
  await other.logout();
  assert.equal(f.saved(), undefined);
  await assert.rejects(other.balance(), /账号已变化/);
});

test('secure storage failure falls back to memory and a pending write cannot undo logout', async () => {
  const f = coldStartFixture();
  f.blocked = true;
  const client = f.restart();
  await client.balance();
  await client.balance();
  assert.equal(f.tickets, 1);
  assert.equal(f.saved(), undefined);
  f.blocked = false;
  let release, started;
  const writing = new Promise(resolve => { started = resolve; });
  f.beforeWrite = () => new Promise(resolve => { release = resolve; started(); });
  const active = f.restart();
  const query = active.balance();
  await writing;
  const logout = active.logout();
  release();
  await Promise.all([logout, assert.rejects(query, /账号已变化/)]);
  assert.equal(f.saved(), undefined);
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

function vpnFixture(requestFirstHop) {
  const deps = {
    ...load('feature/eas/EasSession'), ...load('feature/eas/EasSessionStatus'),
    ...load('feature/eas/webLogin/EasWebLoginConfig'),
    url: { URL: Object.assign(URL, { parseURL: URL.parse }) },
    EasHttpMethod: { GET: 'GET' }, EasApiClient: { requestFirstHop },
    EasWebLoginController: { tryFetchCookie: async target => `scope=${new URL(target).hostname}` },
    parseCookiesHeader: raw => new Map([raw.split('=')]),
    webview: { WebCookieManager: { fetchCookie: async (_, isolated) => isolated ? 'private=yes' : '' } }
  };
  Object.assign(deps, load('feature/eas/webLogin/ShenzhenHttpRenewal', undefined, deps));
  Object.assign(deps, load('feature/portal/CampusCard', undefined, deps));
  Object.assign(deps, load('feature/portal/ShenzhenCardLogin', undefined, deps));
  return deps;
}

test('WebVPN keeps the registered CAS service and routes every portal operation through the gateway', async () => {
  const calls = [];
  const f = vpnFixture(async (target, method, headers) => {
    const u = new URL(target);
    calls.push([u, headers]);
    if (u.origin === f.CARD_VPN_IDS) {
      return {statusCode:302, location:f.CARD_PORTAL + ':443/portal-api/login_cas?ticket=fixture'};
    }
    if (u.pathname.endsWith('login_cas')) {
      return {statusCode:302, location:'/portal/#/home?t=demo%2B1', cookies:'issued=ok; Path=/portal-api/'};
    }
    const data = u.pathname.endsWith('ssologin') ? 'grant' :
      u.pathname.endsWith('getBillSummaryBySno') ? {sno:'student',cardbalance:123} :
      u.pathname.endsWith('getCountYkt') ? {weekAmount:1} : {rows:[],total:0};
    return {statusCode:200, body:JSON.stringify({code:0,data})};
  });
  const gateway = new f.ShenzhenCardWebVPN();
  const client = new f.CampusCardClient(gateway);
  client.bind('student', 1, () => f.silentCardTicket(gateway), async () => true, false);
  assert.equal((await client.balance('student', 1)).amount, '1.23');
  await client.spending();
  await client.historyPage(1, 0, Date.now());
  assert.equal(calls[0][0].searchParams.get('service'), f.CARD_PORTAL + ':443/portal-api/login_cas');
  assert.equal(calls[2][0].searchParams.get('t'), 'demo+1');
  assert.deepEqual(calls.map(([u]) => u.pathname.split('/').pop()),
    ['login', 'login_cas', 'ssologin', 'getBillSummaryBySno', 'getCountYkt', 'getBillDetailList']);
  calls.forEach(([u, h], i) => {
    assert.equal(u.origin, i ? f.CARD_VPN_PORTAL : f.CARD_VPN_IDS);
    assert.equal(h.get('Cookie'), `scope=${u.hostname}` + (i >= 2 ? '; issued=ok' : ''));
    assert.equal(h.get('token'), i >= 3 ? 'grant' : undefined);
    if (i >= 2) assert.equal(h.get('Referer'), f.CARD_VPN_PORTAL + '/portal/');
  });
});

test('WebVPN distinguishes authentication from network failures and stops on unknown redirects', async () => {
  let response, count = 0;
  const f = vpnFixture(async () => { count++; return response; });
  const gateway = new f.ShenzhenCardWebVPN();
  const login = () => f.silentCardTicket(gateway);
  for (response of [
    {statusCode:302,location:'https://trust.hitsz.edu.cn/portal/shortcut.html'},
    {statusCode:302,location:'https://trust.hitsz.edu.cn/controller/v1/public/verify'},
    {statusCode:200,body:'<form action="/authserver/login"><input type="password"></form>'}
  ]) await assert.rejects(login(), {message:f.CARD_VPN_REQUIRED});
  response = {statusCode:0};
  await assert.rejects(login(), {message:f.CARD_VPN_NETWORK_ERROR});
  for (response of [
    {statusCode:403}, {statusCode:503}, {statusCode:200,body:'<p>maintenance</p>'},
    {statusCode:302,location:f.CARD_VPN_PORTAL + '.example.org/portal/?t=test'},
    {statusCode:302,location:'https://ids.hit.edu.cn@other.example/authserver/login'},
    {statusCode:302,location:'http://dxcdp.hitsz.edu.cn/portal-api/login_cas'}
  ]) {
    const before = count;
    assert.equal(await login(), '');
    assert.equal(count, before + 1);
  }
  assert.equal(f.portalCallback(f.CARD_VPN_PORTAL + '/portal/#/?t=ok'), '');
  assert.equal(f.portalCallback(f.CARD_VPN_PORTAL + ':444/portal/#/?t=ok', true), '');
  assert.equal(f.portalCallback(f.CARD_VPN_PORTAL + '/portal/#/?t=ok', true), 'ok');
});

test('switching card routes rechecks identity and private login never reads the regular web store', async () => {
  const requests = [];
  const f = vpnFixture(async (target, method, headers) => {
    const u = new URL(target);
    requests.push([u.origin, headers.get('Cookie'), headers.get('token')]);
    const data = u.pathname.endsWith('ssologin') ? u.origin : {sno:'student', cardbalance:0};
    return {statusCode:200, body:JSON.stringify({code:0, data})};
  });
  for (const mode of ['direct', 'vpn', 'private']) {
    const client = new f.CampusCardClient(mode === 'direct' ? undefined : new f.ShenzhenCardWebVPN(mode === 'private'));
    client.bind('student', 1, async () => 'fixture', async () => true, mode === 'private');
    if (mode === 'private') await client.login('manual');
    await client.balance('student', 1);
  }
  assert.deepEqual(requests, [f.CARD_PORTAL, f.CARD_VPN_PORTAL, f.CARD_VPN_PORTAL].flatMap((origin, i) => {
    const cookie = [undefined, `scope=${new URL(origin).hostname}`, 'private=yes'][i];
    return [[origin, cookie, undefined], [origin, cookie, origin]];
  }));
});

test('returning to a card route rechecks the account without repeating its valid login', async () => {
  const exchanges = [], summaries = [];
  let student = 'student';
  const f = vpnFixture(async (target, method, headers) => {
    const u = new URL(target);
    if (u.pathname.endsWith('ssologin')) {
      exchanges.push(u.origin);
      return {statusCode:200, body:JSON.stringify({code:0, data:u.origin})};
    }
    summaries.push([u.origin, headers.get('token')]);
    return {statusCode:200, body:JSON.stringify({code:0, data:{sno:student, cardbalance:0}})};
  });
  const open = async (vpn, generation = 1, isolated = false) => {
    const client = new f.CampusCardClient(vpn ? new f.ShenzhenCardWebVPN(isolated) : undefined);
    client.bind('student', generation, async () => 'fixture', async () => true, isolated);
    return client.balance('student', generation);
  };
  const direct = f.CARD_PORTAL, vpn = f.CARD_VPN_PORTAL;
  for (const route of [false, true, false, true]) await open(route);
  assert.deepEqual(exchanges, [direct, vpn]);
  assert.deepEqual(summaries, [direct, vpn, direct, vpn].map(origin => [origin, origin]));

  student = 'other';
  await assert.rejects(open(false), /账号不一致/);
  student = 'student';
  await open(true);
  await open(false);
  assert.deepEqual(exchanges, [direct, vpn, direct]);
  await open(true, 2);
  await open(false, 2);
  await open(true, 2, true);
  await open(false, 2);
  await open(true, 2);
  assert.deepEqual(exchanges.slice(3), [vpn, direct, vpn, direct, vpn]);
});

test('card probe only accepts portal content or official redirects without sending login information', async () => {
  let response;
  const calls = [];
  const f = vpnFixture(async (...args) => { calls.push(args); return response; });
  for (response of [
    {statusCode:200,body:'<title>综合信息门户</title>'},
    {statusCode:302,location:'/portal/index.html'},
    {statusCode:302,location:f.CARD_IDS + '/authserver/login?service=card'}
  ]) assert.equal(await f.canReachCardPortal(), true);
  for (response of [
    {statusCode:200,body:'<title>Sign in to Wi-Fi</title>'},
    {statusCode:503,body:'<title>综合信息门户</title>'},
    {statusCode:302,location:'//wifi.example/portal/'},
    {statusCode:302,location:f.CARD_IDS + '.example/authserver/login'},
    {statusCode:302,location:'https://user@ids.hit.edu.cn/authserver/login'},
    {statusCode:302,location:f.CARD_VPN_PORTAL + '/portal/'},
    {statusCode:302,location:'https://['},
    {statusCode:0}
  ]) assert.equal(await f.canReachCardPortal(), false);
  assert.equal(calls.length, 11);
  for (const [target, method, headers, body, timeout] of calls) {
    assert.equal(target, f.CARD_PORTAL + '/portal/');
    assert.equal(method, 'GET');
    assert.deepEqual([...headers], [['Cache-Control','no-cache, no-store']]);
    assert.equal(body, '');
    assert.equal(timeout, 1500);
  }
});

test('a stalled portal probe falls back after 1.5 seconds and ignores a late response', async t => {
  t.mock.timers.enable({apis:['setTimeout']});
  let finish, selected;
  const f = vpnFixture(() => new Promise(resolve => { finish = resolve; }));
  const pending = f.canReachCardPortal().then(value => { selected = value; });
  t.mock.timers.tick(1499);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(selected, undefined);
  t.mock.timers.tick(1);
  await pending;
  finish({statusCode:200,body:'<title>综合信息门户</title>'});
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(selected, false);
});

test('Shenzhen card changes routes with the network, independently of teaching settings', async () => {
  let reachable = false, changed, stops = 0;
  const f = vpnFixture(async () => reachable ? {statusCode:200,body:'<title>综合信息门户</title>'} : {statusCode:0});
  const account = {campus:EasCampus.SHENZHEN, stuId:'student',sessionGeneration:1,
    webBaseUrl:f.EasCampusUrls.SHENZHEN_DIRECT_BASE};
  const page = cardPage({...f,
    watchCardNetwork:cb => { changed = cb; return () => { stops++; }; },
    EasWebLoginController:{configureWebCookies() {}},
    EasSessionStore:{getInstance:() => ({loadPreferred:async () => account})},
    CampusPortal:{canUseCampusCard:() => true}, ShenzhenLedger:class {},
    ShenzhenLedgerStore:class { async open() {} }
  });
  page.getUIContext = () => ({getHostContext:() => ({})});
  const routes = [];
  page.refresh = async () => { routes.push(page.cardWebVPN); page.phase = 'ready'; };
  await page.reset();
  assert.equal(page.switchCardRoute, undefined);
  assert.deepEqual(routes, [true]);
  assert.equal(account.webBaseUrl, f.EasCampusUrls.SHENZHEN_DIRECT_BASE);
  reachable = true;
  account.webBaseUrl = f.EasCampusUrls.SHENZHEN_PROXY_BASE;
  changed();
  await new Promise(resolve => setImmediate(resolve));
  await page.recheckCardRoute();
  assert.deepEqual(routes, [true, false]);
  page.onPageHide();
  assert.equal(stops, 1);
  reachable = false;
  changed();
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(routes, [true, false]);
  page.onPageShow();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(account.webBaseUrl, f.EasCampusUrls.SHENZHEN_PROXY_BASE);
  assert.deepEqual(routes, [true, false, true]);
  assert.equal(page.offerPortalLogin(f.CARD_VPN_REQUIRED), true);
  assert.equal(page.portalAction, '登录 WebVPN');
  assert.equal(page.phase, 'ready');
});

test('a pending route probe does not block the local ledger or restart a dismissed page', async () => {
  let finish, queries = 0;
  const page = cardPage({
    canReachCardPortal:() => new Promise(resolve => { finish = resolve; }),
    EasWebLoginController:{configureWebCookies() {}},
    EasSessionStore:{getInstance:() => ({loadPreferred:async () =>
      ({campus:EasCampus.SHENZHEN,stuId:'student',sessionGeneration:1})})},
    CampusPortal:{canUseCampusCard:() => true}, ShenzhenLedger:class {},
    ShenzhenLedgerStore:class { async open(_, ledger) {
      ledger.state = {card:{amount:'1.00'},balanceAt:Date.now()};
    } }
  });
  page.getUIContext = () => ({getHostContext:() => ({})});
  page.showLedger = () => {};
  page.refresh = async () => { queries++; };
  const pending = page.reset();
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(page.phase, 'ready');
  assert.equal(page.card.amount, '1.00');
  assert.equal(page.balanceBusy, true);
  page.aboutToDisappear();
  finish(true);
  await pending;
  assert.equal(queries, 0);
  assert.equal(page.card, undefined);
});

function routeFixture(vpn, errors, probe = async () => !vpn) {
  const page = Object.assign(cardPage({canReachCardPortal:probe}), {campus:EasCampus.SHENZHEN, phase:'ready', cardWebVPN:vpn,
    studentId:'student', sessionGeneration:1, card:{amount:'1.00'}});
  const routes = [];
  page.bindShenzhenCard = () => {
    const route = page.cardWebVPN;
    page.client = {
      login:async () => {},
      balance:async () => {
        routes.push(route);
        const error = errors.shift();
        if (error) throw Error(error);
        return {amount:'2.00'};
      }
    };
  };
  page.bindShenzhenCard();
  page.loadSpending = () => {};
  return {page, routes};
}

test('either route can fail over once, without stale sign-in prompts or retry loops', async () => {
  const { CARD_NETWORK_ERROR, CARD_VPN_NETWORK_ERROR } = load('feature/portal/CampusCard');
  for (const vpn of [true, false]) {
    const {page, routes} = routeFixture(vpn, [vpn ? CARD_VPN_NETWORK_ERROR : CARD_NETWORK_ERROR]);
    await page.refresh();
    assert.deepEqual(routes, [vpn, !vpn]);
    assert.equal(page.card.amount, '2.00');
    assert.equal(page.balanceBusy, false);
    assert.equal(page.errorText, '');
  }
  const {page, routes} = routeFixture(false, [CARD_NETWORK_ERROR, CARD_VPN_NETWORK_ERROR]);
  page.portalAction = '重新登录';
  await page.refresh();
  assert.deepEqual(routes, [false, true]);
  assert.equal(page.phase, 'ready');
  assert.equal(page.portalAction, '');
  assert.equal(page.card.amount, '1.00');
  assert.equal(page.errorText, CARD_VPN_NETWORK_ERROR);
  assert.equal(page.balanceBusy, false);
});

test('authentication, private sessions and login callbacks never trigger automatic switching', async () => {
  const f = load('feature/portal/CampusCard');
  for (const error of [f.CARD_LOGIN_REQUIRED, f.CARD_VPN_REQUIRED, f.CARD_ACCOUNT_MISMATCH, f.CARD_REFRESH_FAILED]) {
    const {page, routes} = routeFixture(true, [error]);
    await page.refresh();
    assert.deepEqual(routes, [true]);
    assert.equal(page.loginPending, false);
  }
  const {page, routes} = routeFixture(false, [f.CARD_NETWORK_ERROR, f.CARD_NETWORK_ERROR], async () => false);
  await page.refresh('manual-ticket');
  page.privateLogin = true;
  await page.refresh();
  await page.recheckCardRoute();
  assert.deepEqual(routes, [false, false]);
  assert.equal(page.cardWebVPN, false);
  assert.equal(page.balanceBusy, false);
});

test('refresh rechecks the portal and only the latest visible network probe can change routes', async () => {
  const probes = [];
  const {page, routes} = routeFixture(false, [], () => new Promise(resolve => probes.push(resolve)));
  const refresh = page.refresh();
  probes.shift()(false);
  await refresh;
  const stale = page.recheckCardRoute(), latest = page.recheckCardRoute();
  probes.pop()(false);
  await latest;
  probes.shift()(true);
  await stale;
  const hidden = page.recheckCardRoute();
  page.onPageHide();
  probes.shift()(true);
  await hidden;
  assert.deepEqual(routes, [true]);
  assert.equal(page.cardWebVPN, true);
});

test('network notifications coalesce, recheck validation and stop when the page is hidden', t => {
  t.mock.timers.enable({apis:['setTimeout']});
  const events = {};
  let changes = 0, stops = 0;
  const connection = {
    getDefaultNetSync:() => ({netId:1}), NetCap:{NET_CAPABILITY_VALIDATED:16},
    createNetConnection:() => ({
      on:(name, fn) => { events[name] = fn; }, register:cb => cb(),
      unregister:cb => { stops++; cb(); }
    })
  };
  const {watchCardNetwork} = load('feature/portal/ShenzhenCardLogin', undefined, {connection});
  const stop = watchCardNetwork(() => changes++);
  events.netAvailable({netId:1});
  t.mock.timers.tick(500);
  assert.equal(changes, 0);
  events.netLost({netId:1});
  t.mock.timers.tick(300);
  events.netAvailable({netId:2});
  events.netLost({netId:1});
  t.mock.timers.tick(499);
  assert.equal(changes, 0);
  t.mock.timers.tick(1);
  assert.equal(changes, 1);
  for (const networkCap of [[], [16], [16]]) {
    events.netCapabilitiesChange({netHandle:{netId:2}, netCap:{networkCap}});
    t.mock.timers.tick(500);
  }
  assert.equal(changes, 2);
  events.netLost({netId:2});
  stop();
  events.netAvailable({netId:3});
  t.mock.timers.tick(500);
  assert.equal(changes, 2);
  assert.equal(stops, 1);
});

test('a failed bill sync revalidates the new route and shares the balance retry limit', async () => {
  const { CARD_NETWORK_ERROR, CARD_VPN_NETWORK_ERROR } = load('feature/portal/CampusCard');
  const {page, routes} = routeFixture(false, []);
  const ledger = page.ledger = {sync:async () => { throw Error(page.cardWebVPN ? CARD_VPN_NETWORK_ERROR : CARD_NETWORK_ERROR); }};
  await page.refresh();
  page.spendingBusy = true;
  await page.syncLedger(ledger, page.spendingRevision);
  assert.deepEqual(routes, [false, true]);
  assert.equal(page.ledger, ledger);
  assert.equal(page.spendingBusy, false);
  await page.syncLedger(ledger, page.spendingRevision);
  assert.equal(page.historyError, CARD_VPN_NETWORK_ERROR);
  assert.deepEqual(routes, [false, true]);
});

test('Weihai only reads the signed-in card, once per refresh, including zero yuan', async () => {
  const { weihaiBalanceScript, weihaiBalanceResult, isWeihaiCardPage } = load('feature/portal/WeihaiCard');
  const origin = 'https://hebgydxwh.mp.sinojy.cn';
  assert.equal(isWeihaiCardPage(origin+'/home'), true);
  assert.equal(isWeihaiCardPage(origin+'.example.org'), false);
  const calls = [];
  let amount = 0;
  const loader = () => ({b:async (url, params) => {
    calls.push([url,params]);
    return {data:{code:'30300000',datajson:{deviceInfo:[{infos:[
      {key:'nMoney',keyValue:'999'}, {key:'money',keyValue:amount}
    ]}]}}};
  }});
  loader.m = {client:() => 'requestSiteDomain'};
  const window = {
    sessionStorage:{getItem:() => JSON.stringify({userInfoId:7,payUserNO:'A'})},
    'webpackJsonpnew-react':{push:chunk => Object.values(chunk[1])[0]({}, {}, loader)}
  };
  const ctx = vm.createContext({window,location:{origin},document:{querySelectorAll:() => []}});
  const poll = (rev, user='A') => weihaiBalanceResult(vm.runInContext(weihaiBalanceScript(rev,user),ctx));
  assert.equal(poll(1,'B'),'mismatch');
  assert.equal(calls.length,0);
  assert.equal(poll(1),'pending');
  assert.equal(poll(1),'pending');
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(poll(1),'0.00');
  assert.equal(calls.length,1);
  assert.equal(calls[0][1].custRechNo,'A');
  assert.equal(calls[0][1].rechMerMapId,184);
  amount=' 52.6 元';
  assert.equal(poll(2,''),'pending');
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(poll(2,''),'52.60');
  assert.equal(calls.length,2);
  for (const bad of ['money:', 'money:NaN', 'money:1.234', 'money:12abc']) {
    assert.equal(weihaiBalanceResult(bad),'failed');
  }
  assert.equal(weihaiBalanceResult('"auth"'),'auth');
});

test('Weihai ignores stale replies and keeps the previous balance on expired login', async () => {
  let resolve;
  const page = Object.assign(cardPage({shanghaiTime:()=>'2026-01-01 12:34'}), {
    campus:EasCampus.WEIHAI, studentId:'A', controller:{runJavaScript:()=>new Promise(r => {resolve=r})}
  });
  const old = page.readWeihaiCard(page.pageRevision);
  page.stopCardRead();
  resolve('money:42');
  await old;
  assert.equal(page.card,undefined);
  page.controller.runJavaScript = async () => '"money:13"';
  await page.readWeihaiCard(page.pageRevision);
  assert.equal(page.card.amount,'13.00');
  page.phase='login';
  page.controller.runJavaScript = async () => 'auth';
  await page.readWeihaiCard(page.pageRevision);
  assert.equal(page.phase,'ready');
  assert.match(page.errorText,/重新登录/);
  assert.equal(page.card.amount,'13.00');
});

test('Weihai isolates unidentified sessions and restores verified balances without starting ledger sync', async () => {
  let id = '';
  let opened = 0;
  const cached = {amount:'15.40',status:'威海校区',processedAt:''};
  const page = cardPage({
    EasSessionStore:{getInstance:()=>({loadPreferred:async()=>({
      campus:EasCampus.WEIHAI,stuId:id,sessionGeneration:8
    })})},
    CampusPortal:{canUseCampusCard:()=>true}, EasWebLoginController:{configureWebCookies(){}},
    ShenzhenLedger:class {}, shanghaiTime:()=> '2026-01-01 12:34',
    ShenzhenLedgerStore:class {
      constructor(student, rev, campus) {
        assert.deepEqual([student,rev,campus],['A',8,EasCampus.WEIHAI]);
      }
      async open(ctx,ledger) { opened++; ledger.state={card:cached,balanceAt:1}; }
    }
  });
  page.getUIContext=()=>({getHostContext:()=>({})});
  try {
    await page.reset();
    assert.equal(page.privateLogin,true);
    assert.equal(opened,0);
    id='A';
    await page.reset();
    assert.equal(page.privateLogin,false);
    assert.equal(page.card,cached);
    assert.equal(page.loginPending,true);
    assert.equal(opened,1);
    assert.equal(page.history,undefined);
  } finally {page.stopCardRead();}
});

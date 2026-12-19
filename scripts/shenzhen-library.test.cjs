const test = require('node:test');
const assert = require('node:assert/strict');
const ts = require('typescript');
const crypto = require('node:crypto');
const fs = require('node:fs');
const path = require('node:path');
const src = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/portal/ShenzhenLibrary.ets'), 'utf8');
const code = ts.transpileModule(src, {compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText;
const md5 = text => crypto.createHash('md5').update(text).digest('hex');
function library(reply, cookie = 'session=example') {
  const calls = [];
  const modules = {
    '@kit.ArkTS': {buffer: Buffer, util: { generateRandomUUID: crypto.randomUUID,
      TextEncoder: class { encodeInto(value) { return Buffer.from(value); } } }},
    '@kit.CryptoArchitectureKit': { cryptoFramework: {createMd() {
      const hash = crypto.createHash('md5');
      return { update({data}) {hash.update(data);}, digest(){return {data:hash.digest()};} };
    }}},
    '@kit.ArkWeb': {webview:{WebCookieManager:{fetchCookie: async () => cookie}}},
    '@kit.NetworkKit': {http:{RequestMethod:{GET:'GET',POST:'POST'},HttpDataType:{STRING:'STRING'},
      createHttp: () => ({destroy(){}, async request(url, options){
        calls.push({url:new URL(url),options});
        return {responseCode:200,result:JSON.stringify(reply(url))};
      }})}}
  };
  const mod = {exports:{}};
  new Function('require','exports','module',code)(name=>modules[name],mod.exports,mod);
  return {...mod.exports,calls};
}

test('public statistics handle numeric strings, zero and malformed results without sending cookies',async()=>{
  const lib=library(url=>({success:true,model:url.includes('peoples')?
    {curInNum:'35',todayInNum:95}:{haveUse:31,useAble:0}}));
  const stats=await lib.ShenzhenLibrary.stats();
  assert.deepEqual([stats.current,stats.visitors,stats.free,stats.occupied],[35,95,0,31]);
  for(const {url,options} of lib.calls){
    assert.equal(options.header.Cookie,undefined);
    assert.equal(url.searchParams.get('signature'),md5('lang=zh_CNnonce='+url.searchParams.get('nonce')+'wm-receive-confirm'));
  }
  await assert.rejects(library(()=>({success:true,model:{}})).ShenzhenLibrary.stats());
});

const pod={id:3,spaceTypeId:41,allowUseDurationList:['08:00-10:00','10:30-11:30']};
test('booking checks local date, duration, gaps, previous times and disabled pods',()=>{
  const {libraryDate,canReserve}=library(()=>({}));
  const now=Date.parse('2026-12-16T23:00:00Z');
  assert.equal(libraryDate(0,now),'2026-12-17');
  const check=(a,b,item=pod)=>canReserve(item,'2026-12-17',a,b,now);
  assert.ok(check('09:00','10:00'));
  assert.ok(!check('09:50','10:40'));
  assert.ok(!check('09:50','10:00'));
  assert.ok(!check('08:00','10:00'));
  assert.ok(!check('09:00','10:00',{...pod,isDisableSelect:true}));
  assert.ok(!canReserve(pod,'2026-12-16','09:00','10:00',now));
});

test('no reservation calls without a library session and no success for expired login',async()=>{
  const lib=library(()=>({}),'');
  await assert.rejects(lib.ShenzhenLibrary.history());
  assert.equal(lib.calls.length,0);
  await assert.rejects(library(()=>({success:false})).ShenzhenLibrary.pods('2026-12-17'));
});

test('single pod, history and mutations use scoped requests and never retry automatically',async()=>{
  const lib=library(()=>({success:true,data:[pod]}));
  const client=lib.ShenzhenLibrary;
  assert.deepEqual(await client.pods('2099-12-17'),[pod]);
  await client.history();
  await client.reserve(pod,'2099-12-17','09:00','10:00','13000000000');
  await assert.rejects(client.finish({id:2},false));
  await client.finish({id:2,isAllowCancel:true},false);
  await client.finish({id:3,isAllowEarlyEnd:true},true);
  assert.equal(lib.calls.length,5);
  for(const {url,options} of lib.calls){
    assert.equal(url.origin,'https://www.utszlib.edu.cn');
    assert.equal(options.maxRedirects,0);
    assert.equal(options.header.Cookie,'session=example');
    assert.ok(!url.href.includes('13000000000'));
    const pairs=Object.fromEntries(url.searchParams);
    const signature=pairs.signature;
    delete pairs.signature;
    Object.assign(pairs,JSON.parse(options.extraData||'{}'));
    assert.equal(signature,md5(Object.keys(pairs).sort().map(k=>k+'='+(Array.isArray(pairs[k])?JSON.stringify(pairs[k]):pairs[k])).join('')+'pima_space_reservation_fg'));
  }
  assert.match(lib.calls[3].url.pathname,/2\/cancel$/);
  assert.match(lib.calls[4].url.pathname,/3\/early-terminate$/);
});

test('team reservations require distinct saved contacts within the reported capacity',async()=>{
  const team={...pod,spaceTypeId:40,teamCapacity:3,capacity:4};
  const lib=library(()=>({success:true,data:[{id:5,contactUserName:'同行人',contactUserNo:'unused'}]}));
  assert.deepEqual(await lib.ShenzhenLibrary.companions(),[{id:5,contactUserName:'同行人'}]);
  for(const ids of [[],[1],[1,1],[1,2,3,4]]) assert.ok(!lib.validGroup(team,ids));
  assert.ok(lib.validGroup(team,[1,2]));
  await lib.ShenzhenLibrary.reserve(team,'2099-12-17','09:00','10:00','13000000000',[1,2]);
  assert.deepEqual(JSON.parse(lib.calls[1].options.extraData).subUserContactsIds,[1,2]);
});

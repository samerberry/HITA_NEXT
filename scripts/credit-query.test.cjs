const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
global.$r = name => name;
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file).exports;
  let source = fs.readFileSync(file, 'utf8');
  if (file.endsWith('CreditPage.ets')) {
    source = source.slice(0, source.indexOf('\n  @Builder')) + '\n}';
    source = source.replace(/^@(Entry|Component)\r?\n/gm, '')
      .replace(/@(State|Prop|StorageProp)(\([^)]*\))?\s+/g, '')
      .replace(/(?:export\s+)?struct CreditPage/, 'export class CreditPage');
  }
  if (file.endsWith('CreditClaimDialog.ets')) {
    source = source.slice(0, source.indexOf('\n  build()')) + '\n}';
    source = source.replace(/@CustomDialog\s+export struct/, 'export class').replace(/@State\s+/g, '');
  }
  const mod = { exports: {} }; cache.set(file, mod);
  const req = name => {
    if (name.startsWith('@kit.') || name.includes('/common/components/') || name.includes('/common/theme/') ||
      name.endsWith('/CreditGoalDialog') || name.endsWith('/CreditClaimDialog')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(file), name + '.ets'));
  };
  const output = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', 'Scroller', output)(req, mod, mod.exports,
    class { scrollTo() {} currentOffset() { return { yOffset: 0 }; } });
  return mod.exports;
}
const { ShenzhenCreditParser: P } = load('feature/credit/ShenzhenCreditParser.ets');
const { CreditService, creditErrorMessage } = load('feature/credit/CreditService.ets');
const { CreditGoalStore } = load('feature/credit/CreditGoalStore.ets');
const { aggregateLocalCredits, creditPercent, creditNumber } = load('feature/credit/LocalCreditData.ets');
const { EasTermSubject, EasSubjectType: T } = load('common/model/timetable/TimetableModels.ets');
const { OfficialCreditProgress } = load('feature/credit/CreditModels.ets');
const { EasSession, EasCampus: C } = load('feature/eas/EasSession.ets');
const { EasTermItem } = load('feature/eas/model/EasModels.ets');
const json = JSON.stringify;
const response = (body, statusCode = 200) => ({ statusCode, body: typeof body === 'string' ? body : json(body) });
const session = () => Object.assign(new EasSession(), { campus: C.SHENZHEN,
  webBaseUrl: 'https://jw.hitsz.edu.cn', webCookies: new Map([['SESSION', 'fixture-only']]) });
const term = code => Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: code });
const summary = { code: 200, content: { ywcxf: '89.5', wwcxf: '73', ywcms: '40', wwcms: '27',
  yqmsxf: { YQXF: '162.5', YQMS: '67', XFJ: '90.367', PM: '56', ZYRS: '609' } } };
const requirements = [
  { kclbdm: '29', kclbmc: '跨专业发展课程', yqwcxf: '10', ywcxf: '4', wwcxf: '6', ywcxs: '64' },
  { kcxzdm: '03', kclbdm: '04', kcxzmc: '任选', kclbmc: '文理通识', skyymc: '英文',
    yqwcxf: '8', ywcxf: '9', wwcxf: '0', moochdxf: '1', moocsjhdxf: '3' }
];
const groups = [{ kzid: 'ROOT', fkzid: '-1', title: '无', children: [
  { kzid: 'TRACK', fkzid: 'ROOT', title: '计算机轨道', yqxdms: 1, wc_ms: 2, wc_xf: 6.5, sftg: true }
] }];

test('demo credit queries use local subjects and never request an official term or progress', async t => {
  const { DemoAccount } = load('feature/eas/demo/DemoAccount.ets');
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { RdbHelper } = load('common/db/RdbHelper.ets');
  const { CreditPage } = load('pages/CreditPage.ets');
  const store = EasSessionStore.getInstance();
  const db = RdbHelper.getInstance();
  const originalStore = { init: store.init, loadPreferred: store.loadPreferred };
  const originalDb = { init: db.init, getAllSubjects: db.getAllSubjects };
  t.after(() => { Object.assign(store, originalStore); Object.assign(db, originalDb); });
  store.init = async () => {};
  store.loadPreferred = async () => DemoAccount.createSession();
  db.init = async () => {};
  db.getAllSubjects = async () => [Object.assign(new EasTermSubject(), { name: '本地课程', credit: 3 })];
  const page = new CreditPage();
  page.getUIContext = () => ({ getHostContext: () => ({}) });
  page.goalStore = { init: async () => {}, load: async () => new Map() };
  page.service = { query: async () => assert.fail('demo credit page must use local aggregation') };
  page.official = true;
  page.terms = [term('1')];
  page.progress.completed = 90;
  await page.load();
  assert.equal(page.official, false);
  assert.equal(page.ready, true);
  assert.equal(page.local.credits, 3);
  assert.deepEqual(page.terms, []);
  assert.equal(page.progress.completed, undefined);
  assert.equal(page.errorText, '');
});

test('accidental official credit calls for a demo session cannot send a request', async () => {
  const { DemoAccount } = load('feature/eas/demo/DemoAccount.ets');
  const service = new CreditService({ request: async () => assert.fail('must not contact school') });
  await assert.rejects(service.query(DemoAccount.createSession(), term('1')), /仅支持本地学分/);
  await assert.rejects(service.groupCourses(DemoAccount.createSession(), {}, { id: 'old-group' }), /仅支持本地学分/);
});

test('Android identity, record lookup, plan and current-term payloads retain aliases and decimals', () => {
  const identity = P.identity(json({ content: { XH: 'fixture-student', ID: 'fixture-record', PYLX: '本科', NJMC: '2024级' } }));
  assert.equal(identity.studentNumber, 'fixture-student');
  assert.equal(identity.recordId, 'fixture-record');
  assert.equal(identity.studentType, '1'); assert.equal(identity.grade, '2024');
  assert.equal(P.recordId(json({ content: [{ XJID: 'record-2' }] })), 'record-2');
  assert.equal(P.currentTerm(json({ XN: '2025-2026', XQ: '2' })), '2025-20262');
  assert.equal(P.recordTotal(json({ R: 56 })), 56);
  for (const value of ['plain-plan-demo', '"quoted-plan-demo"', '{"FAH":"plan-demo"}', '{"content":[{"PYFADM":"plan-demo"}]}']) {
    assert.match(P.planId(value), /plan-demo/);
  }
  for (const value of ['<html>login</html>', '{}', '{"code":500}', 'null', 'NaN']) assert.equal(P.planId(value), '');
  const parsed = P.summary(json(summary));
  assert.equal(parsed.required, 162.5); assert.equal(parsed.completed, 89.5); assert.equal(parsed.remaining, 73);
  assert.equal(parsed.requiredCourses, 67); assert.equal(parsed.average, 90.367); assert.equal(parsed.rank, 56);
});

test('categories retain direction, MOOC accounting and distinct unnamed-code categories', () => {
  for (const payload of [{ content: { xflbyq: requirements } }, { content: { xflbyq: { list: requirements } } }]) {
    const rows = P.categories(json(payload));
    assert.equal(rows.length, 2); assert.equal(rows[0].hours, 64); assert.equal(rows[0].passed, false);
    assert.equal(rows[1].creditedMooc, 1); assert.equal(rows[1].earnedMooc, 3); assert.equal(rows[1].language, '英文');
    assert.equal(rows[1].passed, true);
  }
  const sameCodes = [requirements[0], { ...requirements[0], zyfxmc: '另一个方向' }, requirements[0]];
  assert.equal(P.categories(json({ content: { xflbyq: sameCodes } })).length, 2);
  assert.equal(P.summary(json({ content: { xflbyq: requirements } })).categories.length, 2);
});

test('nested groups, explicit failure, course records and missing summary are not fabricated as success', () => {
  const values = P.groups(json({ content: { mkyq: groups } }));
  assert.equal(values[0].hasChildren, true);
  assert.equal(values[1].depth, 1); assert.equal(values[1].passed, true); assert.equal(values[1].hasChildren, false);
  const notPassed = P.groups(json({ content: [{ kzid: 'g', title: 'g', yqxdxf: 2, wc_xf: 3, sftg: false }] }));
  assert.equal(notPassed[0].passed, false);
  assert.equal(P.groups(json({ content: [{ kzid: 'g', title: 'g' }] }))[0].passed, false);
  const course = P.groupCourses(json({ content: { list: [{ kcdm: 'COMP', kcmc: '实践', xf: '3.5', sfyxkc: '0', tjkkxnxq: '第二学年夏季' }] } }))[0];
  assert.equal(course.completed, false); assert.equal(course.credits, 3.5);
  const record = P.records(json({ content: { list: [{ rwh: 'task', xnxq: '2026春季', kcdm: 'COMP',
    kcmc: '实践', xf: '3.5', xscj: '优秀', jsxm: '测试教师' }] } }))[0];
  assert.equal(record.id, 'task'); assert.equal(record.score, '优秀'); assert.equal(record.teacher, '测试教师');
  for (const raw of ['{}', '{"code":500}', '{"content":{}}', '<html>error</html>']) {
    assert.equal(P.summary(raw), undefined); assert.equal(P.records(raw), undefined);
  }
  assert.deepEqual(P.records('{"content":{"list":[]}}'), []);
  assert.equal(P.summary('{"content":{"ywcxf":0}}').completed, 0);
  assert.equal(P.summary('{"content":{"ywcxf":0}}').required, undefined);
  assert.equal(P.summary('{"content":{"ywcxf":"NaN"}}'), undefined);
  assert.equal(creditPercent(200, 100), 100); assert.equal(creditPercent(0, 0), 0); assert.equal(creditNumber(undefined), '—');
});

test('local credits deduplicate all timetables, omit tags, preserve zero and support every Android category', () => {
  const subject = fields => Object.assign(new EasTermSubject(), fields);
  const stats = aggregateLocalCredits([
    subject({ name: 'A', code: 'A1', credit: 3.5, countInSPA: true, field: '数学' }),
    subject({ name: 'A renamed', code: 'A1', credit: 3.5, timetableId: 'other' }),
    subject({ name: 'B', credit: 2, type: T.COM_B }),
    subject({ name: 'B', credit: 2, type: T.COM_B }),
    subject({ name: 'C', credit: 1, type: T.OPT_A }),
    subject({ name: 'D', credit: 0, type: T.OPT_B }),
    subject({ name: 'E', credit: 1.5, type: T.MOOC }),
    subject({ name: 'event', credit: 999, type: T.TAG }),
    subject({ name: 'invalid', credit: NaN }), subject({ name: 'negative', credit: -1 })
  ], new Map([[T.COM_A, 10]]));
  assert.equal(stats.credits, 8); assert.equal(stats.count, 7); assert.equal(stats.spaCredits, 3.5);
  assert.equal(stats.nonSpaCredits, 4.5); assert.equal(stats.categories.length, 5);
  assert.equal(stats.categories[0].goal, 10); assert.equal(stats.categories[0].fields[0].name, '数学');
  assert.equal(aggregateLocalCredits([], new Map()).count, 0);
});

test('credit goals persist, clear on zero, and reject invalid values without a false save', async () => {
  const map = new Map(); let flushes = 0;
  const store = new CreditGoalStore();
  store.store = { get: async (key, fallback) => map.get(key) ?? fallback,
    put: async (key, value) => map.set(key, value), delete: async key => map.delete(key), flush: async () => { flushes++; } };
  await store.save(T.COM_A, 12.5); assert.equal((await store.load()).get(T.COM_A), 12.5);
  await store.save(T.COM_A, 0); assert.equal((await store.load()).has(T.COM_A), false);
  for (const value of [-1, NaN, Infinity, 1001]) await assert.rejects(store.save(T.COM_A, value));
  await assert.rejects(store.save(T.TAG, 1)); assert.equal(flushes, 2);
  store.store.flush = async () => { throw Error('disk'); };
  await assert.rejects(store.save(T.COM_B, 2), /disk/);
});

function fixtureService(overrides = () => undefined) {
  const calls = [];
  const service = new CreditService({ request: async (s, cfg, endpoint, options) => {
    calls.push({ endpoint, options });
    assert.equal(s.campus, C.SHENZHEN); assert.equal(cfg.campus, C.SHENZHEN);
    assert.equal(options.method, 'POST'); assert.equal(options.useCache, false);
    assert.equal(options.extraHeaders.get('RoleCode'), '01');
    assert.equal(options.extraHeaders.get('Origin'), 'https://jw.hitsz.edu.cn');
    const override = overrides(endpoint, options, calls.length);
    if (override !== undefined) return await override;
    if (endpoint.includes('queryxsxx')) return response({ XH: 'fixture-student', ID: 'fixture-record', PYLX: '本科', NJ: '2024' });
    if (endpoint.endsWith('getXs')) return response({ content: [{ xjid: 'looked-up' }] });
    if (endpoint.includes('queryqxnxq')) return response({ XN: '2026-2027', XQ: '1', R: 3 });
    if (endpoint.includes('queryfahHljdx')) return response({ FAH: 'fixture-plan' });
    if (endpoint.includes('queryfah?')) return response('"fallback-plan"');
    if (endpoint.includes('queryBxkqk')) return response(summary);
    if (endpoint.includes('queryXflbyq1')) return response({ content: { xflbyq: requirements } });
    if (endpoint.includes('queryMkyq')) return response({ content: groups });
    if (endpoint.includes('queryFaKzkc')) return response({ content: { pages: 2, list: [
      { kcdm: 'COMP' + JSON.parse(options.body).current, kcmc: '实践', xf: 3, sfyxkc: '1' }
    ] } });
    if (endpoint.includes('dyxwList')) {
      const page = new URLSearchParams(options.body).get('pageNum');
      return response({ content: { pages: 2, list: [{ rwh: 'same', kcmc: '共同课程', xf: 2 },
        { rwh: 'task-' + page, kcmc: '课程' + page, xf: '3.5' }] } });
    }
    assert.fail(endpoint);
  } });
  return { service, calls };
}

test('Shenzhen query ports Android forms, selected-term summary, pagination and lazy group details', async () => {
  const { service, calls } = fixtureService();
  const stages = [];
  const progress = await service.query(session(), term('2'), value => stages.push(value.snapshot()));
  assert.equal(stages[0].completed, 89.5); assert.equal(stages[0].records.length, 0);
  assert.equal(progress.term, '2026-20272'); assert.equal(progress.categories.length, 2);
  assert.equal(progress.records.length, 3, 'duplicate records across pages count once');
  assert.equal(progress.notices.length, 0);
  const summaryCall = calls.find(call => call.endpoint.includes('queryBxkqk'));
  assert.equal(JSON.parse(summaryCall.options.body).jzxnxq, '2026-20272');
  assert.equal(JSON.parse(summaryCall.options.body).zyfxdm, null);
  assert.match(summaryCall.options.extraHeaders.get('Content-Type'), /application\/json/);
  const recordsCall = calls.find(call => call.endpoint.includes('dyxwList'));
  assert.match(recordsCall.options.extraHeaders.get('Content-Type'), /form-urlencoded/);
  assert.equal(new URLSearchParams(recordsCall.options.body).get('sfcxfxcj'), '0');
  assert.equal(calls.some(call => call.endpoint.includes('queryFaKzkc')), false);
  const courses = await service.groupCourses(session(), progress.context, progress.groups[1]);
  assert.equal(courses.length, 2);
  assert.equal(courses[1].code, 'COMP2');
});

test('identity/plan fallbacks and missing optional summary retain categories without zero totals', async () => {
  const { service, calls } = fixtureService(endpoint => {
    if (endpoint.includes('queryxsxx')) return response({ XH: 'fixture-student', PYLX: '1', NJ: '2024' });
    if (endpoint.includes('queryfahHljdx')) return response('', 404);
    if (endpoint.includes('queryBxkqk')) return response('', 404);
  });
  const progress = await service.query(session(), undefined);
  assert.equal(progress.context.recordId, 'looked-up'); assert.equal(progress.context.planId, 'fallback-plan');
  assert.equal(progress.required, undefined); assert.equal(progress.completed, undefined);
  assert.equal(progress.categories.length, 2); assert.equal(progress.groups.length, 2);
  assert.ok(progress.notices.includes('教务暂未提供汇总学分'));
  assert.equal(calls.filter(call => call.endpoint.includes('queryfah')).length, 2);
});

test('ordinary optional failures retain summary and mark incomplete records rather than claim no data', async () => {
  const { service } = fixtureService((endpoint, options) => {
    if (endpoint.includes('queryXflbyq1')) return response('Forbidden', 403);
    if (endpoint.includes('queryMkyq')) return response('maintenance', 503);
    if (endpoint.includes('dyxwList') && new URLSearchParams(options.body).get('pageNum') === '2') return response('', 0);
  });
  const progress = await service.query(session(), term('1'));
  assert.equal(progress.completed, 89.5); assert.equal(progress.notices.length, 3);
  assert.equal(progress.records.length, 2); assert.match(progress.notices.join(''), /部分课程/);
});

test('expiry from optional endpoints propagates and stops requests; cached expiry delegates recovery to the client', async () => {
  for (const failed of ['queryxsxx', 'queryXflbyq1', 'queryMkyq', 'dyxwList']) {
    const { service, calls } = fixtureService(endpoint => endpoint.includes(failed) ? response('{"code":401}') : undefined);
    await assert.rejects(service.query(session(), term('1')), /会话已失效/);
    assert.ok(calls.at(-1).endpoint.includes(failed));
  }
  const { service, calls } = fixtureService(() => response('{"code":401}'));
  const expired = session(); expired.loginExpired = true;
  await assert.rejects(service.query(expired, term('1')), /会话已失效/);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].options.shenzhenReadOnly, true);
  assert.match(creditErrorMessage('教务会话已失效，请重新登录'), /登录已过期/);
  assert.doesNotMatch(creditErrorMessage('private-cookie server stack'), /private|cookie|stack/);
});

test('leaving during a query stops subsequent requests and prevents late progress', async () => {
  let active = true;
  const { service, calls } = fixtureService(endpoint => {
    if (endpoint.includes('queryBxkqk')) { active = false; return response(summary); }
  });
  await assert.rejects(service.query(session(), term('1'), () => assert.fail('stale progress'), () => active), /已取消/);
  assert.ok(calls.at(-1).endpoint.includes('queryBxkqk'));
});

test('malformed summaries and absent identity never become a successful zero-credit report', async () => {
  for (const body of [{}, { code: 500 }, { content: {} }]) {
    const { service } = fixtureService(endpoint => endpoint.includes('queryBxkqk') ? response(body) : undefined);
    await assert.rejects(service.query(session(), term('1')), /解析失败/);
  }
  const { service, calls } = fixtureService(() => response({}));
  await assert.rejects(service.query(session(), term('1')), /学号或入学年级/);
  assert.equal(calls.length, 1);
});

function deferred() { let resolve, reject; const promise = new Promise((r, j) => { resolve = r; reject = j; }); return { promise, resolve, reject }; }
test('changing the selected term and leaving the page ignore old summary, errors and loading state', async () => {
  const { CreditPage } = load('pages/CreditPage.ets');
  const page = new CreditPage(); page.session = session(); page.terms = [term('1'), term('2')];
  const old = deferred(), fresh = deferred(); const callbacks = [];
  page.service = { query: (_session, _term, onProgress) => { callbacks.push(onProgress); return callbacks.length === 1 ? old.promise : fresh.promise; } };
  const first = page.selectTerm(0); const second = page.selectTerm(1);
  const latest = new OfficialCreditProgress(); latest.term = '2026-20272'; latest.completed = 90;
  fresh.resolve(latest); await second;
  callbacks[0](new OfficialCreditProgress()); old.reject(new Error('obsolete')); await first;
  assert.equal(page.progress.term, latest.term); assert.equal(page.errorText, ''); assert.equal(page.loading, false);
  const pending = deferred(); page.service = { query: () => pending.promise };
  const last = page.selectTerm(0); page.onPageHide(); pending.resolve(latest); await last;
  assert.equal(page.ready, false);
});

test('category expansion remains stable when a saved goal updates totals', () => {
  const { CreditPage } = load('pages/CreditPage.ets');
  const page = new CreditPage();
  assert.equal(page.toggle(T.COM_A), true);
  page.subjects = [Object.assign(new EasTermSubject(), { name: 'Course', credit: 3 })];
  page.local = aggregateLocalCredits(page.subjects, new Map([[T.COM_A, 8]]));
  assert.deepEqual(page.expanded, [T.COM_A]);
  assert.equal(page.local.categories[0].goal, 8);
});

const { WeihaiPlanService } = load('feature/credit/WeihaiStudyPlan.ets');
const { ScoreService } = load('feature/eas/ScoreService.ets');
const { ScoreTestType } = load('feature/eas/data/ScoreData.ets');
function whSession() {
  const s = new EasSession();
  s.campus = C.WEIHAI;
  s.webCookies.set('JSESSIONID','fixture');
  return s;
}
function whForm(year) {
  return '<form name="queryform"><select name="pageNj"><option value="2025">2025级</option></select>'+
    '<input type="hidden" name="pageYxdm" value="11"><select name="pageZydm"><option value="4">[4] 计算机</option></select>'+
    '<select name="pageKkxn">'+[1,2].map(n=>'<option value="'+n+'" '+(year===n?'selected':'')+'>'+n+'</option>').join('')+
    '</select></form>';
}
const whTable = rows => '<table>'+rows.map(row=>'<tr>'+row.map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('')+'</table>';
function whApi(broken='') {
  return {request:async (s,config,path,opt)=>{
    const fields=new URLSearchParams(opt.body);
    if(path.endsWith('queryZxkc')) {
      if(!opt.body) return response(whForm(1));
      assert.equal(fields.get('pageZydm'),'4');
      const year=Number(fields.get('pageKkxn'));
      return response(whForm(broken==='year'?1:year)+whTable([
        ['课程代码','课程名称','开课学年','开课学期','学分','课程类别'],
        ['A'+year,'算法'+year,year,'秋季','3','专业']
      ]));
    }
    if(path.endsWith('queryZxfx') && broken==='requirements') return response('unavailable', 503);
    if(path.endsWith('queryZxfx')) return response('毕业要求总学分：150'+whTable([['课程类别','学分'],['专业','42']]));
    if(path.endsWith('queryZxbz')) return response(whTable([['年级','院系','专业','状态','备注'],['2025','11','计算机','已发布','见附件']]));
    if(path.endsWith('queryListXfj')) return response(whTable([['课程名称','学分绩','学分'],['英语','3.7','2']]));
    assert.equal(path,'/cjcx/queryQmcj');
    if(!opt.body) return response(whTable([['课程代码','课程名称','最终成绩','学分','学年学期']]));
    assert.equal(fields.get('pageXnxq'),'');
    const n=Number(fields.get('pageNo') || 1);
    if(n===2) assert.equal(fields.get('hiddenKey'),'keep');
    const pager='<form name="page"><input name="hiddenKey" value="keep"><input name="pageCount" value="2">'+
      '<input name="pageNo" value="'+(broken==='page'?1:n)+'"></form>';
    return response(pager+whTable([['课程代码','课程名称','最终成绩','学分','学年学期'],
      ...(n===1?[['A1','算法1','通过',3,'秋'],['A2','算法2','不及格',3,'秋']]:
        [['A1','算法1','88',3,'春'],['X','英语','60',1.5,'春']])]));
  }};
}
function whService(broken) {
  const api=whApi(broken);
  const score=new ScoreService();
  score.api=api;
  return new WeihaiPlanService(api,score);
}

test('Weihai reads each plan year, requirements and notes, reconciles all final pages once per passed code',async()=>{
  const plan=await whService().query(whSession(),()=>true);
  assert.equal(plan.target,150);
  assert.equal(plan.earned,4.5);
  assert.equal(plan.matched,3);
  assert.deepEqual(plan.years.map(y=>y.passed),[1,0]);
  assert.equal(plan.outside[0].courseName,'英语');
  assert.match(plan.requirements[0],/42/);
  assert.match(plan.notes[0],/已发布/);
  assert.match(plan.profile,/计算机/);
});

test('wrong year, cancelled requests and incomplete transcripts cannot produce false completion',async()=>{
  await assert.rejects(whService('year').query(whSession(),()=>true),/其他学期或学年/);
  await assert.rejects(whService().query(whSession(),()=>false));
  const plan=await whService('page').query(whSession(),()=>true);
  assert.equal(plan.scoresReady,false);
  assert.equal(plan.years.length,2);
  assert.match(plan.notices.join(''),/暂不计算/);
});

test('Weihai links only passed, unrecognized scores once and undo restores the original view', async () => {
  const plan = await whService().query(whSession(), () => true);
  assert.deepEqual(plan.claimTargets().map(c => c.key), ['course:A2', 'group:专业']);
  const claim = { source: 'X', target: 'course:A2' };
  const linked = plan.withClaims([claim, claim, { source: 'X', target: 'group:专业' },
    { source: 'A1', target: 'group:专业' }, { source: 'A2', target: 'group:专业' }]);
  assert.equal(linked.earned, 4.5);
  assert.equal(linked.matched, 4.5);
  assert.equal(linked.outside.length, 0);
  assert.equal(linked.recognized.get('A2').courseCode, 'X');
  assert.equal(linked.passed.has('A2'), false);
  assert.deepEqual(linked.claims, [claim]);
  assert.deepEqual(linked.years.map(y => y.passed), [1, 1]);
  assert.deepEqual(plan.years.map(y => y.passed), [1, 0]);
  assert.deepEqual(linked.categories, ['专业 · 4.5 学分']);
  const undone = linked.withClaims([]);
  assert.deepEqual(undone.categories, plan.categories);
  assert.equal(undone.matched, 3);
  assert.equal(undone.outside[0].courseCode, 'X');
  assert.deepEqual(undone.years.map(y => y.passed), [1, 0]);
});

test('Weihai group assignments affect totals only once and newly matched official grades take precedence', async () => {
  const plan = await whService().query(whSession(), () => true);
  plan.readDetails(whTable([['模块名称', '要求学分'], ['跨学科', '4']]), false);
  const byGroup = plan.withClaims([{ source: 'X', target: 'group:跨学科' }]);
  assert.deepEqual(byGroup.years.map(y => y.passed), [1, 0]);
  assert.ok(byGroup.categories.includes('跨学科 · 1.5 学分'));
  assert.equal(byGroup.earned, plan.earned);
  const passed = Array.from(plan.passed.values());
  const other = Object.assign(Object.create(Object.getPrototypeOf(passed[1])), passed[1], { courseCode: 'Y' });
  const claims = [{ source: 'X', target: 'course:A2' }, { source: 'Y', target: 'course:A2' }];
  plan.reconcile([...passed, other], claims);
  assert.equal(plan.matched, 4.5);
  assert.equal(plan.outside[0].courseCode, 'Y');
  const newlyPassed = Object.assign(Object.create(Object.getPrototypeOf(passed[0])), passed[0], { courseCode: 'A2' });
  plan.reconcile([...passed, newlyPassed, newlyPassed], claims);
  assert.equal(plan.matched, 6);
  assert.equal(plan.earned, 7.5);
  assert.equal(plan.claims.length, 0);
  assert.equal(plan.outside[0].courseCode, 'X');
  assert.equal(plan.withClaims([{ source: 'X', target: 'group:已撤销' }]).matched, 6);
});

test('missing Weihai requirements cannot erase other saved group links during undo or a new match', async t => {
  const { CreditPage } = load('pages/CreditPage.ets');
  const { EasSessionStore } = load('feature/eas/EasSessionStore.ets');
  const { TimetableHistoryAccount } = load('feature/timetable/data/TimetableHistoryAccount.ets');
  const session = whSession();
  const partial = await whService('requirements').query(session, () => true);
  assert.match(partial.notices.join(''), /毕业学分要求暂不可用/);
  const scores = Array.from(partial.passed.values());
  const other = Object.assign(Object.create(Object.getPrototypeOf(scores[1])), scores[1],
    { courseCode: 'Y', courseName: '第二外语', credits: 2 });
  partial.reconcile([...scores, other]);
  const group = { source: 'Y', target: 'group:跨学科' };
  const course = { source: 'X', target: 'course:A2' };
  let saved = [group, course];
  const page = new CreditPage();
  const store = EasSessionStore.getInstance();
  t.mock.method(store, 'init', async () => {});
  t.mock.method(store, 'loadPreferred', async () => session);
  t.mock.method(TimetableHistoryAccount, 'key', async () => 'student');
  t.mock.method(WeihaiPlanService.prototype, 'query', async () => partial);
  page.getUIContext = () => ({ getHostContext: () => ({}) });
  page.goalStore = { init: async () => {}, planTarget: async () => 0,
    loadClaims: async () => structuredClone(saved), saveClaims: async (_key, claims) => { saved = structuredClone(claims); } };
  await page.load();
  assert.deepEqual(page.plan.claims, [course]);
  assert.equal(page.plan.matched, 4.5);
  await page.saveClaim('X', '', page.generation);
  assert.deepEqual(saved, [group]);
  assert.equal(page.plan.matched, 3);
  await assert.rejects(page.saveClaim('X', 'course:gone', page.generation), /目标已变更/);
  assert.deepEqual(saved, [group]);
  await page.saveClaim('X', course.target, page.generation);
  assert.deepEqual(saved, [group, course]);
  partial.readDetails(whTable([['课组名称', '要求学分'], ['跨学科', '4']]), false);
  await page.load();
  assert.deepEqual(page.plan.claims, [group, course]);
  assert.equal(page.plan.matched, 6.5);
  saved = [group]; // Another instance has already removed the course link.
  await assert.rejects(page.saveClaim('Y', '', page.generation), /方案已更新/);
  assert.deepEqual(saved, [group]);
});

test('Weihai previews the matched credit change, without updating totals or writing on selection or reset', async () => {
  const { CreditClaimDialog } = load('feature/credit/CreditClaimDialog.ets');
  const plan = await whService().query(whSession(), () => true);
  let closed = false;
  const saved = [];
  const dialog = Object.assign(new CreditClaimDialog(), {
    matched: plan.matched, choices: plan.claimTargets(),
    onPreview: target => plan.withClaimChange('X', target).matched,
    onSave: async target => { saved.push(plan.withClaimChange('X', target)); },
    controller: { close: () => { closed = true; } }
  });
  dialog.select('course:A2');
  assert.match(dialog.preview, /本机已匹配 3 → 4\.5 学分/);
  assert.match(dialog.preview, /已获总学分和毕业目标不变/);
  assert.equal(plan.matched, 3);
  assert.equal(plan.earned, 4.5);
  assert.equal(plan.target, 150);
  assert.deepEqual(plan.claims, []);
  dialog.select('');
  assert.equal(dialog.preview, '');
  await dialog.save();
  dialog.select('course:A1');
  assert.match(dialog.error, /目标已变更/);
  assert.equal(dialog.selected, '');
  await dialog.save();
  assert.deepEqual(saved, []);
  assert.equal(closed, false);
  dialog.select('group:专业');
  assert.equal(dialog.error, '');
  assert.match(dialog.preview, /3 → 4\.5/);
  await dialog.save();
  assert.equal(closed, true);
  assert.equal(saved.length, 1);
  assert.equal(saved[0].matched, 4.5);
  assert.equal(saved[0].earned, 4.5);
  assert.equal(saved[0].target, 150);
});

test('Weihai course links persist separately by account and major without copying scores', async () => {
  const store = new CreditGoalStore();
  const values = new Map();
  store.store = { put: (k, v) => values.set(k, v), get: (k, d) => values.get(k) ?? d,
    delete: k => values.delete(k), flush: async () => {} };
  const key = CreditGoalStore.claimKey('alpha', '2026:1:CS');
  const claims = [{ source: 'X', target: 'course:A2' }];
  await store.saveClaims(key, claims);
  assert.deepEqual(await store.loadClaims(key), claims);
  assert.deepEqual(await store.loadClaims(CreditGoalStore.claimKey('beta', '2026:1:CS')), []);
  assert.deepEqual(await store.loadClaims(CreditGoalStore.claimKey('alpha', '2026:1:SE')), []);
  await assert.rejects(store.saveClaims(CreditGoalStore.claimKey('', '2026:1:CS'), claims));
  await store.saveClaims(key, []);
  assert.equal(values.size, 0);
  values.set(key, '[null]');
  await assert.rejects(store.loadClaims(key));
});

test('Weihai credit-grade table stays separate from final marks',async()=>{
  const score=new ScoreService();
  score.api=whApi();
  const rows=await score.weihaiTranscript(whSession(),new EasTermItem(),ScoreTestType.CREDIT);
  assert.equal(rows[0].displayScore(),'3.7');
});

test('Weihai program totals use the actual total column, never the sum of overlapping elective groups',async()=>{
  const { WeihaiStudyPlan }=load('feature/credit/WeihaiStudyPlan.ets');
  const plan=new WeihaiStudyPlan();
  plan.readDetails(whTable([['模块名称','要求学分'],['任选','20'],['方向','10']]),false);
  assert.equal(plan.target,0);
  plan.readDetails(whTable([['专业方向名称','毕业总学分'],['软件工程','152.5']]),false);
  assert.equal(plan.target,152.5);
  plan.readDetails(whTable([['专业方向名称','毕业总学分'],['另一方向','155']]),false);
  assert.equal(plan.target,0);
});

test('manual graduation goals are separate for each session and major and can be removed',async()=>{
  const goals=new CreditGoalStore();
  const values=new Map();
  goals.store={put:(k,v)=>values.set(k,v),get:(k,f)=>values.get(k)??f,delete:k=>values.delete(k),flush:()=>{}};
  await goals.savePlanTarget('1:CS',150);
  assert.equal(await goals.planTarget('1:CS'),150);
  assert.equal(await goals.planTarget('2:CS'),0);
  assert.equal(await goals.planTarget('1:SE'),0);
  await goals.savePlanTarget('1:CS',0);
  assert.equal(await goals.planTarget('1:CS'),0);
});

test('Weihai midterms use the populated GET and match single calendar years without leaking across terms',async()=>{
  const service=new ScoreService();
  const calls=[];
  service.api={request:async (s,c,path,opt)=>{
    calls.push([path,opt.method]);
    const header=['课程代码','学年学期','课程名称','学分','成绩','成绩备注'];
    return response('<form name="queryform"><select name="pageXnxq"><option value="">全部</option></select></form>'+
      whTable(opt.body?[header]:[header,['A','2026秋季','本学期',4,'90',''],['B','2025秋季','上学年',3,'80',''],
        ['C','2026春季','春学期',1,'70','']]));
  }};
  const selected=Object.assign(new EasTermItem(),{yearCode:'2026-2027',termCode:'1'});
  const result=await service.query(whSession(),selected,ScoreTestType.MIDTERM);
  assert.deepEqual(result.items.map(x=>x.courseCode),['A']);
  assert.deepEqual(calls,[['/cjcx/queryQzcj','GET']]);
  selected.yearCode='2025-2026';selected.termCode='2';
  assert.deepEqual((await service.query(whSession(),selected,ScoreTestType.MIDTERM)).items.map(x=>x.courseCode),['C']);
});

test('Weihai dynamic major and blank pageNo use the selected pager, with no pageNo on the first query',async()=>{
  const api=whApi();
  const original=api.request;
  const calls=[];
  api.request=async(s,c,path,opt)=>{
    if(!path.endsWith('queryZxkc')) return original(s,c,path,opt);
    const fields=new URLSearchParams(opt.body);
    const year=Number(fields.get('pageKkxn')||1);
    const n=Number(fields.get('pageNo')||1);
    if(opt.body) calls.push([year,fields.get('pageZydm'),fields.get('pageNo')]);
    const form=whForm(year).replace('<option value="4">[4] 计算机</option>','')+'<script>var zydm = "000123";</script>';
    const pager='<form name="page"><input name="pageCount" value="2"><input name="pageNo" value=""></form>'+
      '<ul class="list-page" ><li><span class="cur">'+n+'</span></li></ul>';
    return response(form+whTable([['课程代码','课程名称','开课学年','学分'],['A'+year+n,'课程',year,2]])+pager);
  };
  const scores=new ScoreService();
  scores.api=api;
  const plan=await new WeihaiPlanService(api,scores).query(whSession(),()=>true);
  assert.deepEqual(calls,[[1,'000123',null],[1,'000123','2'],[2,'000123',null],[2,'000123','2']]);
  assert.deepEqual(plan.years.map(y=>y.courses.length),[2,2]);
});

const { CreditAdvice } = load('feature/credit/CreditAdvice.ets');
const { CreditStatus } = load('feature/credit/CreditStatus.ets');
const { WeihaiStudyPlan, PlanYear } = load('feature/credit/WeihaiStudyPlan.ets');
const { EasCourseScoreItem } = load('feature/eas/model/EasModels.ets');
const schoolGrade = (code, score, credits = 2) => Object.assign(new EasCourseScoreItem(), {
  courseName: '课程' + code, courseCode: code, credits, finalScoresText: score
});

function advicePlan() {
  const plan = new WeihaiStudyPlan();
  const year = new PlanYear();
  year.title = '第一学年';
  year.courses = ['必修', '专业必修课', '选修', '非必修', '限选', '', '必修', '必修', '必修'].map((property, index) => ({
    name: '课程' + index, code: 'A' + index, property, category: '基础课', credit: 2.5, termText: '1|春'
  }));
  plan.years = [year];
  plan.readDetails(whTable([['课组名称', '要求学分'], ['基础课', '6'], ['方向课', '2']]), false);
  return plan;
}

test('威海补缺按实际认领的学分核算，必修、选修、在修和待出分分开，试算和撤销互不污染', () => {
  const plan = advicePlan();
  plan.target = 15;
  plan.reconcile([schoolGrade('A0', '不及格'), schoolGrade('A0', '合格'), schoolGrade('A1', '54'),
    schoolGrade('A7', '在修'), schoolGrade('A8', '缓考'), schoolGrade('X', '通过', 1.5)]);
  const before = CreditAdvice.weihai(plan, 200);
  assert.equal(before.remaining, 13);
  assert.deepEqual(before.candidates.filter(c => c.missingRequired()).map(c => c.code), ['A1', 'A6']);
  const linked = plan.withClaimChange('X', 'course:A6');
  const report = CreditAdvice.weihai(linked, 200);
  assert.equal(report.remaining, 11.5);
  assert.equal(report.requiredCount, 1);
  assert.equal(report.studyingCount, 1);
  assert.deepEqual(report.gaps.map(g => g.credits), [2.5, 2]);
  assert.equal(report.candidates[0].status, CreditStatus.FAILED);
  assert.ok(!report.candidates.some(c => ['A0', 'A6'].includes(c.code)));
  const trial = report.trial(['A0', 'A1', 'A1', 'A6', 'A7', 'A8']);
  assert.equal(trial.count, 2);
  assert.equal(trial.credits, 5);
  assert.equal(trial.remaining, 6.5);
  assert.deepEqual(trial.gaps.map(g => g.credits), [0, 2]);
  assert.deepEqual(report.trial([]).gaps.map(g => g.credits), [2.5, 2]);
  assert.equal(linked.matched, 3.5);
  assert.equal(linked.earned, plan.earned);
  assert.equal(CreditAdvice.weihai(linked.withClaimChange('X', ''), 0).requiredCount, 2);
  const byGroup = CreditAdvice.weihai(plan.withClaimChange('X', 'group:方向课'), 0);
  assert.equal(byGroup.requiredCount, 2);
  assert.equal(byGroup.gaps[1].credits, 0.5);
});

test('威海成绩、毕业目标或组别要求缺失时不伪造缺口，手动目标单独生效', () => {
  const plan = advicePlan();
  const empty = CreditAdvice.weihai(plan, 120);
  assert.equal(empty.remaining, undefined);
  assert.equal(empty.candidates.length, 0);
  assert.match(empty.notices.join(''), /暂无完整/);
  plan.readDetails(whTable([['课组名称', '要求学分'], ['方向课', '4']]), false);
  plan.readDetails(whTable([['专业方向名称', '课组名称', '要求学分'], ['甲', '方向A', '5']]), false);
  plan.readDetails(whTable([['课程类别', '学分'], ['选修', '30']]), false);
  plan.reconcile([schoolGrade('A0', '通过')]);
  const report = CreditAdvice.weihai(plan, 0);
  assert.deepEqual(report.gaps.map(g => g.label), ['基础课']);
  assert.equal(report.trial(['A1']).remaining, undefined);
  assert.equal(CreditAdvice.weihai(plan, 130).remaining, 128);
});

test('深圳补缺按成绩、课组状态和明确的性质核对，类别和课组不相加，重复课号不重复抵扣', () => {
  const progress = P.summary(json(summary));
  progress.categories = P.categories(json({ content: { xflbyq: requirements.concat({ kclbmc: '未知', yqwcxf: 20 }) } }));
  progress.groups = P.groups(json({ content: [
    { kzid: 'A', title: '课组甲', yqxdxf: 8, wc_xf: 5, yqxdms: 3, wc_ms: 1, sftg: '0' },
    { kzid: 'B', title: '课组乙', yqxdxf: 5, wc_xf: 2, sftg: '0' },
    { kzid: 'C', title: '达标上级', sftg: '1', children: [{ kzid: 'D', title: '另一可选方向', sftg: '0' }] },
    { kzid: 'E', title: '无进度', yqxdxf: 50 }
  ] }));
  const course = (id, status, nature = '必修', xf = 2) => ({ kcdm: id, kcmc: '课程' + id,
    kcxzmc: nature, xf, sfyxkc: '0', xscj: status });
  const read = list => P.groupCourses(json({ content: { list } }));
  progress.groups[0].courses = read([course('X', '缓考'), course('R', '50'), course('E', '', '限选'),
    course('Y', '在修'), course('P', '未通过'), course('G', '通过'), course('A', '', '选修', 1.5),
    course('U', '', '必修', '未知'), course('V', '', '任选', 2)]);
  progress.groups[1].courses = read([course('a', '', '选修', 1.5), course('V', '', '任选', 1)]);
  progress.records = P.records(json({ content: { list: [course('P', '90')] } }));
  const report = CreditAdvice.shenzhen(progress);
  assert.deepEqual(CreditAdvice.openGroups(progress).map(g => g.id), ['A', 'B', 'E']);
  assert.deepEqual(report.gaps.map(g => g.credits), [6, 3, 3]);
  assert.equal(report.requiredCount, 2);
  assert.equal(report.studyingCount, 1);
  assert.equal(report.candidates[0].code, 'R');
  assert.ok(!report.candidates.some(c => c.code === 'P' || c.code === 'G'));
  const trial = report.trial(['R', 'P', 'X', 'U', 'A', 'A', 'V']);
  assert.equal(trial.credits, 3.5);
  assert.equal(trial.remaining, 69.5);
  assert.deepEqual(trial.gaps.map(g => [g.credits, g.count]), [[6, 0], [1, 1], [3, 0]]);
  assert.equal(progress.remaining, 73);
  progress.term = '2026-20271';
  progress.currentTerm = '2026-20272';
  const historical = CreditAdvice.shenzhen(progress.snapshot());
  assert.deepEqual(historical.candidates, []);
  assert.deepEqual(historical.gaps, []);
  assert.match(historical.notices.join(''), /当前学期/);
});

test('深圳补缺仅在展开后读取未完成课组，复用明细，失败可重试，切换学期丢弃旧结果', async () => {
  const { CreditPage } = load('pages/CreditPage.ets');
  const page = new CreditPage();
  page.official = true;
  page.session = session();
  page.loading = false;
  page.progress.groups = P.groups(json({ content: [
    { kzid: 'passed', title: '已完成', sftg: 1 }, { kzid: 'loaded', title: '已有' },
    { kzid: 'read', title: '待核对' }, { kzid: 'retry', title: '稍后重试' }
  ] }));
  page.groupLoaded = ['loaded'];
  const calls = [];
  page.service = { groupCourses: async (_s, _ctx, group) => {
    calls.push(group.id);
    if (calls.length === 2) throw Error('network');
    return P.groupCourses(json({ content: { list: [{ kcdm: group.id, kcxzmc: '必修', sfyxkc: '0', xf: 3 }] } }));
  } };
  await page.readAdviceGroups();
  assert.equal(calls.length, 0);
  await page.toggleAdvice();
  assert.deepEqual(calls, ['read', 'retry']);
  assert.equal(page.advice.requiredCount, 1);
  assert.equal(page.unreadGroups().length, 1);
  await page.readAdviceGroups();
  assert.deepEqual(calls, ['read', 'retry', 'retry']);
  assert.equal(page.advice.requiredCount, 2);
  page.groupLoaded = [];
  const late = deferred();
  page.service = { groupCourses: () => late.promise };
  const stale = page.readAdviceGroups();
  page.generation++;
  page.reset();
  late.resolve([]);
  await stale;
  assert.equal(page.adviceOpen, false);
  assert.deepEqual(page.groupLoaded, []);
  assert.deepEqual(page.advice.candidates, []);
});

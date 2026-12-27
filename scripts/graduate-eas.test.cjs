const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
const http = {};
const rcp = {};
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file).exports;
  const mod = { exports: {} };
  cache.set(file, mod);
  const req = name => {
    if (name === '@kit.NetworkKit') return { http };
    if (name === '@kit.RemoteCommunicationKit') return { rcp };
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: { info() {}, warn() {}, error() {} } };
    if (name.startsWith('@kit.')) return {};
    assert.ok(name.startsWith('.'), name);
    return load(path.resolve(path.dirname(file), name + '.ets'));
  };
  const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', js)(req, mod, mod.exports);
  return mod.exports;
}
const { BenbuGraduateData: Benbu, BenbuGcourseBridgeNeededError } = load('feature/eas/data/BenbuGraduateData.ets');
const { isBenbuGcourseNoAuthPage } = load('feature/eas/EasSessionStatus.ets');
const { WeihaiGraduateRecords: Weihai } = load('feature/eas/data/WeihaiGraduateRecords.ets');
const { EasApiClient: Client } = load('feature/eas/EasApiClient.ets');
const { EasSession, EasCampus } = load('feature/eas/EasSession.ets');
const { EasCampusUrls } = load('feature/eas/webLogin/EasWebLoginConfig.ets');
const { localScoreStatistics } = load('feature/eas/data/ScoreData.ets');
const { EasTermItem } = load('feature/eas/model/EasModels.ets');
const { ExamSchedule } = load('feature/eas/ExamSchedule.ets');

function currentTerm() {
  return Object.assign(new EasTermItem(), {
    yearCode: '2026-2027', termCode: '1', yearName: '2026-2027学年', termName: '秋季', isCurrent: true
  });
}

function session(campus) {
  const value = new EasSession();
  value.campus = campus;
  value.setStudentType('2');
  value.webCookies.set('JSESSIONID', 'portal-session');
  return value;
}

function reply(body, statusCode = 200, location = '', cookies = '') {
  return { body: typeof body === 'string' ? body : JSON.stringify(body), statusCode, location, cookies };
}

const profile = { isSuccess: true, module: { data: { XH: 'SYNTH101' } } };
const origin = 'https://gcourse-hit-edu-cn.vpn.hit.edu.cn:1080';
const monday = {
  JCMC: '5,6',
  MON: '<a>计算方法</a>◇教师甲[1-5周(单)]虚构楼101，教师乙[2-6周(双)]虚构楼202[5,6]节',
  TUES: '算法导论[1-4周]虚构楼303[教师丙，必修]'
};

test('Benbu graduate requests can read timetable and grade redirects when Network Kit rejects zero-hop redirects', async () => {
  const base = EasCampusUrls.GRADUATE_BASE;
  assert.equal(base, 'https://yjsgl-hit-edu-cn.vpn.hit.edu.cn:1080');
  const loginHop = origin + '/course-sso?ticket=fixture';
  const resultsPage = origin + '/xscjb/queryXscjbByXh?xh=SYNTH101';
  const gradeTable = '<table><tr><th>课程名称</th><th>成绩</th></tr><tr><td>甲</td><td>85</td></tr></table>';
  const responses = new Map([
    [base + '/yjsgl/common/getXsJbxx?sf_request_type=ajax', [200, {}, JSON.stringify(profile)]],
    [base + '/yjsgl/outInterface/grkb', [302, { Location: loginHop }, '']],
    [base + '/yjsgl/outInterface/cjcx?xh=SYNTH101', [302, { Location: loginHop }, '']],
    [loginHop, [302, { Location: '/course-home', 'Set-Cookie': ['JSESSIONID=course-session; Path=/'] }, '']],
    [origin + '/course-home', [200, {}, '<html>课程系统</html>']],
    [origin + '/kbgl/queryXsckcb?xh=SYNTH101&xnxq=2026-20271&ys=1', [200, {}, JSON.stringify([monday])]],
    [resultsPage, [200, {}, gradeTable]]
  ]);
  const calls = [];
  http.RequestMethod = { GET: 'GET', POST: 'POST' };
  http.HttpDataType = { STRING: 'STRING' };
  http.createHttp = () => ({
    async request(url, options) {
      const [responseCode, header, result] = responses.get(url);
      if (responseCode === 302 && options.maxRedirects === 0) throw Object.assign(new Error(), { code: 2300047 });
      return { responseCode, header, result };
    },
    destroy() {}
  });
  rcp.Request = class {
    constructor(url, method, headers) { Object.assign(this, { url, method, headers }); }
  };
  rcp.createSession = ({ requestConfiguration: { transfer } }) => ({
    async fetch({ url, headers }) {
      calls.push({ url, cookie: headers.Cookie, autoRedirect: transfer.autoRedirect });
      const [statusCode, responseHeaders, body] = responses.get(url);
      return { statusCode, headers: responseHeaders, toString: () => body };
    },
    close() {}
  });
  const account = session(EasCampus.BENBU);
  const client = new Benbu(new Client());
  const [courses, grades] = await Promise.all([client.courses(account, currentTerm()), client.grades(account, currentTerm())]);
  assert.equal(courses.length, 3);
  assert.equal(grades.items[0].courseName, '甲');
  assert.ok(calls.every(call => call.autoRedirect === false));
  assert.equal(calls.filter(call => call.url.startsWith(base + '/') && call.cookie === 'JSESSIONID=portal-session').length, 4);
  assert.equal(calls.filter(call => call.url === loginHop && !call.cookie).length, 2);
  assert.ok(calls.some(call => call.url === resultsPage && call.cookie === 'JSESSIONID=course-session'));
  assert.equal(account.webCookies.get('JSESSIONID'), 'portal-session');
  const requestCount = calls.length;
  const blocked = await Client.requestFirstHop('http://other.example.invalid/', 'GET', new Map(), '', 20000);
  assert.equal(blocked.statusCode, 0);
  for (const secure of [base, origin]) {
    const legacy = secure.replace('https:', 'http:') + '/test';
    assert.equal((await Client.requestFirstHop(legacy, 'GET', new Map(), '', 5000)).statusCode, 0);
    assert.equal((await Client.doHttp(legacy, 'GET', new Map(), '', 5000)).statusCode, 0);
  }
  assert.equal(calls.length, requestCount);
});

test('Benbu graduate HTML and Location redirects only send credentials to the exact HTTPS application', async () => {
  const expected = origin + '/to-welcome?credential=fixture';
  const old = expected.replace('https:', 'http:');
  const handlers = [
    url => '<script>window.location.href="' + url + '";</script>',
    url => '<script>location.replace("' + url + '")</script>',
    url => '<form action="' + url + '"></form>',
    url => '<meta http-equiv="refresh" content="0;url=' + url + '">'
  ];
  for (const handler of handlers) {
    assert.equal(Benbu.extractHtmlRedirect(handler(expected)), expected);
    assert.equal(Benbu.extractHtmlRedirect(handler(old)), expected);
    for (const malicious of [old.replace(':1080', ':1081'), old.replace(':1080', '.example.invalid:1080'),
      old.replace(':1080', ':1080@example.invalid'), old.replace('://', '://guest@'), old + '\\extra']) {
      assert.equal(Benbu.extractHtmlRedirect(handler(malicious)), '');
    }
  }
  const requests = [];
  const original = Client.doHttp;
  try {
    Client.doHttp = async (url, _method, headers) => {
      requests.push(url);
      assert.equal(headers.get('Cookie'), '');
      return reply('ready');
    };
    for (const first of [reply('', 302, old), reply(handlers[0](old)), reply(handlers[1](expected))]) {
      const client = new Benbu({ request: async () => first });
      assert.equal(await client.bridge(session(EasCampus.BENBU), '/yjsgl/outInterface/grkb', new Map()), 'ready');
    }
    assert.deepEqual(requests, [expected, expected, expected]);
    for (const location of [old.replace(':1080', ':1081'), old.replace(':1080', '.example.invalid:1080'),
      old.replace(':1080', ':1080@example.invalid'), '//example.invalid/', old + '\\extra']) {
      const client = new Benbu({ request: async () => reply('', 302, location) });
      await assert.rejects(client.bridge(session(EasCampus.BENBU), '/yjsgl/outInterface/grkb', new Map()));
    }
    assert.equal(requests.length, 3);
  } finally { Client.doHttp = original; }
});

test('Benbu grad imports distinct alternating weeks and uses the graduate bell schedule', () => {
  const rows = Benbu.parseTimetable(JSON.stringify([monday]));
  assert.deepEqual(rows.map(row => [row.name, row.dayOfWeek, row.beginSection, row.sectionCount,
    row.weekNumbers, row.teacher, row.classroom, row.courseProperty]), [
    ['计算方法', 1, 5, 2, [1, 3, 5], '教师甲', '虚构楼101', ''],
    ['计算方法', 1, 5, 2, [2, 4, 6], '教师乙', '虚构楼202', ''],
    ['算法导论', 2, 5, 2, [1, 2, 3, 4], '教师丙', '虚构楼303', '必修']
  ]);
  assert.equal(Benbu.schedule()[4].from.hour, 14);
  assert.throws(() => Benbu.parseTimetable('<html>请登录</html>'), /无法识别/);
  assert.throws(() => Benbu.parseTimetable(JSON.stringify([{ JCMC: '1,2', MON: monday.MON }])), /无法识别/);
});

test('Benbu grad bridges through school course host and keeps its session separate from portal', async () => {
  const requests = [];
  const client = new Benbu({ request: async (_session, cfg, endpoint, options) => {
    assert.equal(cfg.studentType, '2');
    requests.push([endpoint, options.method]);
    if (endpoint.includes('getXsJbxx')) return reply(profile);
    assert.equal(endpoint, '/yjsgl/outInterface/grkb');
    return reply('', 302, origin + '/to-welcome?credential=sample');
  } });
  const original = Client.doHttp;
  const value = session(EasCampus.BENBU);
  Client.doHttp = async (url, method, headers) => {
    requests.push([url, method]);
    if (url.includes('/to-welcome')) {
      assert.equal(headers.get('Cookie'), '');
      return reply('', 302, '/kbgl/queryxskbxsy', 'gcourse\tFALSE\t/\tFALSE\t0\tJSESSIONID\tcourse-session');
    }
    assert.equal(headers.get('Cookie'), 'JSESSIONID=course-session');
    if (url.endsWith('/queryxskbxsy')) return reply('<html>课表</html>');
    assert.equal(url, origin + '/kbgl/queryXsckcb?xh=SYNTH101&xnxq=2026-20271&ys=1');
    return reply([monday]);
  };
  try {
    assert.equal((await client.courses(value, currentTerm())).length, 3);
    assert.equal(requests.length, 5);
    assert.equal(value.webCookies.get('JSESSIONID'), 'portal-session');
    assert.equal(value.gcourseCookies.get('JSESSIONID'), 'course-session');
    const unexpected = new Benbu({ request: async (_session, _config, endpoint) =>
      endpoint.includes('getXsJbxx') ? reply(profile) : reply('', 302, 'https://example.invalid/') });
    await assert.rejects(unexpected.courses(session(EasCampus.BENBU), currentTerm()), /课程系统连接失败/);
    assert.equal(requests.length, 5);
  } finally {
    Client.doHttp = original;
  }
});

test('Benbu graduate requests use rcp first-hop for 302 redirects and carry gateway cookies across hosts', async () => {
  const base = EasCampusUrls.GRADUATE_BASE;
  const loginHop = origin + '/course-sso?ticket=fixture';
  const resultsPage = origin + '/xscjb/queryXscjbByXh?xh=SYNTH101';
  const gradeTable = '<table><tr><th>课程名称</th><th>成绩</th></tr><tr><td>甲</td><td>85</td></tr></table>';
  const responses = new Map([
    [base + '/yjsgl/common/getXsJbxx?sf_request_type=ajax', [200, {}, JSON.stringify(profile)]],
    [base + '/yjsgl/outInterface/grkb', [302, { Location: loginHop }, '']],
    [base + '/yjsgl/outInterface/cjcx?xh=SYNTH101', [302, { Location: loginHop }, '']],
    [loginHop, [302, { Location: '/course-home', 'Set-Cookie': ['JSESSIONID=course-session; Path=/'] }, '']],
    [origin + '/course-home', [200, {}, '<html>课程系统</html>']],
    [origin + '/kbgl/queryXsckcb?xh=SYNTH101&xnxq=2026-20271&ys=1', [200, {}, JSON.stringify({ data: [monday] })]],
    [resultsPage, [200, {}, gradeTable]]
  ]);
  const calls = [];
  http.RequestMethod = { GET: 'GET', POST: 'POST' };
  http.HttpDataType = { STRING: 'STRING' };
  http.createHttp = () => ({
    async request(url, options) {
      const [responseCode, header, result] = responses.get(url);
      if (responseCode === 302 && options.maxRedirects === 0) throw Object.assign(new Error(), { code: 2300047 });
      return { responseCode, header, result };
    },
    destroy() {}
  });
  rcp.Request = class {
    constructor(url, method, headers) { Object.assign(this, { url, method, headers }); }
  };
  rcp.createSession = ({ requestConfiguration: { transfer } }) => ({
    async fetch({ url, headers }) {
      calls.push({ url, cookie: headers.Cookie, autoRedirect: transfer.autoRedirect });
      const [statusCode, responseHeaders, body] = responses.get(url);
      return { statusCode, headers: responseHeaders, toString: () => body };
    },
    close() {}
  });
  const account = session(EasCampus.BENBU);
  account.webCookies.set('sdp_user_token', 'gw-token');
  account.webCookies.set('TWFID', 'twf-extra');
  const client = new Benbu(new Client());
  const [courses, grades] = await Promise.all([client.courses(account, currentTerm()), client.grades(account, currentTerm())]);
  assert.equal(courses.length, 3);
  assert.equal(grades.items[0].courseName, '甲');
  assert.ok(calls.every(call => call.autoRedirect === false));
  const loginCalls = calls.filter(call => call.url === loginHop);
  assert.ok(loginCalls.length >= 1);
  for (const call of loginCalls) {
    assert.ok(call.cookie.includes('sdp_user_token=gw-token'));
    assert.ok(call.cookie.includes('TWFID=twf-extra'));
    assert.equal(call.cookie.includes('portal-session'), false);
  }
  assert.equal(account.webCookies.get('JSESSIONID'), 'portal-session');
  assert.equal(account.gcourseCookies.get('JSESSIONID'), 'course-session');
  const requestCount = calls.length;
  const blocked = await Client.requestFirstHop('http://other.example.invalid/', 'GET', new Map(), '', 20000);
  assert.equal(blocked.statusCode, 0);
  assert.equal(calls.length, requestCount);
});

test('Benbu graduate uses warm gcourseCookies directly and recovers from VPN verify bounce via silent renewal', async () => {
  const original = Client.doHttp;
  try {
    const warm = session(EasCampus.BENBU);
    warm.webCookies.set('sdp_user_token', 'gw-1');
    warm.gcourseCookies.set('JSESSIONID', 'warm-gcourse');
    const seen = [];
    const client = new Benbu({
      request: async (_s, _cfg, endpoint) => {
        seen.push(endpoint);
        return reply(profile);
      }
    });
    Client.doHttp = async (url, _m, headers) => {
      seen.push(url);
      assert.ok(headers.get('Cookie').includes('JSESSIONID=warm-gcourse'));
      assert.ok(headers.get('Cookie').includes('sdp_user_token=gw-1'));
      return reply({ rows: [monday] });
    };
    const items = await client.courses(warm, currentTerm());
    assert.equal(items.length, 3);
    assert.equal(seen.length, 2);

    // Cold session hits VPN verify redirect on gcourse -> silent renewal populates gcourseCookies -> succeeds!
    const cold = session(EasCampus.BENBU);
    cold.webCookies.set('sdp_user_token', 'gw-1');
    let renewed = 0;
    const renewingClient = new Benbu({
      request: async (_s, _cfg, endpoint) =>
        endpoint.includes('getXsJbxx') ? reply(profile) : reply('', 302, origin + '/sso?t=1'),
      tryRelogin: async (s) => {
        renewed++;
        s.gcourseCookies.set('JSESSIONID', 'renewed-gcourse');
        return true;
      }
    });
    Client.doHttp = async (url, _m, headers) => {
      if (url.includes('/sso')) {
        return reply('', 302, 'https://ivpn.hit.edu.cn:443/controller/v1/public/verify?t=1');
      }
      assert.ok(headers.get('Cookie').includes('JSESSIONID=renewed-gcourse'));
      return reply([monday]);
    };
    const recovered = await renewingClient.courses(cold, currentTerm());
    assert.equal(renewed, 1);
    assert.equal(recovered.length, 3);
  } finally {
    Client.doHttp = original;
  }
});

test('Benbu graduate terms fall back to portal current term when gcourse bridge is unavailable', async () => {
  const client = new Benbu({
    request: async (_s, _cfg, endpoint) => {
      if (endpoint.includes('getSemester')) {
        return reply({ isSuccess: true, data: [{ xnxq: '2026-20271', current: true }] });
      }
      return reply('', 0);
    }
  });
  const terms = await client.terms(session(EasCampus.BENBU));
  assert.equal(terms.length, 1);
  assert.equal(terms[0].getCode(), '2026-20271');
  assert.equal(terms[0].isCurrent, true);
});

test('Benbu graduate grades parse 成绩学期, match spring calendar year, tolerate ungraded/short rows, and pass 免修', async () => {
  const springTerm = Object.assign(new EasTermItem(), {
    yearCode: '2025-2026', termCode: '2', yearName: '2025-2026学年', termName: '春季', isCurrent: false
  });
  const autumnTerm = currentTerm();
  const realGradTable = `
    <table>
      <style>.hide{display:none}</style>
      <tr><th colspan="6">研究生个人成绩单</th></tr>
      <tr><th>课程代码</th><th>课程名称</th><th>学分</th><th>成绩学期</th><th>成绩</th><th>课程性质</th><th>备注</th></tr>
      <tr><td>G001</td><td>研究生实用英语</td><td>2</td><td>2026秋季</td><td>免修</td><td>公共必修</td></tr>
      <tr><td>G002</td><td>数理方程</td><td>3</td><td>2026秋季</td><td>91</td><td>学位必修</td><td></td></tr>
      <tr><td>G003</td><td>高等结构动力学</td><td>3</td><td>2026春季</td><td>93</td><td>学位必修</td><td></td></tr>
      <tr><td>G004</td><td>非线性振动</td><td>2</td><td></td><td></td><td>专业选修</td></tr>
    </table>`;
  const account = session(EasCampus.BENBU);
  account.gcourseCookies.set('JSESSIONID', 'warm-grade-session');
  const client = new Benbu({ request: async () => reply(profile) });
  const original = Client.doHttp;
  try {
    Client.doHttp = async () => reply(realGradTable);
    const autumn = await client.grades(account, autumnTerm);
    assert.equal(autumn.includesAllTerms, false);
    assert.deepEqual(autumn.items.map(i => [i.courseName, i.finalScoresText, i.termName]), [
      ['研究生实用英语', '免修', '2026秋季'],
      ['数理方程', '91', '2026秋季']
    ]);
    const stats = localScoreStatistics(autumn.items, true);
    assert.equal(stats.passed, 2);
    assert.equal(stats.passedCredits, 5);
    assert.equal(stats.weightedAverage, 91);

    // 2026春季 MUST match 2025-2026 学年春季学期 (2025-20262)!
    const spring = await client.grades(account, springTerm);
    assert.equal(spring.includesAllTerms, false);
    assert.deepEqual(spring.items.map(i => [i.courseName, i.finalScoresText]), [
      ['高等结构动力学', '93']
    ]);
    assert.equal(Benbu.gradeTerm('2026-01-15'), '2025-20261');
    assert.equal(Benbu.gradeTerm('2026.06'), '2025-20262');
  } finally {
    Client.doHttp = original;
  }
});

test('Benbu grad distinguishes a grade table filtered by semester from the undated official table', async () => {
  const value = session(EasCampus.BENBU);
  const current = currentTerm();
  const oldTerm = '2025-2026学年春季学期';
  const versioned = '<table><tr><th>课程名称</th><th>总成绩</th><th>学年学期</th></tr>' +
    '<tr><td>甲</td><td>85.5</td><td>202620271</td></tr>' +
    '<tr><td>乙</td><td>合格</td><td>' + oldTerm + '</td></tr></table>';
  const unversioned = '<table><tr><th>课程名称</th><th>成绩</th></tr>' +
    '<tr><td>乙</td><td>合格</td></tr></table>';
  assert.equal(Benbu.gradeTerm(oldTerm), '2025-20262');
  const terms = Benbu.parseTerms(JSON.stringify({ data: [
    { xnxq: '2025-20262' }, { xnxq: current.getCode(), current: true }
  ] }));
  assert.equal(terms[0].getCode(), current.getCode());
  assert.equal(terms[0].isCurrent, true);
  const client = new Benbu({ request: async (_session, _config, endpoint) =>
    endpoint.includes('getXsJbxx') ? reply(profile) : reply('', 302, origin + '/xscjb/queryXscjbByXh?xh=SYNTH101') });
  const original = Client.doHttp;
  try {
    Client.doHttp = async () => reply(versioned);
    let result = await client.grades(value, current);
    assert.equal(result.includesAllTerms, false);
    assert.deepEqual(result.items.map(item => item.courseName), ['甲']);
    Client.doHttp = async () => reply(unversioned);
    result = await client.grades(value, current);
    assert.equal(result.includesAllTerms, true);
    assert.equal(result.items[0].finalScoresText, '合格');
  } finally {
    Client.doHttp = original;
  }
});

test('Weihai grad sends student level and only exposes published grades', async () => {
  const client = new Weihai({ request: async (_session, _config, path, options) => {
    assert.equal(path, '/cjgl/grcjcx/grcjcx');
    assert.equal(options.weihaiRefererPath, '/cjgl/grcjcx/go/2');
    assert.equal(options.extraHeaders.get('RoleCode'), '02');
    assert.deepEqual(JSON.parse(options.body), {
      xn: '2026-2027', xq: '1', kcmc: null, cxbj: '-1', pylx: '2', current: 1, pageSize: 20, sffx: null
    });
    const list = [
      { kcmc: '课程甲', kcdm: 'A01', xscj: '合格', xszscj: '', zzzscj: '99' },
      { kcmc: '课程乙', kcdm: 'A02', xscj: '89.5', xszscj: '89.5', zzzscj: '95' }
    ];
    return reply({ code: 0, content: { total: 2, pageNum: 1, pageSize: 2, list } });
  } });
  const grades = await client.grades(session(EasCampus.WEIHAI), currentTerm());
  assert.equal(grades[0].finalScoresText, '合格');
  assert.equal(grades[0].finalScores, -1);
  assert.equal(grades[1].finalScoresText, '89.5');
});

test('Weihai grad exams complete all pages and reject duplicates before schedule sync', async () => {
  const pages = [];
  let duplicate = false;
  const example = { KCMC: '教学示例', KCDM: 'G001', PYLX: '2', KSRQ2: '2026-12-20',
    KSJTSJ: '09:00-11:00', JXLMC: '虚构楼', CDMC: '101' };
  const periodOnly = { ...example, KCDM: 'G002', KSJTSJ: '', KSJC: 3, JSJC: 4 };
  const client = new Weihai({ request: async (_session, _config, path, options) => {
    assert.equal(path, '/kscxtj/queryXsksByxhList');
    const args = new URLSearchParams(options.body);
    assert.equal(args.get('ppylx'), '2');
    assert.equal(args.get('pxn'), '2026-2027');
    const pageNum = Number(args.get('pageNum'));
    pages.push(pageNum);
    return reply({ pageNum, pageSize: 1, total: 2, list: [pageNum === 1 || duplicate ? example : periodOnly] });
  } });
  const value = session(EasCampus.WEIHAI);
  const items = await client.exams(value, currentTerm());
  assert.deepEqual(pages, [1, 2]);
  assert.equal(items[0].examLocation, '虚构楼 101');
  assert.equal(items[1].examTime, '第3-4节');
  assert.equal(ExamSchedule.toEvent(items[1], 'table', 'WEIHAI:GRAD:2026-20271/'), undefined);
  assert.ok(ExamSchedule.toEvent(items[0], 'table', 'WEIHAI:GRAD:2026-20271/'));
  duplicate = true;
  await assert.rejects(client.exams(value, currentTerm()), /未返回完整/);
});

test('Weihai grad classroom requests the selected week and refuses uncertain occupancy', async () => {
  let broken = false;
  const positions = [
    { CDDM: '001', XQJ: '1', XJ: '2', PKBJ: '排', JYBJ: null, PKJYBJ: '0', PKSB: null, JYSB: null },
    { CDDM: '001', XQJ: '2', XJ: '3', PKBJ: null, JYBJ: '借', PKJYBJ: '0', PKSB: null, JYSB: null },
    { CDDM: '001', XQJ: '3', XJ: '4', PKBJ: null, JYBJ: null, PKJYBJ: null, PKSB: null, JYSB: null }
  ];
  const client = new Weihai({ request: async (_session, _config, path, options) => {
    if (path === '/pksd/queryjxlList') return reply([{ DM: 'A', MC: '虚构楼' }]);
    const args = new URLSearchParams(options.body);
    assert.equal(args.get('zc'), '7');
    assert.equal(args.get('jxl'), 'A');
    if (path === '/cdkb/querycdzyleftzhou') {
      assert.equal(args.get('pageNum'), '1');
      return reply({ pageNum: 1, pageSize: 20, total: 1, list: [{ DM: '001', MC: '101', ZWS: '30' }] });
    }
    assert.equal(path, '/cdkb/querycdzyrightzhou');
    assert.equal(args.has('pageNum'), false);
    return reply(broken ? [{ ...positions[0], PKSB: '1' }] : positions);
  } });
  const value = session(EasCampus.WEIHAI);
  const [building] = await client.buildings(value);
  const [classroom] = await client.classrooms(value, currentTerm(), building, 7);
  assert.equal(classroom.capacity, 30);
  assert.equal(classroom.occupied.length, 2);
  broken = true;
  await assert.rejects(client.classrooms(value, currentTerm(), building, 7));
});

test('Benbu grad raises BenbuGcourseBridgeNeededError on VPN verify bounce and detects /to-welcome no-auth & stale yjsgl terms', async () => {
  assert.equal(isBenbuGcourseNoAuthPage(reply('<html>SORRY 您当前没有参与研究生教学工作</html>', 200)), true);
  assert.equal(isBenbuGcourseNoAuthPage(reply('', 302, origin + '/to-welcome?credential=ok')), false);
  assert.ok(Benbu.fallbackTerms().length === 3);

  const original = Client.doHttp;
  try {
    // 1. VPN verify bounce after failed silent renewal raises BenbuGcourseBridgeNeededError (triggers WebBridge)
    const bounceClient = new Benbu({
      request: async (_s, _cfg, endpoint) =>
        endpoint.includes('getXsJbxx') ? reply(profile) : reply('', 302, origin + '/sso?t=1'),
      tryRelogin: async () => false
    });
    Client.doHttp = async () => reply('', 302, 'https://ivpn.hit.edu.cn:443/controller/v1/public/verify?t=1');
    await assert.rejects(
      bounceClient.courses(session(EasCampus.BENBU), currentTerm()),
      err => err instanceof BenbuGcourseBridgeNeededError
    );

    // 2. Empty getSemester with dead yjsgl profile raises session expired instead of missing terms
    const expiredTermsClient = new Benbu({
      request: async (_s, _cfg, endpoint) => {
        if (endpoint.includes('getSemester')) return reply({ isSuccess: false, module: null });
        if (endpoint.includes('getXsJbxx')) return reply({ isSuccess: false, module: null });
        return reply('', 0);
      }
    });
    await assert.rejects(expiredTermsClient.terms(session(EasCampus.BENBU)), /教务会话已失效，请重新登录/);

    // 3. Non-VPN gcourse auth bounce (e.g. /to-welcome or gcourse login redirect) while yjsgl profile is still valid
    //    MUST raise BenbuGcourseBridgeNeededError instead of falsely expiring the valid yjsgl session!
    const validYjsglBounce = new Benbu({
      request: async (_s, _cfg, endpoint) =>
        endpoint.includes('getXsJbxx') ? reply(profile) : reply('', 302, origin + '/to-welcome?credential=ok'),
      tryRelogin: async () => false
    });
    Client.doHttp = async () => reply('<html>SORRY 您当前没有参与研究生教学工作</html>', 200);
    await assert.rejects(
      validYjsglBounce.courses(session(EasCampus.BENBU), currentTerm()),
      err => err instanceof BenbuGcourseBridgeNeededError
    );
  } finally {
    Client.doHttp = original;
  }
});

test('Benbu grad timetable parser handles real-world HIT graduate cells without false invalidTimetable errors', () => {
  const realRows = [
    {
      JCMC: '第1-2节<br>08:00-09:45',
      MON: '【学位】高等结构动力学◇张老师◇[第1-12周]正心楼[一区]212◇[1-2节]<br>备注：第一周在格物楼',
      TUES: '非线性振动[双语]◇陈老师[1-4]节<br>非线性振动[双语]◇陈老师[1-8周(单)]格物504[1-4节]',
      WED: '数理方程◇王老师<br>[1-16]周正心301',
      THUR: '工程伦理◇李老师[1-5周(单),6-10周(双)]正心212；赵老师[11-12周]正心305'
    },
    {
      JCMC: '3,4',
      TUES: '非线性振动[双语]◇陈老师[1-8周(单)]格物504[1-4节]'
    },
    {
      JCMC: '备注',
      MON: '体育健身课、学术与技术交流不占固定节次'
    }
  ];
  const parsed = Benbu.parseTimetable(JSON.stringify(realRows));
  assert.equal(parsed.length, 5);
  assert.deepEqual(parsed.map(c => [c.name, c.dayOfWeek, c.beginSection, c.sectionCount, c.weekNumbers, c.teacher, c.classroom]), [
    ['高等结构动力学', 1, 1, 2, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12], '张老师', '正心楼[一区]212'],
    ['非线性振动[双语]', 2, 1, 4, [1, 3, 5, 7], '陈老师', '格物504'],
    ['数理方程', 3, 1, 2, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16], '王老师', '正心301'],
    ['工程伦理', 4, 1, 2, [1, 3, 5, 6, 8, 10], '李老师', '正心212'],
    ['工程伦理', 4, 1, 2, [11, 12], '赵老师', '正心305']
  ]);
  // Array with zero recognizable period rows must still be rejected
  assert.throws(() => Benbu.parseTimetable(JSON.stringify([{ foo: 'bar' }])), /无法识别/);
});

test('Benbu grad allTermsOption shows all published grades across terms and ScoreData tolerates unit suffixes', async () => {
  const { parseLegacyScores } = load('feature/eas/data/ScoreData.ets');
  const html = `
    <table>
      <tr><th>课程名称</th><th>学分(分)</th><th>成绩学期</th><th>课程成绩(分)</th></tr>
      <tr><td>研究生实用英语</td><td>2</td><td>2026秋季</td><td>免修</td></tr>
      <tr><td>高等结构动力学</td><td>3</td><td>2026春季</td><td>93</td></tr>
      <tr><td>体育健身课</td><td>1</td><td></td><td></td></tr>
    </table>`;
  const allTerm = Benbu.allTermsOption();
  assert.equal(allTerm.name, '全部学期');
  assert.equal(Benbu.isAllTermsOption(allTerm), true);
  const rawItems = parseLegacyScores(html, allTerm, false);
  assert.equal(rawItems.length, 3);
  const filtered = Benbu.filterScoresForTerm(rawItems, allTerm);
  assert.equal(filtered.includesAllTerms, true);
  assert.deepEqual(filtered.items.map(i => [i.courseName, i.finalScoresText]), [
    ['研究生实用英语', '免修'],
    ['高等结构动力学', '93']
  ]);
});

test('calendar seasons belong to just one academic year; full and compact school codes keep their year', () => {
  for (const [season,termCode] of [['春','2'],['夏','3'],['冬','4']]) {
    const old = Object.assign(currentTerm(),{yearCode:'2025-2026',termCode});
    const next = Object.assign(currentTerm(),{yearCode:'2026-2027',termCode});
    const parsed = Benbu.gradeTerm('2026'+season+'季');
    assert.equal(Benbu.matchesTerm(parsed,old),true);
    assert.equal(Benbu.matchesTerm(parsed,next),false);
    assert.equal(Benbu.matchesTerm(Benbu.gradeTerm('2025'+season+'季'),old),false);
    assert.equal(Benbu.matchesTerm(Benbu.gradeTerm('2026-2027'+season+'季'),next),true);
    assert.equal(Benbu.matchesTerm('2026'+termCode,old),false);
  }
});

test('a mixed timetable cannot silently drop a period conflict; notes stay ignorable',()=>{
  const good={JCMC:monday.JCMC,TUES:monday.TUES};
  const bad={JCMC:'1,2',MON:monday.MON};
  assert.throws(()=>Benbu.parseTimetable(JSON.stringify([bad,good])),/无法识别/);
  assert.equal(Benbu.parseTimetable(JSON.stringify([good,{JCMC:'1,2',MON:'备注：非课程说明'}])).length,1);
});

test('graduate bridge rejects another portal identity or missing session',async()=>{
  const original=Benbu.verifyLogin;
  const s=session(EasCampus.BENBU);s.stuId='studentA';
  const cookies=new Map([['JSESSIONID','fixture']]);
  try{
    Benbu.verifyLogin=async()=>reply({isSuccess:true,module:{data:{XH:'studentB'}}});
    assert.equal(await Benbu.verifiedWebStudent(s,cookies),'');
    s.stuId='studentB';
    assert.equal(await Benbu.verifiedWebStudent(s,cookies),'studentB');
    assert.equal(await Benbu.verifiedWebStudent(s,new Map()),'');
  }finally{Benbu.verifyLogin=original;}
});

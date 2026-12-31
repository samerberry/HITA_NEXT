const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { test } = require('node:test');
const { webcrypto } = require('node:crypto');
const vm = require('node:vm');
const ts = require('typescript');

const base = path.resolve(__dirname, '../entry/src/main');
const read = file => fs.readFileSync(path.join(base, file), 'utf8');
const script = read('resources/rawfile/finance-query.js');
const services = {};
const code = ts.transpileModule(read('ets/feature/finance/FinanceServices.ets'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const EasCampus = { SHENZHEN: 'SHENZHEN', BENBU: 'BENBU', WEIHAI: 'WEIHAI' };
new Function('require', 'exports', code)(id => id.endsWith('EasSession') ? { EasCampus } :
  { WEIHAI_CARD_LOGIN: 'https://example.test/' }, services);
const { FINANCE_VPN, TUITION_DIRECT, TUITION_VPN, acceptsFinancePage, financeSections, financeReply } = services;

test('four services have distinct destinations and the requested entry order', () => {
  const home = read('ets/pages/Home.ets');
  assert.match(home, /moreSectionTitle\('校园生活'\)[\s\S]*?title: '校园卡'[\s\S]*?title: '财务查询'[\s\S]*?pages\/FinancePage[\s\S]*?title: '图书馆'/);
  assert.match(home, /title: '办事查'[\s\S]*?title: '校长信箱'[\s\S]*?pages\/PresidentMailboxPage[\s\S]*?title: '备份与恢复'/);
  assert.doesNotMatch(home, /title: '(场地借用|教学评价)'/);
  assert.match(read('ets/pages/ScorePage.ets'), /label: '教学评价'[\s\S]*?label: '刷新'/);
  const routes = JSON.parse(read('resources/base/profile/main_pages.json')).src;
  for (const item of ['VenueBorrowing', 'Finance', 'PresidentMailbox', 'TeachingEvaluation']) {
    assert.equal(routes.filter(route => route === 'pages/' + item + 'Page').length, 1);
  }
  for (const item of ['CampusContacts', 'Finance', 'PresidentMailbox', 'TeachingEvaluation', 'VenueBorrowing']) {
    const screen = read('ets/pages/' + item + 'Page.ets');
    assert.doesNotMatch(screen, /labels:\s*(?:\['深圳', '本部', '威海'\]|CONTACT_LABELS)|this\.(?:change|switch)Campus\(/);
    assert.match(screen, /\['campus'\]|loadPreferred\(|params\.campus/);
  }
});

test('financial links follow the campus and only the two intended Shenzhen pages run a reader', () => {
  const list = campus => financeSections(campus).flatMap(section => section.items);
  assert.deepEqual(list('SHENZHEN').map(row => row.kind).filter(Boolean),
    ['tuition', 'active', 'history', 'failed', 'loans', 'projects']);
  for (const campus of ['BENBU', 'WEIHAI']) {
    assert.ok(list(campus).length >= 2);
    assert.ok(list(campus).every(row => !row.kind && row.url.startsWith('https://') && !row.url.includes('hitsz')));
  }
  assert.ok(acceptsFinancePage(TUITION_DIRECT + '?ticket=example', 'tuition'));
  assert.ok(acceptsFinancePage(TUITION_VPN + '/payList?stuId=test', 'tuition'));
  assert.ok(acceptsFinancePage(FINANCE_VPN, 'loans'));
  for (const url of ['https://ids.hit.edu.cn/authserver/login', TUITION_DIRECT, FINANCE_VPN + '.bad',
    FINANCE_VPN.replace('.cn/', '.cn.example.org/'), FINANCE_VPN.replace('https:', 'http:')]) {
    assert.equal(acceptsFinancePage(url, 'history'), false);
  }
  assert.equal(acceptsFinancePage(FINANCE_VPN, ''), false);
  assert.equal(financeReply(JSON.stringify('data:{"rows":[]}')), 'data:{"rows":[]}');
  assert.equal(financeReply('waiting'), 'waiting');
});

// Run the packaged same-origin reader against fixtures. No platform connection, login or payment is made.
async function fixture(url, kind, html, replies, page = 1) {
  const requests = [];
  const context = {
    location: new URL(url), window: {}, document: { documentElement: { outerHTML: html }, cookie: '' },
    TextEncoder, URL, setTimeout, clearTimeout, AbortController, crypto: webcrypto, btoa,
    async fetch(target, opts) {
      requests.push({ target: new URL(target), opts });
      const reply = replies.shift();
      if (!reply) throw new Error('Unexpected request');
      const status = reply.status || 200;
      return { ok: status === 200, status, url: target, text: async () => reply.body };
    }
  };
  const run = vm.runInNewContext(script, context);
  let result = run(1, kind, page, 60, 2025);
  assert.ok(requests.every(r => r.target.origin === context.location.origin));
  if (result === 'waiting') {
    await new Promise(resolve => setImmediate(resolve));
    result = run(1, kind, page, 60, 2025);
  }
  assert.ok(requests.every(r => r.opts.credentials === 'same-origin' && r.opts.mode === 'same-origin'));
  assert.ok(requests.every(r => r.target.origin === context.location.origin));
  assert.equal(context.window.__hitaFinance, undefined);
  return { result, requests };
}

test('tuition reads the account linked by the school, without falling back to a supplied student number', async () => {
  for (const address of [TUITION_DIRECT, TUITION_VPN]) {
    const ok = await fixture(address, 'tuition', '<a href="payList?stuId=Example123">', [{ body: '<span>缴费查询</span>' }]);
    assert.equal(ok.requests.length, 1);
    assert.equal(ok.requests[0].target.pathname, '/hgdrcm/a/casStu/payList');
    assert.equal(ok.requests[0].target.search, '?stuId=Example123');
    assert.equal(ok.result, 'data:<span>缴费查询</span>');
    assert.equal((await fixture(address, 'tuition', 'casLoginForm', [])).result, 'login');
    assert.equal((await fixture(address, 'tuition', 'payList?stuId=alice', [{ status: 403 }])).result, 'denied');
  }
  assert.deepEqual((await fixture('https://example.org/', 'tuition', 'cas_stu_id=abc', [])).requests, []);
});

test('finance isolates the two subsystems and only sends read queries from the authorized page', async () => {
  const html = '<div id="sys_abc">Example</div>';
  const grid = '{"records":0,"rows":[]}';
  for (const kind of ['active', 'history', 'failed', 'loans', 'projects']) {
    const project = ['loans', 'projects'].includes(kind) ? 'WF_CWBS' : 'WF_YB6';
    const ok = await fixture(FINANCE_VPN, kind, html, [{ body: html }, { body: grid }], 2);
    assert.equal(ok.requests.length, 2);
    assert.equal(ok.requests[0].target.pathname, '/' + project + '/main2.jsp');
    assert.equal(ok.requests[1].target.pathname, '/' + project + '/commonQuery_doQuery.action');
    assert.equal(ok.requests[1].opts.method, 'POST');
    assert.ok(!ok.requests[1].opts.body.includes('Example'));
    assert.equal(ok.result, 'data:' + grid);
  }
  const mismatch = await fixture(FINANCE_VPN, 'active', html, [{ body: html.replace('Example', 'Other') }]);
  assert.equal(mismatch.result, 'mismatch');
  assert.equal(mismatch.requests.length, 1);
  assert.equal((await fixture(FINANCE_VPN, 'active', html, [{ status: 401 }])).result, 'expired');
  assert.equal((await fixture(FINANCE_VPN, 'active', html, [{ status: 403 }])).result, 'denied');
  assert.equal((await fixture(FINANCE_VPN, 'bogus', html, [])).requests.length, 0);
  assert.equal((await fixture(TUITION_DIRECT, 'loans', html, [])).requests.length, 0);
});

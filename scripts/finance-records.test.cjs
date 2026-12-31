const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const source = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/feature/finance/FinanceRecords.ets'), 'utf8');
const js = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const api = {};
new Function('exports', js)(api);
const { parseTuition, parseFinanceGrid } = api;
const fields = record => Object.fromEntries(record.details.map(f => [f.label, f.value]));
const grid = (...rows) => JSON.stringify({ total: 1, page: 1, records: rows.length, rows });
const fee = (label, value) => '<label class="weui-form-preview__label">' + label + '</label>' +
  '<span class="weui-form-preview__value">' + value + '</span>';

test('tuition keeps separate payments, original amount text and the actual payment date and status', () => {
  const html = '<form id="stu_form_pay"><div class="weui-form-preview">' +
    '<label class="weui-form-preview__label">缴费金额</label><em class="weui-form-preview__value">&yen;1,234.00</em>' +
    fee('项目', '学&#x8d39;') + fee('缴费年度', '2031年') + fee('缴费日期', '2031-09-02') +
    '<div class="weui-form-preview__ft"><a onclick="show(\'payForm\', \'mock-01\')">已缴费（查看）</a></div></div>' +
    "<div class='card weui-form-preview shadow'>" + fee('应缴金额：', '700.00 元') +
    fee('项目', '住宿费') + fee('项目', '重复行') + fee('缴费日期', '&nbsp;') +
    "<div class='weui-form-preview__ft'>未缴费</div></div></form>";
  const result = parseTuition(html);
  assert.deepEqual(result.map(r => [r.id, r.title, r.amount, r.date, r.status]), [
    ['mock-01', '学费', '¥1,234.00', '2031-09-02', '已缴费（查看）'],
    ['record-1', '住宿费', '700.00 元', '', '未缴费']
  ]);
  assert.deepEqual(fields(result[0]), { 缴费年度: '2031年' });
  const free = parseTuition('<div class="weui-form-preview">' + fee('金额', '￥0') + '</div>')[0];
  assert.equal(free.amount, '￥0');
  assert.equal(free.status, '未知');
});

test('only a real empty tuition page returns an empty list', () => {
  const empty = '<html><title>缴费查询</title><div>暂无缴费记录</div></html>';
  assert.deepEqual(parseTuition(empty), []);
  assert.deepEqual(parseTuition('<form name="stu_form_pay"><p>无数据</p></form>'), []);
  for (const html of ['', '<div>无数据</div>', '<title>缴费查询</title>', '<div id="stu_form_pay">系统异常</div>',
    '<input type="password">' + empty, '<script>location.href="/authserver/login"</script>' + empty,
    '<div class="weui-form-preview">' + fee('项目', '住宿费') + '</div>',
    '<div class="weui-form-preview">' + fee('金额', '待确认') + '</div>']) {
    assert.throws(() => parseTuition(html));
  }
});

test('active reimbursement uses the process note, preserves the underlying status and ignores unrelated cells', () => {
  const raw = "\uFEFF{total:1,page:1,records:'1',rows:[{id:'act1',cell:['T-01','差旅','P07','2031-03-02'," +
    "'试验&amp;出差','¥7,890.0','已预约','未展示字段','2031-03-05','10:00-11:30','窗口甲','已打印'," +
    "null,undefined,'普通','L-77',NaN,Infinity,0,0,0,0,'等待&#25910;单',],},],}";
  const [record] = parseFinanceGrid(raw, 'active');
  assert.deepEqual([record.id, record.title, record.amount, record.date, record.status],
    ['act1', '试验&出差', '¥7890.00', '2031-03-02', '等待收单']);
  assert.deepEqual(fields(record), { 报销单号: 'T-01', 当前状态: '已预约', 业务大类: '差旅',
    业务类型: '普通', 经费项目号: 'P07', 流水号: 'L-77', 预约日期: '2031-03-05',
    预约时段: '10:00-11:30', 投递窗口: '窗口甲', 打印标识: '已打印' });
  assert.doesNotMatch(JSON.stringify(record), /未展示字段/);
});

test('historical cells keep embedded delimiters, escaped quotes and literal backslashes', () => {
  const raw = "{rows:[{id:17,cell:['T-02','P08','2030-11-07',null,'已入账'," +
    "'A\\'B \"{rows:[,]}\"\tC:\\docs\\稿件\\u7eb8','2030-12-01','V-31',115.5,'办公',null,undefined," +
    "'L-02','一般',null,null,'2030',],},],}";
  const [record] = parseFinanceGrid(raw, 'history');
  assert.deepEqual([record.id, record.title, record.amount, record.date, record.status],
    ['17', 'A\'B "{rows:[,]}" C:\\docs\\稿件纸', '¥115.50', '2030-11-07', '已入账']);
  assert.deepEqual(fields(record), { 报销单号: 'T-02', 业务大类: '办公', 业务类型: '一般',
    经费项目号: 'P08', 流水号: 'L-02', 入账日期: '2030-12-01', 财务凭证号: 'V-31', 会计年度: '2030' });
});

test('failed payments retain their own reason and payment date, without merging equal request numbers', () => {
  const rows = parseFinanceGrid(grid(
    { cell: ['F01', '2030-12-03', '', '', '12', '已退回', '退票原因甲'] },
    { cell: ['F01', '2030-12-04', '', '', '8.01', '', '退票原因乙'] }
  ), 'failed');
  assert.notEqual(rows[0].id, rows[1].id);
  assert.deepEqual(rows.map(row => [row.title, row.amount, row.date, row.status, fields(row).预约单号]), [
    ['退票原因甲', '¥12.00', '2030-12-03', '已退回', 'F01'],
    ['退票原因乙', '¥8.01', '2030-12-04', '支付失败', 'F01']
  ]);
});

test('loans use the supplied remaining balance including an explicit zero', () => {
  const [open, closed] = parseFinanceGrid(grid(
    { cell: ['2031-04-02', '购置试验用品', 'P09', 'R05', '1100', '600', '500.00'] },
    { cell: ['2031-04-04', '', 'P10', 'R06', 900, 900, 0] }
  ), 'loans');
  assert.deepEqual([open.title, open.date, open.amount, open.status], ['购置试验用品', '2031-04-02', '¥500.00', '待核销余额']);
  assert.deepEqual(fields(open), { 经费项目号: 'P09', 核销单号: 'R05', 初始借款额: '¥1100.00', 已核销金额: '¥600.00' });
  assert.deepEqual([closed.amount, closed.status], ['¥0.00', '已核销']);
});

test('projects keep budget, available balance and frozen amount distinct without floating point conversion', () => {
  const [row] = parseFinanceGrid(grid({ cell: ['P11', '样例课题', '', '虚构单位', '9007199254740993.55',
    '￥2,002.60', '500.0000', '2031-12-31'] }), 'projects');
  assert.deepEqual([row.title, row.amount, row.date, row.status], ['样例课题', '¥2002.60', '2031-12-31', '可用余额']);
  assert.deepEqual(fields(row), { 项目代码: 'P11', 所属部门: '虚构单位', 项目总额: '¥9007199254740993.55', 在途冻结: '¥500.00' });
});

test('invalid grids, incomplete rows and executable expressions cannot masquerade as empty results', () => {
  assert.deepEqual(parseFinanceGrid('{total:0,records:"0",page:1,rows:[]}', 'history'), []);
  assert.deepEqual(parseFinanceGrid('{rows:[],}', 'failed'), []);
  assert.throws(() => parseFinanceGrid('{rows:[]}', 'other'));
  const good = { cell: ['request', '差旅', '', '', '摘要', 18] };
  for (const raw of ['', '<title>登录</title>', '$$$SYS_ERROR$$$private-message', '[]', '{}', '{rows:null}',
    '{rows:[],errormsg:"private-message"}', '{rows:[],error:"private-message"}', '{rows:[],records:1}',
    '{rows:[,]}', '{rows:[{}]}', '{rows:[{cell:[]},]}', '{rows:[],note:someAction()}',
    '{rows:[]};someAction()', '{rows:[{cell:["missing]}]}', grid(good, { cell: ['bad'] }),
    grid({ cell: ['a', '', '', '', '', '1,2'] }), grid({ cell: ['a', '', '', '', '', null] })]) {
    assert.throws(() => parseFinanceGrid(raw, 'active'), error => !error.message.includes('private-message'));
  }
});

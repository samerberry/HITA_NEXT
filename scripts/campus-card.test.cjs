const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/portal/CampusCard.ets'), 'utf8');
const code = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const card = {};
new Function('require', 'exports', code)(() => ({}), card);

test('balance accepts a student ID or the matching 12-digit Shenzhen campus card number', () => {
  for (const [studentId, sno] of [
    ['2026000001', '2026000001'],
    ['2026000001', 332026000001],
    [' 123456789 ', ' 333123456789 '],
    ['012345678', '333012345678']
  ]) {
    const balance = card.parseCardBalance({ sno, cardbalance: '1050' }, studentId);
    assert.equal(balance.amount, '10.50');
  }
});

test('balance rejects a different account, an arbitrary prefix or an invalid card length', () => {
  for (const sno of ['2026000002', '332026000002', '992026000001', '3332026000001', '32026000001']) {
    assert.throws(() => card.parseCardBalance({ sno, cardbalance: 100 }, '2026000001'), /账号不一致/);
  }
  assert.throws(() => card.parseCardBalance({ sno: '333312345678', cardbalance: 100 }, '12345678'),
    /账号不一致/);
});

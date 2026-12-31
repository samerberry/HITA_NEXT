const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main');
const source = fs.readFileSync(path.join(root, 'ets/feature/contacts/ContactSearch.ets'), 'utf8');
const compiled = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const mod = { exports: {} };
new Function('require', 'module', 'exports', compiled)(require, mod, mod.exports);
const { searchContacts: search } = mod.exports;
const directories = ['harbin', 'shenzhen', 'weihai'].map(campus =>
  JSON.parse(fs.readFileSync(path.join(root, 'resources/rawfile/campus_contacts', campus + '.json'), 'utf8').trim()));
const [harbin, shenzhen, weihai] = directories;
const academic = shenzhen.departments.find(dept => dept.id === 'sz-due-jwc');
const studentCard = academic.entries.find(entry => entry.id === 'sz-due-jwc-lili');
const ids = rows => rows.map(row => row.id);

test('empty searches list departments and hotlines without expanding all staff', () => {
  for (const directory of directories) {
    const rows = search(directory, '  ');
    assert.deepEqual(ids(rows.hotlines), ids(directory.emergencyHotlines));
    assert.deepEqual(ids(rows.departments), ids(directory.departments));
    assert.deepEqual(rows.entries, []);
  }
  const filter = search(shenzhen, '', academic.category);
  assert.deepEqual(ids(filter.departments), ids(shenzhen.departments.filter(d => d.category === academic.category)));
  assert.deepEqual(filter.entries, []);
  assert.equal(search(shenzhen, '补办学生证', academic.category).entries[0], studentCard);
  const excluded = search(shenzhen, '补办学生证', 'financeAssets');
  assert.deepEqual([...excluded.hotlines, ...excluded.departments, ...excluded.entries], []);
});

test('every campus shortcut has a direct staff or service desk match, with no duplicate or cloned entries', () => {
  for (const directory of directories) {
    const before = JSON.stringify(directory);
    const entries = new Set(directory.departments.flatMap(dept => dept.entries));
    assert.ok(directory.quickScenarios.length > 0);
    for (const query of directory.quickScenarios) {
      const results = search(directory, query);
      assert.ok(results.entries.length > 0, directory.campus + ' ' + query);
      assert.ok(results.entries.every(row => entries.has(row)));
      for (const rows of [results.hotlines, results.departments, results.entries]) {
        assert.equal(new Set(ids(rows)).size, rows.length);
      }
    }
    assert.ok(JSON.stringify(directory) === before);
  }
});

test('service keywords and common aliases prefer the responsible counter, not every colleague', () => {
  const cases = [
    [harbin, '后勤报修', 'hit-hq-hotline'], [harbin, '档案证明', 'hit-dag-sunhonglie'],
    [harbin, '补办学生证', 'hit-uc-wangqian'], [harbin, '校园卡', 'hit-ca-hotline'],
    [shenzhen, '补办学生证', studentCard.id], [shenzhen, '请问学生证补办找谁？', studentCard.id],
    [shenzhen, '校园卡', 'sz-nic-24h'], [shenzhen, '宿舍报修', 'sz-ssd-xiaosimeng'],
    [shenzhen, '报销发票', 'sz-cws-zhangleihao'], [shenzhen, '档案', 'sz-dag-taochunyang'],
    [weihai, '水电暖报修', 'wh-hq-alarm24'], [weihai, '校园网一卡通', 'wh-nic-yinmengshi'],
    [weihai, '校园一卡通', 'wh-nic-yinmengshi'], [weihai, '医保报销', 'wh-hq-xuwenxia'],
    [weihai, '宿舍公寓', 'wh-hq-maofenghu']
  ];
  for (const [directory, query, id] of cases) {
    assert.equal(search(directory, query).entries[0]?.id, id, query);
  }
  assert.deepEqual(ids(search(shenzhen, '校园卡').entries), ['sz-nic-24h']);
  assert.deepEqual(ids(search(weihai, '水电暖报修').hotlines), ['wh-hotline-repair']);
  assert.ok(search(weihai, '图书馆').entries.every(row => row.id.startsWith('wh-lib-')));
});

test('name, teacher suffix, full pinyin and initials respect the original person and department', () => {
  for (const query of [studentCard.person, studentCard.person + '老师', 'Li Li', 'ＬＬ']) {
    assert.equal(search(shenzhen, query).entries[0], studentCard);
  }
  const family = search(shenzhen, '李老师').entries;
  assert.ok(family.includes(studentCard));
  assert.ok(family.every(entry => entry.person.startsWith('李')));
  assert.equal(search(shenzhen, 'JwC').departments[0], academic);
  assert.equal(search(shenzhen, academic.pinyin).departments[0], academic);
});

test('formatted phones, local and international forms, office and email match actual directory records', () => {
  const [area, local] = studentCard.phones[0].split('-');
  for (const query of [area + local, local, '（' + area + '） ' + local, '+86 ' + area.slice(1) + '-' + local]) {
    assert.ok(search(shenzhen, query).entries.includes(studentCard));
  }
  assert.equal(search(shenzhen, 'Ｈ－５１１ 室').entries[0], studentCard);
  const withMail = academic.entries.find(entry => entry.email);
  assert.ok(search(shenzhen, withMail.email.toUpperCase()).entries.includes(withMail));
  const hotline = shenzhen.emergencyHotlines.find(row => row.options.length);
  const option = hotline.options.find(row => row.phone && row.phone !== hotline.phone);
  assert.ok(search(shenzhen, option.phone).hotlines.includes(hotline));
  assert.ok(search(shenzhen, option.title).hotlines.includes(hotline));
});

test('unmatched terms, blank punctuation and one-letter prefixes do not return the directory', () => {
  for (const query of ['无此关键字', '---', 'h', 'not-a-user@example.com', '不存在老师']) {
    const result = search(shenzhen, query);
    assert.deepEqual([...result.hotlines, ...result.departments, ...result.entries], []);
  }
});

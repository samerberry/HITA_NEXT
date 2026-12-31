const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');

const directory = path.resolve(__dirname, '../entry/src/main/resources/rawfile/campus_contacts');
// Aggregate counts from HIT-A/HITA-Aura eeb081a1. Never include personal details in test output.
const expected = {
  harbin: {
    departments: 24, entries: 213, people: 179, phones: 258, emails: 111,
    scenarios: '报警求助 后勤报修 校医院急诊 成绩单 选课排课 校园网 心理咨询 师生服务中心 报销 档案证明 图书馆 计算机'
  },
  shenzhen: {
    departments: 27, entries: 303, people: 286, phones: 222, emails: 167,
    scenarios: '补办学生证 选课排课 成绩单 转专业 宿舍报修 校园网 报销发票 医保体检 心理咨询 图书馆 门禁 档案'
  },
  weihai: {
    departments: 17, entries: 126, people: 110, phones: 142, emails: 45,
    scenarios: '报警值班 水电暖报修 校园网一卡通 本科教务 研究生 心理咨询 医保报销 宿舍公寓 财务报销 图书馆 出国交流 计算机'
  }
};

function fields(row, strings, lists = '') {
  for (const field of strings.split(' ')) {
    assert.equal(typeof row[field], 'string', `Expected string in ${field}`);
  }
  for (const field of lists.split(' ').filter(Boolean)) {
    assert.ok(Array.isArray(row[field]) && row[field].every(v => typeof v === 'string' && v.trim()),
      `Expected nonblank string array in ${field}`);
  }
  assert.ok(!('symbol' in row || 'tint' in row), 'iOS-only metadata');
}

function checkIndex(row, source) {
  const length = Array.from(source.replaceAll('/', '')).length;
  assert.equal(row.initials.length, length);
  assert.ok(/^[a-z]*$/.test(row.initials) && /^[a-z]*$/.test(row.pinyin));
  assert.equal(Boolean(row.pinyin), Boolean(length));
  assert.ok(row.pinyin.startsWith(row.initials.slice(0, 1)));
  if (source.startsWith('单')) assert.ok(row.pinyin.startsWith('shan'));
}

for (const [campus, counts] of Object.entries(expected)) {
  test(`办事查 ${campus} retains its directory, search fields and hotline actions`, () => {
    const bytes = fs.readFileSync(path.join(directory, campus + '.json'));
    const text = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
    assert.ok(!text.includes('\uFFFD'));
    const data = JSON.parse(text);
    fields(data, 'campus campusTitle areaCode switchboard address postalCode directoryURL updatedAt', 'quickScenarios');
    assert.equal(data.campus, campus);
    assert.deepEqual(data.quickScenarios, counts.scenarios.split(' '));
    assert.equal(data.departments.length, counts.departments);
    assert.equal(data.emergencyHotlines.length, 6);

    const ids = new Set();
    function checkId(row) {
      assert.ok(row.id.trim() && !ids.has(row.id.trim()), 'Missing or duplicate id');
      ids.add(row.id.trim());
    }
    for (const dept of data.departments) {
      fields(dept, 'id name shortName category summary officeLocation mainPhone email sourceURL accessNote pinyin initials',
        'keywords');
      checkId(dept);
      assert.ok(dept.name && dept.shortName && dept.entries.length);
      checkIndex(dept, dept.shortName);
      if ('externalAction' in dept) fields(dept.externalAction, 'title subtitle url');
      for (const entry of dept.entries) {
        fields(entry, 'id unit person role duties email officeLocation pinyin initials', 'phones keywords');
        checkId(entry);
        checkIndex(entry, entry.person);
      }
    }
    const entries = data.departments.flatMap(d => d.entries);
    assert.equal(entries.length, counts.entries);
    assert.equal(entries.filter(e => e.person).length, counts.people);
    assert.equal(entries.flatMap(e => e.phones).length, counts.phones);
    assert.equal(entries.filter(e => e.email).length, counts.emails);

    for (const hotline of data.emergencyHotlines) {
      fields(hotline, 'id title subtitle phone badge officeLocation sourceURL departmentID');
      checkId(hotline);
      assert.ok(hotline.title && hotline.phone && Array.isArray(hotline.options));
      if (hotline.departmentID) assert.ok(data.departments.some(d => d.id === hotline.departmentID));
      for (const option of hotline.options) {
        fields(option, 'id title subtitle phone externalURL');
        checkId(option);
        assert.ok(option.title && (option.phone || option.externalURL));
      }
    }
    const choices = data.emergencyHotlines.filter(h => h.options.length);
    assert.equal(choices.length, campus === 'shenzhen' ? 1 : 0);
    if (campus === 'shenzhen') {
      const network = choices[0];
      const dept = data.departments.find(d => d.id === network.departmentID);
      assert.ok(dept.externalAction.url);
      assert.equal(network.options.filter(o => o.phone).length, 8);
      assert.equal(network.options.filter(o => !o.phone && o.externalURL).length, 1);
      assert.equal(network.options.length, 9);
    }
  });
}

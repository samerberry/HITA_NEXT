const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main');
const fixtures = file => fs.readFileSync(path.join(root, 'resources/rawfile', file));
function compile(file, modules = {}) {
  const source = fs.readFileSync(path.join(root, 'ets/feature', file + '.ets'), 'utf8');
  const { outputText } = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  const api = {};
  new Function('require', 'exports', outputText)(name => modules[name] ?? require(name), api);
  return api;
}

const session = compile('eas/EasSession');
const { BENBU, WEIHAI, SHENZHEN } = session.EasCampus;
const decoder = { util: { TextDecoder: { create: encoding => ({
  decodeToString: bytes => new TextDecoder(encoding, { fatal: true }).decode(bytes)
}) } } };
const directory = compile('contacts/CampusDirectory', { '../eas/EasSession': session, '@kit.ArkTS': decoder });
const search = compile('contacts/ContactSearch', { './CampusDirectory': directory });

function setup(campus, read = fixtures) {
  const state = { campus, reads: [] };
  const context = { resourceManager: { async getRawFileContent(file) {
    state.reads.push(file);
    return read(file, state);
  } } };
  const store = {
    async init(actual) { assert.equal(actual, context); },
    async loadPreferred() { return state.campus && { campus: state.campus, loginExpired: true }; }
  };
  const { ContactAssistant } = compile('assistant/ContactAssistant', {
    '@kit.ArkTS': decoder, '../contacts/CampusDirectory': directory, '../contacts/ContactSearch': search,
    '../eas/EasSessionStore': { EasSessionStore: { getInstance: () => store } }
  });
  return { state, query: (keyword, params = {}) =>
    ContactAssistant.query(context, { action: 'contacts', keyword, ...params }) };
}

test('contact queries use the preferred campus even when expired, default to Shenzhen and ignore overrides', async () => {
  const { state, query } = setup();
  for (const [campus, resource, label, prefix, keyword] of [
    [undefined, 'shenzhen', '深圳', '0755-', '补办学生证'],
    [WEIHAI, 'weihai', '威海', '0631-', '水电暖报修'],
    [BENBU, 'harbin', '本部', '0451-', '校园卡']
  ]) {
    state.campus = campus;
    const reply = await query(keyword, { campus: '../../other' });
    assert.equal(reply.status, 'ok');
    assert.equal(reply.campus, label);
    assert.equal(state.reads.at(-1), 'campus_contacts/' + resource + '.json');
    assert.ok(reply.records[0].phones.some(phone => phone.startsWith(prefix)));
    assert.match(reply.updatedAt, /^\d{4}-\d{2}-\d{2}$/);
    assert.match((await query('校区总机')).records[0].phones[0], /^0\d{3}-\d{7,8}$/);
  }
});

test('an explicit service is required, with bounded pagination and no bulk or reverse searches', async () => {
  const { state, query } = setup();
  for (const keyword of [undefined, null, 12345, ' ', '---', '*', '全部', '联系人', '老师', '某老师',
    '请问电话是多少？', '帮我查教的电话', '请问全部电话', '请查所有的联系方式', '通讯录电话',
    '在哪办？', '请问去哪儿办理？', '联系人在哪里', '全部去哪办',
    '只查联系人电话，不要打开页面', '请问某老师的电话', '请查１２３４５６７电话', '请问12 34 567的电话',
    '请查test@example.edu的电话', '请问' + '上'.repeat(116) + '的电话',
    '13800000000', 'test@example.edu', '上'.repeat(121)]) {
    assert.equal((await query(keyword)).status, 'invalid_params', String(keyword));
  }
  for (const params of [{ action: 'rooms' }, { limit: 51 }, { limit: 0 }, { limit: true }, { limit: 1.1 },
    { offset: -1 }, { offset: '1e2' }, { offset: 1000001 }]) {
    assert.equal((await query('图书馆', params)).status, 'invalid_params');
  }
  assert.equal(state.reads.length, 0);
});

test('verbatim office questions fall back to the specific service only on a miss', async () => {
  const { query } = setup(SHENZHEN);
  for (const [topic, questions] of [
    ['教务处', ['教务处电话', '教务处电话是多少？', '请问教务处的办公电话是多少？']],
    ['补办学生证', ['补办学生证去哪儿', '补办学生证去哪里办？请查办事窗口和办公电话。', '补办学生证找谁？帮我查办公电话']],
    ['校区总机', ['校区总机电话', '只查校区总机电话，不要打开页面']]
  ]) {
    const expected = await query(topic);
    assert.ok(expected.records[0].phones.length);
    for (const question of questions) assert.deepEqual(await query(question), expected, question);
  }
  assert.equal((await query('不存在的教务处电话是多少？')).total, 0);
});

test('location questions match the same service within the current campus only', async () => {
  for (const campus of [SHENZHEN, BENBU, WEIHAI]) {
    const { query } = setup(campus);
    const expected = await query('补办学生证');
    if (campus !== WEIHAI) assert.ok(expected.total > 0);
    for (const question of ['补办学生证在哪办', '学生证补办在哪儿？', '学生证补办去哪', '请问补办学生证在哪里办理？']) {
      assert.deepEqual(await query(question), expected, campus + ' ' + question);
    }
  }
});

test('a directory label ending in 电话 wins over the shorter topic, including on empty pages', async () => {
  const { query } = setup(SHENZHEN, file => {
    const data = JSON.parse(fixtures(file));
    data.emergencyHotlines = ['示例话务电话', '示例话务'].map(title => ({
      ...data.emergencyHotlines[0], title, options: []
    }));
    return Buffer.from(JSON.stringify(data));
  });
  const full = await query('示例话务电话');
  assert.equal(full.total, 1);
  assert.equal(full.records[0].unit, '示例话务电话');
  assert.ok((await query('示例话务')).total > full.total);
  assert.equal((await query('示例话务电话', { offset: 1 })).returned, 0);
});

test('uses the local ranking, handles empty pages, and paginates distinct service records', async () => {
  const { query } = setup(SHENZHEN);
  const all = await query('图书馆', { limit: 50 });
  assert.ok(all.total > 1);
  assert.equal(all.total, new Set(all.records.map(row => JSON.stringify(row))).size);
  const first = await query('图书馆', { limit: '1' });
  assert.equal(first.returned, 1);
  assert.equal(first.hasMore, true);
  assert.equal(first.nextOffset, 1);
  const rest = await query('图书馆', { offset: String(first.nextOffset), limit: 50 });
  assert.deepEqual(first.records.concat(rest.records), all.records);
  assert.equal(rest.nextOffset, -1);
  for (const reply of [await query('图书馆', { offset: all.total }), await query('不存在的办事事项')]) {
    assert.equal(reply.status, 'ok');
    assert.equal(reply.returned, 0);
    assert.deepEqual(reply.records, []);
    assert.equal(reply.hasMore, false);
    assert.equal(reply.nextOffset, -1);
  }
});

test('returns only public offices and landlines for every quick scenario on all campuses', async () => {
  for (const campus of [BENBU, SHENZHEN, WEIHAI]) {
    const index = directory.contactCampusIndex(campus);
    const source = JSON.parse(fixtures('campus_contacts/' + directory.CONTACT_CAMPUSES[index] + '.json'));
    const people = source.departments.flatMap(dept => dept.entries.map(e => e.person)).filter(Boolean);
    const { query } = setup(campus);
    for (const keyword of source.quickScenarios) {
      const result = await query(keyword, { limit: 50 });
      assert.ok(result.returned, keyword);
      assert.ok(!people.some(name => JSON.stringify(result.records).includes(name)), keyword);
      for (const row of result.records) {
        assert.deepEqual(Object.keys(row).sort(), ['department', 'duties', 'officeLocation', 'phones', 'unit']);
        assert.ok(row.phones.every(phone => /^0\d{3}-\d{7,8}$/.test(phone)));
        assert.doesNotMatch(JSON.stringify(row), /@|https?:|1\d{10}|老师/);
      }
    }
  }
});

test('staff identifiers, mobile numbers and embedded personal details never enter the result', async () => {
  const { query } = setup(SHENZHEN, file => {
    const data = JSON.parse(fixtures(file));
    const dept = data.departments[0];
    dept.entries = [{ ...dept.entries[0], person: '示例姓名', pinyin: 'dexyexample', initials: 'dexy',
      unit: '样例业务窗口', email: 'secret@example.org', duties: '示例姓名（138 0000 0000）',
      officeLocation: '示例办公室 secret@example.org', phones: ['13800000000', '0755-12345678'] }];
    return Buffer.from(JSON.stringify(data));
  });
  const result = await query('样例业务窗口');
  assert.equal(result.returned, 1);
  assert.deepEqual(result.records[0].phones, ['0755-12345678']);
  assert.doesNotMatch(JSON.stringify(result), /示例姓名|dexy|secret|138/);
  assert.deepEqual(await query('请问样例业务窗口电话是多少？'), result);
  for (const keyword of ['示例姓名', 'dexyexample', 'dexy', '示例姓名电话', '请问dexyexample电话是多少？']) {
    assert.equal((await query(keyword)).total, 0);
  }
});

test('failures and campus changes are not reported as no results and never echo internal errors', async () => {
  for (const read of [() => { throw new Error('secret'); }, () => Buffer.from('secret'),
    () => fixtures('campus_contacts/harbin.json'), (file, state) => { state.campus = WEIHAI; return fixtures(file); }]) {
    const result = await setup(SHENZHEN, read).query('图书馆');
    assert.equal(result.status, 'unavailable');
    assert.equal(result.records, undefined);
    assert.doesNotMatch(JSON.stringify(result), /secret/);
  }
});

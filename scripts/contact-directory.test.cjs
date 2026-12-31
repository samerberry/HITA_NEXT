const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main');
function compile(file) {
  const source = fs.readFileSync(path.join(root, 'ets/feature', file + '.ets'), 'utf8');
  const result = ts.transpileModule(source, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  return new Function('require', 'exports', result.outputText);
}

// Exercise the real session enum and directory. Each test starts with an empty source cache.
const session = {};
compile('eas/EasSession')(require, session);
const directory = compile('contacts/CampusDirectory');
function setup() {
  const modules = {
    '../eas/EasSession': session,
    '@kit.ArkTS': { util: { TextDecoder: { create: encoding => ({
      decodeToString: bytes => new TextDecoder(encoding, { fatal: true }).decode(bytes)
    }) } } }
  };
  const api = {};
  directory(name => modules[name], api);
  const reads = [];
  const resourceManager = {
    async getRawFileContent(file) {
      reads.push(file);
      return fs.readFileSync(path.join(root, 'resources/rawfile', file));
    }
  };
  const ui = { getHostContext: () => ({ resourceManager }) };
  return { ...api, ui, reads };
}

test('campus selection uses the session, reads UTF-8 rawfiles and caches the last campus', async () => {
  const { DirectorySource, CONTACT_CAMPUSES, CONTACT_LABELS, CONTACT_CATEGORIES, contactCampusIndex, ui, reads } = setup();
  const { SHENZHEN, BENBU, WEIHAI } = session.EasCampus;
  assert.equal(CONTACT_CAMPUSES[contactCampusIndex()], 'shenzhen');
  for (const [account, name, label] of [[SHENZHEN, 'shenzhen', '深圳'], [BENBU, 'harbin', '本部'], [WEIHAI, 'weihai', '威海']]) {
    const index = contactCampusIndex(account);
    assert.equal(CONTACT_CAMPUSES[index], name);
    assert.equal(CONTACT_LABELS[index], label);
    const data = await DirectorySource.read(ui, name);
    assert.equal(data.campus, name);
    assert.ok(data.campusTitle.includes(label));
    assert.deepEqual(new Set(data.departments.map(d => d.category)), new Set(CONTACT_CATEGORIES.map(c => c.key)));
    assert.ok(await DirectorySource.read(ui, name) === data);
  }
  assert.deepEqual(reads, ['campus_contacts/shenzhen.json', 'campus_contacts/harbin.json', 'campus_contacts/weihai.json']);
});

test('invalid campus and incomplete or mismatched resources cannot enter the cache', async () => {
  const { DirectorySource, ui, reads } = setup();
  await assert.rejects(DirectorySource.read(ui, '../harbin'), /未知校区/);
  assert.equal(reads.length, 0);
  await assert.rejects(DirectorySource.read({ getHostContext: () => undefined }, 'harbin'), /页面已关闭/);
  const valid = await DirectorySource.read(ui, 'harbin');
  for (const override of [{ campus: 'harbin' }, { quickScenarios: [] }, { emergencyHotlines: [] }, { departments: [] }]) {
    const raw = Buffer.from(JSON.stringify({ ...valid, campus: 'weihai', ...override }));
    const bad = { getHostContext: () => ({ resourceManager: { getRawFileContent: async () => raw } }) };
    await assert.rejects(DirectorySource.read(bad, 'weihai'), /校区通讯录不可用/);
  }
  assert.ok(await DirectorySource.read(ui, 'harbin') === valid);
  assert.equal((await DirectorySource.read(ui, 'weihai')).campus, 'weihai');
});

test('resolve switchboards, hotlines, offices and individual contacts only within the selected campus', async () => {
  const { DirectorySource, ContactCard, CONTACT_CAMPUSES, ui } = setup();
  const directories = await Promise.all(CONTACT_CAMPUSES.map(name => DirectorySource.read(ui, name)));
  for (const data of directories) {
    const card = id => ContactCard.resolve(data, id);
    const board = card('');
    assert.ok(board.name === data.campusTitle && board.office === data.address && board.source === data.directoryURL);
    assert.equal(board.caption, '校区总机');
    assert.ok(board.phones.length === 1 && board.phones[0] === data.switchboard);
    for (const line of data.emergencyHotlines) {
      const detail = card(line.id);
      assert.ok(detail.name === line.title && detail.description === line.subtitle && detail.source === line.sourceURL);
      assert.ok(detail.phones.length === 1 && detail.phones[0] === line.phone);
    }
    for (const dept of data.departments) {
      const office = card(dept.id);
      assert.ok(office.name === dept.name && office.email === dept.email && office.source === dept.sourceURL);
      assert.ok(office.entries === dept.entries && office.description === dept.accessNote);
      assert.ok(dept.mainPhone ? office.phones[0] === dept.mainPhone : !office.phones.length);
      for (const entry of dept.entries) {
        const person = card(entry.id);
        assert.ok(person.name === (entry.person || entry.unit || entry.role || '服务窗口'));
        assert.ok(person.department === dept && person.description === entry.duties && person.source === dept.sourceURL);
        assert.ok(person.email === entry.email && person.office === entry.officeLocation);
        assert.ok(person.phones.length === entry.phones.length && entry.phones.every((n, i) => n === person.phones[i]));
      }
    }
    const withMain = data.departments.find(d => d.mainPhone && d.entries.some(e => e.person && !e.phones.length));
    const noPhone = withMain.entries.find(e => e.person && !e.phones.length);
    assert.equal(card(noPhone.id).phones.length, 0, 'A department phone cannot substitute for a missing personal line');
    for (const other of directories.filter(d => d !== data)) {
      const dept = other.departments[0];
      for (const id of [other.emergencyHotlines[0].id, dept.id, dept.entries[0].id]) assert.ok(card(id) === undefined);
    }
    assert.ok(card('missing-id') === undefined);
  }
});

test('Shenzhen network support keeps its web actions separate from telephone options', async () => {
  const { DirectorySource, ContactCard, ui } = setup();
  const data = await DirectorySource.read(ui, 'shenzhen');
  const network = data.emergencyHotlines.find(h => h.options.length);
  const line = ContactCard.resolve(data, network.id);
  assert.equal(line.department.id, network.departmentID);
  assert.equal(line.options.filter(o => o.phone).length, 8);
  assert.equal(line.options.filter(o => !o.phone && o.externalURL).length, 1);
  assert.ok(!line.primaryPhones().includes(line.phones[0]));
  assert.equal(line.departmentPhone(), '');
  assert.equal(line.options.filter(o => o.phone === line.phones[0]).length, 1);
  const dept = ContactCard.resolve(data, network.departmentID);
  assert.equal(dept.options.length, 1);
  assert.ok(!dept.options[0].phone && dept.options[0].externalURL === line.department.externalAction.url);
});

test('headings fall back to unit and role, and notes do not repeat either', () => {
  const { entryHeading, entryNote } = setup();
  const entry = { person: '示例', unit: '服务科', role: '负责人' };
  assert.equal(entryNote(entry), '服务科 · 负责人');
  assert.equal(entryNote(entry, '服务科'), '服务科 · 负责人');
  assert.equal(entryNote({ ...entry, role: entry.unit }), '服务科');
  entry.person = '';
  assert.equal(entryHeading(entry), '服务科');
  assert.equal(entryNote(entry), '负责人');
  entry.unit = '';
  assert.equal(entryHeading(entry), '负责人');
  assert.equal(entryNote(entry), '');
  entry.role = '';
  assert.equal(entryHeading(entry), '服务窗口');
});

test('dialing accepts full numbers and rejects extensions, service commands and pasted URLs', async () => {
  const { contactNumber, DirectorySource, CONTACT_CAMPUSES, ui } = setup();
  assert.equal(contactNumber(' 0451-0000 0000 '), '045100000000');
  assert.equal(contactNumber('130 0000 0000'), '13000000000');
  for (const invalid of ['', '1234', '00000000', '0451-00000000转123', '*123#', '#31#13000000000',
    'tel:13000000000', '13000000000;12', '13000000000,12', '0000000000000']) {
    assert.equal(contactNumber(invalid), '');
  }
  for (const campus of CONTACT_CAMPUSES) {
    const data = await DirectorySource.read(ui, campus);
    const numbers = [data.switchboard,
      ...data.emergencyHotlines.flatMap(h => [h.phone, ...h.options.map(o => o.phone)]),
      ...data.departments.flatMap(d => [d.mainPhone, ...d.entries.flatMap(e => e.phones)])];
    assert.ok(numbers.filter(Boolean).every(n => contactNumber(n) === n.replace(/\D/g, '')));
  }
});

test('detail routes carry only campus, stable ID and origin, and report navigation failures', async () => {
  const { DirectorySource } = setup();
  const routes = [], notices = [];
  const ui = {
    getRouter: () => ({ pushUrl: async route => { routes.push(route); } }),
    getPromptAction: () => ({ showToast: toast => notices.push(toast.message) })
  };
  DirectorySource.open(ui, 'harbin');
  DirectorySource.open(ui, 'shenzhen', 'entry-id', true);
  assert.deepEqual(routes, [
    { url: 'pages/ContactDetailPage', params: { campus: 'harbin', id: '', fromDepartment: false } },
    { url: 'pages/ContactDetailPage', params: { campus: 'shenzhen', id: 'entry-id', fromDepartment: true } }
  ]);
  ui.getRouter = () => ({ pushUrl: async () => { throw new Error('unavailable'); } });
  DirectorySource.open(ui, 'weihai');
  await Promise.resolve();
  assert.equal(notices.length, 1);
});

test('More links to the directory between 常用入口 and 备份与恢复, with both routes registered', () => {
  const home = fs.readFileSync(path.join(root, 'ets/pages/Home.ets'), 'utf8');
  const start = home.indexOf("title: '常用入口'");
  const end = home.indexOf("title: '备份与恢复'", start);
  assert.ok(start >= 0 && end > start);
  const row = home.slice(start, end);
  assert.match(row, /title: '办事查'[\s\S]*?url: 'pages\/CampusContactsPage'/);
  assert.match(row, /campus:\s*this\.sessionInfo\?\.campus\s*\?\?\s*EasCampus\.SHENZHEN/);
  const pages = JSON.parse(fs.readFileSync(path.join(root, 'resources/base/profile/main_pages.json'), 'utf8')).src;
  for (const route of ['pages/CampusContactsPage', 'pages/ContactDetailPage']) {
    assert.equal(pages.filter(p => p === route).length, 1);
  }
});

// Exercise the page actions without making a real call or modifying a device's clipboard.
function page(name, dependencies) {
  const code = fs.readFileSync(path.join(root, 'ets/pages', name + '.ets'), 'utf8')
    .split('\n  @Builder')[0].replace(/^@(Entry|Component)\r?\n/gm, '')
    .replace(/@(State|StorageProp)(\([^)]*\))?\s*/g, '').replace('struct ' + name, 'export class ' + name) + '\n}';
  const js = ts.transpileModule(code, {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const api = {};
  new Function('require', 'exports', 'Scroller', 'Edge', js)(
    key => dependencies[key.split('/').pop()] ?? {}, api, class { scrollEdge() {} }, { Top: 0 });
  return new api[name]();
}

test('the preferred campus is used without a picker and late reads cannot replace newer results', async () => {
  const { DirectorySource, CONTACT_CAMPUSES, ui } = setup();
  const search = {};
  compile('contacts/ContactSearch')(require, search);
  const data = await Promise.all(CONTACT_CAMPUSES.map(campus => DirectorySource.read(ui, campus)));
  let complete;
  const previous = new Promise(resolve => { complete = resolve; });
  const screen = page('CampusContactsPage', {
    CampusDirectory: { CONTACT_CAMPUSES, DirectorySource: { read: (_, campus) =>
      campus === 'harbin' ? previous : Promise.resolve(data[2]) } },
    ContactSearch: search
  });
  screen.getUIContext = () => ui;
  screen.campus = 'harbin';
  const first = screen.loadDirectory();
  screen.aboutToDisappear();
  screen.filter('水电暖报修');
  screen.campus = 'weihai';
  await screen.loadDirectory();
  complete(data[1]);
  await first;
  assert.equal(screen.directory.campus, 'weihai');
  assert.equal(screen.query, '水电暖报修');
  assert.ok(screen.matches.hotlines.some(line => line.title.includes('水电暖报修')));
  screen.filter('');
  assert.equal(screen.matches.hotlines.length, 6);
  assert.equal(screen.matches.entries.length, 0);
});

test('contact actions copy only the chosen field, prefill regular numbers and separate browser links', async () => {
  const writes = [], dials = [], browser = [], links = [], notices = [];
  const screen = page('ContactDetailPage', {
    CampusDirectory: setup(),
    '@kit.BasicServicesKit': { pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain',
      createData: (type, text) => ({ type, text }), getSystemPasteboard: () => ({ setData: async data => writes.push(data) }) } },
    '@kit.TelephonyKit': { call: { makeCall: async number => dials.push(number) } }
  });
  screen.getUIContext = () => ({
    getHostContext: () => ({ openLink: async url => browser.push(url) }),
    getPromptAction: () => ({ showToast: toast => notices.push(toast.message) }),
    getRouter: () => ({ pushUrl: async route => links.push(route) })
  });
  await screen.copy('office@example.org');
  await screen.copy('办公楼 405');
  assert.deepEqual(writes, ['office@example.org', '办公楼 405'].map(text => ({ type: 'text/plain', text })));
  assert.deepEqual(notices, ['已复制', '已复制']);
  await screen.dial('0755-12345678');
  await screen.dial('*123#');
  assert.deepEqual(dials, ['075512345678']);
  await screen.openLink('tel:123', '忽略');
  await screen.openLink('https://example.org/contacts', '来源');
  await screen.openLink('http://example.org/login', '校园网', true);
  assert.deepEqual(links, [{ url: 'pages/WebBrowserPage', params: { url: 'https://example.org/contacts', title: '来源' } }]);
  assert.deepEqual(browser, ['http://example.org/login']);
});

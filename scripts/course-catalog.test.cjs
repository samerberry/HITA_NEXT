const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const source = fs.readFileSync(path.resolve(__dirname,
  '../entry/src/main/ets/feature/resources/CourseCatalog.ets'), 'utf8');
const mod = {};
new Function('exports', ts.transpileModule(source, {
  compilerOptions: { target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS }
}).outputText)(mod);
const { CourseCatalog: catalog, CourseResource } = mod;
const fireworks = '薪火笔记社';
const hoaPage = (name, code, major = '26L07') =>
  ({ type: 'page', name, url: '/docs/2026/' + major + '/fresh-autumn/' + code });
const folder = path => ({ type: 'tree', path });
const course = { code: '08S4031290', name: '.Net程序设计', hasMaterial: true, fileCount: 3 };

test('anonymous catalog endpoints are pinned and unknown sources are ignored', () => {
  assert.equal(catalog.url('HOA'), 'https://hoa.moe/docs/');
  assert.equal(catalog.url('HITCS'), 'https://api.github.com/repos/radiant-abyss/HITCS/git/trees/main?recursive=1');
  assert.equal(catalog.url(fireworks), 'https://fireworks.jwyihao.top/course-catalog.json');
  assert.equal(catalog.url('https://example.org'), '');
  assert.deepEqual(catalog.parse('unknown', JSON.stringify([hoaPage('光学', 'PHYS1001')])), []);
  assert.equal(catalog.valid(new CourseResource()), false);
});

test('HOA reads escaped page records, keeps alternate names by course code, and drops navigation groups', () => {
  const pages = [
    hoaPage('代数与几何', 'MATH1002'),
    hoaPage('数学分析A', 'MATH1015A'),
    hoaPage('微积分A', 'MATH1015A', '140012TKE'),
    hoaPage('微积分A', 'MATH1015A', '26L05'),
    hoaPage('目录', 'GeneralKnowledge'),
    { ...hoaPage('隐藏', 'PHYS2001'), type: 'folder' },
    { type: 'page', name: '秋季', url: '/docs/2026/26L07/fresh-autumn' },
    { type: 'page', name: '站外', url: 'https://example.org/docs/2026/x/y/PHYS2002' },
    { type: 'page', name: '混淆', url: '/docs/2026/../y/PHYS2003' }
  ];
  const html = '<script>self.__next_f.push([1,' + JSON.stringify(JSON.stringify(pages)) + '])</script>';
  const results = catalog.parse('HOA', html);
  assert.deepEqual(results.map(x => x.code), ['MATH1002', 'MATH1015A']);
  assert.equal(results[0].url, 'https://hoa.moe/docs/2026/26L07/fresh-autumn/MATH1002');
  assert.deepEqual(results[1].aliases, ['微积分A']);
  assert.ok(results.every(catalog.valid));
  assert.deepEqual(catalog.parse('HOA', JSON.stringify(pages)), results);
});

test('HITCS keeps only two visible directory segments and derives canonical links locally', () => {
  const tree = [
    null, folder('公共课程'), folder('公共课程/离散数学/试题'), folder('.github/scripts'),
    folder('公共课程/.cache'), folder('公共课程/..'), folder('公共课程/%2e%2e'),
    folder('公共课程/数学\\资料'), folder('类别/\ud800'), folder('公共课程/离散数学?x=1'),
    { type: 'blob', path: '公共课程/讲义' },
    { ...folder('公共课程/离散数学'), url: 'https://example.org/z' },
    folder('公共课程/离散数学'), folder('其他课程/离散数学'), folder('AI+计算/基础 算法')
  ];
  const results = catalog.parse('HITCS', JSON.stringify({ tree, truncated: false }));
  assert.equal(results.length, 3);
  assert.equal(results[0].detail, '公共课程');
  assert.equal(results[1].name, '离散数学');
  assert.equal(results[2].url, 'https://github.com/radiant-abyss/HITCS/tree/main/' +
    encodeURIComponent('AI+计算') + '/' + encodeURIComponent('基础 算法'));
  assert.ok(results.every(catalog.valid));
  assert.deepEqual(catalog.parse('HITCS', JSON.stringify({ tree, truncated: true })), []);
});

test('Fireworks includes material-backed courses, merging aliases by code without conflating shared repositories', () => {
  const courses = [
    null, { ...course, hasMaterial: false }, { ...course, hasMaterial: 'true', code: 'OTHER' },
    { ...course, code: '../unsafe' }, { ...course, code: 'https://example.org' },
    { ...course, aliases: [null, '', 'C#', 'C#', course.name], repoId: 'shared' },
    { ...course, name: '.NET程序设计', aliases: ['C#'] },
    { ...course, code: '13SE03104100', repoId: 'shared', fileCount: -1 }
  ];
  const results = catalog.parse(fireworks, JSON.stringify({ courses }));
  assert.equal(results.length, 2);
  assert.equal(results[0].name, course.name);
  assert.equal(results[0].detail, '3 份资料');
  assert.equal(results[0].url, 'https://fireworks.jwyihao.top/courses/08S4031290');
  assert.deepEqual(results[0].aliases, ['C#', '.NET程序设计']);
  assert.equal(results[1].code, '13SE03104100');
  assert.equal(results[1].detail, '');
  assert.ok(results.every(catalog.valid));
});

test('cached items must still match the source, code, origin and full path before opening', () => {
  const items = [
    ...catalog.parse(fireworks, JSON.stringify({ courses: [course] })),
    ...catalog.parse('HOA', JSON.stringify(hoaPage('代数与几何', 'MATH1002'))),
    ...catalog.parse('HITCS', JSON.stringify({ tree: [folder('公共课程/离散数学')] }))
  ];
  assert.equal(items.length, 3);
  for (const item of items) {
    const cached = JSON.parse(JSON.stringify(item));
    assert.equal(catalog.valid(cached), true);
    const url = new URL(item.url);
    for (const bad of [
      'http://' + url.host + url.pathname, 'https://user@' + url.host + url.pathname,
      url.origin + '.invalid' + url.pathname, url.origin + ':8080' + url.pathname,
      item.url + '?next=evil', item.url + '#hash', item.url + '/..', item.url + '%2F..',
      'file:///index', 'javascript:void(0)', '', null
    ]) assert.equal(catalog.valid({ ...cached, url: bad }), false, String(bad));
    assert.equal(catalog.valid({ ...cached, code: 'CS1001' }), false);
    assert.equal(catalog.valid({ ...cached, source: 'unknown' }), false);
    assert.equal(catalog.valid({ ...cached, aliases: ['\u202e'] }), false);
    assert.equal(catalog.valid({ ...cached, name: 'bad\nname' }), false);
  }
});

test('broken pages, response envelopes and oversized payloads yield no entries', () => {
  for (const item of ['', 'null', '{', '[]', '{"tree":false,"courses":"invalid"}', '<html>error</html>',
    ' '.repeat(20 * 1024 * 1024 + 1)]) {
    for (const source of ['HOA', 'HITCS', fireworks]) assert.deepEqual(catalog.parse(source, item), []);
  }
  assert.equal(catalog.valid(null), false);
});

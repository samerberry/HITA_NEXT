const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

function load(file) {
  const js = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const out = {};
  new Function('exports', 'require', js)(out, name => load(path.resolve(path.dirname(file), name + '.ets')));
  return out;
}
const { WeihaiPhysicsParser: parser } = load(path.resolve(__dirname, '../entry/src/main/ets/feature/eas/data/WeihaiPhysicsParser.ets'));
const row = {
  scheduleId: 42, subjectName: '  光的\n 干涉  ', classDate: '2026-10-16', startTime: '08:00:00',
  labName: ' 光学实验室 ', labAddress: '主楼 303', tableNo: 11, eduWeek: '06', dayWeek: '星期三'
};
const capture = (rows, status = 'ok') => JSON.stringify({ status, rows });
const local = (hour, minute) => new Date(2026, 9, 16, hour, minute).getTime();

test('Weihai physics accepts ArkWeb strings and uses the actual date, independent of week labels', () => {
  const result = parser.parse(JSON.stringify(capture([row])));
  assert.equal(result.status, 'ok');
  assert.equal(result.lessons.length, 1);
  assert.deepEqual({ ...result.lessons[0] }, {
    scheduleId: '42', name: '光的 干涉', date: '2026-10-16', eduWeek: 6,
    lab: '光学实验室', seat: '11', place: '光学实验室 · 座位 11',
    from: local(7, 45), to: local(9, 30), first: 1, last: 2, estimated: false
  });
});

test('Weihai physics maps six lab blocks, early starts and the special evening start', () => {
  for (const [time, first, from, to] of [
    ['07:45', 1, local(7, 45), local(9, 30)],
    ['08:00:59', 1, local(7, 45), local(9, 30)],
    ['10:05', 3, local(10, 5), local(11, 50)],
    ['13:45', 5, local(13, 45), local(15, 30)],
    ['14:00', 5, local(13, 45), local(15, 30)],
    ['16:05', 7, local(16, 5), local(17, 50)],
    ['18:40', 9, local(18, 40), local(20, 25)],
    ['19:00', 9, local(19, 0), local(20, 25)],
    ['20:35', 11, local(20, 35), local(22, 30)]
  ]) {
    const [lesson] = parser.parse(capture([{ ...row, startTime: time }])).lessons;
    assert.deepEqual([lesson.first, lesson.last, lesson.from, lesson.to, lesson.estimated],
      [first, first + 1, from, to, false], time);
  }
});

test('Weihai physics estimates 105 minutes for an unrecognized time, without assigning ordinary periods', () => {
  const [lesson] = parser.parse(capture([{ ...row, startTime: '09:23:30' }])).lessons;
  assert.deepEqual([lesson.from, lesson.to, lesson.first, lesson.last, lesson.estimated],
    [local(9, 23), local(11, 8), -1, -1, true]);
  assert.equal(parser.parse(capture([{ ...row, startTime: '22:14' }])).lessons[0].to, local(23, 59));
  for (const startTime of ['22:15', '23:59:00']) {
    assert.equal(parser.parse(capture([{ ...row, startTime }])).status, 'invalid');
  }
});

test('other Weihai platforms follow ordinary bell times without applying physics-only early starts', () => {
  for (const [time, first, last, to] of [
    ['08:00', 1, 2, local(9, 45)], ['10:05', 3, 4, local(11, 50)],
    ['14:00:00', 5, 6, local(15, 45)], ['16:05', 7, 8, local(17, 50)],
    ['18:40', 9, 10, local(20, 25)], ['20:45', 11, 12, local(22, 30)],
    ['11:05', 4, 4, local(11, 50)], ['21:45', 12, 12, local(22, 30)]
  ]) {
    const [lesson] = parser.parse(capture([{ ...row, startTime: time }], 'ok_page'), false).lessons;
    const [hour, minute] = time.split(':').map(Number);
    assert.deepEqual([lesson.from, lesson.to, lesson.first, lesson.last, lesson.estimated],
      [local(hour, minute), to, first, last, false], time);
  }
  const [physics] = parser.parse(capture([{ ...row, endTime: '10:30' }]), true).lessons;
  assert.deepEqual([physics.from, physics.to], [local(7, 45), local(9, 30)]);
});

test('other platforms keep precise same-day end times and map only exact section boundaries', () => {
  for (const [startTime, endTime, from, to, first, last] of [
    ['08:00', '08:45', local(8, 0), local(8, 45), 1, 1],
    ['08:00:00', '11:50:00', local(8, 0), local(11, 50), 1, 4],
    ['14:00', '16:10', local(14, 0), local(16, 10), -1, -1],
    ['09:15:30', '09:45', local(9, 15) + 30000, local(9, 45), -1, -1],
    ['20:45', '22:30:15', local(20, 45), local(22, 30) + 15000, -1, -1],
    ['22:50', '23:59:59', local(22, 50), local(23, 59) + 59000, -1, -1]
  ]) {
    const [lesson] = parser.parse(capture([{ ...row, startTime, endTime }]), false).lessons;
    assert.deepEqual([lesson.from, lesson.to, lesson.first, lesson.last, lesson.estimated],
      [from, to, first, last, false], startTime + '-' + endTime);
  }
});

test('missing or unusable end times fall back to the matching block or an explicit estimate within the day', () => {
  for (const endTime of [undefined, null, '', '9:00', '14:00', '00:15', '15:61', '15:30:70', '24:00', '17:00Z']) {
    const [standard] = parser.parse(capture([{ ...row, startTime: '14:00', endTime }]), false).lessons;
    assert.deepEqual([standard.to, standard.first, standard.last, standard.estimated], [local(15, 45), 5, 6, false]);
    const [custom] = parser.parse(capture([{ ...row, startTime: '19:00', endTime }]), false).lessons;
    assert.deepEqual([custom.to, custom.first, custom.last, custom.estimated], [local(20, 45), -1, -1, true]);
  }
  assert.equal(parser.parse(capture([{ ...row, startTime: '22:50', endTime: '00:35' }]), false).status, 'invalid');
});

test('Weihai physics supports page cards, optional locations, bounded fields and missing week metadata', () => {
  for (const eduWeek of [undefined, null, '第六周', true, -1, 2.5, 100, [], {}]) {
    const result = parser.parse(capture([{ ...row, scheduleId: 0, labName: ' ', tableNo: '0', eduWeek }], 'ok_page'));
    assert.equal(result.status, 'ok_page');
    const [lesson] = result.lessons;
    assert.deepEqual([lesson.scheduleId, lesson.lab, lesson.seat, lesson.place, lesson.eduWeek, lesson.from],
      ['', '主楼 303', '', '主楼 303', 0, local(7, 45)]);
  }
  const [minimal] = parser.parse(capture([{ subjectName: '光'.repeat(260), classDate: '2028-02-29',
    startTime: '14:00' }])).lessons;
  assert.equal(minimal.name.length, 240);
  assert.equal(minimal.place, '实验室待定');
  assert.equal(minimal.from, new Date(2028, 1, 29, 13, 45).getTime());
});

test('Weihai physics keeps the first occurrence by ID or normalized time, name and lab, then sorts by date', () => {
  const card = { ...row, scheduleId: undefined, subjectName: '力学', startTime: '07:45' };
  const result = parser.parse(capture([
    { ...row, classDate: '2026-10-17' }, { ...row, scheduleId: '42' },
    { ...card, startTime: '19:00' }, card,
    { ...card, scheduleId: '0', startTime: '08:00', tableNo: 33 },
    { ...card, labName: '另一实验室' }, { ...card, subjectName: '声学' }
  ]));
  assert.equal(result.lessons.length, 5);
  assert.deepEqual(result.lessons.map(item => item.from),
    [local(7, 45), local(7, 45), local(7, 45), local(19, 0), new Date(2026, 9, 17, 7, 45).getTime()]);
  assert.ok(result.lessons.every(item => item.seat === '11'));
});

test('Weihai physics rejects the whole capture on an incomplete or impossible row', () => {
  for (const invalid of [
    null, {}, { ...row, subjectName: '\n \u0000 ' }, { ...row, subjectName: {} },
    ...['2026-02-29', '2026-10-32', '2026-00-10', '2026-7-01', '2026-10-16Z'].map(classDate => ({ ...row, classDate })),
    ...['8:00', '24:00', '09:60', '11:00:60', '12:00:00Z', null].map(startTime => ({ ...row, startTime }))
  ]) {
    const result = parser.parse(capture([row, invalid]));
    assert.equal(result.status, 'invalid');
    assert.deepEqual(result.lessons, []);
  }
});

test('Weihai physics separates pending, authentication and network states from empty and invalid results', () => {
  for (const pending of ['pending', '"pending"']) assert.equal(parser.parse(pending).status, 'pending');
  for (const status of ['auth', 'network', 'invalid', 'server_1004', 'server_-9']) {
    const result = parser.parse(JSON.stringify({ status }));
    assert.equal(result.status, status);
    assert.deepEqual(result.lessons, []);
  }
  assert.equal(parser.parse(capture([])).status, 'ok');
  assert.equal(parser.parse(capture(Array(300).fill(row))).status, 'ok');
  for (const invalid of ['', 'null', '{}', '<html>', capture({}, 'ok'), capture([], 'unsupported'),
    capture([], 'server_nan'), capture([], 'server_1234567890'), capture(Array(301).fill(row))]) {
    assert.equal(parser.parse(invalid).status, 'invalid');
  }
});

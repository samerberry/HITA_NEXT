const assert = require('node:assert/strict');
const test = require('node:test');
const { harness } = require('./helpers/calendar-sync-harness.cjs');

async function fixture() {
  const h = harness();
  const { ShenzhenPreviewTimetable } = h.load('feature/eas/data/ShenzhenPreviewTimetable.ets');
  const { ShenzhenSelectionPreview } = h.load('feature/eas/data/ShenzhenSelectionPreview.ets');
  const { ShenzhenSelectedCourse } = h.load('feature/eas/data/ShenzhenWebTimetableParser.ets');
  const { EasSession } = h.load('feature/eas/EasSession.ets');
  const { EasTermItem } = h.load('feature/eas/model/EasModels.ets');
  const { TimetableHistoryAccount: account } = h.load('feature/timetable/data/TimetableHistoryAccount.ets');
  const { TimetableSelectionStore } = h.load('feature/timetable/data/TimetableSelectionStore.ets');
  const { TimetablePreviewSource: source } = h.load('feature/timetable/data/TimetablePreviewSource.ets');
  const { selectedReminderBlocks } = h.load('feature/timetable/data/SelectedReminderBlocks.ets');
  const { TimetableTimeline } = h.load('feature/timetable/data/TimetableTimeline.ets');
  const { TimetableResolver } = h.load('feature/timetable/data/TimetableResolver.ets');
  const store = TimetableSelectionStore.getInstance();
  await store.init({});
  await store.save(h.timetable.id);
  const session = Object.assign(new EasSession(), { stuId: 'no-student-id-in-table', accessToken: 'no-token' });
  account.key = async s => s.stuId === session.stuId ? 'opaque-account' : 'another-account';
  account.current = async () => 'opaque-account';
  const term = Object.assign(new EasTermItem(), { yearCode: '2026-2027', termCode: '2' });
  const sport = Object.assign(new ShenzhenSelectedCourse(), {
    name: '体育D', sportsProject: '乒乓球', code: 'TYD', credits: 1, teacher: '示例教师', section: '003',
    key: 'no-task-key', selectionRequestID: 'no-request-id', selectionModeID: 'no-mode-id',
    lines: ['3-4周,星期一第1-2节 风雨操场']
  });
  const other = Object.assign(new ShenzhenSelectedCourse(), {
    key: 'no-task-key2', name: '数据结构', code: 'CS', credits: 4, lines: ['3-4周,星期一第1-2节 B101']
  });
  const pending = Object.assign(new ShenzhenSelectedCourse(), { key: 'pending', name: '无排课' });
  const start = new Date(2027, 1, 22).getTime();
  const build = (rows = [sport, other, pending]) => ShenzhenSelectionPreview.build(rows, start, []);
  const db = {
    getTimetables: async () => [...h.state.timetables.values()],
    getEventsOfTimetable: async id => h.state.events.filter(e => e.timetableId === id)
  };
  h.timetable.code = 'LOCAL:' + h.timetable.id;
  h.state.events.push(h.course({ id: 'retained' }));
  const writes = [];
  db.getSubjectsOfTimetable = async id => writes.find(w => w.table.id === id).subjects;
  db.saveImportedTimetable = async (table, subjects, events, replace, base, expected, owner) => {
    assert.equal(replace, false);
    assert.deepEqual(base, []);
    assert.equal(expected, undefined);
    assert.equal(owner, await account.current(table.code));
    assert.equal(h.state.timetables.has(table.id), false);
    h.state.timetables.set(table.id, table);
    h.state.events.push(...events);
    writes.push({ table, subjects, events });
  };
  const show = (preview = build(), active = () => true) =>
    ShenzhenPreviewTimetable.show(db, session, term, preview, active);
  return { ...h, show, sport, other, source, account, term, session, store, db, build, writes,
    reminders: () => selectedReminderBlocks({}), TimetableTimeline, TimetableResolver };
}

test('深圳预览生成独立本地课表，保留冲突课和体育专项，不携带教务标识、选课参数或已修学分', async () => {
  const h = await fixture();
  const input = h.build();
  const before = JSON.stringify(input);
  assert.match(await h.show(input), /已在时间表.*跳过 1 门/);
  assert.equal(JSON.stringify(input), before);
  const { table, subjects, events } = h.writes[0];
  assert.equal(await h.store.load(), table.id);
  assert.equal(h.TimetableResolver.isReal(table), false);
  assert.equal(h.TimetableTimeline.build(table, [h.timetable, table], Date.now()), undefined);
  assert.equal(h.source.originalId(table.code), h.timetable.id);
  assert.equal(table.startTime, input.table.startTime);
  assert.equal(table.endTime, input.table.endTime);
  assert.equal(subjects.length, 2);
  assert.ok(subjects.every(s => s.type === 'TAG' && s.timetableId === table.id));
  assert.equal(events.length, 4);
  assert.equal(events.filter(e => e.name === '体育D · 乒乓球').length, 2);
  assert.ok(events.every(e => e.timetableId === table.id && subjects.some(s => s.id === e.subjectId)));
  assert.doesNotMatch(JSON.stringify(h.writes), /no-(?:student|token|task|request|mode)|SZ-SELECT:/);
  assert.deepEqual((await h.reminders()).map(row => row.id), ['retained']);
});

test('相同预览复用，变化只会另存，连续切换或恢复仍以原来的正式课表为提醒来源', async () => {
  const h = await fixture();
  await h.show();
  const first = h.writes[0];
  first.subjects.reverse();
  h.state.events.reverse();
  await h.show(h.build([h.other, h.sport]));
  assert.equal(h.writes.length, 1);
  first.events[0].place = '用户已修改';
  await h.show();
  await h.show(h.build([h.sport]));
  assert.equal(h.writes.length, 3);
  assert.equal(first.events[0].place, '用户已修改');
  assert.equal(new Set(h.writes.map(w => w.table.name)).size, 3);
  assert.ok(h.writes.every(w => h.source.originalId(w.table.code) === h.timetable.id));
  assert.deepEqual((await h.reminders()).map(row => row.id), ['retained']);
  h.state.timetables.delete(h.timetable.id);
  assert.deepEqual(await h.reminders(), []);
  h.state.timetables.set(h.timetable.id, { ...first.table, id: h.timetable.id });
  assert.deepEqual(await h.reminders(), []);
  assert.equal(h.source.originalId('LOCAL:SZ-PREVIEW:bad'), '');
});

test('账号、层次和学期隔离，切换账号、无真实校历或空周表不写入', async () => {
  const h = await fixture();
  assert.match(await h.show(h.build(), () => false), /变化/);
  const fake = h.build();
  fake.hasCalendar = false;
  assert.match(await h.show(fake), /日期/);
  assert.match(await h.show(h.build([])), /暂无/);
  h.term.termCode = '1';
  assert.match(await h.show(), /日期/);
  h.term.termCode = '2';
  h.account.current = async () => 'wrong-account';
  assert.match(await h.show(), /变化/);
  assert.equal(h.writes.length, 0);
  assert.equal(await h.store.load(), h.timetable.id);
  h.account.current = async () => 'opaque-account';
  await h.show();
  h.session.setStudentType('2');
  await h.show();
  h.account.current = h.account.key = async () => 'another-account';
  await h.show();
  assert.equal(h.writes.length, 3);
});

test('在独立预览表旁同步教务已选只使用原课表，不把预选课程带入正式课表', async () => {
  const h = await fixture();
  const { ShenzhenSelectionSync } = h.load('feature/eas/data/ShenzhenSelectionSync.ets');
  await h.show();
  const preview = h.writes[0].table;
  const calls = [];
  h.db.syncSelectionTerm = async write => { calls.push(write); };
  const sync = () => ShenzhenSelectionSync.append(h.db, preview.id, h.term, h.build([h.other]), () => true);
  assert.match(await sync(), /已添加/);
  assert.equal(calls.length, 1);
  const [write] = calls;
  assert.equal(write.source.id, h.timetable.id);
  assert.notEqual(write.target.id, preview.id);
  assert.equal(write.target.code, 'SHENZHEN:' + h.term.getCode());
  assert.deepEqual(write.subjects.map(s => s.name), ['数据结构']);
  assert.equal(preview.timelineCampus, '');
  h.state.timetables.delete(h.timetable.id);
  assert.match(await sync(), /正式课表/);
  assert.equal(calls.length, 1);
});

test('写入期间页面已离开或发生失败不改变当前课表', async () => {
  const h = await fixture();
  assert.match(await h.show(h.build(), () => !h.writes.length), /变化/);
  assert.equal(await h.store.load(), h.timetable.id);
  h.db.saveImportedTimetable = async () => { throw new Error('read-only'); };
  await assert.rejects(h.show(h.build([h.sport])), /read-only/);
  assert.equal(await h.store.load(), h.timetable.id);
});

const assert = require('node:assert/strict');
const test = require('node:test');
const { harness } = require('./helpers/calendar-sync-harness.cjs');

const minute = 60000;
const ctx = { abilityInfo: { bundleName: 'cn.berry.hitanext', name: 'EntryAbility' } };
async function setup(t) {
  const h = harness();
  const { ClassReminderScheduler: scheduler } = h.load('feature/timetable/data/ClassReminderScheduler.ets');
  const { ClassReminderStore: Store } = h.load('feature/timetable/data/ClassReminderStore.ets');
  const { CalendarSyncStore: Calendar } = h.load('feature/timetable/data/CalendarSyncStore.ets');
  const store = Store.getInstance();
  await store.init(ctx);
  const start = new Date(2026, 11, 3, 6, 0, 0).getTime();
  const clock = t.mock.method(Date, 'now', () => start);
  const event = (id, minutes, extra = {}) => h.course({ id, from: start + minutes * minute,
    to: start + (minutes + 45) * minute, ...extra });
  const sync = () => scheduler.sync(ctx);
  const reqs = () => [...h.agentRows.values()];
  return { ...h, store, Store, Calendar, start, clock, event, sync, reqs };
}

test('existing independent switches and 1-120 minute settings survive reopening', async t => {
  const h = await setup(t);
  assert.deepEqual(await Promise.all([h.store.loadEnabled(), h.store.loadExamEnabled(),
    h.store.loadLeadMinutes(), h.store.loadExamLeadMinutes()]), [false, false, 15, 60]);
  for (const minutes of [1, 37, 120]) await h.store.saveLeadMinutes(minutes);
  await h.store.saveExamLeadMinutes(45);
  for (const v of [0, -1, 121, NaN, 2.5]) {
    await assert.rejects(h.store.saveLeadMinutes(v)); await assert.rejects(h.store.saveExamLeadMinutes(v));
  }
  const reopened = new h.Store(); await reopened.init(ctx);
  assert.equal(await reopened.loadLeadMinutes(), 120); assert.equal(await reopened.loadExamLeadMinutes(), 45);
  h.prefs.get('hitanext_store').set('class_reminder_lead_minutes', 'bad');
  assert.equal(await h.store.loadLeadMinutes(), 15);
});

test('system receives one local calendar date per course block or exam, with copy, action and exact destination', async t => {
  const h = await setup(t);
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  await h.store.saveLeadMinutes(20); await h.store.saveExamLeadMinutes(45);
  h.state.events = [h.event('c', 120, { subjectId: 's' }), h.event('c2', 175, { subjectId: 's' }),
    h.event('exam', 503, { type: 'EXAM', name: '期末考试', place: '格物楼202' })];
  await Promise.all([h.sync(), h.sync()]);
  const [course, exam] = h.reqs();
  assert.equal(h.agentCalls.length, 2);
  assert.equal(course.reminderType, 2);
  assert.deepEqual(course.dateTime, { year: 2026, month: 12, day: 3, hour: 7, minute: 40, second: 0 });
  assert.deepEqual(exam.dateTime, { year: 2026, month: 12, day: 3, hour: 13, minute: 38, second: 0 });
  assert.equal(exam.title, '期末考试'); assert.equal(exam.content, '45分钟后考试 · 14:23 · 格物楼202');
  assert.equal(course.content, '20分钟后上课 · 08:00 · A101');
  for (const [request, id] of [[course, 'c'], [exam, 'exam']]) {
    assert.equal(request.slotType, 2, 'service reminders support banners and notification sound');
    assert.equal(request.ringDuration, 0, 'use the system notification tone');
    assert.equal(request.wantAgent.pkgName, ctx.abilityInfo.bundleName);
    assert.equal(request.wantAgent.abilityName, 'EntryAbility');
    assert.equal(request.wantAgent.parameters.hitaReminderEventId, id);
    assert.equal(request.wantAgent.parameters.hitaReminderTimetableId, h.timetable.id);
    assert.equal(request.actionButton[0].type, 0);
  }
  assert.notEqual(course.notificationId, exam.notificationId);
  assert.equal(h.published.length, 0, 'no parallel in-process notifications');
});

test('an upgrade replaces future quiet reservations once and leaves fired notifications alone', async t => {
  const h = await setup(t);
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  h.state.events = [h.event('course', 20), h.event('exam', 240, { type: 'EXAM' })];
  await h.sync();
  const [courseId, examId] = h.agentRows.keys();
  for (const request of h.reqs()) {
    request.slotType = 3;
    const params = request.wantAgent.parameters;
    params.hitaReminderRevision = JSON.stringify(JSON.parse(params.hitaReminderRevision).slice(0, 4));
  }
  h.clock.mock.mockImplementation(() => h.start + 6 * minute);
  await h.sync();
  assert.deepEqual(h.agentCalls.slice(2).map(call => call[0]), ['cancel', 'publish']);
  assert.equal(h.agentRows.get(courseId).slotType, 3);
  assert.equal(h.agentRows.has(examId), false);
  assert.equal(h.reqs()[1].slotType, 2);
  await h.sync();
  assert.equal(h.agentCalls.length, 4);
  assert.equal(h.published.length, 0);
});

test('edits, switches, deletion and a calendar handoff change only affected system IDs', async t => {
  const h = await setup(t);
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  h.state.events = [h.event('course', 120), h.event('exam', 220, { type: 'EXAM' })];
  const calendar = h.Calendar.getInstance(); await calendar.init(ctx);
  await h.sync();
  const [courseId, examId] = h.agentRows.keys();
  h.state.events[0].place = 'B202'; await h.store.saveLeadMinutes(25);
  await h.sync();
  assert.equal(h.agentRows.has(courseId), false); assert.equal(h.agentRows.has(examId), true);
  assert.ok(h.reqs().some(r => r.content === '25分钟后上课 · 08:00 · B202'));
  await calendar.setEnabled(h.timetable.id, true);
  await calendar.setCoverage(h.timetable.id, [h.Calendar.coverageKey('course', h.state.events[0].from, 25)]);
  await h.sync(); assert.deepEqual([...h.agentRows.keys()], [examId]);
  h.state.events[0].from += minute; await h.sync(); assert.equal(h.agentRows.size, 2);
  await h.store.saveExamEnabled(false); await h.sync();
  assert.deepEqual(h.reqs().map(r => r.wantAgent.parameters.hitaReminderEventId), ['course']);
  h.state.events = []; await h.sync(); assert.equal(h.agentRows.size, 0);
});

test('reads authoritative selection; read errors preserve existing alarms and success retries', async t => {
  const h = await setup(t); await h.store.saveEnabled(true);
  const other = { ...h.timetable, id: 'other' }; h.state.timetables.set(other.id, other);
  h.state.events = [h.event('a', 120), h.event('b', 150, { timetableId: other.id })];
  await h.sync(); const [firstId] = h.agentRows.keys();
  h.prefs.get('hitanext_store').set('active_timetable_id', other.id);
  h.state.failDbEvents = true; assert.ok((await h.sync()).error); assert.ok(h.agentRows.has(firstId));
  h.state.failDbEvents = false; h.state.cancelError = { code: 401 };
  assert.ok((await h.sync()).error); assert.ok(h.agentRows.has(firstId));
  h.state.cancelError = undefined; await h.sync();
  assert.deepEqual(h.reqs().map(r => r.wantAgent.parameters.hitaReminderEventId), ['b']);
  await h.store.saveEnabled(false); h.state.cancelError = { code: 401 };
  assert.ok((await h.sync()).error);
  h.state.cancelError = undefined; await h.sync(); assert.equal(h.agentRows.size, 0);
});

test('past lead window fires once; dismissed and upgraded alerts do not reappear or consume unbounded history', async t => {
  const h = await setup(t); await h.store.saveEnabled(true);
  h.state.events = ['old', 'older', 'new'].map(id => h.event(id, 5));
  const from = h.state.events[0].from;
  h.prefs.get('hitanext_store').set('class_reminder_notified', 'CLASS:old:' + from + '|older:' + from);
  await h.sync(); assert.equal(h.agentRows.size, 0); assert.equal(h.published.length, 1);
  assert.equal(h.published[0].notificationSlotType, 2);
  assert.match(h.published[0].content.normal.text, /5分钟后上课/);
  assert.equal(h.published[0].wantAgent.wants[0].parameters.hitaReminderEventId, 'new');
  await h.store.saveLeadMinutes(42); await h.sync(); assert.equal(h.published.length, 1);
  h.clock.mock.mockImplementation(() => from + 1);
  await h.sync(); assert.deepEqual(await h.store.reservations(), []);
});

test('a fired agent never competes with catch-up, including after dismissal and a lead-time edit', async t => {
  const h = await setup(t); await h.store.saveEnabled(true);
  h.state.events = [h.event('a', 80)]; await h.sync();
  const at = h.reqs()[0].wantAgent.parameters.hitaReminderFireAt;
  h.clock.mock.mockImplementation(() => at + 1000);
  await h.sync(); assert.equal(h.agentCalls.length, 1); assert.equal(h.published.length, 0);
  h.agentRows.clear(); await h.store.saveLeadMinutes(120); await h.sync();
  assert.equal(h.published.length, 0); assert.equal(h.agentCalls.length, 1);
});

test('OS inventory recovers missing local records and missing future agents without duplicates', async t => {
  const h = await setup(t); await h.store.saveEnabled(true);
  h.state.events = [h.event('a', 120)]; await h.sync();
  await h.store.saveReservations([]); await h.sync(); assert.equal(h.agentCalls.length, 1);
  h.agentRows.clear(); await h.sync(); assert.equal(h.agentRows.size, 1); assert.equal(h.agentCalls.length, 2);
});

test('respects OS quota by fire time, reserves other features’ slots and refills when slots free up', async t => {
  const h = await setup(t); await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  h.state.api = 23;
  h.agentRows.set(1000, { groupId: 'other-feature', notificationId: 1 });
  h.state.events = Array.from({ length: 80 }, (_, i) => h.event('c' + i, 180 + i));
  h.state.events.push(h.event('exam', 240, { type: 'EXAM' }));
  await h.sync(); assert.equal(h.agentRows.size, 30); assert.ok(h.agentRows.has(1000));
  assert.ok(h.reqs().some(r => r.wantAgent?.parameters.hitaReminderEventId === 'exam'));
  assert.ok(!h.reqs().some(r => r.wantAgent?.parameters.hitaReminderEventId === 'c28'));
  h.state.events.shift(); await h.sync();
  assert.ok(h.reqs().some(r => r.wantAgent?.parameters.hitaReminderEventId === 'c28'));
  h.state.api = 26; await h.sync(); assert.equal(h.agentRows.size, 64);
  await h.store.saveEnabled(false); await h.store.saveExamEnabled(false); await h.sync();
  assert.deepEqual([...h.agentRows.keys()], [1000]);
});

test('permission denial and system publish failures never report successful registration and can recover', async t => {
  const h = await setup(t); await h.store.saveEnabled(true); h.state.events = [h.event('a', 80)];
  h.state.notifications = false; assert.match((await h.sync()).error, /通知已关闭/);
  h.state.notifications = true; h.state.agentError = { code: 201 };
  let result = await h.sync(); assert.match(result.error, /权限/); assert.equal(result.scheduled, 0);
  h.state.agentError = { code: 1700002 }; assert.match((await h.sync()).error, /名额/);
  h.state.agentError = undefined; result = await h.sync(); assert.equal(result.error, ''); assert.equal(result.scheduled, 1);
});

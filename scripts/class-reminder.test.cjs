const assert = require('node:assert/strict');
const test = require('node:test');
const { harness } = require('./helpers/calendar-sync-harness.cjs');

const minute = 60000;
const ctx = { applicationInfo: { name: 'cn.berry.hitanext' },
  resourceManager: { getColorSync: () => 0xff000000 },
  abilityInfo: { bundleName: 'cn.berry.hitanext', name: 'EntryAbility' } };
async function setup(t, enableLiveViewsForTest = false) {
  const h = harness();
  const { ClassReminderScheduler: scheduler } = h.load('feature/timetable/data/ClassReminderScheduler.ets');
  const { ClassReminderStore: Store } = h.load('feature/timetable/data/ClassReminderStore.ets');
  const { CalendarSyncStore: Calendar } = h.load('feature/timetable/data/CalendarSyncStore.ets');
  const store = Store.getInstance();
  await store.init(ctx);
  if (enableLiveViewsForTest) {
    const options = store.options.bind(store);
    store.options = async () => {
      const value = await options();
      value.liveViews = true;
      return value;
    };
  }
  const start = new Date(2026, 11, 3, 6, 0, 0).getTime();
  const clock = t.mock.method(Date, 'now', () => start);
  const event = (id, minutes, extra = {}) => h.course({ id, from: start + minutes * minute,
    to: start + (minutes + 45) * minute, ...extra });
  const sync = () => scheduler.sync(ctx);
  const reqs = () => [...h.agentRows.values()];
  return { ...h, store, Store, Calendar, start, clock, event, sync, reqs };
}

test('calendar reminder coverage is checked separately for each teaching term', async t => {
  const h = await setup(t);
  const { ClassReminderScheduler } = h.load('feature/timetable/data/ClassReminderScheduler.ets');
  const first = h.event('first', 30, { timetableId: 'a' });
  const second = h.event('second', 120, { timetableId: 'b' });
  const third = h.event('third', 210, { timetableId: 'b' });
  const calls = [];
  t.mock.method(h.Calendar.getInstance(), 'coverageFor', async id => {
    calls.push(id);
    return new Set(id === 'b' ? [h.Calendar.coverageKey(second.id, second.from, 15)] : []);
  });
  const plans = await ClassReminderScheduler.plans(ctx, h.store, { classes: true, classMinutes: 15 },
    [first, second, third]);
  assert.deepEqual(calls, ['a', 'b']);
  assert.deepEqual(plans.map(p => p.event.id), ['first', 'third']);
});

function taskAt(h, id, minutes, platform = '') {
  return { id, title: '模拟提醒', kind: 'HOMEWORK', platform, courseName: '模拟课', completedAt: 0,
    remindAt: h.start + minutes * minute, dueAt: h.start + (minutes + 60) * minute, notifiedAt: 0 };
}

test('task and booking agents work independently of timetable options and track edits and removal', async t => {
  const h = await setup(t);
  const manual = taskAt(h, 'local', 60);
  const platform = taskAt(h, 'remote-rain-demo', 30, 'rain');
  const library = h.event('library-booking-notify-1', 60, { type: 'OTHER', name: '图书馆预约', place: '研讨室' });
  h.state.bookings = [library, h.event('library-booking-2', 75, { type: 'OTHER' }),
    h.event('library-booking-notify-3', 50, { type: 'CLASS' }), h.event('private', 100, { type: 'OTHER' })];
  h.state.tasks = [manual, platform, { ...taskAt(h, 'off', 20), remindAt: 0 },
    { ...taskAt(h, 'done', 15), completedAt: h.start }];
  assert.equal((await h.sync()).scheduled, 3);
  const [remote, booking, local] = h.reqs();
  assert.equal(remote.wantAgent.parameters.hitaLearningTaskId, platform.id);
  assert.equal(remote.wantAgent.parameters.hitaReminderEventId, undefined);
  assert.equal(remote.wantAgent.parameters.hitaReminderFireAt, platform.remindAt);
  assert.match(remote.content, /模拟课 · 截止/);
  assert.equal(booking.wantAgent.parameters.hitaReminderEventId, library.id);
  assert.equal(booking.wantAgent.parameters.hitaReminderFireAt, library.from - 15 * minute);
  assert.match(booking.content, /15分钟后预约开始.*研讨室/);
  assert.equal(local.wantAgent.parameters.hitaLearningTaskId, manual.id);
  await h.sync();
  assert.equal(h.agentCalls.length, 3);
  manual.completedAt = h.start;
  platform.dueAt += 80 * minute;
  platform.remindAt += 80 * minute;
  library.place = '自习室';
  await h.sync();
  assert.equal(h.reqs().length, 2);
  assert.ok(h.reqs().some(r => r.wantAgent.parameters.hitaReminderFireAt === platform.remindAt));
  assert.ok(h.reqs().some(r => r.content.includes('自习室')));
  h.state.tasks = [];
  h.state.bookings = [];
  await h.sync();
  assert.equal(h.agentRows.size, 0);
});

test('personal plans reschedule on lead and time edits without exposing contacts or requiring class alerts', async t => {
  const h = await setup(t);
  const study = h.event('study', 90, { type: 'OTHER', name: '自习', place: 'A302', teacher: '联系人甲',
    personalReminderMinutes: 30 });
  h.state.bookings = [study, h.event('silent', 45, { type: 'OTHER', personalReminderMinutes: -1 })];
  assert.equal((await h.sync()).scheduled, 1);
  assert.equal(h.reqs()[0].wantAgent.parameters.hitaReminderFireAt, study.from - 30 * minute);
  assert.match(h.reqs()[0].content, /30分钟后日程开始.*A302/);
  assert.doesNotMatch(h.reqs()[0].content, /联系人甲/);
  study.personalReminderMinutes = 10;
  await h.sync();
  assert.equal(h.reqs()[0].wantAgent.parameters.hitaReminderFireAt, study.from - 10 * minute);
  study.from += minute * 5;
  await h.sync();
  assert.equal(h.reqs().length, 1);
  assert.equal(h.reqs()[0].wantAgent.parameters.hitaReminderFireAt, study.from - 10 * minute);
  study.personalReminderMinutes = -1;
  await h.sync();
  assert.equal(h.reqs().length, 0);
});

test('course, exam, booking and task agents share the same chronological queue and refill vacated slots', async t => {
  const h = await setup(t);
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  h.state.events = Array.from({ length: 70 }, (_, i) => h.event('c' + i, 120 + i));
  h.state.events.push(h.event('exam', 80, { type: 'EXAM' }));
  h.state.tasks = [taskAt(h, 'manual', 2), taskAt(h, 'online', 7, 'grader')];
  h.state.bookings = [h.event('library-booking-notify-a', 20, { type: 'OTHER' })];
  await h.sync();
  assert.equal(h.agentRows.size, 64);
  assert.deepEqual(h.reqs().slice(0, 4).map(r => r.wantAgent.parameters.hitaReminderFireAt),
    [2, 5, 7, 20].map(offset => h.start + offset * minute));
  h.state.tasks.pop();
  await h.sync();
  assert.equal(h.agentRows.size, 64);
  assert.ok(h.reqs().some(r => r.wantAgent.parameters.hitaReminderEventId === 'c60'));
});

test('reserved task alerts do not repeat in the fallback loop after the OS notification is dismissed', async t => {
  const h = await setup(t);
  const { LearningTaskReminders } = h.load('feature/learning/LearningTaskReminders.ets');
  const manual = taskAt(h, 'manual', 3);
  h.state.tasks = [manual, taskAt(h, 'remote', 4, 'rain')];
  await h.sync();
  h.clock.mock.mockImplementation(() => h.start + 5 * minute);
  h.agentRows.clear();
  await h.sync();
  const reserved = new Set((await h.store.reservations()).map(row => row.key));
  await LearningTaskReminders.refresh(ctx, reserved);
  assert.equal(manual.notifiedAt, manual.remindAt);
  assert.equal(h.published.length, 0);
  h.state.tasks.push(taskAt(h, 'remote-late', 1, 'rain'));
  await h.sync(); await h.sync();
  assert.equal(h.published.length, 1);
  assert.equal(h.published[0].wantAgent.wants[0].parameters.hitaLearningTaskId, 'remote-late');
  h.state.tasks = [];
  await h.sync();
  assert.equal(h.published.length, 0, 'disconnect must also cancel a catch-up notification');
  assert.deepEqual(await h.store.reservations(), []);
});

test('course reminders include an illustration and disappear five minutes after class starts', async t => {
  const h = await setup(t, true);
  // Explicitly exercise the separate, disabled-by-default exam path as well.
  h.load('feature/timetable/data/ReminderLivePlan.ets').EXAM_LIVE_ENABLED = true;
  const { COURSE_LIVE_ID: course, EXAM_LIVE_ID: exam } = h.load('feature/timetable/data/ReminderLiveView.ets');
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  await h.store.saveLeadMinutes(4); await h.store.saveExamLeadMinutes(9);
  h.state.events = [h.event('course', 75), h.event('exam', 80, { type: 'EXAM' })];
  const at = async minutes => {
    h.clock.mock.mockImplementation(() => h.start + minutes * minute);
    await h.sync();
  };
  await at(70); assert.equal(h.state.live.size, 0);
  const fire = h.start + 71 * minute;
  assert.deepEqual(h.reqs().map(r => r.wantAgent.parameters.hitaReminderFireAt), [fire, fire]);
  assert.deepEqual([...h.state.jobs.values()].map(j => j.parameters.at), [String(fire)]);
  await at(71);
  for (const [id, minutes] of [[course, 4], [exam, 9]]) {
    const view = h.state.live.get(id);
    assert.equal(view.liveViewData.capsule.backgroundColor, '#ff000000');
    assert.equal(view.liveViewData.capsule.type, 2);
    assert.equal(view.liveViewData.capsule.isCountdown, true);
    assert.equal(view.liveViewData.capsule.time, minutes * minute);
    assert.deepEqual(view.timer.capsuleCountdownPreset, id === course ?
      { presetTitle: '上课中', presetContent: 'A101' } : { presetTitle: '考试中', presetContent: '08:05 结束' });
    if (id === course) {
      assert.equal(view.timer.time, minutes * minute);
      assert.equal(view.timer.isCountdown, true);
      assert.deepEqual(view.liveViewData.primary.content, [{ text: 'A101 · 07:15 上课' }]);
      assert.deepEqual(view.liveViewData.primary.extensionData, { type: 3, pic: 'course_live_picture.png' });
    }
    assert.equal(view.liveViewData.primary.keepTime, 0);
    assert.equal(view.liveViewData.primary.aliveTime, (minutes + (id === course ? 5 : 45)) * 60);
  }
  await at(75);
  const ongoing = h.state.live.get(course);
  assert.equal(ongoing.liveViewData.capsule.type, 1);
  assert.equal(ongoing.liveViewData.capsule.title, '上课中');
  assert.equal(ongoing.liveViewData.capsule.content, 'A101');
  assert.equal(ongoing.liveViewData.primary.aliveTime, 300);
  assert.deepEqual(ongoing.liveViewData.primary.content, [{ text: 'A101' }]);
  assert.deepEqual(ongoing.liveViewData.primary.extensionData, { type: 3, pic: 'course_live_picture.png' });
  assert.doesNotMatch(JSON.stringify(ongoing), /下课/);
  assert.equal(ongoing.timer, undefined);
  assert.doesNotMatch(ongoing.liveViewData.primary.content[0].text, /剩余|距上课|placeholder/);
  await at(79);
  assert.equal(h.state.live.get(course), ongoing);
  await at(80);
  assert.equal(h.state.live.has(course), false);
  const inExam = h.state.live.get(exam);
  assert.equal(inExam.liveViewData.capsule.backgroundColor, '#ff000000');
  assert.equal(inExam.liveViewData.capsule.title, '考试中');
  assert.equal(inExam.liveViewData.primary.clickAction.wants[0].parameters.hitaReminderEventId, 'exam');
  await at(120); assert.equal(h.state.live.has(course), false); assert.ok(h.state.live.has(exam));
  await at(125); assert.equal(h.state.live.size, 0); assert.equal(h.state.jobs.size, 0);
});

const demoUrl = 'https://demo.example.org/live/sync';
const productionUrl = 'https://api.example.org/live/sync';
function cloudFixture(h, debug, production = '', demo = '') {
  h.state.debug = debug;
  const mod = h.load('feature/timetable/data/CloudLiveReminders.ets');
  mod.LIVE_SYNC_URL = production;
  mod.LIVE_DEMO_SYNC_URL = demo;
  return mod.CloudLiveReminders;
}

test('cloud endpoints fail closed, including legacy grants, redirects and accidentally shared URLs', async t => {
  const h = await setup(t);
  await h.store.saveEnabled(true);
  h.state.events = [h.event('real', 45)];
  h.prefs.get('hitanext_store').set('cloud_live_reminder_allowed', true);
  assert.equal(await h.store.cloudAllowed(), false);
  const cloud = cloudFixture(h, false, productionUrl);
  await h.sync(); await cloud.queue;
  assert.equal(h.state.tokenCalls, 0);
  assert.equal(cloud.lastStatus(), '');
  await h.store.saveCloudAllowed(true);
  for (const args of [[false, '', demoUrl], [true, productionUrl, ''], [true, demoUrl, demoUrl],
    [false, 'http://api.example.org/sync'], [true, '', demoUrl + '?redirect=x'], [false, 'https://bad@api.example.org/sync']]) {
    cloudFixture(h, ...args);
    cloud.listen(ctx, () => {});
    assert.equal(cloud.demoAvailable() || cloud.productionAvailable(), false);
    assert.match(await cloud.startDemo(ctx), /未配置/);
    await h.sync(); await cloud.queue;
    assert.equal(cloud.lastStatus(), '');
  }
  assert.equal(h.state.pushCallback, undefined);
  assert.equal(h.state.tokenCalls, 0);
  assert.equal(h.state.liveRequests.length, 0);
  assert.equal(h.agentRows.size, 1);
});

test('debug enrollment challenge only creates synthetic lessons, and revocation survives a late challenge', async t => {
  const h = await setup(t);
  const cloud = cloudFixture(h, true, '', demoUrl);
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  await h.store.saveCloudAllowed(true);
  h.state.events = [h.event('real', 40), h.event('exam', 80, { type: 'EXAM' })];
  let refresh;
  cloud.listen(ctx, () => { refresh = h.sync(); });
  h.state.liveReply = data => data.action === 'enroll' ? 'awaiting_device' : data.action ? 'registered' : 'saved';
  await h.sync(); await cloud.queue;
  assert.equal(h.state.tokenCalls, 0);
  assert.equal(cloud.lastStatus(), '');
  assert.match(await cloud.startDemo(ctx), /等待设备验证/);
  assert.match(cloud.lastStatus(), /等待设备验证/);
  const challenge = () => h.state.pushCallback({ data: JSON.stringify({ data: JSON.stringify({
    type: 'hita-enrollment', issuedAt: Date.now(), proof: 'a'.repeat(64) }) }) });
  challenge(); await refresh; await cloud.queue;
  assert.equal(cloud.lastStatus(), '已预约虚构课程');
  assert.deepEqual(h.state.liveRequests.map(r => r.data.action || r.data.kind), ['enroll', 'confirm', 'course']);
  const lesson = h.state.liveRequests[2].data;
  assert.equal(lesson.name, '实况窗测试课程');
  assert.equal(lesson.place, '示例教室');
  assert.equal(lesson.start, h.start + 3 * minute);
  assert.equal(lesson.end, h.start + 6 * minute);
  assert.equal(lesson.leadMinutes, 2);
  assert.match(await cloud.cancelDemo(ctx), /已取消/);
  assert.equal(cloud.lastStatus(), '已取消调测预约');
  challenge(); await refresh; await cloud.queue;
  assert.equal(cloud.lastStatus(), '');
  assert.equal(h.state.liveRequests.length, 4);
  assert.deepEqual(h.state.liveRequests[3].data, { ...lesson, enabled: false });
  assert.ok(h.state.liveRequests.every(r => r.url === demoUrl && r.redirects === 0));
  assert.equal(h.state.live.size, 0);
  assert.equal(h.agentRows.size, 2);
});

test('production only sends near-term courses, cancels replaced slots before adding and never uploads exam data', async t => {
  const h = await setup(t);
  const cloud = cloudFixture(h, false, productionUrl, demoUrl);
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  await h.store.saveCloudAllowed(true);
  const course = h.event('a', 9);
  h.state.events = [course, h.event('later', 8 * 1440), h.event('exam', 20, { type: 'EXAM', name: '考试机密' })];
  await h.sync(); await cloud.queue;
  const requests = h.state.liveRequests;
  assert.equal(requests.length, 2);
  assert.equal(cloud.lastStatus(), '已同步 1 个课程预约');
  const lesson = requests[1].data;
  assert.equal(lesson.kind, 'course');
  assert.equal(lesson.name, course.name);
  assert.equal(lesson.start, course.from);
  assert.equal(h.state.live.size, 0);
  await h.load('feature/timetable/data/ReminderLiveScheduler.ets').ReminderLiveScheduler.refresh(ctx);
  await h.sync(); await cloud.queue;
  assert.equal(requests.length, 2);
  course.place = '新教室';
  await h.sync(); await cloud.queue;
  assert.deepEqual(requests[2].data, { ...lesson, enabled: false });
  const moved = requests[3].data;
  assert.notEqual(moved.activityId, lesson.activityId);
  assert.equal(moved.place, course.place);
  await h.store.saveCloudAllowed(false);
  const calls = h.state.tokenCalls;
  await h.sync(); await cloud.queue;
  assert.deepEqual(requests[4].data, { ...moved, enabled: false });
  assert.equal(cloud.lastStatus(), '');
  assert.equal(h.state.tokenCalls, calls);
  assert.ok(requests.every(r => r.url === productionUrl));
  assert.doesNotMatch(JSON.stringify(requests), /考试机密|张老师|term-a/);
});

test('after a lost server response a demo can still be revoked, and a failed cancellation retries the same ID', async t => {
  const h = await setup(t);
  const cloud = cloudFixture(h, true, '', demoUrl);
  h.state.liveReply = data => {
    if (data.action) return 'registered';
    throw new Error('response lost');
  };
  assert.match(await cloud.startDemo(ctx), /同步失败/);
  assert.match(cloud.lastStatus(), /同步失败/);
  const plan = h.state.liveRequests[1].data;
  assert.match(await cloud.cancelDemo(ctx), /撤销待同步/);
  assert.match(cloud.lastStatus(), /撤销待同步/);
  h.state.liveReply = undefined;
  await h.sync(); await cloud.queue;
  assert.equal(cloud.lastStatus(), '已取消调测预约');
  await h.sync(); await cloud.queue;
  assert.equal(cloud.lastStatus(), '');
  assert.deepEqual(h.state.liveRequests.slice(2).map(r => r.data),
    [{ ...plan, enabled: false }, { ...plan, enabled: false }]);
  assert.equal(h.state.tokenCalls, 1);
});

test('disabling every reminder retries cloud cancellations without registering again or claiming success', async t => {
  const h = await setup(t);
  const cloud = cloudFixture(h, false, productionUrl);
  await h.store.saveEnabled(true);
  await h.store.saveCloudAllowed(true);
  h.state.events = [h.event('a', 45)];
  h.state.liveReply = data => data.action ? 'registered' : 'scene_unavailable';
  await h.sync(); await cloud.queue;
  assert.equal(cloud.lastStatus(), '课程实况窗服务尚未开放');
  h.state.liveReply = undefined;
  await h.sync(); await cloud.queue;
  assert.equal(cloud.lastStatus(), '已同步 1 个课程预约');
  const plan = h.state.liveRequests.at(-1).data;
  await h.store.saveEnabled(false);
  await h.store.saveExamEnabled(false);
  h.state.liveReply = () => { throw new Error('service unavailable'); };
  await h.sync(); await cloud.queue;
  assert.equal(h.agentRows.size, 0);
  assert.match(cloud.lastStatus(), /撤销待同步/);
  assert.deepEqual(h.state.liveRequests.at(-1).data, { ...plan, enabled: false });
  h.state.liveReply = undefined;
  await h.sync(); await cloud.queue;
  assert.equal(cloud.lastStatus(), '');
  assert.equal(h.state.tokenCalls, 1);
  assert.deepEqual(h.state.liveRequests.at(-1).data, { ...plan, enabled: false });
});

test('course-only access leaves exam notifications alone and clears a short lesson at its own end', async t => {
  const h = await setup(t, true);
  await h.store.saveEnabled(true);
  await h.store.saveExamEnabled(true);
  const { COURSE_LIVE_ID: course, EXAM_LIVE_ID: exam } = h.load('feature/timetable/data/ReminderLiveView.ets');
  await h.store.saveLeadMinutes(2);
  await h.store.saveExamLeadMinutes(3);
  h.state.events = [h.event('lesson', 3, { place: '哈尔滨工业大学（威海校区） · 正心楼 A305', to: h.start + 5 * minute }),
    h.event('paper', 4, { type: 'EXAM' })];
  await h.sync();
  assert.equal(h.agentRows.size, 2);
  h.clock.mock.mockImplementation(() => h.start + minute);
  await h.sync();
  assert.equal(h.state.live.has(exam), false);
  assert.equal(h.state.live.get(course).liveViewData.capsule.content, '正心楼A305');
  assert.equal(h.state.live.get(course).liveViewData.primary.aliveTime, 240);
  h.clock.mock.mockImplementation(() => h.start + 4 * minute);
  await h.sync();
  assert.equal(h.state.live.size, 1);
  assert.equal(h.state.live.get(course).liveViewData.primary.aliveTime, 60);
  h.clock.mock.mockImplementation(() => h.start + 5 * minute);
  await h.sync();
  assert.equal(h.state.live.size, 0);
});

test('a delayed wake cannot start a card with under 15 seconds left or revive it after cutoff', async t => {
  const h = await setup(t, true);
  await h.store.saveEnabled(true);
  h.state.events = [h.event('late', 10)];
  for (const ms of [15 * minute - 14999, 15 * minute, 20 * minute, 55 * minute]) {
    h.clock.mock.mockImplementation(() => h.start + ms);
    await h.sync();
    assert.equal(h.state.live.size, 0);
  }
});

test('cloud does not enroll or publish after the first five minutes of an ongoing course', async t => {
  const h = await setup(t);
  const cloud = cloudFixture(h, false, productionUrl);
  await h.store.saveEnabled(true);
  await h.store.saveCloudAllowed(true);
  h.state.events = [h.event('ongoing', 10)];
  h.clock.mock.mockImplementation(() => h.start + 15 * minute);
  await h.sync(); await cloud.queue;
  assert.equal(h.state.tokenCalls, 0);
  assert.equal(h.state.liveRequests.length, 0);
});

test('cloud rejects courses beyond eight hours but preserves ordinary reminders', async t => {
  const h = await setup(t);
  const cloud = cloudFixture(h, false, productionUrl);
  await h.store.saveEnabled(true);
  await h.store.saveCloudAllowed(true);
  await h.store.saveLeadMinutes(120);
  h.state.events = [h.event('long', 125, { to: h.start + 606 * minute }),
    h.event('overlong', 700, { to: h.start + 1200 * minute })];
  await h.sync(); await cloud.queue;
  assert.equal(cloud.lastStatus(), '近 7 天暂无可预约的课程');
  assert.equal(h.agentRows.size, 2);
  assert.equal(h.state.tokenCalls, 0);
  const allowed = h.event('boundary', 1250, { to: h.start + 1730 * minute });
  h.state.events.push(allowed);
  await h.sync(); await cloud.queue;
  assert.equal(h.state.liveRequests.length, 2);
  assert.equal(h.state.liveRequests[1].data.start, allowed.from);
  assert.equal(h.state.liveRequests[1].data.leadMinutes, 120);
  assert.equal(cloud.lastStatus(), '已同步 1 个课程预约');
  assert.equal(h.agentRows.size, 3);
});

test('automatic live views stay disabled even with an old saved switch value', async t => {
  const h = await setup(t);
  await h.store.saveEnabled(true); await h.store.saveExamEnabled(true);
  h.prefs.get('hitanext_store').set('timetable_live_view_enabled', true);
  h.state.events = [h.event('class', 30), h.event('exam', 45, { type: 'EXAM' })];
  await h.sync();
  assert.equal((await h.store.options()).liveViews, false);
  assert.equal(h.state.live.size, 0); assert.equal(h.state.jobs.size, 0);
  assert.ok(h.agentCalls.length > 0);
});

test('the system capsule counts to the start; ongoing capsules show the end time as expanded minutes change', async t => {
  const h = await setup(t, true);
  h.load('feature/timetable/data/ReminderLivePlan.ets').EXAM_LIVE_ENABLED = true;
  const { ReminderLiveScheduler: scheduler } = h.load('feature/timetable/data/ReminderLiveScheduler.ets');
  const { EXAM_LIVE_ID: id } = h.load('feature/timetable/data/ReminderLiveView.ets');
  await h.store.saveExamEnabled(true);
  h.state.events = [h.event('exam', 2, { type: 'EXAM', name: '高等数学', place: '正心楼301' })];
  const view = () => h.state.live.get(id).liveViewData;
  await h.sync();
  assert.equal(view().capsule.time, 2 * minute);
  assert.deepEqual(h.state.live.get(id).timer.capsuleCountdownPreset, { presetTitle: '考试中', presetContent: '06:47 结束' });
  assert.equal(view().capsule.content, '正心楼301');
  assert.equal(view().primary.title, '即将考试 · 高等数学');
  assert.deepEqual(view().primary.content, [{ text: '2分钟后开考 · 正心楼301 · 06:02 开考' }]);
  h.clock.mock.mockImplementation(() => h.start + minute);
  await h.sync();
  assert.equal(view().capsule.time, minute);
  await scheduler.refresh(ctx, 7601);
  assert.deepEqual(view().primary.content, [{ text: '1分钟后开考 · 正心楼301 · 06:02 开考' }]);
  assert.equal(view().capsule.content, '正心楼301');
  h.clock.mock.mockImplementation(() => h.start + 2 * minute);
  await scheduler.refresh(ctx, 7602);
  assert.equal(view().capsule.title, '考试中');
  assert.equal(view().capsule.content, '06:47 结束');
  assert.equal(view().primary.title, '考试中 · 高等数学');
  assert.deepEqual(view().primary.content, [{ text: '剩余45分钟 · 正心楼301 · 06:47 结束' }]);
  h.clock.mock.mockImplementation(() => h.start + 3 * minute);
  await h.sync();
  assert.equal(view().capsule.content, '06:47 结束');
  assert.deepEqual(view().primary.content, [{ text: '剩余44分钟 · 正心楼301 · 06:47 结束' }]);
});

test('a delayed system wake reads the latest timetable and switches and never revives an ended exam', async t => {
  const h = await setup(t, true);
  h.load('feature/timetable/data/ReminderLivePlan.ets').EXAM_LIVE_ENABLED = true;
  const { ReminderLiveScheduler: scheduler } = h.load('feature/timetable/data/ReminderLiveScheduler.ets');
  const { COURSE_LIVE_ID: course, EXAM_LIVE_ID: exam } = h.load('feature/timetable/data/ReminderLiveView.ets');
  await h.store.saveExamEnabled(true); await h.store.saveEnabled(true);
  h.state.events = [h.event('a', 75), h.event('b', 75, { type: 'EXAM' })];
  await h.sync();
  const job = [...h.state.jobs.values()][0];
  h.clock.mock.mockImplementation(() => h.start + 79 * minute);
  await scheduler.refresh(ctx, job.workId);
  h.state.jobs.delete(job.workId);
  assert.equal(h.state.live.get(exam).liveViewData.capsule.title, '考试中');
  assert.equal(h.state.live.get(course).liveViewData.capsule.title, '上课中');
  await h.store.saveExamEnabled(false); await h.sync();
  assert.ok(h.state.live.has(course)); assert.ok(!h.state.live.has(exam));
  h.state.events = []; await scheduler.refresh(ctx);
  assert.equal(h.state.live.size, 0); assert.equal(h.state.jobs.size, 0);
  h.state.events = [h.event('ended', 1, { type: 'EXAM' })];
  await h.store.saveExamEnabled(true); await scheduler.refresh(ctx, job.workId);
  assert.equal(h.state.live.size, 0);
});

test('live entitlement errors do not interfere with OS agent delivery', async t => {
  const h = await setup(t, true);
  h.state.liveError = Object.assign(new Error('not entitled'), { code: 1003500005 });
  await h.store.saveEnabled(true); await h.store.saveLeadMinutes(5);
  h.state.events = [h.event('a', 8), h.event('b', 4)];
  assert.equal((await h.sync()).error, '');
  assert.equal(h.state.live.size, 0); assert.equal(h.agentRows.size, 1);
});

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
  h.state.api = 26;
  h.agentRows.set(1000, { groupId: 'other-feature', notificationId: 1 });
  h.state.events = Array.from({ length: 80 }, (_, i) => h.event('c' + i, 180 + i));
  h.state.events.push(h.event('exam', 240, { type: 'EXAM' }));
  await h.sync(); assert.equal(h.agentRows.size, 64); assert.ok(h.agentRows.has(1000));
  assert.ok(h.reqs().some(r => r.wantAgent?.parameters.hitaReminderEventId === 'exam'));
  assert.ok(!h.reqs().some(r => r.wantAgent?.parameters.hitaReminderEventId === 'c62'));
  h.state.events.shift(); await h.sync();
  assert.ok(h.reqs().some(r => r.wantAgent?.parameters.hitaReminderEventId === 'c62'));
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

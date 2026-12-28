const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main');
function load(file, overrides = {}, cache = new Map()) {
  file = path.resolve(root, 'ets', file);
  if (cache.has(file)) return cache.get(file).exports;
  const module = { exports: {} };
  cache.set(file, module);
  const code = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', code)(name => {
    if (overrides[name]) return overrides[name];
    if (name === '@kit.PerformanceAnalysisKit') return { hilog: { warn() {} } };
    if (name.startsWith('@kit.')) return {};
    return load(path.resolve(path.dirname(file), name + '.ets'), overrides, cache);
  }, module, module.exports);
  return module.exports;
}
const { NextClassModel } = load('feature/widget/NextClassModel.ets');
const { WidgetAgenda, WidgetTab } = load('feature/widget/WidgetAgenda.ets');
const { WidgetWeek } = load('feature/widget/WidgetWeek.ets');
const now = new Date(2026, 9, 16, 8, 0).getTime();
const minute = 60000;
const course = (id, offset, overrides = {}) => ({
  id, type: 'CLASS', name: '高等数学', place: '正心楼 101', teacher: '王老师',
  from: now + offset * minute, to: now + (offset + 45) * minute, ...overrides
});
function view(events, at = now, exists = true) {
  const data = NextClassModel.snapshot(events, exists, now);
  return NextClassModel.view(data.scheduleJson, data.hasTimetable, data.dataState, at);
}
test('the large picker starts on Sunday and includes empty days, while the compact picker keeps Monday first', () => {
  const at = new Date(2026, 10, 30, 10).getTime(); // Monday, crossing into December
  const { EasTimetable } = load('common/model/timetable/TimetableModels.ets');
  const timetable = new EasTimetable();
  timetable.startTime = WidgetWeek.monday(at);
  timetable.endTime = WidgetWeek.dayOffset(at, 35);
  const time = (day, hour) => new Date(2026, 10, 30 + day, hour).getTime();
  const event = (id, day, start, end, type = 'CLASS') =>
    course(id, 0, { from: time(day, start), to: time(day, end), type });
  const packet = WidgetWeek.pack([event('sunday', -1, 8, 9), event('finished', 0, 8, 10),
    event('exam', 1, 14, 16, 'EXAM'), event('active', 0, 9, 11), event('first', 1, 8, 10)], at, timetable);
  const large = (time) => WidgetWeek.view(packet, true, 'ready', time, true);
  const view = large(at);
  assert.equal(view.today, 1);
  assert.deepEqual(view.days.map(d => d.numeral), ['29', '30', '1', '2', '3', '4', '5']);
  assert.deepEqual(view.days.map(d => d.items.map(i => i.id)),
    [['sunday'], ['finished', 'active'], ['first', 'exam'], [], [], [], []]);
  assert.deepEqual(view.days[1].items.map(i => i.status), ['已结束', '进行中']);
  assert.equal(view.days[2].items[1].exam, true);
  assert.equal(view.nextChange, time(0, 11));
  const ended = large(time(0, 11));
  assert.equal(ended.days[1].hasEvents, true);
  assert.deepEqual(ended.days[1].items.map(i => [i.id, i.status]), [['finished', '已结束'], ['active', '已结束']]);
  assert.equal(ended.nextChange, time(1, 0));
  assert.equal(ended.days[3].hasEvents, false);
  const compact = WidgetWeek.view(packet, true, 'ready', at);
  assert.equal(compact.today, 0);
  assert.deepEqual(compact.days.map(d => d.numeral), ['30', '1', '2', '3', '4', '5', '6']);
  assert.deepEqual(compact.days[0].items.map(i => i.id), ['finished', 'active']);
  assert.equal(WidgetWeek.termLabel(view.days[0]), '11月');
  assert.equal(WidgetWeek.termLabel(compact.days[0]), '11月  ·  第1周');
  assert.equal(WidgetWeek.termLabel(compact.days[1]), '12月  ·  第1周');
  assert.equal(WidgetWeek.termLabel(compact.days[1]), WidgetWeek.termLabel(view.days[2]));
});
test('periods belong only to classes with valid numbers and the teaching week follows each selected date', () => {
  const { EasTimetable } = load('common/model/timetable/TimetableModels.ets');
  const term = new EasTimetable();
  term.startTime = WidgetWeek.monday(now);
  term.endTime = WidgetWeek.dayOffset(term.startTime, 90);
  const events = [[1, 1], [3, 4], [3, 0], [0, 1], [4, 3], [2, 2], [2.5, 3]].map(([fromNumber, lastNumber], i) =>
    course(String(i), 10 * (i + 1), { fromNumber, lastNumber, type: i === 5 ? 'EXAM' : 'CLASS' }));
  const week = WidgetWeek.view(WidgetWeek.pack(events, now, term), true, 'ready', now, true);
  assert.deepEqual(week.days[week.today].items.map(item => item.period), ['第1节', '第3–4节', '', '', '', '', '']);
  assert.equal(week.days[0].teachingWeek, 0); // Sunday before term
  assert.equal(week.days[1].teachingWeek, 1);
  const saturday = WidgetWeek.dayOffset(term.startTime, 12);
  const following = WidgetWeek.view(WidgetWeek.pack([], saturday, term), true, 'ready', saturday, true);
  assert.deepEqual(following.days.map(d => d.teachingWeek), [1, 2, 2, 2, 2, 2, 2]);
  const sunday = WidgetWeek.view(WidgetWeek.pack([], saturday, term), true, 'ready', WidgetWeek.dayOffset(saturday, 1), true);
  assert.deepEqual(sunday.days.map(d => d.teachingWeek), [2, 3, 3, 3, 3, 3, 3]);
  assert.equal(WidgetWeek.view(WidgetWeek.pack([], now), true, 'ready', now, true).days[1].teachingWeek, 0);
});
test('the course block joins only recorded room and teacher, and changes state at the start and end', () => {
  const past = WidgetWeek.dayOffset(now, -1);
  const packet = WidgetWeek.pack([
    course('past', 0, { from: past + minute, to: past + 2 * minute, place: ' A509 ', teacher: ' 张彪 ' }),
    course('soon', 10, { teacher: ' NULL ' }), course('later', 80, { place: ' ' })
  ], now);
  const viewAt = t => WidgetWeek.view(packet, true, 'ready', t, true);
  const initial = viewAt(now);
  const previous = initial.days[initial.today - 1].items[0];
  assert.equal(previous.status, '已结束');
  assert.equal(WidgetWeek.subtitle(previous), 'A509 · 张彪');
  const [soon, later] = initial.days[initial.today].items;
  assert.equal(soon.status, '未开始');
  assert.equal(WidgetWeek.subtitle(soon), '正心楼 101');
  assert.equal(WidgetWeek.subtitle(later), '王老师');
  assert.equal(initial.nextChange, soon.start);
  const started = viewAt(soon.start);
  assert.equal(started.days[started.today].items[0].status, '进行中');
  assert.equal(started.nextChange, soon.end);
  const ended = viewAt(soon.end);
  assert.deepEqual(ended.days[ended.today].items.map(i => [i.id, i.status]), [['soon', '已结束'], ['later', '未开始']]);
  assert.equal(ended.nextChange, later.start);
});
test('Saturday keeps seven dates and the strip rolls over at midnight across the new year', () => {
  const at = new Date(2022, 11, 31, 23).getTime();
  const tomorrow = WidgetWeek.dayOffset(at, 1);
  const packet = WidgetWeek.pack([course('newyear', 0, { from: tomorrow, to: tomorrow + minute }),
    course('overnight', 0, { from: at - minute, to: tomorrow + 2 * minute })], at);
  const saturday = WidgetWeek.view(packet, true, 'ready', at, true);
  assert.equal(saturday.today, 6);
  assert.equal(saturday.nextChange, tomorrow);
  assert.deepEqual(saturday.days.map(d => d.numeral), ['25', '26', '27', '28', '29', '30', '31']);
  const sunday = WidgetWeek.view(packet, true, 'ready', tomorrow, true);
  assert.deepEqual(sunday.days.map(d => d.numeral), ['1', '2', '3', '4', '5', '6', '7']);
  assert.deepEqual(sunday.days[0].items.map(i => i.id), ['overnight', 'newyear']);
  const rollover = WidgetWeek.view(packet, true, 'ready', tomorrow + minute, true);
  assert.equal(rollover.today, 0);
  assert.deepEqual(rollover.days[0].items.map(i => [i.id, i.status]), [['overnight', '进行中'], ['newyear', '已结束']]);
  assert.equal(rollover.nextChange, tomorrow + 2 * minute);
});
test('calendar keeps seven selectable dates for an empty week, pending data and read errors', () => {
  const at = new Date(2026, 10, 29).getTime(); // Sunday
  const packet = WidgetWeek.pack([], at);
  const large = (json, exists = true, state = 'ready') => WidgetWeek.view(json, exists, state, at, true);
  assert.ok(large(packet).days.every(d => !d.hasEvents && d.items.length === 0));
  assert.equal(large(packet, false).message, '还没有课表');
  assert.equal(large(packet, true, 'loading').message, '正在读取课表');
  assert.equal(large('{').message, '课表暂不可用');
  assert.equal(large('{').days.length, 7);
  assert.equal(WidgetWeek.view(packet, true, 'ready', WidgetWeek.dayOffset(at, 1), true).stale, true);
  const oldPacket = JSON.stringify({ monday: WidgetWeek.monday(at), items: [] });
  assert.equal(large(oldPacket).stale, true);
  assert.equal(WidgetWeek.view(oldPacket, true, 'ready', at).stale, false);
});
test('prefers an ongoing class over the next class and excludes exams and invalid events', () => {
  const result = view([course('late', 90), course('exam', 1, { type: 'EXAM' }),
    course('started', -10, { name: '当前课程', teacher: '李老师', place: '博学楼 101' }),
    course('negative', 2, { to: now }), course('bad', NaN),
    course('next', 15, { name: '大学物理', teacher: '陈老师', place: '格物楼 202' })]);
  assert.equal(result.title, '当前课程');
  assert.equal(result.isOngoing, true);
  assert.equal(result.countdown, '35分');
  assert.equal(result.countdownUnit, '后下课');
  assert.ok(Math.abs(result.progressPercent - (10 / 45 * 100)) < 0.001);
  assert.equal(result.place, '博学楼 101');
  assert.equal(result.teacher, '李老师');
  assert.equal(result.timeLabel, '今天 07:50–08:35');
});
test('cached payload shows ongoing course progress and advances when the class ends', () => {
  const events = [course('one', -30, { place: '正心楼 101', teacher: '王老师' }),
    course('two', 30, { name: '英语', place: '格物楼 202', teacher: '陈老师' })];
  const current = view(events);
  assert.equal(current.title, '高等数学');
  assert.equal(current.isOngoing, true);
  assert.equal(current.countdown, '15分');
  assert.equal(current.countdownUnit, '后下课');
  assert.ok(Math.abs(current.progressPercent - (30 / 45 * 100)) < 0.001);
  assert.equal(current.place, '正心楼 101');
  assert.equal(current.teacher, '王老师');
  const next = view(events, now + 15 * minute);
  assert.equal(next.title, '英语');
  assert.equal(next.isOngoing, false);
  assert.equal(next.countdown, '15分');
  assert.equal(next.countdownUnit, '后上课');
  assert.equal(next.place, '格物楼 202');
  assert.equal(next.teacher, '陈老师');
  const started = view(events, now + 30 * minute);
  assert.equal(started.title, '英语');
  assert.equal(started.isOngoing, true);
  assert.equal(started.countdown, '45分');
  assert.equal(started.countdownUnit, '后下课');
  assert.equal(started.progressPercent, 0);
  assert.equal(started.place, '格物楼 202');
  assert.equal(started.teacher, '陈老师');
  const lastMoment = view(events, now + 15 * minute - 1);
  assert.equal(lastMoment.title, '高等数学');
  assert.equal(lastMoment.place, '正心楼 101');
  assert.equal(lastMoment.teacher, '王老师');
  const liveTick = view(events, now + 30 * minute + 1000);
  assert.ok(liveTick.progressPercent > started.progressPercent);
  assert.equal(liveTick.countdown, '45分');
});
test('rounds up partial minutes and displays hours, days and cross-day start times', () => {
  assert.equal(view([course('one', 0.1)]).countdown, '1分');
  assert.equal(view([course('hour', 61)]).countdown, '1时1分');
  assert.equal(view([course('whole', 120)]).countdown, '2时');
  assert.equal(view([course('long', -10, { to: now + 119 * minute })]).countdown, '1时59分');
  assert.equal(view([course('tomorrow', 1440)]).title, '暂无待上课程');
  assert.equal(view([course('later', 2880 + 60)]).title, '暂无待上课程');
});

test('only displays the earliest upcoming class from the current calendar day', () => {
  const result = view([course('tomorrow', 1440), course('today', 90)]);
  assert.equal(result.title, '高等数学');
  assert.equal(result.countdown, '1时30分');
});
test('uses the same latest-starting ongoing class when course times overlap', () => {
  const result = view([
    course('earlier', -30, { name: '前一节', place: '旧地点', teacher: '旧教师' }),
    course('latest', -10, { name: '正在上的课', place: '新地点', teacher: '新教师' }),
    course('next', 10, { name: '下一节课', place: '下一地点', teacher: '下一教师' })
  ]);
  assert.equal(result.title, '正在上的课');
  assert.equal(result.place, '新地点');
  assert.equal(result.teacher, '新教师');
  assert.equal(result.isOngoing, true);
});
test('represents no timetable, no upcoming classes, loading and read failures separately', () => {
  assert.equal(view([], now, false).title, '还没有课表');
  assert.equal(view([]).title, '暂无待上课程');
  assert.equal(NextClassModel.view('[]', false, 'loading', now).title, '正在读取课表');
  assert.equal(NextClassModel.view('[]', false, 'error', now).title, '课表暂不可用');
  assert.equal(NextClassModel.view('bad json', true, 'ready', now).title, '课表暂不可用');
  assert.equal(NextClassModel.view('{}', true, 'ready', now).title, '课表暂不可用');
});
test('uses fallbacks for missing fields and never exposes credentials in its bounded payload', () => {
  const result = view([course('one', 10, { name: ' NULL ', place: ' ', teacher: '' })]);
  assert.equal(result.title, '未命名课程');
  assert.equal(result.place, '地点待定');
  assert.equal(result.teacher, '教师待定');
  const events = Array.from({ length: 90 }, (_, i) => course(String(i), i + 1, { cookie: 'secret' }));
  const snapshot = NextClassModel.snapshot(events, true, now);
  assert.equal(JSON.parse(snapshot.scheduleJson).length, 64);
  assert.ok(!snapshot.scheduleJson.includes('cookie'));
  assert.ok(!snapshot.scheduleJson.includes('secret'));
  assert.equal(NextClassModel.snapshot(events, false, now).scheduleJson, '[]');
});
test('only copies the selected timetable event fields into the service-card payload', () => {
  const selected = course('selected-course', 10, {
    timetableId: 'selected', place: '课表地点 A101', teacher: '课表教师'
  });
  const other = course('other-course', 12, {
    timetableId: 'other', place: '其他地点 B202', teacher: '其他教师'
  });
  const payload = JSON.parse(NextClassModel.snapshot([selected, other], true, now, 'selected').scheduleJson);
  assert.deepEqual(payload.map(item => item.id), ['selected-course']);
  const result = NextClassModel.view(JSON.stringify(payload), true, 'ready', now);
  assert.equal(result.place, '课表地点 A101');
  assert.equal(result.teacher, '课表教师');
  assert.equal(result.timeLabel, '今天 08:10–08:55');
});
test('reads the chosen timetable, falls back when deleted, and never requests academic login', async () => {
  let selected = 'chosen';
  let exists = true;
  const readIds = [];
  const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {
    '../../common/db/RdbHelper': { RdbHelper: { getInstance: () => ({
      init: async () => {},
      getTimetableById: async id => exists ? { id } : undefined,
      getUpcomingExams: async time => [course('exam', 1, { type: 'EXAM', from: time, to: time + minute })],
      getLearningTasks: async includePlatforms => [
        { id: 'work', completedAt: 0, dueAt: 0, title: '复习电路' },
        ...(includePlatforms ? [{ id: 'remote-rain-demo', platform: 'rain', completedAt: 0, dueAt: Date.now() + minute,
          title: '单元测验', courseName: '模拟课', platformLink: 'private-url', note: 'private-note' }] : [])
      ],
      getEventsOfTimetable: async id => {
        readIds.push(id);
        const liveNow = Date.now();
        return [
          course('selected-course', 10, {
            timetableId: id, place: '当前课表地点', teacher: '当前课表教师',
            from: liveNow + 10 * minute, to: liveNow + 55 * minute
          }),
          course('other-course', 12, {
            timetableId: 'other', place: '错课表地点', teacher: '错课表教师',
            from: liveNow + 12 * minute, to: liveNow + 57 * minute
          })
        ];
      }
    }) } },
    '../timetable/data/TimetableSelectionStore': { TimetableSelectionStore: {
      getInstance: () => ({ init: async () => {}, load: async () => 'stale-cache' }),
      loadLatest: async () => selected
    } },
    '../timetable/data/TimetableResolver': { TimetableResolver: { getForDisplay: async () => ({ id: 'fallback' }) } }
  });
  const chosenSnapshot = await service.load({}, true);
  assert.equal(chosenSnapshot.dataState, 'ready');
  assert.equal(JSON.parse(chosenSnapshot.examJson)[0].id, 'exam');
  const tasks = JSON.parse(chosenSnapshot.taskJson);
  assert.deepEqual(tasks.map(task => task.id), ['remote-rain-demo', 'work']);
  assert.equal(tasks[0].detail, '雨课堂 · 模拟课');
  assert.doesNotMatch(chosenSnapshot.taskJson, /private-url|private-note/);
  const chosenView = NextClassModel.view(chosenSnapshot.scheduleJson, true, 'ready', Date.now());
  assert.equal(chosenView.place, '当前课表地点');
  assert.equal(chosenView.teacher, '当前课表教师');
  selected = 'switched';
  await service.load({}, true);
  exists = false;
  await service.load({}, true);
  assert.deepEqual(readIds, ['chosen', 'switched', 'fallback']);
  const source = fs.readFileSync(path.join(root, 'ets/feature/widget/NextClassWidgetService.ets'), 'utf8');
  assert.doesNotMatch(source, /EasApiClient|EasSessionStore|fetch/);
});

test('exam tab advances at the exact exam boundaries and retains future days', () => {
  const exam = (id, offset) => course(id, offset, { type: 'EXAM', examSource: 'private', name: id });
  const data = WidgetAgenda.exams([exam('tomorrow', 1440), course('class', 0), exam('past', -50),
    exam('first', -10), exam('second', 30)], now);
  assert.ok(!data.includes('private'));
  const read = at => WidgetAgenda.view(WidgetTab.EXAM, data, false, at);
  const first = read(now);
  assert.deepEqual(first.rows.map(row => [row.title, row.status]), [['first', '正在考试'], ['second', '即将考试']]);
  assert.equal(first.nextChange, now + 30 * minute);
  const after = read(now + 35 * minute);
  assert.deepEqual(after.rows.map(row => row.id), ['second', 'tomorrow']);
  assert.equal(after.rows[1].when, '明天 08:00–08:45');
  assert.equal(read(now + 1500 * minute).message, '暂无近期考试');
});

test('task tab orders actual deadlines, excludes completed work and projects only display fields', () => {
  const task = (id, dueAt, extra = {}) => ({ id, dueAt, title: id, completedAt: 0, createdAt: now,
    note: 'private', kind: 'HOMEWORK', courseName: '微积分', ...extra });
  const day = new Date(2026, 9, 16).getTime();
  const timed = task('timed', now + minute);
  const allDay = task('review', day, { allDay: true, kind: 'REVIEW', examName: '期中' });
  const undated = task('undated', 0);
  const tasks = WidgetAgenda.tasks([undated, allDay, timed, task('done', now - minute, { completedAt: now })]);
  assert.ok(!tasks.includes('private'));
  const read = (data, at) => WidgetAgenda.view(WidgetTab.TASK, data, false, at).rows;
  assert.deepEqual(read(tasks, now).map(row => [row.title, row.detail, row.status]), [
    ['timed', '作业 · 微积分', '今天截止'], ['review', '复习 · 期中', '今天截止'], ['undated', '作业 · 微积分', '待安排']]);
  assert.equal(read(tasks, now + minute + 1)[0].status, '已逾期');
  const nextDay = new Date(2026, 9, 17).getTime();
  assert.equal(read(tasks, nextDay - 1)[1].status, '今天截止');
  assert.equal(read(tasks, nextDay)[1].status, '已逾期');
  assert.equal(read(WidgetAgenda.tasks([undated]), now)[0].when, '未设截止时间');
  assert.equal(WidgetAgenda.view(WidgetTab.TASK, '[]', false, now).message, '没有未完成待办');
  assert.equal(WidgetAgenda.view(WidgetTab.TASK, '', false, now).message, '待办暂不可用');
});

test('a cached offline task card rolls expired Rain papers off at their deadline, including across midnight', () => {
  const due = new Date(2026, 11, 31, 23, 59).getTime();
  const task = (title, platform, platformKind, dueAt = due) => ({ id: title, title, platform, platformKind, dueAt,
    completedAt: 0, createdAt: 1, platformCourseId: 'private-id', platformLink: 'private-link' });
  const json = WidgetAgenda.tasks([task('quiz', 'rain', '测验'), task('paper', 'rain', '考试'),
    task('work', 'rain', ''), task('other', 'grader', '考试'), task('open', 'rain', '考试', 0)]);
  assert.doesNotMatch(json, /private/);
  const read = at => WidgetAgenda.view(WidgetTab.TASK, json, false, at);
  assert.equal(read(due - 1).nextChange, due);
  assert.equal(read(due - 1).rows.length, 5);
  assert.deepEqual(read(due).rows.map(row => row.id), ['work', 'other', 'open']);
  assert.deepEqual(read(due + 2 * minute).rows.map(row => row.status), ['已逾期', '已逾期', '待安排']);
});

test('scrollable task list includes every open item and breaks deadline ties by creation time', () => {
  const items = Array.from({ length: 18 }, (_, i) => ({ id: String(99-i), title: '任务 ' + i,
    dueAt: i % 3 === 0 ? 0 : now + (i % 2) * minute, createdAt: now + i, completedAt: 0 }));
  const rows = WidgetAgenda.view(WidgetTab.TASK, WidgetAgenda.tasks(items.slice().reverse()), false, now).rows;
  const order = [2,4,8,10,14,16,1,5,7,11,13,17,0,3,6,9,12,15];
  assert.deepEqual(rows.map(row => row.title), order.map(i => '任务 ' + i));
});
test('card-process refreshes bypass the stale per-process selection cache', async () => {
  const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {
    '@kit.FormKit': { formBindingData: { createFormBindingData: value => value }, formProvider: {
      updateForm: async () => {}
    } }
  });
  const calls = [];
  service.load = async (_context, fromCardProcess) => { calls.push(fromCardProcess); return { scheduleJson: '[]' }; };
  await service.refreshForm({}, 'card');
  assert.deepEqual(calls, [true]);
  // Evicting the shared preferences cache let detached instances flush the old selection back to disk,
  // so the card reads a mirror file that every selection write keeps current.
  const files = new Map();
  const fileIo = {
    OpenMode: { CREATE: 1, WRITE_ONLY: 2, TRUNC: 4 },
    accessSync: p => files.has(p),
    readTextSync: p => files.get(p),
    openSync: p => ({ fd: p }),
    writeSync: (fd, text) => files.set(fd, text),
    closeSync() {},
    renameSync: (from, to) => { files.set(to, files.get(from)); files.delete(from); }
  };
  const data = new Map([['active_timetable_id', 'old']]);
  const store = {
    get: async (key, fallback) => data.has(key) ? data.get(key) : fallback,
    put: async (key, value) => data.set(key, value),
    delete: async key => data.delete(key),
    flush: async () => {}
  };
  const { TimetableSelectionStore } = load('feature/timetable/data/TimetableSelectionStore.ets', {
    '@kit.CoreFileKit': { fileIo },
    '@kit.ArkData': { preferences: {
      removePreferencesFromCacheSync: () => assert.fail('the shared preferences cache must never be evicted'),
      getPreferences: async () => store
    } }
  });
  const context = { getApplicationContext: () => ({ filesDir: '/app' }) };
  assert.equal(await TimetableSelectionStore.loadLatest(context), '', 'no mirror yet');
  const selection = new TimetableSelectionStore();
  await selection.init(context);
  assert.equal(await TimetableSelectionStore.loadLatest(context), 'old', 'init seeds the mirror from preferences');
  await selection.save('latest');
  assert.equal(await TimetableSelectionStore.loadLatest(context), 'latest');
  assert.ok(!files.has('/app/active_timetable_id.txt.tmp'), 'writes go through a renamed temp file');
  await selection.clear();
  assert.equal(await TimetableSelectionStore.loadLatest(context), '');
});
test('refreshes each published card and tolerates a card removed during refresh', async () => {
  const published = [];
  const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {
    '@kit.FormKit': {
      formBindingData: { createFormBindingData: value => value },
      formProvider: {
        getPublishedRunningFormInfos: async () => [
          { formId: '1', formName: 'NextClassCard', moduleName: 'entry' },
          { formId: '2', formName: 'NextClassCard', moduleName: 'entry' },
          { formId: '3', formName: 'AnotherCard', moduleName: 'entry' }
        ],
        updateForm: async (id, data) => { published.push([id, data.dataState]); if (id === '1') throw Error('removed'); }
      }
    }
  });
  service.context = {};
  service.load = async () => ({ scheduleJson: '[]', dataState: 'ready', hasTimetable: false });
  await service.refreshAll();
  assert.deepEqual(published, [['1', 'ready'], ['2', 'ready']]);
});
test('connects saved timetable changes to the card refresh pipeline', () => {
  const timers = [];
  const originalSetTimeout = global.setTimeout;
  const originalClearTimeout = global.clearTimeout;
  global.setTimeout = callback => { timers.push(callback); return timers.length; };
  global.clearTimeout = () => {};
  try {
    const cache = new Map();
    const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {}, cache);
    const { ScheduleChangeSignal } = load('common/util/ScheduleChangeSignal.ets', {}, cache);
    let refreshes = 0;
    service.refreshAll = () => { refreshes++; return Promise.resolve(); };
    service.attach({ getApplicationContext: () => ({}) });
    assert.equal(timers.length, 1, 'attach schedules an initial card refresh');
    ScheduleChangeSignal.notify();
    assert.equal(timers.length, 2, 'a committed timetable change reschedules publication');
    timers[1]();
    assert.equal(refreshes, 1);
  } finally {
    global.setTimeout = originalSetTimeout;
    global.clearTimeout = originalClearTimeout;
  }
});
test('publishes edited teacher and place fields so the card follows the saved schedule', async () => {
  const published = new Map();
  const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {
    '@kit.FormKit': {
      formBindingData: { createFormBindingData: value => value },
      formProvider: {
        getPublishedRunningFormInfos: async () => [
          { formId: 'study', formName: 'NextClassCard', moduleName: 'entry' },
          { formId: 'progress', formName: 'LessonCountdownCard', moduleName: 'entry' }
        ],
        updateForm: async (id, data) => published.set(id, data)
      }
    }
  });
  service.context = {};
  service.backgroundFiles = () => undefined;
  const finished = course('finished', -80);
  const tomorrow = WidgetWeek.dayOffset(now, 1);
  const nextDay = course('tomorrow', 0, { from: tomorrow, to: tomorrow + minute });
  let currentEvents = [finished, course('active', -10, { place: '创建时地点', teacher: '创建时教师' }), nextDay];
  service.load = async (_context, _fromCardProcess, includeWeek) => {
    const snapshot = NextClassModel.snapshot(currentEvents, true, now);
    if (includeWeek) snapshot.weekJson = WidgetWeek.pack(currentEvents, now);
    return snapshot;
  };
  await service.refreshAll();
  currentEvents = [finished, course('active', -10, { place: '编辑后地点', teacher: '编辑后教师' }), nextDay];
  await service.refreshAll();

  const study = published.get('study');
  assert.equal(study.courseOnly, false);
  const week = WidgetWeek.view(study.weekJson, study.hasTimetable, study.dataState, now, true);
  const today = week.days[week.today].items;
  assert.deepEqual(today.map(item => [item.id, item.status]), [['finished', '已结束'], ['active', '进行中']]);
  assert.equal(WidgetWeek.subtitle(today[1]), '编辑后地点 · 编辑后教师');

  const progress = published.get('progress');
  assert.equal(progress.courseOnly, true);
  assert.equal(progress.weekJson, '');
  const latest = NextClassModel.view(progress.scheduleJson, true, 'ready', now);
  assert.equal(latest.place, '编辑后地点');
  assert.equal(latest.teacher, '编辑后教师');
});
test('publishes the latest schedule when edits race a slow database read', async () => {
  const published = [];
  const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {
    '@kit.FormKit': { formBindingData: { createFormBindingData: value => value }, formProvider: {
      getPublishedRunningFormInfos: async () => [{ formId: '1', formName: 'NextClassCard', moduleName: 'entry' }],
      updateForm: async (_id, data) => published.push(data.scheduleJson)
    } }
  });
  service.context = {};
  let reads = 0;
  service.load = async () => {
    if (++reads === 1) { service.revision++; return { scheduleJson: 'old' }; }
    return { scheduleJson: 'new' };
  };
  await service.refreshAll();
  assert.deepEqual(published, ['new']);
});
test('the editor offers every registered form in width-by-height order and uses the baked image ratios', () => {
  const { WidgetPreviewModel: preview } = load('feature/widget/WidgetPreviewModel.ets');
  const model = load('feature/widget/WidgetBackgroundModel.ets');
  const { forms } = JSON.parse(fs.readFileSync(path.join(root, 'resources/base/profile/next_class_form_config.json')));
  for (const [kind, form] of forms.entries()) {
    const sizes = preview.sizes(kind);
    assert.deepEqual(sizes.map(preview.label), form.supportDimensions.map(value => value.split('*').reverse().join('×')));
    for (const size of sizes) {
      const shape = size === 7 ? 'TALL' : size === 3 ? 'WIDE' : 'COMPACT';
      assert.equal(preview.aspect(size), model['WIDGET_BG_' + shape + '_OUTPUT_W'] / model['WIDGET_BG_' + shape + '_OUTPUT_H']);
    }
  }
});

test('square timetable and study crops migrate from one image and publish independently', () => {
  const { WidgetBackgroundModel: model } = load('feature/widget/WidgetBackgroundModel.ets');
  const legacy = model.parseState(JSON.stringify({ revision: 7, source: 'source-7.jpg', sourceWidth: 900,
    sourceHeight: 600, compact: { scale: 1.2, x: 0, y: 0.5 }, veil: 25 }));
  legacy.layouts = model.layoutKeys.map(key => model.layout(legacy, key));
  const small = legacy.layouts.find(item => item.key === model.layoutKey('WeekTimetableCard', 2));
  const large = legacy.layouts.find(item => item.key === model.layoutKey('WeekTimetableCard', 4));
  small.frame.x = 1;
  small.veil = 0;
  large.frame.scale = 2;
  large.veil = 65;
  const saved = model.parseState(JSON.stringify(legacy));
  assert.equal(saved.source, 'source-7.jpg');
  assert.deepEqual([2, 12, 14, 22, 24].map(key => {
    const layout = model.layout(saved, key);
    return [layout.frame.scale, layout.frame.x, layout.veil];
  }), [[1.2, 0, 25], [1.2, 0, 25], [1.2, 0, 25], [1.2, 1, 0], [2, 0, 65]]);
  const { WidgetBackgroundStore: store } = load('feature/widget/WidgetBackgroundStore.ets', {
    '@kit.CoreFileKit': { fileIo: { accessSync: () => true } }
  });
  store.load = () => saved;
  store.dir = () => '/background';
  const names = ['WeekTimetableCard', 'NextClassCard'].flatMap(name =>
    [2, 4].map(size => store.filesForPublish({}, name, size).compactPath));
  assert.deepEqual(names, ['/background/layout22-7.jpg', '/background/layout24-7.jpg',
    '/background/compact-7.jpg', '/background/compact-7.jpg']);
});

test('publishes only the matching image and falls back to a square crop for an older portrait timetable', async () => {
  const forms = [[2, 'LessonCountdownCard'], [3, 'WeekTimetableCard'], [4, 'NextClassCard'], [7, 'WeekTimetableCard']];
  const sent = [];
  const closed = [];
  const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {
    '@kit.CoreFileKit': { fileIo: { OpenMode: { READ_ONLY: 0 }, openSync: fd => ({ fd }), closeSync: f => closed.push(f.fd) } },
    '@kit.FormKit': { formBindingData: { createFormBindingData: p => p }, formProvider: {
      getPublishedRunningFormInfos: async () => forms.map(([dimension, formName]) => ({ dimension, formName, formId: String(dimension), moduleName: 'entry' })),
      updateForm: async (_id, p) => sent.push([p.bgCompact, p.bgWide, p.bgTall, Object.keys(p.formImages)])
    } }
  });
  const files = { compactPath: 12, compactName: 's', widePath: 13, wideName: 'w', tallPath: 17, tallName: 't' };
  service.context = {};
  service.load = async () => ({ dataState: 'ready' });
  service.backgroundFiles = () => files;
  await service.refreshAll();
  assert.deepEqual(sent, [['s', '', '', ['s']], ['', 'w', '', ['w']], ['s', '', '', ['s']], ['', '', 't', ['t']]]);
  assert.deepEqual(closed, [12, 13, 12, 17]);
  files.tallPath = '';
  await service.refreshAll();
  assert.deepEqual(sent.at(-1), ['s', '', '', ['s']]);
});

test('registers each card in the intended order and keeps the countdown timer', () => {
  const { forms } = JSON.parse(fs.readFileSync(path.join(root, 'resources/base/profile/next_class_form_config.json')));
  const [config, study] = forms;
  assert.deepEqual(forms.map(form => form.name), ['LessonCountdownCard', 'NextClassCard', 'WeekTimetableCard']);
  assert.deepEqual(forms.filter(form => form.isDefault).map(form => form.name), ['LessonCountdownCard']);
  assert.equal(study.src, config.src);
  assert.ok(forms.every(form => form.colorMode === 'auto'));
  assert.deepEqual(config.supportDimensions, ['2*2', '2*4']);
  assert.deepEqual(study.supportDimensions, ['2*2', '2*4', '4*4']);
  assert.equal(config.isDynamic, true);
  assert.equal(config.updateEnabled, true);
  assert.equal(config.updateDuration, 1);
  const module = JSON.parse(fs.readFileSync(path.join(root, 'module.json5')));
  assert.equal(module.module.extensionAbilities.find(item => item.name === 'NextClassFormAbility').type, 'form');
  const host = fs.readFileSync(path.join(root, 'ets/widget/pages/NextClassCard.ets'), 'utf8');
  const face = fs.readFileSync(path.join(root, 'ets/widget/pages/StudyCardFace.ets'), 'utf8');
  const ui = host + face;
  assert.ok(ui.includes('TextTimer({ isCountDown: false, controller: this.ticker })'));
  assert.match(ui, /private ticker: TextTimerController = new TextTimerController\(\)/);
  assert.match(ui, /\.onAppear\(\(\): void => this\.startTicker\(\)\)/);
  assert.match(ui, /this\.ticker\.start\(\)/);
  assert.match(ui, /\.format\('ss'\)/);
  assert.match(ui, /\.onTimer\(\(_utc: number, elapsedTime: number\): void => this\.onTick\(elapsedTime\)\)/);
  assert.match(ui, /private onTick\(elapsedTime: number\): void \{[\s\S]*?this\.refreshDisplay\(\)/);
  assert.match(ui, /WidgetDayAgenda\(\{ day: this\.todaySchedule\.days\[this\.todaySchedule\.today\]/);
  assert.doesNotMatch(ui, /\.width\(1\)\s*\.height\(1\)/);
  assert.match(ui, /\.fontColor\('#01000001'\)/);
  assert.doesNotMatch(ui, /\.opacity\(0\)/);
  assert.doesNotMatch(ui, /TextClock\(|onDateChange/);
  assert.ok(ui.includes('@Entry(storage)'));
  assert.match(host, /this\.course = NextClassModel\.view\(/);
  assert.match(host, /StudyCardFace\(\{ course: this\.course/);
  assert.match(ui, /Text\(Math\.floor\(this\.course\.progressPercent\)\.toString\(\) \+ '%'\)/);
  assert.match(ui, /Marquee\(\{ src: this\.course\.timeLabel, start: true,/);
  assert.match(ui, /Marquee\(\{ src: this\.course\.title, start: true,/);
  const hero = ui.slice(ui.indexOf('countdownHero(compact'), ui.indexOf('  progressRing(compact'));
  assert.match(hero, /Span\(this\.course\.hours\)/);
  assert.match(hero, /Span\(this\.course\.minutes\)/);
  assert.match(hero, /\.maxLines\(1\)/);
  assert.match(ui, /Text\(this\.course\.countdownUnit\)/);
  assert.match(hero, /if \(compact && this\.course\.hours\.length > 2\) \{\s*Marquee\(\{ src: this\.course\.countdown,/);
  assert.doesNotMatch(ui, /TextOverflow\.MARQUEE/);
  assert.doesNotMatch(hero, /TextOverflow\.Ellipsis/);
  // Builder string parameters are by value; the metadata rows must read state directly.
  assert.match(ui, /metadataRow\(icon: Resource, isTeacher: boolean, compact: boolean\)/);
  assert.match(ui, /Marquee\(\{ src: isTeacher \? this\.course\.teacher : this\.course\.place, start: true,/);
  assert.doesNotMatch(ui, /metadataRow\([^)]*this\.(place|teacher)/);
  assert.doesNotMatch(ui, /this\.view\.(title|timeLabel)/);
  assert.match(ui, /Progress\(\{ value: this\.course\.progressPercent, total: 100, type: ProgressType\.Ring \}\)/);
  assert.match(ui, /\.width\(compact \? COMPACT_RING_DIAMETER : 52\)/);
  assert.match(ui, /\.height\(compact \? COMPACT_RING_DIAMETER : 52\)/);
  assert.match(ui, /\.color\(\$r\('app\.color\.hita_widget_accent'\)\)/);
  assert.match(ui, /\.backgroundColor\(\$r\('app\.color\.widget_ring_track'\)\)/);
  assert.match(ui, /Stack\(\{ alignContent: Alignment\.Center \}\)/);
  assert.doesNotMatch(ui, /this\.view\.(place|teacher)/);
  assert.doesNotMatch(ui, /setInterval|setTimeout/);
  const home = fs.readFileSync(path.join(root, 'ets/pages/Home.ets'), 'utf8');
  assert.match(home, /CurrentClassSelection\.find\(courses, now\)/);
  assert.match(home, /setInterval\([\s\S]*?\}, 1000\)/);
  assert.match(home, /NextClassWidgetService\.scheduleRefresh\(\)/);
});

test('passes each requested widget size to initial storage without resetting it on schedule updates', () => {
  const refreshed = [];
  const { default: Ability } = load('widget/NextClassFormAbility.ets', {
    '@kit.FormKit': {
      FormExtensionAbility: class {},
      formBindingData: { createFormBindingData: value => value },
      formInfo: { FormParam: { IDENTITY_KEY: 'id', DIMENSION_KEY: 'dimension', NAME_KEY: 'name' } }
    },
    '../feature/widget/NextClassWidgetService': {
      NextClassWidgetService: { refreshForm: async (_context, id) => refreshed.push(id) }
    }
  });
  const ability = new Ability();
  assert.equal(ability.onAddForm({ parameters: { id: 'compact', dimension: 2 } }).formDimension, 2);
  assert.equal(ability.onAddForm({ parameters: { id: 'wide', dimension: 3 } }).formDimension, 3);
  const large = ability.onAddForm({ parameters: { id: 'large', dimension: 4, name: 'NextClassCard' } });
  assert.equal(large.formDimension, 4);
  assert.equal(large.courseOnly, false);
  assert.deepEqual(refreshed, ['compact', 'wide', 'large']);
  assert.equal(ability.onAddForm({ parameters: { dimension: 2, name: 'LessonCountdownCard' } }).courseOnly, true);
  assert.equal(Object.hasOwn(NextClassModel.snapshot([], false, now), 'formDimension'), false);
});

test('a provider update retries when the selected timetable changes during its read', async () => {
  const published = [];
  const { NextClassWidgetService: service } = load('feature/widget/NextClassWidgetService.ets', {
    '@kit.FormKit': { formBindingData: { createFormBindingData: value => value }, formProvider: {
      updateForm: async (id, data) => published.push([id, data.scheduleJson])
    } }
  });
  let reads = 0;
  service.load = async () => {
    if (++reads === 1) { service.revision++; return { scheduleJson: 'old' }; }
    return { scheduleJson: 'new' };
  };
  await service.refreshForm({}, 'wide');
  assert.deepEqual(published, [['wide', 'new']]);
});

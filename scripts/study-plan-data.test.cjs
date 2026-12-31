const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const cache = new Map();
let now;
class Clock extends Date { static now() { return now; } }
function load(file) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file);
  const exports = {};
  cache.set(file, exports);
  const source = fs.readFileSync(file + '.ets', 'utf8');
  const js = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  } }).outputText;
  const local = name => load(path.resolve(path.dirname(file), name));
  new Function('require', 'exports', 'Date', js)(local, exports, Clock);
  return exports;
}

const { StudyPlanData } = load('feature/learning/StudyPlanData');
const { StudyPeriod: P } = load('feature/learning/StudyPlanner');
const { EasTimetable, EasEventType: E, EasEventItem } = load('common/model/timetable/TimetableModels');
const { LearningTask, LearningTaskKind } = load('common/model/learning/LearningTask');
const time = (day, hour = 0, minute = 0) => new Date(2027, 0, 3 + day, hour, minute).getTime();
const term = (id, monday, code = 'WEIHAI:' + id) => Object.assign(new EasTimetable(), {
  id, code, startTime: time(monday), endTime: time(monday + 28) - 1,
  scheduleStructure: EasTimetable.getWeihaiTimeStructure()
});
const event = (type, id, from, to, timetableId = 'fall') =>
  Object.assign(new EasEventItem(), { type, id, name: id, from, to, timetableId });
const task = (id, dueAt, extra = {}) => Object.assign(new LearningTask(), { id, title: id, dueAt }, extra);
const revision = (id, dueAt = 0) => task(id, dueAt, {
  timetableId: 'fall', kind: LearningTaskKind.REVIEW, examId: '考试', examName: '离散数学'
});

// Jan 3 is Sunday. A delayed exam can extend the fall timetable past Monday's new term.
function fixture() {
  now = time(0, 7);
  const state = {
    tables: [term('fall', -6), term('spring', 1), term('other', -6, 'BENBU:fall')],
    events: [], tasks: [], writes: []
  };
  const db = {
    async getTimetableById(id, strict) {
      assert.equal(strict, true);
      return state.tables.find(row => row.id === id);
    },
    async getTimetables(strict) { assert.equal(strict, true); return state.tables.slice(); },
    async getTimelineEvents(ids, strict) {
      assert.equal(strict, true);
      return state.events.filter(row => ids.includes(row.timetableId));
    },
    async getEventsOfTimetable(id, strict) {
      assert.equal(strict, true);
      return state.events.filter(row => row.timetableId === id);
    },
    async getPendingLearningTasks() { return state.tasks.slice(); },
    async addPersonalEvent(item, code) { state.writes.push({ item, code }); }
  };
  return Object.assign(state, { db, read: (id = 'fall') => StudyPlanData.load(db, id, now) });
}

test('自习推荐避开已安排的复习，完成后释放，其他课表绑定的作业不混入学习目标', async () => {
  const s = fixture();
  s.events.push(event(E.EXAM, '考试', time(0, 15), time(0, 17)));
  const review = Object.assign(revision('梳理知识点', time(0, 9)), { reviewMinutes: 60 });
  s.tasks.push(review, task('外校的作业', time(0, 16), { platform: 'rain', platformCourseLink: { timetableId: 'other' } }));
  const before = await s.read();
  assert.ok(!before.goals.some(goal => goal.title.includes('外校')));
  assert.equal(before.suggest(now, 60, P.MORNING, before.goals[0])[0].from, time(0, 9, 10));
  review.completedAt = now;
  const after = await s.read();
  assert.equal(after.suggest(now, 60, P.MORNING, after.goals[0])[0].from, time(0, 8));
});

test('浏览下个学期时按每个建议的实际日期归属，忽略其他校区及被替换的旧课次', async () => {
  const s = fixture();
  s.events.push(event(E.CLASS, '其他校区', time(0, 8), time(0, 12), 'other'),
    event(E.CLASS, '旧学期', time(1, 8), time(1, 12)),
    event(E.OTHER, '旧表中的私人预约', time(1, 8), time(1, 8, 50)));
  const plan = await s.read('spring');
  const slots = plan.suggest(now, 60, P.MORNING, plan.goals[0]);
  assert.equal(slots.length, 6);
  assert.deepEqual(slots.slice(0, 2).map(slot => [slot.from, plan.tableAt(slot.from).id]),
    [[time(0, 8), 'fall'], [time(1, 9), 'spring']]);
  assert.equal(new Set(slots.map(slot => slot.from)).size, slots.length);
  assert.equal(s.writes.length, 0);
  const chosen = event(E.OTHER, '自习', slots[0].from, slots[0].to);
  chosen.personalReminderMinutes = 15;
  await plan.save(s.db, chosen, plan.goals[0]);
  assert.deepEqual(s.writes, [{ item: chosen, code: 'WEIHAI:fall' }]);
});

test('假期不借用邻近学期，本地课表只读取本表事件', async () => {
  const s = fixture();
  s.tables = [term('fall', -34), term('spring', 8)];
  const holiday = await s.read();
  assert.equal(holiday.tableAt(now), undefined);
  assert.deepEqual(holiday.suggest(now, 45, P.ANY, holiday.goals[0]), []);
  s.tables.push(term('local', -6, 'LOCAL:mine'));
  s.events.push(event(E.EXAM, '其他课表的考试', time(0, 8), time(0, 12)),
    event(E.CLASS, '本地课程', time(0, 8), time(0, 9), 'local'));
  const plan = await s.read('local');
  assert.equal(plan.goals.length, 1);
  assert.equal(plan.suggest(now, 45, P.ANY, plan.goals[0])[0].from, time(0, 9, 10));
});

test('目标整合待办和考试，排除过期、已完成、其他校区和已失去考试关联的复习', async () => {
  const s = fixture();
  s.events.push(event(E.EXAM, '考试', time(1, 10), time(1, 12)),
    event(E.EXAM, '已开始', time(0, 6), time(0, 8)),
    event(E.EXAM, '无效时段', time(2, 10), time(2, 10)));
  s.tasks.push(task('全天', time(0), { allDay: true }), task('已过期', now), task('无期限', 0),
    task('已完成', time(1), { completedAt: now }), task('外校区', time(2), { timetableId: 'other' }),
    task('平台练习', time(0, 9), { platform: 'grader', courseName: '高数' }),
    task('高数习题', time(0, 17), { courseName: '高数' }), revision('有截止', time(1, 8)),
    revision('用考试时间'), revision('取较早者', time(2)), { ...revision('考试已删除'), examId: 'missing' });
  const plan = await s.read();
  const goals = plan.goals;
  assert.deepEqual(goals.map(g => g.deadline),
    [0, time(0, 9), time(0, 17), time(1) - 1, time(1, 8), time(1, 10), time(1, 10), time(1, 10), 0]);
  assert.deepEqual(goals.slice(0, 3).map(g => g.title), ['自由自习', '高数 · 平台练习', '高数习题']);
  assert.equal(goals.at(-1).id, 'task:无期限');
  assert.equal(goals.find(g => g.exam).id, 'exam:考试');
  assert.deepEqual(goals.filter(g => g.deadline === time(1, 10)).map(g => g.id).sort(),
    ['task:用考试时间', 'task:取较早者', 'exam:考试'].sort());
  assert.deepEqual(plan.suggest(now, 45, P.ANY, goals[1]).map(row => row.to), [time(0, 8, 55)]);
  assert.deepEqual(plan.suggest(now, 60, P.ANY, goals[1]), []);
});

test('保存前复核目标的存在、标题、截止及考试改期，不把失效目标改为自由自习', async () => {
  for (const change of ['删除', '完成', '改名', '改期', '超出期限']) {
    const s = fixture();
    s.tasks.push(task('练习', time(0, 10)));
    const plan = await s.read();
    const row = event(E.OTHER, '练习', time(0, 8), time(0, 9));
    if (change === '删除') s.tasks = [];
    if (change === '完成') s.tasks[0].completedAt = now;
    if (change === '改名') s.tasks[0].title = '新练习';
    if (change === '改期') s.tasks[0].dueAt = time(0, 11);
    if (change === '超出期限') row.to = time(0, 10, 1);
    await assert.rejects(plan.save(s.db, row, plan.goals[1]), /目标/, change);
    assert.equal(s.writes.length, 0, change);
  }
  const s = fixture();
  s.events.push(event(E.EXAM, '考试', time(0, 15), time(0, 17)));
  s.tasks.push(revision('复习', time(0, 11)));
  const plan = await s.read();
  const row = event(E.OTHER, '备考', time(0, 8), time(0, 9));
  s.events[0].from = time(0, 14);
  await assert.rejects(plan.save(s.db, row, plan.goals.find(g => g.exam)), /目标/);
  s.events = [];
  await assert.rejects(plan.save(s.db, row, plan.goals.find(g => g.id === 'task:复习')), /目标/);
  assert.equal(s.writes.length, 0);
});

test('新的时间冲突和不足十分钟的通勤间隔阻止写入，边界恰好十分钟可保存', async () => {
  const s = fixture();
  const plan = await s.read();
  const row = event(E.OTHER, '自习', time(1, 8), time(1, 9), 'spring');
  const save = () => plan.save(s.db, row, plan.goals[0]);
  s.events = [event(E.EXAM, '补考', time(1, 8, 50), time(1, 10))];
  await assert.rejects(save(), /补考.*重叠/);
  s.events = [event(E.CLASS, '上课', time(1, 9, 9), time(1, 10), 'spring')];
  await assert.rejects(save(), /上课.*间隔/);
  s.events = [event(E.OTHER, '预约', time(1, 7), time(1, 7, 55), 'spring')];
  await assert.rejects(save(), /预约.*间隔/);
  assert.equal(s.writes.length, 0);
  s.events = [event(E.TAG, '标签', time(1), time(2)), event(E.OTHER, '预约', time(1, 7), time(1, 7, 50)),
    event(E.CLASS, '上课', time(1, 9, 10), time(1, 10), 'spring')];
  now = time(1, 7, 57); // 预览期间的耗时不应导致还没开始的有效选项被自动重排。
  await save();
  assert.deepEqual(s.writes, [{ item: row, code: 'WEIHAI:spring' }]);
});

test('预览过久、提醒过期、选错课表、学期变更、课表移除或重读失败均不写入', async () => {
  const s = fixture();
  const plan = await s.read();
  const row = event(E.OTHER, '自习', time(0, 8), time(0, 9));
  const save = () => plan.save(s.db, row, plan.goals[0]);
  now = row.from;
  await assert.rejects(save(), /时间/);
  now = time(0, 7, 45);
  row.personalReminderMinutes = 15;
  await assert.rejects(save(), /提醒/);
  row.personalReminderMinutes = -1;
  row.timetableId = 'spring';
  await assert.rejects(save(), /课表/);
  row.timetableId = 'fall';
  s.tables[0] = term('fall', -6, 'WEIHAI:changed');
  await assert.rejects(save(), /课表/);
  s.tables[0] = { ...term('fall', -6), endTime: time(0, 8, 59) };
  await assert.rejects(save(), /课表/);
  s.tables.splice(0, 1);
  await assert.rejects(save(), /课表/);
  s.tables.push(term('fall', -6));
  s.db.getTimelineEvents = async () => { throw new Error('读取失败'); };
  await assert.rejects(save(), /读取失败/);
  assert.equal(s.writes.length, 0);
});

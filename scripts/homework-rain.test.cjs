const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const base = path.resolve(__dirname, '../entry/src/main/ets/feature/learning/platform');
const modules = new Map();
function load(name) {
  if (name === '@kit.ArkTS') return { JSON: {
    BigIntMode: { PARSE_AS_BIGINT: 1 },
    parse(text, _, options) {
      assert.equal(options.bigIntMode, 1);
      return JSON.parse(text, (key, value, context) =>
        Number.isInteger(value) && !Number.isSafeInteger(value) ? BigInt(context.source) : value);
    }
  } };
  if (modules.has(name)) return modules.get(name);
  const js = ts.transpileModule(fs.readFileSync(path.resolve(base, name + '.ets'), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const out = {};
  new Function('exports', 'require', js)(out, load);
  modules.set(name, out);
  return out;
}

const { RainClass: rain } = load('./RainClass');
const { HomeworkFailure } = load('./HomeworkTypes');
const origin = 'https://changjiang.yuketang.cn';
const bind = () => rain.connection(origin, 'other=ignored; sessionid=fixture; csrftoken=csrf; ad=ignored');
const success = data => ({ status: 200, body: JSON.stringify({ code: 0, data }) });
const profile = '/v/course_meta/user_info';
const list = '/v/course_meta/learning_list/';
const upcoming = '/v/rain_exam/get_upcoming_exam/';
const course = (id, sku = '22') => ({ classroom_id: id, course_id: sku, course_name: '数学' });
const leaf = (id, attrs = {}) => ({ id, leaf_type: 6, name: '作业 ' + id, ...attrs });
const chapter = (...leaves) => success({ course_chapter: [{ section_leaf_list: leaves }] });
const treePath = id => '/mooc-api/v1/lms/learn/course/chapter?cid=' + id + '&sku_id=22';
const infoPath = id => '/mooc-api/v1/lms/learn/leaf_info/11/' + id + '/?classroom_id=11';
const workPath = id => '/mooc-api/v1/lms/exercise/get_exercise_list/' + id + '/22/';
const quizPath = id => '/v2/api/web/quiz/quiz_info?classroom_id=11&quiz_id=' + id;
const coverPath = id => '/v/exam/cover?exam_id=' + id + '&classroom_id=11';
const exam = (id, title, attrs = {}) => ({
  id, title, classroom_id: 11, classroom_name: '2026秋-202601 数学', type: 'exam', ...attrs
});
const biz = id => success({ content_info: { leaf_type_id: id } });
const quiz = data => ({ status: 200, body: JSON.stringify({ errcode: 0, data }) });
const seconds = () => Math.floor(Date.now() / 1000);
function assertReadOnly(http, paths) {
  const allowed = new Set(paths.map(p => origin + p));
  for (const call of http.calls) {
    assert.equal(call.body, undefined, call.url);
    assert.ok(allowed.has(call.url), 'unexpected request ' + call.url);
  }
}
const reason = expected => error => error instanceof HomeworkFailure && error.reason === expected;
function mock(routes = {}) {
  const all = {
    [profile]: success({ user_profile: { user_id: 1001 } }),
    [list]: success([course('11')]),
    [upcoming]: success([]),
    [treePath('11')]: chapter(),
    ...routes
  };
  const calls = [];
  return {
    calls,
    request: async (url, headers, body) => {
      calls.push({ url, headers: new Map(headers), body });
      return all[url.slice(origin.length)] ?? { status: 404 };
    }
  };
}

test('Rain Classroom limits login and cookie forwarding to the fixed HTTPS host', async () => {
  assert.equal(rain.LOGIN_URL, origin + '/');
  for (const suffix of ['', '/home', ':443/web', '/v2/web/index#/home']) {
    assert.equal(rain.isCandidatePage(origin, origin + suffix), true);
  }
  for (const url of ['http://changjiang.yuketang.cn', origin + '.invalid', origin + '@example.org/',
    origin + ':1080/', origin + '\\other', 'https://yuketang.cn/']) {
    assert.equal(rain.isCandidatePage(origin, url), false);
    assert.equal(rain.connection(url, 'sessionid=test'), undefined);
  }
  for (const cookie of ['', 'csrftoken=abc', 'sessionid=', 'sessionid=a; sessionid=b', 'sessionid=x\r\nInjected: A',
    'sessionid=contains space', 'sessionid=' + 'a'.repeat(4097)]) {
    assert.equal(rain.connection(origin, cookie), undefined);
  }
  assert.equal(rain.connection(origin, 'session_id=alt').cookie, 'session_id=alt');
  const auth = bind();
  assert.equal(auth.cookie, 'sessionid=fixture; csrftoken=csrf');
  assert.equal(auth.accountId, '');
  const http = mock();
  const snapshot = await rain.read(auth, http);
  assert.equal(snapshot.accountId, '1001');
  assert.deepEqual(snapshot.items, []);
  assert.deepEqual(http.calls.map(c => c.url), [profile, list, upcoming, treePath('11')].map(p => origin + p));
  for (const c of http.calls) {
    assert.equal(c.headers.get('Cookie'), auth.cookie);
    assert.equal(c.headers.get('X-CSRFToken'), 'csrf');
    assert.equal(c.headers.get('xtbz'), 'ykt');
    assert.equal(c.headers.get('x-client'), 'app');
    assert.equal(c.headers.get('Referer'), origin + '/');
    assert.equal(c.body, undefined);
  }
});

test('Rain Classroom checks the account before any course and never follows a redirect', async () => {
  for (const [response, expected] of [
    [{ status: 401 }, 'auth'], [{ status: 403 }, 'auth'], [{ status: 429 }, 'limit'],
    [{ status: 503 }, 'network'], [{ status: 302, location: 'https://example.org' }, 'access'],
    [{ status: 200, body: '<html>' }, 'format'], [{ status: 200, body: '{"code":50000}' }, 'auth'],
    [success({ user_profile: { name: '同名' } }), 'format'], [success({ id: 1002 }), 'auth']
  ]) {
    const http = mock({ [profile]: response });
    await assert.rejects(rain.read({ ...bind(), accountId: '1001' }, http), reason(expected));
    assert.equal(http.calls.length, 1);
  }
  for (const bad of [{ origin: 'https://example.org' }, { platform: 'grader' }, { expiresAt: Date.now() - 1 }]) {
    const http = mock();
    await assert.rejects(rain.read({ ...bind(), ...bad }, http), reason('auth'));
    assert.equal(http.calls.length, 0);
  }
});

test('Rain Classroom preserves long numeric IDs, removes duplicates and accepts seconds and milliseconds', async () => {
  const now = Math.floor(Date.now() / 1000);
  const classroom = '1823456723456789089';
  const http = mock({
    [profile]: { status: 200, body: '{"code":0,"data":{"user_id":1823456723456789091}}' },
    [list]: { status: 200, body: success([course(classroom), course(classroom), {}]).body
      .replaceAll('"' + classroom + '"', classroom) },
    [treePath(classroom)]: chapter(
      leaf(5, { score_deadline: now + 300 }), leaf(5, { score_deadline: now + 300 }),
      leaf(6, { leaf_type: '6', score_deadline: String((now + 600) * 1000) }), leaf(7),
      leaf(8, { score_deadline: now - 60 }), leaf(9, { score_deadline: now - 31 * 86400 }),
      leaf(10, { leaf_type: 8 }), leaf(11, { leaf_type: 1 }), leaf(12, { leaf_type: 2 }),
      leaf(13, { is_assessed: true }), leaf(14, { is_submit: 1 }), leaf(15, { submitted: 'true' }),
      leaf(16, { submit_time: now }), leaf(17, { is_finish: '已提交' }))
  });
  const data = await rain.read(bind(), http);
  assert.equal(data.accountId, '1823456723456789091');
  assert.deepEqual(data.items.map(t => t.id), [5, 6, 7, 8].map(i => classroom + '-' + i));
  assert.deepEqual(data.items.map(t => t.dueAt), [(now + 300) * 1000, (now + 600) * 1000, 0, (now - 60) * 1000]);
  assert.ok(data.items.every(t => t.courseId === classroom && t.course === '数学' && t.link === rain.LOGIN_URL));
  assert.equal(http.calls.filter(c => c.url.includes('/chapter?')).length, 1);
});

test('Rain Classroom only drops work with evidence of a full submission, never starts a quiz or posts', async () => {
  const submitted = { user: { submit_time: 1024 } };
  const pending = { user: { my_answers: [] } };
  const answered = { user: { my_answers: [1] } };
  const http = mock({
    [treePath('11')]: chapter(leaf(1), leaf(2), leaf(3), leaf(4), leaf(5)),
    [infoPath(1)]: success({ content_info: { leaf_type_id: 101 }, sku_id: '22' }),
    [infoPath(2)]: success({ content_info: { courseware_id: '102' }, sku_id: 22 }),
    [infoPath(3)]: success({ content_info: { leaf_type_id: '../invalid' }, sku_id: 22 }),
    [infoPath(4)]: success({ content_info: { leaf_type_id: 104 }, sku_id: 22 }),
    [infoPath(5)]: { status: 503 },
    [workPath(101)]: success({ problems: [submitted, answered] }),
    [workPath(102)]: success({ problems: [submitted, pending] }),
    [workPath(104)]: success({ problems: [] })
  });
  assert.deepEqual((await rain.read(bind(), http)).items.map(t => t.id), ['11-2', '11-3', '11-4', '11-5']);
  const paths = [profile, list, upcoming, treePath(11), ...[1, 2, 3, 4, 5].map(infoPath), ...[101, 102, 104].map(workPath)];
  assertReadOnly(http, paths);
  assert.deepEqual(http.calls.map(c => c.url).sort(), paths.map(p => origin + p).sort());
});

test('Rain Classroom checks both quiz types and both exam sources with read-only requests and fixed cover referrers', async () => {
  const now = seconds();
  const http = mock({
    [upcoming]: success([exam(42, '期末', { start_time: now + 100, end_time: now + 500 })]),
    [treePath(11)]: chapter(
      leaf(1, { leaf_type: '9', name: '单测甲', score_deadline: now + 600 }),
      leaf(2, { leaf_type: 15, name: '单测乙', score_deadline: now + 700 }),
      leaf(3, { leaf_type: 5, name: '期中', score_deadline: now + 800 })),
    [infoPath(1)]: biz(81),
    [infoPath(2)]: success({ content_info: { leaf_type_id: 0, courseware_id: '82' } }),
    [infoPath(3)]: biz(83),
    [quizPath(81)]: quiz({ deadline: now + 610 }),
    [quizPath(82)]: quiz({ deadline: String((now + 710) * 1000) }),
    [coverPath(83)]: success({ result: { status: 2 }, deadline: now + 810 }),
    [coverPath(42)]: success({ result: { status: '1' }, deadline: (now + 510) * 1000 })
  });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, 4);
  for (const [title, delta, kind] of [['单测甲', 610, '测验'], ['单测乙', 710, '测验'],
    ['期中', 810, '考试'], ['期末', 510, '考试']]) {
    const item = items.find(entry => entry.title.includes(title));
    assert.equal(item?.dueAt, (now + delta) * 1000, title);
    assert.equal(item?.assessment, kind);
  }
  const paths = [profile, list, upcoming, treePath(11), ...[1, 2, 3].map(infoPath),
    quizPath(81), quizPath(82), coverPath(83), coverPath(42)];
  assertReadOnly(http, paths);
  assert.deepEqual(http.calls.map(c => c.url).sort(), paths.map(p => origin + p).sort());
  for (const call of http.calls.filter(c => !c.url.includes('/v/exam/cover?'))) {
    assert.equal(call.headers.get('Referer'), origin + '/');
  }
  for (const id of [42, 83]) {
    const call = http.calls.find(c => c.url === origin + coverPath(id));
    assert.equal(call.headers.get('Referer'), origin + '/v2/web/exam/11/' + id);
  }
});

test('Rain Classroom omits submitted and ended assessments but keeps undated items and recent overdue assignments', async () => {
  const now = seconds();
  const http = mock({
    [upcoming]: success([
      exam(100, '已结束考试', { end_time: now - 10 }), exam(101, '已交卷', { end_time: now + 600 }),
      exam(102, '未定日期考试'), exam(103, '封面已截止', { end_time: now + 600 })
    ]),
    [treePath(11)]: chapter(
      leaf(1, { leaf_type: 5, name: '已评定', is_assessed: true }),
      leaf(2, { leaf_type: 5, name: '已结束', score_deadline: now - 60 }),
      leaf(3, { leaf_type: 9, name: '已交测验' }),
      leaf(4, { leaf_type: 15, name: '已结束测验', score_deadline: now - 60 }),
      leaf(5, { leaf_type: 9, name: '不限时测验' }),
      leaf(6, { leaf_type: 6, name: '逾期作业', score_deadline: now - 60 }),
      leaf(7, { leaf_type: 15, name: '已截止测验', score_deadline: now + 60 }),
      leaf(8, { leaf_type: 5, name: '已阅卷考试' })),
    [coverPath(101)]: success({ result: { status: '3' } }),
    [coverPath(102)]: success({ result: { status: 1 } }),
    [coverPath(103)]: success({ result: { status: 1 }, deadline: now - 20 }),
    [infoPath(3)]: biz(33), [quizPath(33)]: quiz({ is_submitted: true }),
    [infoPath(5)]: biz(35), [quizPath(35)]: quiz({ is_submitted: false }),
    [infoPath(7)]: biz(37), [quizPath(37)]: quiz({ deadline: now - 10 }),
    [infoPath(8)]: biz(38), [coverPath(38)]: success({ result: { status: 4 } })
  });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, 3);
  for (const title of ['不限时测验', '未定日期考试']) {
    assert.equal(items.find(item => item.title.includes(title))?.dueAt, 0, title);
  }
  assert.equal(items.find(item => item.title.includes('逾期作业'))?.dueAt, (now - 60) * 1000);
});

test('Rain Classroom merges duplicate chapter and upcoming rows, keeping task kinds, classrooms and deadlines separate', async () => {
  const due = seconds() + 1200;
  const http = mock({
    [list]: success([course(11), course(12)]),
    [upcoming]: success([exam(88, '阶段　 测试', { end_time: due * 1000 })]),
    [treePath(11)]: chapter(
      leaf(1, { leaf_type: 5, name: ' 阶段 测试 ', score_deadline: due }),
      leaf(2, { leaf_type: 9, name: '阶段 测试', score_deadline: due }),
      leaf(3, { leaf_type: 15, name: '阶段　测试 ', score_deadline: due * 1000 }),
      leaf(4, { leaf_type: 6, name: '阶段 测试', score_deadline: due }),
      leaf(5, { leaf_type: 5, name: '阶段 测试', score_deadline: due + 3600 }),
      leaf(6, { leaf_type: 6, name: '阶段　测试  ', score_deadline: due })),
    [treePath(12)]: chapter(leaf(1, { leaf_type: 5, name: '阶段 测试', score_deadline: due })),
    [infoPath(1)]: biz(88),
    [coverPath(88)]: success({ result: { status: 1 } })
  });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, 5);
  assert.equal(new Set(items.map(t => t.id)).size, items.length);
  const same = items.filter(t => t.courseId === '11' && t.dueAt === due * 1000);
  assert.deepEqual(same.map(t => t.assessment ?? '').sort(), ['', '测验', '考试']);
  assert.equal(items.filter(t => t.courseId === '12' && t.dueAt === due * 1000).length, 1);
  assert.equal(items.filter(t => t.courseId === '11' && t.dueAt === (due + 3600) * 1000).length, 1);
});

test('Rain Classroom keeps different exam sittings while deduplicating the same business ID', async () => {
  const now = seconds();
  const http = mock({
    [upcoming]: success([
      exam(40, '期中考试', { start_time: now + 200, end_time: now + 1200 }),
      exam(41, '期中考试', { start_time: now + 400, end_time: now + 1200 }),
      exam(42, '全校统考', { start_time: now + 600, end_time: now + 1500 })
    ]),
    // The earlier chapter deadline is checked first. The cover's correction must survive the merge.
    [treePath(11)]: chapter(leaf(17, { leaf_type: 5, name: '统考（课程章节）', score_deadline: now + 1300 })),
    [infoPath(17)]: biz(42),
    [coverPath(40)]: success({ result: { status: 1 } }),
    [coverPath(41)]: success({ result: { status: 1 } }),
    [coverPath(42)]: success({ result: { status: 1 }, deadline: now + 1700 })
  });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, 3);
  assert.equal(new Set(items.map(t => t.id)).size, 3);
  assert.equal(items.filter(t => t.dueAt === (now + 1200) * 1000).length, 2);
  assert.equal(items.filter(t => t.dueAt === (now + 1700) * 1000).length, 1);
  assert.equal(http.calls.filter(c => c.url === origin + coverPath(42)).length, 1);
});

test('Rain Classroom keeps an exam identity for reminders after moving from upcoming to chapters', async () => {
  const end = seconds() + 3600;
  const before = await rain.read(bind(), mock({
    [upcoming]: success([exam(77, '阶段测试', { end_time: end })]),
    [coverPath(77)]: success({ result: { status: 1 } })
  }));
  const after = await rain.read(bind(), mock({
    [treePath(11)]: chapter(leaf(12, { leaf_type: 5, name: '阶段测试', score_deadline: end + 900 })),
    [infoPath(12)]: biz(77),
    [coverPath(77)]: success({ result: { status: 2 } })
  }));
  assert.equal(after.items[0].id, before.items[0].id);
  assert.equal(after.items[0].dueAt, (end + 900) * 1000);
});

test('Rain Classroom recognizes an explicit submitted quiz message but never infers submission from a routine error', async () => {
  const http = mock({
    [treePath(11)]: chapter(leaf(1, { leaf_type: 9, name: '首次' }), leaf(2, { leaf_type: 15, name: '二次' })),
    [infoPath(1)]: biz(71), [infoPath(2)]: biz(72),
    [quizPath(71)]: { status: 200, body: '{"errcode":4001,"errmsg":"您已交卷"}' },
    [quizPath(72)]: { status: 200, body: '{"errcode":4002,"errmsg":"服务暂不可用"}' }
  });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, 1);
  assert.equal(items[0].title, '二次');
  assert.equal(items[0].assessment, '测验');
});

test('Rain Classroom can still show a verified upcoming exam when its chapter list is unavailable', async () => {
  const end = seconds() + 900;
  const http = mock({
    [upcoming]: success([exam(90, '独立待考', { end_time: end })]),
    [treePath(11)]: { status: 403 },
    [coverPath(90)]: success({ result: { status: 2 } })
  });
  const snapshot = await rain.read(bind(), http);
  assert.deepEqual(snapshot.failedCourses, ['11']);
  assert.equal(snapshot.items.length, 1);
  assert.equal(snapshot.items[0].dueAt, end * 1000);
  assert.equal(snapshot.items[0].assessment, '考试');
  assert.equal(snapshot.items[0].checkPending, false);
});

test('Rain Classroom keeps pending chapter entries when optional assessment data is unavailable', async () => {
  const due = seconds() + 1800;
  for (const failure of [{ status: 503 }, success({ unexpected: true })]) {
    const http = mock({
      [upcoming]: failure,
      [treePath(11)]: chapter(
        leaf(1, { name: '课堂作业' }),
        leaf(2, { leaf_type: 9, name: '第一单元', score_deadline: due }),
        leaf(3, { leaf_type: 5, name: '第一阶段', score_deadline: due })),
      [infoPath(2)]: biz(32), [quizPath(32)]: { status: 403 },
      [infoPath(3)]: biz(33), [coverPath(33)]: { status: 200, body: '<html>' }
    });
    const { items } = await rain.read(bind(), http);
    assert.equal(items.length, 3);
    assert.ok(items.every(item => item.checkPending), 'unavailable details cannot be marked as verified');
    for (const title of ['课堂作业', '第一单元', '第一阶段']) {
      assert.ok(items.some(item => item.title.includes(title)), title);
    }
    assertReadOnly(http, [profile, list, upcoming, treePath(11), ...[1, 2, 3].map(infoPath), quizPath(32), coverPath(33)]);
  }
});

test('Rain Classroom marks inaccessible and unread courses for cache retention, stops after rate limits', async () => {
  const http = mock({
    [list]: success([11, 12, 13, 14, 15].map(id => course(id))),
    [treePath(11)]: { status: 403 },
    [treePath(12)]: chapter(leaf(8)),
    [treePath(13)]: chapter(leaf('bad/id')),
    [treePath(14)]: { status: 429 }
  });
  const snapshot = await rain.read(bind(), http);
  assert.deepEqual(snapshot.failedCourses, ['11', '13', '14', '15']);
  assert.deepEqual(snapshot.items.map(t => t.id), ['12-8']);
  assert.equal(http.calls.length, 7);
  for (const invalid of [success({}), success({ course_chapter: [{}] }), chapter(leaf(1, { score_deadline: 'broken' }))]) {
    await assert.rejects(rain.read(bind(), mock({ [treePath('11')]: invalid })), reason('format'));
  }
  await assert.rejects(rain.read(bind(), mock({ [list]: success([course('../11')]) })), reason('format'));
  await assert.rejects(rain.read(bind(), mock({ [treePath('11')]: { status: 401 } })), reason('auth'));
});

test('Rain Classroom caps supplementary checks and keeps unconfirmed items', async () => {
  const tasks = Array.from({ length: 20 }, (_, i) => leaf(i + 1, { score_deadline: Date.now() + (20 - i) * 10000 }));
  const http = mock({ [treePath('11')]: chapter(...tasks) });
  const snapshot = await rain.read(bind(), http);
  assert.equal(snapshot.items.length, 20);
  const checks = http.calls.filter(c => c.url.includes('/leaf_info/'));
  assert.equal(checks.length, 12);
  assert.equal(checks[0].url, origin + infoPath(20));
});

const workInfo = id => success({ content_info: { leaf_type_id: id + 100 }, sku_id: 22 });
const exerciseDetail = id => ({
  [infoPath(id)]: workInfo(id),
  [workPath(id + 100)]: success({ is_submitted: true })
});

test('Rain Classroom rechecks recent overdue work and retains unfinished assignments in the same chapter', async () => {
  const now = seconds();
  const http = mock({
    [treePath(11)]: chapter(
      leaf(1, { score_deadline: now - 86400 }), leaf(2, { score_deadline: now - 3600 }),
      leaf(3, { score_deadline: now + 3600 }), leaf(4, { score_deadline: now + 3600 }),
      leaf(5, { score_deadline: now - 31 * 86400 })),
    ...exerciseDetail(1), ...exerciseDetail(2), ...exerciseDetail(3), ...exerciseDetail(4),
    [workPath(102)]: success({ is_submitted: false }),
    [workPath(104)]: success({ problems: [{ user: { submit_time: now } }, { user: { my_answers: [] } }] })
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(i => [i.id, i.checkPending]), [['11-2', false], ['11-4', false]]);
  const calls = http.calls.filter(c => c.url.includes('/leaf_info/')).map(c => c.url);
  assert.deepEqual(calls, [3, 4, 2, 1].map(id => origin + infoPath(id)));
});

test('Rain Classroom preserves a separate unfinished exercise despite the same title, chapter and deadline', async () => {
  const attrs = { name: '单元练习', score_deadline: seconds() + 3600 };
  const http = mock({
    [treePath(11)]: chapter(leaf(1, attrs), leaf(2, attrs), leaf(3, attrs)),
    ...exerciseDetail(1), ...exerciseDetail(2), [infoPath(3)]: workInfo(2),
    [workPath(102)]: success({ is_submitted: false, problems: [{ user: { my_answers: [1] } }] })
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(i => [i.id, i.checkPending]), [['11-2', false]]);
  assert.equal(http.calls.filter(c => c.url === origin + workPath(102)).length, 1);
});

test('Rain Classroom honors explicit work submission flags before checking answers that may still be drafts', async () => {
  const http = mock({
    [treePath(11)]: chapter(leaf(1), leaf(2), leaf(3)),
    [infoPath(1)]: success({ is_submitted: true }),
    [infoPath(2)]: success({ is_submitted: false }),
    [infoPath(3)]: workInfo(3),
    [workPath(103)]: success({ problems: [{ user: { is_submitted: false, my_answers: [1] } }] })
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(i => [i.id, i.checkPending]), [['11-2', false], ['11-3', false]]);
  assertReadOnly(http, [profile, list, upcoming, treePath(11), infoPath(1), infoPath(2), infoPath(3), workPath(103)]);
});

test('Rain Classroom rotates past failures even when all early tasks remain unverified', async () => {
  const due = seconds() + 3600;
  const tasks = Array.from({ length: 15 }, (_, i) => leaf(i + 1, { score_deadline: due + i }));
  const routes = { [treePath(11)]: chapter(...tasks), ...exerciseDetail(15) };
  const first = mock(routes);
  const firstResult = await rain.read(bind(), first);
  const second = mock(routes);
  const secondResult = await rain.read(bind(), second);
  const all = new Set();
  for (const [http, result] of [[first, firstResult], [second, secondResult]]) {
    const calls = http.calls.filter(c => c.url.includes('/leaf_info/')).map(c => c.url);
    assert.equal(calls.length, 12);
    assert.equal(calls[0], origin + infoPath(1));
    for (const url of calls) all.add(url);
    assert.ok(result.items.every(i => i.checkPending));
    assert.equal(result.items.length, calls.includes(origin + infoPath(15)) ? 14 : 15);
  }
  assert.equal(all.size, 15);
});

test('Rain Classroom cancellation interrupts both the main list and optional submission checks', async () => {
  for (const tail of [upcoming, treePath(11), infoPath(1)]) {
    const http = mock({ [treePath(11)]: chapter(leaf(1), leaf(2)) });
    const request = http.request;
    http.request = async (url, ...args) => {
      if (url.endsWith(tail)) throw new HomeworkFailure('cancel');
      return request(url, ...args);
    };
    await assert.rejects(rain.read(bind(), http), reason('cancel'));
    assert.ok(!http.calls.some(c => c.url.endsWith(infoPath(2))));
  }
});

test('Rain Classroom drops five graded exams before their deadline while retaining four quizzes and one in-progress exam', async () => {
  const due = seconds() + 3600;
  const quizzes = ['单元练习甲', '单元练习乙', '单元练习丙', '单元练习丁'];
  const leaves = [];
  const routes = {};
  for (let i = 0; i < 6; i++) {
    leaves.push(leaf(11 + i, { leaf_type: 5, name: '阶段考试' + (i + 1), score_deadline: due, is_assessed: false }));
    routes[infoPath(11 + i)] = biz(101 + i);
    const result = i < 5 ? { status: 4, unfinished_count: 1, score_finish: true } :
      { status: 2, unfinished_count: 1, score_finish: false };
    routes[coverPath(101 + i)] = {
      status: 200, body: JSON.stringify({ msg: '', status: 0, success: true, data: { result } })
    };
  }
  quizzes.forEach((name, i) => {
    leaves.push(leaf(21 + i, { leaf_type: i % 2 ? 9 : 15, name, score_deadline: due }));
    routes[infoPath(21 + i)] = biz(201 + i);
    routes[quizPath(201 + i)] = quiz({ is_submitted: false });
  });
  const http = mock({ ...routes, [treePath(11)]: chapter(...leaves) });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, 5);
  assert.deepEqual(items.filter(t => t.assessment === '考试').map(t => t.title), ['阶段考试6']);
  assert.deepEqual(items.filter(t => t.assessment === '测验').map(t => t.title).sort(), [...quizzes].sort());
  assertReadOnly(http, [profile, list, upcoming, treePath(11), ...Object.keys(routes)]);
  for (let i = 0; i < 6; i++) {
    assert.ok(http.calls.some(c => c.url === origin + infoPath(11 + i)));
    assert.ok(http.calls.some(c => c.url === origin + coverPath(101 + i)));
  }
});

test('Rain Classroom checks all thirteen submitted exams after four earlier quizzes', async () => {
  const now = seconds();
  const routes = {};
  const quizzes = Array.from({ length: 4 }, (_, i) => {
    routes[infoPath(1 + i)] = biz(201 + i);
    routes[quizPath(201 + i)] = quiz({ is_submitted: false });
    return leaf(1 + i, { leaf_type: 9, name: '随堂测验' + (i + 1), score_deadline: now + 600 + i * 60 });
  });
  const exams = Array.from({ length: 13 }, (_, i) => {
    routes[infoPath(11 + i)] = biz(301 + i);
    routes[coverPath(301 + i)] = success({ result: { status: 4 } });
    return leaf(11 + i, { leaf_type: 5, name: '阶段考试' + (i + 1), score_deadline: now + 7200 });
  });
  const http = mock({ ...routes, [treePath(11)]: chapter(...quizzes, ...exams) });
  const { items } = await rain.read(bind(), http);
  assert.equal(http.calls.filter(c => c.url.includes('/quiz/quiz_info?')).length, 4);
  assert.equal(http.calls.filter(c => c.url.includes('/v/exam/cover?')).length, 13);
  assert.deepEqual(items.map(t => t.title).sort(), quizzes.map(q => q.name).sort());
  assertReadOnly(http, [profile, list, upcoming, treePath(11), ...Object.keys(routes)]);
});

test('Rain Classroom checks the next exam after a single failure but stops on throttling or repeated outages', async () => {
  for (const [first, second, expected] of [[503, 200, 3], [503, 503, 2], [429, 200, 1]]) {
    const completed = success({ result: { status: 4 } });
    const http = mock({
      [upcoming]: success([exam(51, '第一场'), exam(52, '第二场'), exam(53, '第三场')]),
      [coverPath(51)]: { status: first },
      [coverPath(52)]: second === 200 ? completed : { status: second },
      [coverPath(53)]: completed
    });
    const { items } = await rain.read(bind(), http);
    assert.equal(http.calls.filter(c => c.url.includes('/v/exam/cover?')).length, expected);
    assert.deepEqual(items.map(t => t.title), expected === 3 ? ['第一场'] : ['第一场', '第二场', '第三场']);
  }
});

test('Rain Classroom folds a submitted repeat into the original, without hiding the next sitting', async () => {
  const due = seconds() + 900;
  const http = mock({
    [upcoming]: success([
      exam(71, '阶段测试', { end_time: due }),
      exam(72, '阶段 测试', { end_time: due }),
      exam(73, '阶段测试', { end_time: due + 400 })
    ]),
    [coverPath(71)]: success({ result: { status: 2 } }),
    [coverPath(72)]: success({ result: { status: 4 } }),
    [coverPath(73)]: success({ result: { status: 1 } })
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(t => t.dueAt), [(due + 400) * 1000]);
});

const classroomPath = cid => '/v2/api/web/classrooms/' + cid + '?role=5&uv_id=55';
const schedulePath = cid => '/mooc-api/v1/lms/learn/course/schedule?cid=' + cid +
  '&sign=course%2Fa&classroom_id=' + cid + '&is_h5=true&uv_id=55&platform_id=3';
const schoolCourse = cid => ({ ...course(cid), university_id: 55 });
const scheduleQuiz = id => leaf(id, { leaf_type: id % 2 ? 9 : 15, name: '模拟练习' + id });
function scheduleRoutes(cid, leaves, progress) {
  return {
    [treePath(cid)]: chapter(...leaves.map(scheduleQuiz)),
    [classroomPath(cid)]: quiz({ course_sign: 'course/a', uv_id: 55, platform: 3 }),
    [schedulePath(cid)]: {
      status: 200, body: JSON.stringify({ success: true, data: { leaf_schedules: progress } })
    }
  };
}

test('Rain Classroom shares one progress request for quizzes and assignments without spending detail checks on confirmed work', async () => {
  const tasks = Array.from({ length: 15 }, (_, i) => leaf(i + 1));
  const progress = Object.fromEntries(tasks.slice(0, 13).map(task => [task.id, { done: 3, total: 3 }]));
  progress[14] = { done: 1, total: 3 };
  progress[16] = { status: 2, done: 3, total: 3 };
  const http = mock({
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [], progress),
    [treePath(11)]: chapter(...tasks, scheduleQuiz(16)),
    ...exerciseDetail(15)
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(i => [i.id, i.checkPending]), [['11-14', false], ['11-16', false]]);
  const paths = [profile, list, upcoming, treePath(11), classroomPath(11), schedulePath(11), infoPath(16), infoPath(15), workPath(115)];
  assert.deepEqual(http.calls.map(c => c.url).sort(), paths.map(p => origin + p).sort());
  assertReadOnly(http, paths);
});

test('Rain Classroom reads full, partial and empty ordinary assignments in the same chapter even without exercise access', async () => {
  const due = seconds() + 3600;
  const attrs = { name: '课后作业', score_deadline: due };
  const http = mock({
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [], {
      1: { done: 8, total: 8 }, 2: { done: '0', total: '8' }, 3: { done: 2, total: 6 },
      4: { done: '5', total: '5' }, 5: { done: 0, total: 1 }
    }),
    [treePath(11)]: chapter(leaf(1, attrs), leaf(2, attrs), leaf(3, attrs),
      leaf(4, { score_deadline: due - 86400 }), leaf(5, { score_deadline: due - 86400 }))
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(i => [i.id, i.checkPending]), [['11-2', false], ['11-3', false], ['11-5', false]]);
  assertReadOnly(http, [profile, list, upcoming, treePath(11), classroomPath(11), schedulePath(11)]);
  assert.equal(http.calls.length, 6);
});

test('Rain Classroom never assumes submission from invalid, missing or inconsistent progress values', async () => {
  const invalid = [
    { total: 0, done: 0 }, { total: 6 }, { done: 6 }, { total: '', done: '' },
    { total: 5.5, done: 5.5 }, { total: true, done: true }, { total: 4, done: 8 },
    { total: -1, done: -1 }, { total: 3, done: -1 }, { total: 4, done: null },
    { total: '1e2', done: 100 }, { status: 5 }
  ];
  const http = mock({
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [], Object.fromEntries(invalid.map((row, i) => [i + 1, row]))),
    [treePath(11)]: chapter(...invalid.map((_, i) => leaf(i + 1))),
    ...exerciseDetail(1), ...exerciseDetail(2), [workPath(102)]: { status: 403 }
  });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, invalid.length - 1);
  assert.ok(items.every(item => item.id !== '11-1' && item.checkPending));
  assert.equal(http.calls.filter(c => c.url.includes('/leaf_info/')).length, invalid.length);
});

test('Rain Classroom continues reading a known work schedule after the detail budget is exhausted', async () => {
  const tasks = Array.from({ length: 15 }, (_, i) => leaf(i + 1));
  const progress = { 14: { total: 6, done: 4 }, 15: { total: 3, done: 3 } };
  const http = mock({
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [], progress),
    [treePath(11)]: chapter(...tasks)
  });
  const { items } = await rain.read(bind(), http);
  assert.equal(items.length, 14);
  assert.equal(items.find(item => item.id === '11-14').checkPending, false);
  assert.ok(!items.some(item => item.id === '11-15'));
  assert.equal(http.calls.filter(c => c.url.includes('/leaf_info/')).length, 12);
  assert.equal(http.calls.filter(c => c.url === origin + schedulePath(11)).length, 1);
});

test('Rain Classroom does not reuse ordinary work progress across courses or refreshes', async () => {
  for (const complete of [11, 12]) {
    const routes = { [list]: success([schoolCourse(11), schoolCourse(12)]) };
    for (const cid of [11, 12]) {
      Object.assign(routes, scheduleRoutes(cid, [], { 7: { total: 1, done: Number(cid === complete) } }));
      routes[treePath(cid)] = chapter(leaf(7));
    }
    const http = mock(routes);
    const { items } = await rain.read(bind(), http);
    assert.deepEqual(items.map(i => [i.id, i.checkPending]), [[(complete === 11 ? '12' : '11') + '-7', false]]);
    assertReadOnly(http, [profile, upcoming, ...Object.keys(routes)]);
  }
});

test('Rain Classroom applies all available progress before a missing detail can throttle the next request', async () => {
  const http = mock({
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [], { 2: { total: 1, done: 1 }, 3: { total: 1, done: 0 } }),
    [treePath(11)]: chapter(leaf(1), leaf(2), leaf(3), leaf(4)),
    [infoPath(1)]: { status: 429 }
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(i => [i.id, i.checkPending]), [['11-1', true], ['11-3', false], ['11-4', true]]);
  assert.equal(http.calls.at(-1).url, origin + infoPath(1));
});

test('Rain Classroom falls back to work details on access errors, stops on cancellation, expired sessions and rate limits', async () => {
  for (const stage of [classroomPath(11), schedulePath(11)]) {
    for (const failure of [401, 403, 429, 'cancel']) {
      const http = mock({
        [list]: success([schoolCourse(11)]),
        ...scheduleRoutes(11, [], {}),
        [treePath(11)]: chapter(leaf(1), leaf(2)),
        ...exerciseDetail(1), [stage]: { status: failure }
      });
      const request = http.request;
      http.request = async (...args) => {
        const response = await request(...args);
        if (args[0] === origin + stage && failure === 'cancel') throw new HomeworkFailure('cancel');
        return response;
      };
      if (failure === 401 || failure === 'cancel') {
        await assert.rejects(rain.read(bind(), http), reason(failure === 401 ? 'auth' : 'cancel'));
      } else {
        const { items } = await rain.read(bind(), http);
        assert.deepEqual(items.map(i => i.id), failure === 403 ? ['11-2'] : ['11-1', '11-2']);
        assert.ok(items.every(i => i.checkPending));
      }
      assert.equal(http.calls.filter(c => c.url === origin + stage).length, 1);
      if (failure !== 403) assert.equal(http.calls.at(-1).url, origin + stage);
    }
  }
});

test('Rain Classroom checks web progress once and reads quiz details only for the remaining unsubmitted leaf', async () => {
  const http = mock({
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [1, 2, 3, 4], {
      1: { status: 5 }, 2: { status: 5 }, 3: { status: 5 }, 4: { status: 2 }
    }),
    [infoPath(4)]: biz(204),
    [quizPath(204)]: quiz({ is_submitted: false })
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(t => t.title), ['模拟练习4']);
  assert.equal(items[0].assessment, '测验');
  const paths = [profile, list, upcoming, treePath(11), classroomPath(11), schedulePath(11), infoPath(4), quizPath(204)];
  assertReadOnly(http, paths);
  assert.deepEqual(http.calls.map(c => c.url).sort(), paths.map(p => origin + p).sort());
  const progress = http.calls.filter(c => [classroomPath(11), schedulePath(11)].includes(c.url.slice(origin.length)));
  assert.deepEqual(progress.map(c => c.url), [origin + classroomPath(11), origin + schedulePath(11)]);
  for (const { headers } of progress) {
    assert.equal(headers.get('x-client'), 'web');
    assert.equal(headers.get('uv-id'), '55');
    assert.equal(headers.get('university-id'), '55');
  }
  for (const call of http.calls.filter(c => !progress.includes(c))) {
    assert.equal(call.headers.get('x-client'), 'app');
    assert.equal(call.headers.has('uv-id'), false);
    assert.equal(call.headers.has('university-id'), false);
  }
});

test('Rain Classroom marks configuration-only quiz responses as unverified unless web progress confirms the leaf', async () => {
  const http = mock({
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [1, 2, 3], { 1: { status: 2 }, 2: { done: 3, total: 3 } }),
    [infoPath(1)]: biz(201), [quizPath(201)]: { status: 403 },
    [infoPath(2)]: biz(202), [quizPath(202)]: quiz({ score: 10 }),
    [infoPath(3)]: biz(203), [quizPath(203)]: quiz({ is_submitted: false })
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(item => item.checkPending), [false, true, false]);
});

test('Rain Classroom distinguishes submission status from question counts and falls back for unknown progress', async () => {
  const routes = {
    [list]: success([schoolCourse(11)]),
    ...scheduleRoutes(11, [1, 2, 3, 4, 5, 6, 7], {
      1: { status: 1, done: 8, total: 8 }, 2: { status: 2, done: 8, total: 8 },
      3: { done: 8, total: 8 }, 4: { status: 'unknown' }, 6: { status: 3 }, 7: { status: 4 }
    })
  };
  for (let id = 1; id <= 5; id++) {
    routes[infoPath(id)] = biz(200 + id);
    routes[quizPath(200 + id)] = quiz({ is_submitted: id === 5 });
  }
  const http = mock(routes);
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(t => t.title).sort(), [1, 2, 3, 4].map(i => scheduleQuiz(i).name));
  const paths = [profile, upcoming, ...Object.keys(routes)];
  assertReadOnly(http, paths);
  assert.deepEqual(http.calls.map(c => c.url).sort(), paths.map(p => origin + p).sort());
});

test('Rain Classroom scopes leaf schedules to the classroom even with identical leaf numbers and titles', async () => {
  const info12 = '/mooc-api/v1/lms/learn/leaf_info/12/7/?classroom_id=12';
  const quiz12 = '/v2/api/web/quiz/quiz_info?classroom_id=12&quiz_id=207';
  const http = mock({
    [list]: success([schoolCourse(11), schoolCourse(12)]),
    ...scheduleRoutes(11, [7], { 7: { status: 5 } }),
    ...scheduleRoutes(12, [7], { 7: { status: 2 } }),
    [info12]: biz(207), [quiz12]: quiz({ is_submitted: false })
  });
  const { items } = await rain.read(bind(), http);
  assert.deepEqual(items.map(t => t.courseId), ['12']);
  const paths = [profile, list, upcoming, info12, quiz12,
    ...[11, 12].flatMap(cid => [treePath(cid), classroomPath(cid), schedulePath(cid)])];
  assertReadOnly(http, paths);
  assert.deepEqual(http.calls.map(c => c.url).sort(), paths.map(p => origin + p).sort());
});

test('Rain Classroom keeps the original quiz submission check when either progress endpoint fails', async () => {
  for (const [endpoint, response] of [
    [classroomPath(11), { status: 403 }],
    [schedulePath(11), { status: 503 }],
    [schedulePath(11), { status: 200, body: '{"success":false,"data":{}}' }]
  ]) {
    const http = mock({
      [list]: success([schoolCourse(11)]),
      ...scheduleRoutes(11, [1, 2], {}),
      [endpoint]: response,
      [infoPath(1)]: biz(201), [quizPath(201)]: quiz({ is_submitted: true }),
      [infoPath(2)]: biz(202), [quizPath(202)]: quiz({ is_submitted: false })
    });
    const { items } = await rain.read(bind(), http);
    assert.deepEqual(items.map(t => t.title), ['模拟练习2']);
    const paths = [profile, list, upcoming, treePath(11), classroomPath(11), infoPath(1), infoPath(2),
      quizPath(201), quizPath(202)];
    if (endpoint === schedulePath(11)) paths.push(endpoint);
    assertReadOnly(http, paths);
    assert.deepEqual(http.calls.map(c => c.url).sort(), paths.map(p => origin + p).sort());
  }
});

test('Rain Classroom stops progress and detail requests immediately after cancellation or throttling', async () => {
  for (const endpoint of [classroomPath(11), schedulePath(11)]) {
    for (const failure of ['cancel', 'limit']) {
      const http = mock({
        [list]: success([schoolCourse(11)]), ...scheduleRoutes(11, [1, 2], {}), [endpoint]: { status: 429 }
      });
      const request = http.request;
      http.request = async (...args) => {
        const response = await request(...args);
        if (failure === 'cancel' && args[0] === origin + endpoint) throw new HomeworkFailure('cancel');
        return response;
      };
      if (failure === 'cancel') {
        await assert.rejects(rain.read(bind(), http), reason('cancel'));
      } else {
        try {
          const { items } = await rain.read(bind(), http);
          assert.deepEqual(items.map(t => t.title).sort(), ['模拟练习1', '模拟练习2']);
        } catch (error) {
          assert.ok(reason('limit')(error));
        }
      }
      assert.equal(http.calls.at(-1).url, origin + endpoint);
      assert.ok(!http.calls.some(c => c.url.includes('/leaf_info/') || c.url.includes('/quiz_info?')));
    }
  }
});

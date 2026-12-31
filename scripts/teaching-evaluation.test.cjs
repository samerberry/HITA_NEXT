const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const read = file => fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8');
function load(file, imports = {}) {
  const js = ts.transpileModule(read('feature/evaluation/' + file), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  const exports = {};
  new Function('require', 'exports', 'canIUse', js)(name => {
    assert.ok(imports[name], 'Unexpected import ' + name);
    return imports[name];
  }, exports, () => true);
  return exports;
}

const model = load('TeachingEvaluation');
const { evaluationCallback, evaluationTasks, evaluationCourses, EVALUATION_SITE, EVALUATION_INDEX } = model;
const taskRow = { TaskId: '12', QuestionnaireName: '学期评价', Semester: '2031-2032-1', TaskStatus: 1,
  AnsweredCount: 2, TotalAnswerCount: 5, EndTime: '2032-02-01 23:59:59', QuestionnaireId: '99' };
const course = { CourseCode: 'TEST', ClassCode: 'A', CourseName: '示例课程', TeacherNames: '甲老师' };
const login = { Code: 'fake-student', Token: 'first', CurrentSemester: taskRow.Semester, UniversityCode: '40039' };

// A local transport double inspects the request object before wire encoding. No campus or device access.
function fixture(...replies) {
  const sent = [];
  const http = {
    RequestMethod: { POST: 'POST' }, HttpDataType: { STRING: 'STRING' },
    createHttp: () => ({
      async request(url, opts) {
        assert.ok(url.startsWith(EVALUATION_SITE + '/'));
        assert.equal(opts.method, 'POST');
        assert.equal(opts.maxRedirects, 0);
        assert.equal(opts.usingCache, false);
        assert.equal(opts.header.Cookie, undefined);
        sent.push({ url, ...opts.extraData });
        assert.ok(replies.length, 'Unexpected request ' + url);
        const next = replies.shift();
        return { responseCode: 200, result: JSON.stringify(next) };
      },
      destroy() {}
    })
  };
  const cryptoFramework = {
    CryptoMode: { ENCRYPT_MODE: 1 },
    createSymKeyGenerator: () => ({ async convertKey() { return {}; } }),
    createCipher: () => ({ async init() {}, async doFinal(data) { return data; } })
  };
  const util = {
    generateRandomUUID: () => 'mock-id',
    TextEncoder: class { encodeInto(text) { return text; } },
    Base64Helper: class { encodeToStringSync(data) { return JSON.parse(data.slice(0, data.lastIndexOf('}') + 1)); } }
  };
  const { TeachingEvaluationClient } = load('TeachingEvaluationClient', {
    './TeachingEvaluation': model, '@kit.NetworkKit': { http }, '@kit.CryptoArchitectureKit': { cryptoFramework },
    '@kit.ArkTS': { util }
  });
  return { sent, client: new TeachingEvaluationClient() };
}

test('only the exact school SPA callback can supply a once-encoded login value', () => {
  const good = EVALUATION_INDEX + '/#/user/init?token=fake%2btoken%3D&next=1';
  assert.equal(evaluationCallback(good), 'fake%2Btoken%3D');
  assert.equal(evaluationCallback(EVALUATION_SITE + '/#/user/init?from=portal&token=a+b'), 'a%2Bb');
  for (const url of [good.replace('https:', 'http:'), good.replace('.com', '.com.example.org'),
    good.replace('.com', '.com@example.org'), good.replace('index.html', 'redirect'),
    good.replace('token=', 'not_token='), EVALUATION_SITE + '/?token=test', EVALUATION_SITE + '/#/user/init?token=%',
    'https://other.example/#/user/init?token=fake']) assert.equal(evaluationCallback(url), '');
});

test('task identity, deadlines, status and verified detail route survive merging historical lists', () => {
  const tasks = evaluationTasks([taskRow, { TaskId: 22, TaskStatus: 0, StartTime: '2032-03-01 16:00:00' }],
    [{ TaskId: 12, TaskStatus: 2 }, { TaskId: 11, TaskStatus: 3 }, { TaskId: 10 }]);
  assert.deepEqual(tasks.map(task => task.id), [12, 22, 11, 10]);
  assert.equal(tasks[0].summary(), '进行中 · 2/5 · 2032-02-01 23:59 截止');
  assert.equal(tasks[1].summary(), '未开始 · 2032-03-01 16:00 开始');
  assert.equal(tasks[2].summary(), '已截止');
  assert.equal(tasks[3].summary(), '已完成');
  assert.equal(tasks[0].webUrl(), EVALUATION_INDEX + '#/my-task/details/UnFinished/0/1/Final/undefined/12?semester=2031-2032-1');
  assert.equal(evaluationTasks([{ ...taskRow, EvaCode: '../bad' }], [])[0].webUrl(), EVALUATION_INDEX);
  assert.throws(() => evaluationTasks([{ TaskId: 'not-an-id' }], []));
  assert.deepEqual(evaluationTasks([], []), []);
});

test('completed entries win per teaching group, pending groups remain separate, a draft is not a submission', () => {
  const [task] = evaluationTasks([taskRow], []);
  const rows = evaluationCourses(task, [course, { ...course, ClassCode: 'B', Status: 1 },
    { ...course, ClassCode: 'C', Status: 2, EndTime: '2031-12-31 12:00:00' }], [{ ...course, Status: 0 }]);
  assert.deepEqual(rows.map(row => row.answered), [true, false, true]);
  assert.equal(rows[0].subtitle(), '甲老师 · 2032-02-01 23:59 截止');
  assert.equal(rows[2].end, '2031-12-31 12:00');
  assert.throws(() => evaluationCourses(task, [{}], []));
  assert.deepEqual(evaluationCourses(task, [], []), []);
});

test('read-only client follows rotated tokens and the different list and course field contracts', async () => {
  const { sent, client } = fixture({ Value: login }, { Token: 'second', Value: { Items: [taskRow] } },
    { Token: 'third', Value: { Items: [] } }, { Value: { Items: [course] } }, { Value: { Items: [course] } });
  await client.login('fake%2Bcallback', 'fake-student');
  const [task] = await client.tasks();
  const rows = await client.courses(task);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].answered, true);
  assert.deepEqual(sent.map(row => row.SystemParams.Token), ['', 'first', 'second', 'third', 'third']);
  assert.deepEqual(sent.map(row => row.SystemParams.ApiName), [
    'Login/GetUserContextByToken', 'Mycos.JP.MyTask.MyTask.GetMyTaskItemByAnswerStatus',
    'Mycos.JP.MyTask.MyTask.GetMyTaskItemByAnswerStatus', 'FinalMyTask/GetMyTaskItemDetailAsync',
    'FinalMyTask/GetMyTaskItemDetailHadAnswerAsync'
  ]);
  assert.equal(sent[0].RequestParams, 'fake%2Bcallback');
  assert.equal(sent[0].SystemParams.SERVICE_TYPE, 'apiservice');
  assert.equal(sent[1].SystemParams.SERVICE_TYPE, undefined);
  assert.equal(sent[1].RequestParams.Status, 'UnFinished');
  assert.equal(sent[2].RequestParams.Status, 'Finished');
  assert.equal(sent[3].SystemParams.SERVICE_TYPE, 'questionnaire');
  assert.equal(sent[3].SystemParams.Semester, taskRow.Semester);
  assert.deepEqual(sent[3].RequestParams, { TaskId: 12, EvaType: 'Final', EvaCode: 1, StatusNew: 1, Filters: {} });
  client.close();
  await assert.rejects(client.tasks());
  assert.equal(sent.length, 5);
});

test('closed tasks can use the roster and check every teacher without opening answers', async () => {
  const { client, sent } = fixture({ Value: login }, { Value: { Items: [] } }, { Value: { Items: [] } },
    { Value: { CourseList: [{ CourseCode: 'PAST', TeacherList: [
      { TeacherName: '甲', AnswerStatus: 2 }, { TeacherName: '乙', AnswerStatus: 0 }
    ] }] } });
  await client.login('fake', '');
  const [task] = evaluationTasks([], [{ ...taskRow, TaskStatus: 3 }]);
  const [row] = await client.courses(task);
  assert.equal(row.status, 3);
  assert.equal(row.answered, false);
  assert.equal(row.teachers, '甲、乙');
  assert.equal(sent[1].RequestParams.StatusNew, 2);
  assert.equal(sent[3].RequestParams.QuestionnaireId, '99');
  assert.equal(sent[3].SystemParams.ApiName, 'FinalTaskAndQuestionnaire/GetFinalQuestionnaireHeaderAsync');
});

test('account mismatches and failed responses do not become empty evaluation lists', async () => {
  const { client, sent } = fixture({ Value: login });
  await assert.rejects(client.login('fake', 'other-student'));
  await assert.rejects(client.tasks());
  assert.equal(sent.length, 1);
  for (const result of [{ Code: -3, Value: {} }, { Success: false }, { Value: {} }, { Value: { Items: 'broken' } }]) {
    const next = fixture({ Value: login }, result);
    await next.client.login('test', '');
    await assert.rejects(next.client.tasks());
    assert.equal(next.sent.length, 2);
  }
});

test('the score page keeps its selected campus, both header hosts and the manual website flow', () => {
  const score = read('pages/ScorePage');
  const page = read('pages/TeachingEvaluationPage');
  assert.match(score, /label: '教学评价'[\s\S]*?this\.openTeachingEvaluation\(\)[\s\S]*?label: '刷新'/);
  assert.match(score, /const campus = CAMPUSES\[this\.campusIndex\][\s\S]*?if \(this\.presentedAsSheet\) this\.onClose\(\);[\s\S]*?'pages\/TeachingEvaluationPage', params: \{ campus: campus, studentType: studentType/);
  assert.match(page, /easWebLoginConfigFor\(this\.campus, studentType\)\.jwtsUrl/);
  assert.doesNotMatch(page, /campusIndex|CAMPUS_NAMES|校区选择|runJavaScript|javaScriptOnDocumentStart|console\./);
  assert.match(page, /incognitoMode: true/);
  assert.match(page, /this\.web\.loadUrl\(task\.webUrl\(\)\)/);
  assert.match(page, /this\.client\.close\(\)/);
  assert.doesNotMatch(read('feature/evaluation/TeachingEvaluationClient'), /Submit|SaveAnswer|SendAnswer|console\.|preferences/i);
});

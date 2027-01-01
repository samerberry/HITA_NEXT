const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const { inputRows } = require('./xiaoyi-inputs.cjs');

const read = file => fs.readFileSync(path.resolve(__dirname, '..', file), 'utf8');
const config = JSON.parse(read('docs/xiaoyi-study-tools.json'));
const profile = JSON.parse(read('entry/src/main/resources/base/profile/insight_intent.json'));
const prompt = read('docs/xiaoyi-timetable-agent-prompt.txt');
const tools = new Map(config.tools.map(tool => [tool.intentName, tool]));

// The device plugin supplies these fields even when the user never states an ID.
const inputs = {
  Timetable: {
    optional: ['startDate', 'endDate', 'relativeDate', 'teachingWeek', 'dayOfWeek', 'queryMode', 'offset', 'limit'],
    numbers: ['teachingWeek', 'dayOfWeek', 'offset', 'limit']
  },
  StudyQuery: {
    required: ['action'], optional: ['keyword', 'subjectId', 'status', 'dueDate', 'offset', 'limit'],
    numbers: ['offset', 'limit']
  },
  CampusQuery: {
    required: ['action'],
    optional: ['keyword', 'dueDate', 'status', 'term', 'startTime', 'endTime', 'minutes', 'offset', 'limit'],
    numbers: ['minutes', 'offset', 'limit']
  },
  PrepareCourse: {
    required: ['requestKey', 'courseName', 'date', 'startTime', 'endTime'],
    optional: ['place', 'teacher', 'subjectId']
  },
  PrepareHomework: {
    required: ['requestKey'],
    optional: ['courseName', 'subjectId', 'title', 'note', 'dueDate', 'dueTime', 'remindDate', 'remindTime']
  },
  PrepareTaskCompletion: { required: ['requestKey', 'taskId'] },
  PrepareSchedule: {
    required: ['kind', 'requestKey'], optional: ['title', 'date', 'startTime', 'endTime', 'place', 'keyword', 'minutes'],
    numbers: ['minutes']
  },
  LearningOperation: { required: ['operationId'] },
  ConfirmLearningOperation: { required: ['operationId'] },
  OpenCampusService: { required: ['service'] }
};

test('Xiaoyi tools match the app intents and only confirmation and service navigation run in the foreground', () => {
  const names = Object.keys(inputs).sort();
  assert.deepEqual(config.tools.map(tool => tool.intentName).sort(), names);
  assert.deepEqual(profile.insightIntents.map(intent => intent.intentName).sort(), names);
  assert.equal(config.bundleName, 'cn.berry.hitanext');
  assert.equal(config.pluginVersion, 'V10');
  assert.equal(config.intentVersion, '0.1.0');
  assert.equal(read('AppScope/app.json5').match(/"bundleName"\s*:\s*"([^"]+)"/)?.[1], config.bundleName);
  for (const intent of profile.insightIntents) {
    const { intentName, domain, intentVersion, uiAbility } = intent;
    const mode = ['ConfirmLearningOperation', 'OpenCampusService'].includes(intentName) ? 'foreground' : 'background';
    assert.equal(domain, config.domain, intentName);
    assert.equal(intentVersion, config.intentVersion, intentName);
    assert.equal(uiAbility.ability, config.abilityName, intentName);
    assert.deepEqual(uiAbility.executeMode, [mode], intentName);
    assert.equal(tools.get(intentName).executeMode, mode, intentName);
  }
});

test('56 inputs keep their per-tool names, types and 15 required flags', () => {
  const fields = config.tools.flatMap(tool => Object.values(tool.inputs));
  assert.equal(fields.length, 56);
  assert.equal(fields.filter(field => field.required).length, 15);
  for (const [name, { required = [], optional = [], numbers = [] }] of Object.entries(inputs)) {
    const schema = tools.get(name).inputs;
    assert.deepEqual(Object.keys(schema).sort(), [...required, ...optional].sort(), name);
    for (const [key, field] of Object.entries(schema)) {
      const label = name + '.' + key;
      assert.equal(field.required ?? false, required.includes(key), label);
      assert.equal(field.type, numbers.includes(key) ? 'Double' : 'String', label);
      assert.ok(field.description.trim(), label);
      if (['requestKey', 'operationId', 'subjectId', 'taskId'].includes(key)) {
        assert.equal(Object.hasOwn(field, 'default'), false, label);
      }
    }
  }
});

test('query modes, schedule kinds and pagination preserve the agent defaults', () => {
  const timetable = tools.get('Timetable').inputs;
  const study = tools.get('StudyQuery').inputs;
  assert.deepEqual(timetable.queryMode.enum, ['range', 'firstClass', 'nextClass', 'currentClass', 'upcomingExams']);
  assert.deepEqual(study.action.enum, ['courses', 'tasks']);
  assert.deepEqual(study.status.enum, ['pending', 'completed', 'all']);
  const campus = tools.get('CampusQuery').inputs;
  assert.deepEqual(campus.action.enum, ['schedule', 'study', 'grades', 'credits', 'rooms', 'contacts']);
  assert.deepEqual(campus.status.enum, ['final', 'midterm']);
  assert.deepEqual(tools.get('PrepareSchedule').inputs.kind.enum, ['schedule', 'study']);
  for (const [name, tool] of tools) {
    const defaults = Object.fromEntries(Object.entries(tool.inputs)
      .filter(([, field]) => Object.hasOwn(field, 'default')).map(([key, field]) => [key, field.default]));
    const expected = name === 'Timetable' ? { queryMode: 'range', offset: 0, limit: 10 } :
      name === 'StudyQuery' ? { status: 'pending', offset: 0, limit: 10 } :
      name === 'CampusQuery' ? { offset: 0, limit: 10 } : {};
    assert.deepEqual(defaults, expected, name);
  }
});

test('explicit study starts accept a duration instead of an end and do not inherit an automatic slot length', () => {
  const schedule = tools.get('PrepareSchedule').inputs;
  assert.match(schedule.startTime.description, /endTime.*或.*minutes/);
  assert.match(schedule.minutes.description, /startTime.*endTime.*明确.*自动找空档.*默认/);
  assert.equal(schedule.minutes.default, undefined);
  assert.match(prompt, /明确时长时传 startTime 和 minutes，省略 endTime/);
  assert.match(prompt, /只说开始时刻时追问结束时刻或自习时长/);
});

test('campus service navigation has no form inputs and never implies that the user finished an action', () => {
  const service = tools.get('OpenCampusService');
  assert.deepEqual(service.inputs.service.enum, ['contacts', 'venue', 'mailbox', 'finance', 'evaluation']);
  assert.deepEqual(inputRows('OpenCampusService').map(row => row.name), ['service']);
  for (const value of service.inputs.service.enum) {
    assert.ok(service.inputs.service.description.includes(value));
    assert.ok(prompt.includes('service=' + value));
  }
  assert.match(prompt, /action=contacts.*keyword/);
  assert.match(prompt, /实际调用.*本次返回.*严禁.*函数调用.*发给用户/);
  assert.match(prompt, /问电话.*只查办事窗口.*禁止打开页面/);
  assert.match(prompt, /补办学生证去哪儿.*办事窗口和办公电话.*CampusQuery/);
  assert.match(prompt, /OpenCampusService.*重复提问或未查到也不跳转/);
  assert.match(prompt, /status=opened.*仅表示页面已打开/);
  assert.match(config.output.result.children.data.description, /opened/);
});

test('the shared output exposes only code and result with required JSON text in result.data', () => {
  const { code, result } = config.output;
  assert.deepEqual(Object.keys(config.output).sort(), ['code', 'result']);
  assert.equal(code.type, 'Double');
  assert.equal(result.type, 'Object');
  assert.deepEqual(Object.keys(result.children), ['data']);
  assert.equal(result.children.data.type, 'String');
  assert.equal(result.children.data.required, true);
  for (const key of ['courses', 'records', 'status', 'operationId', 'course', 'task', 'event', 'saved']) {
    assert.match(result.children.data.description, new RegExp('\\b' + key + '\\b'));
  }
  for (const tool of tools.values()) assert.equal(tool.output, undefined, tool.intentName);
});

test('both task query and completion tell Xiaoyi to respect platform ownership', () => {
  for (const name of ['StudyQuery', 'PrepareTaskCompletion']) {
    const { description } = tools.get(name);
    assert.match(description, /readOnly/);
    assert.match(description, /platform/);
    assert.match(description, /原平台/);
  }
  assert.match(prompt, /readOnly.*platform.*只读/);
  assert.match(prompt, /原平台.*不调用\s*PrepareTaskCompletion/);
});

test('the role prompt covers all tools and derives optional inputs and identifiers from context', () => {
  for (const name of Object.keys(inputs)) assert.match(prompt, new RegExp('\\b' + name + '\\b'));
  assert.match(prompt, /result\.data/);
  assert.match(prompt, /可选.*省略/);
  assert.match(prompt, /subjectId.*taskId.*operationId.*返回/);
  assert.match(prompt, /requestKey.*随机\s*UUID/);
  assert.doesNotMatch(prompt, /\brequestKey["'”]?\s*[:=：]\s*["'“]?[a-zA-Z0-9_-]{8,80}/);
  assert.match(prompt, /request_key_conflict.*换新.*重试一次/);
});

test('the role prompt separates suggestions from writes and requires a saved receipt', () => {
  assert.match(prompt, /空档.*不创建/);
  assert.match(prompt, /明晚.*dueDate=明天.*keyword=晚上.*period.*晚上/);
  assert.match(prompt, /\bconflict\b.*no_slot.*不擅自改/);
  assert.match(prompt, /needs_confirmation.*operationId.*ConfirmLearningOperation/);
  assert.match(prompt, /\bLearningOperation\b.*operationId.*只有\s*status\s*=\s*saved/);
  assert.match(prompt, /cancelled.*expired/);
  assert.match(prompt, /绝不向用户索要 operationId/);
  assert.match(prompt, /缺少本次回执编号.*不调用 LearningOperation.*不重建草稿.*CampusQuery.*不推断已保存或已取消/);
  assert.match(prompt, /(禁止|不要|不)连续轮询/);
});

test('portal input arrays preserve types and flags without presetting private or optional values', () => {
  for (const [name, tool] of tools) {
    const inputs = JSON.parse(JSON.stringify(inputRows(name)));
    assert.deepEqual(inputs.map(row => row.name), Object.keys(tool.inputs));
    inputs.forEach((row, order) => {
      const spec = tool.inputs[row.name];
      assert.equal(row.position, String(order + 1));
      assert.equal(row.order, order);
      assert.equal(row.type, spec.type);
      assert.equal(row.required, spec.required ?? false);
      assert.equal(row.defaultValue, '');
      assert.equal(row.supportEnable, true);
      assert.equal(row.method, 'Body');
      assert.equal(Object.hasOwn(row, 'id'), false);
    });
  }
  assert.deepEqual(inputRows('CampusQuery').filter(r => r.isSensitive).map(r => r.name), ['keyword']);
  assert.deepEqual(inputRows('PrepareSchedule').filter(r => r.isSensitive).map(r => r.name).sort(), ['place', 'title']);
  assert.throws(() => inputRows('Unknown'));
});

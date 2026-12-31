const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');

function load(file, overrides = {}, cache = new Map()) {
  file = path.resolve(root, file);
  if (cache.has(file)) return cache.get(file).exports;
  const mod = { exports: {} }; cache.set(file, mod);
  const compiled = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText;
  new Function('require', 'module', 'exports', compiled)(name => {
    if (overrides[name]) return overrides[name];
    if (name.startsWith('@kit.')) return {};
    return load(path.resolve(path.dirname(file), name + '.ets'), overrides, cache);
  }, mod, mod.exports);
  return mod.exports;
}
const { LearningTask, LearningContext, LearningTaskRules: rules } = load('common/model/learning/LearningTask.ets');
const now = new Date(2026, 9, 27, 14, 0).getTime();

test('平台选课按学期、教师区分重名课程，原本同课号同名的班级不能在删除后自动改绑', () => {
  const { HomeworkCourses } = load('feature/learning/platform/HomeworkCourses.ets');
  const data = new LearningContext();
  data.timetables = [{ id: 'other', code: 'next', name: '春季', startTime: now + 1, endTime: now + 2 },
    { id: 'a', code: 'fall', name: '秋季', startTime: now - 1, endTime: now + 1 }];
  data.subjects = ['1', '2', '3'].map(id => ({ id, name: '数学', code: 'MA', timetableId: id === '3' ? 'other' : 'a' }));
  data.events = ['1', '2'].map(id => ({ subjectId: id, type: 'CLASS', from: now, teacher: '教师' + id, place: '教室' + id }));
  const remote = Object.assign(new LearningTask(), { platform: 'rain', platformCourseId: 'c', courseName: '数学', dueAt: now });
  const menu = new HomeworkCourses(remote, data);
  assert.deepEqual(menu.options.map(item => item.id), ['1', '2', '3']);
  assert.match(menu.options[1].subtitle, /秋季.*教师2.*教室2/);
  remote.platformCourseLink = menu.targets.get('2');
  assert.ok(rules.belongsToSubject(remote, data, 'a', '2'));
  assert.equal(new HomeworkCourses(remote, data).options[0].title, '解除关联');
  data.subjects.splice(1, 1);
  assert.equal(rules.belongsToSubject(remote, data, 'a', '1'), false);
  remote.platformCourseLink = new HomeworkCourses(remote, data).targets.get('1');
  data.subjects[0].id = 'updated';
  assert.ok(rules.belongsToSubject(remote, data, 'a', 'updated'));
});

const { TaskRecognition } = load('feature/learning/TaskRecognition.ets');
const { EasTimetable } = load('common/model/timetable/TimetableModels.ets');
const localTime = (day, hour = 0, minute = 0) => new Date(2026, 11, day, hour, minute).getTime();
const scan = (text, table) => TaskRecognition.scan(text, localTime(27, 10), table);

const homeworkNotice = '【离散数学作业通知】\n\n各位同学，请完成教材第六章课后习题第 1、3、5、8、12 题，' +
  '并将手写作业扫描为 PDF 文件提交至雨课堂。\n\n截止时间：2027年1月3日 23:59\n\n请大家注意合理安排时间，逾期不予补交。';
const homeworkOcr = '【离散数学作业通知】\n各位同学,请完成教材第六章课后\n习题第 1、3、5、8、12 题,并将\n' +
  '手写作业扫描为 PDF 文件提交至雨\n课堂。\n截止时间:2027年1月3日 23:59\n请大家注意合理安排时间,逾期不\n予补交。';

test('粘贴通知、真机 OCR、标题和题号被切断时均只生成一个有完整备注的作业', () => {
  for (const input of [homeworkNotice, homeworkNotice.replace(/\n/g, ''), homeworkOcr,
    homeworkOcr.replace('散数', '散\n数').replace('第 1、', '第\n1、').replace(' 23:59', '\n23：59'),
    homeworkOcr.replace('时间:2027年1月3日 23:59', '时\n间:2027 年 1 月 3 日 23 : 59')]) {
    const rows = scan(input);
    assert.equal(rows.length, 1, input);
    const row = rows[0];
    assert.deepEqual([row.title, row.dueAt, row.allDay, row.until, row.warning],
      ['离散数学 · 第六章课后习题', localTime(34, 23, 59), false, 0, '']);
    assert.match(row.homework.details, /第 1、3、5、8、12 题.*手写.*PDF.*雨课堂/);
    const data = new LearningContext();
    data.subjects.push({ name: '离散数学', id: 'discrete', timetableId: 'fall', code: 'DM' },
      { name: '数学', id: 'other', timetableId: 'fall', code: 'MA' });
    const draft = TaskRecognition.fill(row, new LearningTask(), data, { id: 'fall' });
    assert.equal(draft.subjectId, 'discrete');
    assert.match(draft.note, /第六章课后习题/);
    assert.match(draft.note, /提交至雨课堂/);
    assert.match(draft.note, /合理安排时间.*逾期不予补交/);
  }
});

test('作业去重保留同标题、同截止但题号不同的通知，独立日程和考试不并入作业', () => {
  const rows = scan([homeworkNotice, homeworkNotice, homeworkNotice.replace('3、5', '4、6'),
    '明天 14:00-15:30 小组讨论', '线性代数期末考试 后天 10:00-12:00 考场：A301'].join('\n'));
  assert.equal(rows.length, 4);
  assert.match(rows[1].source, /4、6/);
  assert.equal(rows[2].title, '小组讨论');
  assert.equal(rows[3].asExam('fall', []).name, '线性代数');
  assert.equal(scan(homeworkNotice.replace('2027年1月3日', '2027年2月29日'))[0].dueAt, 0);
  assert.equal(scan('【数据结构作业】请完成习题\n截止时间：明天或后天')[0].dueAt, 0);
});

test('作业区分发布和截止日期，保留分行的时刻，也支持没有标题的口语通知', () => {
  const rows = scan('【线性代数作业通知】\n发布时间：12月27日\n第一章习题第 2、3 题\n截止日期：2027年1月3日\n截止时间：23:59\n' +
    '读书会 地点：A302\n后天19:00');
  assert.deepEqual(rows.map(row => [row.title, row.dueAt]), [
    ['线性代数 · 第一章习题', localTime(34, 23, 59)], ['读书会', localTime(29, 19)]
  ]);
  const report = scan('请于明天晚上十点前完成数据结构实验报告，并以 PDF 文件提交到学习通。')[0];
  assert.deepEqual([report.title, report.dueAt, report.homework.details],
    ['完成数据结构实验报告', localTime(28, 22), 'PDF · 学习通']);
  assert.equal(scan('12月28日交作业')[0].title, '交作业');
});

test('OCR keeps deadline lines with their titles and separates notices without inferring an extra task from the status bar', () => {
  const rows = scan('10:56\n数据结构作业\n截止时间：2027 年 1 月 6 日 20:30\n小组自习 明天 14:00-15:00 地点：A302');
  assert.deepEqual(rows.map(r => [r.title, r.dueAt, r.until, r.place]), [
    ['数据结构作业', localTime(37, 20, 30), 0, ''],
    ['小组自习', localTime(28, 14), localTime(28, 15), 'A302']
  ]);
  assert.equal(rows[0].source.includes('自习'), false);
  assert.equal(scan('通知\n @全体成员').length, 0);
  assert.equal(scan('2027年1月6日\n20:30\n数据结构作业')[0].title, '数据结构作业');
});

test('a shared study invitation creates a private preview for its actual date, excluding the room lookup time', () => {
  const rows = scan('一起自习 2027/1/3 14:00–15:50 地点：正心楼203\n空教室查询于 12/27 09:45，未预约');
  assert.equal(rows.length, 1);
  const e = rows[0].asEvent('my timetable');
  assert.deepEqual([e.name, e.place, e.type, e.from, e.to, e.timetableId],
    ['一起自习', '正心楼203', 'OTHER', localTime(34, 14), localTime(34, 15, 50), 'my timetable']);
  assert.notEqual(rows[0].asEvent('my timetable').id, e.id);
});

test('weekday, Chinese time, day-only and month rollover stay local and repeated lines are collapsed', () => {
  const rows = scan('班会\n地点：正心楼203 时间：下周四下午两点至四点；明晚八点半截止 交报告\n明晚八点半截止 交报告\n01-08 读书会');
  assert.equal(rows.length, 3);
  assert.deepEqual([rows[0].title, rows[0].dueAt, rows[0].until, rows[0].place],
    ['班会', localTime(31, 14), localTime(31, 16), '正心楼203']);
  assert.equal(rows[1].dueAt, localTime(28, 20, 30));
  assert.equal(rows[2].dueAt, localTime(39));
  assert.equal(rows[2].allDay, true);
  assert.equal(scan('今晚 23:59 前完成第 1.2 章')[0].dueAt, localTime(27, 23, 59));
});

test('absolute dates, numbered notices, a rescheduled event and invalid times do not silently roll forward', () => {
  const numbered = scan('1.12月28日15:00提交作业\n2.12月30日19:00开会');
  assert.deepEqual(numbered.map(r => [r.title, r.dueAt]), [['提交作业', localTime(28, 15)], ['开会', localTime(30, 19)]]);
  const moved = scan('高数 从12月27日 9:00调整至12月29日 9:00')[0];
  assert.deepEqual([moved.title, moved.dueAt], ['高数', localTime(29, 9)]);
  for (const input of ['提交作业', '2027-02-29 14:20 开会', '明天 26:00 上课', '明天或后天交作业', '今晚十二点截止']) {
    const row = scan(input)[0];
    assert.ok(row.warning, input);
    assert.equal(row.dueAt, 0, input);
    assert.equal(row.until, 0);
  }
  assert.equal(scan('明天 15:00-13:00 班会')[0].until, 0);
  assert.ok(scan('昨天 9:00 答辩')[0].warning);
});

test('week numbers resolve against the selected timetable only and require valid periods', () => {
  const sheet = Object.assign(new EasTimetable(), {
    startTime: localTime(21), endTime: localTime(35) - 1,
    scheduleStructure: [{ from: { hour: 8, minute: 5 } }, { to: { hour: 9, minute: 50 } }]
  });
  const text = '第2周周二 第1-2节 大物实验';
  const row = scan(text, sheet)[0];
  assert.deepEqual([row.title, row.dueAt, row.until], ['大物实验', localTime(29, 8, 5), localTime(29, 9, 50)]);
  assert.equal(scan(text)[0].dueAt, 0);
  assert.equal(scan('第3周周一 第1-2节 实验', sheet)[0].dueAt, 0);
  assert.equal(scan('明天第3-4节 实验', sheet)[0].dueAt, 0);
});

test('recognition preserves the source, existing associations and reminder offset without modifying the original draft', () => {
  const data = new LearningContext();
  const sheet = { id: 'autumn' };
  data.subjects.push({ name: '高数', timetableId: 'autumn', id: '1', code: 'MA' },
    { name: '高数', timetableId: 'spring', id: '2', code: 'MA' });
  const row = scan('高数 明天 15:00 截止')[0];
  const base = Object.assign(new LearningTask(), { note: 'memo', dueAt: localTime(29, 9), remindAt: localTime(29, 8) });
  const draft = TaskRecognition.fill(row, base, data, sheet);
  assert.deepEqual([draft.courseCode, draft.subjectId, draft.timetableId, draft.remindAt, draft.note],
    ['MA', '1', 'autumn', localTime(28, 14), 'memo\n' + row.source]);
  assert.equal(base.subjectId, '');
  assert.equal(TaskRecognition.fill(row, base, data).subjectId, '');
  assert.equal(TaskRecognition.fill(row, task({ subjectId: 'user-choice' }), data, sheet).subjectId, 'user-choice');
  assert.equal(TaskRecognition.fill(row, { ...base, kind: 'OTHER' }, data, sheet).subjectId, '');
});

test('a missing, ambiguous or invalid date never inherits a deadline or notification from the editor', () => {
  const base = Object.assign(new LearningTask(), { dueAt: localTime(29), allDay: true, remindAt: localTime(29, 8),
    notifiedAt: localTime(29, 8), note: 'memo', subjectId: 'math' });
  for (const text of ['补交作业', '高数 明天或后天交报告', '高数 2027年2月29日 15:00-17:00', '明天 26:00 提交']) {
    const row = scan(text)[0];
    const draft = TaskRecognition.fill(row, base, new LearningContext());
    assert.deepEqual([draft.dueAt, draft.allDay, draft.remindAt, draft.notifiedAt, draft.subjectId],
      [0, false, 0, 0, 'math'], text);
    assert.equal(draft.note, 'memo\n' + row.source);
  }
  assert.equal(base.remindAt, localTime(29, 8));
  assert.equal(base.allDay, true);
  const dateOnly = scan('考试日期：2027年1月7日 离散数学')[0];
  assert.equal(dateOnly.asExam('autumn', []).from, 0, 'an all-day notice has no confirmed start time');
});

test('exam screenshots separate sittings, recognize split date / time / room lines and use only a unique local course', () => {
  const rows = scan('10:56\n考试安排\n课程名称：高等数学（1）\n考试日期：2027-01-07\n' +
    '考试时间：14:00:00-16:00:00\n考试地点：致知楼301\n座位号：19\n' +
    '课程名称：数据结构\n考试日期：2027年1月8日（星期五）\n考试时间：08:00--10:00\n考场：主楼201');
  assert.equal(rows.length, 2);
  const subjects = [{ id: 'math', timetableId: 'autumn', name: '高等数学（1）' },
    { id: 'other-term', timetableId: 'spring', name: '高等数学（1）' }];
  const exam = rows[0].asExam('autumn', subjects);
  assert.deepEqual([exam.type, exam.name, exam.timetableId, exam.from, exam.to, exam.place, exam.subjectId, exam.examSource],
    ['EXAM', '高等数学（1）', 'autumn', localTime(38, 14), localTime(38, 16), '致知楼301', 'math', '']);
  assert.equal(rows[0].asEvent('autumn').type, 'OTHER');
  assert.equal(rows[0].asExam('autumn', [...subjects, { ...subjects[0], id: 'ambiguous' }]).subjectId, '');
  const next = rows[1].asExam('autumn', subjects);
  assert.deepEqual([next.name, next.subjectId, next.from, next.to, next.place],
    ['数据结构', '', localTime(39, 8), localTime(39, 10), '主楼201']);
  for (const text of ['《线性代数》期末考试 明天 8:00-10:00 地点：A302', '课程名称：线性代数 2027-01-06 14:00-16:00 地点：A302']) {
    assert.equal(scan(text)[0].asExam('autumn', []).name, '线性代数');
  }
});

test('the local photo reader processes one URI and closes every resource on OCR failure, success and cancellation', async () => {
  const calls = [];
  let cancel = false;
  let fail = true;
  const { TaskPhotoReader } = load('feature/learning/TaskPhotoReader.ets', {
    '@kit.MediaLibraryKit': { photoAccessHelper: {
      PhotoSelectOptions: class {}, PhotoViewMIMETypes: { IMAGE_TYPE: 'image' },
      PhotoViewPicker: class {
        async select(options) {
          assert.deepEqual([options.maxSelectNumber, options.MIMEType], [1, 'image']);
          return { photoUris: cancel ? [] : ['photo'] };
        }
      }
    }},
    '@kit.CoreFileKit': { fileIo: { OpenMode: { READ_ONLY: 0 },
      async open(uri) { calls.push(uri); return { fd: 7 }; }, async close() { calls.push('close'); } } },
    '@kit.ImageKit': { image: { PixelMapFormat: { RGBA_8888: 1 }, createImageSource: fd => ({
      getImageInfo: async () => ({ size: { width: 4000, height: 2000 } }),
      createPixelMap: async options => {
        calls.push(options.desiredSize);
        return { release: async () => calls.push('pixels') };
      },
      release: async () => calls.push('image')
    }) } },
    '../../common/util/ImageOrientation': { ImageOrientation: { orientation: () => 1, applyOrientation: () => {} } },
    '@kit.CoreVisionKit': { textRecognition: { init: async () => true,
      recognizeText: async () => { if (fail) throw new Error('OCR failed'); return { value: '  读书会  ' }; },
      release: async () => calls.push('ocr') } }
  });
  const expected = ['photo', { width: 3200, height: 1600 }, 'ocr', 'pixels', 'image', 'close'];
  await assert.rejects(TaskPhotoReader.pick(), /识别失败/);
  assert.deepEqual(calls.splice(0), expected);
  fail = false;
  assert.equal(await TaskPhotoReader.pick(), '读书会');
  assert.deepEqual(calls.splice(0), expected);
  cancel = true;
  assert.equal(await TaskPhotoReader.pick(), '');
  assert.deepEqual(calls, []);
});
const task = values => Object.assign(new LearningTask(), { title: 'Exercises', timetableId: 'term', subjectId: 'math', courseName: 'Math' }, values);

test('a saved all-day reminder stays readable after a time-zone change; only saving enforces the deadline rule', () => {
  const late = task({ id: 'late', dueAt: new Date(2026, 9, 27, 8).getTime(), allDay: true });
  late.remindAt = rules.deadline(late) + 3600000;
  assert.equal(rules.storedValidation(late), '');
  assert.equal(rules.validation(late), '提醒时间不能晚于截止时间');
});

test('Today previews one visible pending task by effective deadline, then creation and insertion order', () => {
  const timed = task({ id: 'early', dueAt: now, createdAt: 1 });
  const newer = task({ id: 'newer', dueAt: now, createdAt: 2 });
  const allDay = task({ allDay: true, dueAt: rules.dayStart(now) });
  const undated = task({ dueAt: 0, createdAt: 0 });
  const hidden = task({ dueAt: now - 1, showInToday: false });
  const order = [undated, allDay, newer, hidden, timed];
  assert.equal(rules.firstForToday(order), timed);
  assert.equal(rules.firstForToday([timed, { ...timed, id: 'same-ms' }]), timed);
  assert.equal(rules.firstForToday([undated, allDay]), allDay);
  assert.equal(rules.firstForToday([hidden, undated]), undated);
  assert.equal(rules.firstForToday([hidden]), undefined);
  assert.equal(rules.firstForToday([]), undefined);
});

test('personal tasks work without a timetable and keep their own category', () => {
  const personal = Object.assign(new LearningTask(), { kind: 'OTHER', title: '取快递', remindAt: now });
  assert.equal(rules.validation(personal), '');
  assert.equal(rules.kindLabel(personal.kind), '其他');
  assert.equal(rules.firstForToday([personal]), personal);
  assert.equal(rules.group(personal, now), 3);
  assert.equal(rules.group({ ...personal, completedAt: now }, now), 4);
  assert.ok(rules.storedValidation({ ...personal, examId: 'exam' }));
  assert.ok(rules.storedValidation({ ...personal, kind: 'UNKNOWN' }));
});

test('the task list offers homework, review and other tabs and opens on homework', () => {
  const panel = fs.readFileSync(path.join(root, 'feature/learning/LearningTasksPanel.ets'), 'utf8');
  assert.match(panel, /if \(this\.filterKind\.length === 0 && this\.subjectId\.length === 0 && this\.examId\.length === 0\) \{\s*Row\(\) \{\s*CourseModeSegment\(\{\s*labels: \['作业', '复习', '其他'\], selectedIndex: this\.kinds\.indexOf\(this\.selectedKind\)/);
  assert.match(panel, /@State selectedKind: string = LearningTaskKind\.HOMEWORK;/);
  assert.match(panel, /if \(this\.filterKind\.length > 0\) this\.selectedKind = this\.filterKind;/);
  assert.match(panel, /if \(this\.filterKind\.length === 0\) this\.selectedKind = task\.kind;/);
});

// Run the panel's real state changes with independently controlled storage and visual feedback.
function panelHarness(row, write = async () => {}, others = []) {
  const source = fs.readFileSync(path.join(root, 'feature/learning/LearningTasksPanel.ets'), 'utf8');
  const methods = source.slice(source.indexOf('  private async load('), source.indexOf('  private remove('));
  const script = ts.transpileModule('class Panel {\n' + methods + '\n}; return new Panel();', {
    compilerOptions: { target: ts.ScriptTarget.ES2020 }
  }).outputText;
  let finishCheck, writes = 0, cancelled = 0, stored = row;
  const db = {
    setLearningTaskCompleted: async (id, done) => {
      assert.equal(id, row.id);
      writes++;
      await write();
      stored = { ...row, completedAt: done ? now : 0 };
    },
    init: async () => {}, getLearningContext: async () => ({}), getLearningTasks: async () => [stored, ...others]
  };
  const panel = new Function('RdbHelper', 'LearningTaskReminders', 'setTimeout', 'Curve',
    'CHECK_DURATION', 'REGROUP_DURATION', 'LearningTaskRules', '$r', script)({ getInstance: () => db },
    { cancel: async () => { cancelled++; } }, callback => { finishCheck = callback; }, {}, 120, 250, rules, s => s);
  Object.assign(panel, { tasks: [row, ...others], active: true, generation: 0, previewTaskId: '', initialTaskId: '',
    requestedTaskId: '', filterKind: '', onRequestHandled() { this.initialTaskId = ''; },
    onBusyChanged() {}, getUIContext: () => ({ animateTo: (_, change) => change(), getHostContext: () => ({}) }) });
  return { panel, finish: () => finishCheck(), writes: () => writes, cancelled: () => cancelled };
}

test('complete and restore preview just the tapped row and regroup once after feedback and persistence', async () => {
  for (const completedAt of [0, now]) {
    const row = task({ id: 'target', completedAt });
    const h = panelHarness(row);
    const pending = h.panel.toggle(row);
    assert.equal(h.panel.showsCheck(row), completedAt === 0);
    assert.equal(h.panel.showsCheck(task({ id: 'other', completedAt })), completedAt > 0);
    assert.equal(h.panel.tasks[0], row);
    await h.panel.toggle(row);
    assert.equal(h.writes(), 1);
    h.finish();
    await pending;
    assert.equal(h.panel.tasks[0].completedAt > 0, completedAt === 0);
    assert.equal(h.panel.previewTaskId, '');
    assert.equal(h.panel.busy, false);
    assert.equal(h.cancelled(), completedAt === 0 ? 1 : 0);
  }
});

test('a failed completion or restore undoes its visual preview and leaves the row available to retry', async () => {
  for (const completedAt of [0, now]) {
    const row = task({ id: 'target', completedAt });
    const h = panelHarness(row, async () => { throw Error('write failed'); });
    await h.panel.toggle(row);
    assert.equal(h.panel.tasks[0], row);
    assert.equal(h.panel.showsCheck(row), completedAt > 0);
    assert.equal(h.panel.previewTaskId, '');
    assert.equal(h.panel.busy, false);
    assert.ok(h.panel.error.includes('重试'));
    assert.equal(h.cancelled(), 0);
  }
});

test('desktop taps edit the requested ID on launch, when switching tasks, and after returning to the list', async () => {
  const first = task({ id: 'a', kind: 'HOMEWORK' }), next = task({ id: 'b', kind: 'REVIEW' });
  const { panel } = panelHarness(first, undefined, [next]);
  const request = async target => {
    panel.initialTaskId = target.id;
    panel.onTaskRequestChanged();
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(panel.initialTaskId, '');
    assert.equal(panel.draft.id, target.id);
    assert.equal(panel.selectedKind, target.kind);
    assert.equal(panel.editing, true);
    assert.equal(panel.isNew, false);
  };
  await request(first);
  await request(next);
  const draft = panel.draft;
  panel.draftDirty = true;
  await request(next);
  assert.equal(panel.draft, draft, 'opening the same task preserves the current draft');
  panel.editing = false;
  await request(next);
});

test('a desktop switch keeps unsaved edits until confirmed and honours the latest tap', async () => {
  const a = task({ id: 'a' }), b = task({ id: 'b' }), c = task({ id: 'c' });
  const { panel } = panelHarness(a, undefined, [b, c]);
  Object.assign(panel, { draft: a, editing: true, draftDirty: true, requestedTaskId: b.id });
  let decide;
  panel.getUIContext = () => ({ getPromptAction: () => ({ showDialog: () => new Promise(done => { decide = done; }) }) });
  let decision = panel.openRequestedTask();
  decide({ index: 0 }); await decision;
  assert.equal(panel.draft, a);
  assert.equal(panel.draftDirty, true);
  panel.requestedTaskId = b.id;
  decision = panel.openRequestedTask();
  panel.requestedTaskId = c.id;
  decide({ index: 1 }); await decision;
  assert.equal(panel.draft.id, c.id);
  assert.equal(panel.draftDirty, false);
});

test('all-day deadlines remain pending until local midnight; timed tasks become overdue, completion wins', () => {
  const date = new Date(2026, 9, 27).getTime();
  const allDay = task({ dueAt: date, allDay: true });
  assert.equal(rules.group(allDay, now), 1);
  assert.equal(rules.group(allDay, new Date(2026, 9, 28).getTime()), 0);
  assert.equal(rules.group(task({ dueAt: now - 1 }), now), 0);
  assert.equal(rules.group(task({ dueAt: now + 3600000 }), now), 1);
  assert.equal(rules.group(task({ dueAt: now + 86400000 }), now), 2);
  assert.equal(rules.group(task({ dueAt: 0 }), now), 3);
  assert.equal(rules.group(task({ dueAt: now - 1, completedAt: now }), now), 4);
  const input = [task({ id: 'done', completedAt: now }), task({ id: 'none' }), task({ id: 'late', dueAt: now - 1 }), allDay];
  assert.deepEqual(rules.sort(input, now).map(t => t.id), ['late', allDay.id, 'none', 'done']);
  assert.equal(input[0].id, 'done', 'sorting must not mutate stored projections');
});

test('course identity survives rename and unambiguous reimport without crossing terms or choosing ambiguous courses', () => {
  const data = new LearningContext();
  data.subjects = [{ id: 'new', timetableId: 'term', name: 'Renamed', code: 'M01' },
    { id: 'foreign', timetableId: 'other', name: 'Math', code: 'M01' }];
  assert.equal(rules.subject(task({ courseCode: 'M01' }), data).id, 'new');
  assert.equal(rules.subject(task({ subjectId: 'new', courseCode: 'old' }), data).name, 'Renamed');
  data.subjects.push({ id: 'ambiguous', timetableId: 'term', name: 'Other class', code: 'M01' });
  assert.equal(rules.subject(task({ courseCode: 'M01' }), data), undefined);
  assert.equal(rules.subject(task({ timetableId: 'deleted', courseCode: 'M01' }), data), undefined);
  data.subjects = [{ id: 'single', timetableId: 'term', name: 'Math', code: '' }];
  assert.equal(rules.subject(task({ courseCode: '' }), data).id, 'single');
});

test('next-class deadlines use the next future occurrence of the exact subject and timetable', () => {
  const subject = { id: 'math', timetableId: 'term' };
  const events = [
    { id: 'past', subjectId: 'math', timetableId: 'term', type: 'CLASS', from: now - 1000 },
    { id: 'foreign', subjectId: 'math', timetableId: 'other', type: 'CLASS', from: now + 1 },
    { id: 'exam', subjectId: 'math', timetableId: 'term', type: 'EXAM', from: now + 2 },
    { id: 'later', subjectId: 'math', timetableId: 'term', type: 'CLASS', from: now + 4000 },
    { id: 'next', subjectId: 'math', timetableId: 'term', type: 'CLASS', from: now + 3000 }
  ];
  assert.equal(rules.nextClass(subject, events, now).id, 'next');
  assert.equal(rules.nextClass(subject, events, now + 5000), undefined);
});

test('exam rescheduling preserves lead times and completion; other exams and terms never move', () => {
  const original = task({ kind: 'REVIEW', examId: 'exam', examAt: now, dueAt: now - 86400000,
    remindAt: now - 86400000 - 3600000, notifiedAt: now - 86400000 - 3600000 });
  const moved = rules.shifted(original, { id: 'exam', timetableId: 'term', name: 'Exam', from: now + 2 * 86400000 });
  assert.equal(moved.dueAt, original.dueAt + 2 * 86400000);
  assert.equal(moved.remindAt, original.remindAt + 2 * 86400000);
  assert.equal(moved.notifiedAt, 0);
  assert.equal(original.examAt, now);
  for (const change of [{ completedAt: now }, { timetableId: 'other' }, { examId: 'different' }, { examAt: 0 }]) {
    const t = task({ ...original, ...change });
    assert.deepEqual(rules.shifted(t, { id: 'exam', timetableId: 'term', from: now + 1000 }), { ...t });
  }
});

test('invalid task content, timestamps and reminders after a deadline are rejected', () => {
  assert.equal(rules.validation(task({})), '');
  for (const change of [{ title: ' ' }, { title: 'x'.repeat(121) }, { note: 'x'.repeat(4001) },
    { kind: 'UNKNOWN' }, { dueAt: -1 }, { remindAt: NaN }, { updatedAt: 0.5 }, { completedAt: '1' },
    { dueAt: now, remindAt: now + 1 }]) assert.notEqual(rules.validation(task(change)), '');
});

function reminderHarness() {
  const records = new Map(); const alerts = new Map(); let enabled = true; let fail = false;
  let duringAgent = () => {}; let duringPublish = () => {};
  const rdb = {
    getLearningTasks: async () => [...records.values()].map(t => ({ ...t })),
    markLearningTaskNotified: async (id, time) => {
      const t = records.get(id); if (t && !t.completedAt && t.remindAt === time) t.notifiedAt = time;
    }
  };
  const notificationManager = {
    SlotType: { SOCIAL_COMMUNICATION: 1 }, ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 1 },
    isNotificationEnabled: async () => enabled,
    publish: async alert => { if (fail) { fail = false; throw Error('temporarily unavailable'); } alerts.set(alert.id, alert); duringPublish(); },
    cancel: async id => alerts.delete(id)
  };
  const { LearningTaskReminders: scheduler } = load('feature/learning/LearningTaskReminders.ets', {
    '../../common/db/RdbHelper': { RdbHelper: { getInstance: () => rdb } },
    '@kit.NotificationKit': { notificationManager },
    '@kit.AbilityKit': { wantAgent: { getWantAgent: async options => { duringAgent(); return options; },
      OperationType: { START_ABILITY: 1 }, WantAgentFlags: { UPDATE_PRESENT_FLAG: 1 } } }
  });
  return { scheduler, records, alerts, context: { abilityInfo: { bundleName: 'app', name: 'EntryAbility' } },
    setEnabled: value => { enabled = value; }, fail: () => { fail = true; },
    duringAgent: action => { duringAgent = action; }, duringPublish: action => { duringPublish = action; } };
}

test('task reminders fire once, retry publication failures and retain opt-in and expiry boundaries', async () => {
  const h = reminderHarness(); const time = Date.now();
  const pending = task({ id: 'pending', remindAt: time - 1000 }); h.records.set(pending.id, pending);
  h.records.set('old', task({ id: 'old', remindAt: time - 2 * 86400000 }));
  h.records.set('done', task({ id: 'done', remindAt: time - 1000, completedAt: time }));
  h.setEnabled(false); await h.scheduler.refresh(h.context); assert.equal(h.alerts.size, 0);
  h.setEnabled(true); h.fail(); await h.scheduler.refresh(h.context); assert.equal(pending.notifiedAt, 0);
  await h.scheduler.refresh(h.context);
  assert.equal(h.alerts.size, 1); assert.equal(pending.notifiedAt, pending.remindAt);
  await h.scheduler.refresh(h.context); assert.equal(h.alerts.size, 1);
  assert.equal([...h.alerts.values()][0].wantAgent.wants[0].parameters.hitaLearningTaskId, 'pending');
  pending.completedAt = time; await h.scheduler.refresh(h.context); assert.equal(h.alerts.size, 0);
  pending.completedAt = 0; await h.scheduler.refresh(h.context); assert.equal(h.alerts.size, 0, 'undo must not duplicate an already delivered reminder');
});

test('completion or deletion during notification setup/publication never leaves an alert behind', async () => {
  for (const phase of ['duringAgent', 'duringPublish']) {
    const h = reminderHarness(); const pending = task({ id: 'pending', remindAt: Date.now() - 1000 });
    h.records.set(pending.id, pending);
    h[phase](() => h.records.delete(pending.id));
    await h.scheduler.refresh(h.context);
    assert.equal(h.alerts.size, 0);
  }
});

test('reminder edits cancel the previous alert and schedule the new timestamp', async () => {
  const h = reminderHarness(); const pending = task({ id: 'pending', remindAt: Date.now() - 1000 });
  h.records.set(pending.id, pending);
  await h.scheduler.refresh(h.context); assert.equal(h.alerts.size, 1);
  pending.remindAt = Date.now() + 3600000;
  await h.scheduler.refresh(h.context); assert.equal(h.alerts.size, 0);
});

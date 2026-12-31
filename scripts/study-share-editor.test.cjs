const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const tick = () => new Promise(resolve => setImmediate(resolve));
const course = { id: 'math', name: '离散数学', code: 'MATH', timetableId: 'term' };

// Run the ArkUI components' non-rendering methods with the real parser and task rules.
const compiled = new Map();
function load(file, stubs) {
  file = path.resolve(root, file + '.ets');
  if (!compiled.has(file)) {
    let source = fs.readFileSync(file, 'utf8');
    if (source.includes('export struct ')) {
      source = source.slice(0, source.indexOf('\n  @Builder')) + '\n}';
      source = source.replace('@Component', '').replace('export struct', 'export class')
        .replace(/@(State|Prop|StorageProp)(\([^)]*\))?\s+/g, '');
    }
    const js = ts.transpileModule(source, { compilerOptions: {
      target: ts.ScriptTarget.ES2020, module: ts.ModuleKind.CommonJS
    } }).outputText;
    compiled.set(file, new Function('require', 'exports', js));
  }
  const exports = {};
  compiled.get(file)(name => stubs[path.basename(name)] ??
    (/\/(TaskRecognition|HomeworkNotice|LearningTask|TimetableModels|EasTimeTools)$/.test(name) ?
      load(path.resolve(path.dirname(file), name), stubs) : {}), exports);
  return exports;
}

function setup(sharedText, { sharedError = '', initialTask, subjects = [course], table = true, isNew = true } = {}) {
  const writes = [], busy = [], changes = [];
  let reads = 0, cancelled = 0, saved = 0;
  const db = {
    init: async () => {}, getLearningTasks: async () => { reads++; return []; },
    getEventsOfTimetable: async () => [], saveLearningTask: async task => writes.push(task),
    addPersonalEvent: async event => writes.push(event), addRecognizedExam: async event => writes.push(event),
    deleteEvent: async id => writes.push(id)
  };
  const stubs = {
    RdbHelper: { RdbHelper: { getInstance: () => db } },
    TimetableSelectionStore: { TimetableSelectionStore: { loadForQuery: async () => table ? 'term' : '' } },
    TimetableResolver: { TimetableResolver: { getForDisplay: async () => undefined } },
    TaskPhotoReader: { TaskPhotoReader: { pick: async () => '明天交报告' } }
  };
  const { LearningTaskEditor } = load('feature/learning/LearningTaskEditor', stubs);
  const { TaskRecognitionPanel } = load('feature/learning/TaskRecognitionPanel', stubs);
  const getUIContext = () => ({ getHostContext: () => ({}), getFocusController: () => ({ clearFocus() {} }) });
  const editor = Object.assign(new LearningTaskEditor(), {
    sharedText, sharedError, isNew, getUIContext,
    data: { subjects, events: [], timetables: table ? [{ id: 'term', startTime: 0, endTime: 9e15 }] : [] },
    onCancel: () => cancelled++, onSaved: () => saved++, onEventChanged: () => changes.push(writes.length),
    onBusyChanged: value => busy.push(value)
  });
  Object.assign(editor.initialTask, initialTask);
  editor.aboutToAppear();
  function open() {
    assert.equal(editor.recognizing, true);
    const panel = Object.assign(new TaskRecognitionPanel(), {
      getUIContext, base: editor.recognitionBase, data: editor.data,
      sharedText: editor.initialShare ? editor.sharedText : '', sharedError: editor.initialShare ? editor.sharedError : '',
      onBack: () => editor.closeRecognition(), onEventChanged: editor.onEventChanged,
      onBusy: editor.onBusyChanged, onApply: rows => editor.review(rows)
    });
    panel.aboutToAppear();
    panel.openShare();
    return panel;
  }
  return { editor, open, db, writes, busy, changes, counts: () => [reads, cancelled, saved] };
}

test('添加复习任务可直接试排，将未开考的考试按时间排序，切换时不改手填草稿', async () => {
  const { editor, writes } = setup('', { initialTask: { kind: 'REVIEW' } });
  const now = Date.now();
  const exam = { type: 'EXAM', id: 'exam1', name: '期末', timetableId: 'term', from: now + 86400000 };
  const later = { ...exam, id: 'exam2', timetableId: 'other', from: now + 172800000 };
  editor.data.events = [later, { ...exam, id: 'past', from: now - 60000 }, exam, { ...exam, type: 'CLASS', id: 'class' }];
  editor.title = '手填的复习任务';
  editor.openReviewPlan();
  assert.equal(editor.associationSheetVisible, true);
  assert.deepEqual(editor.associationChoices.map(item => item.id), ['exam1', 'exam2']);
  editor.pickAssociation('exam1');
  assert.equal(editor.planExam.id, exam.id);
  editor.chooseAssociation(true);
  editor.pickAssociation('exam2');
  assert.equal(editor.planExam.id, later.id);
  assert.equal(editor.draft.examId, '');
  const saves = [];
  editor.onSaveReview = async (...args) => saves.push(args);
  await assert.rejects(editor.saveReviewPlan({ examId: exam.id, timetableId: exam.timetableId }, false), /考试已变化/);
  const plan = { examId: later.id, timetableId: later.timetableId };
  await editor.saveReviewPlan(plan, true);
  assert.deepEqual(saves, [[plan, true, false]]);
  assert.equal(editor.planExam, undefined);
  assert.equal(editor.title, '手填的复习任务');
  assert.equal(writes.length, 0);
});

test('已关联考试直接预览，保存失败保留计划，成功只保存一次并退出空白编辑页', async () => {
  const initialTask = { kind: 'REVIEW', examId: 'exam', timetableId: 'term' };
  const { editor, writes } = setup('', { initialTask });
  editor.data.events = [{ type: 'EXAM', id: 'exam', name: '期末', timetableId: 'term', from: Date.now() + 86400000 }];
  editor.openReviewPlan();
  assert.equal(editor.associationSheetVisible, false);
  assert.equal(editor.planExam.id, 'exam');
  editor.onSaveReview = async () => { throw new Error('考试已改期'); };
  await assert.rejects(editor.saveReviewPlan(initialTask, true), /考试已改期/);
  assert.equal(editor.planExam.id, 'exam');
  assert.equal(editor.saving, false);
  let saves = 0;
  editor.onSaveReview = async (_plan, remind, close) => { saves++; assert.equal(close, true); assert.equal(remind, false); };
  const saving = editor.saveReviewPlan(initialTask, false);
  await assert.rejects(editor.saveReviewPlan(initialTask, false));
  await saving;
  assert.equal(saves, 1);
  assert.equal(writes.length, 0);
});

test('没有可选考试时保留手动表单，非复习和编辑旧任务不启动倒排', () => {
  const { editor } = setup('', { initialTask: { kind: 'REVIEW' } });
  const notices = [];
  editor.reviewNotice = message => notices.push(message);
  editor.openReviewPlan();
  assert.equal(editor.associationSheetVisible, false);
  assert.match(notices[0], /未开考/);
  editor.isNew = false;
  editor.openReviewPlan();
  editor.isNew = true;
  editor.draft.kind = 'HOMEWORK';
  editor.openReviewPlan();
  assert.equal(notices.length, 1);
  assert.equal(editor.planExam, undefined);
});

test('作业通知只选择一个草稿，预览和填入都不会提交，截止时间不作为考试开场时间', async () => {
  const date = new Date(Date.now() + 86400000);
  const { editor, open, writes } = setup('【离散数学作业通知】\n请完成第三章课后习题第2、4题。\n截止时间：明天 23:59\n逾期不\n予补交。');
  const panel = open();
  await tick();
  assert.deepEqual(panel.selected, [0]);
  assert.equal(panel.results.length, 1);
  assert.match(panel.timeText(panel.results[0]), /截止.*23:59/);
  panel.apply();
  assert.equal(editor.title, '离散数学 · 第三章课后习题');
  assert.equal(editor.draft.subjectId, course.id);
  assert.equal(editor.draft.dueAt, date.setHours(23, 59, 0, 0));
  assert.match(editor.note, /逾期不予补交/);
  assert.equal(writes.length, 0);
});

test('首次分享只预览一次，逐项保存，未匹配课程的下一项独立存为其他待办', async () => {
  const { editor, open, writes, counts } = setup('明天交离散数学作业\n后天交报告');
  const panel = open();
  await tick();
  panel.choose(1, false);
  panel.openShare();
  assert.deepEqual(panel.selected, [0]);
  assert.deepEqual(counts(), [1, 0, 0]);
  panel.choose(1, true);
  panel.apply();
  assert.equal(writes.length, 0);
  assert.equal(editor.draft.subjectId, course.id);
  await editor.save();
  assert.equal(editor.draft.kind, 'OTHER');
  assert.equal(writes.length, 1);
  await editor.save();
  assert.deepEqual(writes.map(task => task.kind), ['HOMEWORK', 'OTHER']);
  assert.deepEqual(counts(), [1, 0, 1]);
});

test('同名课程不自动选择，手动关联或解除后保留编辑，重新打开识别不再预填', async () => {
  const { editor, open, writes, counts } = setup('明天交离散数学作业', { subjects: [course, { ...course, id: 'other' }] });
  const panel = open();
  await tick();
  panel.apply();
  assert.equal(editor.draft.kind, 'OTHER');
  editor.chooseAssociation();
  editor.pickAssociation('math');
  assert.equal(editor.draft.kind, 'HOMEWORK');
  assert.equal(editor.draft.courseCode, 'MATH');
  editor.chooseAssociation();
  assert.equal(editor.associationChoices[0].title, '不关联课程');
  editor.pickAssociation('');
  editor.title = '改过的标题';
  editor.recognize();
  const reopened = open();
  assert.equal(reopened.input, '');
  reopened.onBack();
  await editor.save();
  assert.deepEqual(counts(), [1, 0, 1]);
  assert.equal(writes[0].title, '改过的标题');
  assert.equal(writes[0].kind, 'OTHER');
  assert.equal(writes[0].timetableId + writes[0].subjectId + writes[0].courseName + writes[0].courseCode, '');
});

test('无课表也可保存，识别失败的原文可编辑，接收错误后可重新选图', async () => {
  for (const sharedError of ['', '无法读取分享的图片']) {
    const { editor, open, writes } = setup(sharedError ? '' : '通知', { sharedError, table: false, subjects: [] });
    const panel = open();
    await tick();
    assert.equal(panel.input, sharedError ? '' : '通知');
    assert.ok(panel.error.includes(sharedError || '未找到待办'));
    if (!sharedError) panel.edit('明天交报告');
    await panel.scan(!!sharedError);
    panel.apply();
    await editor.save();
    assert.equal(writes[0].kind, 'OTHER');
  }
});

test('当前课表已删除时不自动关联其他学期同名课', async () => {
  const { editor, open, writes } = setup('明天交离散数学作业', { table: false });
  const panel = open();
  await tick();
  panel.apply();
  await editor.save();
  assert.equal(writes[0].kind, 'OTHER');
  assert.equal(writes[0].subjectId, '');
});

test('只有日期的分享可手动补充日程起止时间，不推断为凌晨开始', async () => {
  const { open, writes } = setup('明天在图书馆参加读书会');
  const panel = open();
  await tick();
  panel.openPreview(0, false);
  assert.equal(panel.preview.place, '图书馆');
  assert.equal(panel.preview.name, '参加读书会');
  assert.ok(panel.previewDay > 0);
  assert.equal(panel.preview.from, 0);
  await panel.savePreview();
  assert.equal(writes.length, 0);
  panel.preview.from = panel.previewDay + 14 * 3600000;
  panel.preview.to = panel.previewDay + 15 * 3600000;
  await panel.savePreview();
  assert.equal(writes[0].type, 'OTHER');
});

test('扫描可取消，关闭后忽略异步结果，不写入也不阻止返回', async () => {
  const { open, writes, busy, counts } = setup('明天交离散数学作业');
  const panel = open();
  assert.ok(panel.scanning && !panel.writing);
  panel.onBack();
  panel.aboutToDisappear();
  await tick();
  assert.deepEqual(counts(), [0, 1, 0]);
  assert.deepEqual([panel.results, writes, busy], [[], [], []]);
});

test('日程、考试必须确认后才写入，保存和撤销成功时通知刷新，失败不通知', async () => {
  for (const exam of [false, true]) {
    const { open, changes, writes, busy, db } = setup('明天 14:00-16:00 离散数学期末考试');
    const panel = open();
    await tick();
    panel.openPreview(0, exam);
    assert.equal(writes.length, 0);
    await panel.savePreview();
    assert.equal(writes[0].type, exam ? 'EXAM' : 'OTHER');
    const remove = db.deleteEvent;
    db.deleteEvent = async () => { throw Error(); };
    await panel.undo(0);
    assert.deepEqual(changes, [1]);
    db.deleteEvent = remove;
    await panel.undo(0);
    assert.equal(writes[1], writes[0].id);
    assert.deepEqual(changes, [1, 2]);
    assert.deepEqual(busy, [true, false, true, false, true, false]);
  }
});

test('不覆盖编辑页和已有草稿，手动添加作业仍须关联课程', async () => {
  for (const options of [{ isNew: false }, { initialTask: { title: '草稿' } }, { initialTask: { dueAt: 1000 } }]) {
    const { editor } = setup('明天开会', options);
    assert.equal(editor.recognizing, false);
    editor.title = '保留我的修改';
    editor.aboutToAppear();
    assert.equal(editor.title, '保留我的修改');
  }
  const { editor, open, writes } = setup('');
  editor.recognize();
  const panel = open();
  panel.edit('明天交报告');
  await panel.scan(false);
  panel.apply();
  await editor.save();
  assert.equal(editor.error, '请选择关联课程');
  assert.equal(writes.length, 0);
});

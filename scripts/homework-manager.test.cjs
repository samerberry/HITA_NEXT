const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');
const platform = path.resolve(__dirname, '../entry/src/main/ets/feature/learning/platform');
const cache = new Map();

// Run the actual ArkUI controller and board projection with only the native picker and dialog replaced.
function load(file) {
  if (cache.has(file)) return cache.get(file);
  let source = fs.readFileSync(file, 'utf8');
  if (file.endsWith('HomeworkManager.ets')) {
    source = (source.slice(0, source.indexOf('\n  @Builder')) + '\n}')
      .replace('@Component', '').replace('export struct', 'export class')
      .replace(/@(Prop|Watch|State|StorageProp)(\([^)]*\))?\s+/g, '');
  }
  const result = {};
  cache.set(file, result);
  const js = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  } }).outputText;
  new Function('require', 'exports', '$r', js)(name => {
    if (name.endsWith('/CompatiblePickerMaterial')) return { CompatiblePickerMaterial: { textOptions: options => options } };
    if (name.endsWith('/HitaColors')) return { HitaColors: {} };
    if (name.startsWith('@kit.')) return {};
    return load(path.resolve(path.dirname(file), name + '.ets'));
  }, result, key => key);
  return result;
}
const { HomeworkManager } = load(path.join(platform, 'HomeworkManager.ets'));
const now = 100000000;
const makeTask = (id, title, course, due, flags) => ({
  id, title, course, dueAt: now + due, courseId: course, checkedAt: now, ...flags
});
function fixture() {
  const state = { writes: [], toasts: [], confirm: () => ({ index: 1 }), success: true };
  const manager = Object.assign(new HomeworkManager(), {
    now, boards: [
      { platform: 'genius', binding: 'gen-account', updatedAt: now, items: [
        makeTask('a', 'HW １', '离散数学', 300), makeTask('b', 'HW 2', '物理', 400, { checkPending: true })
      ] },
      { platform: 'rain', binding: 'rain-account', updatedAt: now, items: [
        makeTask('a', 'HW 1', '离散数学', 100, { checkPending: true, assessment: '考试' }),
        makeTask('c', '实验', '数学', -200, { hidden: true }),
        makeTask('d', '已截止的测验', '数学', -100, { assessment: '测验' })
      ] }
    ],
    getUIContext: () => ({
      getPromptAction: () => ({ showDialog: options => state.confirm(options), showToast: x => state.toasts.push(x.message) }),
      showTextPickerDialog: options => { state.picker = options; }
    }),
    onCommit: async (tasks, hidden) => {
      state.writes.push({ hidden, ids: tasks.map(task => task.id) });
      return state.success;
    }
  });
  manager.aboutToAppear();
  return { manager, state };
}

test('平台待办按截止排序，跨课程搜索，按已连接平台选择，批量操作只影响当前结果', async () => {
  const { manager, state } = fixture();
  assert.deepEqual(manager.rows.map(t => t.dueAt - now), [100, 300, 400]);
  manager.selectAll();
  assert.equal(manager.selected.length, 3);
  manager.search('hW 1 离散');
  assert.equal(manager.rows.length, 2);
  assert.equal(manager.selected.length, 0);
  manager.selectAll();
  manager.choosePlatform();
  assert.deepEqual(state.picker.range, ['全部平台', 'GeniusTA', '雨课堂']);
  state.picker.onAccept({ index: 1 });
  assert.equal(manager.selected.length, 0);
  assert.deepEqual(manager.rows.map(t => t.platform), ['genius']);
  manager.selectAll();
  await manager.submit();
  assert.deepEqual(state.writes, [{ hidden: true, ids: ['remote-genius-gen-account-a'] }]);
  assert.deepEqual(manager.selected, []);
});

test('待核对为当前待办子集，已收起只支持恢复，取消和保存失败都保留勾选', async () => {
  const { manager, state } = fixture();
  manager.switchView(1);
  assert.deepEqual(manager.rows.map(t => t.title), ['HW 1', 'HW 2']);
  manager.selectAll();
  manager.switchView(2);
  assert.deepEqual(manager.selected, []);
  assert.deepEqual(manager.rows.map(t => t.title), ['实验']);
  manager.select(manager.rows[0], true);
  state.confirm = () => ({ index: 0 });
  await manager.submit();
  assert.deepEqual(state.writes, []);
  assert.equal(manager.selected.length, 1);
  state.confirm = () => ({ index: 1 });
  state.success = false;
  await manager.submit();
  assert.equal(manager.selected.length, 1);
  state.success = true;
  await manager.submit();
  assert.deepEqual(state.writes.at(-1), { hidden: false, ids: ['remote-rain-rain-account-c'] });
  assert.deepEqual(manager.selected, []);
});

test('确认期间有作业改期、雨课堂考试到期或切换账号时，整批停止且不误操作新记录', async () => {
  for (const update of [
    manager => { manager.boards[0].items[1].dueAt++; },
    manager => { manager.now += 100; },
    manager => { manager.boards[0].binding = 'other-account'; },
    manager => { manager.boards[0].items[1].checkPending = false; }
  ]) {
    const { manager, state } = fixture();
    manager.switchView(1);
    manager.selectAll();
    let confirm;
    state.confirm = () => new Promise(resolve => { confirm = resolve; });
    const saving = manager.submit();
    assert.ok(manager.busy);
    await manager.submit();
    update(manager);
    manager.project();
    confirm({ index: 1 });
    await saving;
    assert.equal(manager.busy, false);
    assert.equal(manager.selected.length, 1);
    assert.equal(state.writes.length, 0);
    assert.match(state.toasts[0], /重新选择/);
  }
});

test('平台更新不自动勾选新增项，确认前离开管理页不会继续操作', async () => {
  const { manager, state } = fixture();
  manager.selectAll();
  manager.boards[0].items.push(makeTask('e', '报告', '实验', 500));
  manager.project();
  assert.equal(manager.selected.length, 3);
  assert.equal(manager.rows.length, 4);
  const pending = manager.submit();
  manager.aboutToDisappear();
  await pending;
  assert.deepEqual(state.writes, []);
});

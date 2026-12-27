const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/friends/FriendTimetablePanel.ets'), 'utf8');
const methods = source.slice(source.indexOf('  aboutToDisappear()'), source.indexOf('  private heading()'));
const js = ts.transpileModule(source.slice(source.indexOf('enum View'), source.indexOf('const SURFACE')) +
  'class Page {\n' + methods + '\n}', {compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText;

function setup(deps = {}, providedSchedule) {
  const events = [];
  const codec = {
    decode: async token => ({shareId: token, nickname: '小明'}),
    extract: value => value,
    encode: async table => table.full ? 'full' : 'busy'
  };
  const schedule = providedSchedule || {
    share: (_table, _events, _name, full) => ({full}),
    weekCount: () => 18,
    consecutive: (slots, from) => slots.filter(s => s.free && s.from >= from),
    week: (_base, friends, week) => [{ free: week === 1 && friends.length === 1 }]
  };
  class Record {
    constructor(table, token, imported) { Object.assign(this, {table, token, imported}); }
  }
  class Target {
    constructor(from, to, timetableId) { Object.assign(this, {from, to, timetableId}); }
  }
  const { Page, View } = new Function('FriendCodec', 'FriendSchedule', 'FriendBook', 'FriendRecord', 'ClassroomTarget',
    ...Object.keys(deps), js + ';return {Page,View}')(codec, schedule, {check(){}}, Record, Target, ...Object.values(deps));
  const page = Object.assign(new Page(), {
    studyPlace: '', studySaving: false, rangeRevision: -1, personal: [],
    range: [], revision: 0, endIndex: 0, week: 1, defaultNickname: '小鹿', working: false, foreground: true, screen: View.Compare, friends: [], checked: [], compareWeek: 1,
    selected: {id:'self'}, own:{}, full: false, token:'', visible:false, disposed:false,
    sender: { disable() {events.push('off');}, enable(_ctx, token) { events.push(token); return true; } },
    scroll: {scrollTo(){}}, toast(text) { events.push(text); }, readEvents: async () => [], context: () => ({}),
    book: {save: async items => events.push('save:' + items.length)}
  });
  page.visible = true;
  page.syncKnock();
  return {page, View, events, codec};
}

test('knock sharing is restricted to the visible generated preview and returns to busy by default', async () => {
  const {page, View, events} = setup();
  page.go(View.Share);
  assert.ok(events.every(e => e === 'off'));
  await page.createToken();
  assert.equal(events.at(-1), 'busy');
  page.foreground = false;
  page.syncKnock();
  assert.equal(events.at(-1), 'off');
  page.foreground = true;
  page.syncKnock();
  assert.equal(events.at(-1), 'busy');
  page.handleBack();
  assert.equal(page.token, '');
  assert.equal(events.at(-1), 'off');
  page.full = true;
  await page.createToken();
  assert.equal(events.at(-1), 'full');
  page.handleBack();
  page.handleBack();
  assert.equal(page.screen, View.Compare);
  assert.equal(page.full, false);
  page.visible = false;
  page.syncKnock();
  page.visible = true;
  page.syncKnock();
  assert.equal(events.at(-1), 'off');
});

test('import requires confirmation, replacement keeps local alias and failed writes leave the old comparison intact', async () => {
  const {page, View, events} = setup();
  page.go(View.Import);
  page.message = 'a';
  await page.readToken(false);
  assert.equal(page.screen, View.Confirm);
  assert.equal(page.friends.length, 0);
  assert.ok(!events.includes('save:1'));
  page.alias = '室友';
  await page.saveFriend();
  assert.deepEqual(page.checked, ['a']);
  assert.equal(page.freeCount, 1);
  page.detail = page.friends[0];
  page.go(View.Import);
  page.message = 'b';
  await page.readToken(false);
  assert.equal(page.alias, '室友');
  const save = page.book.save;
  page.book.save = async () => { throw Error('disk'); };
  await page.saveFriend();
  assert.equal(page.screen, View.Confirm);
  assert.equal(page.friends[0].token, 'a');
  page.book.save = save;
  await page.saveFriend();
  assert.deepEqual(page.checked, ['b']);
  assert.equal(page.friends.length, 1);
  assert.equal(page.friends[0].table.nickname, '室友');
  page.toggle('b');
  assert.equal(page.slots.length, 0);
  page.toggle('b');
  assert.equal(page.freeCount, 1);
  page.changeWeek(2);
  assert.equal(page.freeCount, 0);
});

test('late share generation after page destruction cannot register a knock listener', async () => {
  const {page, View, events, codec} = setup();
  page.go(View.Share);
  codec.encode = async () => {page.aboutToDisappear(); return 'private';};
  await page.createToken();
  assert.equal(page.token, '');
  assert.ok(!events.includes('private'));
});

test('friend sheet uses a private per-share nickname override and resets it on the next share', async () => {
  const {page, View, events} = setup();
  page.go(View.Share);
  assert.equal(page.nickname, '小鹿');
  page.nickname = '小熊';
  await page.createToken();
  page.visible = false;
  page.syncKnock();
  assert.equal(events.at(-1), 'off');
  page.visible = true;
  page.syncKnock();
  assert.equal(events.at(-1), 'busy');
  page.handleBack();
  assert.equal(page.nickname, '小熊');
  page.handleBack();
  assert.equal(page.handleBack(), false);
  page.go(View.Share);
  assert.equal(page.nickname, '小鹿');
});

test('friends follow timetable import and use an expandable half sheet with no separate route', () => {
  const home = fs.readFileSync(path.join(__dirname,'../entry/src/main/ets/pages/Home.ets'), 'utf8');
  const tools = home.slice(home.indexOf("this.moreSectionTitle('课表工具')"),home.indexOf("this.moreSectionTitle('教务功能')"));
  assert.ok(tools.includes("title: '导入课表'") && tools.indexOf("title: '导入课表'") < tools.indexOf("title: '好友课表'"));
  assert.ok(tools.includes('this.openAcademicPanel(7)'));
  assert.ok(home.includes('defaultNickname: EasNicknameStore.shareName(this.nicknameProfiles, this.sessionInfo)'));
  assert.ok(home.includes('this.academicPanelKind === 7 ? [SheetSize.MEDIUM, SheetSize.LARGE]'));
  assert.ok(home.includes('DismissReason.PRESS_BACK && this.friendPanelBack?.()'));
  assert.ok(!source.includes('getRouter()') && !source.includes('口令是发送时的课表快照'));
});

test('friend sharing keeps one send action and concise import guidance without hiding file import', () => {
  const options = source.slice(source.indexOf('  shareOptions() {'), source.indexOf('  sharePreview() {'));
  const preview = source.slice(source.indexOf('  sharePreview() {'), source.indexOf('  importView() {'));
  const add = source.slice(source.indexOf('  importView() {'), source.indexOf('  aliasForm() {'));
  assert.match(options, /subtitle:\s*this\.full\s*\?\s*'[^']+'\s*:\s*'仅分享忙闲时间'/);
  assert.equal(preview.match(/FriendSheetButton\(/g)?.length, 1);
  assert.match(preview, /label:\s*'分享'[^]*?onTap:[^]*?this\.send\(\)/);
  assert.doesNotMatch(preview, /复制|this\.copy\(|碰一碰|轻碰手机/);
  assert.match(add, /支持[^'\n]*HITA1[^'\n]*口令/);
  assert.match(add, /label:\s*'从文本文件导入'[^]*?this\.readToken\(true\)/);
  assert.doesNotMatch(add, /通过华为分享/);
});

test('friend grid and replacement stay concise while retaining date details and explicit confirmation', () => {
  const grid = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/friends/FriendWeekGrid.ets'), 'utf8');
  assert.doesNotMatch(grid, /点按日期查看|数字表示有课人数|横线表示/);
  assert.match(grid, /onClick\(\(\) => this\.showDetail\(slot\)\)/);
  assert.match(grid, /this\.onDay\(day\.from\)/);
  assert.doesNotMatch(source, /按我的课表节次|按好友的节次显示|点选上方|新口令会替换|确认后将替换|请核对发送人/);
  assert.match(source, /this\.detail \? '确认替换' : '添加到好友列表'/);
  assert.match(source, /if \(!this\.detail\) \{\s*this\.note\('支持 HITA NEXT/);
});

test('friend sheet uses material capsules with a solid fallback, retaining week limits and horizontal friend selection', () => {
  const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/friends', file + '.ets'), 'utf8');
  const button = read('FriendSheetButton');
  const grid = read('FriendWeekGrid');
  assert.doesNotMatch(source + grid, /\b(?:HitaButton|Button)\(/);
  assert.match(button, /this\.disabled \|\| !CompatibleSheetMaterial\.isEnabled\(\)[^]*?HitaButton\(\{[^]*?disabled: this\.disabled/);
  assert.match(button, /ImmersiveHeader\(\{ barHeight: this\.buttonHeight/);
  assert.match(button, /CompatibleMaterialModifier\(this\.fill\(\), this\.tinted\(\), true, this\.fill\(\), false\)/);
  assert.match(button, /this\.tinted\(\) \? HitaColors\.onPrimary :\s*CompatibleMaterialModifier\.foreground/);
  assert.match(button, /\.hitTestBehavior\(HitTestMode\.None\)/);
  // A full-width light layer in a Stack stretched "下周" over the week picker and pushed friend chips away.
  assert.doesNotMatch(button, /\bStack\(/);
  assert.match(button, /\.width\(this\.fitContent \? undefined : '100%'\)/);
  assert.match(button, /\.overlay\(this\.glow\(\)/);
  assert.match(button, /this\.lightWidth = Number\(size\.width\)/);
  assert.match(button, /\.width\(this\.lightWidth\)/);
  assert.equal(button.match(/\.backgroundColor\(/g)?.length, 1);
  assert.match(source, /FriendSheetButton\(\{ label: record\.table\.nickname, fitContent: true/);
  assert.match(source, /scrollable\(ScrollDirection\.Horizontal\)/);
  assert.match(grid, /label: '上周'[^]*?disabled: this\.week <= 1/);
  assert.match(grid, /label: '下周'[^]*?disabled: this\.week >= this\.weeks/);
});

test('a free cell opens an inline range then classroom, back restores the range and comparison without scrolling', () => {
  const {page,View} = setup();
  page.slots = [{ free:true,from:100,to:150 }, { free:true,from:155,to:200 }];
  page.checked = ['friend'];
  page.week = 6;
  page.scroll.scrollTo = () => assert.fail('do not reset the comparison scroll position');
  page.chooseRange(100, 0);
  assert.deepEqual(page.range, page.slots);
  assert.equal(page.endIndex, 0);
  assert.equal(page.roomTarget, undefined);
  page.queryRooms();
  assert.deepEqual({...page.roomTarget}, {from:100, to:150, timetableId:'self'});
  assert.equal(page.handleBack(), true);
  page.endIndex = 1;
  page.queryRooms();
  assert.deepEqual({...page.roomTarget}, {from:100, to:200, timetableId:'self'});
  assert.equal(page.handleBack(), true);
  assert.equal(page.endIndex, 1);
  assert.equal(page.handleBack(), true);
  assert.equal(page.range.length, 0);
  assert.equal(page.screen, View.Compare);
  assert.equal(page.week, 6);
  assert.deepEqual(page.checked, ['friend']);
  assert.equal(page.handleBack(), false);
});

test('a stale cell, detail view or dismissed comparison cannot start a classroom query', () => {
  const {page,View} = setup();
  page.slots = [{free:true,from:100,to:150}];
  page.chooseRange(100, -1);
  assert.equal(page.range.length, 0);
  page.screen = View.Detail;
  page.chooseRange(100, 0);
  assert.equal(page.range.length, 0);
  page.screen = View.Compare;
  page.chooseRange(100, 0);
  page.visible = false;
  page.queryRooms();
  assert.equal(page.roomTarget, undefined);
  page.visible = true;
  page.revision++;
  page.queryRooms();
  assert.equal(page.roomTarget, undefined);
  page.toggle('other');
  assert.equal(page.range.length, 0);
  page.queryRooms();
  assert.equal(page.roomTarget, undefined);
});

function studyModule(file) {
  const text = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8');
  return new Function('require', 'exports', 'canIUse', ts.transpileModule(text.split('@Component')[0], {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  }).outputText + ';return exports');
}
const timetableModels = studyModule('common/model/timetable/TimetableModels')(() => ({}), {});
const { EasEventItem, EasEventType } = timetableModels;
const { FriendSchedule } = studyModule('feature/friends/FriendSchedule')(() => timetableModels, {});
const { friendDate, friendTime } = studyModule('feature/friends/FriendWeekGrid')(() => ({}), {});
const loadShare = studyModule('feature/friends/FriendShare');

function studyRange() {
  const from = Date.parse('2099-03-02T08:00:00+08:00');
  const to = from + 105 * 60000;
  const state = { dialogs: [], saved: [], shares: [], rows: [], confirm: true, shareEnabled: true };
  const { FriendShare } = loadShare(() => ({
    uniformTypeDescriptor: { UniformDataType: { TEXT: 'general.text' } },
    systemShare: {
      SharedData: class { constructor(record) { this.record = record; } },
      SelectionMode: { SINGLE: 0 },
      ShareController: class {
        constructor(data) { this.record = data.record; }
        async show() { state.shares.push(this.record); }
      }
    }
  }), {}, capability => state.shareEnabled && capability === 'SystemCapability.Collaboration.SystemShare');
  const table = { id: 'self', name: '我的课表', startTime: from - 8 * 3600000, endTime: to + 86400000 };
  const db = {
    getTimetableById: async id => id === table.id ? table : undefined,
    getEventsOfTimetable: async () => state.rows,
    addPersonalEvent: async event => state.saved.push(event)
  };
  const { page, events } = setup({ EasEventItem, EasEventType, friendDate, friendTime, FriendShare,
    RdbHelper: { getInstance: () => db }, $r: name => name, HitaColors: { primary: 'blue' } }, FriendSchedule);
  delete page.readEvents; // Exercise the panel's actual timetable freshness check.
  page.selected = { ...table };
  page.getUIContext = () => ({ getPromptAction: () => ({ showDialog: async dialog => {
    state.dialogs.push(dialog);
    return { index: state.confirm ? 1 : 0 };
  } }) });
  page.own = { nickname: '我', startMillis: table.startTime, endMillis: table.endTime,
    periods: [{ startMinute: 480, endMinute: 530 }, { startMinute: 535, endMinute: 585 }],
    occurrences: [{ startMillis: from + 86400000, endMillis: to + 86400000 }] };
  page.friends = [{ table: { ...page.own, nickname: '小明', shareId: 'friend-id' } }];
  page.checked = ['friend-id'];
  page.changeWeek(1);
  page.chooseRange(from, page.revision);
  page.endIndex = 1;
  return Object.assign(state, { page, events, db, from, to, table });
}

test('study uses the selected range and room, requires confirmation, and shares only explicit plain text', async () => {
  const s = studyRange();
  const { page, from, to } = s;
  page.token = 'HITA1:private';
  page.queryRooms();
  const onChoose = source.match(/onChooseRoom: \(place: string, checkedAt: number\) => \{([^}]+)\}/)[1];
  new Function('place', 'checkedAt', onChoose).call(page, '  A101  ', from - 3600000);
  assert.equal(page.roomTarget, undefined);
  s.confirm = false;
  await page.arrangeStudy();
  assert.equal(s.dialogs[0].message, '我的课表\n2099/3/2 08:00 – 09:45\nA101\n空教室查询于 3/2 07:00，未预约');
  await page.shareStudy();
  assert.deepEqual(s.saved, []);
  assert.deepEqual(s.shares, []);
  s.confirm = true;
  await Promise.all([page.arrangeStudy(), page.arrangeStudy()]);
  assert.equal(s.dialogs.length, 2);
  assert.equal(s.saved.length, 1);
  const item = s.saved[0];
  assert.deepEqual([item.timetableId, item.type, item.name, item.place, item.from, item.to],
    ['self', 'OTHER', '一起自习', 'A101', from, to]);
  assert.deepEqual(s.shares, []);
  await page.shareStudy();
  assert.deepEqual(s.shares, [{ utd: 'general.text', title: '一起自习',
    content: '一起自习 2099/3/2 08:00–09:45 地点：A101\n空教室查询于 3/2 07:00，未预约' }]);
  page.handleBack();
  assert.equal(page.studyPlace, '');
  assert.equal(page.studyEvent, undefined);
  await page.shareStudy();
  assert.equal(s.shares.length, 1);
});

test('back from a saved study event updates only my busy grid and never discloses the private location', async () => {
  const { page } = studyRange();
  assert.equal(page.freeCount, 2);
  page.studyPlace = '私人地点';
  await page.arrangeStudy();
  page.handleBack();
  assert.equal(page.freeCount, 0);
  assert.deepEqual(page.slots.slice(0, 2).map(slot => slot.busy), [['我'], ['我']]);
  assert.doesNotMatch(JSON.stringify([page.slots, page.own]), /私人地点|一起自习/);
  page.detail = page.friends[0];
  page.changeWeek(1);
  assert.equal(page.freeCount, 2);
});

test('an identical study event is reused, while a different place or an overlapping lesson blocks the invitation', async () => {
  const s = studyRange();
  const { page, from, to } = s;
  const row = { type: 'OTHER', name: '一起自习', from, to, place: '' };
  s.rows = [{ ...row, type: 'CLASS', name: '高数', from: to - 1 }];
  await page.arrangeStudy();
  assert.match(s.events.at(-1), /“高数”时间重叠/);
  s.rows = [{ ...row, place: '其他教室' }];
  await page.arrangeStudy();
  assert.match(s.events.at(-1), /时间重叠/);
  s.rows = [row];
  await page.arrangeStudy();
  assert.equal(page.studyEvent, row);
  assert.equal(s.dialogs.length, 0);
  assert.equal(s.saved.length, 0);
  s.shareEnabled = false;
  await page.shareStudy();
  assert.match(s.events.at(-1), /无法打开分享面板/);
  s.shareEnabled = true;
  await page.shareStudy();
  assert.equal(s.shares[0].content, '一起自习 2099/3/2 08:00–09:45');
});

test('expired or stale study ranges and a dismissed dialog never save or open sharing', async () => {
  for (const invalidate of [
    s => s.page.revision++,
    s => s.page.queryRooms(),
    s => { s.page.range[1].to = Date.now() - 1; },
    s => s.table.startTime++,
    s => { s.page.getUIContext = () => ({ getPromptAction: () => ({ showDialog: async () => {
      s.page.aboutToDisappear();
      return { index: 1 };
    } }) }); }
  ]) {
    const s = studyRange();
    invalidate(s);
    await s.page.arrangeStudy();
    await s.page.shareStudy();
    assert.equal(s.page.studyEvent, undefined);
    assert.equal(s.saved.length, 0);
    assert.equal(s.shares.length, 0);
  }
});

test('a conflict at commit leaves the invitation disabled and a retry can succeed', async () => {
  const s = studyRange();
  s.rows = [{ type: 'TAG', from: s.from, to: s.to }, { type: 'EXAM', from: s.to, to: s.to + 60000 }];
  const add = s.db.addPersonalEvent;
  s.db.addPersonalEvent = async () => { throw Error('与“新课”时间重叠'); };
  await s.page.arrangeStudy();
  assert.equal(s.page.studySaving, false);
  assert.match(s.events.at(-1), /“新课”时间重叠/);
  await s.page.shareStudy();
  assert.equal(s.shares.length, 0);
  s.db.addPersonalEvent = add;
  await s.page.arrangeStudy();
  assert.equal(s.saved.length, 1);
});

test('only green comparison cells leave existing detail prompts and classroom has its own header', () => {
  const grid = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/friends/FriendWeekGrid.ets'), 'utf8');
  const handlers = grid.slice(grid.indexOf('  private showDetail('),grid.indexOf('  @Builder'));
  const Grid = new Function(ts.transpileModule('class Grid{'+handlers+'}', {
    compilerOptions:{target:ts.ScriptTarget.ES2020}
  }).outputText+';return Grid')();
  const clicks = [];
  const instance = Object.assign(new Grid(),{
    revision:9, heading: () => 'title', onFree: (from,rev) => clicks.push([from,rev]),
    getUIContext: () => ({ showAlertDialog: () => clicks.push('alert') })
  });
  const slot = {from:100, busy:[], unknown:[], details:[]};
  instance.showDetail(slot);
  instance.showDetail({...slot,busy:['好友']});
  instance.showDetail({...slot,unknown:['我']});
  instance.single = true;
  instance.showDetail(slot);
  assert.deepEqual(clicks, [[100,9],'alert','alert','alert']);
  assert.match(source, /FriendSheetButton\(\{ label: '查询空教室'/);
  assert.match(source, /EmptyClassroomPage\(\{ presentedAsSheet: true, target: this.roomTarget,/);
  assert.match(source, /visibility\(this\.range\.length \? Visibility.Hidden : Visibility.Visible\)/);
  assert.match(source, /visibility\(this\.roomTarget \? Visibility.Hidden : Visibility.Visible\)/);
});

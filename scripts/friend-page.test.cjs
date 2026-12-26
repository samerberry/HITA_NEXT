const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');

const source = fs.readFileSync(path.join(__dirname, '../entry/src/main/ets/feature/friends/FriendTimetablePanel.ets'), 'utf8');
const methods = source.slice(source.indexOf('  aboutToDisappear()'), source.indexOf('  private heading()'));
const js = ts.transpileModule(source.slice(source.indexOf('enum View'), source.indexOf('const SURFACE')) +
  'class Page {\n' + methods + '\n}', {compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText;

function setup() {
  const events = [];
  const codec = {
    decode: async token => ({shareId: token, nickname: '小明'}),
    extract: value => value,
    encode: async table => table.full ? 'full' : 'busy'
  };
  const schedule = {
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
  const { Page, View } = new Function('FriendCodec', 'FriendSchedule', 'FriendBook', 'FriendRecord', 'ClassroomTarget', js +
    ';return {Page,View}')(codec, schedule, {check(){}}, Record, Target);
  const page = Object.assign(new Page(), {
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

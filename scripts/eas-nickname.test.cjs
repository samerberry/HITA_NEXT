const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');

const root = path.resolve(__dirname, '../entry/src/main/ets');
const ctx = {filesDir: '/local'};
const account = {campus:'SHENZHEN', stuId:'11001', name:'教务姓名', username:'账号', sessionGeneration:1};
const file = '/local/eas-nicknames.json';

function setup() {
  const files = new Map();
  const io = {
    OpenMode: {CREATE:1, WRITE_ONLY:2, TRUNC:4},
    accessSync: key => files.has(key),
    readTextSync: key => files.get(key),
    openSync: key => ({fd:key}),
    writeSync: (key,data) => {files.set(key, Buffer.from(data).toString('utf8')); return data.byteLength;},
    closeSync() {},
    renameSync: (from,to) => { files.set(to,files.get(from)); files.delete(from); },
    unlinkSync: key => files.delete(key)
  };
  const modules = {'@kit.ArkTS': {util: {TextEncoder: class {
    encodeInto(text) { return new TextEncoder().encode(text); }
  }}}, '@kit.CoreFileKit': {fileIo:io}};
  for (const name of ['EasAvatarStore','EasNicknameStore']) {
    const code = fs.readFileSync(path.join(root,'feature/eas',name+'.ets'),'utf8');
    const exports = {};
    new Function('require','exports',ts.transpileModule(code,{
      compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}
    }).outputText)(key => modules[key], exports);
    modules['./'+name] = exports;
  }
  const { EasNicknameStore: store } = modules['./EasNicknameStore'];
  const { EasAvatarStore: avatar } = modules['./EasAvatarStore'];
  const save = (session,nickname) => store.save(ctx,avatar.owner(session),nickname);
  return {files,io,save,store,avatar};
}

test('nickname takes priority, clearing restores the real name even with legacy hide flag', () => {
  const {store,save,files,avatar} = setup();
  files.set(file, JSON.stringify([{owner:avatar.owner(account),nickname:'',showName:false}]));
  const original = store.list(ctx);
  assert.equal(store.displayOverride(original,account), '');
  assert.equal(store.shareName(original,account), account.name);
  const named = save(account,'  我的小名  ');
  assert.equal(store.displayOverride(named,account),'我的小名');
  assert.equal(store.shareName(named,account),'我的小名');
  assert.equal(store.shareName(named,undefined),'同学');
  assert.ok(!files.get(file).includes(account.name));
  assert.ok(!files.get(file).includes(account.username));
  assert.ok(!files.get(file).includes('showName'));
  const reset = save(account,' ');
  assert.equal(store.displayOverride(reset,account),'');
  assert.equal(store.shareName(reset,account),account.name);
  assert.deepEqual(store.list(ctx),[]);
  const editor = fs.readFileSync(path.join(root,'feature/eas/EasNicknameDialog.ets'),'utf8');
  assert.doesNotMatch(editor,/showName|SWITCH|未设昵称时显示姓名/);
  assert.match(editor,/this\.nickname\.length > 0 \? CancelButtonStyle\.CONSTANT : CancelButtonStyle\.INVISIBLE/);
  assert.doesNotMatch(editor,/留空使用教务姓名/);
  assert.match(editor,/text: this.nickname, placeholder: this.academicName/);
  assert.match(editor,/placeholderColor\(HitaColors.onSurfaceVariant\)/);
});

test('no student number, username, empty or demo identity becomes the default share label', () => {
  const {store} = setup();
  for (const name of ['',undefined,null,'NULL','undefined',' 123456 ','１２３','aB123','user@example.edu']) {
    const invalid = {...account,name,stuId:'AB123',username:'USER@example.edu'};
    assert.equal(store.academicName(invalid),'');
    assert.equal(store.shareName([],invalid),'同学');
  }
  assert.equal(store.shareName([],{...account,demoMode:true}),'同学');
  assert.equal(store.shareName([],undefined),'同学');
  assert.equal(store.shareName([],{...account,name:'  小明  '}),'小明');
});

test('nickname remains local to an account and campus across renewals, including demo and id-less sessions', () => {
  const {store,save} = setup();
  const benbu = {...account,campus:'BENBU'};
  const demo = {...account,demoMode:true};
  const anonymous = {...account,stuId:''};
  save(account,'深圳');
  save(benbu,'本部');
  save(demo,'本地');
  save(anonymous,'未读到学号');
  const restored = store.list(ctx);
  assert.equal(store.shareName(restored,{...account,sessionGeneration:9}),'深圳');
  assert.equal(store.shareName(restored,benbu),'本部');
  assert.equal(store.shareName(restored,demo),'本地');
  assert.equal(store.shareName(restored,anonymous),'未读到学号');
  assert.equal(store.shareName(restored,{...anonymous,sessionGeneration:8}),account.name);
  assert.equal(store.shareName(restored,{...account,stuId:'11002'}),account.name);
  assert.equal(store.shareName(restored,{...account,campus:'WEIHAI'}),account.name);
});

test('invalid nickname, incomplete writes and unreadable settings cannot overwrite the old file', () => {
  const {store,save,files,io} = setup();
  save(account,'原昵称');
  const original = files.get(file);
  assert.throws(() => save(account,'字'.repeat(41)));
  assert.throws(() => save(account,'测试\n重叠'));
  assert.throws(() => save(account,'测试\u202e'));
  io.writeSync = (key,data) => {files.set(key,'x');return data.byteLength - 1;};
  assert.throws(() => save(account,'新昵称'));
  assert.deepEqual([...files],[[file,original]]);
  files.set(file,'{');
  assert.equal(store.displayOverride(store.list(ctx),account),'');
  assert.throws(() => save(account,'新昵称'));
  assert.equal(files.get(file),'{');
});

test('nickname edits refresh both headings immediately, ignore stale accounts and never mutate the EAS session', () => {
  const {store,avatar} = setup();
  const home = fs.readFileSync(path.join(root,'pages/Home.ets'),'utf8');
  const from = home.indexOf('  private editNickname()');
  const to = home.indexOf('  private async changeAvatar()',from);
  const code = 'const DialogAlignment = {Center:0}; class Page {' + home.slice(from,to) + '}';
  const Page = new Function('EasAvatarStore','EasNicknameStore','CustomDialogController','EasNicknameDialog',
    ts.transpileModule(code,{compilerOptions:{target:ts.ScriptTarget.ES2020}}).outputText + ';return Page;')(
    avatar,store,class {constructor({builder}) {this.builder=builder;} open(){} close(){this.builder.finish();}},x=>x);
  const page = Object.assign(new Page(),{
    getUIContext: () => ({getHostContext:() => ctx}), nicknameProfiles:[], sessionSheetInfo:account,
    sheetRequestGeneration:1,sessionSheetOpen:true,activeSheetVisible:true,sessionWebVisible:false
  });
  page.editNickname();
  assert.equal(page.nicknameDialog.builder.initial.nickname,'');
  assert.equal(page.nicknameDialog.builder.academicName, account.name);
  page.sessionSheetInfo = {...account,stuId:'11002',name:'另一名同学'};
  page.nicknameDialog.builder.onSave('错误账号');
  assert.equal(page.nicknameDialog,undefined);
  assert.deepEqual(store.list(ctx),[]);
  page.editNickname();
  page.nicknameDialog.builder.onSave('正确账号');
  assert.equal(store.shareName(page.nicknameProfiles,page.sessionSheetInfo),'正确账号');
  assert.equal(page.sessionSheetInfo.name,'另一名同学');
  page.editNickname();
  assert.equal(page.nicknameDialog.builder.initial.nickname,'正确账号');
  assert.equal(page.nicknameDialog.builder.academicName,'另一名同学');
  page.nicknameDialog.builder.onSave('');
  assert.equal(store.shareName(page.nicknameProfiles,page.sessionSheetInfo),'另一名同学');
  assert.deepEqual(store.list(ctx),[]);
  assert.equal(store.shareName(page.nicknameProfiles,account),account.name);
  for (const prop of ['sessionInfo','sessionSheetInfo']) {
    assert.ok(home.includes('EasNicknameStore.displayOverride(this.nicknameProfiles, this.' + prop + ')'));
  }
  assert.ok(home.includes('defaultNickname: EasNicknameStore.shareName(this.nicknameProfiles, this.sessionInfo)'));
});

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const root = path.resolve(__dirname, '../entry/src/main/ets');
const ctx = { filesDir: '/private' };
const account = { campus: 'SHENZHEN', stuId: 'A123', sessionGeneration: 1 };
function setup() {
  const files = new Set();
  const state = { files, current: true, selected: ['photo://single'] };
  const io = {
    accessSync: p => files.has(p), mkdirSync: p => files.add(p),
    listFileSync: dir => [...files].filter(p => p.startsWith(dir + '/')).map(p => p.slice(dir.length + 1)),
    unlinkSync: p => files.delete(p),
    renameSync: (a, b) => { assert.ok(files.delete(a)); files.add(b); }
  };
  const picker = {
    PhotoSelectOptions: class {}, PhotoViewMIMETypes: { IMAGE_TYPE: 'images' },
    PhotoViewPicker: class {
      async select(options) {
        assert.equal(options.maxSelectNumber, 1);
        assert.equal(options.MIMEType, 'images');
        return { photoUris: state.selected };
      }
    }
  };
  const mod = { exports: {} };
  const src = fs.readFileSync(path.join(root, 'feature/eas/EasAvatarStore.ets'), 'utf8');
  const code = ts.transpileModule(src, {compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }}).outputText;
  new Function('require','exports',code)(() => ({
    fileIo: io, fileUri: { getUriFromPath: p => 'file://' + p }, photoAccessHelper: picker
  }), mod.exports);
  const store = mod.exports.EasAvatarStore;
  state.crop = async (uri, temp) => {
    assert.equal(uri, 'photo://single');
    if (state.cancelCrop) return false;
    files.add(temp);
    if (state.fail) throw Error('decode');
    if (state.switchAccount) state.current = false;
    return true;
  };
  state.store = store;
  state.pick = () => store.pick(ctx, store.owner(account), () => state.current, state.crop);
  state.uri = session => store.uri(store.list(ctx), session);
  return state;
}

test('avatar is local to campus and account, persists across renewals and resets independently', async () => {
  const h = setup();
  const other = {...account, campus: 'BENBU'};
  await h.pick();
  assert.match(h.uri(account), /^file:.*\.png$/);
  assert.equal(h.uri({...account, sessionGeneration: 2, loginExpired: true}), h.uri(account));
  for (const session of [undefined, other, {...account, stuId: 'A12'}, {...account, demoMode: true}]) {
    assert.equal(h.uri(session), '');
  }
  await h.store.pick(ctx, h.store.owner(other), () => true, h.crop);
  h.store.remove(ctx, h.store.owner(account));
  assert.equal(h.uri(account), '');
  assert.ok(h.uri(other));
  assert.ok(!h.store.owner({...account, stuId: '../a@b'}).includes('/'));
});

test('cancel, failed image and account switch during conversion preserve the last avatar', async () => {
  const h = setup();
  await h.pick();
  const before = [...h.files];
  h.selected = [];
  assert.equal(await h.pick(), false);
  h.selected = ['photo://single'];
  h.cancelCrop = true;
  assert.equal(await h.pick(), false);
  h.cancelCrop = false;
  h.fail = true;
  await assert.rejects(h.pick(), /decode/);
  h.fail = false;
  h.switchAccount = true;
  assert.equal(await h.pick(), false);
  assert.deepEqual([...h.files], before);
});

test('replacing an avatar publishes a fresh path and removes its predecessor', async () => {
  const h = setup();
  h.files.add('/private/eas-avatars');
  h.files.add('/private/eas-avatars/' + h.store.owner(account) + '@123.png');
  const old = h.uri(account);
  assert.ok(old);
  await h.pick();
  assert.notEqual(h.uri(account), old);
  assert.equal(h.store.list(ctx).length, 1);
});

test('only the account sheet offers editing and both displays share avatar state', () => {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const avatar = home.slice(home.indexOf('struct AccountAvatar {'), home.indexOf('struct MoreSettingChoice {'));
  assert.ok(avatar.includes('@Prop uri: string'));
  assert.ok(avatar.includes('Image(this.uri)'));
  assert.ok(avatar.includes('@Prop inactive: boolean'));
  for (const name of ['sessionInfo', 'sessionSheetInfo']) {
    assert.ok(home.includes('uri: EasAvatarStore.uri(this.avatarPaths, this.' + name + ')'));
  }
  assert.equal(home.match(/this\.changeAvatar\(\)/g)?.length, 2);
  assert.match(home, /'eas-sheet-avatar'[^]*?更换教务头像[^]*?void this.changeAvatar\(\)/);
  assert.ok(home.includes('恢复默认头像'));
});

test('account header offers 更改头像 before 修改昵称 and keeps the avatar itself tappable', () => {
  const home = fs.readFileSync(path.join(root, 'pages/Home.ets'), 'utf8');
  const panel = home.slice(home.indexOf('  sessionAccountPanel() {'), home.indexOf('  sessionCampusSelector() {'));
  const header = panel.slice(0, panel.indexOf('EasLocalDataConfirmation('));
  const avatarAction = header.indexOf("label: '更改头像'");
  const nicknameAction = header.indexOf("label: '修改昵称'");
  assert.ok(avatarAction >= 0 && avatarAction < nicknameAction);
  assert.match(header.slice(avatarAction, nicknameAction), /onTap:\s*\(\)\s*=>\s*(?:\{\s*)?(?:void\s+)?this\.changeAvatar\(\)/);
  assert.match(header.slice(nicknameAction), /this\.editNickname\(\)/);
  const avatar = panel.slice(panel.indexOf("'eas-sheet-avatar'"));
  assert.match(avatar, /更换教务头像[^]*?\.onClick\(\s*\(\)\s*=>\s*(?:\{\s*)?(?:void\s+)?this\.changeAvatar\(\)/);
});

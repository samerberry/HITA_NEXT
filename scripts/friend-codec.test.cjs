const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const nodeZip = require('node:zlib');

// Adapt only the native ArkTS APIs. Node's inflate in gzip mode stops at the first
// member, unlike gunzip, so the codec must check consumed input for trailing bytes.
function makeZip() {
  let state;
  const perform = (stream, mode, encode) => {
    assert.equal(mode, 4);
    const src = Buffer.from(stream.nextIn);
    const res = encode ? nodeZip.gzipSync(src, {info:true}) :
      nodeZip.inflateRawSync(src.subarray(10), { info:true, maxOutputLength: stream.availableOut });
    let used = src.length;
    if (!encode) {
      used = res.engine.bytesWritten + 18;
      assert.deepEqual(nodeZip.gunzipSync(src.subarray(0, used), {maxOutputLength: stream.availableOut}), res.buffer);
    }
    const len = Math.min(res.buffer.length, stream.availableOut);
    new Uint8Array(stream.nextOut).set(res.buffer.subarray(0, len));
    state = { totalIn: used, totalOut: len };
    return len === res.buffer.length ? 1 : 0;
  };
  return {
    inflateInit2(_s, window) { assert.equal(window, 31); return 0; },
    deflateInit2(_s, _l, _m, window) { assert.equal(window, 31); return 0; },
    inflate: (stream, mode) => perform(stream, mode, false),
    deflate: (stream, mode) => perform(stream, mode, true),
    getZStream: () => state,
    inflateEnd() {}, deflateEnd() {}
  };
}

const kits = {
  '@kit.ArkTS': {util: {
    Base64Helper: class {
      encodeToStringSync(bytes) { return Buffer.from(bytes).toString('base64'); }
      decodeSync(value) { return Buffer.from(value, 'base64'); }
    },
    TextDecoder: {create: (name, opts) => ({decodeToString: b => new TextDecoder(name, opts).decode(b)})},
    TextEncoder: {create: () => ({encodeInto: str => new TextEncoder().encode(str)})}
  }},
  '@kit.BasicServicesKit': {zlib: {
    createZipSync: makeZip, ReturnStatus: { OK:0, STREAM_END:1 }, CompressFlushMode: {FINISH:4},
    CompressLevel: {}, CompressMethod: {}, MemLevel: {}, CompressStrategy: {}
  }}
};
const src = fs.readFileSync(path.resolve(__dirname, '../entry/src/main/ets/feature/friends/FriendCodec.ets'), 'utf8');
const mod = {};
const compiled = ts.transpileModule(src, {compilerOptions:{module:ts.ModuleKind.CommonJS, target:ts.ScriptTarget.ES2020}});
new Function('require','exports',compiled.outputText)(id=>kits[id], mod);
const { FriendCodec, FriendOccurrence } = mod;

// Fixed protocol vector from HITA Android 1e5f3e4e, ShareFixtures.kt.
const fixture = 'HITA1:H4sIAAAAAAACCqtWKlOyMtRRykxRslIyhAJdMGECIixgXBhQ0lHKAyp9uqH_2bzpQE4ukJNWmpMDZJYoWUUrPV_e_XTt4hfr971YuAIoZmRgZPZ05xaIqJKOobmFhaGBqZkBCAB5lhZmJmYmEJ6SY3Fmon5wRmJeekZiplKsjlIB0MBoU0MDHTND01ggPxlkwcvVM56v7Xw2dcPTtctAilJBigwgJhubGcFMBvJMjExhJhsaGCrFxtYCAHmQdFXuAAAA';
const pack = bytes => 'HITA1:' + Buffer.from(bytes).toString('base64url');
const zip = data => pack(nodeZip.gzipSync(data));
const unpack = token => Buffer.from(token.slice(6), 'base64url');
const plain = token => nodeZip.gunzipSync(unpack(token)).toString();

test('HITA1 Android full fixture parses from chat and round-trips to identical wire JSON', async () => {
  const schedule = await FriendCodec.decode('分享课表（' + fixture + '），复制吧');
  assert.equal(schedule.nickname, '小林');
  assert.equal(schedule.mode, 'full');
  assert.equal(schedule.occurrences[0].place, 'A101');
  assert.equal(schedule.courses[0], '高等数学');
  const token = await FriendCodec.encode(schedule);
  assert.match(token, /^HITA1:[\w-]+$/);
  assert.equal(plain(token), plain(fixture));
  assert.deepEqual(await FriendCodec.decode(token), schedule);
});

test('busy shares do not include metadata or course details, consolidate adjacent slots and leave source intact', async () => {
  const schedule = await FriendCodec.decode(fixture);
  schedule.mode = 'busy';
  schedule.occurrences.unshift(new FriendOccurrence(1788142500000, 1788142600000, 0, '教室秘密'));
  const token = await FriendCodec.encode(schedule);
  const json = plain(token);
  assert.doesNotMatch(json, /秋季|A101|高等数学|秘密|"c"/);
  assert.deepEqual(JSON.parse(json).e, [[1788136200000,1788142600000]]);
  assert.equal(schedule.occurrences.length, 2);
  assert.equal(schedule.occurrences[1].endMillis, 1788142500000);
  const decoded = await FriendCodec.decode(token);
  assert.equal(decoded.occurrences[0].place, '');
  assert.equal(decoded.courses.length, 0);
});

test('rejects ambiguous, corrupted, overlong or over-expanded input, invalid UTF-8 and trailing data', async () => {
  const raw = unpack(fixture);
  const bad = Buffer.from(raw);
  bad[bad.length-6] ^= 1;
  for (const message of ['', 'HITA2:AAAA', ' '.repeat(131072) + fixture, 'HITA1:' + 'x'.repeat(65531),
    fixture + ' ' + fixture, fixture + '!x', fixture + '=', pack(bad), pack(raw.subarray(0, raw.length-1)),
    pack(Buffer.concat([raw, raw])), pack(Buffer.concat([raw,Buffer.of(7)])),
    zip(' '.repeat(1048577) + plain(fixture)), zip(Buffer.from([255,254,255]))]) {
    await assert.rejects(FriendCodec.decode(message));
  }
});

test('invalid timetable fields and ambiguous JSON are never imported', async () => {
  const original = plain(fixture);
  const f = JSON.parse(original);
  for (const changes of [
    {id:'not a uuid'}, {v:'1'}, {p:[[480,545],[500,570]]}, {p:[]}, {m:'busy'}, {e:[]}, {p:[[1,1441]]},
    {n:'😀'.repeat(41)}, {n:' \t'}, {n:'\ud800'}, {n:42}, {c:Array(513).fill('课程')},
    {t:['课表','秋',f.t[2],f.t[2]+371*86400000,'Asia/Shanghai']},
    {e:Array(4097).fill(f.e[0])}, {e:[[1,...f.e[0].slice(1)]]}, {e:[[0,f.t[2],f.t[2]+86400001,'教室']]},
    {e:[[0,f.t[2],f.t[2]+50,null]]}, {c:[['课程']]}, {extra:true}
  ]) {
    await assert.rejects(FriendCodec.decode(zip(JSON.stringify({...f, ...changes}))));
  }
  for (const invalid of [original.replace('"v":1','"v":1,"v":1'),original.replace('"v":1','"v":1e0'),
    original.replace('"v":1','"v":1.0'), '['.repeat(10000)+']'.repeat(10000)]) {
    await assert.rejects(FriendCodec.decode(zip(invalid)));
  }
});

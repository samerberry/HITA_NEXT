'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const { EventEmitter } = require('node:events');
const { Readable } = require('node:stream');
const { generateKeyPairSync } = require('node:crypto');
const { harness } = require('./helpers/calendar-sync-harness.cjs');

// Execute the deployed entry points with in-memory transports and no host environment or credentials.
function loadFunction(path, dependencies, fetch) {
  const mod = { exports: {} };
  const source = readFileSync(require.resolve(path), 'utf8');
  new Function('module', 'require', 'process', 'fetch', source)(mod,
    id => dependencies[id] ?? require(id), { env: {} }, fetch);
  return mod.exports;
}

function cloudFixture(privateInvocation = false, requestId = 'trace-20261231') {
  const objects = new Map();
  const pushes = [];
  const ok = (InterfaceResult = {}) => ({ CommonMsg: { Status: 200 }, InterfaceResult });
  class Obs {
    async listObjects({ Prefix }) {
      return ok({ Contents: [...objects.keys()].filter(k => k.startsWith(Prefix)).map(Key => ({ Key })) });
    }
    async getObject({ Key }) {
      return objects.has(Key) ? ok({ Content: objects.get(Key) }) : { CommonMsg: { Status: 404 } };
    }
    async appendObject({ Key, Position, Body }) {
      const value = objects.get(Key) || '';
      if (Buffer.byteLength(value) !== Position) return { CommonMsg: { Status: 409 } };
      objects.set(Key, value + Body);
      return ok();
    }
    close() {}
  }
  const config = {
    LIVE_PLAN_BUCKET: 'fixture', LIVE_OBS_ENDPOINT: 'https://obs.invalid',
    LIVE_DISPATCH_URL: 'https://sender.invalid/dispatch', LIVE_DISPATCH_SECRET: 'fixture'.repeat(5),
    LIVE_COURSE_READY: 'true', PUSH_TEST_MESSAGE: 'true', PUSH_PROJECT_ID: '101653523865203482',
    PUSH_KEY_ID: 'fixture', PUSH_SUB_ACCOUNT: 'test@example.invalid',
    PUSH_PRIVATE_KEY: generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' })
  };
  if (privateInvocation) {
    const project = 'a'.repeat(32);
    config.LIVE_DISPATCH_URL = 'https://functiongraph.cn-north-4.myhuaweicloud.com/v2/' + project +
      '/fgs/functions/urn:fss:cn-north-4:' + project + ':function:default:hitanext:latest/invocations';
  }
  const context = { getToken: () => 'fixture-iam', getUserData: name => config[name], getSecurityAccessKey() {},
    getSecuritySecretKey() {}, getSecurityToken() {} };
  // Intercept only the final HTTPS call. Both the registration challenge and the
  // course payloads come from the actual dispatch route (including buildMessage).
  const sender = loadFunction('../cloud/liveview', { https: { request(options, reply) {
    const req = new EventEmitter();
    req.end = body => {
      pushes.push({ type: options.headers['push-type'], ...JSON.parse(body) });
      const res = Readable.from([JSON.stringify({ code: '80000000', requestId, message: 'private detail' })]);
      res.statusCode = 200;
      reply(res);
      req.emit('close');
    };
    return req;
  } } });
  const timer = loadFunction('../cloud/liveview/timer', { 'esdk-obs-nodejs': Obs }, async (url, options) => {
    assert.equal(url.href, config.LIVE_DISPATCH_URL);
    if (privateInvocation) {
      assert.equal(options.headers['X-Auth-Token'], 'fixture-iam');
      assert.equal(options.headers.Authorization, undefined);
      const event = JSON.parse(options.body);
      assert.equal(event.headers['X-Auth-Token'], undefined);
      const reply = await sender.dispatch(event, context);
      return { ok: true, status: 200, json: async () => reply };
    }
    const response = await sender.dispatch({ httpMethod: options.method, path: url.pathname,
      headers: options.headers, body: options.body }, context);
    return { status: response.statusCode, json: async () => JSON.parse(response.body) };
  });
  return {
    pushes, objects,
    async sync(url, options) {
      assert.equal(url, 'https://demo.invalid/sync');
      const reply = await timer.sync({ httpMethod: options.method, headers: options.header,
        body: options.extraData }, context);
      return { responseCode: reply.statusCode, result: reply.body };
    },
    tick: () => timer.handler({ trigger_type: 'TIMER' }, context)
  };
}

test('private timer advances a single synthetic OBS plan without a phone endpoint or a running app', async t => {
  const start = Date.UTC(2026, 11, 31, 3, 0);
  let now = start - 360000;
  t.mock.method(Date, 'now', () => now);
  const backend = cloudFixture(true);
  const path = '2026-12-31/hitatest3261/520326101.json';
  const plan = { kind: 'course', activityId: 520326101, enabled: true, start, end: start + 180000,
    leadMinutes: 6, name: '实况窗测试课程', place: '示例教室', token: 'fixture-device' };
  backend.objects.set('plans/' + path, JSON.stringify(plan));
  for (const offset of [-6, -5, 0, 1, 3, 4]) {
    now = start + offset * 60000;
    await backend.tick();
  }
  assert.deepEqual(backend.pushes.map(push => push.payload.operation), [0, 1, 2]);
  for (const push of backend.pushes) {
    assert.equal(push.pushOptions.testMessage, true);
    assert.equal(push.payload.activityId, plan.activityId);
    assert.deepEqual(push.target.token, [plan.token]);
  }
  const receipt = backend.objects.get('receipts/' + path);
  assert.ok(!receipt.includes(plan.token));
  const accepted = receipt.trim().split('\n').map(JSON.parse).filter(row => row.accepted);
  assert.deepEqual(accepted.map(row => row.phase), ['upcoming', 'ongoing', 'stopped']);
  assert.ok(accepted.every(row => row.requestId === 'trace-20261231'));
  assert.doesNotMatch(receipt, /private detail/);
});

test('a device token echoed as a trace ID is excluded from the test receipt', async () => {
  const backend = cloudFixture(true, 'fixture-device');
  const path = new Date().toISOString().slice(0, 10) + '/testdevice/501.json';
  backend.objects.set('plans/' + path, JSON.stringify({ kind: 'course', enabled: true, activityId: 501,
    start: Date.now() + 30000, end: Date.now() + 120000, leadMinutes: 1,
    name: '测试课程', place: '示例教室', token: 'fixture-device' }));
  await backend.tick();
  const receipt = backend.objects.get('receipts/' + path);
  assert.match(receipt, /"accepted":true/);
  assert.doesNotMatch(receipt, /requestId|fixture-device|private detail/);
});

test('Push Kit registration failures explain the next step without disclosing raw errors or uploading a plan', async () => {
  const phone = harness();
  phone.state.debug = true;
  const client = phone.load('feature/timetable/data/CloudLiveReminders.ets');
  client.LIVE_DEMO_SYNC_URL = 'https://demo.invalid/sync';
  const live = client.CloudLiveReminders;
  for (const [code, hint] of [[1000900010, /调试 Profile/], [1000900012, /未开通推送/],
    [1000900011, /网络不可用/], [1000900008, /无法连接推送/], [999, /调测预约同步失败/]]) {
    phone.state.pushError = { code, message: 'private detail' };
    assert.match(await live.startDemo({}), hint);
    assert.doesNotMatch(live.lastStatus(), /private detail/);
    assert.equal(phone.state.liveRequests.length, 0);
  }
  assert.equal(phone.state.tokenCalls, 5);
});

async function reserveAndExit(backend) {
  const phone = harness();
  phone.state.debug = true;
  phone.state.liveTransport = backend.sync;
  const client = phone.load('feature/timetable/data/CloudLiveReminders.ets');
  const { ClassReminderScheduler } = phone.load('feature/timetable/data/ClassReminderScheduler.ets');
  client.LIVE_DEMO_SYNC_URL = 'https://demo.invalid/sync';
  const live = client.CloudLiveReminders;
  const ctx = { applicationInfo: { name: 'cn.berry.hitanext' } };
  let refresh;
  live.listen(ctx, () => { refresh = ClassReminderScheduler.sync(ctx); });
  assert.match(await live.startDemo(ctx), /等待设备验证/);
  assert.equal(backend.pushes.length, 1);
  const [challenge] = backend.pushes;
  assert.equal(challenge.type, '6');
  assert.deepEqual(challenge.target.token, [phone.state.liveRequests[0].data.token]);
  phone.state.pushCallback({ type: 'BACKGROUND', data: JSON.stringify({ data: challenge.payload.extraData }) });
  await refresh;
  await live.queue;
  assert.match(live.lastStatus(), /已预约虚构课程/);
  assert.deepEqual(phone.state.liveRequests.map(r => r.data.action || r.data.kind), ['enroll', 'confirm', 'course']);
  assert.equal(phone.state.live.size, 0);
  return phone.state.liveRequests[2].data.activityId;
}

test('a verified phone reservation drives exactly one cloud course lifecycle after the app exits', async t => {
  // The pre-class tick must find a reservation stored under tomorrow’s UTC date.
  const initial = Date.UTC(2027, 0, 2, 23, 57);
  let now = initial;
  t.mock.method(Date, 'now', () => now);
  const backend = cloudFixture();
  const activityId = await reserveAndExit(backend);
  // No phone instance, app refresh or fabricated plan is used from this point on.
  for (const [minutes, expected] of [[0, 0], [1, 1], [2, 1], [3, 2], [5, 2], [6, 3], [7, 3]]) {
    now = initial + minutes * 60000;
    await Promise.all([backend.tick(), backend.tick()]);
    assert.equal(backend.pushes.length, 1 + expected, 'unexpected Push count at minute ' + minutes);
  }
  const [challenge, ...course] = backend.pushes;
  assert.deepEqual(course.map(message => message.payload.operation), [0, 1, 2]);
  for (const msg of course) {
    assert.equal(msg.type, '7');
    assert.deepEqual(msg.target.token, challenge.target.token);
    assert.equal(msg.payload.activityId, activityId);
    assert.equal(msg.payload.event, 'SCHEDULE');
    assert.equal(msg.pushOptions.testMessage, true);
    const card = msg.payload.activityData.notificationData;
    if (msg.payload.operation === 2) {
      assert.equal(card.keepTime, 0);
      assert.equal(card.contentTitle, undefined);
      assert.equal(card.contentText, undefined);
    } else {
      assert.match(card.contentTitle, /实况窗测试课程/);
      assert.deepEqual(card.extend, { type: 3, image: 'course_live_picture.png' });
    }
    assert.doesNotMatch(JSON.stringify(msg.payload), /下课/);
  }
});

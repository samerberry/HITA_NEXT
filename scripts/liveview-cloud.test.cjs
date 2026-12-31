'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const { buildMessage, runtimeConfig } = require('../cloud/liveview');
const { reconcile, enroll, writePlan } = require('../cloud/liveview/timer');

const minute = 60000;
const start = Date.UTC(2027, 0, 3, 0, 0);
const end = start + 45 * minute;
const cutoff = start + 5 * minute;
const grace = 4 * 3600000;
const upcoming = start - 10 * minute;
const plan = {
  enabled: true, activityId: 2001, kind: 'course', name: '示例课程', place: '示例教室',
  start, end, leadMinutes: 10
};
const token = 'fixture-device';
const authorization = 'Bearer ' + '1'.repeat(64);
const key = 'plans/2027-01-03/fixture1/2001.json';
const receipt = key.replace('plans/', 'receipts/');
const job = { ...plan, token, action: 'create' };
const reason = code => error => error.code === code || error.message === code;

function memory(initial = plan) {
  const objects = new Map(initial ? [[key, JSON.stringify(initial)]] : []);
  return {
    objects,
    async read(path, optional) {
      if (!optional) assert.ok(objects.has(path));
      return objects.get(path) || '';
    },
    async append(path, offset, line) {
      const old = objects.get(path) || '';
      if (Buffer.byteLength(old) !== offset) return false;
      objects.set(path, old + line);
      return true;
    }
  };
}

test('course debug payload keeps one ID, monotonic versions, bounded TTL and no invented status', () => {
  const before = buildMessage(job, start - 4600, {});
  const during = buildMessage({ ...job, action: 'update' }, start, {});
  const stop = buildMessage({ ...job, action: 'stop' }, cutoff, {});
  assert.deepEqual([before, during, stop].map(m => [m.payload.operation, m.payload.version,
    m.pushOptions.ttl]), [[0, 0, 4], [1, 1, 60], [2, 2, grace / 1000]]);
  for (const message of [before, during, stop]) {
    assert.equal(message.payload.activityId, job.activityId);
    assert.equal(message.payload.event, 'SCHEDULE');
    assert.equal(message.pushOptions.testMessage, true);
    assert.equal(message.payload.status, undefined);
    assert.deepEqual(message.target.token, [token]);
  }
  assert.equal(before.payload.activityData.capsuleData.capsuleTimer.time, 4600);
  for (const message of [before, during]) {
    const { notificationData, capsuleData } = message.payload.activityData;
    assert.deepEqual(notificationData.extend, { type: 3, image: 'course_live_picture.png' });
    assert.equal(capsuleData.content, '示例教室');
    assert.doesNotMatch(JSON.stringify(message), /下课|08:45/);
  }
  assert.equal(before.payload.activityData.notificationData.contentTitle, '即将上课 · 示例课程');
  assert.deepEqual(before.payload.activityData.notificationData.contentText, [{ text: '示例教室 · 08:00 上课' }]);
  assert.equal(during.payload.activityData.notificationData.contentTitle, '上课中 · 示例课程');
  assert.deepEqual(during.payload.activityData.notificationData.contentText, [{ text: '示例教室' }]);
  assert.equal(during.payload.activityData.capsuleData.title, '上课中');
  assert.equal(stop.payload.activityData.capsuleData.status, -1);
  assert.deepEqual(stop.payload.activityData.notificationData, { type: -1, keepTime: 0, clickAction: { actionType: 0 } });
});

test('room labels fit eight characters without losing the room number or splitting Unicode', () => {
  for (const [place, room] of [['哈尔滨工业大学（威海）· 主楼 302', '主楼302'],
    ['深圳校区-综合实验楼 B 211', '合实验楼B211'], ['一校区', '地点待定'],
    ['超长楼名𠮷教学楼A105', '𠮷教学楼A105']]) {
    for (const now of [upcoming, start]) {
      const { notificationData, capsuleData } = buildMessage({ ...job, place }, now, {}).payload.activityData;
      assert.equal(capsuleData.content, room);
      assert.equal(notificationData.contentText[0].text, now < start ? room + ' · 08:00 上课' : room);
    }
  }
});

test('sender caps offline delivery at the earlier of class end and five minutes after start', () => {
  for (const duration of [3, 5, 45, 480]) {
    const lesson = { ...job, end: start + duration * minute };
    const deadline = Math.min(lesson.end, cutoff);
    for (const action of ['create', 'update']) {
      const request = { ...lesson, action, phase: 'ongoing' };
      assert.equal(buildMessage(request, deadline - 12900, {}).pushOptions.ttl, 12);
      assert.equal(buildMessage(request, deadline - 1000, {}).pushOptions.ttl, 1);
      for (const now of [deadline - 999, deadline, deadline + 1000, lesson.end]) {
        assert.throws(() => buildMessage(request, now, {}), reason('outside_phase'));
      }
    }
    const stop = { ...lesson, action: 'stop', phase: 'stopped' };
    assert.equal(buildMessage(stop, start - minute, {}).pushOptions.ttl, grace / 1000);
    assert.equal(buildMessage(stop, deadline + 8 * minute, {}).pushOptions.ttl, (grace - 8 * minute) / 1000);
    assert.throws(() => buildMessage(stop, deadline + grace, {}), reason('outside_phase'));
  }
});

test('production requires both approved statuses, paired with the placeholder, and rejects exams', () => {
  const prod = runtimeConfig({ RUNTIME_USERDATA: '{"PUSH_TEST_MESSAGE":"false"}' });
  const half = { PUSH_COURSE_UPCOMING_STATUS: 'mockBefore' };
  const env = { ...prod, ...half, PUSH_COURSE_ONGOING_STATUS: 'mockDuring' };
  for (const config of [prod, half, { ...prod, ...half }, { ...env, PUSH_COURSE_ONGOING_STATUS: '  ' }]) {
    assert.throws(() => buildMessage(job, upcoming, config), reason('schedule_status_unconfigured'));
  }
  for (const [action, now, expected] of [['create', upcoming, 'mockBefore'], ['update', start, 'mockDuring']]) {
    const message = buildMessage({ ...job, action }, now, env);
    assert.equal(message.payload.status, expected);
    assert.ok(message.payload.activityData.notificationData.contentTitle.includes('{{status}}'));
    assert.equal(message.pushOptions.testMessage, false);
  }
  assert.throws(() => buildMessage({ ...job, kind: 'exam' }, start, env), reason('invalid_job'));
  assert.throws(() => buildMessage({ ...job, name: '{{status}}' }, start, env), reason('invalid_job'));
});

test('sender rejects phase changes during transport and sub-second stale messages', () => {
  for (const [patch, now] of [[{}, upcoming - 1], [{}, start - 999], [{}, end - 500],
    [{}, end], [{ phase: 'upcoming' }, start], [{ action: 'update' }, upcoming], [{ enabled: false }, start]]) {
    assert.throws(() => buildMessage({ ...job, ...patch }, now, {}), reason('outside_phase'));
  }
});

test('concurrent timer and out-of-order callbacks never repeat or reverse phases', async () => {
  const db = memory();
  const sent = [];
  const tick = t => reconcile(db, key, async j => sent.push(j.action), () => t);
  await tick(upcoming - minute);
  for (const now of [upcoming, upcoming, start, upcoming, cutoff, start, end]) {
    await Promise.all([tick(now), tick(now), tick(now)]);
  }
  assert.deepEqual(sent, ['create', 'update', 'stop']);
  assert.ok(!db.objects.get(receipt).includes(plan.name));
});

test('only active plans close at the actual deadline, even for short classes and delayed first scans', async () => {
  for (const duration of [3, 5, 45, 480]) {
    const lesson = { ...plan, end: start + duration * minute };
    const deadline = Math.min(lesson.end, cutoff);
    const db = memory(lesson);
    const sent = [];
    const send = async j => sent.push([j.action, j.phase]);
    await reconcile(memory(lesson), key, assert.fail, () => deadline);
    await reconcile(memory(lesson), key, assert.fail, () => deadline + minute);
    await reconcile(db, key, send, () => deadline - minute);
    await reconcile(db, key, assert.fail, () => deadline - 1);
    assert.deepEqual(sent, [['create', 'ongoing']]);
    await reconcile(db, key, send, () => deadline);
    assert.deepEqual(sent, [['create', 'ongoing'], ['stop', 'stopped']]);
    await reconcile(db, key, assert.fail, () => lesson.end);
    await reconcile(db, key, assert.fail, () => start);
  }
});

test('when the timer misses the entire class-start window, only an outstanding view is stopped', async () => {
  const db = memory();
  const actions = [];
  const send = async j => actions.push(j.action);
  await reconcile(db, key, send, () => upcoming);
  await reconcile(db, key, send, () => cutoff + 2 * minute);
  await reconcile(db, key, send, () => end);
  assert.deepEqual(actions, ['create', 'stop']);
  const old = memory();
  await reconcile(old, key, send, () => start);
  await reconcile(old, key, assert.fail, () => cutoff + grace);
});

test('ambiguous stop failures retry after the lease, at most three attempts and none after acceptance', async () => {
  for (const recover of [true, false]) {
    const db = memory();
    const sent = [];
    const send = async j => {
      sent.push(j.action);
      if (j.action === 'stop' && (!recover || sent.length === 2)) throw new Error('timeout');
    };
    await reconcile(db, key, send, () => upcoming);
    await assert.rejects(reconcile(db, key, send, () => cutoff), /timeout/);
    await reconcile(db, key, assert.fail, () => cutoff + 5000);
    await reconcile(db, key, assert.fail, () => start);
    if (recover) {
      await reconcile(db, key, send, () => cutoff + minute);
      await reconcile(db, key, assert.fail, () => cutoff + 2 * minute);
      assert.deepEqual(sent, ['create', 'stop', 'stop']);
    } else {
      for (const offset of [1, 2]) {
        await assert.rejects(reconcile(db, key, send, () => cutoff + offset * minute), /timeout/);
      }
      await reconcile(db, key, assert.fail, () => cutoff + 3 * minute);
      assert.deepEqual(sent, ['create', 'stop', 'stop', 'stop']);
    }
  }
});

test('late timer creates only the current phase, expired unstarted plans send nothing', async () => {
  const sent = [];
  const push = async j => sent.push(buildMessage({ ...j, token }, start, {}).payload);
  await reconcile(memory(), key, push, () => start);
  await reconcile(memory(), key, push, () => end);
  await reconcile(memory(), key, push, () => start, false);
  await reconcile(memory({ ...plan, kind: 'exam' }), key, push, () => start);
  assert.deepEqual(sent.map(p => [p.operation, p.version]), [[0, 1]]);
});

test('lost receipt or offline handset never leads to a second create after the lease', async () => {
  for (const drop of ['receipt', 'response', 'handset']) {
    const db = memory();
    const append = db.append;
    const sent = [];
    db.append = async (...args) => {
      if (drop === 'receipt' && sent.length === 1 && JSON.parse(args[2]).accepted) return false;
      return append(...args);
    };
    const tick = t => reconcile(db, key, async j => {
      sent.push(j.action);
      if (drop === 'response' && sent.length === 1) throw new Error('timeout');
    }, () => t);
    if (drop === 'handset') await tick(upcoming);
    else await assert.rejects(tick(upcoming));
    await tick(upcoming + minute);
    await tick(start);
    await tick(end);
    assert.deepEqual(sent, ['create', 'update', 'stop']);
  }
});

test('failed delivery receipts retain safe codes only and never reopen an ambiguous create', async () => {
  for (const [input, expected] of [['push_80100001', 'push_80100001'], ['push_' + token, 'delivery_unknown']]) {
    const db = memory();
    let attempts = 0;
    const send = async () => { attempts++; throw Object.assign(new Error(token), { dispatchCode: input }); };
    await assert.rejects(reconcile(db, key, send, () => upcoming));
    await reconcile(db, key, send, () => upcoming + minute);
    const log = db.objects.get(receipt);
    assert.equal(attempts, 1);
    assert.equal(JSON.parse(log.trim().split('\n').at(-1)).code, expected);
    assert.equal(log.includes(token), false);
  }
});

test('cancellation during a claim never creates a card, explicit rejections may retry', async () => {
  const db = memory();
  const append = db.append;
  db.append = async (...args) => {
    db.objects.set(key, JSON.stringify({ ...plan, enabled: false }));
    return append(...args);
  };
  await reconcile(db, key, assert.fail, () => upcoming);
  await reconcile(db, key, assert.fail, () => start);
  const live = memory();
  await assert.rejects(reconcile(live, key, async () => {
    throw Object.assign(new Error('not dispatched'), { notSent: true });
  }, () => upcoming));
  const actions = [];
  const send = async j => actions.push(j.action);
  await reconcile(live, key, send, () => upcoming + 1000);
  assert.deepEqual(actions, []);
  await reconcile(live, key, send, () => upcoming + minute);
  await reconcile(live, key, send, () => upcoming + 2 * minute, false);
  await reconcile(live, key, send, () => start);
  assert.deepEqual(actions, ['create', 'stop']);
});

test('expired claims cannot create stale cards and delayed cleanup is bounded', async () => {
  let time = upcoming;
  const db = memory();
  const read = db.read;
  db.read = async (...args) => {
    if (args[0] === key && db.objects.has(receipt)) time += 31000;
    return read(...args);
  };
  await reconcile(db, key, assert.fail, () => time);
  db.read = read;
  const actions = [];
  const send = async j => actions.push(j.action);
  await reconcile(db, key, send, () => start);
  await reconcile(db, key, send, () => end + 8 * minute);
  assert.deepEqual(actions, ['create', 'stop']);
  db.objects.delete(receipt);
  await reconcile(db, key, send, () => start);
  await reconcile(db, key, assert.fail, () => end + 4 * 3600000);
});

test('APIG rejects exam plans and disabled courses while still accepting cancellations', async () => {
  // Load the deployed entry point with in-memory OBS, no SDK installation or live account.
  const source = require('node:fs').readFileSync(require.resolve('../cloud/liveview/timer'), 'utf8');
  const module = { exports: {} };
  class Obs {
    async getObject() { return { CommonMsg: { Status: 404 } }; }
    close() {}
  }
  new Function('module', 'require', 'process', source)(module,
    id => id === 'esdk-obs-nodejs' ? Obs : require(id), { env: {} });
  const config = { LIVE_PLAN_BUCKET: 'fixture', LIVE_OBS_ENDPOINT: 'https://fixture.invalid' };
  const context = { getUserData: name => config[name], getSecurityAccessKey() {},
    getSecuritySecretKey() {}, getSecurityToken() {} };
  const post = async patch => {
    const event = { httpMethod: 'POST', headers: { authorization }, isBase64Encoded: true,
      body: Buffer.from(JSON.stringify({ ...plan, ...patch })).toString('base64') };
    const response = await module.exports.sync(event, context);
    return [response.statusCode, JSON.parse(response.body).code];
  };
  assert.deepEqual(await post({}), [422, 'scene_unavailable']);
  assert.deepEqual(await post({ enabled: false }), [200, 'saved']);
  config.LIVE_COURSE_READY = 'true';
  config.LIVE_EXAM_READY = 'true';
  assert.deepEqual(await post({ kind: 'exam' }), [422, 'scene_unavailable']);
  assert.deepEqual(await post({}), [403, 'forbidden']);
});

test('enrollment, plan write, cancellation and delayed replay use only the bound installation', async () => {
  const db = memory(null);
  const device = require('node:crypto').createHash('sha256').update(authorization.slice(7)).digest('hex');
  let challenge;
  const issue = (data, time) => enroll(db, device, { ...data, token }, time, 'fixture'.repeat(5),
    async value => { challenge = value; });
  assert.equal(await issue({ action: 'enroll' }, upcoming), 'awaiting_device');
  const confirm = { ...challenge, action: 'confirm' };
  await assert.rejects(issue(confirm, upcoming + 11 * minute), reason('invalid_proof'));
  assert.equal(await issue(confirm, upcoming + 100), 'registered');
  const save = data => writePlan(db, authorization, data, upcoming);
  await save({ ...plan, token: 'ignored' });
  await save(plan);
  const path = [...db.objects.keys()].find(k => k.startsWith('plans/'));
  assert.ok(!db.objects.get(path).includes('token'));
  await assert.rejects(save({ ...plan, name: '新课程' }), reason('use_new_activity_id'));
  const actions = [];
  const tick = t => reconcile(db, path, async j => actions.push(j.action), () => t);
  await tick(upcoming);
  await save({ ...plan, enabled: false });
  await save({ ...plan, enabled: false });
  await assert.rejects(save(plan), reason('reservation_cancelled'));
  await tick(upcoming + minute);
  await tick(start);
  assert.deepEqual(actions, ['create', 'stop']);
});

function deployment() {
  const source = require('node:fs').readFileSync(require.resolve('../cloud/liveview/timer'), 'utf8');
  const module = { exports: {} };
  const db = memory(null);
  const ok = (InterfaceResult = {}) => ({ CommonMsg: { Status: 200 }, InterfaceResult });
  class Obs {
    async listObjects() { return ok({ Contents: [] }); }
    async getObject({ Key }) {
      return db.objects.has(Key) ? ok({ Content: db.objects.get(Key) }) : { CommonMsg: { Status: 404 } };
    }
    async appendObject({ Key, Position, Body }) {
      return (await db.append(Key, Position, Body)) ? ok() : { CommonMsg: { Status: 409 } };
    }
    close() {}
  }
  const config = {
    LIVE_PLAN_BUCKET: 'fixture', LIVE_OBS_ENDPOINT: 'https://fixture.invalid',
    LIVE_DISPATCH_SECRET: 'fixture'.repeat(5), LIVE_COURSE_READY: 'true'
  };
  const context = { getUserData: name => config[name], getToken: () => 'mock-agency',
    getSecurityAccessKey() {}, getSecuritySecretKey() {}, getSecurityToken() {} };
  const calls = [];
  const fetch = async (url, options) => {
    calls.push({ url: url.href, ...options });
    const status = context.outer || 200;
    return { ok: status === 200, status, json: async () => context.inner || {
      statusCode: 400, body: JSON.stringify({ code: 'invalid_job' }), isBase64Encoded: false
    } };
  };
  new Function('module', 'require', 'process', 'fetch', source)(module,
    id => id === 'esdk-obs-nodejs' ? Obs : require(id), { env: {} }, fetch);
  const check = () => module.exports.handler({ trigger_type: 'HITA_CONFIG_CHECK' }, context);
  const register = async () => {
    const event = { httpMethod: 'POST', headers: { authorization },
      body: JSON.stringify({ action: 'enroll', token, LIVE_DISPATCH_URL: 'https://user.invalid' }) };
    const reply = await module.exports.sync(event, context);
    return [reply.statusCode, JSON.parse(reply.body).code];
  };
  return { config, context, calls, db, check, register };
}

const project = 'a'.repeat(32);
const privateUrl = 'https://functiongraph.cn-north-4.myhuaweicloud.com/v2/' + project +
  '/fgs/functions/urn:fss:cn-north-4:' + project + ':function:default:hitanext:latest/invocations';

test('sender is never derived from an enrollment payload, OBS region, name or project alone', async () => {
  for (const url of [undefined, 'http://example.invalid', privateUrl.replace('urn:fss:cn-north-4:', 'urn:fss:cn-east-3:'),
    privateUrl.replace(project, 'b'.repeat(32)), privateUrl + '?override=x', privateUrl.replace('hitanext:', 'other:')]) {
    const d = deployment();
    d.config.LIVE_DISPATCH_URL = url;
    d.context.getProjectID = () => project;
    d.context.getFunctionName = () => 'hitanext-live-sync';
    await assert.rejects(d.check(), /LIVE_DISPATCH_URL/);
    assert.deepEqual(await d.register(), [503, 'dispatch_unconfigured']);
    assert.equal(d.calls.length, 0);
    assert.equal(d.db.objects.size, 0);
  }
});

test('private invocation keeps the agency token outside the dispatch envelope and reports authorization failures', async () => {
  const d = deployment();
  d.config.LIVE_DISPATCH_URL = privateUrl;
  assert.deepEqual(await d.check(), { storage: 'ok', sender: 'ok', courseReady: true });
  const call = d.calls[0];
  assert.equal(call.url, privateUrl);
  assert.equal(call.redirect, 'error');
  assert.equal(call.headers['X-Auth-Token'], 'mock-agency');
  assert.equal(call.headers.Authorization, undefined);
  assert.ok(!call.body.includes('mock-agency'));
  const envelope = JSON.parse(call.body);
  assert.equal(envelope.path, '/dispatch');
  assert.equal(envelope.headers.Authorization, 'Bearer ' + d.config.LIVE_DISPATCH_SECRET);
  assert.deepEqual(JSON.parse(envelope.body), {});
  for (const [outer, code] of [[401, 'dispatch_unauthorized'], [403, 'dispatch_forbidden']]) {
    const denied = deployment();
    denied.config.LIVE_DISPATCH_URL = privateUrl;
    denied.context.outer = outer;
    await assert.rejects(denied.check(), new RegExp('invocation HTTP ' + outer));
    assert.deepEqual(await denied.register(), [503, code]);
  }
  d.context.inner = { statusCode: 403, body: '{"code":"forbidden"}' };
  await assert.rejects(d.check(), /sender check HTTP 403/);
  assert.deepEqual(await d.register(), [503, 'dispatch_secret_mismatch']);
  d.context.getToken = () => '';
  await assert.rejects(d.check(), /missing FunctionGraph execution token/);
});

test('known denied enrollment can retry after one minute, ambiguous failures keep normal cooldown', async () => {
  for (const notSent of [true, false]) {
    const db = memory(null);
    let calls = 0;
    const send = async () => {
      if (++calls === 1) throw Object.assign(new Error('denied'), { notSent });
    };
    const attempt = t => enroll(db, 'install', { action: 'enroll', token }, t, 'fixture'.repeat(5), send);
    await assert.rejects(attempt(start), /denied/);
    await attempt(start + minute - 1);
    assert.equal(calls, 1);
    await attempt(start + minute);
    assert.equal(calls, notSent ? 2 : 1);
  }
});

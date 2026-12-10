'use strict';

const crypto = require('crypto');
const DAY = 86400000;
const LEASE = 30000;
const CHALLENGE_INTERVAL = 31 * 60000;
const PHASES = ['upcoming', 'ongoing', 'stopped'];

function latestPlan(text) {
  try { return JSON.parse(text); }
  catch (_) { return JSON.parse(text.trimEnd().split('\n').pop()); }
}

function desired(job, now) {
  if (typeof job.enabled !== 'boolean' || !Number.isSafeInteger(job.start) ||
      !Number.isSafeInteger(job.end) || job.end <= job.start ||
      !Number.isInteger(job.leadMinutes) || job.leadMinutes < 1 || job.leadMinutes > 120) {
    throw new Error('invalid reservation');
  }
  if (!job.enabled || now >= job.end) return 'stopped';
  if (now < job.start - job.leadMinutes * 60000) return null;
  return now < job.start ? 'upcoming' : 'ongoing';
}

// Private reservation objects are retained on cancellation with enabled=false so a visible card can be stopped.
async function reconcile(store, key, dispatch, clock = Date.now) {
  const job = latestPlan(await store.read(key));
  const phase = desired(job, clock());
  if (phase === null) return;
  const journal = key.replace(/^plans\//, 'receipts/');
  const log = await store.read(journal, true);
  const rows = log.trimEnd().split('\n').filter(Boolean).map(row => JSON.parse(row));
  const accepted = rows.filter(row => row.accepted).pop();
  if (accepted && PHASES.indexOf(accepted.phase) >= PHASES.indexOf(phase)) return;
  const last = rows[rows.length - 1];
  if (last && !last.accepted && last.until > clock()) return;
  // A timed-out create may have reached the handset even when its response was lost.
  if (phase === 'stopped' && !rows.length) return;
  const action = phase === 'stopped' ? 'stop' : (accepted ? 'update' : 'create');
  const claim = JSON.stringify({ phase, until: clock() + LEASE }) + '\n';
  const offset = Buffer.byteLength(log);
  if (!await store.append(journal, offset, claim)) return;
  const latest = latestPlan(await store.read(key));
  if (desired(latest, clock()) !== phase) return;
  await dispatch({ ...latest, action });
  if (!await store.append(journal, offset + Buffer.byteLength(claim),
    JSON.stringify({ phase, accepted: true }) + '\n')) throw new Error('dispatch receipt conflict');
}

function obsStore(context, config) {
  const ObsClient = require('esdk-obs-nodejs');
  const obs = new ObsClient({
    access_key_id: context.getSecurityAccessKey(), secret_access_key: context.getSecuritySecretKey(),
    security_token: context.getSecurityToken(), server: config.endpoint, timeout: 10
  });
  async function request(method, options, allowed = []) {
    const res = await obs[method]({ Bucket: config.bucket, ...options });
    const status = res.CommonMsg.Status;
    if (allowed.includes(status)) return { status };
    if (status < 200 || status >= 300) throw new Error('OBS ' + method + ' ' + status);
    return res.InterfaceResult;
  }
  return {
    async *keys(prefix) {
      let marker;
      do {
        const result = await request('listObjects', { Prefix: prefix, Marker: marker, MaxKeys: 500 });
        const entries = result.Contents || [];
        for (const entry of entries) {
          if (/^plans\/\d{4}-\d{2}-\d{2}\/[A-Za-z0-9_-]{8,128}\/\d{1,10}\.json$/.test(entry.Key)) yield entry.Key;
        }
        if (String(result.IsTruncated) !== 'true') return;
        const next = result.NextMarker || (entries.length && entries[entries.length - 1].Key);
        if (!next || next === marker) throw new Error('invalid OBS page');
        marker = next;
      } while (marker);
    },
    async read(key, optional = false) {
      const result = await request('getObject', { Key: key }, optional ? [404] : []);
      return result.status === 404 ? '' : Buffer.from(result.Content).toString('utf8');
    },
    async append(key, position, line) {
      const result = await request('appendObject', { Key: key, Position: position, Body: line }, [409]);
      return result.status !== 409;
    },
    close() { obs.close(); }
  };
}

async function callSender(context, url, secret, job) {
  const target = new URL(url);
  if (target.protocol !== 'https:') throw new Error('HTTPS sender required');
  const headers = { 'Content-Type': 'application/json', Authorization: 'Bearer ' + secret };
  const body = JSON.stringify(job);
  const options = { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000) };
  if (target.hostname !== 'functiongraph.cn-north-4.myhuaweicloud.com') {
    const res = await fetch(target, { ...options, headers, body });
    return { status: res.status, data: await res.json() };
  }
  const path = /^\/v2\/([0-9a-f]{32})\/fgs\/functions\/urn:fss:cn-north-4:\1:function:default:hitanext:latest\/invocations$/;
  if (!path.test(decodeURIComponent(target.pathname)) || target.port || target.search || target.username || target.password) {
    throw new Error('invalid FunctionGraph sender URL');
  }
  const token = context.getToken();
  if (!token) throw new Error('missing FunctionGraph execution token');
  const res = await fetch(target, { ...options,
    headers: { 'Content-Type': 'application/json', 'X-Auth-Token': token },
    body: JSON.stringify({ httpMethod: 'POST', path: '/dispatch', headers, body, isBase64Encoded: false })
  });
  if (!res.ok) throw new Error('FunctionGraph invocation HTTP ' + res.status);
  const reply = await res.json();
  if (typeof reply.body !== 'string' || !Number.isInteger(reply.statusCode)) throw new Error('invalid sender response');
  return { status: reply.statusCode, data: JSON.parse(reply.isBase64Encoded ?
    Buffer.from(reply.body, 'base64').toString('utf8') : reply.body) };
}

async function handler(event, context) {
  const check = event && event.trigger_type === 'HITA_CONFIG_CHECK';
  if (!event || (!check && event.trigger_type !== 'TIMER')) throw new Error('timer event required');
  const value = name => context.getUserData(name) || process.env[name];
  const bucket = value('LIVE_PLAN_BUCKET');
  const endpoint = value('LIVE_OBS_ENDPOINT');
  const url = value('LIVE_DISPATCH_URL');
  const secret = value('LIVE_DISPATCH_SECRET');
  if (!bucket || !endpoint || !url || !secret || secret.length < 32 ||
      new URL(url).protocol !== 'https:' || new URL(endpoint).protocol !== 'https:') {
    throw new Error('timer configuration incomplete');
  }
  const store = obsStore(context, { bucket, endpoint });
  let failures = 0;
  const now = Date.now();
  async function dispatch(job) {
    const token = job.device ? (await binding(store, job.device)).token : job.token;
    if (!token) throw new Error('device enrollment missing');
    const result = await callSender(context, url, secret, { ...job, token });
    if (result.status !== 200 || result.data.accepted !== true) throw new Error('dispatch rejected');
  }
  try {
    if (check) {
      // Check the execution agency and the sender's Bearer check without supplying a Push Token.
      await store.keys('plans/' + new Date(now).toISOString().slice(0, 10) + '/').next();
      const result = await callSender(context, url, secret, {});
      if (result.status !== 400 || result.data.code !== 'invalid_job') throw new Error('sender check HTTP ' + result.status);
      return { storage: 'ok', sender: 'ok' };
    }
    for (const delta of [0, -DAY, DAY]) {
      const date = new Date(now + delta).toISOString().slice(0, 10);
      let batch = [];
      for await (const key of store.keys('plans/' + date + '/')) {
        batch.push(reconcile(store, key, dispatch).catch(() => { failures++; }));
        if (batch.length >= 8) { await Promise.all(batch); batch = []; }
      }
      await Promise.all(batch);
    }
  } finally { store.close(); }
  if (failures) throw new Error('failed reservations: ' + failures);
  return { ok: true };
}

function httpError(status, message) {
  return Object.assign(new Error(message), { status });
}

function deviceId(authorization) {
  const match = /^Bearer ([a-f0-9]{64})$/.exec(authorization || '');
  if (!match) throw httpError(403, 'forbidden');
  return crypto.createHash('sha256').update(match[1]).digest('hex');
}

async function binding(store, device) {
  const current = await store.read('bindings/' + device + '.json', true);
  if (current) return latestPlan(current);
  const enrollment = await store.read('devices/' + device + '.json', true);
  return enrollment ? JSON.parse(enrollment) : {};
}

// The public response never contains the proof. Only the installation receiving the Push Kit
// challenge can bind this token. A different installation's bearer produces a different proof.
async function enroll(store, device, data, now, secret, send) {
  if (typeof data.token !== 'string' || !/^[^\s\x00-\x1f\x7f{}]{1,1024}$/.test(data.token)) {
    throw httpError(400, 'invalid_token');
  }
  if (!secret || secret.length < 32) throw httpError(503, 'enrollment_unconfigured');
  if ((await binding(store, device)).token === data.token) return 'registered';
  function proof(at) {
    return crypto.createHmac('sha256', secret).update(JSON.stringify(['bind', device, data.token, at])).digest('hex');
  }
  if (data.action === 'confirm') {
    if (!Number.isSafeInteger(data.issuedAt) || data.issuedAt > now || data.issuedAt < now - 600000 ||
        typeof data.proof !== 'string' || !/^[a-f0-9]{64}$/.test(data.proof) ||
        !crypto.timingSafeEqual(Buffer.from(data.proof), Buffer.from(proof(data.issuedAt)))) {
      throw httpError(403, 'invalid_proof');
    }
    const key = 'bindings/' + device + '.json';
    const old = await store.read(key, true);
    if (old && latestPlan(old).issuedAt >= data.issuedAt) throw httpError(409, 'superseded');
    if (!await store.append(key, Buffer.byteLength(old), JSON.stringify({
      token: data.token, issuedAt: data.issuedAt
    }) + '\n')) throw httpError(409, 'retry_binding');
    return 'registered';
  }
  const digest = crypto.createHash('sha256').update(data.token).digest('hex');
  // One journal per token keeps the cooldown across UTC midnight and across concurrent installs.
  const key = 'challenges/' + digest + '.json';
  const log = await store.read(key, true);
  if (log && now - latestPlan(log).at < CHALLENGE_INTERVAL) return 'awaiting_device';
  if (await store.append(key, Buffer.byteLength(log), JSON.stringify({ at: now }) + '\n')) {
    await send({ action: 'verify-installation', token: data.token, proof: proof(now), issuedAt: now });
  }
  return 'awaiting_device';
}

async function writePlan(store, authorization, data, now) {
  const device = deviceId(authorization);
  const { token } = await binding(store, device);
  if (!token && data && data.enabled === false) return;
  if (typeof token !== 'string' || !token) throw httpError(403, 'forbidden');
  if (!data || typeof data !== 'object' || !Number.isInteger(data.activityId) ||
      data.activityId < 1 || data.activityId > 2147483647 || !['course', 'exam'].includes(data.kind) ||
      !Number.isSafeInteger(data.start) || data.start < now - DAY || data.start > now + 365 * DAY ||
      !Number.isSafeInteger(data.end) || data.end <= data.start || data.end - data.start > 8 * 3600000 ||
      !Number.isInteger(data.leadMinutes) || data.leadMinutes < 1 || data.leadMinutes > 120 ||
      typeof data.enabled !== 'boolean' ||
      ![data.name, data.place].every(v => typeof v === 'string' && v.trim() && !/[\u0000-\u001f\u007f{}]/.test(v)) ||
      data.name.length > 100 || data.place.length > 120) throw httpError(400, 'invalid_reservation');
  const job = { activityId: data.activityId, kind: data.kind, start: data.start, end: data.end,
    leadMinutes: data.leadMinutes, name: data.name, place: data.place, enabled: data.enabled, device };
  const date = new Date(job.start).toISOString().slice(0, 10);
  const key = 'plans/' + date + '/' + device + '/' + job.activityId + '.json';
  for (let attempt = 0; attempt < 3; attempt++) {
    const old = await store.read(key, true);
    if (old) {
      const previous = latestPlan(old);
      if (previous.enabled === false) {
        if (job.enabled) throw httpError(409, 'reservation_cancelled');
        return;
      }
      if (['start', 'end', 'kind', 'name', 'place', 'leadMinutes'].some(field => previous[field] !== job[field])) {
        throw httpError(409, 'use_new_activity_id');
      }
      if (job.enabled && previous.device === device) return;
    }
    const line = (old && !old.endsWith('\n') ? '\n' : '') + JSON.stringify(job) + '\n';
    if (await store.append(key, Buffer.byteLength(old), line)) return;
  }
  throw httpError(409, 'retry_reservation');
}

// Separate APIG event entry point. The phone cannot select the destination token or invoke the timer.
async function sync(event, context) {
  function reply(statusCode, code) {
    return { statusCode, isBase64Encoded: false,
      headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
      body: JSON.stringify({ code }) };
  }
  if (!event || event.httpMethod !== 'POST') return reply(405, 'post_required');
  if (typeof event.body !== 'string' || event.body.length > 11000) return reply(400, 'invalid_body');
  let data;
  try {
    const text = event.isBase64Encoded ? Buffer.from(event.body, 'base64').toString('utf8') : event.body;
    data = JSON.parse(text);
  } catch (_) { return reply(400, 'invalid_json'); }
  const endpoint = context.getUserData('LIVE_OBS_ENDPOINT') || process.env.LIVE_OBS_ENDPOINT;
  const bucket = context.getUserData('LIVE_PLAN_BUCKET') || process.env.LIVE_PLAN_BUCKET;
  if (!endpoint || !bucket || new URL(endpoint).protocol !== 'https:') return reply(503, 'storage_unconfigured');
  const store = obsStore(context, { endpoint, bucket });
  try {
    const headers = event.headers || {};
    const auth = headers.authorization || headers.Authorization;
    if (data && (data.action === 'enroll' || data.action === 'confirm')) {
      const secret = context.getUserData('LIVE_DISPATCH_SECRET') || process.env.LIVE_DISPATCH_SECRET;
      const url = context.getUserData('LIVE_DISPATCH_URL') || process.env.LIVE_DISPATCH_URL;
      const code = await enroll(store, deviceId(auth), data, Date.now(), secret, async job => {
        if (!url || new URL(url).protocol !== 'https:') throw httpError(503, 'dispatch_unconfigured');
        const result = await callSender(context, url, secret, job);
        if (result.status !== 200 || result.data.accepted !== true) throw httpError(503, 'dispatch_unavailable');
      });
      return reply(code === 'registered' ? 200 : 202, code);
    }
    if (data && data.enabled === true && ['course', 'exam'].includes(data.kind)) {
      const flag = data.kind === 'course' ? 'LIVE_COURSE_READY' : 'LIVE_EXAM_READY';
      if ((context.getUserData(flag) || process.env[flag]) !== 'true') return reply(422, 'scene_unavailable');
    }
    await writePlan(store, auth, data, Date.now());
    return reply(200, 'saved');
  } catch (error) {
    return reply(error.status || 503, error.status ? error.message : 'storage_unavailable');
  } finally { store.close(); }
}

module.exports = { handler, sync, reconcile, writePlan, enroll };

'use strict';

const crypto = require('crypto');
const DAY = 86400000;
const LEASE = 30000;
const AFTER_START = 5 * 60000;
// A delayed timer can still remove the stale card after an outage. Live View Kit
// clears an inactive live view after four hours without an update.
const STOP_GRACE = 4 * 3600000;
const CHALLENGE_INTERVAL = 31 * 60000;
const PHASES = ['upcoming', 'ongoing', 'stopped'];

// Never persist a provider's raw message, job, request headers or push token.
function receiptCode(value) {
  if (typeof value === 'string' && /^push_[0-9]{8}$/.test(value)) return value;
  return ['dispatch_token_missing', 'dispatch_unauthorized', 'dispatch_forbidden', 'dispatch_unavailable',
    'invalid_job', 'forbidden', 'body_too_large', 'outside_phase', 'schedule_status_unconfigured',
    'push_credentials_missing', 'push_invalid_response', 'push_connection_failed', 'push_timeout',
    'device_unavailable', 'internal_error'].includes(value) ? value : 'delivery_unknown';
}

function latestPlan(text) {
  try { return JSON.parse(text); }
  catch (_) { return JSON.parse(text.trimEnd().split('\n').pop()); }
}

function closesAt(job) {
  return Math.min(job.end, job.start + AFTER_START);
}

function desired(job, now) {
  if (typeof job.enabled !== 'boolean' || !Number.isSafeInteger(job.start) ||
      !Number.isSafeInteger(job.end) || job.end <= job.start ||
      !Number.isInteger(job.leadMinutes) || job.leadMinutes < 1 || job.leadMinutes > 120) {
    throw new Error('invalid reservation');
  }
  if (!job.enabled || now >= closesAt(job)) return 'stopped';
  if (now < job.start - job.leadMinutes * 60000) return null;
  return now < job.start ? 'upcoming' : 'ongoing';
}

// Private reservation objects are retained on cancellation with enabled=false so a visible card can be stopped.
async function reconcile(store, key, dispatch, clock = Date.now, ready = true) {
  const job = latestPlan(await store.read(key));
  if (job.kind !== 'course') return;
  const now = clock();
  const phase = ready ? desired(job, now) : 'stopped';
  if (phase === null || now >= closesAt(job) + STOP_GRACE) return;
  if (phase !== 'stopped' && (phase === 'upcoming' ? job.start : closesAt(job)) - now < 1000) return;
  const journal = key.replace(/^plans\//, 'receipts/');
  const log = await store.read(journal, true);
  const rows = log.trimEnd().split('\n').filter(Boolean).map(row => JSON.parse(row));
  // A response or receipt may be lost after Push Kit accepts a request. Never repeat
  // a possibly delivered create. A later stage can only advance the same activityId.
  const attempted = new Set();
  const accepted = new Set();
  for (const row of rows) {
    if (!PHASES.includes(row.phase)) throw new Error('invalid receipt');
    if (row.accepted) accepted.add(row.phase);
    else if (row.rejected) attempted.delete(row.phase);
    else if (row.until) attempted.add(row.phase);
  }
  const prior = PHASES.filter(p => accepted.has(p) || attempted.has(p));
  // Only a stop can be safely retried after an ambiguous transport failure
  // or a lost receipt. Never retry an accepted stop or revive the activity.
  const retryStop = phase === 'stopped' && attempted.has('stopped') && !accepted.has('stopped') &&
    rows.filter(row => row.phase === 'stopped' && row.until && !row.code).length < 3;
  if (!retryStop && prior.some(p => PHASES.indexOf(p) >= PHASES.indexOf(phase))) return;
  const last = rows[rows.length - 1];
  if (last && last.until > clock()) return;
  if (last?.phase === phase && last.retryAt > clock()) return;
  if (phase === 'stopped' && !prior.length) return;
  const action = phase === 'stopped' ? 'stop' : (prior.length ? 'update' : 'create');
  const until = clock() + LEASE;
  const claim = JSON.stringify({ phase, until }) + '\n';
  const offset = Buffer.byteLength(log);
  if (!await store.append(journal, offset, claim)) return;
  async function finish(result) {
    if (!await store.append(journal, offset + Buffer.byteLength(claim),
      JSON.stringify({ phase, ...result }) + '\n')) throw new Error('dispatch receipt conflict');
  }
  let started = false;
  let requestId;
  try {
    const latest = latestPlan(await store.read(key));
    if (clock() >= until || latest.kind !== 'course' || (ready && desired(latest, clock()) !== phase)) {
      return finish({ rejected: true });
    }
    started = true;
    requestId = await dispatch({ ...latest, action, phase });
  } catch (error) {
    // A definite rejection is safe to retry. A transport timeout is ambiguous.
    const code = receiptCode(error?.dispatchCode);
    if (!started || error.notSent === true) {
      const retries = rows.filter(row => row.phase === phase && row.retryAt).length;
      const delay = Math.min(300000, 30000 * 2 ** Math.min(retries, 4));
      await finish({ rejected: true, retryAt: clock() + delay, code });
    } else {
      await finish({ code, until });
    }
    throw error;
  }
  const acceptedReceipt = { accepted: true };
  if (typeof requestId === 'string' && /^[A-Za-z0-9_-]{8,64}$/.test(requestId) && requestId !== job.token) {
    acceptedReceipt.requestId = requestId;
  }
  await finish(acceptedReceipt);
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

const FG_HOST = 'functiongraph.cn-north-4.myhuaweicloud.com';

function dispatchFailure(code, description, notSent = true) {
  return Object.assign(new Error(description), { dispatchCode: code, notSent });
}

// FunctionGraph's documented Node.js context does not provide the running
// function's region/URN. Require an operator-selected endpoint, never an event field.
function senderTarget(url) {
  const invalid = () => dispatchFailure('dispatch_unconfigured', 'missing or invalid LIVE_DISPATCH_URL');
  let target;
  try { target = new URL(url); } catch (_) { throw invalid(); }
  if (target.protocol !== 'https:' || target.username || target.password || target.hash) throw invalid();
  if (target.hostname === FG_HOST) {
    const path = /^\/v2\/([0-9a-f]{32})\/fgs\/functions\/urn:fss:cn-north-4:\1:function:default:hitanext:latest\/invocations$/;
    let decoded;
    try { decoded = decodeURIComponent(target.pathname); } catch (_) { throw invalid(); }
    if (!path.test(decoded) || target.port || target.search) throw invalid();
  } else if (target.hostname.startsWith('functiongraph.')) {
    throw invalid();
  }
  return target;
}

async function callSender(context, url, secret, job) {
  const target = senderTarget(url);
  const headers = { 'Content-Type': 'application/json', Authorization: 'Bearer ' + secret };
  const body = JSON.stringify(job);
  const options = { method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000) };
  if (target.hostname !== FG_HOST) {
    const res = await fetch(target, { ...options, headers, body });
    return { status: res.status, data: await res.json() };
  }
  let token;
  try { token = context.getToken(); } catch (_) {}
  if (typeof token !== 'string' || !token.trim()) {
    throw dispatchFailure('dispatch_token_missing', 'missing FunctionGraph execution token');
  }
  const res = await fetch(target, { ...options,
    headers: { 'Content-Type': 'application/json', 'X-Auth-Token': token },
    body: JSON.stringify({ httpMethod: 'POST', path: '/dispatch', headers, body, isBase64Encoded: false })
  });
  if (!res.ok) {
    const code = res.status === 403 ? 'dispatch_forbidden' :
      res.status === 401 ? 'dispatch_unauthorized' : 'dispatch_unavailable';
    throw dispatchFailure(code, 'FunctionGraph invocation HTTP ' + res.status, [401, 403, 404].includes(res.status));
  }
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
  senderTarget(url);
  if (!bucket || !endpoint || !secret || secret.length < 32 || new URL(endpoint).protocol !== 'https:') {
    throw new Error('timer configuration incomplete');
  }
  const store = obsStore(context, { bucket, endpoint });
  let failures = 0;
  const now = Date.now();
  const ready = value('LIVE_COURSE_READY') === 'true';
  async function dispatch(job) {
    let token;
    try {
      token = job.device ? (await binding(store, job.device)).token : job.token;
      if (!token) throw new Error('device enrollment missing');
    } catch (error) {
      throw dispatchFailure('device_unavailable', 'device enrollment unavailable');
    }
    const result = await callSender(context, url, secret, { ...job, token });
    if (result.status !== 200 || result.data.accepted !== true) {
      // Only authenticated sender validation failures are known to precede Push.
      const notSent = ['invalid_job', 'forbidden', 'body_too_large', 'outside_phase',
        'schedule_status_unconfigured', 'push_credentials_missing'].includes(result.data?.code);
      throw dispatchFailure(receiptCode(result.data?.code), 'dispatch rejected', notSent);
    }
    if (result.data.requestId !== token) return result.data.requestId;
  }
  try {
    if (check) {
      // Check the execution agency and the sender's Bearer check without supplying a Push Token.
      await store.keys('plans/' + new Date(now).toISOString().slice(0, 10) + '/').next();
      const result = await callSender(context, url, secret, {});
      if (result.status !== 400 || result.data.code !== 'invalid_job') throw new Error('sender check HTTP ' + result.status);
      return { storage: 'ok', sender: 'ok', courseReady: ready };
    }
    for (const delta of [0, -DAY, DAY]) {
      // Plans use the UTC start date. Reminders end within 5 min of the start.
      const utcTime = now % DAY;
      if ((delta < 0 && utcTime >= AFTER_START + STOP_GRACE) ||
          (delta > 0 && utcTime < DAY - 120 * 60000)) continue;
      const date = new Date(now + delta).toISOString().slice(0, 10);
      let batch = [];
      for await (const key of store.keys('plans/' + date + '/')) {
        batch.push(reconcile(store, key, dispatch, Date.now, ready).catch(() => { failures++; }));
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
  if (log) {
    const last = latestPlan(log);
    if (now - last.at < (last.notSent ? 60000 : CHALLENGE_INTERVAL)) return 'awaiting_device';
  }
  const claim = JSON.stringify({ at: now }) + '\n';
  if (await store.append(key, Buffer.byteLength(log), claim)) {
    try {
      await send({ action: 'verify-installation', token: data.token, proof: proof(now), issuedAt: now });
    } catch (error) {
      // An IAM denial cannot have reached Push Kit. Retry after one minute;
      // preserve the normal per-token cooldown on ambiguous transport failures.
      if (error.notSent === true) {
        await store.append(key, Buffer.byteLength(log + claim), JSON.stringify({ at: now, notSent: true }) + '\n');
      }
      throw error;
    }
  }
  return 'awaiting_device';
}

async function writePlan(store, authorization, data, now) {
  const device = deviceId(authorization);
  const { token } = await binding(store, device);
  if (!token && data && data.enabled === false) return;
  if (typeof token !== 'string' || !token) throw httpError(403, 'forbidden');
  if (!data || typeof data !== 'object' || !Number.isInteger(data.activityId) ||
      data.activityId < 1 || data.activityId > 2147483647 ||
      !(data.kind === 'course' || (data.kind === 'exam' && data.enabled === false)) ||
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
      const device = deviceId(auth);
      if (data.action === 'enroll') senderTarget(url);
      const code = await enroll(store, device, data, Date.now(), secret, async job => {
        let result;
        try { result = await callSender(context, url, secret, job); }
        catch (error) {
          if (error.dispatchCode) throw error;
          throw dispatchFailure('dispatch_unavailable', 'sender unavailable', false);
        }
        if (result.status === 403 && result.data?.code === 'forbidden') {
          throw dispatchFailure('dispatch_secret_mismatch', 'sender check HTTP 403');
        }
        if (result.status !== 200 || result.data?.accepted !== true) throw httpError(503, 'dispatch_unavailable');
      });
      return reply(code === 'registered' ? 200 : 202, code);
    }
    if (data && data.enabled === true && (data.kind !== 'course' ||
        (context.getUserData('LIVE_COURSE_READY') || process.env.LIVE_COURSE_READY) !== 'true')) {
      return reply(422, 'scene_unavailable');
    }
    await writePlan(store, auth, data, Date.now());
    return reply(200, 'saved');
  } catch (error) {
    if (error.dispatchCode) return reply(503, error.dispatchCode);
    return reply(error.status || 503, error.status ? error.message : 'storage_unavailable');
  } finally { store.close(); }
}

module.exports = { handler, sync, reconcile, writePlan, enroll };

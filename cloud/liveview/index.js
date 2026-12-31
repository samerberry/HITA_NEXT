'use strict';

const http = require('http');
const https = require('https');
const crypto = require('crypto');

const PROJECT = '101653523865203482';
const AUDIENCE = 'https://oauth-login.cloud.huawei.com/oauth2/v3/token';
const MAX_BODY = 8192;
// Dispatch and timer run in separate FunctionGraph archives. Both enforce this
// deadline so a delayed invocation cannot publish an expired class reminder.
const AFTER_START = 5 * 60000;
const STOP_GRACE = 4 * 3600000;

function failure(status, code) {
  return Object.assign(new Error(code), { status, code });
}

function encode(buffer) {
  return Buffer.from(buffer).toString('base64').replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}

function sign(env, now) {
  if (!env.PUSH_KEY_ID || !env.PUSH_SUB_ACCOUNT || !env.PUSH_PRIVATE_KEY ||
      env.PUSH_PROJECT_ID !== PROJECT) throw failure(503, 'push_credentials_missing');
  const issued = Math.floor(now / 1000);
  const header = { alg: 'PS256', typ: 'JWT', kid: env.PUSH_KEY_ID };
  const claims = { iss: env.PUSH_SUB_ACCOUNT, aud: AUDIENCE, iat: issued, exp: issued + 3600 };
  const input = encode(JSON.stringify(header)) + '.' + encode(JSON.stringify(claims));
  const signature = crypto.sign('sha256', Buffer.from(input), {
    key: env.PUSH_PRIVATE_KEY.replace(/\\n/g, '\n'),
    padding: crypto.constants.RSA_PKCS1_PSS_PADDING,
    saltLength: 32
  });
  return input + '.' + encode(signature);
}

function shortText(value, limit) {
  return typeof value === 'string' && value.trim().length > 0 &&
    value.length <= limit && !/[\u0000-\u001f\u007f{}]/.test(value);
}

function clockTime(instant) {
  return new Date(instant + 8 * 3600000).toISOString().slice(11, 16);
}

function courseRoom(place) {
  // Leave room for the start time. Keep the room number at the end of long addresses.
  const room = place.replace(/\s+/g, '')
    .replace(/^(?:哈尔滨工业大学)?(?:[（(]?(?:哈尔滨|威海|深圳|本部|一|二)校区[）)]?|[（(](?:深圳|威海|本部)[）)])[·,，-]*/, '');
  return Array.from(room || '地点待定').slice(-8).join('');
}

function courseStatus(env, testMessage, before) {
  const upcoming = env.PUSH_COURSE_UPCOMING_STATUS;
  const ongoing = env.PUSH_COURSE_ONGOING_STATUS;
  // Only the previously tested course template can use plain titles during debugging.
  // Remote creation and update in production need the approved pair and {{status}}.
  if (testMessage && !upcoming && !ongoing) return undefined;
  if (![upcoming, ongoing].every(value => shortText(value, 100) && value.trim() === value)) {
    throw failure(503, 'schedule_status_unconfigured');
  }
  return before ? upcoming : ongoing;
}

// The scheduler supplies a distinct activityId for each occurrence and reuses it for all three phases.
function buildMessage(job, now, env) {
  if (!job || !shortText(job.token, 1024) || /\s/.test(job.token) || job.kind !== 'course' ||
      !Number.isInteger(job.activityId) || job.activityId < 1 || job.activityId > 2147483647 ||
      !['create', 'update', 'stop'].includes(job.action) ||
      !Number.isSafeInteger(job.start) || !Number.isSafeInteger(job.end) || job.start < 0 ||
      job.end <= job.start || job.end > 4102444800000 || job.end - job.start > 8 * 3600000 ||
      !Number.isInteger(job.leadMinutes) || job.leadMinutes < 1 || job.leadMinutes > 120 ||
      !shortText(job.name, 100) || !shortText(job.place, 120)) throw failure(400, 'invalid_job');
  const open = job.start - job.leadMinutes * 60000;
  const close = Math.min(job.start + AFTER_START, job.end);
  const before = now < job.start;
  const stop = job.action === 'stop';
  const phase = stop ? 'stopped' : before ? 'upcoming' : 'ongoing';
  if ((job.phase !== undefined && job.phase !== phase) ||
      (!stop && (job.enabled === false || now < open || now >= close || (job.action === 'update' && before)))) {
    throw failure(409, 'outside_phase');
  }
  const operation = stop ? 2 : (job.action === 'create' ? 0 : 1);
  const payload = { activityId: job.activityId, operation, event: 'SCHEDULE', mute: true };
  const testMessage = env.PUSH_TEST_MESSAGE !== 'false';
  const appearance = { icon: 'course_live_icon.png', bgColor: '#FF303030' };
  const clickAction = { actionType: 0 };
  let ttl;
  if (stop) {
    payload.version = 2;
    payload.activityData = {
      notificationData: { type: -1, clickAction, keepTime: 0 },
      capsuleData: { type: 1, status: -1, ...appearance }
    };
    // Allow an offline phone to receive the stop until the idle view is cleared.
    ttl = Math.floor(Math.min(STOP_GRACE, close + STOP_GRACE - now) / 1000);
  } else {
    const phaseStatus = courseStatus(env, testMessage, before);
    const stage = phaseStatus ? '{{status}}' : (before ? '即将上课' : '上课中');
    const room = courseRoom(job.place);
    const capsule = { type: before ? 2 : 1, status: 1, ...appearance,
      isContentDisplayed: true, content: room };
    if (before) capsule.capsuleTimer = { time: job.start - now, countDown: true, pause: false };
    else capsule.title = '上课中';
    if (operation === 0) capsule.remind = 'EXPAND';
    if (phaseStatus) payload.status = phaseStatus;
    payload.version = before ? 0 : 1;
    payload.activityData = {
      notificationData: { type: -1, contentTitle: stage + ' · ' + job.name,
        contentText: [{ text: before ? room + ' · ' + clockTime(job.start) + ' 上课' : room }],
        extend: { type: 3, image: 'course_live_picture.png' }, clickAction, keepTime: 0 },
      capsuleData: capsule
    };
    ttl = Math.min(60, Math.floor(((before ? job.start : close) - now) / 1000));
  }
  if (ttl < 1) throw failure(409, 'outside_phase');
  return { payload, target: { token: [job.token] }, pushOptions: { ttl, testMessage } };
}

function postToHuawei(message, jwt, pushType = '7') {
  const body = Buffer.from(JSON.stringify(message));
  return new Promise((resolve, reject) => {
    const request = https.request({
      hostname: 'push-api.cloud.huawei.com', path: '/v3/' + PROJECT + '/messages:send', method: 'POST',
      headers: { 'Content-Type': 'application/json', 'Content-Length': body.length,
        Authorization: 'Bearer ' + jwt, 'push-type': pushType }
    }, response => {
      let text = '';
      response.setEncoding('utf8');
      response.on('error', () => reject(failure(502, 'push_connection_failed')));
      response.on('data', chunk => {
        text += chunk;
        if (text.length > 32768) request.destroy(failure(502, 'push_invalid_response'));
      });
      response.on('end', () => {
        let result;
        try { result = JSON.parse(text); } catch (_) { return reject(failure(502, 'push_invalid_response')); }
        if (response.statusCode === 200 && result && String(result.code) === '80000000') {
          // Only successful test live views can be traced in AGC. Never forward a raw response.
          const id = result.requestId;
          const traceable = pushType === '7' && message.pushOptions.testMessage === true &&
            typeof id === 'string' && /^[A-Za-z0-9_-]{8,64}$/.test(id) && !message.target.token.includes(id);
          return resolve(traceable ? id : undefined);
        }
        const code = result && /^\d{8}$/.test(String(result.code)) ? result.code : 'invalid_response';
        reject(failure(502, 'push_' + code));
      });
    });
    const timeout = setTimeout(() => request.destroy(failure(504, 'push_timeout')), 8000);
    request.on('error', err => reject(err.status ? err : failure(502, 'push_connection_failed')));
    request.on('close', () => clearTimeout(timeout));
    request.end(body);
  });
}

function authorized(header, secret) {
  if (typeof secret !== 'string' || secret.length < 32 || typeof header !== 'string') return false;
  const actual = Buffer.from(header);
  const expected = Buffer.from('Bearer ' + secret);
  return actual.length === expected.length && crypto.timingSafeEqual(actual, expected);
}

function readJob(request) {
  return new Promise((resolve, reject) => {
    let length = 0;
    const chunks = [];
    request.on('data', chunk => {
      length += chunk.length;
      if (length > MAX_BODY) reject(failure(413, 'body_too_large'));
      else chunks.push(chunk);
    });
    request.on('error', () => reject(failure(400, 'invalid_request')));
    request.on('end', () => {
      try { resolve(JSON.parse(Buffer.concat(chunks).toString('utf8'))); }
      catch (_) { reject(failure(400, 'invalid_json')); }
    });
  });
}

async function route(method, path, authorization, read, env) {
  const reply = (statusCode, data) => ({
    statusCode, isBase64Encoded: false, body: JSON.stringify(data),
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' }
  });
  if (method === 'GET' && path === '/health') return reply(200, { service: 'hita-liveview' });
  if (method !== 'POST' || path !== '/dispatch') return reply(404, { code: 'not_found' });
  if (!authorized(authorization, env.LIVE_DISPATCH_SECRET)) return reply(403, { code: 'forbidden' });
  try {
    const job = await read();
    const now = Date.now();
    if (job && job.action === 'verify-installation') {
      if (!shortText(job.token, 1024) || /\s/.test(job.token) || typeof job.proof !== 'string' ||
          !/^[a-f0-9]{64}$/.test(job.proof) || !Number.isSafeInteger(job.issuedAt) ||
          job.issuedAt > now || now - job.issuedAt > 599000) {
        throw failure(400, 'invalid_challenge');
      }
      const extraData = JSON.stringify({ type: 'hita-enrollment', proof: job.proof, issuedAt: job.issuedAt });
      await postToHuawei({ payload: { extraData }, target: { token: [job.token] },
        pushOptions: { ttl: Math.floor((job.issuedAt + 600000 - now) / 1000),
          testMessage: env.PUSH_TEST_MESSAGE !== 'false' } }, sign(env, now), '6');
    } else {
      const message = buildMessage(job, now, env);
      const requestId = await postToHuawei(message, sign(env, now));
      return reply(200, { accepted: true, requestId });
    }
    return reply(200, { accepted: true });
  } catch (error) {
    return reply(error.status || 500, { code: error.status ? error.code : 'internal_error' });
  }
}

function server(env) {
  return http.createServer(async (request, response) => {
    const result = await route(request.method, request.url, request.headers.authorization, () => readJob(request), env);
    response.writeHead(result.statusCode, result.headers);
    response.end(result.body);
  });
}

// Optional Node.js event-function entry, compatible with the timer's private IAM invocation.
async function dispatch(event, context) {
  const env = {};
  for (const name of ['LIVE_DISPATCH_SECRET', 'PUSH_KEY_ID', 'PUSH_SUB_ACCOUNT', 'PUSH_PRIVATE_KEY',
    'PUSH_PROJECT_ID', 'PUSH_TEST_MESSAGE', 'PUSH_COURSE_UPCOMING_STATUS', 'PUSH_COURSE_ONGOING_STATUS']) {
    env[name] = context.getUserData(name) || process.env[name];
  }
  const headers = event?.headers || {};
  return route(event?.httpMethod, event?.path, headers.authorization || headers.Authorization, () => {
    if (typeof event.body !== 'string') throw failure(400, 'invalid_json');
    if (event.body.length > Math.ceil(MAX_BODY / 3) * 4) throw failure(413, 'body_too_large');
    const body = Buffer.from(event.body, event.isBase64Encoded ? 'base64' : 'utf8');
    if (body.length > MAX_BODY) throw failure(413, 'body_too_large');
    try { return JSON.parse(body.toString('utf8')); }
    catch (_) { throw failure(400, 'invalid_json'); }
  }, env);
}

function runtimeConfig(env) {
  if (!env.RUNTIME_USERDATA) return env;
  try {
    const settings = JSON.parse(env.RUNTIME_USERDATA);
    if (settings && typeof settings === 'object' && !Array.isArray(settings)) {
      return { ...env, ...settings };
    }
  } catch (_) {}
  throw failure(503, 'invalid_runtime_configuration');
}

if (require.main === module) server(runtimeConfig(process.env)).listen(8000, '127.0.0.1');
module.exports = { buildMessage, dispatch, server, sign, runtimeConfig };

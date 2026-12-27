const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const ts = require('typescript');
const crypto = require('node:crypto');
const read = file => fs.readFileSync(path.join(__dirname, '../entry/src/main/ets', file + '.ets'), 'utf8');
function load(source, deps) {
  const code = ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020
  }}).outputText;
  const result = {};
  new Function('require', 'exports', 'canIUse', code)(() => deps, result, () => true);
  return result;
}
const busy = { type: 'CLASS', name: '课堂', from: Date.parse('2099-12-17T09:15:00+08:00'),
  to: Date.parse('2099-12-17T10:15:00+08:00') };
const item = { id: 17, spaceName: '一层单人仓', reservationDate: '2099-12-17',
  startTime: '9:00:00', endTime: '10:00', statusStr: '已预约', isAllowCancel: true };
const active = () => true;
const base = read('feature/portal/LibraryAgenda');
async function harness() {
  const events = new Map();
  const state = { selected: 'current', account: 'school-A', global: [], current: [], linked: undefined, events };
  const db = {
    init: async () => {},
    getEventById: async id => events.get(id),
    getTimetableById: async id => ({ id, startTime: 1 }),
    getEventsOfTimetable: async id => id ? state.current : state.global,
    addPersonalEvent: async event => { assert.equal(events.has(event.id), false); events.set(event.id, event); },
    deleteEvent: async (id, expected) => { assert.deepEqual(events.get(id), expected); events.delete(id); }
  };
  const deps = {
    EasEventItem: class {}, EasEventType: { OTHER: 'OTHER', TAG: 'TAG' },
    RdbHelper: { getInstance: () => db },
    TimetableHistoryAccount: { current: async campus => { assert.equal(campus, 'SHENZHEN:'); return state.account; } },
    TimetableSelectionStore: { getInstance: () => ({ init: async () => {}, load: async () => state.selected }) },
    TimetableResolver: { getForDisplay: async () => undefined },
    TimetableTimeline: { load: async () => state.linked },
    EasSessionStore: { getInstance: () => ({ init: async () => {} }) },
    buffer: Buffer, util: { TextEncoder: class { encodeInto(text) { return Buffer.from(text); } } },
    cryptoFramework: { createMd(name) {
      const md = crypto.createHash(name);
      return { update: async ({ data }) => md.update(data), digest: async () => ({ data: md.digest() }) };
    }}
  };
  const { LibraryAgenda } = load(base, deps);
  const agenda = await LibraryAgenda.open({});
  return { agenda, state, db, LibraryAgenda };
}

test('Shenzhen booking uses China local time and refuses invalid dates, unconfirmed or finished records', () => {
  const { BookingTimes } = load(base, {});
  const times = BookingTimes.read(item);
  assert.equal(times.from, Date.parse('2099-12-17T01:00:00Z'));
  assert.equal(times.to, Date.parse('2099-12-17T02:00:00Z'));
  assert.equal(times.active, true);
  assert.equal(BookingTimes.read(item, times.to).active, false);
  for (const change of [{ id: 0 }, { id: -3 }, { spaceName: '' }, { reservationDate: '2099-02-29' },
    { endTime: '09:00' }, { startTime: '09:65' }, { endTime: '26:00:00' }]) {
    assert.equal(BookingTimes.read({ ...item, ...change }), undefined);
  }
  for (const statusStr of ['已取消', '已结束', '已提前结束', '已过期', '失败', '待审核', '违约']) {
    assert.equal(BookingTimes.read({ ...item, statusStr }).active, false);
  }
  assert.equal(BookingTimes.read({ ...item, isAllowCancel: false, statusStr: '' }).active, false);
});

test('reservation is an opt-in personal event, scoped by account and deduplicated across reminder settings', async () => {
  const { agenda, state, LibraryAgenda } = await harness();
  await agenda.add({ ...item, notes: 'private-phone', contacts: ['private-friend'] }, true, active);
  const row = [...state.events.values()][0];
  assert.equal(row.type, 'OTHER');
  assert.equal(row.timetableId, 'current');
  assert.equal(row.place, item.spaceName);
  assert.match(row.id, /^library-booking-notify-[a-f0-9]+$/);
  assert.doesNotMatch(JSON.stringify(row), /private-|school-A/);
  await assert.rejects(agenda.add(item, false, active), /已加入/);
  assert.deepEqual((await agenda.sync([item], active)).notify, [17]);
  state.account = 'school-B';
  const other = await LibraryAgenda.open({});
  assert.deepEqual((await other.sync([item], active)).added, []);
  await assert.rejects(agenda.remove(item, active), /变更/);
  state.account = 'school-A';
  await agenda.remove(item, active);
  assert.equal(state.events.size, 0);
  await agenda.add(item, false, active);
  assert.match([...state.events.keys()][0], /^library-booking-silent-/);
  assert.deepEqual((await agenda.sync([item], active)).notify, []);
});

test('signing into EAS preserves only unedited local appointments confirmed by the library', async () => {
  const { state, LibraryAgenda } = await harness();
  state.account = '';
  const local = await LibraryAgenda.open({});
  await local.add(item, true, active);
  state.account = 'school-A';
  const signed = await LibraryAgenda.open({});
  assert.deepEqual((await signed.sync([item], active)).notify, [item.id]);
  await assert.rejects(signed.add(item, false, active), /已加入/);
  for (const other of [{ spaceName: '另一房间' }, { id: 123 }, { startTime: '9:30' }]) {
    await signed.sync([{ ...item, ...other, statusStr: '已取消' }], active);
    assert.equal(state.events.size, 1);
  }
  await signed.sync([{ ...item, statusStr: '已取消' }], active);
  assert.equal(state.events.size, 0);
});

test('ignores missing history and stale responses, removes confirmed cancellations but preserves edited events', async () => {
  const { agenda, state } = await harness();
  await agenda.add(item, true, active);
  await agenda.sync([], active);
  await agenda.sync([{ ...item, statusStr: '状态未知' }], active);
  await agenda.sync([{ ...item, statusStr: '已取消' }], () => false);
  assert.equal(state.events.size, 1);
  await agenda.sync([{ ...item, statusStr: '已提前结束' }], active);
  assert.equal(state.events.size, 0);
  await agenda.add(item, false, active);
  [...state.events.values()][0].name = '手动修改的日程';
  const checked = await agenda.sync([{ ...item, statusStr: '已取消' }], active);
  assert.ok(checked.message);
  await assert.rejects(agenda.remove(item, active), /已修改/);
  assert.equal(state.events.size, 1);
});

test('booking checks timeline and personal conflicts, permits adjacent times and rejects stale writes', async () => {
  const { agenda, state } = await harness();
  for (const type of ['CLASS', 'EXAM', 'OTHER']) {
    state.current = [{ ...busy, type }];
    await assert.rejects(agenda.add(item, true, active), /时间重叠/);
  }
  state.current = [];
  state.global = [busy];
  await assert.rejects(agenda.add(item, true, active), /时间重叠/);
  state.global = [];
  state.linked = { termAt: () => ({ id: 'next', startTime: 1 }), events: async () => [busy] };
  await assert.rejects(agenda.add(item, true, active), /时间重叠/);
  state.linked.events = async () => [{ ...busy, from: Date.parse('2099-12-17T10:00:00+08:00') }];
  await assert.rejects(agenda.add(item, true, () => false), /变更/);
  assert.equal(state.events.size, 0);
  await agenda.add(item, true, active);
  assert.equal([...state.events.values()][0].timetableId, 'next');
});

test('app cancellation and early finish only remove linked events on confirmed server success', async () => {
  const source = read('pages/ShenzhenLibraryPage');
  const operation = source.slice(source.indexOf('  private async finish('), source.indexOf('  private canAdd('));
  let reject = true;
  let removed = 0;
  const called = [];
  const { Fixture } = load('import { ShenzhenLibrary } from "./mock"; export class Fixture {' + operation + '}', {
    ShenzhenLibrary: { finish: async (record, early) => {
      called.push(early);
      if (reject) throw new Error('学校未确认');
    } }
  });
  const page = new Fixture();
  page.agenda = { remove: async () => { removed++; } };
  await assert.rejects(page.finish(item));
  assert.equal(removed, 0);
  reject = false;
  await page.finish(item);
  await page.finish({ ...item, isAllowEarlyEnd: true });
  assert.deepEqual(called, [false, false, true]);
  assert.equal(removed, 2);
});

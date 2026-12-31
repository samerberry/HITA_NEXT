const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const ts = require('typescript');

const source = fs.readFileSync(path.resolve(__dirname,
  '../entry/src/main/ets/feature/timetable/views/TimetablePaneSelection.ets'), 'utf8');
const js = ts.transpileModule(source, {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;
const EasEventType = { CLASS: 'CLASS', EXAM: 'EXAM', OTHER: 'OTHER', TAG: 'TAG' };
const api = {};
new Function('require', 'exports', js)(() => ({ EasEventType }), api);
const { paneCourseForWeek } = api;

const event = (id, from, to, type = EasEventType.CLASS) => ({ id, from, to, type });
const earlier = event('earlier', 8, 9);
const current = event('current', 10, 12);
const exam = event('exam', 13, 15, EasEventType.EXAM);
const later = event('later', 16, 17);
const week = [later, exam, earlier, current];
const painted = new Set(week.map(item => item.id));

test('the current event wins even if a later course was painted first', () => {
  assert.equal(paneCourseForWeek(week, painted, '', 10), current);
  assert.equal(paneCourseForWeek(week, painted, '', 11), current);
  assert.equal(paneCourseForWeek(week, painted, '', 14), exam);
});

test('a course stops being current at its end and the nearest later start wins', () => {
  assert.equal(paneCourseForWeek(week, painted, '', 7), earlier);
  assert.equal(paneCourseForWeek(week, painted, '', 9), current);
  assert.equal(paneCourseForWeek(week, painted, '', 12), exam);
  assert.equal(paneCourseForWeek(week, painted, '', 15), later);
});

test('after the week ends the pane falls back to the last visible start', () => {
  assert.equal(paneCourseForWeek(week, painted, '', 17), later);
  assert.equal(paneCourseForWeek(week, new Set([earlier.id, exam.id]), '', 20), exam);
});

test('a retained ID resolves to the refreshed event until it leaves the visible week', () => {
  const refreshed = { ...earlier, place: 'A101' };
  const changed = [current, exam, refreshed];
  assert.equal(paneCourseForWeek(changed, painted, earlier.id, 11), refreshed);
  assert.equal(paneCourseForWeek(changed, painted, exam.id, 11), exam);
  assert.equal(paneCourseForWeek(changed, new Set([current.id, exam.id]), earlier.id, 11), current);
  assert.equal(paneCourseForWeek([exam, later], painted, current.id, 11), exam);
});

test('hidden events, personal schedules and tags cannot supply a selected or default entry', () => {
  const personal = event('personal', 10, 12, EasEventType.OTHER);
  const tag = event('tag', 10, 11, EasEventType.TAG);
  const candidates = [personal, tag, current, exam];
  const visible = new Set([personal.id, tag.id, exam.id]);
  for (const id of [current.id, personal.id, tag.id, '']) {
    assert.equal(paneCourseForWeek(candidates, visible, id, 10), exam);
  }
  assert.equal(paneCourseForWeek([tag, personal], visible, tag.id, 10), undefined);
  assert.equal(paneCourseForWeek(week, new Set(), current.id, 10), undefined);
  assert.equal(paneCourseForWeek([], painted, current.id, 10), undefined);
});

test('a joined class stays selected by either original ID and returns the full display block', () => {
  const first = event('part1', 10, 11);
  const second = event('part2', 11, 12);
  const merged = { ...first, to: second.to, displayParts: [first, second] };
  const events = [exam, merged];
  assert.equal(paneCourseForWeek(events, new Set([second.id, exam.id]), '', 11), merged);
  assert.equal(paneCourseForWeek(events, new Set([first.id, exam.id]), second.id, 14), merged);
  assert.equal(paneCourseForWeek(events, new Set([second.id, exam.id]), first.id, 14), merged);
  assert.equal(paneCourseForWeek(events, new Set([exam.id]), second.id, 11), exam);
});

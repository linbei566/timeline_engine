// Run after scripts/build-web.mjs. An optional path selects an isolated build.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const file = process.argv[2] ?? new URL('../web/gen/web_bridge.js', import.meta.url);
const { lab_stress, lab_run, tc_export_save, sb_export_save } = await import(
  'data:text/javascript;base64,' + readFileSync(file).toString('base64')
);
const otherDemos = () => [tc_export_save(), sb_export_save()];
const before = otherDemos();
const run = (...args) => JSON.parse(lab_run(...args));
const ok = (command, branch = 'A', at = 0) => {
  const response = run(command, branch, at);
  assert.equal(response.ok, true, response.error);
  return response;
};
const noon = 1680;
const end = 3120;
const events = ['day2_check@2026-04-02 12:00', 'day3_settlement'];

const initial = ok('state');
assert.equal(initial.common, 0);
assert.equal(initial.a.time, end);
assert.equal(initial.b.time, end);
assert.equal(initial.a.plant, 'wilted');
assert.equal(initial.b.plant, 'thriving');
assert.equal(initial.a.moisture, 25);
assert.equal(initial.b.moisture, 90);
assert.equal(initial.a.actions[0].time, noon);
assert.equal(initial.b.actions[0].time, noon - 1);
assert.deepEqual(initial.a.fired, events);
assert.deepEqual(initial.b.fired, events);
assert.deepEqual(ok('reset'), initial);

const { preview, ...untouched } = ok('preview', 'A', noon - 6);
assert.deepEqual(preview, {
  target: noon - 6, removed: 1, invalidated: events, triggered: [],
});
assert.deepEqual(untouched, initial);
assert.deepEqual(ok('state'), initial); // including cache counters

const rewound = ok('jump', 'A', noon - 6);
assert.equal(rewound.a.open, false);
assert.equal(rewound.a.plant, 'seedling');
assert.deepEqual(rewound.a.actions, []);
assert.deepEqual(rewound.a.fired, []);
assert.deepEqual(rewound.b, initial.b);
const opened = ok('valve');
assert.equal(opened.a.time, noon - 1);
assert.equal(opened.a.open, true);
assert.deepEqual(ok('preview', 'A', end).preview.triggered, events);
assert.deepEqual(ok('state'), opened);
const fixed = ok('jump', 'A', end);
assert.equal(fixed.a.plant, 'thriving');
assert.equal(fixed.a.moisture, 90);
assert.deepEqual(fixed.b, initial.b);

const copied = ok('fork', 'B');
assert.equal(copied.common, 1);
assert.equal(copied.a.hits, 0);
assert.deepEqual(copied.a.actions, copied.b.actions);
assert.deepEqual(ok('jump', 'A', noon - 1).b, initial.b);
const closed = ok('valve');
assert.equal(closed.a.open, false);
assert.equal(closed.a.time, noon + 4);
assert.equal(closed.b.open, true);
assert.equal(closed.common, 1);
assert.equal(ok('fork', 'A').common, 2);
assert.equal(ok('jump', 'B', 0).b.time, 0);
assert.deepEqual(ok('state').a, closed.a);

const state = ok('state');
for (const args of [
  ['valve', 'A', end + 1], ['jump', 'B', -1], ['preview', 'A', 1.5],
  ['reset', 'A', NaN], ['reset', 'A', Infinity], ['reset', 'A', '0'],
  ['reset', null, 0], ['reset', 'a', 0], ['reset', 'C', 0],
  [false, 'A', 0], [{}, 'A', 0], ['other', 'A', 0], [],
]) {
  const { error, ...rest } = run(...args);
  assert.ok(error);
  assert.deepEqual(rest, { ...state, ok: false });
}
assert.deepEqual(ok('state'), state);
assert.deepEqual(ok('reset'), initial);
assert.equal(run('valve', 'A', 0).ok, false); // past the exact end
assert.deepEqual(ok('state'), initial);
assert.equal(lab_stress(), 9900);
assert.deepEqual(ok('state'), initial);
assert.deepEqual(otherDemos(), before);
console.log('PASS greenhouse lab: minute boundary, preview isolation, fork, rewind, guards and demo isolation');

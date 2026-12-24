// End-to-end verification script for the compiled MoonBit JS ESM bridge.
// Run after `node scripts/build-web.mjs`.
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';

const b = await import(
  'data:text/javascript;base64,' +
    readFileSync('web/gen/web_bridge.js').toString('base64')
);

function ok(s) {
  const r = JSON.parse(s);
  assert.equal(r.ok, true, r.error);
  return r.state;
}

const snapshot = () => JSON.parse(JSON.parse(b.tc_export_save()).save_json);
let failures = 0;

function probe(name, fn) {
  try {
    fn();
    console.log('PASS', name);
  } catch (e) {
    failures++;
    console.log('FAIL', name, e.message.slice(0, 180));
  }
}

function beforeCutoff(isSealed) {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  ok(b.tc_write_answer('苹果'));
  if (isSealed) ok(b.tc_seal_capsule());
  ok(b.tc_jump_date('2026-07-27'));
  const s = ok(b.tc_advance_minutes(1430 - (isSealed ? 20 : 10)));
  assert.equal(s.current_time, '2026-07-28 13:50');
}

probe('seal overlapping publication must not revert public to sealed', () => {
  beforeCutoff(false);
  const r = JSON.parse(b.tc_seal_capsule());
  if (r.ok) assert.equal(r.state.world.capsule_status, 'public');
  else assert.equal(r.state.world.capsule_status, 'draft');
});

probe('bet finishing at publication cannot be accepted without settling', () => {
  beforeCutoff(true);
  const r = JSON.parse(b.tc_make_bet());
  const w = r.state.world;
  if (r.ok) assert.ok(w.bet_placed && w.debt !== 'none');
  else assert.equal(w.bet_placed, false);
});

probe('a one-jump save must not silently become unlimited', () => {
  ok(b.tc_reset(1));
  ok(b.tc_jump_date('2012-07-28'));
  const s = snapshot();
  ok(b.tc_reset(0));
  const r = JSON.parse(b.tc_import_save(JSON.stringify(s)));
  assert.equal(r.ok, true);
  assert.equal(JSON.parse(b.tc_jump_date('2012-07-29')).ok, false);
});

probe('a malformed story cannot bypass sealing', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  ok(b.tc_write_answer('苹果'));
  ok(b.tc_seal_capsule());
  ok(b.tc_make_bet());
  const s = snapshot();
  s.active_actions = s.active_actions.filter((a) => a.payload.type !== 'seal_capsule');
  const r = JSON.parse(b.tc_import_save(JSON.stringify(s)));
  assert.equal(r.ok, false);
});

probe('JSON bridge must handle control characters', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  const r = JSON.parse(b.tc_write_answer('a\u0001b'));
  assert.equal(r.ok, true);
  assert.equal(r.state.world.answer, 'a\u0001b');
});

process.exitCode = failures ? 1 : 0;

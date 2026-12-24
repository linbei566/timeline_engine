// End-to-end verification script for the compiled MoonBit JS ESM bridge and static server safety.
// Run after `node scripts/build-web.mjs` (both --debug and --release profiles).
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { resolveSafeWebFile } from './serve-web.mjs';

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
    console.log('FAIL', name, e.message.slice(0, 220));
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

probe('1. seal overlapping publication must not revert public to sealed', () => {
  beforeCutoff(false);
  const r = JSON.parse(b.tc_seal_capsule());
  assert.equal(r.ok, false);
  assert.equal(r.state.world.capsule_status, 'draft');
});

probe('2. bet finishing at publication cannot be accepted without settling', () => {
  beforeCutoff(true);
  const r = JSON.parse(b.tc_make_bet());
  assert.equal(r.ok, false);
  assert.equal(r.state.world.bet_placed, false);
});

probe('3. a one-jump save must not silently become unlimited in unlimited host', () => {
  ok(b.tc_reset(1));
  ok(b.tc_jump_date('2012-07-28'));
  const s = snapshot();
  ok(b.tc_reset(0));
  const r = JSON.parse(b.tc_import_save(JSON.stringify(s)));
  assert.equal(r.ok, true);
  assert.equal(r.state.max_jumps, 1);
  assert.equal(JSON.parse(b.tc_jump_date('2012-07-29')).ok, false);
});

probe('4. loading an unlimited save into a stricter host must keep host quota', () => {
  ok(b.tc_reset(0));
  const unlim = snapshot();
  ok(b.tc_reset(1));
  const r = JSON.parse(b.tc_import_save(JSON.stringify(unlim)));
  assert.equal(r.ok, true);
  assert.equal(r.state.max_jumps, 1);
  ok(b.tc_jump_date('2012-07-28'));
  assert.equal(JSON.parse(b.tc_jump_date('2012-07-29')).ok, false);
});

probe('5. a malformed story removing seal_capsule cannot bypass sealing', () => {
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

probe('6. forged after_minute_events=false at 13:50 deadline is rejected', () => {
  beforeCutoff(true);
  const s = snapshot();
  s.active_actions.push({
    seq: s.next_seq,
    started_at: '2026-07-28 13:50',
    completed_at: '2026-07-28 14:00',
    payload: { type: 'make_bet' },
    after_minute_events: false,
  });
  s.current_time = '2026-07-28 14:00';
  s.next_seq += 1;
  const r = JSON.parse(b.tc_import_save(JSON.stringify(s)));
  assert.equal(r.ok, false);
});

probe('7. tampered policy switch to apply_at_start in save is rejected', () => {
  beforeCutoff(true);
  const s = snapshot();
  s.policy.action_completion = 'apply_at_start';
  const r = JSON.parse(b.tc_import_save(JSON.stringify(s)));
  assert.equal(r.ok, false);
});

probe('8. JSON bridge must handle control characters safely', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  const r = JSON.parse(b.tc_write_answer('a\u0001b'));
  assert.equal(r.ok, true);
  assert.equal(r.state.world.answer, 'a\u0001b');
});

probe('9. unpaired UTF-16 surrogate is rejected and never breaks tc_export_save', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  const r = JSON.parse(b.tc_write_answer('\uDC00'));
  assert.equal(r.ok, false);
  const exp = JSON.parse(b.tc_export_save());
  assert.equal(exp.ok, true);
  assert.doesNotThrow(() => JSON.parse(exp.save_json));
});

probe('10. out-of-range or non-finite quota to tc_reset is rejected cleanly', () => {
  for (const bad of [-1, 2147483648, Number.POSITIVE_INFINITY, Number.NaN]) {
    const r = JSON.parse(b.tc_reset(bad));
    assert.equal(r.ok, false);
  }
});

probe('11. static server blocks sibling directory traversal while serving web assets', () => {
  assert.equal(resolveSafeWebFile('/..\\web_bridge\\moon.pkg'), null);
  assert.equal(resolveSafeWebFile('/../web_bridge/moon.pkg'), null);
  assert.equal(resolveSafeWebFile('/%2e%2e/moon.mod'), null);
  assert.ok(resolveSafeWebFile('/'));
  assert.ok(resolveSafeWebFile('/app.js'));
});

process.exitCode = failures ? 1 : 0;

// Run with node scripts/check-save-compat.mjs [v0.5.0|v0.5.1|v0.5.2]. Requires that local
// tag, git, tar and MoonBit. Build both bridges from source outside _build.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { copyFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const tag = process.argv[2] ?? 'v0.5.0';
assert.ok(['v0.5.0', 'v0.5.1', 'v0.5.2'].includes(tag), 'Expected v0.5.0, v0.5.1 or v0.5.2');
const temp = mkdtempSync(join(tmpdir(), 'timeline-save-'));
const run = (cwd, cmd, ...args) => execFileSync(cmd, args, {
  cwd, encoding: 'utf8', windowsHide: true,
});

function build(cwd, name) {
  const output = run(cwd, 'moon', 'build', 'web_bridge', '--target', 'js', '--release',
    '--frozen', '--target-dir', join(temp, name), '--output-json');
  const bundles = output.trim().split(/\r?\n/).map(line => JSON.parse(line)).filter(
    m => m.$message_type === 'artifact' && m.package === 'linbei566/timeline_engine/web_bridge',
  );
  assert.equal(bundles.length, 1, `Expected one ${name} bridge`);
  // Distinct module URLs keep sessions independent even for identical builds.
  const file = join(temp, name + '.mjs');
  copyFileSync(bundles[0].path, file);
  return import(pathToFileURL(file).href);
}

function check(prefix, setup, carry, resume) {
  function session(bridge) {
    const call = (op, ...args) => {
      const fn = prefix + '_' + op;
      const reply = JSON.parse(bridge[fn](...args));
      assert.equal(reply.ok, true, `${fn}: ${reply.error}`);
      return reply;
    };
    const snapshot = () => {
      // Reports and history epochs belong to the live session only.
      const { last_report, history_epoch, ...state } = call('view').state;
      return { raw: call('export_save').save_json, state };
    };
    return {
      play(steps) {
        for (const step of steps) call(...step);
        return snapshot();
      },
      load(raw) {
        call('reset', 0);
        const { state } = call('import_save', raw);
        assert.equal(state.last_report, null);
        if (prefix === 'sb') assert.equal(state.history_epoch, 0);
        return snapshot();
      },
    };
  }

  const legacy = session(oldBridge);
  const current = session(newBridge);
  const start = [['reset', 4], ...setup];
  const old = legacy.play(start);
  const fresh = current.play(start);
  // Compare the original save_json strings, including key order and escaping.
  assert.equal(fresh.raw, old.raw, prefix + ' save encoding changed');
  assert.deepEqual(fresh.state, old.state, prefix + ' live timeline changed');
  const save = JSON.parse(old.raw);
  assert.equal(save.carry_seconds, carry);
  assert.ok(save.active_actions.length && save.memories.length && save.jumps_used);
  const uninterrupted = legacy.play(resume);
  assert.deepEqual(current.load(old.raw), old, prefix + ' old → current');
  assert.deepEqual(legacy.load(fresh.raw), fresh, prefix + ' current → old');
  assert.deepEqual(current.play(resume), uninterrupted, prefix + ' resumed on current');
  assert.deepEqual(legacy.play(resume), uninterrupted, prefix + ' resumed on ' + tag);
  console.log(`PASS ${save.story_id}: ${Buffer.byteLength(old.raw)} bytes, both imports and resume`);
}

let oldBridge, newBridge;
try {
  const ref = 'refs/tags/' + tag;
  const sha = run(root, 'git', 'rev-parse', '--verify', ref + '^{commit}').trim();
  run(root, 'git', 'archive', '--format=tar', '--prefix=baseline/', '-o', join(temp, 'old.tar'), sha);
  run(temp, 'tar', '-xf', 'old.tar');
  console.log(`Save compatibility: ${tag} (${sha.slice(0, 12)}) ↔ working tree, JS Release`);
  oldBridge = await build(join(temp, 'baseline'), 'old');
  newBridge = await build(root, 'current');

  check('tc', [
    ['sleep_days', 1], ['ask_favorite'], ['write_answer', '橘子🍊 "一"\n第二行'],
    ['seal_capsule'], ['jump_date', '2026-07-28'], ['open_capsule'], ['advance_seconds', 79],
  ], 19, [
    ['advance_seconds', 41], ['jump_date', '2012-07-27'], ['sleep_days', 1], ['ask_favorite'],
  ]);
  check('sb', [
    ['talk', 'desk_mate', 'probe_secret'], ['jump_date', '2012-07-27'],
    ['write_capsule', '芒果干🥭 "二"\n第三行', 'desk_mate_fruit'],
    ['seal_capsule'], ['make_bet'], ['add_seconds', 83],
  ], 23, [
    ['add_seconds', 37], ['jump_date', '2026-07-28'], ['sleep_minutes', 30],
    ['inspect_capsule', 'desk_mate'], ['read_memo'],
  ]);
} finally {
  rmSync(temp, { recursive: true, force: true });
}

// Reproducible performance benchmark suite for MoonBit Timeline Engine (JS Release bundle).
// Run after `node scripts/build-web.mjs --release`:
//   node scripts/bench.mjs
import { readFileSync, statSync, existsSync } from 'node:fs';
import { performance } from 'node:perf_hooks';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  createGuideController,
  loadMergedGuide,
  STORAGE_KEYS,
  LEGACY_KEYS,
  migrateLegacyStorage,
} from '../web/guide_store.js';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const bundlePath = resolve(root, 'web/gen/web_bridge.js');
if (!existsSync(bundlePath)) {
  console.error('Missing web/gen/web_bridge.js. Run `node scripts/build-web.mjs --release` first.');
  process.exit(1);
}

const b = await import(
  'data:text/javascript;base64,' + readFileSync(bundlePath).toString('base64')
);

function mustOk(raw) {
  const r = JSON.parse(raw);
  if (!r.ok) throw new Error(r.error || 'unexpected bridge failure');
  return r;
}

function stats(samples) {
  const sorted = [...samples].sort((a, c) => a - c);
  const sum = sorted.reduce((acc, v) => acc + v, 0);
  const mean = sum / sorted.length;
  const p50 = sorted[Math.floor(sorted.length * 0.5)];
  const p95 = sorted[Math.min(sorted.length - 1, Math.floor(sorted.length * 0.95))];
  return { mean, p50, p95 };
}

function fmtMs(v) {
  return `${v.toFixed(3)} ms`;
}

function makeMockStorage(initial = {}) {
  const map = new Map(Object.entries(initial));
  return {
    get length() { return map.size; },
    key(i) { return Array.from(map.keys())[i] ?? null; },
    getItem(k) { return map.has(k) ? map.get(k) : null; },
    setItem(k, v) { map.set(String(k), String(v)); },
    removeItem(k) { map.delete(k); },
    clear() { map.clear(); },
  };
}

console.log('=== MoonBit Timeline Engine Reproducible Benchmarks ===');
console.log(`Node: ${process.version} | Platform: ${process.platform} ${process.arch}`);
console.log(`Bundle: web/gen/web_bridge.js (${(statSync(bundlePath).size / 1024).toFixed(1)} KiB)`);
console.log('');

// 1. O(1) Gregorian Calendar Jump Arithmetic (smoke_jump_date)
{
  // Warmup
  for (let i = 0; i < 1000; i++) b.smoke_jump_date(2012, 7, 27, 14, 0, 2026, 7, 28);
  const iters = 50000;
  const t0 = performance.now();
  for (let i = 0; i < iters; i++) {
    const out = b.smoke_jump_date(2012, 7, 27, 14, 0, 2024 + (i % 4), 2, 28);
    if (!out.startsWith('OK:')) throw new Error(out);
  }
  const elapsed = performance.now() - t0;
  const opsPerSec = Math.round((iters / elapsed) * 1000);
  console.log(
    `[1] Calendar O(1) jump + validation (${iters} ops): ${elapsed.toFixed(1)} ms (${opsPerSec.toLocaleString()} ops/s, ${((elapsed * 1000) / iters).toFixed(2)} us/op)`,
  );
}

// 2. Full 14-year Time Capsule Causality Loop (2012 -> Ask -> Rewind -> Write/Seal/Bet -> 2026 Open -> Rewind -> Rewrite -> 2026 Open)
{
  const runFullStory = () => {
    mustOk(b.tc_reset(0));
    mustOk(b.tc_sleep_days(1));
    mustOk(b.tc_ask_favorite());
    mustOk(b.tc_jump_date('2012-07-27'));
    mustOk(b.tc_sleep_days(1));
    mustOk(b.tc_write_answer('苹果'));
    mustOk(b.tc_seal_capsule());
    mustOk(b.tc_make_bet());
    mustOk(b.tc_jump_date('2026-07-28'));
    mustOk(b.tc_open_capsule());
    mustOk(b.tc_jump_date('2012-07-27'));
    mustOk(b.tc_sleep_days(1));
    mustOk(b.tc_write_answer('梨'));
    mustOk(b.tc_seal_capsule());
    mustOk(b.tc_make_bet());
    mustOk(b.tc_jump_date('2026-07-28'));
    mustOk(b.tc_open_capsule());
  };
  for (let i = 0; i < 20; i++) runFullStory();
  const samples = [];
  for (let i = 0; i < 200; i++) {
    const t0 = performance.now();
    runFullStory();
    samples.push(performance.now() - t0);
  }
  const st = stats(samples);
  console.log(
    `[2] Full 14-year dual-timeline causality loop (16 engine ops, 200 runs): mean=${fmtMs(st.mean)} | p50=${fmtMs(st.p50)} | p95=${fmtMs(st.p95)}`,
  );
}

// 3. Action History Scaling (live replay cost & full validated save/load roundtrip)
console.log('[3] Action history scaling (live act + export + validated load):');
for (const count of [10, 50, 200, 500]) {
  mustOk(b.tc_reset(0));
  mustOk(b.tc_sleep_days(1));
  const tAct0 = performance.now();
  for (let i = 0; i < count; i++) {
    mustOk(b.tc_ask_favorite());
  }
  const actTotal = performance.now() - tAct0;

  const tExp0 = performance.now();
  const saveJson = mustOk(b.tc_export_save()).save_json;
  const expMs = performance.now() - tExp0;

  const loadSamples = [];
  for (let k = 0; k < 5; k++) {
    const tLoad0 = performance.now();
    mustOk(b.tc_import_save(saveJson));
    loadSamples.push(performance.now() - tLoad0);
  }
  const loadSt = stats(loadSamples);
  console.log(
    `    actions=${String(count).padStart(3)}: live_total=${fmtMs(actTotal)} (${fmtMs(actTotal / count)}/act) | export=${fmtMs(expMs)} | validated_load_p50=${fmtMs(loadSt.p50)} | json=${(saveJson.length / 1024).toFixed(1)} KiB`,
  );
}

// 4. O(n) Memory Deduplication Scaling during JSON Save Import
console.log('[4] O(n) memory deduplication & JSON decode scaling:');
mustOk(b.tc_reset(0));
const baseSave = JSON.parse(mustOk(b.tc_export_save()).save_json);
for (const memCount of [100, 500, 2000, 4000]) {
  const mems = [];
  for (let i = 0; i < memCount; i++) {
    mems.push({ kind: 'knows_favorite', food: `item_${i}` });
  }
  const payload = JSON.stringify({ ...baseSave, memories: mems });
  // Warmup once
  mustOk(b.tc_import_save(payload));
  const samples = [];
  for (let k = 0; k < 10; k++) {
    const t0 = performance.now();
    mustOk(b.tc_import_save(payload));
    samples.push(performance.now() - t0);
  }
  const st = stats(samples);
  console.log(
    `    memories=${String(memCount).padStart(4)}: p50=${fmtMs(st.p50)} | p95=${fmtMs(st.p95)} | json=${(payload.length / 1024).toFixed(1)} KiB`,
  );
}

// 5. Layer 3 Iterative Guide Tree & v1 -> v2 Migration Throughput
{
  const storage = makeMockStorage();
  const ctrl = createGuideController({ storage, locks: null, tabId: 'bench_tab' });
  const deepPath = Array.from({ length: 200 }, (_, i) => ({
    key: `write_answer:"step_${i}"`,
    label: `写下答案「step_${i}」`,
  }));
  const tDeep0 = performance.now();
  ctrl.recordPath(deepPath);
  const deepMs = performance.now() - tDeep0;
  const g = loadMergedGuide(storage);

  // Oversized 10,001-node legacy migration safety check speed (O(1) node counter)
  const bigNodes = {
    root: { id: 'root', kind: 'root', label: '2012-07-27 起点', children: ['k0'] },
  };
  for (let i = 0; i < 10001; i++) {
    bigNodes[`k${i}`] = {
      id: `k${i}`,
      kind: 'action',
      label: `动作 ${i}`,
      children: i < 10000 ? [`k${i + 1}`] : [],
    };
  }
  const legacyStorage = makeMockStorage({
    [LEGACY_KEYS.guide]: JSON.stringify({ nodes: bigNodes }),
  });
  const tMig0 = performance.now();
  const migRep = migrateLegacyStorage({
    storage: legacyStorage,
    migrateSlotSave: (raw) => JSON.parse(b.tc_migrate_slot_save(raw)),
  });
  const migMs = performance.now() - tMig0;

  console.log(
    `[5] Layer 3 Guide: 200-deep iterative write=${fmtMs(deepMs)} (nodes=${Object.keys(g.nodes).length}) | 10,001-node safety cap check=${fmtMs(migMs)} (spared_legacy=${migRep.unmigratedKeys.length})`,
  );
}

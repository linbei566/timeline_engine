// End-to-end verification script for the compiled MoonBit JS ESM bridge,
// static server safety, and host Layer 3 guide/migration store.
// Run after `node scripts/build-web.mjs` (both --debug and --release profiles).
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { resolveSafeWebFile } from './serve-web.mjs';
import {
  STORAGE_KEYS,
  LEGACY_KEYS,
  GUIDE_TAB_LOG_PREFIX,
  createGuideController,
  loadMergedGuide,
  migrateLegacyStorage,
  clearDemoStorage,
  listStorageKeys,
} from '../web/guide_store.js';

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
    console.log('FAIL', name, e.message.slice(0, 260));
  }
}

function makeMockStorage(initial = {}) {
  const map = new Map(Object.entries(initial));
  return {
    get length() {
      return map.size;
    },
    key(i) {
      return Array.from(map.keys())[i] ?? null;
    },
    getItem(k) {
      return map.has(k) ? map.get(k) : null;
    },
    setItem(k, v) {
      map.set(String(k), String(v));
    },
    removeItem(k) {
      map.delete(k);
    },
    clear() {
      map.clear();
    },
    _map: map,
  };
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

probe('10. fractional, non-number, out-of-range, and non-finite JS args are rejected across all bridge entrypoints', () => {
  const badQuotas = [
    -1,
    2147483648,
    4294967296,
    1.5,
    1e-10,
    null,
    undefined,
    '3',
    true,
    Number.POSITIVE_INFINITY,
    Number.NaN,
  ];
  for (const bad of badQuotas) {
    const r = JSON.parse(b.tc_reset(bad));
    assert.equal(r.ok, false, `tc_reset should reject ${String(bad)}`);
  }
  ok(b.tc_reset(0));
  for (const bad of [1.5, null, undefined, '1', true, Number.POSITIVE_INFINITY, Number.NaN]) {
    assert.equal(JSON.parse(b.tc_sleep_days(bad)).ok, false);
    assert.equal(JSON.parse(b.tc_advance_minutes(bad)).ok, false);
    assert.equal(JSON.parse(b.tc_advance_seconds(bad)).ok, false);
  }
  for (const badStr of [null, undefined, 123, {}]) {
    assert.equal(JSON.parse(b.tc_write_answer(badStr)).ok, false);
    assert.equal(JSON.parse(b.tc_jump_date(badStr)).ok, false);
    assert.equal(JSON.parse(b.tc_import_save(badStr)).ok, false);
    assert.equal(JSON.parse(b.tc_migrate_slot_save(badStr)).ok, false);
  }
});

probe('11. static server blocks sibling directory traversal while serving web assets', () => {
  assert.equal(resolveSafeWebFile('/..\\web_bridge\\moon.pkg'), null);
  assert.equal(resolveSafeWebFile('/../web_bridge/moon.pkg'), null);
  assert.equal(resolveSafeWebFile('/%2e%2e/moon.mod'), null);
  assert.ok(resolveSafeWebFile('/'));
  assert.ok(resolveSafeWebFile('/app.js'));
  assert.ok(resolveSafeWebFile('/guide_store.js'));
});

probe('12. zero-quota sentinel cannot bypass host=1 via two-step import', () => {
  ok(b.tc_reset(0));
  const unlimitedRaw = JSON.parse(b.tc_export_save()).save_json;
  ok(b.tc_reset(1));
  const zeroSave = JSON.parse(unlimitedRaw);
  zeroSave.max_jumps = 0;
  const r1 = JSON.parse(b.tc_import_save(JSON.stringify(zeroSave)));
  assert.equal(r1.ok, true);
  assert.equal(r1.state.max_jumps, 0);
  // Second import of unlimited save must NEVER loosen 0-quota (nor exceed host=1)
  const r2 = JSON.parse(b.tc_import_save(unlimitedRaw));
  assert.equal(r2.ok, true);
  assert.equal(r2.state.max_jumps, 0);
  assert.equal(JSON.parse(b.tc_jump_date('2012-07-28')).ok, false);
});

probe('13. lone UTF-16 surrogate injected inside memories is rejected without poisoning export', () => {
  ok(b.tc_reset(0));
  const s = snapshot();
  s.memories = [{ kind: 'knows_favorite', food: '\uDC00' }];
  // Inject literal U+DC00 code unit bypassing JSON \u escape
  const raw = JSON.stringify(s).replace('\\udc00', String.fromCharCode(0xdc00));
  const imp = JSON.parse(b.tc_import_save(raw));
  assert.equal(imp.ok, false);
  const exp = JSON.parse(b.tc_export_save());
  assert.equal(exp.ok, true);
  assert.doesNotThrow(() => JSON.parse(exp.save_json));
});

probe('14. v1 -> v2 storage migration upgrades valid 0.1.0 slots & guide and spares incompatible backups', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  ok(b.tc_write_answer('苹果'));
  const v02Raw = JSON.parse(b.tc_export_save()).save_json;
  const v01Valid = v02Raw.replace('"rules_version":"0.2.0"', '"rules_version":"0.1.0"');
  // Direct import of 0.1.0 is strictly rejected with rules_version mismatch
  assert.equal(JSON.parse(b.tc_import_save(v01Valid)).ok, false);

  const v01Incompatible = v01Valid
    .replace('"days":1', '"days":36501')
    .replace('2012-07-28 14:00', '2112-07-04 14:00');
  const legacyGuide = {
    nodes: {
      root: { id: 'root', kind: 'root', label: '2012-07-27 起点', children: ['c1'] },
      c1: { id: 'c1', kind: 'action', label: '问同桌最爱吃什么', children: [] },
    },
  };
  const storage = makeMockStorage({
    [LEGACY_KEYS.saveA]: JSON.stringify({ savedTime: '2012-07-28 14:10', saveJson: v01Valid }),
    [LEGACY_KEYS.saveB]: JSON.stringify({ savedTime: '2112-07-04 14:10', saveJson: v01Incompatible }),
    [LEGACY_KEYS.guide]: JSON.stringify(legacyGuide),
  });

  const rep = migrateLegacyStorage({
    storage,
    migrateSlotSave: (raw) => JSON.parse(b.tc_migrate_slot_save(raw)),
  });
  assert.deepEqual(rep.migrated, ['A 档', '玩家攻略']);
  assert.equal(rep.warnings.length, 1);
  assert.deepEqual(rep.unmigratedKeys, [LEGACY_KEYS.saveB]);
  // Migrated A slot loads cleanly in v0.2.0 engine; legacy A backup kept; legacy guide removed after success
  const slotA = JSON.parse(storage.getItem(STORAGE_KEYS.saveA));
  assert.equal(JSON.parse(b.tc_import_save(slotA.saveJson)).ok, true);
  assert.notEqual(storage.getItem(LEGACY_KEYS.saveA), null);
  assert.equal(storage.getItem(LEGACY_KEYS.guide), null);
  const migratedGuide = loadMergedGuide(storage);
  assert.equal(migratedGuide.nodes.root.children.length, 1);

  // Clear demo storage spares the unmigrated legacy B backup
  const cleared = clearDemoStorage({ storage, unmigratedKeys: rep.unmigratedKeys });
  assert.equal(cleared.sparedLegacyCount, 1);
  assert.notEqual(storage.getItem(LEGACY_KEYS.saveB), null);
  assert.equal(storage.getItem(STORAGE_KEYS.saveA), null);
});

probe('15. guide stores 66+ deep experienced paths without silent depth-64 truncation', () => {
  const storage = makeMockStorage();
  const ctrl = createGuideController({ storage, locks: null, tabId: 'deep_tab' });
  const actions = [];
  for (let i = 1; i <= 66; i++) {
    actions.push({ key: 'ask_favorite', label: '问同桌最爱吃什么' });
  }
  const res = ctrl.recordPath(actions);
  assert.equal(res.ok, true);
  assert.equal(res.truncated, false);
  const reloaded = loadMergedGuide(storage);
  // root + 66 chained nodes = 67 nodes total, depth 66
  assert.equal(Object.keys(reloaded.nodes).length, 67);
  let cur = 'root';
  let depth = 0;
  while (reloaded.nodes[cur].children.length > 0) {
    cur = reloaded.nodes[cur].children[0];
    depth++;
  }
  assert.equal(depth, 66);
});

probe('16. two concurrent/interleaved tabs preserve both guide branches and handle external clear', () => {
  const storage = makeMockStorage();
  const tabA = createGuideController({ storage, locks: null, tabId: 'tab_a' });
  const tabB = createGuideController({ storage, locks: null, tabId: 'tab_b' });

  // Both tabs start from empty snapshot and independently record disjoint branches
  assert.equal(
    tabA.recordPath([{ key: 'write_answer:"苹果"', label: '写下答案「苹果」' }]).ok,
    true,
  );
  assert.equal(
    tabB.recordPath([{ key: 'write_answer:"梨"', label: '写下答案「梨」' }]).ok,
    true,
  );

  // Even if primary key were overwritten by a race, merged load preserves BOTH branches
  const merged = loadMergedGuide(storage);
  const rootChildrenLabels = merged.nodes.root.children.map((id) => merged.nodes[id].label).sort();
  assert.deepEqual(rootChildrenLabels, ['写下答案「梨」', '写下答案「苹果」']);

  // External localStorage.clear() (storage event key === null) resets cleanly without resurrecting
  storage.clear();
  const afterClear = tabA.reloadFromStorage(true);
  assert.equal(afterClear.nodes.root.children.length, 0);
});

probe('17. O(n) memory dedup imports 2000 unique memories fast and caps over-limit saves', () => {
  ok(b.tc_reset(0));
  const base = snapshot();
  const mems2000 = [];
  for (let i = 0; i < 2000; i++) {
    mems2000.push({ kind: 'knows_favorite', food: `food_${i}` });
  }
  const t0 = Date.now();
  const rOk = JSON.parse(
    b.tc_import_save(JSON.stringify({ ...base, memories: mems2000 })),
  );
  const elapsedMs = Date.now() - t0;
  assert.equal(rOk.ok, true, rOk.error);
  assert.equal(rOk.state.memories.length, 2000);
  assert.ok(elapsedMs < 1000, `expected O(n) import < 1000ms, took ${elapsedMs}ms`);

  const memsTooMany = [];
  for (let i = 0; i < 4097; i++) {
    memsTooMany.push({ kind: 'knows_favorite', food: `x_${i}` });
  }
  const rCap = JSON.parse(
    b.tc_import_save(JSON.stringify({ ...base, memories: memsTooMany })),
  );
  assert.equal(rCap.ok, false);
});

probe('18. v1 guide migration aligns canonical stepKeys (no duplicate sibling) and protects >10000-node legacy backup', () => {
  // 18a. Migrating v1 action & outcome nodes then recording same path + new child must NOT create duplicate siblings
  const v1Guide = {
    nodes: {
      root: { id: 'root', kind: 'root', label: '2012-07-27 起点', children: ['root::act:写下答案「苹果」'] },
      'root::act:写下答案「苹果」': {
        id: 'root::act:写下答案「苹果」',
        kind: 'action',
        label: '写下答案「苹果」',
        children: ['root::act:写下答案「苹果」::out:public_apple_none'],
      },
      'root::act:写下答案「苹果」::out:public_apple_none': {
        id: 'root::act:写下答案「苹果」::out:public_apple_none',
        kind: 'outcome',
        label: '打开胶囊：内容为「苹果」',
        children: [],
      },
    },
  };
  const s1 = makeMockStorage({ [LEGACY_KEYS.guide]: JSON.stringify(v1Guide) });
  const rep1 = migrateLegacyStorage({
    storage: s1,
    migrateSlotSave: (raw) => JSON.parse(b.tc_migrate_slot_save(raw)),
  });
  assert.deepEqual(rep1.migrated, ['玩家攻略']);
  assert.equal(rep1.warnings.length, 0);

  const ctrl = createGuideController({ storage: s1, locks: null, tabId: 'mig_tab' });
  // Record the exact same path using canonical v2 keys + attach a new child action under it
  ctrl.recordPath(
    [{ key: 'write_answer:"苹果"', label: '写下答案「苹果」' }],
    { fact_id: 'public_apple_none', summary: '打开胶囊：内容为「苹果」' },
  );
  ctrl.recordPath([
    { key: 'write_answer:"苹果"', label: '写下答案「苹果」' },
    { key: 'seal_capsule', label: '封存时间胶囊' },
  ]);
  const g1 = loadMergedGuide(s1);
  assert.equal(g1.nodes.root.children.length, 1, 'must NOT create duplicate root action sibling');
  const actNode = g1.nodes[g1.nodes.root.children[0]];
  assert.equal(actNode.stepKey, 'write_answer:"苹果"');
  // Under the single migrated node, we should have the original outcome (deduped!) + the new seal_capsule child = 2 children
  assert.equal(actNode.children.length, 2);

  // 18b. Legacy v1 guide exceeding MAX_GUIDE_NODES (10000) warns and does NOT delete legacy key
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
  const s2 = makeMockStorage({ [LEGACY_KEYS.guide]: JSON.stringify({ nodes: bigNodes }) });
  const rep2 = migrateLegacyStorage({
    storage: s2,
    migrateSlotSave: (raw) => JSON.parse(b.tc_migrate_slot_save(raw)),
  });
  assert.equal(rep2.migrated.length, 0);
  assert.equal(rep2.warnings.length, 1);
  assert.deepEqual(rep2.unmigratedKeys, [LEGACY_KEYS.guide]);
  assert.notEqual(s2.getItem(LEGACY_KEYS.guide), null, 'oversized legacy guide must be kept intact');
  assert.equal(s2.getItem(STORAGE_KEYS.guide), null);
});

probe('19. live WriteAnswer cap and tc_export_save are symmetric with tc_import_save', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  // 2.1M char answer (and even 201-char answer) rejected live so un-reimportable saves cannot be created
  assert.equal(JSON.parse(b.tc_write_answer('a'.repeat(2100000))).ok, false);
  assert.equal(JSON.parse(b.tc_write_answer('a'.repeat(201))).ok, false);
  // Exact 200-char boundary succeeds live -> export -> import roundtrip
  const maxAns = 'a'.repeat(200);
  assert.equal(JSON.parse(b.tc_write_answer(maxAns)).ok, true);
  const exp = JSON.parse(b.tc_export_save());
  assert.equal(exp.ok, true);
  const reimp = JSON.parse(b.tc_import_save(exp.save_json));
  assert.equal(reimp.ok, true);
  assert.equal(reimp.state.world.answer, maxAns);
});

probe('20. repeated refreshes / distinct tabIds reclaim tab logs and keep storage keys bounded', () => {
  const storage = makeMockStorage();
  for (let i = 0; i < 10; i++) {
    const ctrl = createGuideController({ storage, locks: null, tabId: `refresh_tab_${i}` });
    const res = ctrl.recordPath([
      { key: `write_answer:"branch_${i}"`, label: `写下答案「branch_${i}」` },
    ]);
    assert.equal(res.ok, true);
  }
  const tabLogs = listStorageKeys(storage).filter((k) => k.startsWith(GUIDE_TAB_LOG_PREFIX));
  assert.equal(tabLogs.length, 0, `expected 0 lingering tab logs, found ${tabLogs.length}`);
  const merged = loadMergedGuide(storage);
  assert.equal(merged.nodes.root.children.length, 10);

  // Orphaned stale peer tab log (e.g. from a crashed tab) is merged and swept on next write
  storage.setItem(
    `${GUIDE_TAB_LOG_PREFIX}crashed_tab`,
    JSON.stringify({
      updatedAt: 1,
      entries: [{ actions: [{ key: 'seal_capsule', label: '封存时间胶囊' }], outcome: null }],
    }),
  );
  const sweeper = createGuideController({ storage, locks: null, tabId: 'sweeper_tab' });
  sweeper.recordPath([{ key: 'ask_favorite', label: '问同桌最爱吃什么' }]);
  const tabLogsAfter = listStorageKeys(storage).filter((k) => k.startsWith(GUIDE_TAB_LOG_PREFIX));
  assert.equal(tabLogsAfter.length, 0);
  const finalGuide = loadMergedGuide(storage);
  assert.equal(finalGuide.nodes.root.children.length, 12);
});

process.exitCode = failures ? 1 : 0;

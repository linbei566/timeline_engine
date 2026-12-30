// End-to-end verification script for the compiled MoonBit JS ESM bridge,
// static server safety, and host Layer 3 guide/migration store.
// Run after `node scripts/build-web.mjs` (both --debug and --release profiles).
import { loadTestBridge } from './check-wasm.mjs';
import assert from 'node:assert/strict';
import { resolveSafeWebFile } from './serve-web.mjs';
import {
  STORAGE_KEYS,
  LEGACY_KEYS,
  GUIDE_TAB_LOG_PREFIX,
  MAX_PEER_TAB_LOGS,
  createEmptyGuide,
  createGuideController,
  loadMergedGuide,
  mergeGuideInto,
  sanitizeGuide,
  migrateLegacyStorage,
  clearDemoStorage,
  listStorageKeys,
} from '../web/guide_store.js';

const b = await loadTestBridge();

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

async function probeAsync(name, fn) {
  try {
    await fn();
    console.log('PASS', name);
  } catch (e) {
    failures++;
    console.log('FAIL', name, e.message.slice(0, 260));
  }
}

function makeMockLocks() {
  const chains = new Map();
  return {
    request(name, cb) {
      const prev = chains.get(name) || Promise.resolve();
      const next = prev.then(() => cb());
      chains.set(name, next.catch(() => {}));
      return next;
    },
  };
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

  // A missing key is silent. JSON null and malformed JSON each require one warning and backup.
  for (const raw of [null, 'null', '{']) {
    const storage = makeMockStorage(raw === null ? {} : { [LEGACY_KEYS.guide]: raw });
    const { migrated, warnings, unmigratedKeys } = migrateLegacyStorage({ storage });
    assert.deepEqual(migrated, []);
    assert.equal(warnings.length, raw === null ? 0 : 1, JSON.stringify(raw));
    assert.deepEqual(unmigratedKeys, raw === null ? [] : [LEGACY_KEYS.guide]);
    assert.equal(storage.getItem(STORAGE_KEYS.guide), null);
    clearDemoStorage({ storage, unmigratedKeys });
    assert.equal(storage.getItem(LEGACY_KEYS.guide), raw);
  }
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

await probeAsync('20. repeated refreshes keep tab logs bounded without locks and reclaim to 0 with navigator.locks', async () => {
  // 20a. Without navigator.locks: tab logs stay strictly bounded <= MAX_PEER_TAB_LOGS across many refreshes
  const storage = makeMockStorage();
  for (let i = 0; i < 10; i++) {
    const ctrl = createGuideController({ storage, locks: null, tabId: `refresh_tab_${i}` });
    const res = ctrl.recordPath([
      { key: `write_answer:"branch_${i}"`, label: `写下答案「branch_${i}」` },
    ]);
    assert.equal(res.ok, true);
  }
  const tabLogs = listStorageKeys(storage).filter((k) => k.startsWith(GUIDE_TAB_LOG_PREFIX));
  assert.ok(
    tabLogs.length <= MAX_PEER_TAB_LOGS,
    `expected <= ${MAX_PEER_TAB_LOGS} bounded tab logs without locks, found ${tabLogs.length}`,
  );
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
  assert.equal(storage.getItem(`${GUIDE_TAB_LOG_PREFIX}crashed_tab`), null);
  const finalGuide = loadMergedGuide(storage);
  assert.equal(finalGuide.nodes.root.children.length, 12);

  // 20b. With navigator.locks: compaction + tab-log reclamation run strictly inside the lock -> 0 lingering keys
  const lockStorage = makeMockStorage();
  const locks = makeMockLocks();
  for (let i = 0; i < 6; i++) {
    const ctrl = createGuideController({ storage: lockStorage, locks, tabId: `lock_tab_${i}` });
    const res = ctrl.recordPath([
      { key: `write_answer:"locked_${i}"`, label: `写下答案「locked_${i}」` },
    ]);
    assert.equal(res.ok, true);
    await ctrl.flush();
  }
  const lockedTabLogs = listStorageKeys(lockStorage).filter((k) => k.startsWith(GUIDE_TAB_LOG_PREFIX));
  assert.equal(lockedTabLogs.length, 0, `expected 0 lingering tab logs with locks, found ${lockedTabLogs.length}`);
  assert.equal(loadMergedGuide(lockStorage).nodes.root.children.length, 6);
});

probe('21. 4096-memory valid save rejects live memory overflow and rolls back cleanly without poisoning tc_export_save', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  const base = snapshot();
  const mems4096 = [];
  for (let i = 0; i < 4096; i++) {
    mems4096.push({ kind: 'knows_favorite', food: `m_${i}` });
  }
  const imp = JSON.parse(b.tc_import_save(JSON.stringify({ ...base, memories: mems4096 })));
  assert.equal(imp.ok, true, imp.error);
  assert.equal(imp.state.memories.length, 4096);

  // Live tc_ask_favorite would push memories to 4097 -> must fail atomically and roll back clock/actions/memories
  const askRes = JSON.parse(b.tc_ask_favorite());
  assert.equal(askRes.ok, false);
  assert.equal(askRes.state.current_time, '2012-07-28 14:00');
  assert.equal(askRes.state.memories.length, 4096);
  assert.equal(JSON.parse(b.tc_export_save()).ok, true);

  // Jumping to 2026 does not add memories -> succeeds; tc_open_capsule would add 4097th memory -> rejected & rolled back
  ok(b.tc_jump_date('2026-07-28'));
  const openRes = JSON.parse(b.tc_open_capsule());
  assert.equal(openRes.ok, false);
  assert.equal(openRes.state.memories.length, 4096);
  const expAfter = JSON.parse(b.tc_export_save());
  assert.equal(expAfter.ok, true);
  assert.equal(JSON.parse(b.tc_import_save(expAfter.save_json)).ok, true);
});

probe('22. near-2MB valid save rejects live action exceeding max_save_json_chars and rolls back cleanly', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  const base = snapshot();
  // Each memory uses 200-char well-formed string with control chars (\u0001 -> 6 JSON chars) ~1215 bytes
  const pad195 = '\u0001'.repeat(195);
  const mems = [];
  for (let i = 0; i < 1660; i++) {
    const tag = String(i).padStart(5, '0');
    mems.push({ kind: 'knows_favorite', food: tag + pad195 });
  }
  let candidate = JSON.stringify({ ...base, memories: mems });
  while (candidate.length > 1999900) {
    mems.pop();
    candidate = JSON.stringify({ ...base, memories: mems });
  }
  // Top up with one small memory so serialized size lands within 200 chars of 2,000,000
  const remaining = 1999850 - candidate.length;
  if (remaining > 50) {
    const fillLen = Math.min(190, Math.floor((remaining - 42) / 6));
    if (fillLen > 0) {
      mems.push({ kind: 'knows_favorite', food: 'P' + '\u0001'.repeat(fillLen) });
      candidate = JSON.stringify({ ...base, memories: mems });
    }
  }
  assert.ok(
    candidate.length >= 1999200 && candidate.length <= 1999950,
    `expected crafted save near 2MB, got ${candidate.length}`,
  );
  const imp = JSON.parse(b.tc_import_save(candidate));
  assert.equal(imp.ok, true, imp.error);

  // Adding a 200-char control-char WriteAnswer adds ~1330 JSON chars -> crosses 2,000,000 -> must fail & roll back
  const overAct = JSON.parse(b.tc_write_answer('X' + '\u0001'.repeat(199)));
  assert.equal(overAct.ok, false);
  assert.equal(overAct.state.current_time, '2012-07-28 14:00');
  assert.equal(overAct.state.world.answer, null);
  const exp = JSON.parse(b.tc_export_save());
  assert.equal(exp.ok, true);
  assert.equal(JSON.parse(b.tc_import_save(exp.save_json)).ok, true);
});

probe('23. OpenCapsule disambiguates blank capsule from literal placeholder answer', () => {
  ok(b.tc_reset(0));
  ok(b.tc_jump_date('2026-07-28'));
  const emptyObs = JSON.parse(b.tc_open_capsule());
  assert.equal(emptyObs.ok, true);
  assert.equal(emptyObs.observation.fact_id, 'capsule_open:no_debt:empty');
  assert.equal(emptyObs.state.memories.length, 1);
  assert.equal(emptyObs.state.memories[0].answer, '');
  assert.equal(emptyObs.state.memories[0].display_answer, '（未填写答案）');

  ok(b.tc_jump_date('2012-07-27'));
  ok(b.tc_sleep_days(1));
  ok(b.tc_write_answer('（未填写答案）'));
  ok(b.tc_jump_date('2026-07-28'));
  const litObs = JSON.parse(b.tc_open_capsule());
  assert.equal(litObs.ok, true);
  assert.equal(litObs.observation.fact_id, 'capsule_open:no_debt:val:（未填写答案）');
  assert.equal(litObs.state.memories.length, 2);
});

await probeAsync('24. multi-tab interleaved stale primary overwrite never loses branches (both without and with locks)', async () => {
  // 24a. Without locks: simulate exact race where Tab B reads rev=0, Tab A completes write, Tab B overwrites primary with stale rev=1
  const s1 = makeMockStorage();
  const tabA = createGuideController({ storage: s1, locks: null, tabId: 'tab_A' });
  const stalePrimaryB = createEmptyGuide();
  stalePrimaryB.rev = 1;
  stalePrimaryB.lastWriter = 'tab_B';
  stalePrimaryB.nextId = 2;
  stalePrimaryB.nodes.root.children.push('n1');
  stalePrimaryB.nodes.n1 = {
    id: 'n1',
    parentId: 'root',
    kind: 'action',
    stepKey: 'write_answer:"B"',
    label: '写下答案「B」',
    children: [],
  };

  assert.equal(tabA.recordPath([{ key: 'write_answer:"A"', label: '写下答案「A」' }]).ok, true);
  // Stale Tab B clobbers primary right after Tab A finishes
  s1.setItem(STORAGE_KEYS.guide, JSON.stringify(stalePrimaryB));
  const recovered = loadMergedGuide(s1);
  const labels = recovered.nodes.root.children.map((id) => recovered.nodes[id].label).sort();
  assert.deepEqual(labels, ['写下答案「A」', '写下答案「B」']);

  // 24b. With navigator.locks: concurrent writes serialize cleanly with 0 lost branches and 0 lingering tab logs
  const s2 = makeMockStorage();
  const locks = makeMockLocks();
  const lA = createGuideController({ storage: s2, locks, tabId: 'lock_A' });
  const lB = createGuideController({ storage: s2, locks, tabId: 'lock_B' });
  assert.equal(lA.recordPath([{ key: 'write_answer:"A"', label: '写下答案「A」' }]).ok, true);
  assert.equal(lB.recordPath([{ key: 'write_answer:"B"', label: '写下答案「B」' }]).ok, true);
  await Promise.all([lA.flush(), lB.flush()]);
  const lockMerged = loadMergedGuide(s2);
  const lockLabels = lockMerged.nodes.root.children.map((id) => lockMerged.nodes[id].label).sort();
  assert.deepEqual(lockLabels, ['写下答案「A」', '写下答案「B」']);
  // A peer sweeping our log after a successful merge is not a clear.
  for (const writer of [lA, lB]) {
    assert.deepEqual(writer.getGuide().nodes, lockMerged.nodes);
  }
  const leftKeys = listStorageKeys(s2).filter((k) => k.startsWith(GUIDE_TAB_LOG_PREFIX));
  assert.equal(leftKeys.length, 0);
});

probe('25. guide reports truncated=true on 10000-node merge and resists prototype/malformed node injection', () => {
  // 25a. 9999 existing nodes + 3-step peer write must report truncated: true (never clobbered by reload)
  const storage = makeMockStorage();
  const big = createEmptyGuide();
  let cur = 'root';
  for (let i = 1; i <= 9998; i++) {
    const id = `n${i}`;
    big.nodes[cur].children.push(id);
    big.nodes[id] = {
      id,
      parentId: cur,
      kind: 'action',
      stepKey: `s_${i}`,
      label: `步 ${i}`,
      children: [],
    };
    cur = id;
  }
  big.nextId = 9999; // 9999 nodes total including root
  storage.setItem(STORAGE_KEYS.guide, JSON.stringify(big));
  const ctrl = createGuideController({ storage, locks: null, tabId: 'trunc_tab' });
  const res = ctrl.recordPath([
    { key: 'extra_1', label: '额外 1' },
    { key: 'extra_2', label: '额外 2' },
    { key: 'extra_3', label: '额外 3' },
  ]);
  assert.equal(res.ok, true);
  assert.equal(res.truncated, true);

  // 25b. mergeGuideInto & loadMergedGuide safely ignore prototype keys and malformed entries
  const target = createEmptyGuide();
  mergeGuideInto(target, {
    nodes: {
      root: { id: 'root', kind: 'root', label: 'r', children: ['__proto__', 'constructor', 'bad', 'ok1'] },
      bad: { id: 'bad', kind: 123, label: null, children: [] },
      ok1: { id: 'ok1', kind: 'action', stepKey: 'seal_capsule', label: '封存时间胶囊', children: [] },
    },
  });
  assert.equal(target.nodes.root.children.length, 1);
  const dirtyStorage = makeMockStorage({
    [`${GUIDE_TAB_LOG_PREFIX}bad_peer`]: JSON.stringify({
      updatedAt: Date.now(),
      entries: [
        { actions: [null, { key: 123, label: 'x' }, { key: 'make_bet', label: '打赌' }], outcome: { fact_id: 9 } },
      ],
    }),
  });
  const safeMerged = loadMergedGuide(dirtyStorage);
  assert.equal(safeMerged.nodes.root.children.length, 1);
});

probe('26. wide-branch guide with 2500 direct children sanitizes and merges in O(K) without leaking internal indices', () => {
  const wide = createEmptyGuide();
  for (let i = 0; i < 2500; i++) {
    const id = `w${i}`;
    wide.nodes.root.children.push(id);
    wide.nodes[id] = {
      id,
      parentId: 'root',
      kind: 'action',
      stepKey: `write_answer:"w_${i}"`,
      label: `写下答案「w_${i}」`,
      children: [],
    };
  }
  wide.nextId = 2501;
  const t0 = Date.now();
  const sanitized = sanitizeGuide(wide);
  const dst = createEmptyGuide();
  mergeGuideInto(dst, sanitized);
  mergeGuideInto(dst, sanitized); // second merge exercises O(1) dedup hits across all 2500 siblings
  const elapsedMs = Date.now() - t0;
  assert.equal(dst.nodes.root.children.length, 2500);
  const serialized = JSON.stringify(dst.nodes);
  assert.equal(serialized.includes('_childIndex'), false);
  assert.equal(serialized.includes('_legacyIndex'), false);
  assert.ok(elapsedMs < 300, `expected O(K) wide merge < 300ms, took ${elapsedMs}ms`);
});

await probeAsync('27. duplicated tabs sharing cloned sessionStorage get distinct writer IDs and survive early page close', async () => {
  const storage = makeMockStorage();
  // Simulate duplicated tab / window.open() where sessionStorage is cloned identically across two live pages
  const clonedSessionStorage = makeMockStorage({
    mbt_timeline_tab_id_v2: 'inherited_session_id',
  });
  const hadSessionStorage = Object.hasOwn(globalThis, 'sessionStorage');
  const prevSessionStorage = globalThis.sessionStorage;
  Object.defineProperty(globalThis, 'sessionStorage', {
    value: clonedSessionStorage,
    configurable: true,
    writable: true,
  });

  try {
    // Pause async lock execution to simulate Tab B closing right after synchronous recordPath before lock flush
    const pendingLocks = [];
    const deferredLocks = {
      request(_name, cb) {
        return new Promise((resolve, reject) => {
          pendingLocks.push(() => Promise.resolve().then(cb).then(resolve, reject));
        });
      },
    };

    const pageA = createGuideController({ storage, locks: deferredLocks });
    const pageB = createGuideController({ storage, locks: deferredLocks });
    assert.notEqual(pageA.tabId, pageB.tabId, 'duplicated tabs must not share the same writer ID');
    assert.notEqual(pageA.tabKey, pageB.tabKey, 'duplicated tabs must use disjoint write-ahead keys');

    assert.equal(pageA.recordPath([{ key: 'write_answer:"A"', label: '写下答案「A」' }]).ok, true);
    assert.equal(pageB.recordPath([{ key: 'write_answer:"B"', label: '写下答案「B」' }]).ok, true);

    // Let microtask queue enqueue both lock requests, then simulate Page B closing early before its lock runs
    await Promise.resolve();
    assert.equal(pendingLocks.length, 2);
    const runPageALock = pendingLocks[0];
    await runPageALock();

    const recovered = loadMergedGuide(storage);
    const labels = recovered.nodes.root.children.map((id) => recovered.nodes[id].label).sort();
    assert.deepEqual(labels, ['写下答案「A」', '写下答案「B」']);
    const remainingTabLogs = listStorageKeys(storage).filter((k) => k.startsWith(GUIDE_TAB_LOG_PREFIX));
    assert.equal(remainingTabLogs.length, 0, 'merged peer log should be reclaimed inside lock');
  } finally {
    if (hadSessionStorage) {
      Object.defineProperty(globalThis, 'sessionStorage', {
        value: prevSessionStorage,
        configurable: true,
        writable: true,
      });
    } else {
      delete globalThis.sessionStorage;
    }
  }
});

probe('28. v0.2 acceleration hits Frontier & Checkpoints cleanly and tc_actions_since resyncs across rewind', () => {
  ok(b.tc_reset(0));
  ok(b.tc_sleep_days(1));
  // Run 40 days of actions across distinct dates so >= 1 periodic checkpoint (stride=32) is captured
  for (let i = 0; i < 40; i++) {
    ok(b.tc_sleep_days(1));
  }
  const st1 = JSON.parse(b.tc_clock_status());
  assert.equal(st1.ok, true);
  assert.equal(st1.status.active_action_count, 41);
  assert.equal(st1.status.history_epoch, 0);

  const stats1 = JSON.parse(b.tc_accel_stats()).stats;
  assert.equal(stats1.enabled, true);
  assert.equal(stats1.frontier_valid, true);
  assert.ok(stats1.frontier_hits >= 40, `expected frontier hits, got ${stats1.frontier_hits}`);
  assert.ok(stats1.checkpoint_count >= 1, `expected >= 1 checkpoint, got ${stats1.checkpoint_count}`);
  assert.equal(stats1.full_replays, 0);

  // Appended delta at matching epoch
  ok(b.tc_write_answer('苹果'));
  const delta1 = JSON.parse(b.tc_actions_since(0, 41));
  assert.equal(delta1.ok, true);
  assert.equal(delta1.mode, 'appended');
  assert.equal(delta1.actions.length, 1);
  assert.equal(delta1.actions[0].seq, 42);

  // Backward jump to 2012-09-01 (after checkpoint at action 32 on 2012-08-28!) must hit Checkpoint!
  ok(b.tc_jump_date('2012-09-01'));
  const stats2 = JSON.parse(b.tc_accel_stats()).stats;
  assert.ok(stats2.checkpoint_hits >= 1, `expected checkpoint hit on rewind, got ${stats2.checkpoint_hits}`);
  assert.equal(stats2.full_replays, 0);

  // New action after rewind increments epoch -> old epoch 0 MUST get full_resync (not appended)
  ok(b.tc_write_answer('梨'));
  const resync = JSON.parse(b.tc_actions_since(0, 42));
  assert.equal(resync.ok, true);
  assert.equal(resync.mode, 'full_resync');
  assert.equal(resync.history_epoch, 1);
  assert.equal(resync.actions[resync.actions.length - 1].seq, 43);

  // Strict JS Int32 guard on tc_actions_since
  assert.equal(JSON.parse(b.tc_actions_since(1.5, 0)).ok, false);
  assert.equal(JSON.parse(b.tc_actions_since(0, null)).ok, false);
});

probe('29. tc_set_acceleration toggles runtime acceleration cleanly and enforces strict boolean JS guard', () => {
  ok(b.tc_reset(0));
  // Strict JS boolean guard rejects non-boolean values
  for (const bad of ['true', 'false', 1, 0, null, undefined, {}]) {
    const r = JSON.parse(b.tc_set_acceleration(bad));
    assert.equal(r.ok, false, `expected tc_set_acceleration(${String(bad)}) to fail`);
  }

  // Disable acceleration -> persists across tc_reset and reports enabled=false
  const offRes = JSON.parse(b.tc_set_acceleration(false));
  assert.equal(offRes.ok, true);
  assert.equal(offRes.stats.enabled, false);
  assert.equal(offRes.stats.frontier_valid, false);
  ok(b.tc_reset(0));
  assert.equal(JSON.parse(b.tc_accel_stats()).stats.enabled, false);

  // Re-enable acceleration -> Frontier immediately valid and starts accumulating hits
  const onRes = JSON.parse(b.tc_set_acceleration(true));
  assert.equal(onRes.ok, true);
  assert.equal(onRes.stats.enabled, true);
  assert.equal(onRes.stats.frontier_valid, true);
  ok(b.tc_sleep_days(1));
  const afterStats = JSON.parse(b.tc_accel_stats()).stats;
  assert.equal(afterStats.enabled, true);
  assert.ok(afterStats.frontier_hits >= 1, `expected frontier hits after re-enabling, got ${afterStats.frontier_hits}`);
  assert.equal(afterStats.full_replays, 0);
});

probe('30. v0.3 class_sandbox initial state: weekday Sat, 20 static events, and 2026 pre-unlock countdown', () => {
  const s0 = ok(b.sb_reset(0));
  assert.equal(s0.current_time, '2012-07-28 14:00');
  assert.equal(s0.current_weekday, '星期六');
  assert.equal(s0.static_event_count, 20);
  assert.equal(s0.world.public_wall_open, false);

  // Jump straight to 2026-07-28 at 14:00 -> Tuesday, BEFORE 14:30 reveal!
  const s26 = ok(b.sb_jump_date('2026-07-28'));
  assert.equal(s26.current_time, '2026-07-28 14:00');
  assert.equal(s26.current_weekday, '星期二');
  assert.equal(s26.world.public_wall_open, false);
  assert.equal(JSON.parse(b.sb_inspect_capsule('best_friend')).ok, false);

  // Wait 40 minutes -> crosses 14:30 public reveal and 14:35 BestFriend confession
  const sOpen = ok(b.sb_sleep_minutes(40));
  assert.equal(sOpen.world.public_wall_open, true);
  assert.equal(sOpen.world.bf_confession_revealed, true);
  assert.ok(sOpen.fired_event_ids.includes('dyn_bf_confession_reveal'));
});

probe('31. v0.3 class_sandbox forward verb: forwarding BestFriend confession to Teacher genuinely cancels 2026 event', () => {
  ok(b.sb_reset(0));
  const fwd = ok(b.sb_forward('m_bf_1', 'teacher'));
  assert.equal(fwd.world.bf_exposed_to_teacher, true);
  assert.equal(fwd.world.bf_confession_cancelled, true);

  ok(b.sb_jump_date('2026-07-28'));
  const after = ok(b.sb_sleep_minutes(45));
  assert.equal(after.world.public_wall_open, true);
  assert.equal(after.world.bf_confession_revealed, false);
  assert.equal(
    after.fired_event_ids.includes('dyn_bf_confession_reveal'),
    false,
    'cancelled dynamic event must NEVER appear in fired_event_ids',
  );
});

probe('32. v0.3 class_sandbox poke verb: nudging Teacher 3x schedules dynamic homework raid; rewind cancels it', () => {
  ok(b.sb_reset(0));
  ok(b.sb_poke('teacher'));
  ok(b.sb_poke('teacher'));
  const p3 = ok(b.sb_poke('teacher'));
  assert.equal(p3.world.poke_counts.teacher, 3);
  const after = ok(b.sb_sleep_minutes(20));
  assert.equal(after.world.teacher_raid_fired, true);
  assert.ok(after.fired_event_ids.includes('dyn_teacher_homework_raid'));

  // Rewind via ClampToOrigin to 2012-07-28 14:00 -> raid cleanly undone
  const rew = ok(b.sb_jump_date('2012-07-27'));
  assert.equal(rew.current_time, '2012-07-28 14:00');
  assert.equal(rew.world.teacher_raid_fired, false);
  assert.equal(rew.world.poke_counts.teacher, 0);
});

probe('33. v0.3 class_sandbox prophecy book + cola bet + self-echo + Layer 2 memory persistence + 2026 desktop memo', () => {
  ok(b.sb_reset(0));
  // Visit 2026 first to witness secrets into Layer 2 memory drawer
  ok(b.sb_jump_date('2026-07-28'));
  ok(b.sb_sleep_minutes(40));
  ok(b.sb_inspect_capsule('desk_mate'));
  ok(b.sb_inspect_capsule('monitor'));
  ok(b.sb_inspect_capsule('teacher'));

  // Rewind to 2012-07-28 14:00 -> memories persist!
  const rew = ok(b.sb_jump_date('2012-07-27'));
  assert.ok(rew.known_secrets.length >= 3);

  // Stack multiple orthogonal verbs in one timeline
  ok(b.sb_forward('m_dm_1', 'desk_mate')); // self-echo
  ok(b.sb_use_memory('teacher_warmth', 'teacher'));
  ok(b.sb_write_capsule('2026 芒果干预言书', 'desk_mate_fruit,monitor_dream,teacher_warmth'));
  ok(b.sb_seal_capsule());
  ok(b.sb_make_bet());

  ok(b.sb_jump_date('2026-07-28')); // arrives at 14:22 (8 min before 14:30 public reveal)
  const fut = ok(b.sb_sleep_minutes(20)); // crosses 14:30 reveal, 14:32 cola bet, 14:40 prophet uproar
  const w = fut.world;
  assert.equal(w.public_wall_open, true);
  assert.equal(w.cola_debt, 'desk_mate_owes');
  assert.equal(w.prophet_uproar_fired, true);
  assert.equal(w.teacher_touched, true);
  assert.equal(w.forwarded_echo, true);
  assert.ok(w.desktop_memo.length >= 4, '2026 desktop memo should reflect stacked consequences');
});

probe('34. v0.3 class_sandbox save/load roundtrip preserves E2 zero double replay and rejects corrupted saves', () => {
  ok(b.sb_reset(0));
  ok(b.sb_talk('desk_mate', 'probe_secret'));
  ok(b.sb_jump_date('2012-07-27'));
  ok(b.sb_write_capsule('芒果干', 'desk_mate_fruit'));
  ok(b.sb_seal_capsule());
  ok(b.sb_make_bet());
  const exp = JSON.parse(b.sb_export_save());
  assert.equal(exp.ok, true);

  const imp = JSON.parse(b.sb_import_save(exp.save_json));
  assert.equal(imp.ok, true);
  assert.equal(imp.state.world.bet_placed, true);
  const stats = JSON.parse(b.sb_accel_stats()).stats;
  assert.equal(stats.enabled, true);
  assert.equal(stats.full_replays, 0, 'E2: loading sandbox save must not trigger redundant full replay');
  assert.equal(stats.static_event_count, 20);

  assert.equal(JSON.parse(b.sb_import_save('{broken')).ok, false);
});

probe('35. v0.3 sb_* strict JS FFI & UTF-16 surrogate guards reject malformed inputs without inflating frontier_hits', () => {
  ok(b.sb_reset(0));
  const beforeHits = JSON.parse(b.sb_accel_stats()).stats.frontier_hits;
  for (const bad of ['true', 1, 0, null, undefined, {}, []]) {
    const r = JSON.parse(b.sb_set_acceleration(bad));
    assert.equal(r.ok, false);
  }
  // Unpaired low, high, and reversed UTF-16 surrogates must return clean JSON errors (never throw across JS boundary!)
  const badUtf16 = ['\uDE00', '\uD83D', '\uDE00\uD83D', '{"a":"\uDE00"}'];
  for (const raw of badUtf16) {
    assert.equal(JSON.parse(b.sb_import_save(raw)).ok, false);
    assert.equal(JSON.parse(b.tc_import_save(raw)).ok, false);
    assert.equal(JSON.parse(b.tc_migrate_slot_save(raw)).ok, false);
    assert.equal(JSON.parse(b.sb_write_capsule('ok', raw)).ok, false);
    assert.equal(JSON.parse(b.sb_write_capsule(raw, '')).ok, false);
    assert.equal(JSON.parse(b.sb_jump_date(raw)).ok, false);
    assert.equal(JSON.parse(b.sb_forward(raw, 'teacher')).ok, false);
  }

  assert.equal(JSON.parse(b.sb_reset(1.5)).ok, false);
  assert.equal(JSON.parse(b.sb_sleep_minutes(null)).ok, false);
  assert.equal(JSON.parse(b.sb_sleep_days(NaN)).ok, false);
  assert.equal(JSON.parse(b.sb_advance_minutes(Infinity)).ok, false);
  assert.equal(JSON.parse(b.sb_add_seconds(1.5)).ok, false);
  assert.equal(JSON.parse(b.sb_forward(123, 'teacher')).ok, false);
  assert.equal(JSON.parse(b.sb_talk(null, 'say_hi')).ok, false);
  assert.equal(JSON.parse(b.sb_poke(123)).ok, false);
  assert.equal(JSON.parse(b.sb_use_memory('bad', 'teacher')).ok, false);
  assert.equal(JSON.parse(b.sb_inspect_capsule('bad')).ok, false);
  assert.equal(JSON.parse(b.sb_actions_since('0', 0)).ok, false);

  const afterHits = JSON.parse(b.sb_accel_stats()).stats.frontier_hits;
  assert.equal(
    afterHits,
    beforeHits,
    'rejected sb_* FFI/UTF-16 calls must NEVER inflate frontier_hits',
  );

  // Also verify legacy tc_* strict FFI rejections do not inflate tc frontier_hits
  ok(b.tc_reset(0));
  const tcHitsBefore = JSON.parse(b.tc_accel_stats()).stats.frontier_hits;
  for (const bad of [1.5, null, undefined, '3', Infinity, NaN]) {
    assert.equal(JSON.parse(b.tc_sleep_days(bad)).ok, false);
    assert.equal(JSON.parse(b.tc_advance_minutes(bad)).ok, false);
  }
  const tcHitsAfter = JSON.parse(b.tc_accel_stats()).stats.frontier_hits;
  assert.equal(
    tcHitsAfter,
    tcHitsBefore,
    'rejected tc_* strict FFI calls must NOT inflate frontier_hits',
  );
});

probe('36. v0.3 sb_import_save anchors host max_jumps and policy (blocks quota expansion & ClampToOrigin override)', () => {
  ok(b.sb_reset(0));
  const unlimitedJson = JSON.parse(b.sb_export_save()).save_json;

  // Set strict host quota = 1
  ok(b.sb_reset(1));
  const imp = JSON.parse(b.sb_import_save(unlimitedJson));
  assert.equal(imp.ok, true);
  assert.equal(imp.state.max_jumps, 1, 'host max_jumps=1 must NOT be widened to unlimited');
  assert.equal(JSON.parse(b.sb_jump_date('2026-07-28')).ok, true);
  assert.equal(JSON.parse(b.sb_jump_date('2012-07-28')).ok, false, '2nd jump must be blocked by host quota=1');

  // Tampered policy trying to switch clamp_to_origin -> unreachable must be rejected
  const badPol = unlimitedJson.replace('"before_origin":"clamp_to_origin"', '"before_origin":"unreachable"');
  assert.equal(JSON.parse(b.sb_import_save(badPol)).ok, false);
  // Sandbox ClampToOrigin shortcut must still work after reset
  ok(b.sb_reset(0));
  ok(b.sb_sleep_minutes(10));
  const clamped = ok(b.sb_jump_date('2012-07-27'));
  assert.equal(clamped.current_time, '2012-07-28 14:00');
});

probe('37. v0.3 near-2MB valid sandbox save rolls back cleanly on size overflow so sb_export_save always re-imports', () => {
  ok(b.sb_reset(0));
  const baseObj = JSON.parse(JSON.parse(b.sb_export_save()).save_json);
  // Build a valid save ~1,995,000 chars (< 2,000,000) using valid SawPublicCapsule memories
  const pad = 'X'.repeat(780);
  const mems = [];
  for (let i = 0; i < 2365; i++) {
    mems.push({ kind: 'saw_public_capsule', owner: 'monitor', text: `m${i}_${pad}` });
  }
  baseObj.memories = mems;
  const near2m = JSON.stringify(baseObj);
  assert.ok(near2m.length > 1990000 && near2m.length < 2000000, `unexpected len ${near2m.length}`);

  const imp = JSON.parse(b.sb_import_save(near2m));
  assert.equal(imp.ok, true, imp.error);

  // Repeatedly write 240-char control-heavy capsule texts until capacity guard triggers rollback
  const heavy = '\u0001'.repeat(240);
  let rolledBack = false;
  for (let i = 0; i < 10; i++) {
    const r = JSON.parse(b.sb_write_capsule(heavy, ''));
    if (!r.ok) {
      rolledBack = true;
      break;
    }
  }
  assert.equal(rolledBack, true, 'expected 2MB capacity guard to roll back before exceeding max_sandbox_save_chars');

  // Exported save after rollback MUST be <= 2MB and re-import cleanly!
  const exp = JSON.parse(b.sb_export_save());
  assert.equal(exp.ok, true, exp.error);
  assert.ok(exp.save_json.length <= 2000000);
  assert.equal(JSON.parse(b.sb_import_save(exp.save_json)).ok, true);
});

probe('38. v0.3 sb_use_memory & sb_write_capsule enforce learned Layer-2 secret prerequisite at host bridge', () => {
  ok(b.sb_reset(0));
  // At second 0 with 0 memories, deploying or embedding unlearned secrets must be rejected
  assert.equal(JSON.parse(b.sb_use_memory('teacher_warmth', 'teacher')).ok, false);
  assert.equal(JSON.parse(b.sb_write_capsule('test', 'desk_mate_fruit')).ok, false);
  assert.equal(ok(b.sb_view()).world.teacher_touched, false);

  // After legitimately learning DeskMateFruit, embedding it succeeds!
  ok(b.sb_talk('desk_mate', 'probe_secret'));
  assert.equal(JSON.parse(b.sb_write_capsule('芒果干', 'desk_mate_fruit')).ok, true);
});

probe('39. v0.3 sb_import_save blocks two-step zero-quota widening; post-2026 report & post-seal bet stay consistent', () => {
  ok(b.sb_reset(0));
  const unlimitedJson = JSON.parse(b.sb_export_save()).save_json;
  const zeroObj = JSON.parse(unlimitedJson);
  zeroObj.max_jumps = 0;
  const zeroJson = JSON.stringify(zeroObj);

  // Two-step quota widening attack: zero-quota save -> unlimited save must STAY max_jumps=0
  const impZero = JSON.parse(b.sb_import_save(zeroJson));
  assert.equal(impZero.ok, true, impZero.error);
  assert.equal(impZero.state.max_jumps, 0);
  assert.equal(JSON.parse(b.sb_jump_date('2026-07-28')).ok, false);

  const impUnlimited = JSON.parse(b.sb_import_save(unlimitedJson));
  assert.equal(impUnlimited.ok, true, impUnlimited.error);
  assert.equal(impUnlimited.state.max_jumps, 0, 'two-step import must NOT widen active zero quota back to unlimited');
  assert.equal(JSON.parse(b.sb_jump_date('2026-07-28')).ok, false);

  // Post-2026-reveal report must NEVER set bf_confession_cancelled=true alongside bf_confession_revealed=true
  ok(b.sb_reset(0));
  ok(b.sb_jump_date('2026-07-28'));
  const revealed = ok(b.sb_sleep_minutes(40));
  assert.equal(revealed.world.bf_confession_revealed, true);
  assert.equal(revealed.world.bf_confession_cancelled, false);
  const afterFwd = ok(b.sb_forward('m_bf_1', 'teacher'));
  assert.equal(afterFwd.world.bf_confession_revealed, true);
  assert.equal(afterFwd.world.bf_confession_cancelled, false);

  // Exact 2012-07-28 23:59 DeadlineSeal boundary: AutoEventsFirst locks capsules at 23:59 first,
  // so ForwardMessage/UseMemory completing at 23:59 MUST NOT cancel confession
  ok(b.sb_reset(0));
  ok(b.sb_advance_minutes(596)); // 23:56
  const atDeadlineFwd = ok(b.sb_forward('m_bf_1', 'teacher')); // completes at 23:59
  assert.equal(atDeadlineFwd.current_time, '2012-07-28 23:59');
  assert.equal(atDeadlineFwd.world.capsule_status, 'expired');
  assert.equal(atDeadlineFwd.world.bf_confession_cancelled, false);

  ok(b.sb_reset(0));
  ok(b.sb_talk('best_friend', 'probe_secret')); // 14:05
  ok(b.sb_advance_minutes(590)); // 23:55
  const atDeadlineMem = ok(b.sb_use_memory('best_friend_confess', 'group')); // completes at 23:59
  assert.equal(atDeadlineMem.current_time, '2012-07-28 23:59');
  assert.equal(atDeadlineMem.world.capsule_status, 'expired');
  assert.equal(atDeadlineMem.world.bf_confession_cancelled, false);

  // Post-seal asking DeskMate must block risk-free StartColaBet
  ok(b.sb_reset(0));
  ok(b.sb_write_capsule('西瓜', ''));
  ok(b.sb_seal_capsule());
  ok(b.sb_talk('desk_mate', 'probe_secret'));
  assert.equal(JSON.parse(b.sb_make_bet()).ok, false, 'post-seal DeskMate ask must reject risk-free bet');
});

await probeAsync('40. guide_store preserves unmerged write-ahead logs on 10000-node truncation & stops post-clear resurrection', async () => {
  const storageKey = 'mbt_sandbox_player_guide_v3';
  const tabLogPrefix = 'mbt_sandbox_guide_tab_v3:';
  const lockName = 'mbt_sandbox_guide_v3_lock';

  // Build a 9,999-node primary guide so peer + current actions cross MAX_GUIDE_NODES (10,000)
  const full = createEmptyGuide();
  let cur = 'root';
  for (let i = 1; i <= 9998; i++) {
    const id = `n${i}`;
    full.nodes[id] = { id, parentId: cur, kind: 'action', stepKey: `k${i}`, label: `step ${i}`, children: [] };
    full.nodes[cur].children.push(id);
    cur = id;
  }
  full.nextId = 9999;

  const peerKey = `${tabLogPrefix}peer_overflow`;
  const storage = makeMockStorage({
    [storageKey]: JSON.stringify(full),
    [peerKey]: JSON.stringify({
      updatedAt: 1000,
      entries: [{ sig: 'p1', actions: [{ key: 'peer_1', label: '同伴分支1' }, { key: 'peer_2', label: '同伴分支2' }], outcome: null }],
    }),
  });

  let asyncTruncated = false;
  const ctrl = createGuideController({
    storage,
    locks: makeMockLocks(),
    storageKey,
    tabLogPrefix,
    lockName,
    now: () => 20000,
    onCompaction: (cRes) => {
      if (cRes && cRes.truncated) asyncTruncated = true;
    },
  });

  const recRes = ctrl.recordPath([{ key: 'local_over', label: '本页超限动作' }]);
  assert.equal(recRes.ok, true);
  assert.equal(recRes.truncated, true);
  await ctrl.flush();
  assert.equal(asyncTruncated, true);
  // Both peer and local write-ahead logs MUST be preserved (NOT swept) when merge truncated!
  assert.ok(storage.getItem(peerKey) !== null, 'unmerged peer write-ahead log must not be deleted on truncation');
  assert.ok(storage.getItem(ctrl.tabKey) !== null, 'unmerged local write-ahead log must not be deleted on truncation');

  // Removing an absent primary generates no event. The log event may also arrive after the lock.
  for (const notice of ['primary removed', 'log removed', 'event delayed']) {
    const storage = makeMockStorage();
    const locks = makeMockLocks();
    const writer = createGuideController({ storage, locks, lockName });
    if (notice === 'primary removed') {
      writer.recordPath([{ key: 'seed', label: '已有分支' }]);
      await writer.flush();
    }
    let release;
    locks.request(lockName, () => new Promise(resolve => { release = resolve; }));
    assert.equal(writer.recordPath([{ key: 'old', label: '清空前旧分支' }]).ok, true);
    await Promise.resolve();
    assert.equal(storage.getItem(STORAGE_KEYS.guide) !== null, notice === 'primary removed');
    assert.notEqual(storage.getItem(writer.tabKey), null);

    clearDemoStorage({ storage });
    if (notice !== 'event delayed') writer.reloadFromStorage(notice === 'primary removed');
    release();
    await writer.flush();
    assert.equal(storage.getItem(STORAGE_KEYS.guide), null, notice);
    assert.equal(storage.getItem(writer.tabKey), null);
    assert.deepEqual(writer.getGuide().nodes.root.children, []);

    assert.equal(writer.recordPath([{ key: 'fresh', label: '清空后新分支' }]).ok, true);
    await writer.flush();
    const after = JSON.parse(storage.getItem(STORAGE_KEYS.guide));
    assert.deepEqual(after.nodes.root.children.map(id => after.nodes[id].stepKey), ['fresh']);
    assert.equal(storage.getItem(writer.tabKey), null);
  }

  // A fresh write may land before either the old lock callback or the primary deletion event.
  const shared = makeMockStorage();
  const writer = createGuideController({ storage: shared, locks: makeMockLocks() });
  writer.recordPath([{ key: 'seed', label: '已有分支' }]);
  await writer.flush();
  writer.recordPath([{ key: 'old', label: '清空前旧分支' }]);
  clearDemoStorage({ storage: shared });
  writer.recordPath([{ key: 'fresh', label: '清空后新分支' }]);
  writer.reloadFromStorage(true);
  await writer.flush();
  const fresh = JSON.parse(shared.getItem(STORAGE_KEYS.guide));
  assert.deepEqual(fresh.nodes.root.children.map(id => fresh.nodes[id].stepKey), ['fresh']);
  assert.equal(shared.getItem(writer.tabKey), null);
});

process.exitCode = failures ? 1 : 0;

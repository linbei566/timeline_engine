// Host-side Layer 3 (Cross-Save Player Guide) and v1 -> v2 storage migration utilities.
// Pure standard ESM so it runs directly in the browser AND in Node verification scripts.

export const STORAGE_KEYS = {
  saveA: 'mbt_timeline_slot_A_v2',
  saveB: 'mbt_timeline_slot_B_v2',
  guide: 'mbt_timeline_player_guide_v2',
};

export const LEGACY_KEYS = {
  saveA: 'mbt_timeline_slot_A_v1',
  saveB: 'mbt_timeline_slot_B_v1',
  guide: 'mbt_timeline_player_guide_v1',
};

export const GUIDE_TAB_LOG_PREFIX = 'mbt_timeline_guide_tab_v2:';
export const MAX_GUIDE_NODES = 10000;

function defaultStorage() {
  return typeof globalThis !== 'undefined' ? globalThis.localStorage : null;
}

export function safeStorageSet(key, value, storage = defaultStorage()) {
  if (!storage) {
    return { ok: false, error: '当前环境不支持本地存储' };
  }
  try {
    storage.setItem(key, value);
    return { ok: true };
  } catch (err) {
    return {
      ok: false,
      error: err && err.message ? err.message : '浏览器本地存储写入失败',
    };
  }
}

export function safeStorageGet(key, storage = defaultStorage()) {
  if (!storage) return null;
  try {
    return storage.getItem(key);
  } catch {
    return null;
  }
}

export function safeStorageRemove(key, storage = defaultStorage()) {
  if (!storage) return;
  try {
    storage.removeItem(key);
  } catch {
    // ignore
  }
}

export function listStorageKeys(storage = defaultStorage()) {
  if (!storage) return [];
  const keys = [];
  try {
    for (let i = 0; i < storage.length; i++) {
      const k = storage.key(i);
      if (typeof k === 'string') keys.push(k);
    }
  } catch {
    // ignore
  }
  return keys;
}

export function createEmptyGuide() {
  return {
    version: 2,
    rev: 0,
    rootId: 'root',
    nextId: 1,
    nodes: {
      root: {
        id: 'root',
        parentId: null,
        kind: 'root',
        stepKey: 'root',
        label: '2012-07-27 起点',
        children: [],
      },
    },
  };
}

export function isValidGuideShape(parsed) {
  return Boolean(
    parsed &&
      typeof parsed === 'object' &&
      parsed.nodes &&
      typeof parsed.nodes === 'object' &&
      parsed.nodes.root &&
      typeof parsed.nodes.root === 'object',
  );
}

/**
 * Ensure a child node exists under `parentId` keyed structurally by `(kind, stepKey)`.
 * Enforces `MAX_GUIDE_NODES` cleanly (reporting `{ id, truncated }` rather than silently truncating deep paths).
 */
export function ensureChildInGuide(guide, parentId, kind, stepKey, label) {
  const parent = guide.nodes[parentId];
  if (!parent || !Array.isArray(parent.children)) {
    return { id: parentId, truncated: false };
  }

  for (const existingId of parent.children) {
    const existing = guide.nodes[existingId];
    if (existing && existing.kind === kind && existing.stepKey === stepKey) {
      existing.label = label;
      return { id: existingId, truncated: false };
    }
  }

  if (Object.keys(guide.nodes).length >= MAX_GUIDE_NODES) {
    guide._truncated = true;
    return { id: parentId, truncated: true };
  }

  const id = `n${guide.nextId++}`;
  guide.nodes[id] = {
    id,
    parentId,
    kind,
    stepKey,
    label,
    children: [],
  };
  parent.children.push(id);
  return { id, truncated: false };
}

/**
 * Iterative, cycle-safe guide sanitizer with NO artificial depth-64 truncation.
 * Accepts both v1 (label-keyed) and v2 (stepKey-keyed) guide structures.
 */
export function sanitizeGuide(parsed) {
  if (!isValidGuideShape(parsed)) {
    return createEmptyGuide();
  }
  const clean = createEmptyGuide();
  if (Number.isInteger(parsed.rev) && parsed.rev >= 0) {
    clean.rev = parsed.rev;
  }

  const visited = new Set(['root']);
  const stack = [{ srcId: 'root', dstId: 'root' }];

  while (stack.length > 0) {
    const { srcId, dstId } = stack.pop();
    const srcNode = parsed.nodes[srcId];
    if (!srcNode || typeof srcNode !== 'object') continue;
    const children = Array.isArray(srcNode.children) ? srcNode.children : [];

    // Push in reverse so child order matches original left-to-right insertion order
    const nextFrames = [];
    for (const childId of children) {
      if (typeof childId !== 'string' || visited.has(childId)) continue;
      const child = parsed.nodes[childId];
      if (!child || typeof child !== 'object') continue;
      if (typeof child.label !== 'string' || typeof child.kind !== 'string') continue;
      visited.add(childId);
      const stepKey = typeof child.stepKey === 'string' ? child.stepKey : child.label;
      const res = ensureChildInGuide(clean, dstId, child.kind, stepKey, child.label);
      if (res.truncated) break;
      nextFrames.push({ srcId: childId, dstId: res.id });
    }
    for (let i = nextFrames.length - 1; i >= 0; i--) {
      stack.push(nextFrames[i]);
    }
  }

  return clean;
}

/**
 * Iterative, cycle-safe merge of `source` guide tree into `target` guide tree.
 */
export function mergeGuideInto(target, source) {
  if (!isValidGuideShape(source)) return;
  if (Number.isInteger(source.rev) && source.rev > (target.rev || 0)) {
    target.rev = source.rev;
  }

  const visited = new Set(['root']);
  const stack = [{ srcId: 'root', dstId: 'root' }];

  while (stack.length > 0) {
    const { srcId, dstId } = stack.pop();
    const srcNode = source.nodes[srcId];
    if (!srcNode || !Array.isArray(srcNode.children)) continue;

    const nextFrames = [];
    for (const childId of srcNode.children) {
      if (typeof childId !== 'string' || visited.has(childId)) continue;
      const child = source.nodes[childId];
      if (!child || typeof child !== 'object') continue;
      visited.add(childId);
      const res = ensureChildInGuide(
        target,
        dstId,
        child.kind,
        typeof child.stepKey === 'string' ? child.stepKey : child.label,
        child.label,
      );
      if (res.truncated) break;
      nextFrames.push({ srcId: childId, dstId: res.id });
    }
    for (let i = nextFrames.length - 1; i >= 0; i--) {
      stack.push(nextFrames[i]);
    }
  }
}

export function applyPathToGuide(guide, actions, witnessedOutcome = null) {
  let cursor = guide.rootId;
  let truncated = false;
  for (const act of actions) {
    const res = ensureChildInGuide(guide, cursor, 'action', act.key, act.label);
    cursor = res.id;
    if (res.truncated) {
      truncated = true;
      break;
    }
  }
  if (!truncated && witnessedOutcome) {
    const res = ensureChildInGuide(
      guide,
      cursor,
      'outcome',
      witnessedOutcome.fact_id,
      witnessedOutcome.summary,
    );
    if (res.truncated) truncated = true;
  }
  return { truncated };
}

function serializeGuideForDisk(guide) {
  return JSON.stringify({
    version: 2,
    rev: Number.isInteger(guide.rev) ? guide.rev : 0,
    rootId: 'root',
    nextId: guide.nextId,
    nodes: guide.nodes,
  });
}

function loadRawPrimaryGuide(storage) {
  const raw = safeStorageGet(STORAGE_KEYS.guide, storage);
  if (!raw) return createEmptyGuide();
  try {
    return sanitizeGuide(JSON.parse(raw));
  } catch {
    return createEmptyGuide();
  }
}

/**
 * Load unified guide by combining the primary snapshot AND all per-tab append logs.
 * Guarantees zero lost branches even if two tabs wrote concurrently without Web Locks.
 */
export function loadMergedGuide(storage = defaultStorage()) {
  const merged = loadRawPrimaryGuide(storage);
  const keys = listStorageKeys(storage);
  for (const key of keys) {
    if (!key.startsWith(GUIDE_TAB_LOG_PREFIX)) continue;
    const raw = safeStorageGet(key, storage);
    if (!raw) continue;
    try {
      const log = JSON.parse(raw);
      if (!log || !Array.isArray(log.entries)) continue;
      for (const entry of log.entries) {
        if (!entry || !Array.isArray(entry.actions)) continue;
        applyPathToGuide(merged, entry.actions, entry.outcome || null);
      }
    } catch {
      // ignore corrupted peer tab entry
    }
  }
  return merged;
}

/**
 * Create a multi-tab-safe guide controller:
 * - Each tab writes its own experienced path entries to a disjoint per-tab log key so
 *   concurrent/interleaved tabs can NEVER overwrite each other's branches even without locks.
 * - Also compacts into the primary `STORAGE_KEYS.guide` key inside `navigator.locks` (when available)
 *   with monotonic `rev` checking so primary storage stays canonical and up to date.
 */
export function createGuideController({
  storage = defaultStorage(),
  locks = typeof globalThis !== 'undefined' && globalThis.navigator
    ? globalThis.navigator.locks
    : null,
  tabId = `t_${Date.now().toString(36)}_${Math.random().toString(36).slice(2, 8)}`,
} = {}) {
  const tabKey = `${GUIDE_TAB_LOG_PREFIX}${tabId}`;
  let localEntries = [];
  let guide = loadMergedGuide(storage);
  let writeChain = Promise.resolve();

  function compactOnceSync() {
    // 1. Persist this tab's own append-only entries to its disjoint key FIRST
    if (localEntries.length > 0) {
      const tabWrite = safeStorageSet(
        tabKey,
        JSON.stringify({ updatedAt: Date.now(), entries: localEntries }),
        storage,
      );
      if (!tabWrite.ok) {
        return { ok: false, error: tabWrite.error, guide };
      }
    }

    // 2. Read-merge-write primary guide with optimistic rev bump & verification
    let lastErr = null;
    for (let attempt = 0; attempt < 3; attempt++) {
      const diskPrimary = loadRawPrimaryGuide(storage);
      const merged = loadMergedGuide(storage);
      mergeGuideInto(merged, guide);
      merged.rev = Math.max(diskPrimary.rev || 0, merged.rev || 0) + 1;

      const writeRes = safeStorageSet(
        STORAGE_KEYS.guide,
        serializeGuideForDisk(merged),
        storage,
      );
      if (!writeRes.ok) {
        lastErr = writeRes.error;
        break;
      }

      // Verify our revision landed (if another tab raced synchronously, retry merge)
      const checkPrimary = loadRawPrimaryGuide(storage);
      if (checkPrimary.rev === merged.rev) {
        guide = loadMergedGuide(storage);
        return { ok: true, guide, truncated: Boolean(guide._truncated) };
      }
    }

    guide = loadMergedGuide(storage);
    return {
      ok: false,
      error: lastErr || '并发写入冲突，已保留本页记录等待同步',
      guide,
    };
  }

  function recordPath(actions, witnessedOutcome = null) {
    const cleanActions = actions.map((a) => ({
      key: String(a.key),
      label: String(a.label),
    }));
    const cleanOutcome = witnessedOutcome
      ? {
          fact_id: String(witnessedOutcome.fact_id),
          summary: String(witnessedOutcome.summary),
        }
      : null;

    // Deduplicate identical consecutive entries within this tab's append log
    const sig = JSON.stringify({ a: cleanActions, o: cleanOutcome });
    if (!localEntries.some((e) => e.sig === sig)) {
      localEntries.push({ sig, actions: cleanActions, outcome: cleanOutcome });
    }
    const { truncated } = applyPathToGuide(guide, cleanActions, cleanOutcome);

    // Run synchronous disjoint-key write + primary compaction immediately so state is durable right away,
    // and ALSO serialize a locked compaction pass when Web Locks are available.
    const syncResult = compactOnceSync();
    if (locks && typeof locks.request === 'function') {
      writeChain = writeChain
        .then(() =>
          locks.request('mbt_timeline_guide_v2_lock', async () => {
            compactOnceSync();
          }),
        )
        .catch(() => {
          // ignore lock rejection; synchronous tab log already preserved branches
        });
    }
    return {
      ok: syncResult.ok,
      error: syncResult.error,
      truncated: truncated || Boolean(syncResult.truncated),
      guide,
    };
  }

  function reloadFromStorage(clearedExternally = false) {
    if (clearedExternally) {
      localEntries = [];
      guide = createEmptyGuide();
      return guide;
    }
    guide = loadMergedGuide(storage);
    return guide;
  }

  function resetLocal() {
    localEntries = [];
    guide = createEmptyGuide();
    return guide;
  }

  return {
    tabId,
    tabKey,
    getGuide: () => guide,
    recordPath,
    reloadFromStorage,
    resetLocal,
    flush: () => writeChain,
  };
}

/**
 * Lossless v1 -> v2 migration on startup:
 * - Slots A/B: validates and upgrades `0.1.0` -> `0.2.0` via `migrateSlotSave`; writes v2 while
 *   keeping v1 as backup. Incompatible legacy saves are reported clearly and NEVER deleted.
 * - Guide: sanitizes v1 guide to v2; only deletes legacy v1 guide AFTER v2 write succeeds.
 */
export function migrateLegacyStorage({
  storage = defaultStorage(),
  migrateSlotSave,
}) {
  const migrated = [];
  const warnings = [];
  const unmigratedKeys = [];

  // 1. Migrate Save Slots A & B (keep legacy v1 keys intact as backup)
  const slots = [
    { name: 'A', legacyKey: LEGACY_KEYS.saveA, nextKey: STORAGE_KEYS.saveA },
    { name: 'B', legacyKey: LEGACY_KEYS.saveB, nextKey: STORAGE_KEYS.saveB },
  ];
  for (const slot of slots) {
    const existingV2 = safeStorageGet(slot.nextKey, storage);
    const rawV1 = safeStorageGet(slot.legacyKey, storage);
    if (existingV2 != null || rawV1 == null) continue;

    let parsed;
    try {
      parsed = JSON.parse(rawV1);
    } catch {
      unmigratedKeys.push(slot.legacyKey);
      warnings.push(
        `检测到旧版 ${slot.name} 档但 JSON 损坏，未迁移且原旧档已保留未删除。`,
      );
      continue;
    }
    if (!parsed || typeof parsed.saveJson !== 'string') {
      unmigratedKeys.push(slot.legacyKey);
      warnings.push(
        `检测到旧版 ${slot.name} 档但缺少有效存档正文，未迁移且原旧档已保留未删除。`,
      );
      continue;
    }

    let migRes;
    try {
      migRes = migrateSlotSave(parsed.saveJson);
    } catch (err) {
      migRes = { ok: false, error: err && err.message ? err.message : String(err) };
    }
    if (!migRes || !migRes.ok || typeof migRes.save_json !== 'string') {
      unmigratedKeys.push(slot.legacyKey);
      warnings.push(
        `检测到旧版 ${slot.name} 档但不兼容当前规则（${migRes?.error || '校验失败'}），未迁移且原旧档已保留未删除。`,
      );
      continue;
    }

    const upgradedRecord = {
      savedTime: typeof parsed.savedTime === 'string' ? parsed.savedTime : '未知时刻',
      saveJson: migRes.save_json,
    };
    const writeRes = safeStorageSet(
      slot.nextKey,
      JSON.stringify(upgradedRecord),
      storage,
    );
    if (!writeRes.ok) {
      unmigratedKeys.push(slot.legacyKey);
      warnings.push(
        `检测到旧版 ${slot.name} 档但写入新版存储失败（${writeRes.error}），原旧档已保留未删除。`,
      );
      continue;
    }
    migrated.push(`${slot.name} 档`);
  }

  // 2. Migrate Layer 3 Player Guide (delete v1 ONLY after v2 write succeeds)
  const existingGuideV2 = safeStorageGet(STORAGE_KEYS.guide, storage);
  const rawGuideV1 = safeStorageGet(LEGACY_KEYS.guide, storage);
  if (existingGuideV2 == null && rawGuideV1 != null) {
    let parsedGuide;
    try {
      parsedGuide = JSON.parse(rawGuideV1);
    } catch {
      unmigratedKeys.push(LEGACY_KEYS.guide);
      warnings.push('检测到旧版玩家攻略但 JSON 损坏，未迁移且原数据已保留未删除。');
      parsedGuide = null;
    }
    if (parsedGuide !== null) {
      if (!isValidGuideShape(parsedGuide)) {
        unmigratedKeys.push(LEGACY_KEYS.guide);
        warnings.push('检测到旧版玩家攻略但结构异常，未迁移且原数据已保留未删除。');
      } else {
        const cleanV2 = sanitizeGuide(parsedGuide);
        cleanV2.rev = 1;
        const writeRes = safeStorageSet(
          STORAGE_KEYS.guide,
          serializeGuideForDisk(cleanV2),
          storage,
        );
        if (!writeRes.ok) {
          unmigratedKeys.push(LEGACY_KEYS.guide);
          warnings.push(
            `检测到旧版玩家攻略但写入新版存储失败（${writeRes.error}），原数据已保留未删除。`,
          );
        } else {
          safeStorageRemove(LEGACY_KEYS.guide, storage);
          migrated.push('玩家攻略');
        }
      }
    }
  }

  return { migrated, warnings, unmigratedKeys };
}

/**
 * Clear active demo storage while sparing any unmigrated legacy v1 keys so the user
 * never accidentally destroys their only legacy backup.
 */
export function clearDemoStorage({
  storage = defaultStorage(),
  unmigratedKeys = [],
} = {}) {
  const protectedSet = new Set(unmigratedKeys);
  safeStorageRemove(STORAGE_KEYS.saveA, storage);
  safeStorageRemove(STORAGE_KEYS.saveB, storage);
  safeStorageRemove(STORAGE_KEYS.guide, storage);

  for (const key of listStorageKeys(storage)) {
    if (key.startsWith(GUIDE_TAB_LOG_PREFIX)) {
      safeStorageRemove(key, storage);
    }
  }

  for (const legacyKey of Object.values(LEGACY_KEYS)) {
    if (!protectedSet.has(legacyKey)) {
      safeStorageRemove(legacyKey, storage);
    }
  }

  return { sparedLegacyCount: protectedSet.size };
}

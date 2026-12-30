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
export const STALE_TAB_LOG_MS = 5000;
export const MAX_PEER_TAB_LOGS = 4;

let instanceCounter = 0;

function defaultStorage() {
  return typeof globalThis !== 'undefined' ? globalThis.localStorage : null;
}

/**
 * Generate a strictly unique per-page-instance writer ID.
 * Intentionally does NOT read/store in `sessionStorage`, because duplicating a tab or
 * calling `window.open()` clones `sessionStorage` across two live pages and would otherwise
 * cause both pages to collide on the same write-ahead `tabKey`.
 */
function createPageInstanceId() {
  instanceCounter += 1;
  try {
    if (
      typeof globalThis !== 'undefined' &&
      globalThis.crypto &&
      typeof globalThis.crypto.randomUUID === 'function'
    ) {
      return `p_${globalThis.crypto.randomUUID().replace(/-/g, '').slice(0, 12)}_${instanceCounter.toString(36)}`;
    }
  } catch {
    // ignore crypto restrictions
  }
  return `p_${Date.now().toString(36)}_${instanceCounter.toString(36)}_${Math.random().toString(36).slice(2, 10)}`;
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
    lastWriter: '',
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
      Object.hasOwn(parsed.nodes, 'root') &&
      parsed.nodes.root &&
      typeof parsed.nodes.root === 'object',
  );
}

/**
 * Infer canonical v2 `(stepKey, legacyKey)` for legacy v1 guide nodes that lacked `stepKey`:
 * - Known Time Capsule action labels map directly to MoonBit's canonical `action_key`.
 * - Legacy v1 outcome IDs (`...::out:<fact_id>`) extract `<fact_id>` directly.
 * - Any remaining custom/unrecognized legacy node keeps `legacyKey: true` so the first matching
 *   canonical record upgrades it in-place rather than creating a duplicate sibling.
 */
export function inferLegacyStepKey(srcId, child) {
  if (typeof child.stepKey === 'string') {
    return {
      stepKey: child.stepKey,
      legacyKey: Boolean(child.legacyKey),
    };
  }
  const label = child.label;
  if (child.kind === 'action') {
    if (label === '问同桌最爱吃什么') {
      return { stepKey: 'ask_favorite', legacyKey: false };
    }
    if (label === '封存时间胶囊') {
      return { stepKey: 'seal_capsule', legacyKey: false };
    }
    if (label === '和同桌打赌一瓶可乐') {
      return { stepKey: 'make_bet', legacyKey: false };
    }
    const ansMatch = /^写下答案「([\s\S]*)」$/.exec(label);
    if (ansMatch) {
      return { stepKey: `write_answer:${JSON.stringify(ansMatch[1])}`, legacyKey: false };
    }
    const sleepMatch = /^睡 (\d+) 天$/.exec(label);
    if (sleepMatch) {
      return { stepKey: `sleep_days:${sleepMatch[1]}`, legacyKey: false };
    }
    return { stepKey: label, legacyKey: true };
  }
  if (child.kind === 'outcome') {
    if (typeof srcId === 'string') {
      const marker = '::out:';
      const idx = srcId.lastIndexOf(marker);
      if (idx !== -1) {
        const factId = srcId.slice(idx + marker.length);
        if (factId) return { stepKey: factId, legacyKey: false };
      }
    }
    return { stepKey: label, legacyKey: true };
  }
  return { stepKey: label, legacyKey: true };
}

/**
 * Lazily build non-enumerable O(1) lookup maps on a parent node so wide branches
 * (thousands of direct children) never degrade to O(K^2) linear scans, while remaining
 * completely invisible to `JSON.stringify`.
 */
function ensureParentIndices(guide, parent) {
  if (parent._childIndex instanceof Map && parent._legacyIndex instanceof Map) {
    return { childIndex: parent._childIndex, legacyIndex: parent._legacyIndex };
  }
  const childIndex = new Map();
  const legacyIndex = new Map();
  if (Array.isArray(parent.children)) {
    for (const cid of parent.children) {
      if (typeof cid !== 'string' || !Object.hasOwn(guide.nodes, cid)) continue;
      const c = guide.nodes[cid];
      if (!c || typeof c !== 'object') continue;
      const ck = `${c.kind}\0${c.stepKey}`;
      if (!childIndex.has(ck)) childIndex.set(ck, cid);
      if (c.legacyKey === true) {
        const lk = `${c.kind}\0${c.label}`;
        if (!legacyIndex.has(lk)) legacyIndex.set(lk, cid);
      }
    }
  }
  Object.defineProperty(parent, '_childIndex', {
    value: childIndex,
    writable: true,
    enumerable: false,
    configurable: true,
  });
  Object.defineProperty(parent, '_legacyIndex', {
    value: legacyIndex,
    writable: true,
    enumerable: false,
    configurable: true,
  });
  return { childIndex, legacyIndex };
}

/**
 * Ensure a child node exists under `parentId` keyed structurally by `(kind, stepKey)` in O(1).
 * Upgrades matching `legacyKey` nodes in-place so migrated v1 nodes never split into duplicate branches.
 * Enforces `MAX_GUIDE_NODES` cleanly (reporting `{ id, truncated }` rather than silently dropping deep paths).
 */
export function ensureChildInGuide(
  guide,
  parentId,
  kind,
  stepKey,
  label,
  legacyKey = false,
) {
  if (typeof parentId !== 'string' || !Object.hasOwn(guide.nodes, parentId)) {
    return { id: parentId, truncated: false };
  }
  const parent = guide.nodes[parentId];
  if (!parent || !Array.isArray(parent.children)) {
    return { id: parentId, truncated: false };
  }

  const { childIndex, legacyIndex } = ensureParentIndices(guide, parent);
  const canonicalKey = `${kind}\0${stepKey}`;
  const existingId = childIndex.get(canonicalKey);
  if (existingId !== undefined && Object.hasOwn(guide.nodes, existingId)) {
    const existing = guide.nodes[existingId];
    if (existing && existing.kind === kind && existing.stepKey === stepKey) {
      existing.label = label;
      if (!legacyKey && existing.legacyKey) {
        legacyIndex.delete(`${existing.kind}\0${existing.label}`);
        delete existing.legacyKey;
      }
      return { id: existingId, truncated: false };
    }
  }

  // Upgrade unrecognized legacy fallback node in-place when canonical record arrives
  if (!legacyKey) {
    const legacyLookupKey = `${kind}\0${label}`;
    const legacyId = legacyIndex.get(legacyLookupKey);
    if (legacyId !== undefined && Object.hasOwn(guide.nodes, legacyId)) {
      const existing = guide.nodes[legacyId];
      if (
        existing &&
        existing.legacyKey === true &&
        existing.kind === kind &&
        existing.label === label
      ) {
        childIndex.delete(`${existing.kind}\0${existing.stepKey}`);
        legacyIndex.delete(legacyLookupKey);
        existing.stepKey = stepKey;
        delete existing.legacyKey;
        childIndex.set(canonicalKey, legacyId);
        return { id: legacyId, truncated: false };
      }
    }
  }

  const nodeCount =
    typeof guide._nodeCount === 'number'
      ? guide._nodeCount
      : (guide._nodeCount = Object.keys(guide.nodes).length);
  if (nodeCount >= MAX_GUIDE_NODES) {
    guide._truncated = true;
    return { id: parentId, truncated: true };
  }

  const id = `n${guide.nextId++}`;
  const node = {
    id,
    parentId,
    kind,
    stepKey,
    label,
    children: [],
  };
  if (legacyKey) {
    node.legacyKey = true;
  }
  guide.nodes[id] = node;
  guide._nodeCount = nodeCount + 1;
  parent.children.push(id);
  childIndex.set(canonicalKey, id);
  if (legacyKey) {
    const lk = `${kind}\0${label}`;
    if (!legacyIndex.has(lk)) legacyIndex.set(lk, id);
  }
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
  if (typeof parsed.lastWriter === 'string') {
    clean.lastWriter = parsed.lastWriter;
  }

  const visited = new Set(['root']);
  const stack = [{ srcId: 'root', dstId: 'root' }];

  while (stack.length > 0) {
    const { srcId, dstId } = stack.pop();
    if (!Object.hasOwn(parsed.nodes, srcId)) continue;
    const srcNode = parsed.nodes[srcId];
    if (!srcNode || typeof srcNode !== 'object') continue;
    const children = Array.isArray(srcNode.children) ? srcNode.children : [];

    // Push in reverse so child order matches original left-to-right insertion order
    const nextFrames = [];
    for (const childId of children) {
      if (
        typeof childId !== 'string' ||
        visited.has(childId) ||
        !Object.hasOwn(parsed.nodes, childId)
      ) {
        continue;
      }
      const child = parsed.nodes[childId];
      if (!child || typeof child !== 'object') continue;
      if (typeof child.label !== 'string' || typeof child.kind !== 'string') continue;
      visited.add(childId);
      const { stepKey, legacyKey } = inferLegacyStepKey(childId, child);
      const res = ensureChildInGuide(
        clean,
        dstId,
        child.kind,
        stepKey,
        child.label,
        legacyKey,
      );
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
    if (!Object.hasOwn(source.nodes, srcId)) continue;
    const srcNode = source.nodes[srcId];
    if (!srcNode || !Array.isArray(srcNode.children)) continue;

    const nextFrames = [];
    for (const childId of srcNode.children) {
      if (
        typeof childId !== 'string' ||
        visited.has(childId) ||
        !Object.hasOwn(source.nodes, childId)
      ) {
        continue;
      }
      const child = source.nodes[childId];
      if (!child || typeof child !== 'object') continue;
      if (typeof child.label !== 'string' || typeof child.kind !== 'string') continue;
      visited.add(childId);
      const { stepKey, legacyKey } = inferLegacyStepKey(childId, child);
      const res = ensureChildInGuide(
        target,
        dstId,
        child.kind,
        stepKey,
        child.label,
        legacyKey,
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
  if (Array.isArray(actions)) {
    for (const act of actions) {
      if (
        !act ||
        typeof act !== 'object' ||
        typeof act.key !== 'string' ||
        typeof act.label !== 'string'
      ) {
        continue;
      }
      const res = ensureChildInGuide(guide, cursor, 'action', act.key, act.label, false);
      cursor = res.id;
      if (res.truncated) {
        truncated = true;
        break;
      }
    }
  }
  if (
    !truncated &&
    witnessedOutcome &&
    typeof witnessedOutcome === 'object' &&
    typeof witnessedOutcome.fact_id === 'string' &&
    typeof witnessedOutcome.summary === 'string'
  ) {
    const res = ensureChildInGuide(
      guide,
      cursor,
      'outcome',
      witnessedOutcome.fact_id,
      witnessedOutcome.summary,
      false,
    );
    if (res.truncated) truncated = true;
  }
  return { truncated };
}

function serializeGuideForDisk(guide) {
  return JSON.stringify({
    version: 2,
    rev: Number.isInteger(guide.rev) ? guide.rev : 0,
    lastWriter: typeof guide.lastWriter === 'string' ? guide.lastWriter : '',
    rootId: 'root',
    nextId: guide.nextId,
    nodes: guide.nodes,
  });
}

function loadRawPrimaryGuide(storage, storageKey = STORAGE_KEYS.guide) {
  const raw = safeStorageGet(storageKey, storage);
  if (!raw) return createEmptyGuide();
  try {
    return sanitizeGuide(JSON.parse(raw));
  } catch {
    return createEmptyGuide();
  }
}

/**
 * Load unified guide by combining the primary snapshot AND all active per-tab logs.
 * Guarantees zero lost branches even if a peer tab crashed mid-compaction or wrote concurrently.
 */
export function loadMergedGuide(
  storage = defaultStorage(),
  storageKey = STORAGE_KEYS.guide,
  tabLogPrefix = GUIDE_TAB_LOG_PREFIX,
) {
  const merged = loadRawPrimaryGuide(storage, storageKey);
  const keys = listStorageKeys(storage);
  for (const key of keys) {
    if (!key.startsWith(tabLogPrefix)) continue;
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
 * Create a multi-tab-safe, storage-bounded guide controller:
 * - Generates a fresh unique per-page-instance writer ID (never inherited via `sessionStorage`
 *   on duplicated tabs or `window.open()`).
 * - Uses write-ahead per-page log keys for crash/race durability, then compacts into
 *   `storageKey` (strictly inside `navigator.locks` when available) and reclaims
 *   its own log + sweeps stale/excess already-merged peer logs so `localStorage` stays bounded.
 */
export function createGuideController({
  storage = defaultStorage(),
  locks = typeof globalThis !== 'undefined' && globalThis.navigator
    ? globalThis.navigator.locks
    : null,
  tabId = createPageInstanceId(),
  now = () => Date.now(),
  storageKey = STORAGE_KEYS.guide,
  tabLogPrefix = GUIDE_TAB_LOG_PREFIX,
  lockName = 'mbt_timeline_guide_v2_lock',
  onCompaction = null,
} = {}) {
  const tabKey = `${tabLogPrefix}${tabId}`;
  let localEntries = [];
  let logPublished = false;
  let guide = loadMergedGuide(storage, storageKey, tabLogPrefix);
  let writeChain = Promise.resolve();
  let clearEpoch = 0;

  function pruneCompactedLocalEntries(currentTime) {
    if (localEntries.length === 0) return;
    const kept = [];
    for (const entry of localEntries) {
      if (entry.compactedAt == null) {
        entry.compactedAt = currentTime;
      }
      if (currentTime - entry.compactedAt < STALE_TAB_LOG_MS) {
        kept.push(entry);
      }
    }
    localEntries = kept.length > 32 ? kept.slice(kept.length - 32) : kept;
    if (localEntries.length === 0) {
      logPublished = false;
      safeStorageRemove(tabKey, storage);
    } else {
      safeStorageSet(
        tabKey,
        JSON.stringify({ updatedAt: currentTime, entries: localEntries }),
        storage,
      );
    }
  }

  function sweepMergedPeerLogs(peerSnapshots, insideLock) {
    const currentTime = now();
    const sortedPeers = Array.from(peerSnapshots.entries()).sort(
      (a, b) => a[1].updatedAt - b[1].updatedAt,
    );
    let totalActiveLogs =
      sortedPeers.length + (insideLock || localEntries.length === 0 ? 0 : 1);
    for (const [peerKey, snap] of sortedPeers) {
      if (peerKey === tabKey) continue;
      const currentRaw = safeStorageGet(peerKey, storage);
      if (currentRaw !== snap.raw) {
        // Peer modified its log while we were compacting; leave it for next cycle
        continue;
      }
      const isStale = currentTime - snap.updatedAt >= STALE_TAB_LOG_MS;
      const overCap = totalActiveLogs > MAX_PEER_TAB_LOGS;
      if (insideLock || isStale || overCap) {
        safeStorageRemove(peerKey, storage);
        totalActiveLogs--;
      }
    }
  }

  // A peer can consume our log by compacting it, or delete it while
  // clearing the guide. Either way, its old entries must never be reissued.
  // The first write has no primary key yet, so no primary deletion event
  // is guaranteed. Check the log itself even if storage events are delayed.
  function logWasRemoved() {
    return logPublished && safeStorageGet(tabKey, storage) === null;
  }

  function compactOnceSync(insideLock = false) {
    if (insideLock && safeStorageGet(tabKey, storage) === null) {
      const current = reloadFromStorage();
      return { ok: true, guide: current, truncated: Boolean(current._truncated) };
    }

    // Read-merge-write primary guide with optimistic rev + lastWriter check
    let lastErr = null;
    for (let attempt = 0; attempt < 3; attempt++) {
      // Snapshot peer tab logs BEFORE merging so we only ever sweep logs whose exact snapshot was merged
      const peerSnapshots = new Map();
      for (const key of listStorageKeys(storage)) {
        if (!key.startsWith(tabLogPrefix) || key === tabKey) continue;
        const raw = safeStorageGet(key, storage);
        if (!raw) continue;
        let updatedAt = 0;
        try {
          const parsed = JSON.parse(raw);
          if (parsed && typeof parsed.updatedAt === 'number') {
            updatedAt = parsed.updatedAt;
          }
        } catch {
          updatedAt = 0;
        }
        peerSnapshots.set(key, { raw, updatedAt });
      }

      const diskPrimary = loadRawPrimaryGuide(storage, storageKey);
      const merged = loadMergedGuide(storage, storageKey, tabLogPrefix);
      // loadMergedGuide includes our durable entries. Never merge an
      // in-memory view that may still contain paths cleared in another tab.
      const wasTruncated = Boolean(merged._truncated);
      merged.rev = Math.max(diskPrimary.rev || 0, merged.rev || 0) + 1;
      merged.lastWriter = tabId;

      const writeRes = safeStorageSet(
        storageKey,
        serializeGuideForDisk(merged),
        storage,
      );
      if (!writeRes.ok) {
        lastErr = writeRes.error;
        break;
      }

      // Verify our revision & writer landed before reclaiming write-ahead logs
      const checkPrimary = loadRawPrimaryGuide(storage, storageKey);
      if (checkPrimary.rev === merged.rev && checkPrimary.lastWriter === tabId) {
        // Only reclaim local/peer write-ahead logs when merge completed WITHOUT hitting MAX_GUIDE_NODES.
        // If truncated, keep write-ahead logs intact so unmerged branches are never silently deleted.
        if (!wasTruncated) {
          if (insideLock) {
            // Under exclusive navigator.locks, primary write cannot race another tab: reclaim immediately
            localEntries = [];
            logPublished = false;
            safeStorageRemove(tabKey, storage);
          } else {
            // Without locks, keep fresh entries in tabKey during the race window so a concurrent
            // stale primary overwrite from another tab can never lose this branch.
            pruneCompactedLocalEntries(now());
          }
          // Sweep any stale/excess peer logs whose exact snapshot was merged
          sweepMergedPeerLogs(peerSnapshots, insideLock);
        }
        guide = loadMergedGuide(storage, storageKey, tabLogPrefix);
        return {
          ok: true,
          guide,
          truncated: wasTruncated || Boolean(guide._truncated),
        };
      }
    }

    guide = loadMergedGuide(storage, storageKey, tabLogPrefix);
    return {
      ok: false,
      error: lastErr || '并发写入冲突，已保留本页记录等待同步',
      guide,
      truncated: Boolean(guide._truncated),
    };
  }

  function recordPath(actions, witnessedOutcome = null) {
    if (logWasRemoved()) reloadFromStorage();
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

    const sig = JSON.stringify({ a: cleanActions, o: cleanOutcome });
    if (!localEntries.some((e) => e.sig === sig)) {
      localEntries.push({
        sig,
        actions: cleanActions,
        outcome: cleanOutcome,
        compactedAt: null,
      });
    }
    const { truncated } = applyPathToGuide(guide, cleanActions, cleanOutcome);

    // Publish once, synchronously. A queued worker may consume a log,
    // but must never recreate it from the entries captured before a clear.
    const tabWrite = safeStorageSet(
      tabKey,
      JSON.stringify({ updatedAt: now(), entries: localEntries }),
      storage,
    );
    if (!tabWrite.ok) {
      return {
        ok: false,
        error: tabWrite.error,
        truncated: truncated || Boolean(guide._truncated),
        guide,
      };
    }
    logPublished = true;
    if (locks && typeof locks.request === 'function') {
      const myEpoch = clearEpoch;
      writeChain = writeChain
        .then(() =>
          locks.request(lockName, async () => {
            if (clearEpoch !== myEpoch) {
              return { ok: true, guide, truncated: false };
            }
            const cRes = compactOnceSync(true);
            if (typeof onCompaction === 'function') {
              try {
                onCompaction(cRes);
              } catch {
                // ignore UI callback errors inside lock
              }
            }
            return cRes;
          }),
        )
        .catch(() => {
          // fallback if lock request fails; write-ahead tabKey already preserved durability
          return { ok: false, guide, truncated: Boolean(guide._truncated) };
        });
      return {
        ok: true,
        error: undefined,
        truncated: truncated || Boolean(guide._truncated),
        guide,
      };
    }

    const syncResult = compactOnceSync(false);
    return {
      ok: syncResult.ok,
      error: syncResult.error,
      truncated: truncated || Boolean(syncResult.truncated),
      guide,
    };
  }

  function reloadFromStorage(clearedExternally = false) {
    // A delayed primary removal must not cancel a newer, durable write.
    if (logWasRemoved() || (clearedExternally && !logPublished)) {
      clearEpoch += 1;
      localEntries = [];
      logPublished = false;
    }
    guide = loadMergedGuide(storage, storageKey, tabLogPrefix);
    return guide;
  }

  function resetLocal() {
    clearEpoch += 1;
    logPublished = false;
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
 * - Guide: sanitizes v1 guide to v2 with canonical stepKeys; if > MAX_GUIDE_NODES would truncate,
 *   warns and keeps v1 intact without deleting; otherwise deletes v1 ONLY after v2 write succeeds.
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

  // 2. Migrate Layer 3 Player Guide (reject silent truncation; delete v1 ONLY after lossless v2 write)
  const existingGuideV2 = safeStorageGet(STORAGE_KEYS.guide, storage);
  const rawGuideV1 = safeStorageGet(LEGACY_KEYS.guide, storage);
  if (existingGuideV2 == null && rawGuideV1 != null) {
    let parsedGuide;
    try {
      parsedGuide = JSON.parse(rawGuideV1);
    } catch {
      unmigratedKeys.push(LEGACY_KEYS.guide);
      warnings.push('检测到旧版玩家攻略但 JSON 损坏，未迁移且原数据已保留未删除。');
    }
    // A JSON literal null is a parsed, invalid guide, distinct from a
    // missing key and from a syntax error already reported above.
    if (parsedGuide !== undefined) {
      if (!isValidGuideShape(parsedGuide)) {
        unmigratedKeys.push(LEGACY_KEYS.guide);
        warnings.push('检测到旧版玩家攻略但结构异常，未迁移且原数据已保留未删除。');
      } else {
        const cleanV2 = sanitizeGuide(parsedGuide);
        if (cleanV2._truncated) {
          unmigratedKeys.push(LEGACY_KEYS.guide);
          warnings.push(
            `检测到旧版玩家攻略节点数超过上限（${MAX_GUIDE_NODES}），为避免截断丢失未自动覆盖，原旧数据已保留未删除。`,
          );
        } else {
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

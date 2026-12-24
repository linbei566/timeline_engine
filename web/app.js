import * as bridge from './gen/web_bridge.js';

const STORAGE_KEYS = {
  saveA: 'mbt_timeline_slot_A_v2',
  saveB: 'mbt_timeline_slot_B_v2',
  guide: 'mbt_timeline_player_guide_v2',
};

const MAX_I32 = 2147483647;
const MAX_GUIDE_DEPTH = 64;

const el = {
  clock: document.getElementById('game-clock'),
  dateInput: document.getElementById('date-input'),
  btnJump: document.getElementById('btn-jump'),
  btnSleepDay: document.getElementById('btn-sleep-day'),
  btnPass10m: document.getElementById('btn-pass-10m'),
  feedbackBar: document.getElementById('feedback-bar'),
  chatCount: document.getElementById('chat-count'),
  chatLog: document.getElementById('chat-log'),
  btnAsk: document.getElementById('btn-ask'),
  btnBet: document.getElementById('btn-bet'),
  capsuleBadge: document.getElementById('capsule-status-badge'),
  metaActivity: document.getElementById('meta-activity'),
  metaAnswer: document.getElementById('meta-answer'),
  metaBet: document.getElementById('meta-bet'),
  answerInput: document.getElementById('answer-input'),
  btnWrite: document.getElementById('btn-write'),
  btnSeal: document.getElementById('btn-seal'),
  btnOpen: document.getElementById('btn-open'),
  resultCard: document.getElementById('public-result-card'),
  resultText: document.getElementById('public-result-text'),
  memoryList: document.getElementById('memory-list'),
  btnSaveA: document.getElementById('btn-save-a'),
  btnLoadA: document.getElementById('btn-load-a'),
  slotAMeta: document.getElementById('slot-a-meta'),
  btnSaveB: document.getElementById('btn-save-b'),
  btnLoadB: document.getElementById('btn-load-b'),
  slotBMeta: document.getElementById('slot-b-meta'),
  btnToggleGuide: document.getElementById('btn-toggle-guide'),
  btnCloseGuide: document.getElementById('btn-close-guide'),
  guidePanel: document.getElementById('guide-panel'),
  guideTree: document.getElementById('guide-tree'),
  btnReset: document.getElementById('btn-reset'),
  btnToggleDev: document.getElementById('btn-toggle-dev'),
  devPanel: document.getElementById('dev-panel'),
  devEngineMeta: document.getElementById('dev-engine-meta'),
  devMaxJumps: document.getElementById('dev-max-jumps'),
  btnApplyQuota: document.getElementById('btn-apply-quota'),
  btnDevMinigame22m: document.getElementById('btn-dev-minigame-22m'),
  btnDevAdd35s: document.getElementById('btn-dev-add-35s'),
  btnDevReadChat: document.getElementById('btn-dev-read-chat'),
  btnDevCorruptSave: document.getElementById('btn-dev-corrupt-save'),
  btnDevWrongVer: document.getElementById('btn-dev-wrong-ver'),
  btnDevClearStorage: document.getElementById('btn-dev-clear-storage'),
  devClockStats: document.getElementById('dev-clock-stats'),
  devLastStep: document.getElementById('dev-last-step'),
  devActionsList: document.getElementById('dev-actions-list'),
  devEventsMemories: document.getElementById('dev-events-memories'),
  devFutureDiff: document.getElementById('dev-future-diff'),
};

// Pure UI state (zero causality logic)
let witnessedResultText = null;
const futureSnapshots = [];

// ---- Safe storage adapter (never silently drops QuotaExceededError) ----
function safeStorageSet(key, value) {
  try {
    localStorage.setItem(key, value);
    return { ok: true };
  } catch (err) {
    return { ok: false, error: err && err.message ? err.message : '浏览器本地存储写入失败' };
  }
}

function safeStorageGet(key) {
  try {
    return localStorage.getItem(key);
  } catch {
    return null;
  }
}

function safeStorageRemove(key) {
  try {
    localStorage.removeItem(key);
  } catch {
    // ignore
  }
}

// ---- Layer 3: Independent Cross-Save Player Guide (Host-only, collision-free, multi-tab safe) ----
function createEmptyGuide() {
  return {
    version: 2,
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

function sanitizeGuide(parsed) {
  if (
    !parsed ||
    typeof parsed !== 'object' ||
    typeof parsed.nodes !== 'object' ||
    !parsed.nodes ||
    !parsed.nodes.root ||
    typeof parsed.nodes.root !== 'object'
  ) {
    return createEmptyGuide();
  }
  const clean = createEmptyGuide();
  const visited = new Set();

  function copySubtree(srcId, targetParentId, depth) {
    if (depth > MAX_GUIDE_DEPTH || visited.has(srcId)) return;
    const srcNode = parsed.nodes[srcId];
    if (!srcNode || typeof srcNode !== 'object') return;
    visited.add(srcId);

    const children = Array.isArray(srcNode.children) ? srcNode.children : [];
    for (const childId of children) {
      if (typeof childId !== 'string' || visited.has(childId)) continue;
      const child = parsed.nodes[childId];
      if (!child || typeof child !== 'object') continue;
      if (typeof child.label !== 'string' || typeof child.kind !== 'string') continue;
      const stepKey = typeof child.stepKey === 'string' ? child.stepKey : child.label;
      const newChildId = ensureChildInGuide(clean, targetParentId, child.kind, stepKey, child.label);
      copySubtree(childId, newChildId, depth + 1);
    }
  }

  copySubtree('root', 'root', 0);
  return clean;
}

function ensureChildInGuide(guide, parentId, kind, stepKey, label) {
  const parent = guide.nodes[parentId];
  if (!parent || !Array.isArray(parent.children)) return parentId;

  for (const existingId of parent.children) {
    const existing = guide.nodes[existingId];
    if (existing && existing.kind === kind && existing.stepKey === stepKey) {
      // Refresh display label if copy improved without duplicating the branch node
      existing.label = label;
      return existingId;
    }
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
  return id;
}

function mergeGuideInto(target, source) {
  const visited = new Set();
  function walk(srcId, dstId, depth) {
    if (depth > MAX_GUIDE_DEPTH || visited.has(srcId)) return;
    visited.add(srcId);
    const srcNode = source.nodes[srcId];
    if (!srcNode || !Array.isArray(srcNode.children)) return;
    for (const childId of srcNode.children) {
      const child = source.nodes[childId];
      if (!child) continue;
      const dstChildId = ensureChildInGuide(
        target,
        dstId,
        child.kind,
        child.stepKey,
        child.label,
      );
      walk(childId, dstChildId, depth + 1);
    }
  }
  walk('root', 'root', 0);
}

function loadGuide() {
  const raw = safeStorageGet(STORAGE_KEYS.guide);
  if (!raw) return createEmptyGuide();
  try {
    return sanitizeGuide(JSON.parse(raw));
  } catch {
    return createEmptyGuide();
  }
}

let playerGuide = loadGuide();

function persistGuideMerged() {
  // Merge latest storage snapshot first so multi-tab updates never clobber each other
  const latestOnDisk = loadGuide();
  mergeGuideInto(latestOnDisk, playerGuide);
  playerGuide = latestOnDisk;
  const res = safeStorageSet(STORAGE_KEYS.guide, JSON.stringify(playerGuide));
  if (!res.ok) {
    setFeedback(`玩家攻略保存失败（${res.error}），刷新后可能丢失最新记录。`, 'error');
  }
}

window.addEventListener('storage', (ev) => {
  if (ev.key === STORAGE_KEYS.guide) {
    playerGuide = loadGuide();
    renderGuide();
  } else if (ev.key === STORAGE_KEYS.saveA || ev.key === STORAGE_KEYS.saveB) {
    updateSlotBadges();
  }
});

/**
 * Append only genuinely experienced actions (and optional witnessed public outcome)
 * as collision-free parent-child path nodes into the cross-save guide.
 * Strictly isolated from core rendering via try/catch.
 */
function recordExperiencedPath(state, witnessedOutcome = null) {
  try {
    const meaningfulActions = state.active_actions.filter((a) => !a.is_sleep);
    let cursor = playerGuide.rootId;
    for (const act of meaningfulActions) {
      const key = act.action_key || act.label;
      cursor = ensureChildInGuide(playerGuide, cursor, 'action', key, act.label);
    }
    if (witnessedOutcome) {
      ensureChildInGuide(
        playerGuide,
        cursor,
        'outcome',
        witnessedOutcome.fact_id,
        witnessedOutcome.summary,
      );
    }
    persistGuideMerged();
    renderGuide();
  } catch (err) {
    setFeedback(`记录玩家攻略时出现异常：${err?.message || err}`, 'error');
  }
}

function renderGuideSubtree(nodeId, isRoot = false, depth = 0, visited = new Set()) {
  if (depth > MAX_GUIDE_DEPTH || visited.has(nodeId)) return null;
  const node = playerGuide.nodes[nodeId];
  if (!node) return null;
  visited.add(nodeId);

  const ul = document.createElement('ul');
  ul.className = isRoot ? 'guide-ul is-root' : 'guide-ul';

  const li = document.createElement('li');
  li.className = 'guide-node';

  const pill = document.createElement('span');
  pill.className =
    node.kind === 'outcome' ? 'guide-node-pill is-outcome' : 'guide-node-pill';
  pill.textContent = node.label;

  if (node.kind === 'outcome') {
    const tag = document.createElement('span');
    tag.className = 'guide-node-tag';
    tag.textContent = '亲历结果';
    pill.appendChild(tag);
  }
  li.appendChild(pill);

  const children = Array.isArray(node.children) ? node.children : [];
  for (const childId of children) {
    const childTree = renderGuideSubtree(childId, false, depth + 1, visited);
    if (childTree) li.appendChild(childTree);
  }

  ul.appendChild(li);
  return ul;
}

function renderGuide() {
  try {
    el.guideTree.innerHTML = '';
    const rootNode = playerGuide.nodes && playerGuide.nodes[playerGuide.rootId];
    const children = rootNode && Array.isArray(rootNode.children) ? rootNode.children : [];
    if (children.length === 0) {
      el.guideTree.textContent =
        '目前还没有记录到已亲历的分支。行动或在 2026 年亲眼打开胶囊后，走过的路径会自然生长在这里。';
      return;
    }
    const tree = renderGuideSubtree(playerGuide.rootId, true);
    if (tree) el.guideTree.appendChild(tree);
  } catch {
    el.guideTree.textContent = '攻略数据格式异常，已安全跳过渲染。';
  }
}

// ---- Save Slot persistence (localStorage stores raw MoonBit JSON + public metadata WITHOUT jump count) ----
function readSlotRecord(slotKey) {
  try {
    const raw = safeStorageGet(slotKey);
    if (!raw) return null;
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed.saveJson !== 'string') return null;
    return parsed;
  } catch {
    return null;
  }
}

function updateSlotBadges() {
  const a = readSlotRecord(STORAGE_KEYS.saveA);
  const b = readSlotRecord(STORAGE_KEYS.saveB);
  el.slotAMeta.textContent = a ? a.savedTime : '空';
  el.slotBMeta.textContent = b ? b.savedTime : '空';
}

function saveToSlot(slotName, slotKey) {
  let res;
  try {
    res = JSON.parse(bridge.tc_export_save());
  } catch (err) {
    setFeedback(`存档导出失败：${err?.message || err}`, 'error');
    return;
  }
  if (!res.ok) {
    setFeedback(res.error || '存档失败', 'error');
    return;
  }
  const record = {
    savedTime: res.state.current_time,
    saveJson: res.save_json,
  };
  const writeRes = safeStorageSet(slotKey, JSON.stringify(record));
  if (!writeRes.ok) {
    setFeedback(`存入 ${slotName} 档失败（${writeRes.error}）。`, 'error');
    return;
  }
  updateSlotBadges();
  setFeedback(`已存入 ${slotName} 档（${record.savedTime}）。`, 'ok');
}

function loadFromSlot(slotName, slotKey) {
  const rec = readSlotRecord(slotKey);
  if (!rec) {
    setFeedback(`${slotName} 档目前为空，请先存档。`, 'error');
    return;
  }
  let res;
  try {
    res = JSON.parse(bridge.tc_import_save(rec.saveJson));
  } catch (err) {
    setFeedback(`读取 ${slotName} 档异常：${err?.message || err}`, 'error');
    return;
  }
  if (!res.ok) {
    setFeedback(`读取 ${slotName} 档失败：${res.error}`, 'error');
    if (res.state) render(res.state);
    return;
  }
  witnessedResultText = null;
  // Sync developer quota box with actual effective max_jumps after loading
  el.devMaxJumps.value = res.state.max_jumps == null ? '0' : String(res.state.max_jumps);
  setFeedback(`已读取 ${slotName} 档（恢复至 ${res.state.current_time}；玩家攻略保持不变）。`, 'ok');
  render(res.state);
}

// ---- Rendering helpers ----
function parseBridgeResponse(raw) {
  return JSON.parse(raw);
}

function setFeedback(text, tone = 'neutral') {
  el.feedbackBar.textContent = text;
  el.feedbackBar.classList.remove('is-ok', 'is-error');
  if (tone === 'ok') el.feedbackBar.classList.add('is-ok');
  if (tone === 'error') el.feedbackBar.classList.add('is-error');
}

function statusMeta(code) {
  switch (code) {
    case 'locked': return { text: '未开放', cls: 'badge' };
    case 'draft': return { text: '草稿', cls: 'badge badge-draft' };
    case 'sealed': return { text: '已封存', cls: 'badge badge-sealed' };
    case 'public': return { text: '已公开', cls: 'badge badge-public' };
    default: return { text: code, cls: 'badge' };
  }
}

function renderChat(chatLog) {
  el.chatCount.textContent = `${chatLog.length} 条消息`;
  el.chatLog.innerHTML = '';
  if (chatLog.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'chat-empty';
    empty.textContent = '当前时间线还没有聊天记录。';
    el.chatLog.appendChild(empty);
    return;
  }
  for (const msg of chatLog) {
    const item = document.createElement('div');
    item.className = 'chat-item';
    if (msg.sender === '我') item.classList.add('is-me');
    if (msg.sender === '系统' || msg.sender === '时间胶囊') item.classList.add('is-system');

    const meta = document.createElement('div');
    meta.className = 'chat-meta';
    const sender = document.createElement('strong');
    sender.textContent = msg.sender;
    const time = document.createElement('span');
    time.className = 'chat-time';
    time.textContent = msg.at;
    meta.append(sender, time);

    const body = document.createElement('div');
    body.textContent = msg.text;
    item.append(meta, body);
    el.chatLog.appendChild(item);
  }
  el.chatLog.scrollTop = el.chatLog.scrollHeight;
}

function renderMemories(memories) {
  el.memoryList.innerHTML = '';
  if (memories.length === 0) {
    const li = document.createElement('li');
    li.className = 'memory-empty';
    li.textContent = '目前还没有跨越回溯保留下来的记忆。';
    el.memoryList.appendChild(li);
    return;
  }
  for (const m of memories) {
    const li = document.createElement('li');
    li.textContent = m.label;
    el.memoryList.appendChild(li);
  }
}

function escapeHtml(str) {
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

function renderFutureDiff() {
  if (futureSnapshots.length === 0) {
    el.devFutureDiff.textContent =
      '尚未在 2026 年打开过时间胶囊。打开两次不同时间线的未来结果后，这里会自动标出改变结果的关键前提。';
    return;
  }
  const latest = futureSnapshots[futureSnapshots.length - 1];
  const prev = futureSnapshots.length >= 2 ? futureSnapshots[futureSnapshots.length - 2] : null;
  if (!prev) {
    el.devFutureDiff.textContent =
      `已记录第 1 次未来结果（${latest.time}）：答案「${latest.answer}」，赌约「${latest.bet ? '已立约' : '无'}」，结果「${latest.debtLabel}」。回到过去改写选择后再次打开 2026 胶囊即可对比。`;
    return;
  }
  const rows = [
    ['抵达时刻', prev.time, latest.time],
    ['胶囊答案', prev.answer, latest.answer],
    ['是否打赌', prev.bet ? '是' : '否', latest.bet ? '是' : '否'],
    ['可乐归属', prev.debtLabel, latest.debtLabel],
    ['关键有效行动', prev.actionsText, latest.actionsText],
  ];
  const table = document.createElement('table');
  table.className = 'diff-table';
  const thead = document.createElement('thead');
  thead.innerHTML = '<tr><th>维度</th><th>上一次未来</th><th>本次未来</th></tr>';
  const tbody = document.createElement('tbody');
  for (const [label, a, b] of rows) {
    const tr = document.createElement('tr');
    const changed = a !== b;
    tr.innerHTML = `<td>${label}</td><td>${escapeHtml(a)}</td><td class="${changed ? 'diff-changed' : ''}">${escapeHtml(b)}</td>`;
    tbody.appendChild(tr);
  }
  table.append(thead, tbody);
  el.devFutureDiff.innerHTML = '';
  el.devFutureDiff.appendChild(table);
}

function renderDevPanel(state) {
  el.devEngineMeta.textContent =
    `story=${state.story_id} | rules=${state.rules_version} | origin=${state.origin}`;

  el.devClockStats.innerHTML = '';
  const stats = [
    ['当前时刻', state.current_time],
    ['亚分钟秒余量', `${state.carry_seconds}s`],
    ['已用穿越次数', state.max_jumps == null ? `${state.jumps_used}（不限）` : `${state.jumps_used} / ${state.max_jumps}`],
    ['胶囊世界状态', `${state.world.capsule_status} / answer=${state.world.answer ?? 'null'} / bet=${state.world.bet_placed} / debt=${state.world.debt}`],
  ];
  for (const [k, v] of stats) {
    const dt = document.createElement('dt');
    dt.textContent = k;
    const dd = document.createElement('dd');
    dd.textContent = v;
    el.devClockStats.append(dt, dd);
  }

  if (!state.last_report) {
    el.devLastStep.textContent = '（尚未执行时间推进或行动）';
  } else {
    const r = state.last_report;
    const lines = [
      `方向: ${r.direction} | ${r.from_time} -> ${r.to_time} | 扣次: ${r.jump_consumed ? '是' : '否'}`,
    ];
    if (r.action_summary) lines.push(`行动: ${r.action_summary}`);
    if (r.triggered_events.length > 0) {
      lines.push('刚触发事件:');
      for (const ev of r.triggered_events) {
        lines.push(`  + [${ev.at}] ${ev.id}: ${ev.summary}`);
      }
    }
    if (r.invalidated_event_ids.length > 0) {
      lines.push(`因回溯失效的事件: ${r.invalidated_event_ids.join(', ')}`);
    }
    if (r.pruned_actions.length > 0) {
      lines.push('因回溯被截断作废的行动:');
      for (const act of r.pruned_actions) {
        lines.push(`  - #${act.seq} [${act.completed_at}] ${act.label}`);
      }
    }
    if (r.added_memories.length > 0) {
      lines.push(`新增记忆: ${r.added_memories.map((m) => m.label).join('；')}`);
    }
    el.devLastStep.textContent = lines.join('\n');
  }

  el.devActionsList.innerHTML = '';
  if (state.active_actions.length === 0) {
    const li = document.createElement('li');
    li.textContent = '（当前有效时间线尚无玩家行动）';
    el.devActionsList.appendChild(li);
  } else {
    for (const a of state.active_actions) {
      const li = document.createElement('li');
      li.textContent = `#${a.seq} [${a.started_at} -> ${a.completed_at}] ${a.label}`;
      el.devActionsList.appendChild(li);
    }
  }

  const firedText = state.fired_event_ids.length ? state.fired_event_ids.join(', ') : '（无）';
  const memText = state.memories.length
    ? state.memories.map((m, idx) => `${idx + 1}. ${m.label}`).join('\n')
    : '（无）';
  el.devEventsMemories.textContent = `已触发定时事件:\n${firedText}\n\n记忆层（Layer 2）:\n${memText}`;

  renderFutureDiff();
}

function render(state) {
  el.clock.textContent = state.current_time;
  el.dateInput.value = state.current_date;

  const sm = statusMeta(state.world.capsule_status);
  el.capsuleBadge.textContent = sm.text;
  el.capsuleBadge.className = sm.cls;

  el.metaActivity.textContent = state.world.activity_open ? '已开放' : '次日 14:00 开放';
  el.metaAnswer.textContent = state.world.answer ? `「${state.world.answer}」` : '（空白）';
  el.metaBet.textContent = state.world.bet_placed ? '已立约（一瓶可乐）' : '未立约';

  if (state.world.capsule_status !== 'public') {
    witnessedResultText = null;
  }
  if (witnessedResultText) {
    el.resultCard.classList.remove('hidden');
    el.resultText.textContent = witnessedResultText;
  } else {
    el.resultCard.classList.add('hidden');
    el.resultText.textContent = '';
  }

  renderChat(state.world.chat_log);
  renderMemories(state.memories);
  renderDevPanel(state);
  updateSlotBadges();
  renderGuide();
}

function handleResponse(raw, { recordActionToGuide = false, fallbackMsg = '已完成' } = {}) {
  let res;
  try {
    res = parseBridgeResponse(raw);
  } catch (err) {
    setFeedback(`引擎返回解析异常：${err?.message || err}`, 'error');
    return null;
  }
  if (!res.ok) {
    setFeedback(res.error || '操作未生效', 'error');
    if (res.state) render(res.state);
    return res;
  }
  const rep = res.report;
  let msg = fallbackMsg;
  if (rep) {
    if (rep.action_summary) {
      msg = rep.action_summary;
    } else if (rep.direction === 'backward') {
      msg = `已回到 ${rep.to_time}（原未来记录已按该时点重算）`;
    } else if (rep.direction === 'forward' && rep.jump_consumed) {
      msg = `已抵达 ${rep.to_time}`;
    } else if (rep.direction === 'none') {
      msg = `仍在 ${rep.to_time}（无变化）`;
    } else if (rep.triggered_events.length > 0) {
      msg = rep.triggered_events.map((e) => e.summary).join('；');
    } else {
      msg = `时间推进至 ${rep.to_time}`;
    }
  }
  // Render primary state FIRST so any guide storage fault never leaves UI stale
  setFeedback(msg, 'ok');
  render(res.state);
  if (recordActionToGuide) {
    recordExperiencedPath(res.state);
  }
  return res;
}

// ---- Primary controls ----
el.btnJump.addEventListener('click', () => {
  witnessedResultText = null;
  handleResponse(bridge.tc_jump_date(el.dateInput.value));
});

document.querySelectorAll('[data-quick-date]').forEach((btn) => {
  btn.addEventListener('click', () => {
    el.dateInput.value = btn.dataset.quickDate;
  });
});

el.btnSleepDay.addEventListener('click', () => {
  handleResponse(bridge.tc_sleep_days(1));
});

el.btnPass10m.addEventListener('click', () => {
  handleResponse(bridge.tc_advance_minutes(10));
});

el.btnAsk.addEventListener('click', () => {
  handleResponse(bridge.tc_ask_favorite(), { recordActionToGuide: true });
});

el.btnWrite.addEventListener('click', () => {
  handleResponse(bridge.tc_write_answer(el.answerInput.value), { recordActionToGuide: true });
});

el.btnSeal.addEventListener('click', () => {
  handleResponse(bridge.tc_seal_capsule(), { recordActionToGuide: true });
});

el.btnBet.addEventListener('click', () => {
  handleResponse(bridge.tc_make_bet(), { recordActionToGuide: true });
});

el.btnOpen.addEventListener('click', () => {
  const res = parseBridgeResponse(bridge.tc_open_capsule());
  if (!res.ok) {
    setFeedback(res.error, 'error');
    render(res.state);
    return;
  }
  witnessedResultText = res.observation.summary;
  const st = res.state;
  const actionsKeys = st.active_actions.map((a) => a.action_key || a.label).join('|');
  const fingerprint = `${st.current_time}|${st.world.answer ?? ''}|${st.world.bet_placed}|${st.world.debt}|${actionsKeys}`;
  const prevSnap = futureSnapshots.length > 0 ? futureSnapshots[futureSnapshots.length - 1] : null;
  if (!prevSnap || prevSnap.fingerprint !== fingerprint) {
    futureSnapshots.push({
      fingerprint,
      time: st.current_time,
      answer: st.world.answer ?? '（空白）',
      bet: st.world.bet_placed,
      debtLabel: st.world.debt_label,
      actionsText: st.active_actions.map((a) => a.label).join(' → ') || '（无行动）',
    });
  }
  setFeedback(res.observation.summary, 'ok');
  render(st);
  // Only record outcome into cross-save guide once the player has explicitly witnessed it!
  recordExperiencedPath(st, res.observation);
});

// ---- Save slots & Guide ----
el.btnSaveA.addEventListener('click', () => saveToSlot('A', STORAGE_KEYS.saveA));
el.btnLoadA.addEventListener('click', () => loadFromSlot('A', STORAGE_KEYS.saveA));
el.btnSaveB.addEventListener('click', () => saveToSlot('B', STORAGE_KEYS.saveB));
el.btnLoadB.addEventListener('click', () => loadFromSlot('B', STORAGE_KEYS.saveB));

el.btnToggleGuide.addEventListener('click', () => {
  const hidden = el.guidePanel.classList.toggle('hidden');
  el.btnToggleGuide.setAttribute('aria-expanded', String(!hidden));
});

el.btnCloseGuide.addEventListener('click', () => {
  el.guidePanel.classList.add('hidden');
  el.btnToggleGuide.setAttribute('aria-expanded', 'false');
});

el.btnReset.addEventListener('click', () => {
  witnessedResultText = null;
  futureSnapshots.length = 0;
  el.answerInput.value = '';
  el.devMaxJumps.value = '0';
  const res = parseBridgeResponse(bridge.tc_reset(0));
  setFeedback('已重置当前人生到 2012-07-27 14:00（A/B 存档与玩家攻略不受影响）。', 'ok');
  render(res.state);
});

// ---- Developer view tools ----
el.btnToggleDev.addEventListener('click', () => {
  const hidden = el.devPanel.classList.toggle('hidden');
  el.btnToggleDev.textContent = hidden ? '展开开发者视图' : '收起开发者视图';
  el.btnToggleDev.setAttribute('aria-expanded', String(!hidden));
});

el.btnApplyQuota.addEventListener('click', () => {
  const rawStr = String(el.devMaxJumps.value).trim();
  if (!/^\d+$/.test(rawStr)) {
    setFeedback('穿越额度请输入 0～2147483647 之间的非负整数。', 'error');
    return;
  }
  const quota = Number(rawStr);
  if (!Number.isSafeInteger(quota) || quota < 0 || quota > MAX_I32) {
    setFeedback('穿越额度超出 32 位整数上限（0～2147483647）。', 'error');
    return;
  }
  witnessedResultText = null;
  futureSnapshots.length = 0;
  el.answerInput.value = '';
  const res = parseBridgeResponse(bridge.tc_reset(quota));
  if (!res.ok) {
    setFeedback(res.error || '重置失败', 'error');
    return;
  }
  setFeedback(
    quota > 0 ? `已按穿越上限 ${quota} 次重置实验。` : '已按不限次数重置实验。',
    'ok',
  );
  render(res.state);
});

el.btnDevMinigame22m.addEventListener('click', () => {
  handleResponse(bridge.tc_advance_minutes(22), {
    fallbackMsg: '模拟小游戏经过 22 分钟',
  });
});

el.btnDevAdd35s.addEventListener('click', () => {
  handleResponse(bridge.tc_advance_seconds(35), {
    fallbackMsg: '已累加 35 秒小游戏时长（满 60 秒自动进位 1 分钟）',
  });
});

el.btnDevReadChat.addEventListener('click', () => {
  const res = parseBridgeResponse(bridge.tc_read_chat());
  if (!res.ok) {
    setFeedback(res.error, 'error');
  } else {
    setFeedback(res.observation.summary, 'ok');
  }
  render(res.state);
});

el.btnDevCorruptSave.addEventListener('click', () => {
  const res = parseBridgeResponse(bridge.tc_import_save('{corrupted_json'));
  setFeedback(`安全拦截验证：${res.error}（当前进度未被覆盖）`, 'error');
  render(res.state);
});

el.btnDevWrongVer.addEventListener('click', () => {
  const exported = parseBridgeResponse(bridge.tc_export_save());
  const bad = exported.save_json.replace('"format_version":2', '"format_version":99');
  const res = parseBridgeResponse(bridge.tc_import_save(bad));
  setFeedback(`错版本拦截验证：${res.error}（当前进度未被覆盖）`, 'error');
  render(res.state);
});

el.btnDevClearStorage.addEventListener('click', () => {
  safeStorageRemove(STORAGE_KEYS.saveA);
  safeStorageRemove(STORAGE_KEYS.saveB);
  safeStorageRemove(STORAGE_KEYS.guide);
  // Also clean legacy v1 slot/guide keys if present
  safeStorageRemove('mbt_timeline_slot_A_v1');
  safeStorageRemove('mbt_timeline_slot_B_v1');
  safeStorageRemove('mbt_timeline_player_guide_v1');
  playerGuide = createEmptyGuide();
  updateSlotBadges();
  renderGuide();
  setFeedback('已清空浏览器本地的 A/B 存档与玩家攻略记录。', 'ok');
});

// Boot initial view from MoonBit engine
const initRes = parseBridgeResponse(bridge.tc_view());
render(initRes.state);
setFeedback('实验已就绪：起点 2012-07-27 14:00，活动将于次日 14:00 开放。', 'neutral');

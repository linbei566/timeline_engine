import * as bridge from './gen/web_bridge.js';
import {
  STORAGE_KEYS,
  GUIDE_TAB_LOG_PREFIX,
  safeStorageSet,
  safeStorageGet,
  createGuideController,
  migrateLegacyStorage,
  clearDemoStorage,
} from './guide_store.js';

const MAX_I32 = 2147483647;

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
  devAccelBadge: document.getElementById('dev-accel-badge'),
  btnDevToggleAccel: document.getElementById('btn-dev-toggle-accel'),
  devAccelFrontier: document.getElementById('dev-accel-frontier'),
  devAccelFrontierHits: document.getElementById('dev-accel-frontier-hits'),
  devAccelCheckpoints: document.getElementById('dev-accel-checkpoints'),
  devAccelCpHits: document.getElementById('dev-accel-cp-hits'),
  devAccelFullReplays: document.getElementById('dev-accel-full-replays'),
  devAccelEpoch: document.getElementById('dev-accel-epoch'),
  devClockStats: document.getElementById('dev-clock-stats'),
  devLastStep: document.getElementById('dev-last-step'),
  devActionsList: document.getElementById('dev-actions-list'),
  devEventsMemories: document.getElementById('dev-events-memories'),
  devFutureDiff: document.getElementById('dev-future-diff'),
};

// Pure UI state (zero causality logic)
let witnessedResultText = null;
const futureSnapshots = [];
let currentAccelEnabled = true;

// ---- Startup lossless v1 -> v2 migration (runs BEFORE loading guide or slots) ----
const migrationReport = migrateLegacyStorage({
  migrateSlotSave: (rawJson) => JSON.parse(bridge.tc_migrate_slot_save(rawJson)),
});
const unmigratedLegacyKeys = migrationReport.unmigratedKeys;

// ---- Layer 3: Independent Cross-Save Player Guide (Host-only, collision-free, multi-tab safe) ----
const guideController = createGuideController();

window.addEventListener('storage', (ev) => {
  if (ev.key === null) {
    // External localStorage.clear(): clear in-memory guide and refresh slot badges
    guideController.reloadFromStorage(true);
    updateSlotBadges();
    renderGuide();
    return;
  }
  if (ev.key === STORAGE_KEYS.guide || ev.key.startsWith(GUIDE_TAB_LOG_PREFIX)) {
    const cleared = ev.key === STORAGE_KEYS.guide && ev.newValue === null;
    guideController.reloadFromStorage(cleared);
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
    const meaningfulActions = state.active_actions
      .filter((a) => !a.is_sleep)
      .map((a) => ({
        key: a.action_key || a.label,
        label: a.label,
      }));
    const res = guideController.recordPath(meaningfulActions, witnessedOutcome);
    if (!res.ok) {
      setFeedback(`玩家攻略保存失败（${res.error}），刷新后可能丢失最新记录。`, 'error');
    } else if (res.truncated) {
      setFeedback('玩家攻略节点数量达到上限（10000），已停止新增更深节点。', 'error');
    }
    renderGuide();
  } catch (err) {
    setFeedback(`记录玩家攻略时出现异常：${err?.message || err}`, 'error');
  }
}

/**
 * Iterative, cycle-safe DOM rendering for the Layer 3 guide tree (no depth-64 truncation).
 */
function renderGuideTreeIterative(guide) {
  const rootNode = guide.nodes && guide.nodes[guide.rootId];
  if (!rootNode) return null;

  const rootUl = document.createElement('ul');
  rootUl.className = 'guide-ul is-root';

  const visited = new Set([guide.rootId]);
  const stack = [{ nodeId: guide.rootId, containerUl: rootUl }];

  while (stack.length > 0) {
    const { nodeId, containerUl } = stack.pop();
    const node = guide.nodes[nodeId];
    if (!node) continue;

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
    containerUl.appendChild(li);

    const children = Array.isArray(node.children) ? node.children : [];
    const childFrames = [];
    for (const childId of children) {
      if (typeof childId !== 'string' || visited.has(childId)) continue;
      if (!guide.nodes[childId]) continue;
      visited.add(childId);
      const childUl = document.createElement('ul');
      childUl.className = 'guide-ul';
      li.appendChild(childUl);
      childFrames.push({ nodeId: childId, containerUl: childUl });
    }
    for (let i = childFrames.length - 1; i >= 0; i--) {
      stack.push(childFrames[i]);
    }
  }

  return rootUl;
}

function renderGuide() {
  try {
    const playerGuide = guideController.getGuide();
    el.guideTree.innerHTML = '';
    const rootNode = playerGuide.nodes && playerGuide.nodes[playerGuide.rootId];
    const children = rootNode && Array.isArray(rootNode.children) ? rootNode.children : [];
    if (children.length === 0) {
      el.guideTree.textContent =
        '目前还没有记录到已亲历的分支。行动或在 2026 年亲眼打开胶囊后，走过的路径会自然生长在这里。';
      return;
    }
    const tree = renderGuideTreeIterative(playerGuide);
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
  // Sync developer quota box accurately: distinguish 0-quota from unlimited (input 0 means unlimited on reset)
  if (res.state.max_jumps === 0) {
    el.devMaxJumps.value = '';
    el.devMaxJumps.placeholder = '当前锁 0 次';
  } else {
    el.devMaxJumps.placeholder = '0=无限';
    el.devMaxJumps.value = res.state.max_jumps == null ? '0' : String(res.state.max_jumps);
  }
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

function renderAccelTelemetryUnavailable() {
  el.devAccelBadge.textContent = '遥测不可用';
  el.devAccelBadge.className = 'accel-pill is-off';
  el.devAccelFrontier.textContent = '不可用';
  el.devAccelFrontier.className = 'accel-val is-warn';
  el.devAccelFrontierHits.textContent = '-';
  el.devAccelFrontierHits.className = 'accel-val';
  el.devAccelCheckpoints.textContent = '-';
  el.devAccelCpHits.textContent = '-';
  el.devAccelCpHits.className = 'accel-val';
  el.devAccelFullReplays.textContent = '-';
  el.devAccelFullReplays.className = 'accel-val';
  el.devAccelEpoch.textContent = '-';
}

function renderAccelTelemetry() {
  try {
    const accelRes = parseBridgeResponse(bridge.tc_accel_stats());
    const clockRes = parseBridgeResponse(bridge.tc_clock_status());
    if (!accelRes.ok || !accelRes.stats) {
      renderAccelTelemetryUnavailable();
      return;
    }
    const s = accelRes.stats;
    currentAccelEnabled = Boolean(s.enabled);

    el.devAccelBadge.textContent = s.enabled ? '已启用加速' : '全量重放模式';
    el.devAccelBadge.className = `accel-pill ${s.enabled ? 'is-on' : 'is-off'}`;
    el.btnDevToggleAccel.textContent = s.enabled
      ? '关闭加速（对比全量重放）'
      : '开启 v0.2 加速';

    el.devAccelFrontier.textContent = !s.enabled
      ? '已关闭'
      : s.frontier_valid
        ? '有效（O(1) 步进）'
        : '待重建';
    el.devAccelFrontier.className = `accel-val ${s.enabled && s.frontier_valid ? 'is-good' : 'is-warn'}`;

    el.devAccelFrontierHits.textContent = String(s.frontier_hits);
    el.devAccelFrontierHits.className = `accel-val ${s.frontier_hits > 0 ? 'is-good' : ''}`;

    el.devAccelCheckpoints.textContent = `${s.checkpoint_count} 张 · ${s.estimated_checkpoint_units} 单位`;

    el.devAccelCpHits.textContent = String(s.checkpoint_hits);
    el.devAccelCpHits.className = `accel-val ${s.checkpoint_hits > 0 ? 'is-good' : ''}`;

    el.devAccelFullReplays.textContent = s.enabled ? String(s.full_replays) : '每步全量';
    el.devAccelFullReplays.className = `accel-val ${s.enabled && s.full_replays === 0 ? 'is-good' : 'is-warn'}`;

    el.devAccelEpoch.textContent =
      clockRes.ok && clockRes.status ? `epoch #${clockRes.status.history_epoch}` : '不可用';
  } catch (_) {
    // Telemetry is strictly diagnostic: clear stale figures without blocking primary UI rendering.
    renderAccelTelemetryUnavailable();
  }
}

function renderDevPanel(state) {
  el.devEngineMeta.textContent =
    `story=${state.story_id} | rules=${state.rules_version} | origin=${state.origin}`;
  renderAccelTelemetry();

  el.devClockStats.innerHTML = '';
  const jumpQuotaText =
    state.max_jumps == null
      ? `${state.jumps_used}（不限）`
      : state.max_jumps === 0
        ? `${state.jumps_used} / 0（已锁零次）`
        : `${state.jumps_used} / ${state.max_jumps}`;
  const stats = [
    ['当前时刻', state.current_time],
    ['亚分钟秒余量', `${state.carry_seconds}s`],
    ['已用穿越次数', jumpQuotaText],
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
  el.devMaxJumps.placeholder = '0=无限';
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
  el.devMaxJumps.placeholder = '0=无限';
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
  if (!exported.ok || typeof exported.save_json !== 'string') {
    setFeedback(`无法生成测试样本：${exported.error || '导出失败'}`, 'error');
    return;
  }
  const bad = exported.save_json.replace('"format_version":2', '"format_version":99');
  const res = parseBridgeResponse(bridge.tc_import_save(bad));
  setFeedback(`错版本拦截验证：${res.error}（当前进度未被覆盖）`, 'error');
  render(res.state);
});

el.btnDevToggleAccel.addEventListener('click', () => {
  const nextEnabled = !currentAccelEnabled;
  const res = parseBridgeResponse(bridge.tc_set_acceleration(nextEnabled));
  if (!res.ok) {
    setFeedback(res.error || '切换加速状态失败', 'error');
    return;
  }
  setFeedback(
    nextEnabled
      ? '已开启 v0.2 活前沿与冻结快照加速（后续推进与回溯将直接命中缓存）。'
      : '已切换为纯全量重放模式（结果与加速模式完全等价，可用于现场对比）。',
    'ok',
  );
  if (res.state) render(res.state);
});

el.btnDevClearStorage.addEventListener('click', () => {
  const { sparedLegacyCount } = clearDemoStorage({
    unmigratedKeys: unmigratedLegacyKeys,
  });
  guideController.resetLocal();
  updateSlotBadges();
  renderGuide();
  if (sparedLegacyCount > 0) {
    setFeedback(
      `已清空新版存档与攻略（保留了 ${sparedLegacyCount} 份未迁移的旧版备份数据）。`,
      'ok',
    );
  } else {
    setFeedback('已清空浏览器本地的 A/B 存档与玩家攻略记录。', 'ok');
  }
});

// Boot initial view from MoonBit engine
const initRes = parseBridgeResponse(bridge.tc_view());
render(initRes.state);
if (migrationReport.warnings.length > 0) {
  setFeedback(migrationReport.warnings.join(' '), 'error');
} else if (migrationReport.migrated.length > 0) {
  setFeedback(
    `已自动从旧版无损迁移：${migrationReport.migrated.join('、')}。起点 2012-07-27 14:00。`,
    'ok',
  );
} else {
  setFeedback('实验已就绪：起点 2012-07-27 14:00，活动将于次日 14:00 开放。', 'neutral');
}

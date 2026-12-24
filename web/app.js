import * as bridge from './gen/web_bridge.js';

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
  btnReset: document.getElementById('btn-reset'),
  btnToggleDev: document.getElementById('btn-toggle-dev'),
  devPanel: document.getElementById('dev-panel'),
  devEngineMeta: document.getElementById('dev-engine-meta'),
  devMaxJumps: document.getElementById('dev-max-jumps'),
  btnApplyQuota: document.getElementById('btn-apply-quota'),
  devClockStats: document.getElementById('dev-clock-stats'),
  devLastStep: document.getElementById('dev-last-step'),
  devActionsList: document.getElementById('dev-actions-list'),
  devEventsMemories: document.getElementById('dev-events-memories'),
  devFutureDiff: document.getElementById('dev-future-diff'),
};

// Pure UI state (not causality): last opened public capsule text & future snapshots for developer diff
let witnessedResultText = null;
const futureSnapshots = [];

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

function renderFutureDiff() {
  if (futureSnapshots.length === 0) {
    el.devFutureDiff.textContent =
      '尚未在 2026 年打开过时间胶囊。打开两次不同时间线的未来结果后，这里会自动标出改变结果的关键前提。';
    return;
  }
  const latest = futureSnapshots[futureSnapshots.length - 1];
  const prev = futureSnapshots.length >= 2 ? futureSnapshots[futureSnapshots.length - 2] : null;
  if (!prev) {
    el.devFutureDiff.innerHTML =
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

function escapeHtml(str) {
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;');
}

function renderDevPanel(state) {
  el.devEngineMeta.textContent =
    `story=${state.story_id} | rules=${state.rules_version} | origin=${state.origin}`;

  el.devClockStats.innerHTML = '';
  const stats = [
    ['当前时刻', state.current_time],
    ['秒余量', `${state.carry_seconds}s`],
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

  // Last step report
  if (!state.last_report) {
    el.devLastStep.textContent = '（尚未执行操作）';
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

  // Active actions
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

  // Fired events + memories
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
}

function handleResponse(raw, fallbackMsg) {
  const res = parseBridgeResponse(raw);
  if (!res.ok) {
    setFeedback(res.error || '操作未生效', 'error');
    if (res.state) render(res.state);
    return res;
  }
  const rep = res.report;
  let msg = fallbackMsg || '已完成';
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
  setFeedback(msg, 'ok');
  render(res.state);
  return res;
}

// Event bindings — strictly thin UI delegation into MoonBit ESM exports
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
  handleResponse(bridge.tc_ask_favorite());
});

el.btnWrite.addEventListener('click', () => {
  handleResponse(bridge.tc_write_answer(el.answerInput.value));
});

el.btnSeal.addEventListener('click', () => {
  handleResponse(bridge.tc_seal_capsule());
});

el.btnBet.addEventListener('click', () => {
  handleResponse(bridge.tc_make_bet());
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
  futureSnapshots.push({
    time: st.current_time,
    answer: st.world.answer ?? '（空白）',
    bet: st.world.bet_placed,
    debtLabel: st.world.debt_label,
    actionsText: st.active_actions.map((a) => a.label).join(' → ') || '（无行动）',
  });
  setFeedback(res.observation.summary, 'ok');
  render(st);
});

el.btnReset.addEventListener('click', () => {
  witnessedResultText = null;
  futureSnapshots.length = 0;
  el.answerInput.value = '';
  el.devMaxJumps.value = '0';
  const res = parseBridgeResponse(bridge.tc_reset(0));
  setFeedback('已重置到 2012-07-27 14:00。', 'ok');
  render(res.state);
});

el.btnApplyQuota.addEventListener('click', () => {
  const quota = Math.max(0, Number.parseInt(el.devMaxJumps.value, 10) || 0);
  witnessedResultText = null;
  futureSnapshots.length = 0;
  el.answerInput.value = '';
  const res = parseBridgeResponse(bridge.tc_reset(quota));
  setFeedback(
    quota > 0 ? `已按穿越上限 ${quota} 次重置实验。` : '已按不限次数重置实验。',
    'ok',
  );
  render(res.state);
});

el.btnToggleDev.addEventListener('click', () => {
  const hidden = el.devPanel.classList.toggle('hidden');
  el.btnToggleDev.textContent = hidden ? '展开开发者视图' : '收起开发者视图';
  el.btnToggleDev.setAttribute('aria-expanded', String(!hidden));
});

// Boot initial view from MoonBit engine
const initRes = parseBridgeResponse(bridge.tc_view());
render(initRes.state);
setFeedback('实验已就绪：起点 2012-07-27 14:00，活动将于次日 14:00 开放。', 'neutral');

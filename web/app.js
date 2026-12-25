import * as bridge from './gen/web_bridge.js';
import {
  STORAGE_KEYS,
  LEGACY_KEYS,
  GUIDE_TAB_LOG_PREFIX,
  safeStorageSet,
  safeStorageGet,
  safeStorageRemove,
  listStorageKeys,
  createGuideController,
} from './guide_store.js';

const SANDBOX_SLOTS = {
  A: 'mbt_sandbox_slot_A_v3',
  B: 'mbt_sandbox_slot_B_v3',
  guide: 'mbt_sandbox_player_guide_v3',
  guideTabPrefix: 'mbt_sandbox_guide_tab_v3:',
  guideLock: 'mbt_sandbox_guide_v3_lock',
};

const CONTACTS = [
  { code: 'group', name: '高二(3)班群' },
  { code: 'monitor', name: '班长·陈序' },
  { code: 'best_friend', name: '死党·赵小胖' },
  { code: 'desk_mate', name: '同桌·林小雨' },
  { code: 'teacher', name: '班主任·王老师' },
];

const ALL_SECRETS = [
  { code: 'desk_mate_fruit', label: '林小雨最爱吃「芒果干」' },
  { code: 'best_friend_confess', label: '赵小胖想借胶囊向林然表白' },
  { code: 'monitor_dream', label: '陈序立志 2026 年当主治医师' },
  { code: 'teacher_warmth', label: '王老师其实一直很骄傲带过这届' },
];

const el = (id) => document.getElementById(id);

let currentState = null;
let activeRoom = 'group';
let openForwardMsgId = null;
let futureSnapshots = [];

const guideCtrl = createGuideController({
  storageKey: SANDBOX_SLOTS.guide,
  tabLogPrefix: SANDBOX_SLOTS.guideTabPrefix,
  lockName: SANDBOX_SLOTS.guideLock,
  onCompaction: (cRes) => {
    renderGuideTree();
    if (cRes && !cRes.ok && cRes.error) {
      setFeedback(`玩家攻略异步写入失败：${cRes.error}`, 'error');
    } else if (cRes && cRes.truncated) {
      setFeedback(
        '玩家攻略已达 10,000 节点上限，新分支暂保留在写前日志中未丢弃',
        'error',
      );
    }
  },
});

function parseBridge(raw) {
  try {
    return JSON.parse(raw);
  } catch (err) {
    return { ok: false, error: `桥接返回解析失败：${err?.message || String(err)}` };
  }
}

function setFeedback(text, kind = 'neutral') {
  const bar = el('feedback-bar');
  bar.textContent = text;
  bar.classList.remove('is-ok', 'is-error');
  if (kind === 'ok') bar.classList.add('is-ok');
  if (kind === 'error') bar.classList.add('is-error');
}

function recordGuideFromState(state, witnessedOutcome = null) {
  if (!state || !Array.isArray(state.active_actions)) return null;
  const meaningful = state.active_actions
    .filter((a) => !a.is_sleep)
    .map((a) => ({ key: a.action_key, label: a.label }));
  if (meaningful.length === 0 && !witnessedOutcome) return null;
  let gRes = null;
  try {
    gRes = guideCtrl.recordPath(meaningful, witnessedOutcome);
  } catch (err) {
    gRes = { ok: false, error: err?.message || String(err), truncated: false };
  }
  renderGuideTree();
  return gRes;
}

function renderGuideTree() {
  const container = el('guide-tree');
  if (!container) return;
  container.textContent = '';

  try {
    const guide = guideCtrl.getGuide();
    if (!guide || !guide.nodes || !Object.hasOwn(guide.nodes, 'root')) return;

    // Render as a flat <ul> of depth-1 <li> rows (O(1) DOM nesting depth) so even a
    // 10,000-deep valid chain never overflows browser C++ Blink/WebKit layout recursion.
    const listUl = document.createElement('ul');
    listUl.className = 'guide-flat-list';
    const frag = document.createDocumentFragment();
    const visited = new Set(['root']);
    const MAX_INDENT_DEPTH = 14;
    // Stack frames: { nodeId, depth, isLast }
    const stack = [{ nodeId: 'root', depth: 0, isLast: true }];

    while (stack.length > 0) {
      const { nodeId, depth, isLast } = stack.pop();
      const node = guide.nodes[nodeId];
      if (!node || typeof node !== 'object') continue;

      const li = document.createElement('li');
      li.className = 'guide-flat-row';
      li.dataset.depth = String(depth);
      const clampedDepth = depth > MAX_INDENT_DEPTH ? MAX_INDENT_DEPTH : depth;
      li.style.paddingLeft = `${clampedDepth * 16}px`;

      if (depth > 0) {
        const branch = document.createElement('span');
        branch.className = 'guide-branch-prefix';
        branch.textContent = isLast ? '└─ ' : '├─ ';
        li.appendChild(branch);
      }

      const pill = document.createElement('span');
      pill.className = 'guide-node-pill' + (node.kind === 'outcome' ? ' is-outcome' : '');
      pill.textContent = node.id === 'root' ? '2012-07-28 14:00 起点' : String(node.label || '');
      if (depth > MAX_INDENT_DEPTH) {
        const dBadge = document.createElement('span');
        dBadge.className = 'guide-depth-badge';
        dBadge.textContent = `L${depth}`;
        pill.appendChild(dBadge);
      }
      if (node.kind === 'outcome') {
        const tag = document.createElement('span');
        tag.className = 'guide-node-tag';
        tag.textContent = '亲历结局';
        pill.appendChild(tag);
      }
      li.appendChild(pill);
      frag.appendChild(li);

      if (Array.isArray(node.children) && node.children.length > 0) {
        const validChildren = [];
        for (const cid of node.children) {
          if (
            typeof cid !== 'string' ||
            visited.has(cid) ||
            !Object.hasOwn(guide.nodes, cid)
          ) {
            continue;
          }
          visited.add(cid);
          validChildren.push(cid);
        }
        for (let i = validChildren.length - 1; i >= 0; i--) {
          stack.push({
            nodeId: validChildren[i],
            depth: depth + 1,
            isLast: i === validChildren.length - 1,
          });
        }
      }
    }

    listUl.appendChild(frag);
    container.appendChild(listUl);
  } catch (err) {
    const warn = document.createElement('div');
    warn.className = 'drop-empty';
    warn.textContent = `玩家攻略渲染异常（不影响主引擎）：${err?.message || String(err)}`;
    container.appendChild(warn);
  }
}

function renderContactTabs(state) {
  const msgs = state.world.messages || [];
  const counts = {};
  for (const c of CONTACTS) counts[c.code] = 0;
  for (const m of msgs) {
    if (Object.hasOwn(counts, m.room)) counts[m.room] += 1;
  }

  const tabs = document.querySelectorAll('#contact-tabs .contact-tab');
  for (const btn of tabs) {
    const code = btn.dataset.room;
    const info = CONTACTS.find((c) => c.code === code);
    btn.classList.toggle('is-active', code === activeRoom);
    btn.setAttribute('aria-selected', code === activeRoom ? 'true' : 'false');
    btn.textContent = '';
    const nameSpan = document.createElement('span');
    nameSpan.textContent = info ? info.name : code;
    const cntSpan = document.createElement('span');
    cntSpan.className = 'contact-tab-count';
    cntSpan.textContent = `(${counts[code] || 0})`;
    btn.appendChild(nameSpan);
    btn.appendChild(cntSpan);
  }

  const pokeCounts = state.world.poke_counts || {};
  const pCnt = pokeCounts[activeRoom] || 0;
  el('btn-poke').textContent =
    pCnt > 0 ? `⚡ 窗口抖动（已抖 ${pCnt} 次 · 2分钟）` : '⚡ 窗口抖动（2分钟）';
}

function renderChatLog(state) {
  const list = el('chat-log');
  list.textContent = '';
  const allMsgs = state.world.messages || [];
  const roomMsgs = allMsgs.filter((m) => m.room === activeRoom);
  el('chat-count').textContent = `本窗口 ${roomMsgs.length} 条 / 总计 ${allMsgs.length} 条`;

  if (roomMsgs.length === 0) {
    const empty = document.createElement('div');
    empty.className = 'drop-empty';
    empty.textContent = '当前窗口暂无消息，可以主动搭话或从别的窗口转发消息过来。';
    list.appendChild(empty);
    return;
  }

  for (const m of roomMsgs) {
    const item = document.createElement('div');
    item.className = 'chat-item';
    if (m.sender === '我') item.classList.add('is-me');
    if (m.sender === '系统提示' || m.sender === '系统公告') item.classList.add('is-sys');

    const top = document.createElement('div');
    top.className = 'chat-item-top';

    const leftMeta = document.createElement('span');
    const senderSpan = document.createElement('span');
    senderSpan.className = 'chat-sender';
    senderSpan.textContent = m.sender;
    const timeSpan = document.createElement('span');
    timeSpan.textContent = ` · ${m.at}`;
    leftMeta.appendChild(senderSpan);
    leftMeta.appendChild(timeSpan);

    const fwdBtn = document.createElement('button');
    fwdBtn.type = 'button';
    fwdBtn.className = 'btn-mini-fwd';
    fwdBtn.dataset.msgId = m.id;
    fwdBtn.textContent = openForwardMsgId === m.id ? '取消转发' : '转发 →';
    fwdBtn.addEventListener('click', () => {
      openForwardMsgId = openForwardMsgId === m.id ? null : m.id;
      renderChatLog(currentState);
    });

    top.appendChild(leftMeta);
    top.appendChild(fwdBtn);
    item.appendChild(top);

    if (m.forwarded_from) {
      const tag = document.createElement('div');
      tag.className = 'chat-fwd-tag';
      tag.textContent = `转发自：${m.forwarded_from}`;
      item.appendChild(tag);
    }

    const body = document.createElement('div');
    body.className = 'chat-text';
    body.textContent = m.text;
    item.appendChild(body);

    if (openForwardMsgId === m.id) {
      const picker = document.createElement('div');
      picker.className = 'fwd-picker';
      const label = document.createElement('span');
      label.textContent = '转给：';
      picker.appendChild(label);
      for (const target of CONTACTS) {
        const tBtn = document.createElement('button');
        tBtn.type = 'button';
        tBtn.className = 'btn-fwd-target';
        tBtn.dataset.fwdTarget = target.code;
        tBtn.textContent =
          target.code === m.room ? `${target.name}（原样回转）` : target.name;
        tBtn.addEventListener('click', () => {
          openForwardMsgId = null;
          handleResponse(
            parseBridge(bridge.sb_forward(m.id, target.code)),
            `已将消息转发给「${target.name}」`,
          );
          if (target.code !== activeRoom) {
            activeRoom = target.code;
            renderAll();
          }
        });
        picker.appendChild(tBtn);
      }
      item.appendChild(picker);
    }

    list.appendChild(item);
  }
  list.scrollTop = list.scrollHeight;
}

function renderMemoryDropChips(state) {
  const wrap = el('memory-drop-chips');
  wrap.textContent = '';
  const secrets = state.known_secrets || [];
  if (secrets.length === 0) {
    const empty = document.createElement('span');
    empty.className = 'drop-empty';
    empty.textContent = '暂未掌握秘密情报——可向大家套话，或先穿越到 2026-07-28 偷看公开墙再回溯！';
    wrap.appendChild(empty);
    return;
  }
  const activeInfo = CONTACTS.find((c) => c.code === activeRoom);
  for (const s of secrets) {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'btn-mem-chip';
    btn.dataset.secretCode = s.code;
    btn.textContent = `甩给${activeInfo ? activeInfo.name : activeRoom}：${s.label}`;
    btn.addEventListener('click', () => {
      handleResponse(
        parseBridge(bridge.sb_use_memory(s.code, activeRoom)),
        `已向「${activeInfo ? activeInfo.name : activeRoom}」亮出情报`,
      );
    });
    wrap.appendChild(btn);
  }
}

function renderCapsulePanel(state) {
  const w = state.world;
  const badge = el('capsule-status-badge');
  const statusMap = {
    open: '填写中',
    sealed: '已封存',
    expired: '已截止',
    public: '2026 已公开',
  };
  badge.textContent = statusMap[w.capsule_status] || w.capsule_status;

  // Countdown banner if arrived on 2026-07-28 before 14:30
  const cdBanner = el('countdown-banner');
  if (state.current_date === '2026-07-28' && !w.public_wall_open) {
    const hhmm = state.current_time.slice(11);
    const [hh, mm] = hhmm.split(':').map((n) => Number.parseInt(n, 10));
    const leftMin = Math.max(0, 14 * 60 + 30 - (hh * 60 + mm));
    cdBanner.textContent = `⏳ 已抵达 2026 同学聚会现场！距离 14:30 时间胶囊公开墙解封还有 ${leftMin} 分钟（点击顶部「摸鱼 30 分钟」当场见证解封）`;
    cdBanner.classList.remove('hidden');
  } else {
    cdBanner.classList.add('hidden');
  }

  const editorView = el('capsule-editor-view');
  const wallView = el('public-wall-view');

  if (!w.public_wall_open) {
    editorView.classList.remove('hidden');
    wallView.classList.add('hidden');

    el('meta-answer').textContent = w.player_capsule_text || '（空白）';
    el('meta-secrets-count').textContent = `${(w.player_embedded_secrets || []).length} 条`;
    el('meta-bet').textContent = w.bet_placed
      ? '已和林小雨立下冰可乐赌约'
      : w.sealed_after_asking_dm || w.asked_dm_in_this_timeline
        ? '未立约（本时间线已向林小雨套话，她不认账）'
        : '未立约';

    // Only keep unsaved DOM checkbox selections while the capsule is still open;
    // once sealed/expired, checkboxes must strictly mirror committed `player_embedded_secrets`.
    const prevChecked = new Set(w.player_embedded_secrets || []);
    if (w.capsule_status === 'open') {
      for (const i of document.querySelectorAll('#secret-checkboxes input:checked')) {
        prevChecked.add(i.value);
      }
    }

    const box = el('secret-checkboxes');
    box.textContent = '';
    const knownSet = new Set((state.known_secrets || []).map((s) => s.code));
    if (knownSet.size === 0) {
      const hint = document.createElement('span');
      hint.className = 'drop-empty';
      hint.textContent = '（发现任意秘密情报后，可在此勾选写进《2026 预言书》）';
      box.appendChild(hint);
    } else {
      for (const s of ALL_SECRETS) {
        if (!knownSet.has(s.code)) continue;
        const lbl = document.createElement('label');
        lbl.className = 'secret-check-item';
        const cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.value = s.code;
        cb.checked = prevChecked.has(s.code);
        cb.disabled = w.capsule_status !== 'open';
        const txt = document.createElement('span');
        txt.textContent = s.label;
        lbl.appendChild(cb);
        lbl.appendChild(txt);
        box.appendChild(lbl);
      }
    }

    const canEdit = w.capsule_status === 'open';
    el('capsule-text-input').disabled = !canEdit;
    el('btn-write-capsule').disabled = !canEdit;
    el('btn-seal').disabled = !canEdit;
    el('btn-bet').disabled = w.capsule_status !== 'sealed' || w.bet_placed;
  } else {
    editorView.classList.add('hidden');
    wallView.classList.remove('hidden');

    const badges = el('wall-badges');
    badges.textContent = '';
    const addTag = (text, hot = false) => {
      const sp = document.createElement('span');
      sp.className = 'wall-tag' + (hot ? ' is-hot' : '');
      sp.textContent = text;
      badges.appendChild(sp);
    };
    if (w.cola_debt === 'desk_mate_owes') addTag('🥤 赌约大胜：林小雨欠你冰可乐', true);
    else if (w.cola_debt === 'player_owes') addTag('🥤 赌约落败：你欠林小雨冰可乐', true);
    if (w.bf_confession_cancelled) addTag('⚡ 因果改写：赵小胖表白事件已取消', true);
    else if (w.bf_confession_revealed) addTag('📣 赵小胖表白公开社死');
    if (w.prophet_uproar_fired) addTag('🔮《2026 预言书》全班炸锅', true);
    if (w.teacher_raid_fired) addTag('📝 触发过王老师数学卷突击');
    if (w.teacher_touched) addTag('🍵 王老师铭记你的那句话');

    const grid = el('public-cards-grid');
    grid.textContent = '';
    for (const card of w.public_cards || []) {
      const div = document.createElement('div');
      div.className = 'wall-card';

      const head = document.createElement('div');
      head.className = 'wall-card-head';
      const title = document.createElement('span');
      title.className = 'wall-card-title';
      title.textContent = card.title;
      const inspectBtn = document.createElement('button');
      inspectBtn.type = 'button';
      inspectBtn.className = 'btn-mini-fwd';
      inspectBtn.dataset.inspectOwner = card.owner;
      inspectBtn.textContent = '细看并记入记忆（0分钟）';
      inspectBtn.addEventListener('click', () => {
        const res = parseBridge(bridge.sb_inspect_capsule(card.owner));
        handleResponse(res, res.observation?.summary || `已查看 ${card.title}`);
        if (res.ok && res.observation) {
          const gRes = recordGuideFromState(res.state, {
            fact_id: res.observation.fact_id,
            summary: res.observation.summary,
          });
          if (gRes && !gRes.ok) {
            setFeedback(
              `${res.observation.summary}（玩家攻略写入失败：${gRes.error || '存储受限'}）`,
              'error',
            );
          } else if (gRes && gRes.truncated) {
            setFeedback(
              `${res.observation.summary}（玩家攻略已达 10,000 节点上限，新分支已保留在写前日志中）`,
              'error',
            );
          }
          if (card.owner === 'group' || card.owner === 'desk_mate') {
            recordFutureSnapshot(res.state, res.observation.summary);
          }
        }
      });
      head.appendChild(title);
      head.appendChild(inspectBtn);

      const body = document.createElement('div');
      body.className = 'wall-card-text';
      body.textContent = card.text;

      div.appendChild(head);
      div.appendChild(body);
      grid.appendChild(div);
    }
  }

  // Desktop sticky note (zero-popup causality)
  const memoList = el('desktop-memo-list');
  memoList.textContent = '';
  for (const line of w.desktop_memo || []) {
    const li = document.createElement('li');
    li.textContent = line;
    memoList.appendChild(li);
  }
}

function renderMemories(state) {
  const list = el('memory-list');
  list.textContent = '';
  const mems = state.memories || [];
  if (mems.length === 0) {
    const li = document.createElement('li');
    li.textContent = '暂无特殊记忆（试试套话，或先改日期跳去 2026-07-28 看看再回来）';
    list.appendChild(li);
    return;
  }
  for (const m of mems) {
    const li = document.createElement('li');
    li.textContent = m.label;
    list.appendChild(li);
  }
}

function recordFutureSnapshot(state, obsSummary) {
  const snap = {
    time: state.current_time,
    jumps: state.jumps_used,
    capsule: state.world.player_capsule_text || '（空白）',
    secrets: (state.world.player_embedded_secrets || []).length,
    debt: state.world.cola_debt,
    bfCancelled: state.world.bf_confession_cancelled,
    prophet: state.world.prophet_uproar_fired,
    summary: obsSummary,
    actions: (state.active_actions || []).filter((a) => !a.is_sleep).map((a) => a.label),
  };
  futureSnapshots.push(snap);
  if (futureSnapshots.length > 2) futureSnapshots = futureSnapshots.slice(-2);
  renderFutureDiff();
}

function renderFutureDiff() {
  const box = el('dev-future-diff');
  if (futureSnapshots.length < 2) {
    box.textContent =
      futureSnapshots.length === 0
        ? '尚未在 2026 公开墙观察结果。跳到 2026-07-28 14:30+ 并细看不同时间线的公开墙后，这里会自动对比因果变化。'
        : `已记录第 1 次 2026 未来观察（${futureSnapshots[0].time}）。回溯改写 2012 后再次来 2026 细看公开墙即可生成因果对照表。`;
    return;
  }
  const [a, b] = futureSnapshots;
  const rows = [
    ['到达时间', a.time, b.time],
    ['累计穿越', `${a.jumps} 次`, `${b.jumps} 次`],
    ['我的胶囊', a.capsule, b.capsule],
    ['预言条数', `${a.secrets} 条`, `${b.secrets} 条`],
    ['可乐赌约', a.debt, b.debt],
    ['死党表白取消', String(a.bfCancelled), String(b.bfCancelled)],
    ['预言书炸锅', String(a.prophet), String(b.prophet)],
    ['关键行动链', a.actions.join(' → ') || '（无）', b.actions.join(' → ') || '（无）'],
  ];
  box.textContent = '';
  const table = document.createElement('table');
  table.className = 'diff-table';
  const thead = document.createElement('thead');
  const hr = document.createElement('tr');
  for (const h of ['维度', '时间线 #1', '时间线 #2']) {
    const th = document.createElement('th');
    th.textContent = h;
    hr.appendChild(th);
  }
  thead.appendChild(hr);
  table.appendChild(thead);
  const tbody = document.createElement('tbody');
  for (const [k, v1, v2] of rows) {
    const tr = document.createElement('tr');
    if (v1 !== v2) tr.className = 'diff-changed';
    for (const cell of [k, v1, v2]) {
      const td = document.createElement('td');
      td.textContent = cell;
      tr.appendChild(td);
    }
    tbody.appendChild(tr);
  }
  table.appendChild(tbody);
  box.appendChild(table);
}

function renderTelemetry(state) {
  const badge = el('dev-accel-badge');
  const toggleBtn = el('btn-dev-toggle-accel');
  const staticEl = el('dev-accel-static');
  const frontierEl = el('dev-accel-frontier');
  const fHitsEl = el('dev-accel-frontier-hits');
  const cpEl = el('dev-accel-checkpoints');
  const cpHitsEl = el('dev-accel-cp-hits');
  const fullEl = el('dev-accel-full-replays');
  const epochEl = el('dev-accel-epoch');

  const markUnavailable = (reason) => {
    badge.textContent = '遥测不可用';
    badge.className = 'accel-pill is-err';
    staticEl.textContent = '不可用';
    frontierEl.textContent = reason || '异常';
    fHitsEl.textContent = '-';
    cpEl.textContent = '-';
    cpHitsEl.textContent = '-';
    fullEl.textContent = '-';
    epochEl.textContent = '-';
  };

  let res;
  try {
    res = parseBridge(bridge.sb_accel_stats());
  } catch (err) {
    markUnavailable(err?.message || '调用异常');
    return;
  }
  if (!res || !res.ok || !res.stats) {
    markUnavailable(res?.error || '返回失败');
    return;
  }
  const s = res.stats;
  badge.textContent = s.enabled ? '已启用加速' : '全量重放模式';
  badge.className = 'accel-pill ' + (s.enabled ? 'is-on' : 'is-off');
  toggleBtn.textContent = s.enabled ? '关闭加速（对比全量重放）' : '启用加速（Frontier + Checkpoints）';

  staticEl.textContent = `${s.static_event_count} 条`;
  frontierEl.textContent = s.frontier_valid ? '有效 (Valid)' : '未启用 / 失效';
  frontierEl.className = 'accel-val ' + (s.frontier_valid ? 'is-good' : 'is-warn');
  fHitsEl.textContent = String(s.frontier_hits);
  cpEl.textContent = `${s.checkpoint_count} 张 · ${s.estimated_checkpoint_units} 单位`;
  cpHitsEl.textContent = String(s.checkpoint_hits);
  fullEl.textContent = String(s.full_replays);
  fullEl.className = 'accel-val ' + (s.full_replays === 0 ? 'is-good' : 'is-warn');
  epochEl.textContent = `epoch #${state.history_epoch}`;
}

function renderDevPanel(state) {
  el('dev-engine-meta').textContent =
    `${state.story_id} · rules v${state.rules_version} · format_version=2 · static_events=${state.static_event_count}`;

  renderTelemetry(state);

  const dl = el('dev-clock-stats');
  dl.textContent = '';
  const kvs = [
    ['当前时间', `${state.current_time} (${state.current_weekday})`],
    ['秒数余量', `${state.carry_seconds} 秒`],
    ['已用穿越', state.max_jumps == null ? `${state.jumps_used} 次（不限）` : `${state.jumps_used} / ${state.max_jumps} 次`],
    ['静态索引', `${state.static_event_count} 条（O(log E + K) 二路归并）`],
    ['暑假签到', `${state.world.summer_log_days} 天（RecurringRule 生成）`],
    ['历史修订', `epoch #${state.history_epoch}`],
  ];
  for (const [k, v] of kvs) {
    const dt = document.createElement('dt');
    dt.textContent = k;
    const dd = document.createElement('dd');
    dd.textContent = v;
    dl.appendChild(dt);
    dl.appendChild(dd);
  }

  const lastStep = el('dev-last-step');
  if (!state.last_report) {
    lastStep.textContent = '尚无操作记录。';
  } else {
    const r = state.last_report;
    const lines = [
      `方向：${r.direction} (${r.from_time} -> ${r.to_time})`,
      `动作：${r.action_summary || '无'} | 耗穿越：${r.jump_consumed}`,
      `触发事件(${r.triggered_events.length})：${r.triggered_events.map((e) => `${e.id}@${e.at}`).join(', ') || '无'}`,
      `失效事件(${r.invalidated_event_ids.length})：${r.invalidated_event_ids.join(', ') || '无'}`,
      `截断行动(${r.pruned_actions.length})：${r.pruned_actions.map((a) => `#${a.seq} ${a.label}`).join(', ') || '无'}`,
    ];
    lastStep.textContent = lines.join('\n');
  }

  const actList = el('dev-actions-list');
  actList.textContent = '';
  if ((state.active_actions || []).length === 0) {
    const li = document.createElement('li');
    li.textContent = '（空）';
    actList.appendChild(li);
  } else {
    for (const a of state.active_actions) {
      const li = document.createElement('li');
      li.textContent = `#${a.seq} [${a.started_at} -> ${a.completed_at}] ${a.label}`;
      actList.appendChild(li);
    }
  }

  el('dev-events-memories').textContent =
    `已触发事件 (${state.fired_event_ids.length})：\n${state.fired_event_ids.join(', ') || '（无）'}\n\n` +
    `Layer 2 记忆 (${state.memories.length})：\n${state.memories.map((m) => m.label).join('\n') || '（无）'}`;
}

function renderSlotMetas() {
  for (const slot of ['A', 'B']) {
    const raw = safeStorageGet(SANDBOX_SLOTS[slot]);
    const metaEl = el(slot === 'A' ? 'slot-a-meta' : 'slot-b-meta');
    if (!raw) {
      metaEl.textContent = '空';
    } else {
      try {
        const parsed = JSON.parse(raw);
        metaEl.textContent = parsed.meta || '已存';
      } catch {
        metaEl.textContent = '已损坏';
      }
    }
  }
}

function renderAll() {
  if (!currentState) return;
  el('game-clock').textContent = currentState.current_time;
  el('game-weekday').textContent = currentState.current_weekday;
  el('date-input').value = currentState.current_date;

  renderContactTabs(currentState);
  renderChatLog(currentState);
  renderMemoryDropChips(currentState);
  renderCapsulePanel(currentState);
  renderMemories(currentState);
  renderDevPanel(currentState);
  renderSlotMetas();
}

function handleResponse(res, fallbackOkMsg) {
  if (!res) {
    setFeedback('引擎未返回响应', 'error');
    return false;
  }
  if (res.state) {
    currentState = res.state;
  }
  if (!res.ok) {
    setFeedback(res.error || '操作被拒绝', 'error');
    renderAll();
    return false;
  }
  let msg = fallbackOkMsg || '已完成';
  let gRes = null;
  if (res.report) {
    if (res.report.direction === 'backward') {
      clearDraftInputs();
      const inp = el('capsule-text-input');
      if (inp && currentState && currentState.world) {
        inp.value = currentState.world.player_capsule_text || '';
      }
    }
    if (res.report.action_summary) {
      msg = res.report.action_summary;
    } else if (res.report.direction === 'backward') {
      msg = `已回溯到 ${res.report.to_time}（撤回 ${res.report.pruned_actions.length} 条未来行动，主角记忆完整保留）`;
    } else if (res.report.direction === 'forward') {
      msg = `已穿越到 ${res.report.to_time}（自动结算 ${res.report.triggered_events.length} 条事件）`;
    } else if (res.report.triggered_events && res.report.triggered_events.length > 0) {
      msg = `触发事件：${res.report.triggered_events.map((e) => e.summary).join('；')}`;
    }
    gRes = recordGuideFromState(res.state, null);
  }
  if (gRes && !gRes.ok) {
    setFeedback(`${msg}（玩家攻略写入失败：${gRes.error || '存储受限'}）`, 'error');
  } else if (gRes && gRes.truncated) {
    setFeedback(
      `${msg}（玩家攻略已达 10,000 节点上限，新分支已保留在写前日志中未丢弃）`,
      'error',
    );
  } else {
    setFeedback(msg, 'ok');
  }
  renderAll();
  return true;
}

function saveSlot(slot) {
  const exp = parseBridge(bridge.sb_export_save());
  if (!exp.ok) {
    setFeedback(exp.error || '导出存档失败', 'error');
    return;
  }
  const meta = `${currentState.current_time} · ${currentState.jumps_used}次穿越`;
  const wRes = safeStorageSet(
    SANDBOX_SLOTS[slot],
    JSON.stringify({ meta, saveJson: exp.save_json }),
  );
  if (!wRes.ok) {
    setFeedback(`存 ${slot} 档失败：${wRes.error}`, 'error');
    return;
  }
  renderSlotMetas();
  setFeedback(`已写入 ${slot} 档（${meta}）`, 'ok');
}

function clearDraftInputs() {
  openForwardMsgId = null;
  const input = el('capsule-text-input');
  if (input) input.value = '';
  for (const cb of document.querySelectorAll('#secret-checkboxes input[type="checkbox"]')) {
    cb.checked = false;
  }
}

function loadSlot(slot) {
  const raw = safeStorageGet(SANDBOX_SLOTS[slot]);
  if (!raw) {
    setFeedback(`${slot} 档为空`, 'error');
    return;
  }
  let parsed;
  try {
    parsed = JSON.parse(raw);
  } catch {
    setFeedback(`${slot} 档 JSON 损坏，无法读取`, 'error');
    return;
  }
  const res = parseBridge(bridge.sb_import_save(parsed.saveJson));
  if (res.ok) {
    clearDraftInputs();
    futureSnapshots = [];
    const inp = el('capsule-text-input');
    if (inp && res.state && res.state.world) {
      inp.value = res.state.world.player_capsule_text || '';
    }
    renderFutureDiff();
  }
  handleResponse(res, `已读取 ${slot} 档`);
}

function bindEvents() {
  // Contact tabs
  for (const btn of document.querySelectorAll('#contact-tabs .contact-tab')) {
    btn.addEventListener('click', () => {
      activeRoom = btn.dataset.room;
      openForwardMsgId = null;
      renderAll();
    });
  }

  // Date jump & quick chips
  el('btn-jump').addEventListener('click', () => {
    const val = el('date-input').value;
    handleResponse(parseBridge(bridge.sb_jump_date(val)), `已跳转至 ${val}`);
  });
  for (const chip of document.querySelectorAll('[data-quick-date]')) {
    chip.addEventListener('click', () => {
      const target = chip.dataset.quickDate;
      handleResponse(parseBridge(bridge.sb_jump_date(target)), `已跳转至 ${target}`);
    });
  }

  // Time passing
  el('btn-pass-10m').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_sleep_minutes(10)), '摸鱼度过了 10 分钟');
  });
  el('btn-pass-30m').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_sleep_minutes(30)), '摸鱼度过了 30 分钟');
  });
  el('btn-sleep-day').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_sleep_days(1)), '睡过去了 1 天');
  });

  // Chat verbs
  el('btn-talk-hi').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_talk(activeRoom, 'say_hi')));
  });
  el('btn-talk-probe').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_talk(activeRoom, 'probe_secret')));
  });
  el('btn-talk-tease').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_talk(activeRoom, 'tease')));
  });
  el('btn-poke').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_poke(activeRoom)));
  });

  // Capsule verbs
  el('btn-write-capsule').addEventListener('click', () => {
    const txt = el('capsule-text-input').value;
    const checked = Array.from(
      document.querySelectorAll('#secret-checkboxes input:checked'),
    ).map((i) => i.value);
    handleResponse(parseBridge(bridge.sb_write_capsule(txt, checked.join(','))));
  });
  el('btn-seal').addEventListener('click', () => {
    const res = parseBridge(bridge.sb_seal_capsule());
    if (res.ok) {
      clearDraftInputs();
      const inp = el('capsule-text-input');
      if (inp && res.state && res.state.world) {
        inp.value = res.state.world.player_capsule_text || '';
      }
    }
    handleResponse(res);
  });
  el('btn-bet').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_make_bet()));
  });

  // Slots, guide, reset, dev
  el('btn-save-a').addEventListener('click', () => saveSlot('A'));
  el('btn-load-a').addEventListener('click', () => loadSlot('A'));
  el('btn-save-b').addEventListener('click', () => saveSlot('B'));
  el('btn-load-b').addEventListener('click', () => loadSlot('B'));

  el('btn-toggle-guide').addEventListener('click', () => {
    const panel = el('guide-panel');
    const willOpen = panel.classList.contains('hidden');
    panel.classList.toggle('hidden', !willOpen);
    el('btn-toggle-guide').setAttribute('aria-expanded', String(willOpen));
    if (willOpen) renderGuideTree();
  });
  el('btn-close-guide').addEventListener('click', () => {
    el('guide-panel').classList.add('hidden');
    el('btn-toggle-guide').setAttribute('aria-expanded', 'false');
  });

  el('btn-reset').addEventListener('click', () => {
    clearDraftInputs();
    futureSnapshots = [];
    handleResponse(parseBridge(bridge.sb_reset(0)), '已重新开始 2012-07-28 星期六 14:00');
    renderFutureDiff();
  });

  el('btn-toggle-dev').addEventListener('click', () => {
    const panel = el('dev-panel');
    const willOpen = panel.classList.contains('hidden');
    panel.classList.toggle('hidden', !willOpen);
    el('btn-toggle-dev').setAttribute('aria-expanded', String(willOpen));
    el('btn-toggle-dev').textContent = willOpen ? '收起开发者视图' : '展开开发者视图';
    if (willOpen && currentState) renderDevPanel(currentState);
  });

  el('btn-apply-quota').addEventListener('click', () => {
    const rawNum = Number.parseInt(el('dev-max-jumps').value || '0', 10);
    const quota = Number.isFinite(rawNum) && rawNum >= 0 ? rawNum : 0;
    el('dev-max-jumps').value = String(quota);
    clearDraftInputs();
    futureSnapshots = [];
    handleResponse(
      parseBridge(bridge.sb_reset(quota)),
      quota === 0 ? '已按不限穿越额度重启' : `已按穿越额度 ${quota} 次重启`,
    );
    renderFutureDiff();
  });
  el('btn-dev-minigame-22m').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_advance_minutes(22)), '模拟小游戏推进 22 分钟');
  });
  el('btn-dev-add-35s').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_add_seconds(35)), '分段输入推进 35 秒');
  });
  el('btn-dev-read-memo').addEventListener('click', () => {
    const res = parseBridge(bridge.sb_read_memo());
    handleResponse(res, res.observation?.summary || '只读查看便条，时钟未推进');
  });
  el('btn-dev-corrupt-save').addEventListener('click', () => {
    handleResponse(parseBridge(bridge.sb_import_save('{not_valid_json')));
  });
  el('btn-dev-wrong-ver').addEventListener('click', () => {
    const exp = parseBridge(bridge.sb_export_save());
    if (exp.ok) {
      const bad = exp.save_json.replace('"format_version":2', '"format_version":99');
      handleResponse(parseBridge(bridge.sb_import_save(bad)));
    }
  });
  el('btn-dev-toggle-accel').addEventListener('click', () => {
    const cur = parseBridge(bridge.sb_accel_stats());
    const nextEnabled = !(cur.ok && cur.stats && cur.stats.enabled);
    const toggled = parseBridge(bridge.sb_set_acceleration(nextEnabled));
    if (toggled.ok) {
      setFeedback(
        nextEnabled
          ? '已开启 v0.2 Frontier + Checkpoint 实时加速'
          : '已切换为全量重放对照模式',
        'ok',
      );
    } else {
      setFeedback(toggled.error || '切换加速状态失败', 'error');
    }
    renderAll();
  });
  el('btn-dev-clear-storage').addEventListener('click', () => {
    safeStorageRemove(SANDBOX_SLOTS.A);
    safeStorageRemove(SANDBOX_SLOTS.B);
    // Remove per-tab write-ahead logs BEFORE primary guide so peer tabs' storage listeners observe a clean slate.
    for (const k of listStorageKeys()) {
      if (k.startsWith(SANDBOX_SLOTS.guideTabPrefix)) safeStorageRemove(k);
    }
    safeStorageRemove(SANDBOX_SLOTS.guide);
    guideCtrl.resetLocal();
    renderGuideTree();
    renderSlotMetas();
    setFeedback('已清空当前沙盒的本地存档位与玩家攻略', 'ok');
  });

  // Sync cross-tab storage mutations/clears so another tab clearing storage never gets resurrected.
  window.addEventListener('storage', (ev) => {
    if (
      ev.key === null ||
      ev.key === SANDBOX_SLOTS.guide ||
      (typeof ev.key === 'string' && ev.key.startsWith(SANDBOX_SLOTS.guideTabPrefix))
    ) {
      const clearedExternally =
        ev.key === null ||
        (ev.key === SANDBOX_SLOTS.guide && ev.newValue === null);
      guideCtrl.reloadFromStorage(clearedExternally);
      renderGuideTree();
    }
    if (
      ev.key === null ||
      ev.key === SANDBOX_SLOTS.A ||
      ev.key === SANDBOX_SLOTS.B
    ) {
      renderSlotMetas();
    }
  });
}

function init() {
  bindEvents();
  const initial = parseBridge(bridge.sb_view());
  if (!initial.ok) {
    setFeedback(initial.error || '引擎初始化失败', 'error');
    return;
  }
  currentState = initial.state;
  setFeedback(
    '2012 年 7 月 28 日星期六 14:00 · 班级群刚热闹起来，5 个聊天窗口与系统日期全部开放，随便整活！',
    'ok',
  );
  renderAll();
  renderGuideTree();
  renderFutureDiff();
}

init();

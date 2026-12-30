import bridge from './runtime.js';
const { lab_run, lab_stress, lab_solve, lab_enumerate } = bridge;

const $ = id => document.getElementById(id);
const clock = n => {
  const t = n + 8 * 60;
  const two = v => String(v).padStart(2, '0');
  return '04/' + two(1 + Math.floor(t / 1440)) + ' ' + two(Math.floor(t / 60) % 24) + ':' + two(t % 60);
};
const label = {seedling:'幼苗', thriving:'茁壮生长', wilted:'缺水枯萎'};
const named = id => id.startsWith('day2_check') ? '湿度检查' : '最终结算';
const active = () => data[branch.toLowerCase()];
const other = () => branch === 'A' ? 'B' : 'A';
let branch = 'A';
const run = cmd => JSON.parse(lab_run(cmd, branch, Number($('target').value)));
let data = run('reset');

// The diagram is purely illustrative. Every state and outcome comes from MoonBit.
function plantSVG(plant) {
  const dry = plant === 'wilted';
  const bud = plant === 'seedling';
  const leaves = dry
    ? '<path d="M102 154 Q88 100 122 70 Q151 49 157 96" fill="none" stroke="#80653a" stroke-width="6"/><path d="M104 96 Q55 72 42 133 Q82 132 104 96" fill="#af7e42"/><path d="M99 114 Q136 93 141 146 Q105 143 99 114" fill="#907437"/><path d="M155 83 Q122 100 150 122 Q169 123 177 100Z" fill="#b76536"/>'
    : '<path d="M101 157 Q99 96 115 53" stroke="#326847" stroke-width="6" fill="none"/><path d="M103 112 Q41 109 37 51 Q108 53 103 112" fill="#408463"/><path d="M103 137 Q105 73 177 72 Q172 134 103 137" fill="#1e694e"/><path d="M109 81 Q87 42 126 18 Q144 52 109 81" fill="#75a858"/><path d="M51 68L100 109M107 132L162 86M109 79L121 38" stroke="#b1d287" stroke-width="2"/>';
  return '<svg viewBox="0 0 212 202" aria-hidden="true">' +
    '<circle cx="112" cy="97" r="87" fill="#ffffec" opacity=".5"/><path d="M12 175H200M31 174V76L104 15L181 76V174M31 76H181M104 15V76" fill="none" stroke="#728a77" stroke-width="1.6" opacity=".33"/>' +
    '<ellipse cx="114" cy="185" rx="69" ry="6" fill="#5a4d33" opacity=".13"/>' +
    '<g transform="' + (bud?'translate(50 73) scale(.5)':'translate(0 0)') + '">' + leaves + '</g>' +
    '<path d="M62 150H144L136 184Q99 192 70 184Z" fill="#b76442"/><path d="M121 150L115 188L136 184L144 150" fill="#93482d"/><rect x="56" y="145" width="94" height="12" rx="3" fill="#d38256"/></svg>';
}

function showPreview() {
  const target = Number($('target').value);
  $('time').textContent = clock(target);
  $('target').setAttribute('aria-valuetext', clock(target));
  $('minus').disabled = target === 0;
  $('plus').disabled = target === 3120;
  for (const btn of document.querySelectorAll('[data-offset]')) {
    btn.setAttribute('aria-pressed', Number(btn.dataset.offset) === target);
  }
  const {preview:p, error} = run('preview');
  $('jump').disabled = !p || target === active().time;
  if (!p) { $('preview').textContent = error; return; }
  const back = target < active().time;
  const changes = (back ? p.invalidated : p.triggered).map(named).join('、');
  $('preview').textContent = target === active().time ? '已在选定时间。' :
    (back ? '回拨将撤销 ' + p.removed + ' 次行动' + (changes ? '，重置' + changes : '') :
      '前跳' + (changes ? '将触发' + changes : '期间没有新事件')) + '。只影响分支 ' + branch + '。';
}

function render(message = '') {
  for (const id of ['a','b']) {
    const s = data[id];
    const btn = $(id);
    const selected = branch === id.toUpperCase();
    btn.setAttribute('aria-pressed', selected);
    btn.dataset.plant = s.plant;
    const last = s.actions.at(-1);
    btn.innerHTML = '<b>' + id.toUpperCase() + '</b>' + clock(s.time) +
      '<em>' + (selected ? '当前操作' : '点击切换') + '</em><strong>' + label[s.plant] + '</strong>' +
      '湿度 ' + s.moisture + '　·　阀门' + (s.open?'已开':'已关') +
      '<small>' + (last ? clock(last.time) + (s.open ? ' 开阀完成' : ' 关阀完成') : '暂无行动') + '</small>' +
      plantSVG(s.plant);
  }
  const s = active();
  $('which').textContent = branch;
  $('fork').textContent = '用 ' + branch + ' 覆盖 ' + other();
  $('valve').textContent = (s.open?'关阀':'开阀') + '（5 分钟）';
  $('valve').disabled = s.time + 5 > 3120;
  $('message').textContent = message;
  const events = s.fired.map(id => ({time:id.startsWith('day2_check') ? 1680 : 3120, label:named(id)}));
  const items = [...events, ...s.actions].sort((x,y) => x.time-y.time);
  items.push({time:s.time, label:'当前时间'});
  $('history').replaceChildren(...items.map(item => {
    const li = document.createElement('li');
    const at = document.createElement('time');
    at.textContent = clock(item.time);
    li.append(at, item.label);
    return li;
  }));
  $('history').scrollTop = $('history').scrollHeight;
  $('stats').innerHTML = [['共同行动',data.common],['跳转次数',s.jumps],['检查点',s.checkpoints],['缓存命中',s.hits]]
    .map(([name,value]) => '<div><dt>'+name+'</dt><dd>'+value+'</dd></div>').join('');
  showPreview();
}
function setTarget(t) {
  $('target').value = t;
  $('message').textContent = '';
  showPreview();
}
$('target').oninput = e => setTarget(e.target.value);
$('minus').onclick = () => setTarget(Number($('target').value)-1);
$('plus').onclick = () => setTarget(Number($('target').value)+1);
for (const btn of document.querySelectorAll('[data-offset]')) btn.onclick = () => setTarget(btn.dataset.offset);
for (const btn of document.querySelectorAll('[data-branch]')) {
  btn.onclick = () => { branch = btn.dataset.branch; render(); };
}
for (const cmd of ['reset','jump','valve','fork']) {
  $(cmd).onclick = () => {
    if (cmd === 'fork' && !window.confirm('用分支 '+branch+' 的副本替换分支 '+other()+'？原分支 '+other()+' 将丢失。')) return;
    if (cmd === 'reset') {
      branch = 'A';
      $('target').value = 1674;
      $('solver').open = false;
      $('eventsFirst').setAttribute('aria-pressed', 'true');
      $('actionsFirst').setAttribute('aria-pressed', 'false');
    }
    data = run(cmd);
    if (!data.ok) { render(data.error); return; }
    const s = active();
    if (cmd === 'valve') $('target').value = 3120;
    render({
      jump: clock(s.time) + (s.time === 1674 ? ' · 现在开阀可赶在正午前完成。' : ' · 跳转完成'),
      valve: clock(s.time) + ' · 可前跳至最终结算。',
      reset: '已恢复两条示例时间线。',
      fork: '已复制，两条分支可以独立操作。',
    }[cmd]);
  };
}
// One slider covers all starting minutes, including on narrow touchscreens.
// The final moisture and outcome of each path come from the BFS simulation.
const hhmm = n => clock(n).slice(-5);
function showOpenings({paths, latest, attempted, successes, failures}) {
  const strip = $('minuteStrip');
  const last = paths.length - 1;
  const bars = paths.map(path => {
    const bar = document.createElement('span');
    bar.dataset.success = path.success;
    return bar;
  });
  strip.replaceChildren(...bars);
  strip.setAttribute('aria-valuemin', paths[0].start);
  strip.setAttribute('aria-valuemax', paths[last].start);
  $('rangeTotal').textContent = paths.length + ' 个时刻 · 共 ' + attempted + ' 步';
  $('survived').textContent = '存活 ' + successes;
  $('wilted').textContent = '枯萎 ' + failures;
  $('rangeTicks').replaceChildren(...[0, Math.floor(last / 2), last].map(index => {
    const tick = document.createElement('span');
    tick.textContent = hhmm(paths[index].start);
    return tick;
  }));
  let current = -1;
  function select(index) {
    index = Math.max(0, Math.min(last, index));
    if (index === current) return;
    if (current >= 0) bars[current].classList.remove('selected');
    current = index;
    bars[index].classList.add('selected');
    const p = paths[index];
    const details = hhmm(p.start) + ' 开始 → ' + hhmm(p.completed) + ' 完成 · 次日湿度 ' +
      p.moisture + ' · ' + (p.success ? '存活' : '枯萎');
    $('rangeDetails').textContent = details;
    $('rangeDetails').dataset.success = p.success;
    strip.setAttribute('aria-valuenow', p.start);
    strip.setAttribute('aria-valuetext', details);
  }
  strip.onkeydown = e => {
    const index = {ArrowLeft:current-1, ArrowDown:current-1, ArrowRight:current+1,
      ArrowUp:current+1, Home:0, End:last}[e.key];
    if (typeof index !== 'number') return;
    e.preventDefault();
    select(index);
  };
  const point = e => {
    const {left, width} = strip.getBoundingClientRect();
    select(Math.floor((e.clientX - left) / width * paths.length));
  };
  strip.onpointermove = point;
  strip.onpointerdown = e => {
    strip.setPointerCapture(e.pointerId);
    point(e);
  };
  $('openingRange').hidden = false;
  select(paths.findIndex(p => p.start === latest));
}

// A separate engine instance replays the winning plan and a one-minute
// delay under the chosen rule. The main debugger always stays events-first.
function solve(actionsFirst) {
  $('eventsFirst').setAttribute('aria-pressed', !actionsFirst);
  $('actionsFirst').setAttribute('aria-pressed', actionsFirst);
  const r = JSON.parse(lab_solve(actionsFirst));
  const all = JSON.parse(lab_enumerate(actionsFirst));
  $('openingRange').hidden = true;
  $('comparison').replaceChildren();
  $('explanation').textContent = '';
  if (!r.ok || !all.ok || all.latest !== r.start) {
    $('attempts').textContent = '未能验证分界时间。';
    return;
  }
  showOpenings(all);
  $('attempts').textContent = '只找最晚开阀时间时，从 12:00 往前逐分钟试到 ' + hhmm(r.start) +
    '，共验证 ' + r.candidates + ' 个开阀时刻，执行 ' + r.attempted + ' 步。';
  for (const [title, start, finish, moisture] of [
    ['最晚开阀', r.start, r.completed, r.earlyMoisture],
    ['再晚一分钟', r.start + 1, r.lateCompleted, r.lateMoisture],
  ]) {
    const row = document.createElement('div');
    for (const text of [title, hhmm(start) + ' 开始', hhmm(finish) + ' 完成', '次日湿度 ' + moisture]) {
      const cell = document.createElement('span');
      cell.textContent = text;
      row.append(cell);
    }
    $('comparison').append(row);
  }
  $('explanation').textContent = '首次分歧出现在 ' + clock(r.eventTime) + ' 的' + named(r.event) +
    '。两次都触发了同一事件，结果分别为 ' + r.earlySummary.split('：').at(-1) +
    ' 和 ' + r.lateSummary.split('：').at(-1) + '。';
}
$('solver').ontoggle = () => {
  if ($('solver').open) solve($('actionsFirst').getAttribute('aria-pressed') === 'true');
};
$('eventsFirst').onclick = () => solve(false);
$('actionsFirst').onclick = () => solve(true);
$('stress').onclick = async () => {
  $('stress').disabled = true;
  $('timing').textContent = '运行中…';
  await new Promise(resolve => setTimeout(resolve, 20));
  try {
    const start = performance.now();
    const n = lab_stress();
    const ms = performance.now() - start;
    $('timing').textContent = n === 9900 ?
      '本机单次 ' + ms.toFixed(1) + ' ms · 回拨 100 分钟，保留 9,900 次行动，检查点命中。' : '检查失败，请查看引擎日志。';
  } finally { $('stress').disabled = false; }
};
render('试试把 A 回拨到 11:54，再开阀。');

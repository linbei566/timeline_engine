import bridge from './runtime.js';
const { maze_reset, maze_step } = bridge;

const $ = (id) => document.getElementById(id);
const icons = {
  fork: 'M5 18V6m0 10c0-6 13-1 13-9 M2 6a3 3 0 1 0 6 0 3 3 0 1 0-6 0 M15 5a3 3 0 1 0 6 0 3 3 0 1 0-6 0 M2 19a3 3 0 1 0 6 0 3 3 0 1 0-6 0',
  key: 'M14 15a6.5 6.5 0 1 0-5-5l-7 7v5h5v-3h3v-3l2-2M16 7h.01',
  clock: 'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M12 7v5l3 2',
  help: 'M22 12a10 10 0 1 1-20 0 10 10 0 0 1 20 0M9 9a3 3 0 1 1 4.5 2.6c-1 .6-1.5 1-1.5 2.4m0 3h.01',
  full: 'M3 9V3h6M15 3h6v6M21 15v6h-6M9 21H3v-6',
  small: 'M9 3v6H3m12-6v6h6m0 6h-6v6M9 21v-6H3',
  fit: 'M9 3H4v5m11-5h5v5m0 8v5h-5m-6 0H4v-5m4-8h8v8H8z',
  plus: 'M5 12h14M12 5v14',
  minus: 'M5 12h14',
  x: 'M6 6l12 12M6 18L18 6',
  pointer: 'M4 3l16 7-7 2 5 6-3 3-5-6-2 6z',
  swap: 'M4 8h16l-4-4M20 16H4l4 4',
  pause: 'M6.5 5h3v14h-3zM14.5 5h3v14h-3z',
  play: 'M6 4l13 8-13 8z',
  reset: 'M4 4v6h6M4 10a8.5 8.5 0 1 1 1 7',
  step: 'M5 5l10 7-10 7zM19 5v14',
  end: 'M3 6l7 6-7 6zM12 6l7 6-7 6zM22 6v12',
  pulse: 'M2 12h5L10 3l4 18 3-9h5',
  flag: 'M5 22V4q3-3 7-1t8 0v11q-4 2-8 0t-7 1',
  settings:
    'M3 7h5m5 0h8M3 17h9m5 0h4M8 7a2.5 2.5 0 1 1 5 0 2.5 2.5 0 1 1-5 0 M12 17a2.5 2.5 0 1 1 5 0 2.5 2.5 0 1 1-5 0',
  dice: 'M6 3h12q3 0 3 3v12q0 3-3 3H6q-3 0-3-3V6q0-3 3-3M7 7h.7m8.6 10h.7m-5.3-5h.6m-5.3 5h.7m8.6-10h.7',
  shuffle: 'M3 6h2c6 0 7 12 13 12h3m-3-3 3 3-3 3M3 18h2c2 0 3-1 5-4M14 9c2-2 2-3 5-3h2m-3-3 3 3-3 3',
};
const svg = (name) => '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="' + icons[name] + '"/></svg>';
for (const icon of document.querySelectorAll('[data-icon]')) icon.innerHTML = svg(icon.dataset.icon);
function setPressed(selector, prop, value) {
  for (const b of document.querySelectorAll(selector))
    b.setAttribute('aria-pressed', Number(b.dataset[prop]) === value);
}
const num = (v) => v.toLocaleString('en-US');
const clamp = (x, a, b) => Math.min(b, Math.max(a, x));
const prefersStill = matchMedia('(prefers-reduced-motion: reduce)').matches;
const map = $('map');
const ctx = map.getContext('2d', { alpha: false });
const grid = document.createElement('canvas');
const routeLayer = document.createElement('canvas');
const graph = $('graph');
const TAU = 2 * Math.PI;
const tones = [
  '#41f5c2',
  '#46efd8',
  '#37dff8',
  '#51bcff',
  '#709aff',
  '#9b83ff',
  '#c17aff',
  '#e27bf7',
  '#ff83bd',
];
const winner = ['#ffd376', '#74f7dd'];
const loss = '#ff829c';
const stateName = {
  live: '探索中',
  dead: '死路',
  exit: '已抵达',
  late: '闸门已关',
  locked: '缺少钥匙',
  merged: '已合并',
};
let board, config, nodes, layers, cellVisits, seen, peak, visited, exits;
let depth = 0,
  high = 0,
  speed = 1,
  playing = false,
  sprint = false,
  ratio = 0;
let persistentTrails = true,
  lastIdle = 0;
let selected = -1,
  following = false,
  panFollow = false,
  lastNow = 0;
let zoom = 1,
  px = 0,
  py = 0,
  width = 0,
  height = 0,
  dpr = 1;
let unit = 1,
  ox = 0,
  oy = 0,
  cols,
  rows,
  gridDirty = true,
  routesDirty = true;
let redraw = true,
  totalDead = 0,
  raf = 0,
  lastUi = 0,
  lastArrivals = '',
  toastTimer,
  isBroken = false;

function requestPaint() {
  redraw = true;
  if (!raf) raf = requestAnimationFrame(tick);
}
function notify(message, delay = 2300) {
  clearTimeout(toastTimer);
  $('toast').textContent = message;
  $('toast').hidden = false;
  if (delay)
    toastTimer = setTimeout(() => {
      $('toast').hidden = true;
    }, delay);
}
function fatal(error) {
  isBroken = true;
  playing = sprint = false;
  $('status').dataset.code = 'error';
  $('status').textContent = '推演中断';
  $('play').disabled = $('step').disabled = $('finish').disabled = true;
  notify(error.message || String(error), 0);
  console.error(error);
}

// Only MoonBit advances the state. The page caches the compact event layers,
// never a second set of game rules. Older layers are addressable while paused.
function admit(layer) {
  if (!layer.ok) throw new Error(layer.error);
  if (layer.depth !== layers.length) throw new Error('推演层序号不连续');
  layer.tips = [];
  for (const n of layer.nodes) {
    const parent = nodes[n.parent];
    n.depth = layer.depth;
    n.x = (n.cell % cols) + 0.5;
    n.y = Math.floor(n.cell / cols) + 0.5;
    n.children = [];
    if (parent) parent.children.push(n.id);
    // The angle controls a cool-to-warm gradient across the wave. Inventory
    // changes shift the hue, so retracing the same corridor remains visible.
    const angle = Math.atan2(n.y / rows, n.x / cols) / (Math.PI / 2);
    n.tone = clamp(
      Math.round(angle * 7 + (n.key ? 1.4 : 0) + Math.sin((n.x + n.y) * 0.19) * 0.85),
      0,
      tones.length - 1
    );
    if (!seen[n.cell]) {
      seen[n.cell] = 1;
      visited++;
    }
    if (n.kind !== 'merged') cellVisits[n.cell].push(n.id);
    if (n.kind === 'live') layer.tips.push(n);
    if (n.kind === 'dead') totalDead++;
    if (['exit', 'locked', 'late'].includes(n.kind)) {
      n.order = exits.filter((x) => x.kind === 'exit').length;
      n.color = n.kind === 'exit' ? winner[n.order % 2] : loss;
      exits.push(n);
    }
    nodes.push(n);
  }
  peak = Math.max(peak, layer.live);
  layer.peak = peak;
  layer.visited = visited;
  layer.dead = totalDead;
  layer.lastId = nodes.length - 1;
  layer.exits = exits.slice();
  layers.push(layer);
}
function ensure(i) {
  if (layers[i]) return true;
  if (layers.at(-1).status !== 'running') return false;
  admit(JSON.parse(maze_step()));
  return true;
}
function openMaze(next, auto = true) {
  const fresh = JSON.parse(maze_reset(next.size, next.seed, next.mode, next.deadline));
  if (!fresh.ok) {
    notify(fresh.error);
    return;
  }
  config = next;
  board = fresh;
  cols = board.width;
  rows = board.height;
  nodes = [];
  layers = [];
  exits = [];
  cellVisits = Array.from({ length: cols * rows }, () => []);
  seen = new Uint8Array(cellVisits.length);
  depth = high = ratio = peak = visited = totalDead = 0;
  selected = -1;
  following = panFollow = isBroken = false;
  playing = auto;
  sprint = false;
  lastNow = 0;
  lastArrivals = '';
  $('tip').hidden = $('toast').hidden = true;
  $('seed').value = next.seed;
  $('deadline').value = next.deadline || '';
  $('deadline').placeholder = '自动 · ' + board.deadline;
  $('timeRow').hidden = next.mode !== 2;
  $('extraLegend').hidden = next.mode === 0;
  $('extraLegend').textContent = '';
  $('extraLegend').title = next.mode === 2 ? '关闸时间 · 第 ' + board.deadline + ' 分钟' : '';
  setPressed('[data-size]', 'size', next.size);
  setPressed('[data-mode]', 'mode', next.mode);
  setPressed('[data-speed]', 'speed', speed);
  $('dimensions').textContent = cols + ' × ' + rows + '  /  ' + num(cols * rows) + ' 格';
  admit(board);
  fit();
  updateConfigLabel();
  sync();
  requestPaint();
}
function restart(auto) {
  // A fresh run should actually execute the engine again, not play an old film.
  openMaze(config, auto);
}
function enter(i) {
  const last = depth;
  depth = i;
  high = Math.max(high, i);
  ratio = 0;
  if (selected >= 0 && nodes[selected].depth > i) clearSelection();
  if (following && i > last && selected >= 0) {
    const n = nodes[selected];
    const children = n.children.map((id) => nodes[id]).filter((child) => child.depth <= i);
    const next =
      children.find((x) => x.kind === 'live') || children.find((x) => x.kind === 'exit') || children[0];
    if (next) {
      selected = next.id;
      following = next.kind === 'live';
      if (panFollow) center(next);
    } else following = false;
  }
  if (i > last) {
    for (const n of layers[i].nodes) {
      if (n.kind === 'exit' && !n.order && !sprint) notify('找到最短路线 · ' + n.depth + ' 步', 1800);
    }
  }
  if (layers[i].status !== 'running') {
    playing = sprint = false;
  }
  routesDirty = true;
}
function go(n) {
  if (isBroken) return;
  $('toast').hidden = true;
  playing = sprint = false;
  ratio = 0;
  if (n > depth && n > high && !ensure(n)) return;
  enter(clamp(n, 0, layers.length - 1));
  sync();
  requestPaint();
}
function setPlay(on, fast = false) {
  if (isBroken) return;
  if (on && layers[depth].status !== 'running') restart(true);
  playing = on;
  sprint = fast && on;
  if (!playing) ratio = 0;
  lastNow = 0;
  sync();
  requestPaint();
}
function tick(now) {
  raf = 0;
  try {
    const dt = lastNow ? Math.min(100, now - lastNow) : 0;
    lastNow = now;
    const prior = depth;
    if (playing && !document.hidden && !$('guide').open) {
      if (sprint) {
        const end = performance.now() + 11;
        do {
          if (!ensure(depth + 1)) {
            playing = sprint = false;
            break;
          }
          enter(depth + 1);
        } while (playing && performance.now() < end);
      } else {
        ratio += dt * 0.008 * speed;
        while (ratio >= 1 && playing) {
          if (!ensure(depth + 1)) {
            playing = false;
            ratio = 0;
            break;
          }
          const left = ratio - 1;
          enter(depth + 1);
          ratio = playing ? left : 0;
        }
        if (playing) ensure(depth + 1);
      }
    }
    if (depth !== prior && (!playing || !sprint || now - lastUi >= 80)) {
      lastUi = now;
      sync();
    }
    if (redraw || depth !== prior || (playing && !sprint) || (!prefersStill && now - lastIdle >= 40)) {
      paint(now);
      lastIdle = now;
    }
    redraw = false;
    if (!document.hidden && (playing || !prefersStill) && !raf) raf = requestAnimationFrame(tick);
  } catch (err) {
    fatal(err);
  }
}
document.addEventListener('visibilitychange', () => {
  lastNow = 0;
  requestPaint();
});

function updateConfigLabel() {
  const dirty =
    $('seed').value !== String(config.seed) ||
    (config.mode === 2 && $('deadline').value !== String(config.deadline || ''));
  $('generate').querySelector('span').textContent = dirty ? '应用设置' : '换一张迷宫';
  $('generate').querySelector('i').innerHTML = svg(dirty ? 'reset' : 'shuffle');
  return dirty;
}
function randomSeed() {
  let seed;
  do {
    seed = 1 + Math.floor(Math.random() * 999999);
  } while (seed === config.seed);
  return seed;
}
function applyConfig(random = false) {
  const dirty = updateConfigLabel();
  const seed = random || !dirty ? randomSeed() : Number($('seed').value);
  const deadline = config.mode === 2 ? Number($('deadline').value) : 0;
  if (!random && dirty && (!/^\d{1,6}$/.test($('seed').value) || seed < 1)) {
    notify('请输入 1 到 999999 的整数种子');
    $('seed').focus();
    return;
  }
  if (
    config.mode === 2 &&
    $('deadline').value !== '' &&
    (!/^\d+$/.test($('deadline').value) || deadline < 1 || deadline > 30000)
  ) {
    notify('关闸时间为 1 到 30000 分钟，留空可自动设定');
    $('deadline').focus();
    return;
  }
  openMaze({ ...config, seed, deadline }, !prefersStill);
}

// Stable wall raster and path raster. The luminous tips interpolate adjacent
// MoonBit layers at display refresh rate independently of simulation speed.
function resizeSurface(el, w, h) {
  const W = Math.round(w * dpr),
    H = Math.round(h * dpr);
  if (el.width !== W || el.height !== H) {
    el.width = W;
    el.height = H;
  }
}
function resize() {
  width = map.clientWidth;
  height = map.clientHeight;
  dpr = clamp(window.devicePixelRatio || 1, 1.5, 2.5);
  for (const el of [map, grid, routeLayer]) resizeSurface(el, width, height);
  if (!board) return;
  view();
  curve();
}
function cellSize() {
  const pad = width < 580 ? 11 : 22;
  return Math.min((width - pad * 2) / cols, (height - pad * 2) / rows) * zoom;
}
function view() {
  unit = cellSize();
  const mx = Math.max(0, (cols * unit - width) / 2 + 12),
    my = Math.max(0, (rows * unit - height) / 2 + 12);
  px = clamp(px, -mx, mx);
  py = clamp(py, -my, my);
  ox = (width - cols * unit) * 0.5 + px;
  oy = (height - rows * unit) * 0.5 + py;
  gridDirty = routesDirty = true;
  if (selected >= 0) $('inspect').classList.toggle('top', oy + nodes[selected].y * unit > height * 0.6);
  $('zoom').textContent = Math.round(zoom * 100) + '%';
  $('in').disabled = zoom >= 8;
  $('out').disabled = zoom <= 1;
  requestPaint();
}
function center(n) {
  px = (cols / 2 - n.x) * unit;
  py = (rows / 2 - n.y) * unit;
  view();
}
function fit() {
  zoom = 1;
  px = py = 0;
  panFollow = false;
  view();
}
function zoomTo(z, x = width / 2, y = height / 2) {
  const old = zoom;
  zoom = clamp(z, 1, 8);
  const k = zoom / old;
  px = (px - x + width / 2) * k + x - width / 2;
  py = (py - y + height / 2) * k + y - height / 2;
  if (zoom === 1) {
    fit();
    return;
  }
  if (panFollow && selected >= 0) {
    unit = cellSize();
    center(nodes[selected]);
  } else view();
}
function setup(c) {
  c.setTransform(dpr, 0, 0, dpr, 0, 0);
  c.lineJoin = c.lineCap = 'round';
}
function drawMaze() {
  const c = grid.getContext('2d', { alpha: false });
  setup(c);
  c.fillStyle = '#0b0e1b';
  c.fillRect(0, 0, width, height);
  const xMax = ox + unit * cols,
    yMax = oy + unit * rows;
  c.fillStyle = '#1e2236';
  for (let y = 9; y < height; y += 16) for (let x = 10; x < width; x += 16) c.fillRect(x, y, 1.1, 1.1);
  const panel = c.createLinearGradient(ox, oy, xMax, yMax);
  panel.addColorStop(0, '#13192d');
  panel.addColorStop(0.5, '#101426');
  panel.addColorStop(1, '#101324');
  c.fillStyle = panel;
  c.fillRect(ox, oy, unit * cols, unit * rows);
  const line = (x, y, a, b) => {
    c.moveTo(x, y);
    c.lineTo(a, b);
  };
  c.beginPath();
  const left = Math.max(0, Math.floor(-ox / unit)),
    top = Math.max(0, Math.floor(-oy / unit));
  const right = Math.min(cols, Math.ceil((width - ox) / unit)),
    bottom = Math.min(rows, Math.ceil((height - oy) / unit));
  for (let r = top; r < bottom; r++)
    for (let k = left; k < right; k++) {
      const mask = board.open[r * cols + k],
        x = ox + k * unit,
        y = oy + r * unit;
      if (r > 0 && !(mask & 1)) line(x, y, x + unit, y);
      if (k > 0 && !(mask & 8)) line(x, y, x, y + unit);
    }
  c.strokeStyle = unit < 7 ? '#424965' : '#424c70';
  c.lineWidth = clamp(unit * 0.106, 0.69, 3.8);
  c.stroke();
  c.beginPath();
  c.rect(ox, oy, unit * cols, unit * rows);
  c.strokeStyle = '#5e688c';
  c.lineWidth = clamp(unit * 0.12, 0.9, 4);
  c.stroke();
  c.beginPath();
  const gap = width < 600 ? 4 : 7;
  for (const x of [ox, xMax])
    for (const y of [oy, yMax]) {
      const dx = x === ox ? 1 : -1,
        dy = y === oy ? 1 : -1;
      const ax = x - gap * dx,
        ay = y - gap * dy;
      line(ax, ay, ax + dx * 10, ay);
      line(ax, ay, ax, ay + dy * 10);
    }
  c.strokeStyle = '#71799f';
  c.lineWidth = 1.1;
  c.stroke();
  gridDirty = false;
}
function polyline(path, stroke, thick, alpha = 1, c = ctx) {
  c.globalAlpha = alpha;
  c.strokeStyle = stroke;
  c.lineWidth = thick;
  c.stroke(path);
  c.globalAlpha = 1;
}
function strokeGlow(c, path, color, size, strength = 1) {
  polyline(path, color, size * 3.4, 0.07 * strength, c);
  polyline(path, color, size * 1.8, 0.17 * strength, c);
  polyline(path, color, size, 0.88 * strength, c);
  polyline(path, '#f8f6ff', size * 0.32, 0.48 * strength, c);
}
function edge(p, a, b) {
  p.moveTo(ox + a.x * unit, oy + a.y * unit);
  p.lineTo(ox + b.x * unit, oy + b.y * unit);
}
function pathTo(id) {
  const path = [];
  for (let n = nodes[id]; n; n = nodes[n.parent]) path.push(n);
  return path.reverse();
}
let routes = [];
function drawHistory() {
  const c = routeLayer.getContext('2d');
  setup(c);
  c.clearRect(0, 0, width, height);
  const layer = layers[depth],
    end = layer.status !== 'running';
  const thick = clamp(unit * 0.265, 1.2, 7);
  const paths = tones.map(() => new Path2D()),
    fading = tones.map(() => new Path2D()),
    explored = new Path2D();
  // Mark exactly the ancestors whose tips are still exploring. Everything
  // behind a completed spur cools down, without hiding the discovered graph.
  const live = new Uint8Array(layer.lastId + 1);
  for (const n of layer.tips) {
    for (let i = n.id; i >= 0 && !live[i]; i = nodes[i].parent) live[i] = 1;
  }
  for (let i = 1; i <= layer.lastId; i++) {
    const n = nodes[i],
      p = nodes[n.parent];
    const x = ox + unit * n.x,
      y = oy + unit * n.y;
    if (x < -unit || x > width + unit || y < -unit || y > height + unit) continue;
    if (live[i]) edge(paths[n.tone], p, n);
    else if (persistentTrails || (!end && depth - n.depth < 10 && n.kind !== 'merged'))
      edge(fading[n.tone], p, n);
    else edge(explored, p, n);
  }
  polyline(explored, '#516184', thick * 0.61, 0.51, c);
  for (let i = 0; i < tones.length; i++) {
    if (persistentTrails) {
      polyline(fading[i], tones[i], thick * 1.94, 0.105, c);
      polyline(fading[i], tones[i], thick * 0.77, 0.66, c);
    } else polyline(fading[i], tones[i], thick * 0.83, 0.41, c);
    strokeGlow(c, paths[i], tones[i], thick, 1);
  }
  routes = [];
  const successes = layer.exits.filter((n) => n.kind === 'exit');
  const selectedRoute = selected >= 0 ? pathTo(selected) : [];
  // Trace the first arrival last so the shortest shared prefix is distinct.
  if (selected < 0) {
    for (const n of successes.slice().reverse()) {
      const path = pathTo(n.id);
      drawRoute(c, path, n.color, n.order === 0 ? 1 : 0.83);
      routes.push({ path, color: n.color });
    }
  } else {
    c.fillStyle = 'rgba(5,7,20,.47)';
    c.fillRect(0, 0, width, height);
    const color = nodes[selected].color || '#85ffec';
    drawRoute(c, selectedRoute, color, 1);
    routes.push({ path: selectedRoute, color });
  }
  routesDirty = false;
}
function drawRoute(c, route, color, alpha) {
  const p = new Path2D();
  route.forEach((n, i) => {
    const x = ox + n.x * unit,
      y = oy + n.y * unit;
    if (i === 0) p.moveTo(x, y);
    else p.lineTo(x, y);
  });
  strokeGlow(c, p, color, clamp(unit * 0.31, 1.7, 7), alpha);
}
function dot(c, x, y, r, fill) {
  c.beginPath();
  c.arc(x, y, r, 0, TAU);
  c.fillStyle = fill;
  c.fill();
}
function light(x, y, r, color, power = 1) {
  if (x < -r || y < -r || x > width + r || y > height + r) return;
  const g = ctx.createRadialGradient(x, y, 0, x, y, r);
  g.addColorStop(0, color + 'e8');
  g.addColorStop(0.23, color + '80');
  g.addColorStop(0.54, color + '32');
  g.addColorStop(1, color + '00');
  ctx.globalAlpha = power;
  ctx.fillStyle = g;
  ctx.fillRect(x - r, y - r, r * 2, r * 2);
  ctx.globalAlpha = 1;
}
function beacon(cell, type, color, now) {
  const x = ox + ((cell % cols) + 0.5) * unit,
    y = oy + (Math.floor(cell / cols) + 0.5) * unit;
  const r = clamp(unit * 0.42, width < 550 ? 3.5 : 5, 13);
  const pulse = prefersStill ? 0 : (now % 2000) / 2000;
  light(x, y, r * 3.4, color, 0.88);
  ctx.beginPath();
  ctx.arc(x, y, r * (1.3 + 1.8 * pulse), 0, TAU);
  ctx.strokeStyle = color;
  ctx.globalAlpha = 0.6 * (1 - pulse);
  ctx.lineWidth = 1.2;
  ctx.stroke();
  ctx.globalAlpha = 1;
  ctx.save();
  ctx.translate(x, y);
  ctx.lineWidth = clamp(r * 0.28, 1.4, 3);
  ctx.strokeStyle = color;
  ctx.fillStyle = '#121424';
  if (type === 'key') {
    ctx.scale(r / 6, r / 6);
    ctx.rotate(-Math.PI * 0.22);
    ctx.fillStyle = '#121424';
    ctx.beginPath();
    ctx.arc(0, 0, 9, 0, TAU);
    ctx.fill();
    ctx.beginPath();
    ctx.arc(-3, 0, 3.1, 0, TAU);
    ctx.moveTo(0, 0);
    ctx.lineTo(7, 0);
    ctx.lineTo(7, 2.5);
    ctx.moveTo(4, 0);
    ctx.lineTo(4, 2.1);
    ctx.stroke();
  } else if (type === 'start') {
    ctx.beginPath();
    ctx.arc(0, 0, r, 0, TAU);
    ctx.fill();
    ctx.stroke();
    dot(ctx, 0, 0, r * 0.36, color);
  } else {
    ctx.rotate(Math.PI * 0.25);
    ctx.fillRect(-r, -r, 2 * r, 2 * r);
    ctx.strokeRect(-r, -r, 2 * r, 2 * r);
    ctx.fillStyle = color;
    ctx.fillRect(-r * 0.45, -r * 0.45, r * 0.9, r * 0.9);
  }
  ctx.restore();
}
function paint(now) {
  if (!board || !width) return;
  if (gridDirty) drawMaze();
  if (routesDirty) drawHistory();
  setup(ctx);
  ctx.drawImage(grid, 0, 0, width, height);
  ctx.drawImage(routeLayer, 0, 0, width, height);
  const layer = layers[depth];
  const next = ratio > 0 ? layers[depth + 1] : null;
  const dotSize = clamp(unit * 0.2, 1.3, 5.5);
  const thick = clamp(unit * 0.265, 1.2, 7);
  if (selected < 0) {
    ctx.globalCompositeOperation = 'lighter';
    for (const n of next ? next.nodes : layer.tips) {
      const p = next ? nodes[n.parent] : n;
      const x = ox + (p.x + (n.x - p.x) * ratio) * unit,
        y = oy + (p.y + (n.y - p.y) * ratio) * unit;
      const color = tones[n.tone];
      if (next) {
        ctx.beginPath();
        ctx.moveTo(ox + p.x * unit, oy + p.y * unit);
        ctx.lineTo(x, y);
        ctx.strokeStyle = color;
        ctx.lineWidth = thick;
        ctx.stroke();
      }
      light(x, y, dotSize * 5.4, color, 0.95);
      dot(ctx, x, y, dotSize, '#f8f6ff');
    }
    ctx.globalCompositeOperation = 'source-over';
  }
  if (!prefersStill) {
    for (const { path, color } of routes) {
      const step = now * 0.014;
      for (let i = step % 20; i < path.length - 1; i += 20) {
        const a = path[Math.floor(i)],
          b = path[Math.ceil(i)],
          f = i % 1;
        const x = ox + unit * (a.x * (1 - f) + b.x * f),
          y = oy + unit * (a.y * (1 - f) + b.y * f);
        light(x, y, dotSize * 3.6, color, 0.8);
        dot(ctx, x, y, dotSize * 0.7, 'white');
      }
    }
  }
  if (selected >= 0) {
    const s = nodes[selected],
      x = ox + s.x * unit,
      y = oy + s.y * unit;
    ctx.beginPath();
    ctx.arc(x, y, Math.max(6, dotSize * 2.3), 0, TAU);
    ctx.lineWidth = 1.5;
    ctx.strokeStyle = '#ffffff';
    ctx.stroke();
    dot(ctx, x, y, dotSize, 'white');
  }
  beacon(0, 'start', '#5affd1', now);
  beacon(cols * rows - 1, 'end', config.mode === 2 && depth >= board.deadline ? '#ff8098' : '#ffd273', now);
  if (board.keyCell >= 0) beacon(board.keyCell, 'key', '#ffcb5d', now);
}
function curve() {
  const c = graph.getContext('2d'),
    w = graph.clientWidth,
    h = graph.clientHeight;
  if (!board || !w || !layers[depth]) return;
  resizeSurface(graph, w, h);
  setup(c);
  c.clearRect(0, 0, w, h);
  c.beginPath();
  c.setLineDash([2, 4]);
  for (let y = 6; y < h; y += (h - 8) / 3) {
    c.moveTo(0, y);
    c.lineTo(w, y);
  }
  c.lineWidth = 1;
  c.strokeStyle = '#34354d';
  c.stroke();
  c.setLineDash([]);
  const x = (i) => 5 + ((w - 10) * i) / Math.max(1, high),
    y = (i) => h - 4 - ((h - 11) * layers[i].live) / Math.max(layers[high].peak, 3);
  const path = new Path2D();
  path.moveTo(x(0), y(0));
  for (let i = 1; i <= high; i++) path.lineTo(x(i), y(i));
  polyline(path, '#9781f0', 1.5, 0.95, c);
  path.lineTo(x(high), h);
  path.lineTo(x(0), h);
  path.closePath();
  const g = c.createLinearGradient(0, 0, 0, h);
  g.addColorStop(0, '#9678ff66');
  g.addColorStop(1, '#977aff04');
  c.fillStyle = g;
  c.fill(path);
  c.fillStyle = '#c2b6fc77';
  c.fillRect(x(depth), 1, 0.8, h);
  dot(c, x(depth), y(depth), 3, '#d5c8ff');
}

function describe(n) {
  const kind = n.kind === 'live' && n.depth < depth ? '已展开' : stateName[n.kind];
  return (
    '分支 #' +
    n.id +
    ' · ' +
    n.depth +
    ' 步 · ' +
    kind +
    (config.mode === 1 ? (n.key ? ' · 有钥匙' : ' · 无钥匙') : '')
  );
}
function updateSelection() {
  $('inspect').hidden = selected < 0;
  $('showAll').setAttribute('aria-pressed', selected < 0);
  if (selected >= 0) {
    $('tip').hidden = true;
    const n = nodes[selected];
    $('branchText').textContent = describe(n);
    $('inspect').classList.toggle('top', oy + n.y * unit > height * 0.6);
    $('nextNode').hidden = choicesFor(n.cell).length < 2;
  }
  for (const b of $('arrivals').querySelectorAll('button')) {
    b.setAttribute('aria-pressed', Number(b.dataset.id) === selected);
  }
}
function clearSelection() {
  selected = -1;
  following = panFollow = false;
  routesDirty = true;
  updateSelection();
  requestPaint();
}
function choose(id, follow = false) {
  if (selected === id) {
    clearSelection();
    return;
  }
  if (!nodes[id] || nodes[id].depth > depth) return;
  selected = id;
  following = follow && nodes[id].kind === 'live' && nodes[id].depth === depth;
  panFollow = following && zoom > 1;
  routesDirty = true;
  if (panFollow) center(nodes[id]);
  updateSelection();
  requestPaint();
}
function listArrivals(layer) {
  const list = layer.exits,
    done = layer.status !== 'running';
  const sig = [list.length, layer.status, config.mode].join('/');
  if (sig === lastArrivals) return;
  lastArrivals = sig;
  const children = [];
  for (const n of list) {
    const isWin = n.kind === 'exit';
    const b = document.createElement('button');
    b.className = 'arrival';
    b.dataset.id = n.id;
    b.style.setProperty('--route', n.color);
    b.title = '查看从入口到出口的完整历史';
    const direction = nodes[n.parent].cell === cols * rows - 2 ? '西侧' : '北侧';
    const state = isWin
      ? n.depth === list.find((x) => x.kind === 'exit').depth
        ? '最短'
        : '通过'
      : n.kind === 'late'
        ? '超时'
        : '未解锁';
    b.innerHTML =
      '<span>' +
      direction +
      '抵达</span><span class="dist">' +
      n.depth +
      ' 步</span><span class="badge">' +
      state +
      '</span>';
    b.onclick = () => {
      if (zoom > 1) fit();
      choose(n.id);
    };
    children.push(b);
  }
  if (!done && list.length < (config.mode === 1 ? 4 : 2)) {
    for (let i = 0; i < Math.max(1, 2 - list.length); i++) {
      const p = document.createElement('div');
      p.className = 'pending';
      p.textContent = list.length || !i ? '等待抵达' : '等待另一条路线';
      children.push(p);
    }
  }
  $('arrivals').replaceChildren(...children);
  const wins = list.filter((n) => n.kind === 'exit');
  $('outcome').textContent =
    layer.status === 'limit'
      ? '达到搜索上限，仍有未探索的路线。'
      : done
        ? wins.length
          ? '共 ' + wins.length + ' 条通路，最短 ' + wins[0].depth + ' 步。点击记录查看路线。'
          : '两条路线均未能通过。试试延后关闸时间。'
        : config.mode === 1
          ? '带钥匙的分支能原路折返，重新经过走过的格子。'
          : config.mode === 2
            ? '第 ' + board.deadline + ' 分钟关闸。同分钟先关闸，再移动。'
            : list.length
              ? '第一条路线已经抵达，其他分支仍在前进。'
              : '所有分支同步前进，每分钟走一格。';
}
function sync() {
  const layer = layers[depth],
    done = layer.status !== 'running';
  const history = depth < high;
  const state = done
    ? layer.status === 'limit'
      ? '达到上限'
      : '推演完成'
    : sprint
      ? '快速推演'
      : playing
        ? history
          ? '回放中'
          : '推演中'
        : history
          ? '历史回看'
          : '已暂停';
  $('status').textContent = state;
  $('status').dataset.code = history ? 'review' : done ? 'done' : playing ? 'running' : 'paused';
  const label = playing ? '暂停' : done ? '重播' : depth ? '继续' : '播放';
  if ($('play').textContent !== label) {
    $('play').innerHTML = '<i>' + svg(playing ? 'pause' : 'play') + '</i>' + label;
  }
  $('play').disabled = false;
  $('step').disabled = done;
  $('finish').disabled = done || sprint;
  $('active').textContent = num(layer.live);
  $('cells').textContent = num(layer.visited);
  $('cells').title = '共 ' + num(cols * rows) + ' 格 · 累计 ' + num(layer.dead) + ' 条死路';
  $('coverage').textContent =
    (Math.floor((layer.visited * 1000) / (cols * rows)) / 10).toFixed(1).replace(/\.0$/, '') + '%';
  $('merges').textContent = num(layer.merged);
  $('elapsed').textContent = 'T + ' + String(depth).padStart(3, '0') + ' min';
  $('peak').textContent = '分支峰值 ' + layers[high].peak;
  $('history').max = Math.max(high, 1);
  $('history').disabled = high === 0;
  $('history').value = depth;
  $('history').setAttribute('aria-valuetext', '第 ' + depth + ' 分钟，活跃分支 ' + layer.live);
  if (config.mode === 2)
    $('extraLegend').textContent =
      depth >= board.deadline ? '闸门已关' : '还剩 ' + (board.deadline - depth) + ' 分';
  if (config.mode === 1)
    $('extraLegend').textContent = choicesFor(board.keyCell).length ? '已找到钥匙' : '金色钥匙';
  listArrivals(layer);
  updateSelection();
  curve();
}
function choicesFor(cell) {
  return (cellVisits[cell] || []).filter((i) => nodes[i].depth <= depth);
}
function pick(x, y) {
  const col = Math.floor((x - ox) / unit),
    row = Math.floor((y - oy) / unit);
  if (col < 0 || row < 0 || col >= cols || row >= rows) return;
  const cell = row * cols + col;
  const options = choicesFor(cell);
  return { cell, options, node: nodes[options.at(-1)] };
}
function findNext() {
  const ids = choicesFor(nodes[selected].cell);
  const i = ids.indexOf(selected);
  if (ids.length > 1) choose(ids[(i + 1) % ids.length], true);
}
const pointers = new Map();
let drag = false,
  down = null,
  pinch = null;
function point(e) {
  const b = map.getBoundingClientRect();
  return { x: e.clientX - b.left, y: e.clientY - b.top };
}
function pinchState() {
  const [a, b] = Array.from(pointers.values());
  return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2, d: Math.max(2, Math.hypot(a.x - b.x, a.y - b.y)) };
}
map.addEventListener('pointerdown', (e) => {
  if (e.button !== 0) return;
  const p = point(e);
  map.setPointerCapture(e.pointerId);
  pointers.set(e.pointerId, p);
  $('tip').hidden = true;
  if (pointers.size === 1) {
    down = { ...p, px, py };
    drag = false;
  } else if (pointers.size === 2) {
    pinch = pinchState();
    drag = true;
    panFollow = false;
  }
});
map.addEventListener('pointermove', (e) => {
  const p = point(e);
  if (pointers.has(e.pointerId)) {
    pointers.set(e.pointerId, p);
    if (pointers.size === 2 && pinch) {
      const now = pinchState();
      px += now.x - pinch.x;
      py += now.y - pinch.y;
      zoomTo((zoom * now.d) / pinch.d, now.x, now.y);
      pinch = now;
    } else if (pointers.size === 1 && down) {
      if (Math.hypot(p.x - down.x, p.y - down.y) > 5) drag = true;
      if (drag) {
        panFollow = false;
        map.classList.add('grabbing');
        px = down.px + p.x - down.x;
        py = down.py + p.y - down.y;
        view();
      }
    }
    return;
  }
  if (e.pointerType !== 'mouse' || selected >= 0) return;
  const hit = pick(p.x, p.y);
  const tip = $('tip');
  if (!hit?.node) {
    tip.hidden = true;
    return;
  }
  tip.textContent = describe(hit.node);
  tip.hidden = false;
  tip.style.left = clamp(p.x + 13, 3, width - tip.offsetWidth - 5) + 'px';
  tip.style.top = (p.y > 48 ? p.y - tip.offsetHeight - 11 : p.y + 16) + 'px';
});
function up(e) {
  if (!pointers.has(e.pointerId)) return;
  const p = point(e);
  pointers.delete(e.pointerId);
  if (pointers.size === 0) {
    if (!drag && e.type === 'pointerup') {
      const hit = pick(p.x, p.y);
      if (hit?.node) {
        if (selected >= 0 && nodes[selected].cell === hit.cell && hit.options.length > 1) findNext();
        else choose(hit.node.id, true);
      } else if (selected >= 0) clearSelection();
      else notify('光线还没到这里', 1200);
    }
    down = pinch = null;
    map.classList.remove('grabbing');
  } else if (pointers.size === 1) down = { ...pointers.values().next().value, px, py };
}
for (const name of ['pointerup', 'pointercancel', 'lostpointercapture']) map.addEventListener(name, up);
map.addEventListener('pointerleave', () => {
  $('tip').hidden = true;
});
map.addEventListener(
  'wheel',
  (e) => {
    e.preventDefault();
    const { x, y } = point(e);
    panFollow = false;
    zoomTo(zoom * Math.exp(-e.deltaY * (e.deltaMode === 1 ? 0.04 : 0.0019)), x, y);
  },
  { passive: false }
);
$('persist').onclick = () => {
  persistentTrails = !persistentTrails;
  $('persist').setAttribute('aria-checked', persistentTrails);
  $('persist').parentElement.classList.toggle('permanent', persistentTrails);
  routesDirty = true;
  requestPaint();
};
$('in').onclick = () => zoomTo(zoom * 1.35);
$('out').onclick = () => zoomTo(zoom / 1.35);
$('fit').onclick = $('zoom').onclick = fit;
$('showAll').onclick = $('closeInspect').onclick = clearSelection;
$('nextNode').onclick = findNext;
$('play').onclick = () => setPlay(!playing);
$('step').onclick = () => go(depth + 1);
$('reset').onclick = () => restart(false);
$('finish').onclick = () => setPlay(true, true);
$('history').oninput = (e) => go(Math.min(high, Number(e.target.value)));
$('history').onpointerdown = () => setPlay(false);
for (const b of document.querySelectorAll('[data-speed]'))
  b.onclick = () => {
    speed = Number(b.dataset.speed);
    setPressed('[data-speed]', 'speed', speed);
    sprint = false;
    sync();
  };
for (const b of document.querySelectorAll('[data-size]'))
  b.onclick = () => {
    if (config.size !== Number(b.dataset.size))
      openMaze({ ...config, size: Number(b.dataset.size) }, !prefersStill);
  };
for (const b of document.querySelectorAll('[data-mode]'))
  b.onclick = () => {
    const mode = Number(b.dataset.mode);
    if (config.mode !== mode) openMaze({ ...config, mode, deadline: 0 }, !prefersStill);
  };
$('seed').oninput = $('deadline').oninput = updateConfigLabel;
$('config').onsubmit = (e) => {
  e.preventDefault();
  applyConfig();
};
$('shuffle').onclick = () => applyConfig(true);
let resume = false;
$('help').onclick = () => {
  resume = playing;
  if (playing) setPlay(false);
  $('guide').showModal();
};
$('closeHelp').onclick = () => $('guide').close();
$('guide').addEventListener('close', () => {
  if (resume) setPlay(true);
});
$('guide').addEventListener('click', (e) => {
  if (e.target !== $('guide')) return;
  const b = $('guide').getBoundingClientRect();
  if (e.clientX < b.left || e.clientX > b.right || e.clientY < b.top || e.clientY > b.bottom)
    $('guide').close();
});
$('fullscreen').onclick = async () => {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch {
    notify('当前窗口不支持全屏，可用浏览器全屏模式。');
  }
};
document.addEventListener('fullscreenchange', () => {
  const full = !!document.fullscreenElement;
  $('fullscreen').innerHTML = '<i>' + svg(full ? 'small' : 'full') + '</i>';
  $('fullscreen').setAttribute('aria-label', full ? '退出全屏' : '全屏');
  $('fullscreen').title = full ? '退出全屏 (F)' : '全屏 (F)';
  resize();
});
document.addEventListener('keydown', (e) => {
  if (e.ctrlKey || e.metaKey || e.altKey || e.target.tagName === 'INPUT' || $('guide').open || !board)
    return;
  const code = e.code;
  if (code === 'Space' && e.target.tagName === 'BUTTON') return;
  if (code === 'Space') setPlay(!playing);
  else if (code === 'KeyR') restart(false);
  else if (code === 'KeyL') $('persist').click();
  else if (code === 'KeyF') $('fullscreen').click();
  else if (code === 'ArrowRight') go(depth + 1);
  else if (code === 'ArrowLeft') go(depth - 1);
  else if (code === 'Digit0') fit();
  else if (code === 'Equal') zoomTo(zoom * 1.3);
  else if (code === 'Minus') zoomTo(zoom / 1.3);
  else if (code === 'Escape') clearSelection();
  else return;
  e.preventDefault();
});

new ResizeObserver(resize).observe($('field'));
new ResizeObserver(() => {
  if (board) curve();
}).observe(graph);
try {
  resize();
  openMaze({ size: 1, seed: 2130, mode: 0, deadline: 0 }, !prefersStill);
} catch (error) {
  fatal(error);
}

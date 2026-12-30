// Run after scripts/build-web.mjs, or pass a compiled web_bridge.js path.
// Only the maze geometry comes from MoonBit. No generator snapshots or timers.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const file = process.argv[2] ?? new URL('../web/gen/web_bridge.js', import.meta.url);
const { maze_reset, maze_step, lab_run, lab_solve, lab_enumerate } = await import(
  'data:text/javascript;base64,' + readFileSync(file).toString('base64')
);
const reset = (...args) => JSON.parse(maze_reset(...args));
const step = () => JSON.parse(maze_step());
const lab = (cmd = 'state', time = 0) => JSON.parse(lab_run(cmd, 'A', time));
const sizes = [
  [41, 25],
  [65, 39],
  [101, 61],
];
const plain = 0,
  key = 1,
  timed = 2;
const defaultSeed = 2130;
let boards = 0,
  checked = 0,
  replays = 0;

// Decode all four compass bits. Each passage must join actual, adjacent
// coordinates in both directions, including at row boundaries.
function graph({ width, height, open }) {
  assert.equal(open.length, width * height);
  const directions = [
    [0, -1],
    [1, 0],
    [0, 1],
    [-1, 0],
  ];
  return open.map((mask, cell) => {
    assert.ok(Number.isInteger(mask) && mask > 0 && mask <= 15);
    const edges = [];
    for (const [d, [dx, dy]] of directions.entries()) {
      if (!(mask & (1 << d))) continue;
      const x = (cell % width) + dx,
        y = Math.floor(cell / width) + dy;
      assert.ok(x >= 0 && x < width && y >= 0 && y < height, 'off-board passage');
      const target = x + y * width;
      assert.ok(open[target] & (1 << (d ^ 2)), 'one-way passage');
      edges.push(target);
    }
    return edges;
  });
}

// Compute shortest times over the whole graph with inventory, *including*
// immediate reversals. The exit is absorbing, with one result per entrance.
function shortest(edges, keyCell) {
  const exit = edges.length - 1;
  const state = (cell, held, from) => [cell, held, cell === exit ? from : -1].join('/');
  const distance = new Map([[state(0, false, -1), 0]]);
  const queue = [{ cell: 0, held: false, time: 0 }];
  const reached = new Set([0]);
  let first = Infinity;
  for (let i = 0; i < queue.length; i++) {
    const { cell, held, time } = queue[i];
    for (const next of edges[cell]) {
      const has = held || next === keyCell;
      const id = state(next, has, cell);
      if (distance.has(id)) continue;
      distance.set(id, time + 1);
      reached.add(next);
      if (next !== exit) queue.push({ cell: next, held: has, time: time + 1 });
      else if (keyCell < 0 || has) first = Math.min(first, time + 1);
    }
  }
  assert.equal(reached.size, edges.length, 'cell unreachable without crossing the exit');
  assert.ok(Number.isFinite(first), 'exit unreachable');
  return { state, distance, first };
}

// Rebuild witnesses from the actual bridge IDs, as the UI does. Follow the
// incoming trail of a merged node, never the target's potentially shorter one.
function replay(nodes, node, depth, edges, board) {
  const path = [];
  for (let n = node; n; n = nodes[n.parent]) {
    assert.ok(n.parent < n.id);
    path.push(n);
  }
  path.reverse();
  assert.equal(path.length, depth + 1);
  assert.equal(path[0].cell, 0);
  let held = false;
  for (let i = 1; i < path.length; i++) {
    const from = path[i - 1].cell,
      to = path[i].cell;
    assert.notEqual(from, edges.length - 1);
    assert.ok(edges[from].includes(to), 'replay crossed a wall');
    held ||= to === board.keyCell;
    assert.equal(path[i].key, held);
  }
  if (node.cell === edges.length - 1 && node.kind !== 'merged') {
    // The close event fires before an action completing in the very same minute.
    const locked = board.keyCell >= 0 && !held;
    const late = board.deadline > 0 && depth >= board.deadline;
    assert.equal(node.kind, locked ? 'locked' : late ? 'late' : 'exit');
  }
  replays++;
}

function guards() {
  const invalid = [
    [],
    [-1, 1, 0, 0],
    [3, 1, 0, 0],
    [0, 0, 0, 0],
    [0, 1000000, 0, 0],
    [0, 1, -1, 0],
    [0, 1, 3, 0],
    [0, 1, 2, -1],
    [0, 1, 2, 30001],
  ];
  for (let i = 0; i < 4; i++) {
    for (const bad of [undefined, null, true, '1', 1.5, NaN, Infinity, 2 ** 32 + 1, [], {}]) {
      const args = [1, defaultSeed, plain, 0];
      args[i] = bad;
      invalid.push(args);
    }
  }
  for (const args of invalid) {
    const result = reset(...args);
    assert.equal(result.ok, false);
    assert.ok(result.error);
  }
  assert.ok(JSON.parse(lab_solve(false)).ok);
  assert.ok(JSON.parse(lab_enumerate(true)).ok);
}

// Check the public layer protocol against shortest() and the expected
// choices from every live parent, in parent then compass order.
function check(size, seed, mode, deadline = 0, original = null) {
  try {
    return checkBoard(reset(size, seed, mode, deadline), size, mode, deadline, original);
  } catch (error) {
    console.error('Failed maze_reset(%d, %d, %d, %d)', size, seed, mode, deadline);
    throw error;
  }
}

function checkBoard(board, size, mode, deadline, original) {
  assert.equal(board.ok, true, board.error);
  assert.deepEqual([board.width, board.height], sizes[size]);
  if (original) assert.deepEqual(board.open, original.open, 'mode changed the geometry');
  const edges = graph(board);
  const goal = edges.length - 1;
  assert.equal(edges[goal].length, 2, 'exit needs two approaches');
  if (mode === key) {
    assert.ok(Number.isInteger(board.keyCell) && board.keyCell > 0 && board.keyCell < goal);
    assert.equal(edges[board.keyCell].length, 1, 'key must require a return from a dead end');
  } else assert.equal(board.keyCell, -1);
  const { state, distance, first } = shortest(edges, board.keyCell);
  assert.equal(board.deadline, mode === timed ? deadline || first + 1 : 0);

  const nodes = [],
    seen = new Map(),
    replayed = new Set();
  let layer = board,
    depth = 0,
    merged = 0,
    best = Infinity;
  let pending = [{ parent: -1, cell: 0, held: false }];
  for (;;) {
    assert.equal(layer.ok, true, layer.error);
    assert.equal(layer.depth, depth);
    assert.equal(layer.nodes.length, pending.length, 'wrong number of new nodes');
    const next = [];
    let live = 0;
    for (const [i, node] of layer.nodes.entries()) {
      const { parent, cell, held } = pending[i];
      const from = nodes[parent];
      const id = nodes.length;
      assert.deepEqual([node.id, node.parent, node.cell, node.key], [id, parent, cell, held]);
      const name = state(cell, held, from?.cell ?? -1);
      const target = seen.get(name);
      assert.equal(node.to, target ?? -1);
      if (target !== undefined) {
        assert.equal(node.kind, 'merged');
        merged++;
      } else {
        assert.equal(depth, distance.get(name), 'nonminimal first discovery');
        seen.set(name, id);
        if (cell !== goal) {
          const pickup = held && !from?.key;
          const moves = edges[cell].filter((to) => pickup || to !== from?.cell);
          assert.equal(node.kind, moves.length ? 'live' : 'dead');
          if (moves.length) live++;
          for (const to of moves) {
            next.push({ parent: id, cell: to, held: held || to === board.keyCell });
          }
        }
      }
      nodes.push(node);
      if (cell === goal || (!replayed.has(node.kind) && node.kind !== 'live')) {
        replay(nodes, node, depth, edges, board);
        replayed.add(node.kind);
      }
      if (node.kind === 'exit') best = Math.min(best, depth);
    }
    assert.deepEqual(
      [layer.live, layer.attempted, layer.rejected, layer.merged],
      [live, nodes.length - 1, 0, merged]
    );
    assert.equal(layer.status, live ? 'running' : 'exhausted');
    if (!live) break;
    if (boards === 0 && depth === 1) guards(); // No invalid reset may disturb this wave.
    pending = next;
    depth++;
    layer = step();
  }
  assert.equal(seen.size, distance.size, 'pruning dropped a reachable state');
  if (mode === key) {
    for (const kind of ['exit', 'locked']) {
      assert.equal(nodes.filter((n) => n.kind === kind).length, edges[goal].length);
    }
  }
  assert.equal(best, board.deadline && first >= board.deadline ? Infinity : first);
  assert.deepEqual(step(), { ...layer, nodes: [] }, 'stepping an exhausted wave changed it');
  boards++;
  checked += nodes.length;
  return { open: board.open, first };
}

assert.equal(step().ok, false, 'no maze exists before reset');
assert.ok(lab('reset').ok);
const paused = lab('jump', 1674);
assert.ok(paused.ok);
for (const [size, seed] of [
  [1, defaultSeed],
  [0, 1],
  [2, 999999],
]) {
  const base = check(size, seed, plain);
  const locked = check(size, seed, key, 0, base);
  assert.ok(locked.first > base.first, 'key placement must require a detour');
  check(size, seed, timed, 0, base);
  // Derive the exact tie and one-minute margin from this map, not a fixture.
  check(size, seed, timed, base.first, base);
  check(size, seed, timed, base.first + 1, base);
}
const extra = check(0, 4, timed, 0);
check(0, 4, timed, 1, extra);
check(0, 4, timed, 30000, extra);
const initial = reset(1, defaultSeed, key, 0);
const next = step();
assert.deepEqual(reset(1, defaultSeed, key, 0), initial);
assert.deepEqual(step(), next, 'reset must restart from the same first layer');
assert.deepEqual(lab(), paused, 'maze simulation changed the greenhouse');
console.log(
  'PASS maze: %d boards, %d nodes, %d replayed trails, deadline ties, guards and isolation',
  boards,
  checked,
  replays
);

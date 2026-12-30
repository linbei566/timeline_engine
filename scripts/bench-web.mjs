// Node 24. Run node scripts/build-web.mjs --release before this benchmark.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { gzipSync } from 'node:zlib';

const js = new URL('../web/gen/web_bridge.js', import.meta.url);
const wasm = new URL('../web/gen/web_bridge.wasm', import.meta.url);
const contract = new URL('../web/bridge-contract.js', import.meta.url);
const adapter = new URL('../web/wasm-bridge.js', import.meta.url);

// Bypass the common browser loader. A Wasm failure must fail this benchmark.
async function load(backend) {
  if (backend === 'js') {
    const [{ assertBridge }, api] = await Promise.all([import(contract), import(js)]);
    assertBridge(api);
    return api;
  }
  const { createWasmBridge } = await import(adapter);
  return createWasmBridge(readFileSync(wasm));
}

// Compress files separately, as they would be served over HTTP.
function sizes(name, files) {
  let raw = 0, gzip = 0;
  for (const file of files) {
    const bytes = readFileSync(file);
    raw += bytes.length;
    gzip += gzipSync(bytes, { level: 9 }).length;
  }
  console.log(`${name}  raw=${raw}  gzip-9=${gzip} bytes`);
}

const median = times => times.sort((a, b) => a - b)[times.length >> 1].toFixed(2);
function report(label, samples) {
  console.log(`${label}  JS=${median(samples[0])} ms  Wasm-GC=${median(samples[1])} ms`);
}

// Each child times only local import / instantiation. Fresh processes avoid
// module cache hits. File reads can benefit from the OS cache for both builds.
function startup() {
  const times = [[], []];
  for (let i = 0; i < 5; i++) {
    for (const k of [i % 2, 1 - i % 2]) {
      const args = [process.argv[1], '--init', k ? 'wasm' : 'js'];
      const ms = Number(execFileSync(process.execPath, args, { encoding: 'utf8', windowsHide: true }));
      assert.ok(Number.isFinite(ms) && ms > 0);
      times[k].push(ms);
    }
  }
  report('Local initialization (median of 5 fresh processes)', times);
}

function maze(bridge) {
  const layers = [JSON.parse(bridge.maze_reset(2, 2130, 1, 0))];
  while (layers.at(-1).status === 'running') {
    if (layers.length > 2 * 101 * 61) throw new Error('Maze did not finish');
    layers.push(JSON.parse(bridge.maze_step()));
  }
  return layers;
}

function checkMaze(layers) {
  const first = layers[0], last = layers.at(-1);
  assert.ok(layers.every((layer, depth) => layer.ok && layer.depth === depth));
  assert.deepEqual([first.width, first.height, first.keyCell], [101, 61, 5874]);
  assert.equal(last.status, 'exhausted');
  assert.equal(layers.reduce((n, layer) => n + layer.nodes.length, 0), 14247);
  const arrivals = kind => layers.flatMap(l => l.nodes.filter(n => n.kind === kind).map(() => l.depth));
  assert.deepEqual(arrivals('locked'), [200, 208]);
  assert.deepEqual(arrivals('exit'), [266, 288]);
}

function greenhouse(bridge) {
  return Array.from({ length: 100 }, (_, i) => {
    const actionsFirst = i % 2 === 1;
    return [JSON.parse(bridge.lab_solve(actionsFirst)), JSON.parse(bridge.lab_enumerate(actionsFirst))];
  });
}

function checkGreenhouse(rows) {
  for (const [i, [solution, all]] of rows.entries()) {
    assert.ok(solution.ok && all.ok);
    assert.equal(solution.start, 1674 + i % 2);
    assert.equal(all.latest, solution.start);
    assert.deepEqual([all.paths.length, all.successes, all.attempted], [31, 25 + i % 2, 93]);
  }
}

// A small call can spend a larger fraction of its time crossing the
// boundary. Vary the minute and retain every string for untimed comparison.
function dates(bridge) {
  const results = new Array(50000);
  for (let i = 0; i < results.length; i++) {
    results[i] = bridge.smoke_jump_date(2028, 2, 29, 13, i % 60, 2024, 2, 29);
  }
  return results;
}

function checkDates(results) {
  const expected = Array.from({ length: 60 }, (_, i) => 'OK:2024-02-29 13:' + String(i).padStart(2, '0'));
  assert.ok(results.every((value, i) => value === expected[i % 60]));
}

function measure(bridges, label, run, check) {
  const times = [[], []];
  for (let i = 0; i < 9; i++) {
    const result = [];
    for (const k of [i % 2, 1 - i % 2]) {
      const start = performance.now();
      result[k] = run(bridges[k]);
      const ms = performance.now() - start;
      if (i >= 2) times[k].push(ms);
    }
    // Check every layer, route and policy response outside the timed region.
    assert.deepEqual(result[0], result[1], `${label} differs between backends in round ${i + 1}`);
    check(result[0]);
  }
  report(label, times);
}

if (process.argv[2] === '--init') {
  const start = performance.now();
  const bridge = await load(process.argv[3]);
  const ms = performance.now() - start;
  assert.equal(typeof bridge.maze_reset, 'function');
  console.log(ms);
} else {
  if (![js, wasm, contract, adapter].every(existsSync) || [js, wasm].some(file => existsSync(new URL(file.href + '.map')))) {
    throw new Error('Expected both Release builds. Run node scripts/build-web.mjs --release');
  }
  console.log('Node', process.version, process.platform, process.arch);
  sizes('JS + contract', [js, contract]);
  sizes('Wasm-GC + adapter + contract', [wasm, adapter, contract]);
  startup();
  const bridges = [await load('js'), await load('wasm')];
  console.log('Median of 7 alternating runs after 2 warmups. Maze and greenhouse include JSON.parse.');
  measure(bridges, 'Key maze 101x61 seed 2130, reset through exhaustion', maze, checkMaze);
  measure(bridges, 'Greenhouse, 100 solve + enumerate pairs across both policies', greenhouse, checkGreenhouse);
  measure(bridges, '50,000 short date jumps (string result)', dates, checkDates);
  console.log('PASS full response parity and expected results');
}

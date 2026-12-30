// Run after scripts/build-web.mjs. Each suite gets independent JS and
// Wasm-GC sessions, with the same calls and assertions as the JS-only probes.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const driver = import.meta.main ?? (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url));
const jsFile = new URL('../web/gen/web_bridge.js', import.meta.url);
let active;
function loadJS(file, instance) {
  // A custom build path can be outside the project's ESM package.
  return import('data:text/javascript;base64,' + readFileSync(file).toString('base64') + '#' + instance);
}

export async function loadTestBridge(file = jsFile) {
  if (!driver) return loadJS(file, 'standalone');
  assert.ok(active, 'missing Wasm-GC probe session');
  return active;
}

const counts = new Map();
const examples = new Map();
const totalCalls = () => [...counts.values()].reduce((a, b) => a + b, 0);

function compare(js, wasm) {
  const names = Object.keys(js).sort();
  assert.deepEqual(Object.keys(wasm).sort(), names, 'bridge API mismatch');
  for (const name of names) {
    assert.equal(wasm[name].length, js[name].length, name + ' Function.length');
  }
  // The adapter forwards zero-argument exports directly. A JS fallback
  // cannot occupy a WebAssembly function table entry.
  const native = new WebAssembly.Table({ element: 'anyfunc', initial: 1 });
  native.set(0, wasm.lab_stress);
  assert.equal(typeof native.get(0), 'function');

  function both(name, jsArgs, wasmArgs = jsArgs) {
    const count = (counts.get(name) ?? 0) + 1;
    try {
      const left = js[name](...jsArgs);
      const right = wasm[name](...wasmArgs);
      if (left !== right && typeof left === 'string' && name !== 'smoke_jump_date') {
        assert.equal(typeof right, 'string');
        assert.deepEqual(JSON.parse(right), JSON.parse(left));
      } else {
        assert.equal(right, left);
      }
      // Keep one known-good argument list for each guarded export. A bad
      // first parameter must not mask a missing check at a later position.
      if (js[name].length && !examples.has(name)) {
        const valid = name === 'smoke_jump_date' ? left.startsWith('OK:') : JSON.parse(left).ok;
        if (valid) examples.set(name, jsArgs);
      }
      counts.set(name, count);
      return [left, right];
    } catch (error) {
      throw new Error(name + ' comparison #' + count + ': ' + error.message.slice(0, 500));
    }
  }
  const api = Object.fromEntries(names.map(name => [name, (...args) => both(name, args)[1]]));
  return { api, both, js, wasm };
}

// Views include worlds, memories, actions and last reports. Read them outside
// the telemetry window because view() itself can increment frontier_hits.
function state(b) {
  return [b.tc_view(), b.sb_view(), b.tc_clock_status(), b.sb_clock_status(), b.lab_run('state', 'A', 0)];
}

function stats(b) {
  return [b.tc_accel_stats(), b.sb_accel_stats()];
}

function checkGuards({ api, js, wasm }, signatures) {
  assert.ok(JSON.parse(api.lab_run('jump', 'A', 1674)).ok);
  assert.ok(JSON.parse(api.maze_reset(0, 4, 1, 0)).ok);
  assert.equal(JSON.parse(api.maze_step()).depth, 1);
  const sessions = [js, wasm];
  const initial = sessions.map(state);
  assert.deepEqual(initial[0].map(s => JSON.parse(s)), initial[1].map(s => JSON.parse(s)));
  assert.ok(sessions.every(b => stats(b).every(s => JSON.parse(s).stats.enabled)));
  const before = totalCalls();
  let positions = 0;
  for (const [name, fn] of Object.entries(js)) {
    if (!fn.length) continue;
    const args = examples.get(name);
    assert.equal(args?.length, fn.length, 'no valid argument list for ' + name);
    const types = { number: 'i', string: 's', boolean: 'b' };
    assert.equal(args.map(v => types[typeof v]).join(''), signatures[name], name + ' argument types');
    for (const [i, value] of args.entries()) {
      const reject = input => {
        const previous = sessions.map(stats);
        const raw = api[name](...input);
        const where = name + ' argument ' + i;
        assert.deepEqual(sessions.map(stats), previous, where + ' changed acceleration stats');
        assert.deepEqual(sessions.map(state), initial, where + ' changed a session');
        if (name === 'smoke_jump_date') assert.equal(raw, 'ERR:invalid_integer_argument');
        else assert.equal(JSON.parse(raw).ok, false, where);
      };
      reject(args.slice(0, i));
      const invalid = [undefined, null, 1n, Symbol('invalid'), {}];
      if (typeof value === 'number') invalid.push('1', true, 1.5, NaN, Infinity, 2 ** 31, -(2 ** 31) - 1);
      else if (typeof value === 'boolean') invalid.push(0, 1, 'true');
      else invalid.push(1, true, []);
      for (const bad of invalid) reject(args.with(i, bad));
      positions++;
    }
  }
  console.log('PASS argument guards and unchanged sessions/stats: %d exports, %d positions, %d calls',
    examples.size, positions, totalCalls() - before);
  assert.equal(JSON.parse(api.maze_step()).depth, 2, 'a rejected call reset the paused maze');
}

function crossImport({ api, both }, prefix) {
  const tc = prefix === 'tc';
  const name = op => prefix + '_' + op;
  const ok = raw => {
    const out = JSON.parse(raw);
    assert.equal(out.ok, true, out.error);
    return out;
  };
  const run = (op, ...args) => ok(api[name(op)](...args));
  const text = '芒果🌙 / e\u0301\n"星"\\灯\u0000';
  run('reset', 3);
  run('set_acceleration', false);
  if (tc) {
    run('sleep_days', 1);
    run('ask_favorite');
    run('write_answer', text);
    run('read_chat');
  } else {
    run('talk', 'desk_mate', 'probe_secret');
    run('write_capsule', text, 'desk_mate_fruit');
    run('read_memo');
  }
  run(tc ? 'advance_seconds' : 'add_seconds', 37);
  const [jsSave, wasmSave] = both(name('export_save'), []).map(raw => ok(raw).save_json);
  run('reset', 0);
  run('set_acceleration', true);
  // Reset before swapping real wire strings, then continue playing.
  both(name('import_save'), [wasmSave], [jsSave]).forEach(ok);
  const world = run('view').state.world;
  assert.equal(tc ? world.answer : world.player_capsule_text, text);
  assert.equal(run('clock_status').status.carry_seconds, 37);
  run('actions_since', 0, 0);
  assert.deepEqual(JSON.parse(run('export_save').save_json), JSON.parse(jsSave));
  run('seal_capsule');
  run('jump_date', '2026-07-28');
  run('advance_minutes', 40);
  if (tc) assert.ok(run('open_capsule').observation.summary.includes(text));
  else run('sleep_days', 1);
}

function verifySignatures(signatures) {
  const mbti = readFileSync(new URL('../web_bridge/pkg.generated.mbti', import.meta.url), 'utf8');
  const codes = { Int32: 'i', String: 's', Bool: 'b' };
  const declared = {};
  for (const line of mbti.split(/\r?\n/)) {
    if (!line.startsWith('pub fn ')) continue;
    const [, name, params] = /^pub fn (\w+)\(([^)]*)\) -> \w+$/.exec(line);
    declared[name] = params ? params.split(', ').map(t => {
      assert.ok(Object.hasOwn(codes, t), 'unknown bridge input type ' + t);
      return codes[t];
    }).join('') : '';
  }
  assert.deepEqual(signatures, declared, 'web bridge and MoonBit input signatures differ');
}

// Rebuild only the export section of the real function-only module, in
// memory. Section lengths and indices are unsigned LEB128 integers.
function editExports(bytes, edit) {
  let cursor = 8; // magic and version
  const read = () => {
    let value = 0;
    for (let shift = 0; shift < 35; shift += 7) {
      const byte = bytes.readUInt8(cursor++);
      value |= (byte & 127) << shift;
      if (byte < 128) return value;
    }
    throw new Error('invalid section integer');
  };
  const encode = n => n < 128 ? [n] : [128 | (n & 127), ...encode(n >>> 7)];
  while (cursor < bytes.length) {
    const id = bytes[cursor++];
    const sizeAt = cursor;
    const size = read();
    const end = cursor + size;
    if (id !== 7) {
      cursor = end;
      continue;
    }
    const entries = new Map();
    for (let count = read(); count > 0; count--) {
      const len = read();
      const name = bytes.toString('utf8', cursor, cursor + len);
      cursor += len;
      assert.equal(bytes[cursor++], 0, 'expected a function export');
      entries.set(name, read());
    }
    assert.equal(cursor, end);
    edit(entries);
    const body = encode(entries.size);
    for (const [name, index] of entries) {
      body.push(...encode(Buffer.byteLength(name)), ...Buffer.from(name), 0, ...encode(index));
    }
    return Buffer.concat([bytes.subarray(0, sizeAt), Buffer.from(encode(body.length)), Buffer.from(body), bytes.subarray(end)]);
  }
  throw new Error('missing export section');
}

async function main() {
  const { compileWasmBridge, createWasmBridge } = await import('../web/wasm-bridge.js');
  const { assertBridge, signatures } = await import('../web/bridge-contract.js');
  verifySignatures(signatures);
  const bytes = readFileSync(new URL('../web/gen/web_bridge.wasm', import.meta.url));
  await assert.rejects(() => createWasmBridge(bytes.subarray(0, 4)));
  await assert.rejects(() => createWasmBridge(new Response(null, { status: 404 })));
  for (const [edit, mismatch] of [
    [e => e.set('sb_xiew', e.get('sb_view')).delete('sb_view'), /sb_view/],
    [e => e.set('sb_xiew', e.get('sb_view')), /sb_xiew/],
    [e => e.set('tc_view', e.get('sb_poke')), /tc_view/],
  ]) {
    // These must compile and instantiate. Only the public contract is wrong.
    const changed = await compileWasmBridge(editExports(bytes, edit));
    const raw = new WebAssembly.Instance(changed, {}).exports;
    assert.throws(() => assertBridge(raw), mismatch);
    await assert.rejects(() => createWasmBridge(changed), mismatch);
  }
  const session = async (id, source = bytes) => compare(await loadJS(jsFile, id), await createWasmBridge(source));
  const compiled = await compileWasmBridge(bytes);
  assert.ok(compiled instanceof WebAssembly.Module);
  // Streaming treats a MIME parameter as a type mismatch on some engines.
  // A valid module with this common server header must still load as bytes.
  const withCharset = new Response(bytes, { headers: { 'content-type': 'application/wasm; charset=utf-8' } });
  assertBridge(await createWasmBridge(withCharset));
  const untouched = await createWasmBridge(compiled);
  const initial = state(untouched);
  const initialStats = stats(untouched);
  const extra = await session('cross-import', compiled);
  assertBridge(extra.js);
  assertBridge(extra.wasm);
  const date = [2028, 2, 29, 13, 7, 2024, 2, 29];
  assert.equal(extra.api.smoke_jump_date(...date), 'OK:2024-02-29 13:07');
  crossImport(extra, 'tc');
  crossImport(extra, 'sb');
  // Also exercise both browser response paths without a network dependency.
  const sources = {
    bridge: bytes,
    lab: new Response(bytes, { headers: { 'content-type': 'application/octet-stream' } }),
    maze: new Response(bytes, { headers: { 'content-type': 'application/wasm' } }),
  };
  for (const suite of ['bridge', 'lab', 'maze']) {
    active = (await session(suite, sources[suite])).api;
    const before = totalCalls();
    await import('./check-' + suite + '.mjs');
    if (process.exitCode) throw new Error('failed ' + suite + ' probes');
    const after = totalCalls();
    assert.ok(after > before, 'no differential calls in ' + suite);
    console.log('PASS JS vs Wasm-GC: %s (%d calls)', suite, after - before);
  }
  assert.deepEqual([...counts.keys()].sort(), Object.keys(extra.api).sort(), 'untested bridge exports');
  checkGuards(extra, signatures);
  assert.deepEqual(stats(untouched), initialStats);
  assert.deepEqual(state(untouched), initial);
  assert.equal(JSON.parse(untouched.maze_step()).ok, false);
  console.log('PASS MoonBit signatures, arity, mismatched exports and isolated sessions from one module');
  console.log('PASS JS vs Wasm-GC: all %d exports, %d calls, bidirectional TC/SB saves and Unicode',
    counts.size, totalCalls());
}

// Resolve this helper module before the suites import loadTestBridge back.
if (driver) main().catch(error => {
  console.error(error);
  process.exitCode = 1;
});

import { assertBridge, signatures } from './bridge-contract.js';

// Validate JS values before the WebAssembly boundary coerces them. Errors
// match the JS backend, including the current stats on invalid toggles.
const validators = {
  i: v => Number.isInteger(v) && v >= -2147483648 && v <= 2147483647,
  s: v => typeof v === 'string',
  b: v => typeof v === 'boolean',
};

const errors = Object.freeze({
  maze_reset: '迷宫参数必须为整数',
  smoke_jump_date: () => 'ERR:invalid_integer_argument',
  lab_solve: () => '{"ok":false}',
  lab_enumerate: () => '{"ok":false}',
  // An invalid branch returns the current views without resetting either.
  lab_run: raw => raw.lab_run('state', '', 0),
  tc_reset: '穿越额度必须为 0～2147483647 之间的整数',
  tc_sleep_days: '睡眠天数必须为 32 位整数',
  tc_advance_minutes: '推进分钟数必须为 32 位整数',
  tc_advance_seconds: '推进秒数必须为 32 位整数',
  tc_actions_since: 'epoch 与 after_seq 必须为 32 位整数',
  tc_jump_date: '目标日期必须为 YYYY-MM-DD 字符串',
  tc_write_answer: '答案必须为字符串',
  tc_import_save: '存档内容必须为 JSON 字符串',
  tc_migrate_slot_save: '存档内容必须为 JSON 字符串',
  tc_set_acceleration: raw => toggleError('加速开关参数必须为布尔值（true 或 false）', raw.tc_accel_stats()),
  sb_reset: '穿越额度参数必须是有效 32 位整数',
  sb_sleep_days: '睡觉天数必须是有效 32 位整数',
  sb_sleep_minutes: '摸鱼分钟数必须是有效 32 位整数',
  sb_add_seconds: '推进秒数必须是有效 32 位整数',
  sb_advance_minutes: '推进分钟数必须是有效 32 位整数',
  sb_actions_since: 'known_epoch 与 after_seq 必须是有效 32 位整数',
  sb_jump_date: '日期参数必须是字符串',
  sb_import_save: '存档正文必须是 JSON 字符串',
  sb_poke: '目标联系人参数必须是字符串',
  sb_inspect_capsule: '胶囊主人参数必须是字符串',
  sb_forward: '消息 ID 与目标联系人参数必须是字符串',
  sb_talk: '联系人与话题参数必须是字符串',
  sb_use_memory: '情报与目标联系人参数必须是字符串',
  sb_write_capsule: '胶囊正文与预言条目参数必须是字符串',
  sb_set_acceleration: raw => toggleError('加速开关参数必须是布尔值 (true / false)', raw.sb_accel_stats()),
});

function toggleError(error, reply) {
  return JSON.stringify({ ok: false, error, stats: JSON.parse(reply).stats });
}

// Specialize once on setup. Named arguments preserve Function.length and
// avoid allocating a rest array for each short call.
function guard(fn, signature, reject) {
  const [a, b, c, d, e, f, g, h] = Array.from(signature, k => validators[k]);
  switch (signature.length) {
    case 1: return x => a(x) ? fn(x) : reject();
    case 2: return (x, y) => a(x) && b(y) ? fn(x, y) : reject();
    case 3: return (x, y, z) => a(x) && b(y) && c(z) ? fn(x, y, z) : reject();
    case 4: return (w, x, y, z) => a(w) && b(x) && c(y) && d(z) ? fn(w, x, y, z) : reject();
    case 8: return (x1, x2, x3, x4, x5, x6, x7, x8) =>
      a(x1) && b(x2) && c(x3) && d(x4) && e(x5) && f(x6) && g(x7) && h(x8)
        ? fn(x1, x2, x3, x4, x5, x6, x7, x8) : reject();
    default: throw new Error('Unsupported bridge signature: ' + signature);
  }
}

// Share compiled code across independent sessions, never their mutable state.
export async function compileWasmBridge(source) {
  const options = { builtins: ['js-string'], importedStringConstants: 'strings' };
  const isResponse = typeof Response !== 'undefined' && source instanceof Response;
  if (isResponse && !source.ok) throw new Error('web_bridge.wasm HTTP ' + source.status);
  // Use bytes when the server appends a charset. Some streaming
  // implementations accept only the exact MIME type.
  const streaming = isResponse && WebAssembly.compileStreaming &&
    source.headers.get('content-type') === 'application/wasm';
  return streaming
    ? WebAssembly.compileStreaming(source, options)
    : WebAssembly.compile(isResponse ? await source.arrayBuffer() : source, options);
}

// Accept bytes, a fetch Response or a module from compileWasmBridge.
export async function createWasmBridge(source) {
  const module = source instanceof WebAssembly.Module ? source : await compileWasmBridge(source);
  if (WebAssembly.Module.imports(module).length) {
    throw new Error('WebAssembly JS string builtins are unavailable');
  }
  const raw = new WebAssembly.Instance(module, {}).exports;
  assertBridge(raw);
  const api = Object.create(null);
  for (const [name, signature] of Object.entries(signatures)) {
    if (!signature) {
      api[name] = raw[name];
      continue;
    }
    const error = errors[name];
    if (!error) throw new Error('Missing error response: ' + name);
    api[name] = guard(raw[name], signature, () =>
      typeof error === 'function' ? error(raw) : JSON.stringify({ ok: false, error }));
  }
  return Object.freeze(api);
}

// The WebAssembly boundary would silently coerce non-numbers to i32 and
// pass arbitrary externrefs to string builtins. Check JS values first, as
// the JS target does in web_bridge/guard_js.mbt. The differential suite
// checks the replies, including the live stats on invalid toggle requests.
const int = v => Number.isInteger(v) && v >= -2147483648 && v <= 2147483647;
const str = v => typeof v === 'string';
const bool = v => typeof v === 'boolean';
const signatures = {
  maze_reset: [[int, int, int, int], '迷宫参数必须为整数'],
  smoke_jump_date: [Array(8).fill(int), () => 'ERR:invalid_integer_argument'],
  lab_solve: [[bool], () => '{"ok":false}'],
  lab_enumerate: [[bool], () => '{"ok":false}'],
  // An invalid branch returns the current views without resetting either.
  lab_run: [[str, str, int], raw => raw.lab_run('state', '', 0)],
  tc_reset: [[int], '穿越额度必须为 0～2147483647 之间的整数'],
  tc_sleep_days: [[int], '睡眠天数必须为 32 位整数'],
  tc_advance_minutes: [[int], '推进分钟数必须为 32 位整数'],
  tc_advance_seconds: [[int], '推进秒数必须为 32 位整数'],
  tc_actions_since: [[int, int], 'epoch 与 after_seq 必须为 32 位整数'],
  tc_jump_date: [[str], '目标日期必须为 YYYY-MM-DD 字符串'],
  tc_write_answer: [[str], '答案必须为字符串'],
  tc_import_save: [[str], '存档内容必须为 JSON 字符串'],
  tc_migrate_slot_save: [[str], '存档内容必须为 JSON 字符串'],
  tc_set_acceleration: [[bool], raw => toggleError('加速开关参数必须为布尔值（true 或 false）', raw.tc_accel_stats())],
  sb_reset: [[int], '穿越额度参数必须是有效 32 位整数'],
  sb_sleep_days: [[int], '睡觉天数必须是有效 32 位整数'],
  sb_sleep_minutes: [[int], '摸鱼分钟数必须是有效 32 位整数'],
  sb_add_seconds: [[int], '推进秒数必须是有效 32 位整数'],
  sb_advance_minutes: [[int], '推进分钟数必须是有效 32 位整数'],
  sb_actions_since: [[int, int], 'known_epoch 与 after_seq 必须是有效 32 位整数'],
  sb_jump_date: [[str], '日期参数必须是字符串'],
  sb_import_save: [[str], '存档正文必须是 JSON 字符串'],
  sb_poke: [[str], '目标联系人参数必须是字符串'],
  sb_inspect_capsule: [[str], '胶囊主人参数必须是字符串'],
  sb_forward: [[str, str], '消息 ID 与目标联系人参数必须是字符串'],
  sb_talk: [[str, str], '联系人与话题参数必须是字符串'],
  sb_use_memory: [[str, str], '情报与目标联系人参数必须是字符串'],
  sb_write_capsule: [[str, str], '胶囊正文与预言条目参数必须是字符串'],
  sb_set_acceleration: [[bool], raw => toggleError('加速开关参数必须是布尔值 (true / false)', raw.sb_accel_stats())],
};

function toggleError(error, reply) {
  return JSON.stringify({ ok: false, error, stats: JSON.parse(reply).stats });
}

// Each call starts a fresh set of sessions. The caller supplies bytes
// (Node or offline) or a fetch Response (online, compiled while streaming).
export async function createWasmBridge(source) {
  const options = { builtins: ['js-string'], importedStringConstants: 'strings' };
  const isResponse = typeof Response !== 'undefined' && source instanceof Response;
  if (isResponse && !source.ok) throw new Error('web_bridge.wasm HTTP ' + source.status);
  const streaming = isResponse && WebAssembly.compileStreaming &&
    source.headers.get('content-type')?.split(';')[0].trim() === 'application/wasm';
  const module = streaming
    ? await WebAssembly.compileStreaming(source, options)
    : await WebAssembly.compile(isResponse ? await source.arrayBuffer() : source, options);
  if (WebAssembly.Module.imports(module).length) {
    throw new Error('WebAssembly JS string builtins are unavailable');
  }
  const raw = new WebAssembly.Instance(module, {}).exports;
  const api = Object.create(null);
  for (const name of Object.keys(signatures)) {
    if (raw[name]?.length !== signatures[name][0].length) throw new Error('Wasm signature mismatch: ' + name);
  }
  for (const [name, fn] of Object.entries(raw)) {
    if (typeof fn !== 'function') continue;
    if (!fn.length) {
      api[name] = fn;
      continue;
    }
    if (!Object.hasOwn(signatures, name)) throw new Error('Missing Wasm guard: ' + name);
    const [checks, error] = signatures[name];
    api[name] = (...args) => {
      for (let i = 0; i < checks.length; i++) {
        if (!checks[i](args[i])) {
          return typeof error === 'function' ? error(raw) : JSON.stringify({ ok: false, error });
        }
      }
      return fn(...args);
    };
  }
  return Object.freeze(api);
}

// Public input signatures of web_bridge/pkg.generated.mbti, checked by
// scripts/check-wasm.mjs. Each letter represents one required argument:
// i = Int32, s = String, b = Bool. Empty signatures are required exports too.
export const signatures = Object.freeze({
  lab_enumerate: 'b',
  lab_run: 'ssi',
  lab_solve: 'b',
  lab_stress: '',
  maze_reset: 'iiii',
  maze_step: '',
  sb_accel_stats: '',
  sb_actions_since: 'ii',
  sb_add_seconds: 'i',
  sb_advance_minutes: 'i',
  sb_clock_status: '',
  sb_export_save: '',
  sb_forward: 'ss',
  sb_import_save: 's',
  sb_inspect_capsule: 's',
  sb_jump_date: 's',
  sb_make_bet: '',
  sb_poke: 's',
  sb_read_memo: '',
  sb_reset: 'i',
  sb_seal_capsule: '',
  sb_set_acceleration: 'b',
  sb_sleep_days: 'i',
  sb_sleep_minutes: 'i',
  sb_talk: 'ss',
  sb_use_memory: 'ss',
  sb_view: '',
  sb_write_capsule: 'ss',
  smoke_jump_date: 'iiiiiiii',
  tc_accel_stats: '',
  tc_actions_since: 'ii',
  tc_advance_minutes: 'i',
  tc_advance_seconds: 'i',
  tc_ask_favorite: '',
  tc_clock_status: '',
  tc_export_save: '',
  tc_import_save: 's',
  tc_jump_date: 's',
  tc_make_bet: '',
  tc_migrate_slot_save: 's',
  tc_open_capsule: '',
  tc_read_chat: '',
  tc_reset: 'i',
  tc_seal_capsule: '',
  tc_set_acceleration: 'b',
  tc_sleep_days: 'i',
  tc_view: '',
  tc_write_answer: 's',
});

// Validate before any view or action is used. A cached bundle may still be
// a valid module while exposing the wrong API for this version of the page.
export function assertBridge(api) {
  for (const [name, args] of Object.entries(signatures)) {
    if (typeof api[name] !== 'function' || api[name].length !== args.length) {
      throw new Error('Bridge signature mismatch: ' + name);
    }
  }
  for (const name of Object.keys(api)) {
    if (!Object.prototype.hasOwnProperty.call(signatures, name)) {
      throw new Error('Unexpected bridge export: ' + name);
    }
  }
}

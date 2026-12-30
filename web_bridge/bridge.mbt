///|
/// JS ESM bridge exposing the MoonBit TimelineEngine + Time Capsule story to the browser.
/// Zero causality logic is duplicated in JavaScript; all transitions execute inside MoonBit.

///|
let session_ref : Ref[
  @engine.TimelineEngine[
    @tc.CapsuleWorld,
    @tc.CapsuleAction,
    @tc.CapsuleEvent,
    @tc.CapsuleMemory,
    @tc.CapsuleObservation,
  ],
] = Ref(@tc.start_capsule_session())

///|
fn json_escape(s : String) -> String {
  Json::string(@tc.sanitize_utf16(s)).stringify()
}

///|
fn json_array(items : Array[String]) -> String {
  let buf = StringBuilder()
  buf.write_char('[')
  for i = 0; i < items.length(); i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    buf.write_string(items[i])
  }
  buf.write_char(']')
  buf.to_string()
}

///|
fn status_code(s : @tc.CapsuleStatus) -> String {
  match s {
    Locked => "locked"
    Draft => "draft"
    Sealed => "sealed"
    Public => "public"
  }
}

///|
fn debt_code(d : @tc.ColaDebt) -> String {
  match d {
    NoDebt => "none"
    DeskMateOwesPlayer => "desk_mate_owes"
    PlayerOwesDeskMate => "player_owes"
  }
}

///|
fn debt_label(d : @tc.ColaDebt) -> String {
  match d {
    NoDebt => "无债务"
    DeskMateOwesPlayer => "同桌欠你一瓶可乐"
    PlayerOwesDeskMate => "你欠同桌一瓶可乐"
  }
}

///|
fn action_label(a : @tc.CapsuleAction) -> String {
  match a {
    SleepDays(n) => "睡 " + n.to_string() + " 天"
    AskDeskMateFavorite => "问同桌最爱吃什么"
    WriteAnswer(ans) => "写下答案「" + ans + "」"
    SealCapsule => "封存时间胶囊"
    MakeColaBet => "和同桌打赌一瓶可乐"
  }
}

///|
fn memory_json(m : @tc.CapsuleMemory) -> String {
  match m {
    KnowsFavorite(food) =>
      "{\"kind\":\"knows_favorite\",\"label\":" +
      json_escape("记得同桌最爱吃「" + food + "」") +
      ",\"value\":" +
      json_escape(food) +
      "}"
    SawPublicOutcome(ans, debt) => {
      let display_ans = if ans == "" { "（未填写答案）" } else { ans }
      "{\"kind\":\"saw_outcome\",\"label\":" +
      json_escape(
        "亲眼见过 2026 公开结果：答案「" +
        display_ans +
        "」→ " +
        debt_label(debt),
      ) +
      ",\"answer\":" +
      json_escape(ans) +
      ",\"display_answer\":" +
      json_escape(display_ans) +
      ",\"debt\":" +
      json_escape(debt_code(debt)) +
      "}"
    }
  }
}

///|
fn action_key(a : @tc.CapsuleAction) -> String {
  match a {
    SleepDays(n) => "sleep_days:" + n.to_string()
    AskDeskMateFavorite => "ask_favorite"
    WriteAnswer(ans) => "write_answer:" + json_escape(ans)
    SealCapsule => "seal_capsule"
    MakeColaBet => "make_bet"
  }
}

///|
fn is_sleep_action(a : @tc.CapsuleAction) -> Bool {
  match a {
    SleepDays(_) => true
    _ => false
  }
}

///|
fn action_record_json(rec : @engine.ActionRecord[@tc.CapsuleAction]) -> String {
  "{\"seq\":" +
  rec.seq.to_string() +
  ",\"started_at\":" +
  json_escape(rec.started_at.format()) +
  ",\"completed_at\":" +
  json_escape(rec.completed_at.format()) +
  ",\"action_key\":" +
  json_escape(action_key(rec.payload)) +
  ",\"is_sleep\":" +
  (if is_sleep_action(rec.payload) { "true" } else { "false" }) +
  ",\"label\":" +
  json_escape(action_label(rec.payload)) +
  "}"
}

///|
fn direction_code(d : @engine.JumpDirection) -> String {
  match d {
    NoChange => "none"
    Forward => "forward"
    Backward => "backward"
  }
}

///|
fn step_report_json(
  rep : @engine.StepReport[@tc.CapsuleAction, @tc.CapsuleMemory],
) -> String {
  let trig : Array[String] = []
  for i = 0; i < rep.triggered_events.length(); i = i + 1 {
    let e = rep.triggered_events[i]
    trig.push(
      "{\"id\":" +
      json_escape(e.id) +
      ",\"at\":" +
      json_escape(e.at.format()) +
      ",\"summary\":" +
      json_escape(e.summary) +
      "}",
    )
  }
  let inv : Array[String] = []
  for i = 0; i < rep.invalidated_event_ids.length(); i = i + 1 {
    inv.push(json_escape(rep.invalidated_event_ids[i]))
  }
  let pruned : Array[String] = []
  for i = 0; i < rep.pruned_actions.length(); i = i + 1 {
    pruned.push(action_record_json(rep.pruned_actions[i]))
  }
  let mems : Array[String] = []
  for i = 0; i < rep.added_memories.length(); i = i + 1 {
    mems.push(memory_json(rep.added_memories[i]))
  }
  let act_sum = match rep.action_summary {
    None => "null"
    Some(s) => json_escape(s)
  }
  "{\"direction\":" +
  json_escape(direction_code(rep.direction)) +
  ",\"from_time\":" +
  json_escape(rep.from_time.format()) +
  ",\"to_time\":" +
  json_escape(rep.to_time.format()) +
  ",\"triggered_events\":" +
  json_array(trig) +
  ",\"invalidated_event_ids\":" +
  json_array(inv) +
  ",\"pruned_actions\":" +
  json_array(pruned) +
  ",\"added_memories\":" +
  json_array(mems) +
  ",\"action_summary\":" +
  act_sum +
  ",\"jump_consumed\":" +
  (if rep.jump_consumed { "true" } else { "false" }) +
  "}"
}

///|
fn error_message(err : @engine.EngineError) -> String {
  match err {
    InvalidDate(s) => "非法日期：" + s
    NegativeDuration => "时间消耗不能为负数"
    SameDayRejected => "无法跳转到同一天"
    BeforeOrigin => "无法将系统日期设置为起点之前的时刻"
    AfterMaxDate =>
      "无法将系统日期设置为超出可抵达上限的日期"
    NoJumpsRemaining => "剩余穿越次数已耗尽，无法继续修改日期"
    ArrivalBlocked(r) => "无法抵达目标日期：" + r
    ActionRejected(r) => r
    SaveVersionMismatch(r) => "存档版本不兼容：" + r
    SaveStoryMismatch(r) => "存档故事标识不匹配：" + r
    CorruptedSave(r) => "存档数据损坏：" + r
    EventIdConflict(r) => "事件 ID 冲突：" + r
    InvalidStaticEvent(r) => "静态事件配置非法：" + r
    RecurrenceBudgetExceeded(r) => "周期事件超出生成上限：" + r
  }
}

///|
fn encode_view_json(
  eng : @engine.TimelineEngine[
    @tc.CapsuleWorld,
    @tc.CapsuleAction,
    @tc.CapsuleEvent,
    @tc.CapsuleMemory,
    @tc.CapsuleObservation,
  ],
) -> String {
  let v = eng.view()
  let chats : Array[String] = []
  for i = 0; i < v.world.chat_log.length(); i = i + 1 {
    let m = v.world.chat_log[i]
    chats.push(
      "{\"at\":" +
      json_escape(m.at.format()) +
      ",\"sender\":" +
      json_escape(m.sender) +
      ",\"text\":" +
      json_escape(m.text) +
      "}",
    )
  }
  let acts : Array[String] = []
  for i = 0; i < v.active_actions.length(); i = i + 1 {
    acts.push(action_record_json(v.active_actions[i]))
  }
  let fired : Array[String] = []
  for i = 0; i < v.fired_event_ids.length(); i = i + 1 {
    fired.push(json_escape(v.fired_event_ids[i]))
  }
  let mems : Array[String] = []
  for i = 0; i < v.memories.length(); i = i + 1 {
    mems.push(memory_json(v.memories[i]))
  }
  let answer_json = match v.world.answer {
    None => "null"
    Some(a) => json_escape(a)
  }
  let max_jumps_json = match v.max_jumps {
    None => "null"
    Some(n) => n.to_string()
  }
  let last_rep_json = match eng.last_step_report() {
    None => "null"
    Some(r) => step_report_json(r)
  }
  "{\"story_id\":" +
  json_escape(v.story_id) +
  ",\"rules_version\":" +
  json_escape(v.rules_version) +
  ",\"origin\":" +
  json_escape(v.origin.format()) +
  ",\"current_time\":" +
  json_escape(v.current_time.format()) +
  ",\"current_date\":" +
  json_escape(v.current_time.date().format()) +
  ",\"carry_seconds\":" +
  v.carry_seconds.to_string() +
  ",\"jumps_used\":" +
  v.jumps_used.to_string() +
  ",\"max_jumps\":" +
  max_jumps_json +
  ",\"world\":{\"activity_open\":" +
  (if v.world.activity_open { "true" } else { "false" }) +
  ",\"capsule_status\":" +
  json_escape(status_code(v.world.capsule_status)) +
  ",\"answer\":" +
  answer_json +
  ",\"bet_placed\":" +
  (if v.world.bet_placed { "true" } else { "false" }) +
  ",\"debt\":" +
  json_escape(debt_code(v.world.debt)) +
  ",\"debt_label\":" +
  json_escape(debt_label(v.world.debt)) +
  ",\"chat_log\":" +
  json_array(chats) +
  "},\"active_actions\":" +
  json_array(acts) +
  ",\"fired_event_ids\":" +
  json_array(fired) +
  ",\"memories\":" +
  json_array(mems) +
  ",\"last_report\":" +
  last_rep_json +
  "}"
}

///|
fn wrap_step_result(
  res : Result[
    @engine.StepReport[@tc.CapsuleAction, @tc.CapsuleMemory],
    @engine.EngineError,
  ],
) -> String {
  match res {
    Ok(rep) =>
      "{\"ok\":true,\"report\":" +
      step_report_json(rep) +
      ",\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
    Err(e) =>
      "{\"ok\":false,\"error\":" +
      json_escape(error_message(e)) +
      ",\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
  }
}

///|
/// `smoke_jump_date(cur_y, cur_m, cur_d, cur_h, cur_min, target_y, target_m, target_d)`
/// takes the current year, month, day, hour and minute followed by the target
/// year, month and day. The result is plain text. Do not JSON-decode it.
/// Success returns `OK:YYYY-MM-DD HH:MM` with the original time of day.
/// Invalid input returns `ERR:<reason>`. No session is modified.
#export_name("smoke_jump_date")
pub fn smoke_jump_date(
  cur_y : Int32,
  cur_m : Int32,
  cur_d : Int32,
  cur_h : Int32,
  cur_min : Int32,
  target_y : Int32,
  target_m : Int32,
  target_d : Int32,
) -> String {
  if !js_is_strict_i32(cur_y) ||
    !js_is_strict_i32(cur_m) ||
    !js_is_strict_i32(cur_d) ||
    !js_is_strict_i32(cur_h) ||
    !js_is_strict_i32(cur_min) ||
    !js_is_strict_i32(target_y) ||
    !js_is_strict_i32(target_m) ||
    !js_is_strict_i32(target_d) {
    return "ERR:invalid_integer_argument"
  }
  match @engine.GameTime::new(cur_y, cur_m, cur_d, cur_h, cur_min) {
    None => "ERR:invalid_current_time"
    Some(now) =>
      match @engine.CalendarDate::new(target_y, target_m, target_d) {
        None => "ERR:invalid_target_date"
        Some(target) =>
          match now.try_with_date(target) {
            Some(next) => "OK:" + next.format()
            None => "ERR:invalid_date_combination"
          }
      }
  }
}

///|
fn is_valid_non_negative_i32(v : Int32) -> Bool {
  js_is_strict_i32(v) && v >= 0
}

///|
fn invalid_arg_json(msg : String) -> String {
  "{\"ok\":false,\"error\":" + json_escape(msg) + "}"
}

///|
fn stricter_opt(a : Int32?, b : Int32?) -> Int32? {
  match (a, b) {
    (Some(x), Some(y)) => Some(if x < y { x } else { y })
    (Some(x), None) => Some(x)
    (None, Some(y)) => Some(y)
    (None, None) => None
  }
}

///|
/// Host-configured jump cap set only by `tc_reset` (`None` = unlimited, `Some(n)` = max n jumps).
let host_max_jumps_ref : Ref[Int32?] = Ref(None)

///|
/// Active effective jump cap across imports (`Some(0)` is strictly distinct from `None`).
let active_max_jumps_ref : Ref[Int32?] = Ref(None)

///|
/// Conservative tracked upper-bound estimate of serialized save JSON length.
/// Exact length is synchronized on reset/import/export and whenever nearing any save cap.
let est_save_chars_ref : Ref[Int32] = Ref(512)

///|
/// Runtime toggle for v0.2 Incremental Frontier + Checkpoint acceleration (enabled by default).
let accel_enabled_ref : Ref[Bool] = Ref(true)

///|
fn apply_accel_preference(
  eng : @engine.TimelineEngine[
    @tc.CapsuleWorld,
    @tc.CapsuleAction,
    @tc.CapsuleEvent,
    @tc.CapsuleMemory,
    @tc.CapsuleObservation,
  ],
) -> Unit {
  if accel_enabled_ref.val {
    eng.enable_acceleration(@tc.capsule_acceleration_options())
  } else {
    eng.disable_acceleration()
  }
}

///|
fn active_capsule_config() -> @tc.CapsuleConfig {
  { ..@tc.CapsuleConfig::default(), max_jumps: active_max_jumps_ref.val, }
}

///|
fn needs_save_capacity_guard(delta_est : Int32) -> Bool {
  est_save_chars_ref.val >= @tc.max_save_json_chars - delta_est - 8192 ||
  session_ref.val.active_action_count() >= @tc.max_saved_actions - 1 ||
  session_ref.val.memory_count() >= @tc.max_saved_memories - 1
}

///|
fn rollback_session(
  before_save : @engine.SaveData[@tc.CapsuleAction, @tc.CapsuleMemory],
) -> Unit {
  match
    @engine.TimelineEngine::load(
      @tc.capsule_story_rules(config=active_capsule_config()),
      before_save,
      memory_key=Some(@tc.memory_dedup_key),
    ) {
    Ok(restored) => {
      apply_accel_preference(restored)
      session_ref.val = restored
    }
    Err(_) => ()
  }
}

///|
fn verify_save_bounds_or_rollback(
  before_save : @engine.SaveData[@tc.CapsuleAction, @tc.CapsuleMemory]?,
  delta_est : Int32,
) -> Bool {
  match before_save {
    None => {
      est_save_chars_ref.val = est_save_chars_ref.val + delta_est
      true
    }
    Some(snap) =>
      match @tc.try_encode_save_json(session_ref.val.save()) {
        Ok(encoded) => {
          est_save_chars_ref.val = encoded.length()
          true
        }
        Err(_) => {
          rollback_session(snap)
          false
        }
      }
  }
}

///|
fn save_bounds_err_json() -> String {
  "{\"ok\":false,\"error\":" +
  json_escape(
    "本次操作会使存档记录数或体积超出上限，已回滚以保证存档可导出",
  ) +
  ",\"state\":" +
  encode_view_json(session_ref.val) +
  "}"
}

///|
/// Reset session. Pass `max_jumps == 0` for unlimited jumps, or `1..2147483647` to set quota.
/// Rejects negative, fractional, non-number, out-of-range, or non-finite values from JS callers.
#export_name("tc_reset")
pub fn tc_reset(max_jumps : Int32) -> String {
  if !is_valid_non_negative_i32(max_jumps) {
    return invalid_arg_json(
      "穿越额度必须为 0～2147483647 之间的整数",
    )
  }
  let limit : Int32? = if max_jumps > 0 { Some(max_jumps) } else { None }
  host_max_jumps_ref.val = limit
  active_max_jumps_ref.val = limit
  est_save_chars_ref.val = 512
  let cfg : @tc.CapsuleConfig = {
    ..@tc.CapsuleConfig::default(),
    max_jumps: limit,
  }
  let next_eng = @tc.start_capsule_session(config=cfg)
  if !accel_enabled_ref.val {
    next_eng.disable_acceleration()
  }
  session_ref.val = next_eng
  "{\"ok\":true,\"state\":" + encode_view_json(session_ref.val) + "}"
}

///|
/// Read-only view snapshot. Never advances time.
#export_name("tc_view")
pub fn tc_view() -> String {
  "{\"ok\":true,\"state\":" + encode_view_json(session_ref.val) + "}"
}

///|
fn action_capacity_ok() -> Bool {
  session_ref.val.active_action_count() < @tc.max_saved_actions
}

///|
fn action_capacity_err_json() -> String {
  invalid_arg_json(
    "当前时间线有效行动数已达存档上限（" +
    @tc.max_saved_actions.to_string() +
    "），无法继续新增",
  )
}

///|
fn run_guarded_action(action : @tc.CapsuleAction) -> String {
  if !action_capacity_ok() {
    return action_capacity_err_json()
  }
  let before_save = if needs_save_capacity_guard(4096) {
    Some(session_ref.val.save())
  } else {
    None
  }
  match session_ref.val.act(action) {
    Err(e) => wrap_step_result(Err(e))
    Ok(rep) =>
      if verify_save_bounds_or_rollback(before_save, 4096) {
        wrap_step_result(Ok(rep))
      } else {
        save_bounds_err_json()
      }
  }
}

///|
fn run_guarded_step(
  delta_est : Int32,
  step_fn : () -> Result[
    @engine.StepReport[@tc.CapsuleAction, @tc.CapsuleMemory],
    @engine.EngineError,
  ],
) -> String {
  let before_save = if needs_save_capacity_guard(delta_est) {
    Some(session_ref.val.save())
  } else {
    None
  }
  match step_fn() {
    Err(e) => wrap_step_result(Err(e))
    Ok(rep) =>
      if verify_save_bounds_or_rollback(before_save, delta_est) {
        wrap_step_result(Ok(rep))
      } else {
        save_bounds_err_json()
      }
  }
}

///|
#export_name("tc_sleep_days")
pub fn tc_sleep_days(days : Int32) -> String {
  if !js_is_strict_i32(days) {
    return invalid_arg_json("睡眠天数必须为 32 位整数")
  }
  run_guarded_action(SleepDays(days))
}

///|
#export_name("tc_advance_minutes")
pub fn tc_advance_minutes(minutes : Int32) -> String {
  if !js_is_strict_i32(minutes) {
    return invalid_arg_json("推进分钟数必须为 32 位整数")
  }
  run_guarded_step(64, fn() { session_ref.val.advance_minutes(minutes) })
}

///|
#export_name("tc_advance_seconds")
pub fn tc_advance_seconds(seconds : Int32) -> String {
  if !js_is_strict_i32(seconds) {
    return invalid_arg_json("推进秒数必须为 32 位整数")
  }
  run_guarded_step(64, fn() { session_ref.val.advance_seconds(seconds) })
}

///|
#export_name("tc_ask_favorite")
pub fn tc_ask_favorite() -> String {
  run_guarded_action(AskDeskMateFavorite)
}

///|
#export_name("tc_write_answer")
pub fn tc_write_answer(answer : String) -> String {
  if !js_is_strict_string(answer) {
    return invalid_arg_json("答案必须为字符串")
  }
  run_guarded_action(WriteAnswer(answer))
}

///|
#export_name("tc_seal_capsule")
pub fn tc_seal_capsule() -> String {
  run_guarded_action(SealCapsule)
}

///|
#export_name("tc_make_bet")
pub fn tc_make_bet() -> String {
  run_guarded_action(MakeColaBet)
}

///|
#export_name("tc_jump_date")
pub fn tc_jump_date(ymd : String) -> String {
  if !js_is_strict_string(ymd) {
    return invalid_arg_json("目标日期必须为 YYYY-MM-DD 字符串")
  }
  match @engine.CalendarDate::parse(ymd) {
    None =>
      invalid_arg_json("非法日期格式（需要 YYYY-MM-DD）：" + ymd)
    Some(target) =>
      run_guarded_step(64, fn() { session_ref.val.jump_to_date(target) })
  }
}

///|
#export_name("tc_open_capsule")
pub fn tc_open_capsule() -> String {
  let before_save = if needs_save_capacity_guard(4096) {
    Some(session_ref.val.save())
  } else {
    None
  }
  match session_ref.val.observe(OpenCapsule) {
    Ok(obs) =>
      if verify_save_bounds_or_rollback(before_save, 4096) {
        let mems : Array[String] = []
        for i = 0; i < obs.added_memories.length(); i = i + 1 {
          mems.push(memory_json(obs.added_memories[i]))
        }
        "{\"ok\":true,\"observation\":{\"at\":" +
        json_escape(obs.at.format()) +
        ",\"fact_id\":" +
        json_escape(obs.fact_id) +
        ",\"summary\":" +
        json_escape(obs.summary) +
        ",\"added_memories\":" +
        json_array(mems) +
        "},\"state\":" +
        encode_view_json(session_ref.val) +
        "}"
      } else {
        save_bounds_err_json()
      }
    Err(e) =>
      "{\"ok\":false,\"error\":" +
      json_escape(error_message(e)) +
      ",\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
  }
}

///|
#export_name("tc_read_chat")
pub fn tc_read_chat() -> String {
  match session_ref.val.observe(ReadChatLog) {
    Ok(obs) =>
      "{\"ok\":true,\"observation\":{\"at\":" +
      json_escape(obs.at.format()) +
      ",\"fact_id\":" +
      json_escape(obs.fact_id) +
      ",\"summary\":" +
      json_escape(obs.summary) +
      "},\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
    Err(e) =>
      "{\"ok\":false,\"error\":" +
      json_escape(error_message(e)) +
      ",\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
  }
}

///|
/// Export current Layer 1 + Layer 2 session state as validated JSON string.
/// Enforces symmetric size/count bounds via `try_encode_save_json` so any `ok: true` export is re-importable.
/// Layer 3 (cross-save player guide) is excluded by design.
#export_name("tc_export_save")
pub fn tc_export_save() -> String {
  match @tc.try_encode_save_json(session_ref.val.save()) {
    Ok(raw_save) => {
      est_save_chars_ref.val = raw_save.length()
      "{\"ok\":true,\"save_json\":" +
      json_escape(raw_save) +
      ",\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
    }
    Err(e) =>
      "{\"ok\":false,\"error\":" +
      json_escape(error_message(e)) +
      ",\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
  }
}

///|
/// Import a JSON save string via MoonBit core `TimelineEngine::load`, anchored to the active
/// host session's trusted configuration and enforcing the stricter jump quota across host & imports.
/// `Some(0)` (zero-jump quota) is strictly preserved and never collapses to unlimited (`None`).
/// On failure, returns an explicit error and NEVER overwrites the active session.
#export_name("tc_import_save")
pub fn tc_import_save(save_json : String) -> String {
  if !js_is_strict_string(save_json) {
    return invalid_arg_json("存档内容必须为 JSON 字符串")
  }
  let host_limit = stricter_opt(
    host_max_jumps_ref.val,
    active_max_jumps_ref.val,
  )
  let host_cfg : @tc.CapsuleConfig = {
    ..@tc.CapsuleConfig::default(),
    max_jumps: host_limit,
  }
  match
    @tc.load_capsule_preserving_save_config(save_json, host_config=host_cfg) {
    Ok((restored, bound_limit)) =>
      match @tc.try_encode_save_json(restored.save()) {
        Ok(encoded) => {
          if !accel_enabled_ref.val {
            restored.disable_acceleration()
          }
          session_ref.val = restored
          active_max_jumps_ref.val = bound_limit
          est_save_chars_ref.val = encoded.length()
          "{\"ok\":true,\"state\":" + encode_view_json(session_ref.val) + "}"
        }
        Err(e) =>
          "{\"ok\":false,\"error\":" +
          json_escape(error_message(e)) +
          ",\"state\":" +
          encode_view_json(session_ref.val) +
          "}"
      }
    Err(e) =>
      "{\"ok\":false,\"error\":" +
      json_escape(error_message(e)) +
      ",\"state\":" +
      encode_view_json(session_ref.val) +
      "}"
  }
}

///|
/// O(1) lightweight clock & metadata snapshot without world cloning or history serialization.
#export_name("tc_clock_status")
pub fn tc_clock_status() -> String {
  let st = session_ref.val.clock_status()
  let max_jumps_json = match st.max_jumps {
    None => "null"
    Some(n) => n.to_string()
  }
  "{\"ok\":true,\"status\":{\"story_id\":" +
  json_escape(st.story_id) +
  ",\"rules_version\":" +
  json_escape(st.rules_version) +
  ",\"origin\":" +
  json_escape(st.origin.format()) +
  ",\"current_time\":" +
  json_escape(st.current_time.format()) +
  ",\"carry_seconds\":" +
  st.carry_seconds.to_string() +
  ",\"jumps_used\":" +
  st.jumps_used.to_string() +
  ",\"max_jumps\":" +
  max_jumps_json +
  ",\"active_action_count\":" +
  st.active_action_count.to_string() +
  ",\"memory_count\":" +
  st.memory_count.to_string() +
  ",\"history_epoch\":" +
  st.history_epoch.to_string() +
  "}}"
}

///|
fn encode_accel_stats_json(s : @engine.AccelerationStats) -> String {
  "{\"enabled\":" +
  (if s.enabled { "true" } else { "false" }) +
  ",\"frontier_valid\":" +
  (if s.frontier_valid { "true" } else { "false" }) +
  ",\"checkpoint_count\":" +
  s.checkpoint_count.to_string() +
  ",\"estimated_checkpoint_units\":" +
  s.estimated_checkpoint_units.to_string() +
  ",\"frontier_hits\":" +
  s.frontier_hits.to_string() +
  ",\"checkpoint_hits\":" +
  s.checkpoint_hits.to_string() +
  ",\"full_replays\":" +
  s.full_replays.to_string() +
  "}"
}

///|
/// Runtime Frontier + Checkpoint acceleration telemetry for verification and benchmarking.
#export_name("tc_accel_stats")
pub fn tc_accel_stats() -> String {
  let s = session_ref.val.acceleration_stats()
  "{\"ok\":true,\"stats\":" + encode_accel_stats_json(s) + "}"
}

///|
/// Toggle runtime v0.2 Frontier + Checkpoint acceleration on or off for live A/B comparison.
/// Rejects non-boolean JS values at the FFI boundary.
#export_name("tc_set_acceleration")
pub fn tc_set_acceleration(enabled : Bool) -> String {
  if !js_is_strict_bool(enabled) {
    let s = session_ref.val.acceleration_stats()
    return "{\"ok\":false,\"error\":" +
      json_escape("加速开关参数必须为布尔值（true 或 false）") +
      ",\"stats\":" +
      encode_accel_stats_json(s) +
      "}"
  }
  accel_enabled_ref.val = enabled
  apply_accel_preference(session_ref.val)
  let s = session_ref.val.acceleration_stats()
  "{\"ok\":true,\"stats\":" +
  encode_accel_stats_json(s) +
  ",\"state\":" +
  encode_view_json(session_ref.val) +
  "}"
}

///|
/// Epoch-aware incremental action sync (`mode: "appended"` vs `"full_resync"`).
#export_name("tc_actions_since")
pub fn tc_actions_since(known_epoch : Int32, after_seq : Int32) -> String {
  if !js_is_strict_i32(known_epoch) || !js_is_strict_i32(after_seq) {
    return invalid_arg_json("epoch 与 after_seq 必须为 32 位整数")
  }
  match session_ref.val.actions_since(known_epoch, after_seq) {
    Appended(ep, recs) => {
      let arr : Array[String] = []
      for i = 0; i < recs.length(); i = i + 1 {
        arr.push(action_record_json(recs[i]))
      }
      "{\"ok\":true,\"mode\":\"appended\",\"history_epoch\":" +
      ep.to_string() +
      ",\"actions\":" +
      json_array(arr) +
      "}"
    }
    FullResync(ep, recs) => {
      let arr : Array[String] = []
      for i = 0; i < recs.length(); i = i + 1 {
        arr.push(action_record_json(recs[i]))
      }
      "{\"ok\":true,\"mode\":\"full_resync\",\"history_epoch\":" +
      ep.to_string() +
      ",\"actions\":" +
      json_array(arr) +
      "}"
    }
  }
}

///|
/// Read-only migration helper for upgrading legacy `rules_version = "0.1.0"` browser save slots
/// to `"0.2.0"` (or re-validating `"0.2.0"` slots) without mutating the active session or quotas.
#export_name("tc_migrate_slot_save")
pub fn tc_migrate_slot_save(save_json : String) -> String {
  if !js_is_strict_string(save_json) {
    return "{\"ok\":false,\"error\":" +
      json_escape("存档内容必须为 JSON 字符串") +
      "}"
  }
  match
    @tc.migrate_capsule_save_0_1_to_0_2(
      save_json,
      host_config=@tc.CapsuleConfig::default(),
    ) {
    Ok(upgraded) => "{\"ok\":true,\"save_json\":" + json_escape(upgraded) + "}"
    Err(e) => "{\"ok\":false,\"error\":" + json_escape(error_message(e)) + "}"
  }
}

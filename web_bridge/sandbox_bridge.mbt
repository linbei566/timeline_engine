///|
/// JS ESM bridge exposing the `v0.3.0` High-Freedom 2012 Class Time Capsule Micro-Sandbox
/// (`examples/class_sandbox`) to the browser.
/// Zero causality logic is duplicated in JavaScript; all state transitions, static/dynamic
/// event scheduling, and save validation execute deterministically inside MoonBit.

///|
let sb_session_ref : Ref[
  @engine.TimelineEngine[
    @sb.SandboxWorld,
    @sb.SandboxAction,
    @sb.SandboxEvent,
    @sb.SandboxMemory,
    @sb.SandboxObservation,
  ],
] = Ref(@sb.start_sandbox_session())

///|
let sb_accel_enabled_ref : Ref[Bool] = Ref(true)

///|
/// Host-configured jump cap set only by `sb_reset` (`None` = unlimited, `Some(n)` = max n jumps).
let sb_host_max_jumps_ref : Ref[Int32?] = Ref(None)

///|
/// Active effective jump cap across imports (`Some(0)` strictly distinct from `None`).
let sb_active_max_jumps_ref : Ref[Int32?] = Ref(None)

///|
/// Conservative tracked upper-bound estimate of serialized sandbox save JSON length.
let sb_est_save_chars_ref : Ref[Int32] = Ref(512)

///|
fn sb_stricter_opt(a : Int32?, b : Int32?) -> Int32? {
  match (a, b) {
    (None, x) => x
    (x, None) => x
    (Some(x), Some(y)) => if x <= y { Some(x) } else { Some(y) }
  }
}

///|
fn sb_host_config() -> @sb.SandboxConfig {
  { ..@sb.SandboxConfig::default(), max_jumps: sb_host_max_jumps_ref.val, }
}

///|
fn sb_active_config() -> @sb.SandboxConfig {
  { ..@sb.SandboxConfig::default(), max_jumps: sb_active_max_jumps_ref.val, }
}

///|
fn sb_has_known_secret(secret : @sb.SecretKind) -> Bool {
  let mems = sb_session_ref.val.memories_snapshot()
  for i = 0; i < mems.length(); i = i + 1 {
    if mems[i] == KnownSecret(secret) {
      return true
    }
  }
  false
}

///|
fn sb_make_accel_options() -> @engine.AccelerationOptions[@sb.SandboxWorld] {
  @engine.AccelerationOptions::new(
    @sb.clone_sandbox_world,
    checkpoint_interval=16,
    max_checkpoints=24,
    estimate_world_size=Some(@sb.estimate_sandbox_world_units),
    memory_budget=Some(65536L),
  )
}

///|
fn sb_json_str(s : String) -> String {
  Json::string(@sb.sanitize_utf16(s)).stringify()
}

///|
fn sb_capsule_status_code(s : @sb.SandboxCapsuleStatus) -> String {
  match s {
    Open => "open"
    Sealed => "sealed"
    Expired => "expired"
    Public => "public"
  }
}

///|
fn sb_action_label(a : @sb.SandboxAction) -> String {
  match a {
    Talk(c, SayHi) => "找" + @sb.contact_name(c) + "闲聊"
    Talk(c, ProbeSecret) => "向" + @sb.contact_name(c) + "套话"
    Talk(c, Tease) => "调侃" + @sb.contact_name(c)
    ForwardMessage(mid, c) =>
      "转发消息 " + mid + " → " + @sb.contact_name(c)
    Poke(c) => "抖动窗口：" + @sb.contact_name(c)
    UseMemory(sec, c) =>
      "向" + @sb.contact_name(c) + "亮情报：" + @sb.secret_label(sec)
    WriteCapsule(_, secs) =>
      if secs.is_empty() {
        "编辑时间胶囊草稿"
      } else {
        "写入《预言书》草稿（含 " +
        secs.length().to_string() +
        " 条秘密）"
      }
    SealCapsule => "封存时间胶囊"
    StartColaBet => "和林小雨打赌冰可乐"
    SleepMinutes(m) => "摸鱼 " + m.to_string() + " 分钟"
    SleepDays(d) => "睡 " + d.to_string() + " 天"
  }
}

///|
fn sb_action_key(a : @sb.SandboxAction) -> String {
  match a {
    Talk(c, t) => "sb:talk:" + @sb.contact_code(c) + ":" + @sb.topic_code(t)
    ForwardMessage(mid, c) => "sb:fwd:" + mid + ":" + @sb.contact_code(c)
    Poke(c) => "sb:poke:" + @sb.contact_code(c)
    UseMemory(sec, c) =>
      "sb:mem:" + @sb.secret_code(sec) + ":" + @sb.contact_code(c)
    WriteCapsule(txt, secs) => {
      let buf = StringBuilder()
      buf.write_string("sb:write:")
      buf.write_string(sb_json_str(txt))
      for i = 0; i < secs.length(); i = i + 1 {
        buf.write_char('|')
        buf.write_string(@sb.secret_code(secs[i]))
      }
      buf.to_string()
    }
    SealCapsule => "sb:seal"
    StartColaBet => "sb:bet"
    SleepMinutes(m) => "sb:sleep_m:" + m.to_string()
    SleepDays(d) => "sb:sleep_d:" + d.to_string()
  }
}

///|
fn sb_is_sleep_action(a : @sb.SandboxAction) -> Bool {
  match a {
    SleepMinutes(_) | SleepDays(_) => true
    _ => false
  }
}

///|
fn sb_action_record_json(
  rec : @engine.ActionRecord[@sb.SandboxAction],
) -> String {
  "{\"seq\":" +
  rec.seq.to_string() +
  ",\"started_at\":" +
  sb_json_str(rec.started_at.format()) +
  ",\"completed_at\":" +
  sb_json_str(rec.completed_at.format()) +
  ",\"action_key\":" +
  sb_json_str(sb_action_key(rec.payload)) +
  ",\"is_sleep\":" +
  (if sb_is_sleep_action(rec.payload) { "true" } else { "false" }) +
  ",\"label\":" +
  sb_json_str(sb_action_label(rec.payload)) +
  "}"
}

///|
fn sb_memory_json(m : @sb.SandboxMemory) -> String {
  match m {
    KnownSecret(s) =>
      "{\"kind\":\"known_secret\",\"secret\":" +
      sb_json_str(@sb.secret_code(s)) +
      ",\"label\":" +
      sb_json_str("情报：" + @sb.secret_label(s)) +
      "}"
    SawPublicCapsule(c, txt) =>
      "{\"kind\":\"saw_public_capsule\",\"owner\":" +
      sb_json_str(@sb.contact_code(c)) +
      ",\"label\":" +
      sb_json_str("见过 2026【" + @sb.contact_name(c) + "】胶囊：" + txt) +
      "}"
    SawColaOutcome(d) =>
      "{\"kind\":\"saw_cola_outcome\",\"debt\":" +
      sb_json_str(@sb.sandbox_debt_code(d)) +
      ",\"label\":" +
      sb_json_str(
        match d {
          DeskMateOwesPlayer =>
            "2026 可乐赌约大胜：林小雨欠你一瓶冰可乐"
          PlayerOwesDeskMate =>
            "2026 可乐赌约落败：你欠林小雨一瓶冰可乐"
          NoDebt => "2026 胶囊公开：无赌约债务"
        },
      ) +
      "}"
    WitnessedTimelineTag(tag) =>
      "{\"kind\":\"witnessed_timeline_tag\",\"tag\":" +
      sb_json_str(tag) +
      ",\"label\":" +
      sb_json_str("亲历 2026 结局组合：" + tag) +
      "}"
  }
}

///|
fn sb_step_report_json(
  rep : @engine.StepReport[@sb.SandboxAction, @sb.SandboxMemory],
) -> String {
  let trig : Array[String] = []
  for i = 0; i < rep.triggered_events.length(); i = i + 1 {
    let e = rep.triggered_events[i]
    trig.push(
      "{\"id\":" +
      sb_json_str(e.id) +
      ",\"at\":" +
      sb_json_str(e.at.format()) +
      ",\"summary\":" +
      sb_json_str(e.summary) +
      "}",
    )
  }
  let inv : Array[String] = []
  for i = 0; i < rep.invalidated_event_ids.length(); i = i + 1 {
    inv.push(sb_json_str(rep.invalidated_event_ids[i]))
  }
  let pruned : Array[String] = []
  for i = 0; i < rep.pruned_actions.length(); i = i + 1 {
    pruned.push(sb_action_record_json(rep.pruned_actions[i]))
  }
  let added : Array[String] = []
  for i = 0; i < rep.added_memories.length(); i = i + 1 {
    added.push(sb_memory_json(rep.added_memories[i]))
  }
  let act_sum = match rep.action_summary {
    Some(s) => sb_json_str(s)
    None => "null"
  }
  "{\"direction\":" +
  sb_json_str(direction_code(rep.direction)) +
  ",\"from_time\":" +
  sb_json_str(rep.from_time.format()) +
  ",\"to_time\":" +
  sb_json_str(rep.to_time.format()) +
  ",\"triggered_events\":" +
  json_array(trig) +
  ",\"invalidated_event_ids\":" +
  json_array(inv) +
  ",\"pruned_actions\":" +
  json_array(pruned) +
  ",\"added_memories\":" +
  json_array(added) +
  ",\"action_summary\":" +
  act_sum +
  ",\"jump_consumed\":" +
  (if rep.jump_consumed { "true" } else { "false" }) +
  "}"
}

///|
fn sb_accel_stats_obj_json(stats : @engine.AccelerationStats) -> String {
  "{\"enabled\":" +
  (if stats.enabled { "true" } else { "false" }) +
  ",\"frontier_valid\":" +
  (if stats.frontier_valid { "true" } else { "false" }) +
  ",\"checkpoint_count\":" +
  stats.checkpoint_count.to_string() +
  ",\"estimated_checkpoint_units\":" +
  stats.estimated_checkpoint_units.to_string() +
  ",\"frontier_hits\":" +
  stats.frontier_hits.to_string() +
  ",\"checkpoint_hits\":" +
  stats.checkpoint_hits.to_string() +
  ",\"full_replays\":" +
  stats.full_replays.to_string() +
  ",\"static_event_count\":" +
  sb_session_ref.val.static_event_count().to_string() +
  "}"
}

///|
fn sb_state_json() -> String {
  let eng = sb_session_ref.val
  let v = eng.view()
  let meta = eng.rules_meta()
  let w = v.world
  let msgs : Array[String] = []
  for i = 0; i < w.messages.length(); i = i + 1 {
    let m = w.messages[i]
    let fwd = match m.forwarded_from {
      Some(f) => sb_json_str(f)
      None => "null"
    }
    msgs.push(
      "{\"id\":" +
      sb_json_str(m.id) +
      ",\"room\":" +
      sb_json_str(@sb.contact_code(m.room)) +
      ",\"at\":" +
      sb_json_str(m.at.format()) +
      ",\"sender\":" +
      sb_json_str(m.sender) +
      ",\"text\":" +
      sb_json_str(m.text) +
      ",\"forwarded_from\":" +
      fwd +
      "}",
    )
  }
  let emb : Array[String] = []
  for i = 0; i < w.player_embedded_secrets.length(); i = i + 1 {
    emb.push(sb_json_str(@sb.secret_code(w.player_embedded_secrets[i])))
  }
  let memo_lines = @sb.synthesize_desktop_memo(w, v.current_time, v.jumps_used)
  let memo_arr : Array[String] = []
  for i = 0; i < memo_lines.length(); i = i + 1 {
    memo_arr.push(sb_json_str(memo_lines[i]))
  }
  let cards_arr : Array[String] = []
  if w.public_wall_open {
    let owners : Array[@sb.ContactId] = [
      Group,
      DeskMate,
      BestFriend,
      Monitor,
      Teacher,
    ]
    for i = 0; i < owners.length(); i = i + 1 {
      let own = owners[i]
      let title = match own {
        Group => "我自己的胶囊"
        _ => @sb.contact_name(own)
      }
      cards_arr.push(
        "{\"owner\":" +
        sb_json_str(@sb.contact_code(own)) +
        ",\"title\":" +
        sb_json_str(title) +
        ",\"text\":" +
        sb_json_str(@sb.public_capsule_card_text(w, own)) +
        "}",
      )
    }
  }
  let known_secrets_arr : Array[String] = []
  let mems_arr : Array[String] = []
  for i = 0; i < v.memories.length(); i = i + 1 {
    mems_arr.push(sb_memory_json(v.memories[i]))
    match v.memories[i] {
      KnownSecret(sec) =>
        known_secrets_arr.push(
          "{\"code\":" +
          sb_json_str(@sb.secret_code(sec)) +
          ",\"label\":" +
          sb_json_str(@sb.secret_label(sec)) +
          "}",
        )
      _ => ()
    }
  }
  let acts_arr : Array[String] = []
  for i = 0; i < v.active_actions.length(); i = i + 1 {
    acts_arr.push(sb_action_record_json(v.active_actions[i]))
  }
  let fired_arr : Array[String] = []
  for i = 0; i < v.fired_event_ids.length(); i = i + 1 {
    fired_arr.push(sb_json_str(v.fired_event_ids[i]))
  }
  let max_j = match meta.max_jumps {
    Some(n) => n.to_string()
    None => "null"
  }
  let last_rep = match eng.last_step_report() {
    Some(r) => sb_step_report_json(r)
    None => "null"
  }
  "{\"story_id\":" +
  sb_json_str(meta.story_id) +
  ",\"rules_version\":" +
  sb_json_str(meta.rules_version) +
  ",\"static_event_count\":" +
  eng.static_event_count().to_string() +
  ",\"current_time\":" +
  sb_json_str(v.current_time.format()) +
  ",\"current_date\":" +
  sb_json_str(v.current_time.date().format()) +
  ",\"current_weekday\":" +
  sb_json_str(@sb.weekday_zh(v.current_time.weekday())) +
  ",\"carry_seconds\":" +
  v.carry_seconds.to_string() +
  ",\"jumps_used\":" +
  v.jumps_used.to_string() +
  ",\"max_jumps\":" +
  max_j +
  ",\"history_epoch\":" +
  eng.clock_status().history_epoch.to_string() +
  ",\"world\":{\"capsule_status\":" +
  sb_json_str(sb_capsule_status_code(w.capsule_status)) +
  ",\"public_wall_open\":" +
  (if w.public_wall_open { "true" } else { "false" }) +
  ",\"player_capsule_text\":" +
  sb_json_str(w.player_capsule_text) +
  ",\"player_embedded_secrets\":" +
  json_array(emb) +
  ",\"bet_placed\":" +
  (if w.bet_placed { "true" } else { "false" }) +
  ",\"cola_debt\":" +
  sb_json_str(@sb.sandbox_debt_code(w.cola_debt)) +
  ",\"asked_dm_in_this_timeline\":" +
  (if w.asked_dm_in_this_timeline { "true" } else { "false" }) +
  ",\"sealed_after_asking_dm\":" +
  (if w.sealed_after_asking_dm { "true" } else { "false" }) +
  ",\"bf_exposed_to_teacher\":" +
  (if w.bf_exposed_to_teacher { "true" } else { "false" }) +
  ",\"bf_exposed_to_group\":" +
  (if w.bf_exposed_to_group { "true" } else { "false" }) +
  ",\"bf_confession_cancelled\":" +
  (if w.bf_confession_cancelled { "true" } else { "false" }) +
  ",\"bf_confession_revealed\":" +
  (if w.bf_confession_revealed { "true" } else { "false" }) +
  ",\"prophet_uproar_fired\":" +
  (if w.prophet_uproar_fired { "true" } else { "false" }) +
  ",\"teacher_raid_fired\":" +
  (if w.teacher_raid_fired { "true" } else { "false" }) +
  ",\"teacher_touched\":" +
  (if w.teacher_touched { "true" } else { "false" }) +
  ",\"forwarded_echo\":" +
  (if w.forwarded_echo { "true" } else { "false" }) +
  ",\"summer_log_days\":" +
  w.summer_log_days.to_string() +
  ",\"poke_counts\":{\"group\":" +
  w.poke_group.to_string() +
  ",\"monitor\":" +
  w.poke_monitor.to_string() +
  ",\"best_friend\":" +
  w.poke_best_friend.to_string() +
  ",\"desk_mate\":" +
  w.poke_desk_mate.to_string() +
  ",\"teacher\":" +
  w.poke_teacher.to_string() +
  "},\"messages\":" +
  json_array(msgs) +
  ",\"public_cards\":" +
  json_array(cards_arr) +
  ",\"desktop_memo\":" +
  json_array(memo_arr) +
  "},\"memories\":" +
  json_array(mems_arr) +
  ",\"known_secrets\":" +
  json_array(known_secrets_arr) +
  ",\"active_actions\":" +
  json_array(acts_arr) +
  ",\"fired_event_ids\":" +
  json_array(fired_arr) +
  ",\"last_report\":" +
  last_rep +
  "}"
}

///|
fn sb_ok_response(report_json : String, extra_field : String) -> String {
  let extra = if extra_field == "" { "" } else { "," + extra_field }
  "{\"ok\":true,\"report\":" +
  report_json +
  extra +
  ",\"state\":" +
  sb_state_json() +
  "}"
}

///|
fn sb_err_response(msg : String) -> String {
  "{\"ok\":false,\"error\":" + sb_json_str(msg) + "}"
}

///|
fn sb_needs_capacity_guard(delta_est : Int32) -> Bool {
  sb_est_save_chars_ref.val >= @sb.max_sandbox_save_chars - delta_est - 16384 ||
  sb_session_ref.val.active_action_count() >= @sb.max_sandbox_actions - 1 ||
  sb_session_ref.val.memory_count() >= @sb.max_sandbox_memories - 6
}

///|
fn sb_rollback_or_err(
  backup : @engine.SaveData[@sb.SandboxAction, @sb.SandboxMemory],
) -> String {
  match
    @engine.TimelineEngine::load(
      @sb.sandbox_story_rules(config=sb_active_config()),
      backup,
      static_events=@sb.sandbox_static_events(),
      clone_action=Some(@sb.clone_sandbox_action),
      memory_key=Some(@sb.sb_memory_dedup_key),
    ) {
    Ok(restored) => {
      if sb_accel_enabled_ref.val {
        restored.enable_acceleration(sb_make_accel_options())
      }
      sb_session_ref.val = restored
      "本次操作会使存档记录数（4096）或体积（2,000,000 字符）超出上限，已自动回滚以保证存档可导出。"
    }
    Err(e) => "存档容量超限且回滚重建失败：" + error_message(e)
  }
}

///|
fn sb_verify_bounds_or_rollback(
  backup_opt : @engine.SaveData[@sb.SandboxAction, @sb.SandboxMemory]?,
  delta_est : Int32,
) -> String? {
  match backup_opt {
    None => {
      sb_est_save_chars_ref.val = sb_est_save_chars_ref.val + delta_est
      None
    }
    Some(backup) =>
      match @sb.try_encode_sandbox_save_json(sb_session_ref.val.save()) {
        Ok(encoded) => {
          sb_est_save_chars_ref.val = encoded.length()
          None
        }
        Err(_) => Some(sb_rollback_or_err(backup))
      }
  }
}

///|
fn sb_run_action(act : @sb.SandboxAction, delta_est~ : Int32 = 2048) -> String {
  let backup_opt : @engine.SaveData[@sb.SandboxAction, @sb.SandboxMemory]? = if sb_needs_capacity_guard(
      delta_est,
    ) {
    Some(sb_session_ref.val.save())
  } else {
    None
  }
  match sb_session_ref.val.act(act) {
    Ok(rep) =>
      match sb_verify_bounds_or_rollback(backup_opt, delta_est) {
        Some(err_msg) => sb_err_response(err_msg)
        None => sb_ok_response(sb_step_report_json(rep), "")
      }
    Err(e) => sb_err_response(error_message(e))
  }
}

///|
#export_name("sb_view")
pub fn sb_view() -> String {
  sb_ok_response("null", "")
}

///|
#export_name("sb_reset")
pub fn sb_reset(max_jumps : Int32) -> String {
  if !js_is_strict_i32(max_jumps) {
    return sb_err_response("穿越额度参数必须是有效 32 位整数")
  }
  if max_jumps < 0 {
    return sb_err_response("穿越额度不能为负数（0 表示不限）")
  }
  let limit : Int32? = if max_jumps > 0 { Some(max_jumps) } else { None }
  sb_host_max_jumps_ref.val = limit
  sb_active_max_jumps_ref.val = limit
  sb_est_save_chars_ref.val = 512
  let cfg : @sb.SandboxConfig = {
    ..@sb.SandboxConfig::default(),
    max_jumps: limit,
  }
  sb_session_ref.val = @sb.start_sandbox_session(
    config=cfg,
    enable_accel=sb_accel_enabled_ref.val,
  )
  sb_ok_response("null", "")
}

///|
#export_name("sb_jump_date")
pub fn sb_jump_date(date_str : String) -> String {
  if !js_is_strict_string(date_str) {
    return sb_err_response("日期参数必须是字符串")
  }
  match @engine.CalendarDate::parse(date_str) {
    None =>
      sb_err_response("日期格式错误，请输入 YYYY-MM-DD：" + date_str)
    Some(d) => {
      let delta_est = 1024
      let backup_opt : @engine.SaveData[@sb.SandboxAction, @sb.SandboxMemory]? = if sb_needs_capacity_guard(
          delta_est,
        ) {
        Some(sb_session_ref.val.save())
      } else {
        None
      }
      match sb_session_ref.val.jump_to_date(d) {
        Ok(rep) =>
          match sb_verify_bounds_or_rollback(backup_opt, delta_est) {
            Some(err_msg) => sb_err_response(err_msg)
            None => sb_ok_response(sb_step_report_json(rep), "")
          }
        Err(e) => sb_err_response(error_message(e))
      }
    }
  }
}

///|
#export_name("sb_advance_minutes")
pub fn sb_advance_minutes(minutes : Int32) -> String {
  if !js_is_strict_i32(minutes) {
    return sb_err_response("推进分钟数必须是有效 32 位整数")
  }
  let delta_est = 512
  let backup_opt : @engine.SaveData[@sb.SandboxAction, @sb.SandboxMemory]? = if sb_needs_capacity_guard(
      delta_est,
    ) {
    Some(sb_session_ref.val.save())
  } else {
    None
  }
  match sb_session_ref.val.advance_minutes(minutes) {
    Ok(rep) =>
      match sb_verify_bounds_or_rollback(backup_opt, delta_est) {
        Some(err_msg) => sb_err_response(err_msg)
        None => sb_ok_response(sb_step_report_json(rep), "")
      }
    Err(e) => sb_err_response(error_message(e))
  }
}

///|
#export_name("sb_add_seconds")
pub fn sb_add_seconds(seconds : Int32) -> String {
  if !js_is_strict_i32(seconds) {
    return sb_err_response("推进秒数必须是有效 32 位整数")
  }
  let delta_est = 512
  let backup_opt : @engine.SaveData[@sb.SandboxAction, @sb.SandboxMemory]? = if sb_needs_capacity_guard(
      delta_est,
    ) {
    Some(sb_session_ref.val.save())
  } else {
    None
  }
  match sb_session_ref.val.advance_seconds(seconds) {
    Ok(rep) =>
      match sb_verify_bounds_or_rollback(backup_opt, delta_est) {
        Some(err_msg) => sb_err_response(err_msg)
        None => sb_ok_response(sb_step_report_json(rep), "")
      }
    Err(e) => sb_err_response(error_message(e))
  }
}

///|
#export_name("sb_sleep_minutes")
pub fn sb_sleep_minutes(minutes : Int32) -> String {
  if !js_is_strict_i32(minutes) {
    return sb_err_response("摸鱼分钟数必须是有效 32 位整数")
  }
  sb_run_action(SleepMinutes(minutes))
}

///|
#export_name("sb_sleep_days")
pub fn sb_sleep_days(days : Int32) -> String {
  if !js_is_strict_i32(days) {
    return sb_err_response("睡觉天数必须是有效 32 位整数")
  }
  sb_run_action(SleepDays(days))
}

///|
#export_name("sb_talk")
pub fn sb_talk(contact_code : String, topic_code : String) -> String {
  if !js_is_strict_string(contact_code) || !js_is_strict_string(topic_code) {
    return sb_err_response("联系人与话题参数必须是字符串")
  }
  match
    (@sb.parse_contact_code(contact_code), @sb.parse_topic_code(topic_code)) {
    (Some(c), Some(t)) => sb_run_action(Talk(c, t))
    _ => sb_err_response("未知的联系人或话题标识")
  }
}

///|
#export_name("sb_forward")
pub fn sb_forward(msg_id : String, target_code : String) -> String {
  if !js_is_strict_string(msg_id) || !js_is_strict_string(target_code) {
    return sb_err_response(
      "消息 ID 与目标联系人参数必须是字符串",
    )
  }
  if !@sb.is_well_formed_utf16(msg_id) || !@sb.is_well_formed_utf16(target_code) {
    return sb_err_response(
      "消息 ID 或目标联系人包含非法 UTF-16 代理字符",
    )
  }
  match @sb.parse_contact_code(target_code) {
    Some(c) => sb_run_action(ForwardMessage(msg_id, c))
    None => sb_err_response("未知的转发目标：" + target_code)
  }
}

///|
#export_name("sb_poke")
pub fn sb_poke(target_code : String) -> String {
  if !js_is_strict_string(target_code) {
    return sb_err_response("目标联系人参数必须是字符串")
  }
  match @sb.parse_contact_code(target_code) {
    Some(c) => sb_run_action(Poke(c))
    None => sb_err_response("未知的联系人：" + target_code)
  }
}

///|
#export_name("sb_use_memory")
pub fn sb_use_memory(secret_code : String, target_code : String) -> String {
  if !js_is_strict_string(secret_code) || !js_is_strict_string(target_code) {
    return sb_err_response("情报与目标联系人参数必须是字符串")
  }
  match
    (@sb.parse_secret_code(secret_code), @sb.parse_contact_code(target_code)) {
    (Some(s), Some(c)) =>
      if !sb_has_known_secret(s) {
        sb_err_response(
          "主角当前记忆中尚未掌握该条秘密情报，请先套话或去未来探查",
        )
      } else {
        sb_run_action(UseMemory(s, c))
      }
    _ => sb_err_response("未知的记忆情报或目标联系人")
  }
}

///|
#export_name("sb_write_capsule")
pub fn sb_write_capsule(text : String, secrets_csv : String) -> String {
  if !js_is_strict_string(text) || !js_is_strict_string(secrets_csv) {
    return sb_err_response(
      "胶囊正文与预言条目参数必须是字符串",
    )
  }
  if !@sb.is_well_formed_utf16(text) || !@sb.is_well_formed_utf16(secrets_csv) {
    return sb_err_response(
      "胶囊正文或预言条目包含非法 UTF-16 代理字符",
    )
  }
  let secrets : Array[@sb.SecretKind] = []
  let trimmed_csv = secrets_csv.trim().to_owned()
  if trimmed_csv != "" {
    let parts = trimmed_csv.split(",")
    for part in parts {
      let code = part.trim().to_owned()
      if code == "" {
        continue
      }
      match @sb.parse_secret_code(code) {
        Some(k) =>
          if !sb_has_known_secret(k) {
            return sb_err_response(
              "主角当前记忆中尚未掌握秘密情报：" + code,
            )
          } else {
            secrets.push(k)
          }
        None => return sb_err_response("未知的预言情报代码：" + code)
      }
    }
  }
  sb_run_action(WriteCapsule(text, secrets), delta_est=4096)
}

///|
#export_name("sb_seal_capsule")
pub fn sb_seal_capsule() -> String {
  sb_run_action(SealCapsule)
}

///|
#export_name("sb_make_bet")
pub fn sb_make_bet() -> String {
  sb_run_action(StartColaBet)
}

///|
#export_name("sb_inspect_capsule")
pub fn sb_inspect_capsule(owner_code : String) -> String {
  if !js_is_strict_string(owner_code) {
    return sb_err_response("胶囊主人参数必须是字符串")
  }
  let owner = match @sb.parse_contact_code(owner_code) {
    Some(c) => c
    None => return sb_err_response("未知的胶囊主人：" + owner_code)
  }
  let delta_est = 4096
  let backup_opt : @engine.SaveData[@sb.SandboxAction, @sb.SandboxMemory]? = if sb_needs_capacity_guard(
      delta_est,
    ) {
    Some(sb_session_ref.val.save())
  } else {
    None
  }
  match sb_session_ref.val.observe(InspectPublicCapsule(owner)) {
    Ok(obs) =>
      match sb_verify_bounds_or_rollback(backup_opt, delta_est) {
        Some(err_msg) => sb_err_response(err_msg)
        None => {
          let added : Array[String] = []
          for i = 0; i < obs.added_memories.length(); i = i + 1 {
            added.push(sb_memory_json(obs.added_memories[i]))
          }
          let obs_json = "{\"summary\":" +
            sb_json_str(obs.summary) +
            ",\"fact_id\":" +
            sb_json_str(obs.fact_id) +
            ",\"added_memories\":" +
            json_array(added) +
            "}"
          sb_ok_response("null", "\"observation\":" + obs_json)
        }
      }
    Err(e) => sb_err_response(error_message(e))
  }
}

///|
#export_name("sb_read_memo")
pub fn sb_read_memo() -> String {
  match sb_session_ref.val.observe(ReadDesktopMemo) {
    Ok(obs) => {
      let obs_json = "{\"summary\":" +
        sb_json_str(obs.summary) +
        ",\"fact_id\":" +
        sb_json_str(obs.fact_id) +
        ",\"added_memories\":[]}"
      sb_ok_response("null", "\"observation\":" + obs_json)
    }
    Err(e) => sb_err_response(error_message(e))
  }
}

///|
#export_name("sb_export_save")
pub fn sb_export_save() -> String {
  match @sb.try_encode_sandbox_save_json(sb_session_ref.val.save()) {
    Ok(encoded) => {
      sb_est_save_chars_ref.val = encoded.length()
      "{\"ok\":true,\"save_json\":" + sb_json_str(encoded) + "}"
    }
    Err(e) => sb_err_response(error_message(e))
  }
}

///|
#export_name("sb_import_save")
pub fn sb_import_save(save_json : String) -> String {
  if !js_is_strict_string(save_json) {
    return sb_err_response("存档正文必须是 JSON 字符串")
  }
  // Enforce the stricter jump quota across BOTH host session and any already-active restricted import
  // (prevents two-step widening: max_jumps=0 save -> max_jumps=null save).
  let effective_host_cfg : @sb.SandboxConfig = {
    ..sb_host_config(),
    max_jumps: sb_stricter_opt(
      sb_host_max_jumps_ref.val,
      sb_active_max_jumps_ref.val,
    ),
  }
  match
    @sb.load_sandbox_preserving_save_config(
      save_json,
      host_config=effective_host_cfg,
      enable_accel=sb_accel_enabled_ref.val,
    ) {
    Ok((eng, effective_limit)) =>
      match @sb.try_encode_sandbox_save_json(eng.save()) {
        Ok(canonical) => {
          sb_session_ref.val = eng
          sb_active_max_jumps_ref.val = effective_limit
          sb_est_save_chars_ref.val = canonical.length()
          sb_ok_response("null", "")
        }
        Err(e) => sb_err_response(error_message(e))
      }
    Err(e) => sb_err_response(error_message(e))
  }
}

///|
#export_name("sb_clock_status")
pub fn sb_clock_status() -> String {
  let st = sb_session_ref.val.clock_status()
  "{\"ok\":true,\"status\":{\"current_time\":" +
  sb_json_str(st.current_time.format()) +
  ",\"current_date\":" +
  sb_json_str(st.current_time.date().format()) +
  ",\"current_weekday\":" +
  sb_json_str(@sb.weekday_zh(st.current_time.weekday())) +
  ",\"carry_seconds\":" +
  st.carry_seconds.to_string() +
  ",\"jumps_used\":" +
  st.jumps_used.to_string() +
  ",\"active_action_count\":" +
  st.active_action_count.to_string() +
  ",\"history_epoch\":" +
  st.history_epoch.to_string() +
  ",\"static_event_count\":" +
  sb_session_ref.val.static_event_count().to_string() +
  "}}"
}

///|
#export_name("sb_accel_stats")
pub fn sb_accel_stats() -> String {
  "{\"ok\":true,\"stats\":" +
  sb_accel_stats_obj_json(sb_session_ref.val.acceleration_stats()) +
  "}"
}

///|
/// Toggle runtime acceleration cleanly without mutating telemetry counters on rejected calls.
#export_name("sb_set_acceleration")
pub fn sb_set_acceleration(enabled : Bool) -> String {
  if !js_is_strict_bool(enabled) {
    return "{\"ok\":false,\"error\":" +
      sb_json_str("加速开关参数必须是布尔值 (true / false)") +
      ",\"stats\":" +
      sb_accel_stats_obj_json(sb_session_ref.val.acceleration_stats()) +
      "}"
  }
  sb_accel_enabled_ref.val = enabled
  if enabled {
    sb_session_ref.val.enable_acceleration(sb_make_accel_options())
  } else {
    sb_session_ref.val.disable_acceleration()
  }
  "{\"ok\":true,\"stats\":" +
  sb_accel_stats_obj_json(sb_session_ref.val.acceleration_stats()) +
  "}"
}

///|
#export_name("sb_actions_since")
pub fn sb_actions_since(known_epoch : Int32, after_seq : Int32) -> String {
  if !js_is_strict_i32(known_epoch) || !js_is_strict_i32(after_seq) {
    return "{\"ok\":false,\"error\":" +
      sb_json_str("known_epoch 与 after_seq 必须是有效 32 位整数") +
      "}"
  }
  match sb_session_ref.val.actions_since(known_epoch, after_seq) {
    Appended(epoch, acts) => {
      let arr : Array[String] = []
      for i = 0; i < acts.length(); i = i + 1 {
        arr.push(sb_action_record_json(acts[i]))
      }
      "{\"ok\":true,\"mode\":\"appended\",\"history_epoch\":" +
      epoch.to_string() +
      ",\"actions\":" +
      json_array(arr) +
      "}"
    }
    FullResync(epoch, acts) => {
      let arr : Array[String] = []
      for i = 0; i < acts.length(); i = i + 1 {
        arr.push(sb_action_record_json(acts[i]))
      }
      "{\"ok\":true,\"mode\":\"full_resync\",\"history_epoch\":" +
      epoch.to_string() +
      ",\"actions\":" +
      json_array(arr) +
      "}"
    }
  }
}

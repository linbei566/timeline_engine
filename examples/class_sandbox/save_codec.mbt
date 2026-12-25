///|
/// Self-contained, strictly validated JSON save/load codec for `class_sandbox` (`format_version = 2`).

///|
pub let max_sandbox_save_chars : Int32 = 2000000

///|
pub let max_sandbox_actions : Int32 = 4096

///|
pub let max_sandbox_memories : Int32 = 4096

///|
fn sb_safe_json_str(s : String) -> Json {
  Json::string(sanitize_utf16(s))
}

///|
pub fn contact_code(c : ContactId) -> String {
  match c {
    Group => "group"
    Monitor => "monitor"
    BestFriend => "best_friend"
    DeskMate => "desk_mate"
    Teacher => "teacher"
  }
}

///|
pub fn parse_contact_code(s : String) -> ContactId? {
  match s {
    "group" => Some(Group)
    "monitor" => Some(Monitor)
    "best_friend" => Some(BestFriend)
    "desk_mate" => Some(DeskMate)
    "teacher" => Some(Teacher)
    _ => None
  }
}

///|
pub fn topic_code(t : TalkTopic) -> String {
  match t {
    SayHi => "say_hi"
    ProbeSecret => "probe_secret"
    Tease => "tease"
  }
}

///|
pub fn parse_topic_code(s : String) -> TalkTopic? {
  match s {
    "say_hi" => Some(SayHi)
    "probe_secret" => Some(ProbeSecret)
    "tease" => Some(Tease)
    _ => None
  }
}

///|
pub fn secret_code(s : SecretKind) -> String {
  match s {
    DeskMateFruit => "desk_mate_fruit"
    BestFriendConfess => "best_friend_confess"
    MonitorDream => "monitor_dream"
    TeacherWarmth => "teacher_warmth"
  }
}

///|
pub fn parse_secret_code(s : String) -> SecretKind? {
  match s {
    "desk_mate_fruit" => Some(DeskMateFruit)
    "best_friend_confess" => Some(BestFriendConfess)
    "monitor_dream" => Some(MonitorDream)
    "teacher_warmth" => Some(TeacherWarmth)
    _ => None
  }
}

///|
pub fn sandbox_debt_code(d : SandboxColaDebt) -> String {
  match d {
    NoDebt => "none"
    DeskMateOwesPlayer => "desk_mate_owes"
    PlayerOwesDeskMate => "player_owes"
  }
}

///|
fn parse_sandbox_debt_code(s : String) -> SandboxColaDebt? {
  match s {
    "none" => Some(NoDebt)
    "desk_mate_owes" => Some(DeskMateOwesPlayer)
    "player_owes" => Some(PlayerOwesDeskMate)
    _ => None
  }
}

///|
fn encode_sb_action(a : SandboxAction) -> Json {
  let obj : Map[String, Json] = Map([])
  match a {
    Talk(c, t) => {
      obj["type"] = Json::string("talk")
      obj["contact"] = Json::string(contact_code(c))
      obj["topic"] = Json::string(topic_code(t))
    }
    ForwardMessage(mid, c) => {
      obj["type"] = Json::string("forward")
      obj["msg_id"] = sb_safe_json_str(mid)
      obj["target"] = Json::string(contact_code(c))
    }
    Poke(c) => {
      obj["type"] = Json::string("poke")
      obj["target"] = Json::string(contact_code(c))
    }
    UseMemory(sec, c) => {
      obj["type"] = Json::string("use_memory")
      obj["secret"] = Json::string(secret_code(sec))
      obj["target"] = Json::string(contact_code(c))
    }
    WriteCapsule(text, secs) => {
      obj["type"] = Json::string("write_capsule")
      obj["text"] = sb_safe_json_str(text)
      let arr : Array[Json] = []
      for i = 0; i < secs.length(); i = i + 1 {
        arr.push(Json::string(secret_code(secs[i])))
      }
      obj["secrets"] = Json::array(arr)
    }
    SealCapsule => obj["type"] = Json::string("seal_capsule")
    StartColaBet => obj["type"] = Json::string("start_cola_bet")
    SleepMinutes(m) => {
      obj["type"] = Json::string("sleep_minutes")
      obj["minutes"] = Json::number(m.to_double())
    }
    SleepDays(d) => {
      obj["type"] = Json::string("sleep_days")
      obj["days"] = Json::number(d.to_double())
    }
  }
  Json::object(obj)
}

///|
fn encode_sb_memory(m : SandboxMemory) -> Json {
  let obj : Map[String, Json] = Map([])
  match m {
    KnownSecret(s) => {
      obj["kind"] = Json::string("known_secret")
      obj["secret"] = Json::string(secret_code(s))
    }
    SawPublicCapsule(c, txt) => {
      obj["kind"] = Json::string("saw_public_capsule")
      obj["owner"] = Json::string(contact_code(c))
      obj["text"] = sb_safe_json_str(txt)
    }
    SawColaOutcome(d) => {
      obj["kind"] = Json::string("saw_cola_outcome")
      obj["debt"] = Json::string(sandbox_debt_code(d))
    }
    WitnessedTimelineTag(tag) => {
      obj["kind"] = Json::string("witnessed_timeline_tag")
      obj["tag"] = sb_safe_json_str(tag)
    }
  }
  Json::object(obj)
}

///|
fn encode_sb_policy(p : @engine.EnginePolicy) -> Json {
  let obj : Map[String, Json] = Map([])
  obj["same_minute_order"] = Json::string(
    match p.same_minute_order {
      AutoEventsFirst => "auto_events_first"
      ActionsFirst => "actions_first"
    },
  )
  obj["same_day_jump"] = Json::string(
    match p.same_day_jump {
      NoOp => "no_op"
      Reject => "reject"
    },
  )
  obj["before_origin"] = Json::string(
    match p.before_origin {
      Unreachable => "unreachable"
      ClampToOrigin => "clamp_to_origin"
    },
  )
  obj["action_completion"] = Json::string(
    match p.action_completion {
      ApplyAtCompletion => "apply_at_completion"
      ApplyAtStart => "apply_at_start"
    },
  )
  Json::object(obj)
}

///|
/// Internal raw encoder; external callers must use `try_encode_sandbox_save_json`
/// so action count, memory count, and 2,000,000-char size bounds are always enforced symmetrically.
fn encode_sandbox_save_json(
  data : @engine.SaveData[SandboxAction, SandboxMemory],
) -> String {
  let root : Map[String, Json] = Map([])
  root["format_version"] = Json::number(data.format_version.to_double())
  root["story_id"] = sb_safe_json_str(data.story_id)
  root["rules_version"] = sb_safe_json_str(data.rules_version)
  root["max_jumps"] = match data.max_jumps {
    Some(v) => Json::number(v.to_double())
    None => Json::null()
  }
  root["policy"] = encode_sb_policy(data.policy)
  root["current_time"] = Json::string(data.current_time.format())
  root["carry_seconds"] = Json::number(data.carry_seconds.to_double())
  root["next_seq"] = Json::number(data.next_seq.to_double())
  root["jumps_used"] = Json::number(data.jumps_used.to_double())
  let acts : Array[Json] = []
  for i = 0; i < data.active_actions.length(); i = i + 1 {
    let r = data.active_actions[i]
    let ro : Map[String, Json] = Map([])
    ro["seq"] = Json::number(r.seq.to_double())
    ro["started_at"] = Json::string(r.started_at.format())
    ro["completed_at"] = Json::string(r.completed_at.format())
    ro["after_minute_events"] = Json::boolean(r.after_minute_events)
    ro["payload"] = encode_sb_action(r.payload)
    acts.push(Json::object(ro))
  }
  root["active_actions"] = Json::array(acts)
  let mems : Array[Json] = []
  for i = 0; i < data.memories.length(); i = i + 1 {
    mems.push(encode_sb_memory(data.memories[i]))
  }
  root["memories"] = Json::array(mems)
  Json::object(root).stringify()
}

///|
/// Encode a `class_sandbox` `SaveData` into canonical JSON (`format_version = 2`),
/// enforcing symmetric action count, memory count, and 2,000,000-char size bounds so
/// any successfully encoded save is guaranteed to be re-importable by `decode_sandbox_save_json`.
pub fn try_encode_sandbox_save_json(
  data : @engine.SaveData[SandboxAction, SandboxMemory],
) -> Result[String, @engine.EngineError] {
  if data.active_actions.length() > max_sandbox_actions {
    return Err(
      CorruptedSave(
        "active_actions exceeds maximum allowed count (" +
        max_sandbox_actions.to_string() +
        ")",
      ),
    )
  }
  if data.memories.length() > max_sandbox_memories {
    return Err(
      CorruptedSave(
        "memories exceeds maximum allowed count (" +
        max_sandbox_memories.to_string() +
        ")",
      ),
    )
  }
  let encoded = encode_sandbox_save_json(data)
  if encoded.length() > max_sandbox_save_chars {
    return Err(CorruptedSave("save JSON exceeds maximum allowed size"))
  }
  Ok(encoded)
}

///|
fn sb_get_str(
  obj : Map[String, Json],
  key : String,
) -> Result[String, @engine.EngineError] {
  match obj.get(key) {
    Some(String(s)) =>
      if !is_well_formed_utf16(s) {
        Err(CorruptedSave("field '" + key + "' contains invalid UTF-16"))
      } else {
        Ok(s)
      }
    _ => Err(CorruptedSave("missing or invalid string field '" + key + "'"))
  }
}

///|
fn sb_get_i32(
  obj : Map[String, Json],
  key : String,
) -> Result[Int32, @engine.EngineError] {
  match obj.get(key) {
    Some(Number(n, ..)) => {
      if n != n || n < -2147483648.0 || n > 2147483647.0 {
        return Err(CorruptedSave("integer field '" + key + "' out of range"))
      }
      let iv = n.to_int()
      if iv.to_double() != n {
        return Err(CorruptedSave("field '" + key + "' must be an integer"))
      }
      Ok(iv)
    }
    _ => Err(CorruptedSave("missing or invalid integer field '" + key + "'"))
  }
}

///|
fn sb_get_opt_i32(
  obj : Map[String, Json],
  key : String,
) -> Result[Int32?, @engine.EngineError] {
  match obj.get(key) {
    Some(Null) => Ok(None)
    Some(_) =>
      match sb_get_i32(obj, key) {
        Ok(v) => Ok(Some(v))
        Err(e) => Err(e)
      }
    None => Err(CorruptedSave("missing required field '" + key + "'"))
  }
}

///|
fn sb_get_array(
  obj : Map[String, Json],
  key : String,
) -> Result[Array[Json], @engine.EngineError] {
  match obj.get(key) {
    Some(Array(arr)) => Ok(arr)
    _ => Err(CorruptedSave("missing or invalid array field '" + key + "'"))
  }
}

///|
fn decode_sb_policy(
  v : Json,
) -> Result[@engine.EnginePolicy, @engine.EngineError] {
  let obj = match v {
    Object(m) => m
    _ => return Err(CorruptedSave("policy must be an object"))
  }
  let same_minute_order : @engine.SameMinuteOrder = match
    sb_get_str(obj, "same_minute_order") {
    Ok("auto_events_first") => AutoEventsFirst
    Ok("actions_first") => ActionsFirst
    Ok(x) => return Err(CorruptedSave("unknown same_minute_order: " + x))
    Err(e) => return Err(e)
  }
  let same_day_jump : @engine.SameDayJumpPolicy = match
    sb_get_str(obj, "same_day_jump") {
    Ok("no_op") => NoOp
    Ok("reject") => Reject
    Ok(x) => return Err(CorruptedSave("unknown same_day_jump: " + x))
    Err(e) => return Err(e)
  }
  let before_origin : @engine.BeforeOriginPolicy = match
    sb_get_str(obj, "before_origin") {
    Ok("unreachable") => Unreachable
    Ok("clamp_to_origin") => ClampToOrigin
    Ok(x) => return Err(CorruptedSave("unknown before_origin: " + x))
    Err(e) => return Err(e)
  }
  let action_completion : @engine.ActionCompletionPolicy = match
    sb_get_str(obj, "action_completion") {
    Ok("apply_at_completion") => ApplyAtCompletion
    Ok("apply_at_start") => ApplyAtStart
    Ok(x) => return Err(CorruptedSave("unknown action_completion: " + x))
    Err(e) => return Err(e)
  }
  Ok({ same_minute_order, same_day_jump, before_origin, action_completion, })
}

///|
fn decode_sb_action(v : Json) -> Result[SandboxAction, @engine.EngineError] {
  let obj = match v {
    Object(m) => m
    _ => return Err(CorruptedSave("action payload must be an object"))
  }
  match sb_get_str(obj, "type") {
    Err(e) => Err(e)
    Ok("talk") =>
      match (sb_get_str(obj, "contact"), sb_get_str(obj, "topic")) {
        (Ok(cs), Ok(ts)) =>
          match (parse_contact_code(cs), parse_topic_code(ts)) {
            (Some(c), Some(t)) => Ok(Talk(c, t))
            _ => Err(CorruptedSave("invalid talk contact/topic"))
          }
        (Err(e), _) => Err(e)
        (_, Err(e)) => Err(e)
      }
    Ok("forward") =>
      match (sb_get_str(obj, "msg_id"), sb_get_str(obj, "target")) {
        (Ok(mid), Ok(ts)) =>
          match parse_contact_code(ts) {
            Some(c) =>
              if mid.length() > 64 {
                Err(CorruptedSave("forward msg_id too long"))
              } else {
                Ok(ForwardMessage(mid, c))
              }
            None => Err(CorruptedSave("invalid forward target: " + ts))
          }
        (Err(e), _) => Err(e)
        (_, Err(e)) => Err(e)
      }
    Ok("poke") =>
      match sb_get_str(obj, "target") {
        Ok(ts) =>
          match parse_contact_code(ts) {
            Some(c) => Ok(Poke(c))
            None => Err(CorruptedSave("invalid poke target: " + ts))
          }
        Err(e) => Err(e)
      }
    Ok("use_memory") =>
      match (sb_get_str(obj, "secret"), sb_get_str(obj, "target")) {
        (Ok(ss), Ok(ts)) =>
          match (parse_secret_code(ss), parse_contact_code(ts)) {
            (Some(s), Some(c)) => Ok(UseMemory(s, c))
            _ => Err(CorruptedSave("invalid use_memory secret/target"))
          }
        (Err(e), _) => Err(e)
        (_, Err(e)) => Err(e)
      }
    Ok("write_capsule") =>
      match (sb_get_str(obj, "text"), sb_get_array(obj, "secrets")) {
        (Ok(txt), Ok(arr)) =>
          if txt.length() > max_capsule_chars || arr.length() > 8 {
            Err(CorruptedSave("write_capsule bounds exceeded"))
          } else {
            let secs : Array[SecretKind] = []
            for i = 0; i < arr.length(); i = i + 1 {
              match arr[i] {
                String(sc) =>
                  match parse_secret_code(sc) {
                    Some(k) => secs.push(k)
                    None =>
                      return Err(CorruptedSave("unknown secret code: " + sc))
                  }
                _ => return Err(CorruptedSave("secret item must be string"))
              }
            }
            Ok(WriteCapsule(txt, secs))
          }
        (Err(e), _) => Err(e)
        (_, Err(e)) => Err(e)
      }
    Ok("seal_capsule") => Ok(SealCapsule)
    Ok("start_cola_bet") => Ok(StartColaBet)
    Ok("sleep_minutes") =>
      match sb_get_i32(obj, "minutes") {
        Ok(m) => Ok(SleepMinutes(m))
        Err(e) => Err(e)
      }
    Ok("sleep_days") =>
      match sb_get_i32(obj, "days") {
        Ok(d) => Ok(SleepDays(d))
        Err(e) => Err(e)
      }
    Ok(other) => Err(CorruptedSave("unknown sandbox action type: " + other))
  }
}

///|
fn decode_sb_memory(v : Json) -> Result[SandboxMemory, @engine.EngineError] {
  let obj = match v {
    Object(m) => m
    _ => return Err(CorruptedSave("memory must be an object"))
  }
  match sb_get_str(obj, "kind") {
    Err(e) => Err(e)
    Ok("known_secret") =>
      match sb_get_str(obj, "secret") {
        Ok(sc) =>
          match parse_secret_code(sc) {
            Some(k) => Ok(KnownSecret(k))
            None => Err(CorruptedSave("unknown secret code: " + sc))
          }
        Err(e) => Err(e)
      }
    Ok("saw_public_capsule") =>
      match (sb_get_str(obj, "owner"), sb_get_str(obj, "text")) {
        (Ok(os), Ok(txt)) =>
          if txt.length() == 0 || txt.length() > 800 {
            Err(CorruptedSave("saw_public_capsule.text length out of range"))
          } else {
            match parse_contact_code(os) {
              Some(c) => Ok(SawPublicCapsule(c, txt))
              None => Err(CorruptedSave("invalid capsule owner: " + os))
            }
          }
        (Err(e), _) => Err(e)
        (_, Err(e)) => Err(e)
      }
    Ok("saw_cola_outcome") =>
      match sb_get_str(obj, "debt") {
        Ok(ds) =>
          match parse_sandbox_debt_code(ds) {
            Some(d) => Ok(SawColaOutcome(d))
            None => Err(CorruptedSave("invalid debt code: " + ds))
          }
        Err(e) => Err(e)
      }
    Ok("witnessed_timeline_tag") =>
      match sb_get_str(obj, "tag") {
        Ok(tag) =>
          if tag.length() == 0 || tag.length() > 200 {
            Err(CorruptedSave("witnessed_timeline_tag length out of range"))
          } else {
            Ok(WitnessedTimelineTag(tag))
          }
        Err(e) => Err(e)
      }
    Ok(other) => Err(CorruptedSave("unknown sandbox memory kind: " + other))
  }
}

///|
pub fn sb_memory_dedup_key(m : SandboxMemory) -> String {
  match m {
    KnownSecret(s) => "K:" + secret_code(s)
    SawPublicCapsule(c, t) => "C:" + contact_code(c) + ":" + t
    SawColaOutcome(d) => "D:" + sandbox_debt_code(d)
    WitnessedTimelineTag(t) => "T:" + t
  }
}

///|
/// Decode and validate a `class_sandbox` save JSON string (`format_version = 2`).
pub fn decode_sandbox_save_json(
  raw : String,
) -> Result[@engine.SaveData[SandboxAction, SandboxMemory], @engine.EngineError] {
  if raw.length() > max_sandbox_save_chars {
    return Err(CorruptedSave("save JSON exceeds maximum allowed size"))
  }
  if !is_well_formed_utf16(raw) {
    return Err(CorruptedSave("save JSON contains unpaired UTF-16 surrogate"))
  }
  let parsed = try @json.parse(raw) catch {
    _ => return Err(CorruptedSave("invalid JSON syntax"))
  } noraise {
    j => j
  }
  let obj = match parsed {
    Object(m) => m
    _ => return Err(CorruptedSave("save root must be an object"))
  }
  let format_version = match sb_get_i32(obj, "format_version") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if format_version != @engine.current_save_format_version {
    return Err(
      SaveVersionMismatch(
        "expected format_version=" +
        @engine.current_save_format_version.to_string() +
        ", got " +
        format_version.to_string(),
      ),
    )
  }
  let story_id = match sb_get_str(obj, "story_id") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let rules_version = match sb_get_str(obj, "rules_version") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let max_jumps = match sb_get_opt_i32(obj, "max_jumps") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let policy = match obj.get("policy") {
    Some(p) =>
      match decode_sb_policy(p) {
        Ok(pol) => pol
        Err(e) => return Err(e)
      }
    None => return Err(CorruptedSave("missing required field 'policy'"))
  }
  let cur_s = match sb_get_str(obj, "current_time") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let current_time = match @engine.GameTime::parse(cur_s) {
    Some(t) => t
    None => return Err(CorruptedSave("invalid current_time: " + cur_s))
  }
  let carry_seconds = match sb_get_i32(obj, "carry_seconds") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let next_seq = match sb_get_i32(obj, "next_seq") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let jumps_used = match sb_get_i32(obj, "jumps_used") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let acts_raw = match sb_get_array(obj, "active_actions") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if acts_raw.length() > max_sandbox_actions {
    return Err(CorruptedSave("active_actions exceeds maximum allowed count"))
  }
  let active_actions : Array[@engine.ActionRecord[SandboxAction]] = []
  for i = 0; i < acts_raw.length(); i = i + 1 {
    let ro = match acts_raw[i] {
      Object(m) => m
      _ => return Err(CorruptedSave("action record must be an object"))
    }
    let seq = match sb_get_i32(ro, "seq") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let st_s = match sb_get_str(ro, "started_at") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let started_at = match @engine.GameTime::parse(st_s) {
      Some(t) => t
      None => return Err(CorruptedSave("invalid started_at"))
    }
    let co_s = match sb_get_str(ro, "completed_at") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let completed_at = match @engine.GameTime::parse(co_s) {
      Some(t) => t
      None => return Err(CorruptedSave("invalid completed_at"))
    }
    let after_minute_events = match ro.get("after_minute_events") {
      Some(True) => true
      Some(False) => false
      _ =>
        return Err(CorruptedSave("missing boolean field 'after_minute_events'"))
    }
    let payload = match ro.get("payload") {
      Some(p) =>
        match decode_sb_action(p) {
          Ok(a) => a
          Err(e) => return Err(e)
        }
      None => return Err(CorruptedSave("missing action payload"))
    }
    active_actions.push({
      seq,
      started_at,
      completed_at,
      payload,
      after_minute_events,
    })
  }
  let mems_raw = match sb_get_array(obj, "memories") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if mems_raw.length() > max_sandbox_memories {
    return Err(CorruptedSave("memories exceeds maximum allowed count"))
  }
  let memories : Array[SandboxMemory] = []
  let seen : Map[String, Bool] = Map([])
  for i = 0; i < mems_raw.length(); i = i + 1 {
    match decode_sb_memory(mems_raw[i]) {
      Ok(m) => {
        let key = sb_memory_dedup_key(m)
        if seen.contains(key) {
          return Err(CorruptedSave("duplicate memory entry in save"))
        }
        seen[key] = true
        memories.push(m)
      }
      Err(e) => return Err(e)
    }
  }
  Ok({
    format_version,
    story_id,
    rules_version,
    max_jumps,
    policy,
    current_time,
    carry_seconds,
    next_seq,
    active_actions,
    memories,
    jumps_used,
  })
}

///|
/// Load and validate a `class_sandbox` session from JSON, binding the immutable static events
/// and enabling acceleration directly from the trusted loaded world (E2 zero double replay).
pub fn load_sandbox_from_json(
  raw : String,
  config~ : SandboxConfig = SandboxConfig::default(),
  enable_accel~ : Bool = true,
) -> Result[
  @engine.TimelineEngine[
    SandboxWorld,
    SandboxAction,
    SandboxEvent,
    SandboxMemory,
    SandboxObservation,
  ],
  @engine.EngineError,
] {
  let save = match decode_sandbox_save_json(raw) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let eng = match
    @engine.TimelineEngine::load(
      sandbox_story_rules(config~),
      save,
      static_events=sandbox_static_events(),
      clone_action=Some(clone_sandbox_action),
      memory_key=Some(sb_memory_dedup_key),
    ) {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  if enable_accel {
    eng.enable_acceleration(
      @engine.AccelerationOptions::new(
        clone_sandbox_world,
        checkpoint_interval=16,
        max_checkpoints=24,
        estimate_world_size=Some(estimate_sandbox_world_units),
        memory_budget=Some(65536L),
      ),
    )
  }
  Ok(eng)
}

///|
fn stricter_sb_jump_limit(host : Int32?, saved : Int32?) -> Int32? {
  match (host, saved) {
    (Some(h), Some(s)) => Some(if h < s { h } else { s })
    (Some(h), None) => Some(h)
    (None, Some(s)) => Some(s)
    (None, None) => None
  }
}

///|
/// Restore a validated `class_sandbox` session anchored to a REQUIRED trusted `host_config`:
/// - Parses JSON exactly once.
/// - Rejects any untrusted save attempting to alter `policy` (e.g., overriding `ClampToOrigin`).
/// - Enforces the stricter jump limit between `host_config.max_jumps` and `save.max_jumps`.
pub fn load_sandbox_preserving_save_config(
  raw : String,
  host_config~ : SandboxConfig,
  enable_accel~ : Bool = true,
) -> Result[
  (
    @engine.TimelineEngine[
      SandboxWorld,
      SandboxAction,
      SandboxEvent,
      SandboxMemory,
      SandboxObservation,
    ],
    Int32?,
  ),
  @engine.EngineError,
] {
  let save = match decode_sandbox_save_json(raw) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  if save.policy != host_config.policy {
    return Err(
      SaveVersionMismatch(
        "saved engine policy does not match trusted host rules",
      ),
    )
  }
  let effective_limit = stricter_sb_jump_limit(
    host_config.max_jumps,
    save.max_jumps,
  )
  match effective_limit {
    Some(limit) =>
      if save.jumps_used > limit {
        return Err(
          SaveVersionMismatch(
            "saved jumps_used exceeds stricter host jump limit",
          ),
        )
      }
    None => ()
  }
  let cfg : SandboxConfig = { ..host_config, max_jumps: effective_limit, }
  let tightened = { ..save, max_jumps: effective_limit, }
  let eng = match
    @engine.TimelineEngine::load(
      sandbox_story_rules(config=cfg),
      tightened,
      static_events=sandbox_static_events(),
      clone_action=Some(clone_sandbox_action),
      memory_key=Some(sb_memory_dedup_key),
    ) {
    Ok(e) => e
    Err(e) => return Err(e)
  }
  if enable_accel {
    eng.enable_acceleration(
      @engine.AccelerationOptions::new(
        clone_sandbox_world,
        checkpoint_interval=16,
        max_checkpoints=24,
        estimate_world_size=Some(estimate_sandbox_world_units),
        memory_budget=Some(65536L),
      ),
    )
  }
  Ok((eng, effective_limit))
}

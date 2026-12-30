///|
/// Class sandbox payloads and host rules. The v2 envelope is shared with Time Capsule.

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
fn limits() -> @saves.Limits {
  {
    max_chars: max_sandbox_save_chars,
    max_actions: max_sandbox_actions,
    max_memories: max_sandbox_memories,
  }
}

///|
/// Preserve the sandbox's existing payload tags, caps and UTF-16 handling.
pub fn try_encode_sandbox_save_json(
  data : @engine.SaveData[SandboxAction, SandboxMemory],
) -> Result[String, @engine.EngineError] {
  @saves.encode_with(
    {
      ..data,
      story_id: sanitize_utf16(data.story_id),
      rules_version: sanitize_utf16(data.rules_version),
    },
    encode_action=encode_sb_action,
    encode_memory=encode_sb_memory,
    limits=limits(),
  )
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
/// Decode v2 history and apply the sandbox's domain-specific validators.
pub fn decode_sandbox_save_json(
  raw : String,
) -> Result[@engine.SaveData[SandboxAction, SandboxMemory], @engine.EngineError] {
  @saves.decode_with(
    raw,
    decode_action=decode_sb_action,
    decode_memory=@wire.unique_decoder(decode_sb_memory, sb_memory_dedup_key),
    limits=limits(),
  )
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

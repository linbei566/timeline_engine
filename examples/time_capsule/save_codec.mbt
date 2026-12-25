///|
/// Self-contained JSON serialization / deserialization for Time Capsule SaveData (format_version = 2).
/// Strictly validates format_version, story_id, rules_version, max_jumps, policy, timestamps, and payloads.

///|
/// Safety bounds preventing pathological save payloads from freezing single-threaded hosts.
pub let max_save_json_chars : Int32 = 2000000

///|
pub let max_saved_actions : Int32 = 4096

///|
pub let max_saved_memories : Int32 = 4096

///|
fn safe_json_str(s : String) -> Json {
  Json::string(sanitize_utf16(s))
}

///|
fn encode_action_json(a : CapsuleAction) -> Json {
  let obj : Map[String, Json] = Map([])
  match a {
    SleepDays(days) => {
      obj["type"] = Json::string("sleep_days")
      obj["days"] = Json::number(days.to_double())
    }
    AskDeskMateFavorite => obj["type"] = Json::string("ask_favorite")
    WriteAnswer(ans) => {
      obj["type"] = Json::string("write_answer")
      obj["answer"] = safe_json_str(ans)
    }
    SealCapsule => obj["type"] = Json::string("seal_capsule")
    MakeColaBet => obj["type"] = Json::string("make_bet")
  }
  Json::object(obj)
}

///|
fn encode_debt_str(d : ColaDebt) -> String {
  match d {
    NoDebt => "none"
    DeskMateOwesPlayer => "desk_mate_owes"
    PlayerOwesDeskMate => "player_owes"
  }
}

///|
fn decode_debt_str(s : String) -> ColaDebt? {
  match s {
    "none" => Some(NoDebt)
    "desk_mate_owes" => Some(DeskMateOwesPlayer)
    "player_owes" => Some(PlayerOwesDeskMate)
    _ => None
  }
}

///|
fn encode_memory_json(m : CapsuleMemory) -> Json {
  let obj : Map[String, Json] = Map([])
  match m {
    KnowsFavorite(food) => {
      obj["kind"] = Json::string("knows_favorite")
      obj["food"] = safe_json_str(food)
    }
    SawPublicOutcome(ans, debt) => {
      obj["kind"] = Json::string("saw_public_outcome")
      obj["answer"] = safe_json_str(ans)
      obj["debt"] = Json::string(encode_debt_str(debt))
    }
  }
  Json::object(obj)
}

///|
fn encode_policy_json(p : @engine.EnginePolicy) -> Json {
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
fn decode_policy_json(
  v : Json,
) -> Result[@engine.EnginePolicy, @engine.EngineError] {
  let obj = match v {
    Object(m) => m
    _ => return Err(CorruptedSave("policy must be a JSON object"))
  }
  let same_minute_order : @engine.SameMinuteOrder = match
    get_str_field(obj, "same_minute_order") {
    Ok("auto_events_first") => AutoEventsFirst
    Ok("actions_first") => ActionsFirst
    Ok(other) =>
      return Err(CorruptedSave("unknown same_minute_order: " + other))
    Err(e) => return Err(e)
  }
  let same_day_jump : @engine.SameDayJumpPolicy = match
    get_str_field(obj, "same_day_jump") {
    Ok("no_op") => NoOp
    Ok("reject") => Reject
    Ok(other) => return Err(CorruptedSave("unknown same_day_jump: " + other))
    Err(e) => return Err(e)
  }
  let before_origin : @engine.BeforeOriginPolicy = match
    get_str_field(obj, "before_origin") {
    Ok("unreachable") => Unreachable
    Ok("clamp_to_origin") => ClampToOrigin
    Ok(other) => return Err(CorruptedSave("unknown before_origin: " + other))
    Err(e) => return Err(e)
  }
  let action_completion : @engine.ActionCompletionPolicy = match
    get_str_field(obj, "action_completion") {
    Ok("apply_at_completion") => ApplyAtCompletion
    Ok("apply_at_start") => ApplyAtStart
    Ok(other) =>
      return Err(CorruptedSave("unknown action_completion: " + other))
    Err(e) => return Err(e)
  }
  Ok({ same_minute_order, same_day_jump, before_origin, action_completion, })
}

///|
/// Serialize Layer 1 (active actions & clock) + Layer 2 (memories, jumps, quota, policy) into strict JSON.
/// Layer 3 (cross-save player guide) is NEVER included here.
pub fn encode_save_json(
  data : @engine.SaveData[CapsuleAction, CapsuleMemory],
) -> String {
  let root : Map[String, Json] = Map([])
  root["format_version"] = Json::number(data.format_version.to_double())
  root["story_id"] = safe_json_str(data.story_id)
  root["rules_version"] = safe_json_str(data.rules_version)
  root["max_jumps"] = match data.max_jumps {
    None => Json::null()
    Some(n) => Json::number(n.to_double())
  }
  root["policy"] = encode_policy_json(data.policy)
  root["current_time"] = Json::string(data.current_time.format())
  root["carry_seconds"] = Json::number(data.carry_seconds.to_double())
  root["next_seq"] = Json::number(data.next_seq.to_double())
  root["jumps_used"] = Json::number(data.jumps_used.to_double())
  let acts : Array[Json] = []
  for i = 0; i < data.active_actions.length(); i = i + 1 {
    let rec = data.active_actions[i]
    let rec_obj : Map[String, Json] = Map([])
    rec_obj["seq"] = Json::number(rec.seq.to_double())
    rec_obj["started_at"] = Json::string(rec.started_at.format())
    rec_obj["completed_at"] = Json::string(rec.completed_at.format())
    rec_obj["payload"] = encode_action_json(rec.payload)
    rec_obj["after_minute_events"] = Json::boolean(rec.after_minute_events)
    acts.push(Json::object(rec_obj))
  }
  root["active_actions"] = Json::array(acts)
  let mems : Array[Json] = []
  for i = 0; i < data.memories.length(); i = i + 1 {
    mems.push(encode_memory_json(data.memories[i]))
  }
  root["memories"] = Json::array(mems)
  Json::object(root).stringify()
}

///|
/// Checked JSON serializer enforcing the exact same count & byte limits as `decode_save_json`,
/// guaranteeing that any `Ok(json)` produced here stays within decoder safety bounds.
pub fn try_encode_save_json(
  data : @engine.SaveData[CapsuleAction, CapsuleMemory],
) -> Result[String, @engine.EngineError] {
  if data.active_actions.length() > max_saved_actions {
    return Err(
      CorruptedSave(
        "active_actions exceeds maximum allowed count (" +
        max_saved_actions.to_string() +
        ")",
      ),
    )
  }
  if data.memories.length() > max_saved_memories {
    return Err(
      CorruptedSave(
        "memories exceeds maximum allowed count (" +
        max_saved_memories.to_string() +
        ")",
      ),
    )
  }
  let encoded = encode_save_json(data)
  if encoded.length() > max_save_json_chars {
    return Err(CorruptedSave("save JSON exceeds maximum allowed size"))
  }
  Ok(encoded)
}

///|
fn get_int_field(
  obj : Map[String, Json],
  key : String,
) -> Result[Int32, @engine.EngineError] {
  match obj.get(key) {
    Some(Number(v, ..)) => {
      if v < -2147483648.0 || v > 2147483647.0 {
        return Err(CorruptedSave("field '" + key + "' out of Int32 range"))
      }
      let i = v.to_int()
      if i.to_double() != v {
        Err(CorruptedSave("field '" + key + "' must be an integer"))
      } else {
        Ok(i)
      }
    }
    _ => Err(CorruptedSave("missing or invalid integer field '" + key + "'"))
  }
}

///|
fn get_optional_int_field(
  obj : Map[String, Json],
  key : String,
) -> Result[Int32?, @engine.EngineError] {
  match obj.get(key) {
    Some(Null) => Ok(None)
    Some(Number(v, ..)) => {
      if v < 0.0 || v > 2147483647.0 {
        return Err(
          CorruptedSave(
            "field '" + key + "' must be a non-negative Int32 or null",
          ),
        )
      }
      let i = v.to_int()
      if i.to_double() != v || i < 0 {
        Err(
          CorruptedSave(
            "field '" + key + "' must be a non-negative integer or null",
          ),
        )
      } else {
        Ok(Some(i))
      }
    }
    _ =>
      Err(
        CorruptedSave("missing or invalid optional integer field '" + key + "'"),
      )
  }
}

///|
fn get_str_field(
  obj : Map[String, Json],
  key : String,
) -> Result[String, @engine.EngineError] {
  match obj.get(key) {
    Some(String(s)) => Ok(s)
    _ => Err(CorruptedSave("missing or invalid string field '" + key + "'"))
  }
}

///|
fn get_array_field(
  obj : Map[String, Json],
  key : String,
) -> Result[Array[Json], @engine.EngineError] {
  match obj.get(key) {
    Some(Array(a)) => Ok(a)
    _ => Err(CorruptedSave("missing or invalid array field '" + key + "'"))
  }
}

///|
fn decode_action_json(v : Json) -> Result[CapsuleAction, @engine.EngineError] {
  match v {
    Object(obj) =>
      match get_str_field(obj, "type") {
        Err(e) => Err(e)
        Ok("sleep_days") =>
          match get_int_field(obj, "days") {
            Err(e) => Err(e)
            Ok(d) => Ok(SleepDays(d))
          }
        Ok("ask_favorite") => Ok(AskDeskMateFavorite)
        Ok("write_answer") =>
          match get_str_field(obj, "answer") {
            Err(e) => Err(e)
            Ok(a) =>
              if !is_well_formed_utf16(a) {
                Err(
                  CorruptedSave(
                    "write_answer contains unpaired UTF-16 surrogate",
                  ),
                )
              } else if a.trim().to_owned() != a || a == "" {
                Err(
                  CorruptedSave(
                    "write_answer must be non-empty and already trimmed",
                  ),
                )
              } else if a.length() > max_answer_chars {
                Err(
                  CorruptedSave(
                    "write_answer exceeds maximum allowed length (" +
                    max_answer_chars.to_string() +
                    ")",
                  ),
                )
              } else {
                Ok(WriteAnswer(a))
              }
          }
        Ok("seal_capsule") => Ok(SealCapsule)
        Ok("make_bet") => Ok(MakeColaBet)
        Ok(other) => Err(CorruptedSave("unknown action type: " + other))
      }
    _ => Err(CorruptedSave("action payload must be a JSON object"))
  }
}

///|
fn decode_memory_json(v : Json) -> Result[CapsuleMemory, @engine.EngineError] {
  match v {
    Object(obj) =>
      match get_str_field(obj, "kind") {
        Err(e) => Err(e)
        Ok("knows_favorite") =>
          match get_str_field(obj, "food") {
            Err(e) => Err(e)
            Ok(food) =>
              if !is_well_formed_utf16(food) {
                Err(
                  CorruptedSave(
                    "memory knows_favorite.food contains unpaired UTF-16 surrogate",
                  ),
                )
              } else if food.length() > max_answer_chars {
                Err(
                  CorruptedSave(
                    "memory knows_favorite.food exceeds maximum allowed length (" +
                    max_answer_chars.to_string() +
                    ")",
                  ),
                )
              } else {
                Ok(KnowsFavorite(food))
              }
          }
        Ok("saw_public_outcome") =>
          match (get_str_field(obj, "answer"), get_str_field(obj, "debt")) {
            (Ok(ans), Ok(debt_s)) =>
              if !is_well_formed_utf16(ans) {
                Err(
                  CorruptedSave(
                    "memory saw_public_outcome.answer contains unpaired UTF-16 surrogate",
                  ),
                )
              } else if ans.length() > max_answer_chars {
                Err(
                  CorruptedSave(
                    "memory saw_public_outcome.answer exceeds maximum allowed length (" +
                    max_answer_chars.to_string() +
                    ")",
                  ),
                )
              } else {
                match decode_debt_str(debt_s) {
                  Some(d) => Ok(SawPublicOutcome(ans, d))
                  None => Err(CorruptedSave("invalid debt code: " + debt_s))
                }
              }
            (Err(e), _) => Err(e)
            (_, Err(e)) => Err(e)
          }
        Ok(other) => Err(CorruptedSave("unknown memory kind: " + other))
      }
    _ => Err(CorruptedSave("memory item must be a JSON object"))
  }
}

///|
pub fn memory_dedup_key(m : CapsuleMemory) -> String {
  match m {
    KnowsFavorite(food) => "F:" + food
    SawPublicOutcome(ans, debt) => "O:" + encode_debt_str(debt) + ":" + ans
  }
}

///|
/// Parse and validate a JSON save string back into `SaveData`.
pub fn decode_save_json(
  raw : String,
) -> Result[@engine.SaveData[CapsuleAction, CapsuleMemory], @engine.EngineError] {
  if raw.length() > max_save_json_chars {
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
    _ => return Err(CorruptedSave("save root must be a JSON object"))
  }
  let format_version = match get_int_field(obj, "format_version") {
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
  let story_id = match get_str_field(obj, "story_id") {
    Ok(v) =>
      if !is_well_formed_utf16(v) {
        return Err(CorruptedSave("story_id contains unpaired UTF-16 surrogate"))
      } else {
        v
      }
    Err(e) => return Err(e)
  }
  let rules_version = match get_str_field(obj, "rules_version") {
    Ok(v) =>
      if !is_well_formed_utf16(v) {
        return Err(
          CorruptedSave("rules_version contains unpaired UTF-16 surrogate"),
        )
      } else {
        v
      }
    Err(e) => return Err(e)
  }
  let max_jumps = match get_optional_int_field(obj, "max_jumps") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let policy = match obj.get("policy") {
    Some(p) =>
      match decode_policy_json(p) {
        Ok(pol) => pol
        Err(e) => return Err(e)
      }
    None => return Err(CorruptedSave("missing required field 'policy'"))
  }
  let cur_str = match get_str_field(obj, "current_time") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let current_time = match @engine.GameTime::parse(cur_str) {
    Some(t) => t
    None => return Err(CorruptedSave("invalid current_time: " + cur_str))
  }
  let carry_seconds = match get_int_field(obj, "carry_seconds") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let next_seq = match get_int_field(obj, "next_seq") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let jumps_used = match get_int_field(obj, "jumps_used") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let acts_raw = match get_array_field(obj, "active_actions") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if acts_raw.length() > max_saved_actions {
    return Err(
      CorruptedSave(
        "active_actions exceeds maximum allowed count (" +
        max_saved_actions.to_string() +
        ")",
      ),
    )
  }
  let active_actions : Array[@engine.ActionRecord[CapsuleAction]] = []
  for i = 0; i < acts_raw.length(); i = i + 1 {
    let rec_obj = match acts_raw[i] {
      Object(m) => m
      _ => return Err(CorruptedSave("action record must be an object"))
    }
    let seq = match get_int_field(rec_obj, "seq") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let started_s = match get_str_field(rec_obj, "started_at") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let started_at = match @engine.GameTime::parse(started_s) {
      Some(t) => t
      None => return Err(CorruptedSave("invalid started_at: " + started_s))
    }
    let completed_s = match get_str_field(rec_obj, "completed_at") {
      Ok(v) => v
      Err(e) => return Err(e)
    }
    let completed_at = match @engine.GameTime::parse(completed_s) {
      Some(t) => t
      None => return Err(CorruptedSave("invalid completed_at: " + completed_s))
    }
    let payload_json = match rec_obj.get("payload") {
      Some(p) => p
      None => return Err(CorruptedSave("missing action payload"))
    }
    let payload = match decode_action_json(payload_json) {
      Ok(p) => p
      Err(e) => return Err(e)
    }
    let after_minute_events = match rec_obj.get("after_minute_events") {
      Some(True) => true
      Some(False) => false
      _ =>
        return Err(
          CorruptedSave(
            "missing or invalid boolean field 'after_minute_events'",
          ),
        )
    }
    active_actions.push({
      seq,
      started_at,
      completed_at,
      payload,
      after_minute_events,
    })
  }
  let mems_raw = match get_array_field(obj, "memories") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if mems_raw.length() > max_saved_memories {
    return Err(
      CorruptedSave(
        "memories exceeds maximum allowed count (" +
        max_saved_memories.to_string() +
        ")",
      ),
    )
  }
  let memories : Array[CapsuleMemory] = []
  let seen_memories : Map[String, Bool] = Map([])
  for i = 0; i < mems_raw.length(); i = i + 1 {
    match decode_memory_json(mems_raw[i]) {
      Ok(m) => {
        let key = memory_dedup_key(m)
        if seen_memories.contains(key) {
          return Err(CorruptedSave("duplicate memory entry in save"))
        }
        seen_memories[key] = true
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
/// Convenience helper: parse JSON and load a validated session against an explicit config.
pub fn load_capsule_from_json(
  raw : String,
  config~ : CapsuleConfig = CapsuleConfig::default(),
) -> Result[
  @engine.TimelineEngine[
    CapsuleWorld,
    CapsuleAction,
    CapsuleEvent,
    CapsuleMemory,
    CapsuleObservation,
  ],
  @engine.EngineError,
] {
  match decode_save_json(raw) {
    Err(e) => Err(e)
    Ok(save_data) =>
      match
        @engine.TimelineEngine::load(
          capsule_story_rules(config~),
          save_data,
          memory_key=Some(memory_dedup_key),
        ) {
        Err(e) => Err(e)
        Ok(restored) => {
          restored.enable_acceleration(capsule_acceleration_options())
          Ok(restored)
        }
      }
  }
}

///|
fn stricter_jump_limit(host : Int32?, saved : Int32?) -> Int32? {
  match (host, saved) {
    (Some(h), Some(s)) => Some(if h < s { h } else { s })
    (Some(h), None) => Some(h)
    (None, Some(s)) => Some(s)
    (None, None) => None
  }
}

///|
/// Restore a validated session anchored to a REQUIRED trusted `host_config`:
/// - Never lets an untrusted save alter `policy`, `death_at`, `enable_evening_messages`, or `max_date`.
/// - Enforces the stricter jump limit between `host_config.max_jumps` and `save_data.max_jumps`
///   so neither loading a limited save into an unlimited host nor loading an unlimited save into
///   a stricter host can weaken jump constraints.
pub fn load_capsule_preserving_save_config(
  raw : String,
  host_config~ : CapsuleConfig,
) -> Result[
  (
    @engine.TimelineEngine[
      CapsuleWorld,
      CapsuleAction,
      CapsuleEvent,
      CapsuleMemory,
      CapsuleObservation,
    ],
    Int32?,
  ),
  @engine.EngineError,
] {
  match decode_save_json(raw) {
    Err(e) => Err(e)
    Ok(save_data) => {
      if save_data.policy != host_config.policy {
        return Err(
          SaveVersionMismatch(
            "saved engine policy does not match trusted host rules",
          ),
        )
      }
      let effective_limit = stricter_jump_limit(
        host_config.max_jumps,
        save_data.max_jumps,
      )
      match effective_limit {
        Some(limit) =>
          if save_data.jumps_used > limit {
            return Err(
              SaveVersionMismatch(
                "saved jumps_used exceeds stricter host jump limit",
              ),
            )
          }
        None => ()
      }
      let cfg : CapsuleConfig = { ..host_config, max_jumps: effective_limit, }
      let tightened_save = { ..save_data, max_jumps: effective_limit, }
      match
        @engine.TimelineEngine::load(
          capsule_story_rules(config=cfg),
          tightened_save,
          memory_key=Some(memory_dedup_key),
        ) {
        Err(e) => Err(e)
        Ok(restored) => {
          restored.enable_acceleration(capsule_acceleration_options())
          Ok((restored, effective_limit))
        }
      }
    }
  }
}

///|
/// Explicit, opt-in migration helper upgrading a valid `rules_version = "0.1.0"` save JSON
/// to `"0.2.0"` (or re-validating an already `"0.2.0"` save) against trusted `host_config`.
/// Rejects legacy saves whose historical actions violate the tightened `0.2.0` rules
/// (for example `SleepDays > 36500` or unpaired UTF-16 surrogates) without mutating any session.
pub fn migrate_capsule_save_0_1_to_0_2(
  raw : String,
  host_config~ : CapsuleConfig,
) -> Result[String, @engine.EngineError] {
  match decode_save_json(raw) {
    Err(e) => Err(e)
    Ok(save_data) => {
      if save_data.story_id != "demo.time_capsule" {
        return Err(
          SaveStoryMismatch(
            "expected story_id=demo.time_capsule, got " + save_data.story_id,
          ),
        )
      }
      let candidate_json = if save_data.rules_version == "0.1.0" {
        encode_save_json({
          ..save_data,
          rules_version: current_capsule_rules_version,
        })
      } else if save_data.rules_version == current_capsule_rules_version {
        raw
      } else {
        return Err(
          SaveVersionMismatch(
            "unsupported rules_version for migration: " +
            save_data.rules_version,
          ),
        )
      }
      match load_capsule_preserving_save_config(candidate_json, host_config~) {
        Err(e) => Err(e)
        Ok((restored, _)) => try_encode_save_json(restored.save())
      }
    }
  }
}

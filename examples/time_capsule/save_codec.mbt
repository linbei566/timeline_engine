///|
/// Time Capsule payloads and host rules. The v2 envelope is shared with the sandbox.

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
/// Legacy unbounded exporter used by the migration path. Preserve the
/// original key order and the sanitization of host-created strings.
pub fn encode_save_json(
  data : @engine.SaveData[CapsuleAction, CapsuleMemory],
) -> String {
  @wire.envelope(
    {
      ..data,
      story_id: sanitize_utf16(data.story_id),
      rules_version: sanitize_utf16(data.rules_version),
    },
    encode_action_json,
    encode_memory_json,
    payload_first=true,
  ).stringify()
}

///|
/// Check v2 metadata, counts and the UTF-16 length limit before export.
/// The unchecked legacy encoder above remains available for migration.
pub fn try_encode_save_json(
  data : @engine.SaveData[CapsuleAction, CapsuleMemory],
) -> Result[String, @engine.EngineError] {
  if @wire.check_header(data) is Err(e) {
    return Err(e)
  }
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
/// Decode v2 history and apply the capsule's domain-specific validators.
pub fn decode_save_json(
  raw : String,
) -> Result[@engine.SaveData[CapsuleAction, CapsuleMemory], @engine.EngineError] {
  @saves.decode_with(
    raw,
    decode_action=decode_action_json,
    decode_memory=@wire.unique_decoder(decode_memory_json, memory_dedup_key),
    limits={
      max_chars: max_save_json_chars,
      max_actions: max_saved_actions,
      max_memories: max_saved_memories,
    },
  )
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

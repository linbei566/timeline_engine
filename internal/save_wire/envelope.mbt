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
/// Wire layout shared by the generic codec and the legacy raw exporter.
/// The two original demos used different key order within action records.
pub fn[A, M] envelope(
  data : @engine.SaveData[A, M],
  encode_action : (A) -> Json,
  encode_memory : (M) -> Json,
  payload_first~ : Bool = false,
) -> Json {
  let root : Map[String, Json] = Map([])
  root["format_version"] = Json(data.format_version)
  root["story_id"] = Json(data.story_id)
  root["rules_version"] = Json(data.rules_version)
  root["max_jumps"] = match data.max_jumps {
    None => Json::null()
    Some(n) => Json(n)
  }
  root["policy"] = encode_policy_json(data.policy)
  root["current_time"] = Json(data.current_time.format())
  root["carry_seconds"] = Json(data.carry_seconds)
  root["next_seq"] = Json(data.next_seq)
  root["jumps_used"] = Json(data.jumps_used)
  root["active_actions"] = Json::array(
    data.active_actions.map(fn(rec) {
      let item : Map[String, Json] = Map([])
      item["seq"] = Json(rec.seq)
      item["started_at"] = Json(rec.started_at.format())
      item["completed_at"] = Json(rec.completed_at.format())
      if payload_first {
        item["payload"] = encode_action(rec.payload)
        item["after_minute_events"] = Json(rec.after_minute_events)
      } else {
        item["after_minute_events"] = Json(rec.after_minute_events)
        item["payload"] = encode_action(rec.payload)
      }
      Json::object(item)
    }),
  )
  root["memories"] = Json::array(data.memories.map(encode_memory))
  Json::object(root)
}

///|
/// Both legacy adapters require an injective application-defined memory
/// ID. Create a fresh decoder per import. Generic callers can rely on
/// TimelineEngine::load for Eq-based deduplication with arbitrary keys.
pub fn[M] unique_decoder(
  decode : (Json) -> Result[M, @engine.EngineError],
  id : (M) -> String,
) -> (Json) -> Result[M, @engine.EngineError] {
  let seen : Map[String, Bool] = Map([])
  fn(value) {
    match decode(value) {
      Err(e) => Err(e)
      Ok(memory) => {
        let key = id(memory)
        if seen.contains(key) {
          return Err(CorruptedSave("duplicate memory entry in save"))
        }
        seen[key] = true
        Ok(memory)
      }
    }
  }
}

///|
/// Shared by the standalone and nested codecs so the outer text budget
/// can report its own size error without matching a diagnostic string.
pub let save_size_error : @engine.EngineError = CorruptedSave(
  "save JSON exceeds maximum allowed size",
)

///|
pub fn[A, M] check_header(
  data : @engine.SaveData[A, M],
) -> Result[Unit, @engine.EngineError] {
  if data.format_version != @engine.current_save_format_version {
    return Err(SaveVersionMismatch("unsupported format_version"))
  }
  check_counters(
    data.carry_seconds,
    data.next_seq,
    data.jumps_used,
    data.max_jumps,
  )
}

///|
pub fn check_counters(
  carry : Int32,
  next : Int32,
  used : Int32,
  limit : Int32?,
) -> Result[Unit, @engine.EngineError] {
  if carry < 0 || carry > 59 {
    Err(CorruptedSave("carry_seconds outside 0..59"))
  } else if next < 1 {
    Err(CorruptedSave("next_seq must be positive"))
  } else if used < 0 || (limit is Some(n) && used > n) {
    Err(CorruptedSave("invalid jump quota or jumps_used"))
  } else {
    Ok(())
  }
}

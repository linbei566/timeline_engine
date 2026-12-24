///|
/// Self-contained JSON serialization / deserialization for Time Capsule SaveData.
/// Strictly validates format_version, story_id, rules_version, timestamps, and payloads.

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
      obj["answer"] = Json::string(ans)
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
      obj["food"] = Json::string(food)
    }
    SawPublicOutcome(ans, debt) => {
      obj["kind"] = Json::string("saw_public_outcome")
      obj["answer"] = Json::string(ans)
      obj["debt"] = Json::string(encode_debt_str(debt))
    }
  }
  Json::object(obj)
}

///|
/// Serialize Layer 1 (active actions & clock) + Layer 2 (memories & jumps) into strict JSON.
/// Layer 3 (cross-save player guide) is NEVER included here.
pub fn encode_save_json(
  data : @engine.SaveData[CapsuleAction, CapsuleMemory],
) -> String {
  let root : Map[String, Json] = Map([])
  root["format_version"] = Json::number(data.format_version.to_double())
  root["story_id"] = Json::string(data.story_id)
  root["rules_version"] = Json::string(data.rules_version)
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
fn get_int_field(
  obj : Map[String, Json],
  key : String,
) -> Result[Int32, @engine.EngineError] {
  match obj.get(key) {
    Some(Number(v, ..)) => {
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
            Ok(a) => Ok(WriteAnswer(a))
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
            Ok(food) => Ok(KnowsFavorite(food))
          }
        Ok("saw_public_outcome") =>
          match (get_str_field(obj, "answer"), get_str_field(obj, "debt")) {
            (Ok(ans), Ok(debt_s)) =>
              match decode_debt_str(debt_s) {
                Some(d) => Ok(SawPublicOutcome(ans, d))
                None => Err(CorruptedSave("invalid debt code: " + debt_s))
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
/// Parse and validate a JSON save string back into `SaveData`.
pub fn decode_save_json(
  raw : String,
) -> Result[@engine.SaveData[CapsuleAction, CapsuleMemory], @engine.EngineError] {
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
  let story_id = match get_str_field(obj, "story_id") {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let rules_version = match get_str_field(obj, "rules_version") {
    Ok(v) => v
    Err(e) => return Err(e)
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
      None => true
      Some(True) => true
      Some(False) => false
      Some(_) =>
        return Err(
          CorruptedSave("field 'after_minute_events' must be a boolean"),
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
  let memories : Array[CapsuleMemory] = []
  for i = 0; i < mems_raw.length(); i = i + 1 {
    match decode_memory_json(mems_raw[i]) {
      Ok(m) => memories.push(m)
      Err(e) => return Err(e)
    }
  }
  Ok({
    format_version,
    story_id,
    rules_version,
    current_time,
    carry_seconds,
    next_seq,
    active_actions,
    memories,
    jumps_used,
  })
}

///|
/// Convenience helper: parse JSON and load a validated session cleanly.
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
      @engine.TimelineEngine::load(capsule_story_rules(config~), save_data)
  }
}

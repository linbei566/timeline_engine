///|
/// Typed failures stay private. All public operations return EngineError,
/// including the original error from a custom payload decoder.
priv suberror ReadError {
  Invalid(@engine.EngineError)
}

///|
fn required(obj : Map[String, Json], key : String) -> Json raise ReadError {
  match obj.get(key) {
    Some(v) => v
    None => raise Invalid(CorruptedSave("missing required field '\{key}'"))
  }
}

///|
fn text(obj : Map[String, Json], key : String) -> String raise ReadError {
  guard required(obj, key) is String(s) else {
    raise Invalid(CorruptedSave("invalid string field '\{key}'"))
  }
  s
}

///|
fn integer(obj : Map[String, Json], key : String) -> Int32 raise ReadError {
  guard required(obj, key) is Number(v, ..) &&
    v.is_finite() &&
    v >= -2147483648.0 &&
    v <= 2147483647.0 &&
    v.to_int().to_double() == v else {
    raise Invalid(CorruptedSave("invalid integer field '\{key}'"))
  }
  v.to_int()
}

///|
fn timestamp(
  obj : Map[String, Json],
  key : String,
) -> @engine.GameTime raise ReadError {
  guard @engine.GameTime::parse(text(obj, key)) is Some(t) else {
    raise Invalid(CorruptedSave("invalid timestamp '\{key}'"))
  }
  t
}

///|
fn policy_from_json(raw : Json) -> @engine.EnginePolicy raise ReadError {
  guard raw is Object(obj) else {
    raise Invalid(CorruptedSave("policy must be an object"))
  }
  {
    same_minute_order: match text(obj, "same_minute_order") {
      "auto_events_first" => AutoEventsFirst
      "actions_first" => ActionsFirst
      _ => raise Invalid(CorruptedSave("unknown same_minute_order"))
    },
    same_day_jump: match text(obj, "same_day_jump") {
      "no_op" => NoOp
      "reject" => Reject
      _ => raise Invalid(CorruptedSave("unknown same_day_jump"))
    },
    before_origin: match text(obj, "before_origin") {
      "unreachable" => Unreachable
      "clamp_to_origin" => ClampToOrigin
      _ => raise Invalid(CorruptedSave("unknown before_origin"))
    },
    action_completion: match text(obj, "action_completion") {
      "apply_at_completion" => ApplyAtCompletion
      "apply_at_start" => ApplyAtStart
      _ => raise Invalid(CorruptedSave("unknown action_completion"))
    },
  }
}

///|
fn[A, M] read_save(
  root : Json,
  decode_action : (Json) -> Result[A, @engine.EngineError],
  decode_memory : (Json) -> Result[M, @engine.EngineError],
  limits : Limits,
) -> @engine.SaveData[A, M] raise ReadError {
  guard root is Object(obj) else {
    raise Invalid(CorruptedSave("save root must be an object"))
  }
  let format_version = integer(obj, "format_version")
  if format_version != @engine.current_save_format_version {
    raise Invalid(
      SaveVersionMismatch(
        "expected format_version=\{@engine.current_save_format_version}, got \{format_version}",
      ),
    )
  }
  let story_id = text(obj, "story_id")
  let rules_version = text(obj, "rules_version")
  let max_jumps = match required(obj, "max_jumps") {
    Null => None
    _ => Some(integer(obj, "max_jumps"))
  }
  let policy = policy_from_json(required(obj, "policy"))
  let current_time = timestamp(obj, "current_time")
  let carry_seconds = integer(obj, "carry_seconds")
  let next_seq = integer(obj, "next_seq")
  let jumps_used = integer(obj, "jumps_used")
  if @wire.check_counters(carry_seconds, next_seq, jumps_used, max_jumps)
    is Err(e) {
    raise Invalid(e)
  }
  guard required(obj, "active_actions") is Array(actions) else {
    raise Invalid(CorruptedSave("active_actions must be an array"))
  }
  guard required(obj, "memories") is Array(items) else {
    raise Invalid(CorruptedSave("memories must be an array"))
  }
  // Check both counts before calling even the first host decoder.
  if limits.accepts(actions.length(), items.length()) is Err(e) {
    raise Invalid(e)
  }
  let active_actions : Array[@engine.ActionRecord[A]] = Array(
    capacity=actions.length(),
  )
  for i, entry in actions {
    guard entry is Object(record) else {
      raise Invalid(CorruptedSave("active_actions[\{i}] must be an object"))
    }
    let seq = integer(record, "seq")
    let started_at = timestamp(record, "started_at")
    let completed_at = timestamp(record, "completed_at")
    let after_minute_events = match required(record, "after_minute_events") {
      True => true
      False => false
      _ =>
        raise Invalid(
          CorruptedSave("invalid boolean field 'after_minute_events'"),
        )
    }
    let payload = match decode_action(required(record, "payload")) {
      Ok(v) => v
      Err(e) => raise Invalid(e)
    }
    active_actions.push({
      seq,
      started_at,
      completed_at,
      payload,
      after_minute_events,
    })
  }
  let memories = Array(capacity=items.length())
  for item in items {
    match decode_memory(item) {
      Ok(v) => memories.push(v)
      Err(e) => raise Invalid(e)
    }
  }
  {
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
  }
}

///|
/// Decode the v2 JSON envelope with application-provided decoders. A parsed
/// save still needs TimelineEngine::load to verify game-specific semantics.
/// Missing fields, duplicate object keys and malformed values are errors.
pub fn[A, M] decode_with(
  raw : String,
  decode_action~ : (Json) -> Result[A, @engine.EngineError],
  decode_memory~ : (Json) -> Result[M, @engine.EngineError],
  limits~ : Limits = Limits::default(),
) -> Result[@engine.SaveData[A, M], @engine.EngineError] {
  if raw.length() > limits.max_chars {
    return Err(CorruptedSave("save JSON exceeds maximum allowed size"))
  }
  if !@wire.is_well_formed_utf16(raw) {
    return Err(CorruptedSave("save JSON contains unpaired UTF-16 surrogate"))
  }
  let parsed = @json.parse(raw, reject_duplicate_keys=true) catch {
    _ =>
      return Err(CorruptedSave("invalid JSON syntax or duplicate object key"))
  }
  if !@wire.valid_tree(parsed, 128) {
    return Err(
      CorruptedSave("save contains invalid JSON data or nesting exceeds 128"),
    )
  }
  Ok(read_save(parsed, decode_action, decode_memory, limits)) catch {
    Invalid(e) => Err(e)
  }
}

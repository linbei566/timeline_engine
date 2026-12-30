///|
/// Bounds on UTF-16 code units and item counts. The default limits match
/// both browser demos. Supply the same limits when writing and reading.
#derive(Eq, Debug)
pub(all) struct Limits {
  max_chars : Int32
  max_actions : Int32
  max_memories : Int32
}

///|
pub fn Limits::default() -> Limits {
  { max_chars: 2000000, max_actions: 4096, max_memories: 4096, }
}

///|
fn Limits::accepts(
  self : Limits,
  actions : Int32,
  memories : Int32,
) -> Result[Unit, @engine.EngineError] {
  if self.max_chars < 0 || self.max_actions < 0 || self.max_memories < 0 {
    Err(CorruptedSave("negative save limit"))
  } else if actions > self.max_actions {
    Err(
      CorruptedSave(
        "active_actions exceeds maximum allowed count (\{self.max_actions})",
      ),
    )
  } else if memories > self.max_memories {
    Err(
      CorruptedSave(
        "memories exceeds maximum allowed count (\{self.max_memories})",
      ),
    )
  } else {
    Ok(())
  }
}

///|
/// Serialize a v2 save. Only the action and memory types need ToJson.
/// World, caches, callback functions and the host's cross-save guide stay out.
pub fn[A : ToJson, M : ToJson] encode(
  data : @engine.SaveData[A, M],
  limits~ : Limits = Limits::default(),
) -> Result[String, @engine.EngineError] {
  encode_with(
    data,
    encode_action=a => a.to_json(),
    encode_memory=m => m.to_json(),
    limits~,
  )
}

///|
/// Provide the two payload encoders for an existing application schema.
/// Callbacks must return finite JSON trees and preserve payload meaning.
pub fn[A, M] encode_with(
  data : @engine.SaveData[A, M],
  encode_action~ : (A) -> Json,
  encode_memory~ : (M) -> Json,
  limits~ : Limits = Limits::default(),
) -> Result[String, @engine.EngineError] {
  if @wire.check_header(data) is Err(e) {
    return Err(e)
  }
  if limits.accepts(data.active_actions.length(), data.memories.length())
    is Err(e) {
    return Err(e)
  }
  let value = @wire.envelope(data, encode_action, encode_memory)
  if !@wire.valid_tree(value, 128) {
    return Err(
      CorruptedSave("save contains invalid JSON data or nesting exceeds 128"),
    )
  }
  let text = value.stringify()
  if text.length() > limits.max_chars {
    return Err(CorruptedSave("save JSON exceeds maximum allowed size"))
  }
  Ok(text)
}

///|
/// Parse a v2 save with FromJson payloads. Call TimelineEngine::load with
/// trusted rules and the original schedule to check and replay its history.
pub fn[A : FromJson, M : FromJson] decode(
  raw : String,
  limits~ : Limits = Limits::default(),
) -> Result[@engine.SaveData[A, M], @engine.EngineError] {
  decode_with(
    raw,
    decode_action=from_payload,
    decode_memory=from_payload,
    limits~,
  )
}

///|
fn[T : FromJson] from_payload(value : Json) -> Result[T, @engine.EngineError] {
  Ok(@json.from_json(value)) catch {
    err => Err(CorruptedSave(err.to_string()))
  }
}

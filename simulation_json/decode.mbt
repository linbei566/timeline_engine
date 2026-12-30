///|
/// Decode a checkpoint without running a story. Resume it with matching
/// trusted rules, callbacks and profile to validate the saved traversal.
pub fn[V : FromJson, T : FromJson, A : FromJson, M : FromJson] decode(
  text : String,
  max_chars~ : Int32 = 134217728,
) -> Result[@sim.Progress[V, T, A, M], @engine.EngineError] {
  decode_with(
    text,
    decode_view=from_payload,
    decode_move=from_payload,
    decode_action=from_payload,
    decode_memory=from_payload,
    max_chars~,
  )
}

///|
fn[T : FromJson] from_payload(value : Json) -> Result[T, @engine.EngineError] {
  Ok(@json.from_json(value)) catch {
    error => Err(CorruptedSave(error.to_string()))
  }
}

///|
/// Use the four payload decoders corresponding to encode_with. Decoder errors
/// are propagated unchanged. The outer text budget includes all engine saves.
pub fn[V, T, A, M] decode_with(
  text : String,
  decode_view~ : (Json) -> Result[V, @engine.EngineError],
  decode_move~ : (Json) -> Result[T, @engine.EngineError],
  decode_action~ : (Json) -> Result[A, @engine.EngineError],
  decode_memory~ : (Json) -> Result[M, @engine.EngineError],
  max_chars~ : Int32 = 134217728,
) -> Result[@sim.Progress[V, T, A, M], @engine.EngineError] {
  if text.length() > max_chars {
    return Err(CorruptedSave("simulation JSON exceeds maximum allowed size"))
  }
  if !@wire.is_well_formed_utf16(text) {
    return Err(CorruptedSave("invalid UTF-16 in simulation JSON"))
  }
  let raw = @json.parse(text, reject_duplicate_keys=true) catch {
    _ =>
      return Err(CorruptedSave("invalid JSON syntax or duplicate object key"))
  }
  if !@wire.valid_tree(raw, 128) {
    return Err(
      CorruptedSave("invalid simulation JSON data or nesting exceeds 128"),
    )
  }
  // A newer format need not share any other fields with this one.
  guard raw is Object(fields) && fields.get("version") is Some(version) else {
    return Err(CorruptedSave("missing simulation progress version"))
  }
  check_version(checked(from_payload(version))) catch {
    Invalid(error) => return Err(error)
  }
  let doc : Document = @json.from_json(raw) catch {
    error => return Err(CorruptedSave(error.to_string()))
  }
  // Reject unknown fields and noncanonical score strings. The four application
  // payloads are still opaque at this point.
  if @json.to_json(doc) != raw {
    return Err(CorruptedSave("unknown or malformed simulation field"))
  }
  Ok(
    unpack(
      doc, decode_view, decode_move, decode_action, decode_memory, max_chars,
    ),
  ) catch {
    Invalid(error) => Err(error)
  }
}

///|
fn unpack_rejection(error : Rejection) -> @engine.EngineError {
  match error {
    ActionRejected(s) => ActionRejected(s)
    ArrivalBlocked(s) => ArrivalBlocked(s)
    SameDayRejected => SameDayRejected
    BeforeOrigin => BeforeOrigin
    AfterMaxDate => AfterMaxDate
    NoJumpsRemaining => NoJumpsRemaining
    NegativeDuration => NegativeDuration
  }
}

///|
fn timestamp(text : String) -> @engine.GameTime raise CodecError {
  guard @engine.GameTime::parse(text) is Some(t) else {
    raise Invalid(CorruptedSave("invalid simulation timestamp"))
  }
  t
}

///|
fn unpack_clock(c : Clock) -> @engine.ClockStatus raise CodecError {
  {
    story_id: c.story_id,
    rules_version: c.rules_version,
    origin: timestamp(c.origin),
    current_time: timestamp(c.current_time),
    carry_seconds: c.carry_seconds,
    jumps_used: c.jumps_used,
    max_jumps: c.max_jumps,
    active_action_count: c.active_action_count,
    memory_count: c.memory_count,
    history_epoch: c.history_epoch,
  }
}

///|
fn[V, T, A, M] unpack(
  doc : Document,
  decode_view : (Json) -> Result[V, @engine.EngineError],
  decode_move : (Json) -> Result[T, @engine.EngineError],
  decode_action : (Json) -> Result[A, @engine.EngineError],
  decode_memory : (Json) -> Result[M, @engine.EngineError],
  max_chars : Int32,
) -> @sim.Progress[V, T, A, M] raise CodecError {
  doc.check()
  let save = fn(raw : String) -> @engine.SaveData[A, M] raise CodecError {
    checked(
      @saves.decode_with(
        raw,
        decode_action~,
        decode_memory~,
        limits=save_limits(max_chars),
      ),
    )
  }
  let step = fn(s : Step) -> @engine.PlanStep[T] raise CodecError {
    match s {
      Act(payload) => Act(checked(decode_move(payload)))
      WaitMinutes(n) => WaitMinutes(n)
      WaitSeconds(n) => WaitSeconds(n)
      JumpToTime(at) => JumpToTime(timestamp(at))
      JumpToDate(date) => {
        guard @engine.CalendarDate::parse(date) is Some(d) else {
          raise Invalid(CorruptedSave("invalid simulation jump date"))
        }
        JumpToDate(d)
      }
    }
  }
  {
    version: doc.version,
    profile: doc.profile,
    order: doc.order,
    history: doc.history,
    max_depth: doc.max_depth,
    max_steps: doc.max_steps,
    status: doc.status,
    attempted: doc.attempted,
    rejected: doc.rejected,
    last_rejection: doc.last_rejection.map(unpack_rejection),
    nodes: doc.nodes.map(n => @sim.SavedNode::{
      parent: n.parent,
      depth: n.depth,
      clock: unpack_clock(n.clock),
      step: n.step.map(step),
      status: n.status,
      view: n.view.get(0).map(v => checked(decode_view(v))),
    }),
    seen: doc.seen,
    ranking: doc.ranking,
    frontier: doc.frontier.map(f => @sim.SavedFrontier::{
      id: f.id,
      moves: f.moves.map(step),
      save: save(f.save),
    }),
    arrivals: doc.arrivals.map(a => @sim.SavedArrival::{
      serial: a.serial,
      parent: a.parent,
      step: step(a.step),
      save: save(a.save),
    }),
    anchors: doc.anchors.map(a => @sim.SavedAnchor::{
      id: a.id,
      save: save(a.save),
    }),
  }
}

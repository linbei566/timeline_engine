///|
let size_error : @engine.EngineError = CorruptedSave(
  "simulation JSON exceeds maximum allowed size",
)

///|
/// Encode a simulation checkpoint. max_chars counts UTF-16 code units.
/// [] marks an evicted view and [null] retains an actual null view.
pub fn[V : ToJson, T : ToJson, A : ToJson, M : ToJson] encode(
  p : @sim.Progress[V, T, A, M],
  max_chars~ : Int32 = 134217728,
) -> Result[String, @engine.EngineError] {
  encode_with(
    p,
    encode_view=@json.to_json,
    encode_move=@json.to_json,
    encode_action=@json.to_json,
    encode_memory=@json.to_json,
    max_chars~,
  )
}

///|
/// Supply pure, finite JSON encoders for retained views, moves (the payload
/// of Act), and engine save records. No callbacks enter the document.
pub fn[V, T, A, M] encode_with(
  p : @sim.Progress[V, T, A, M],
  encode_view~ : (V) -> Json,
  encode_move~ : (T) -> Json,
  encode_action~ : (A) -> Json,
  encode_memory~ : (M) -> Json,
  max_chars~ : Int32 = 134217728,
) -> Result[String, @engine.EngineError] {
  if max_chars <= 0 {
    return Err(size_error)
  }
  let doc = pack(
    p, encode_view, encode_move, encode_action, encode_memory, max_chars,
  ) catch {
    Invalid(error) => return Err(error)
  }
  let value = @json.to_json(doc)
  if !@wire.valid_tree(value, 128) {
    return Err(
      CorruptedSave("invalid simulation JSON data or nesting exceeds 128"),
    )
  }
  let text = value.stringify()
  if text.length() > max_chars {
    return Err(size_error)
  }
  Ok(text)
}

///|
fn pack_rejection(error : @engine.EngineError) -> Rejection raise CodecError {
  match error {
    ActionRejected(s) => ActionRejected(s)
    ArrivalBlocked(s) => ArrivalBlocked(s)
    SameDayRejected => SameDayRejected
    BeforeOrigin => BeforeOrigin
    AfterMaxDate => AfterMaxDate
    NoJumpsRemaining => NoJumpsRemaining
    NegativeDuration => NegativeDuration
    _ => raise Invalid(CorruptedSave("not a recoverable simulation rejection"))
  }
}

///|
fn pack_clock(c : @engine.ClockStatus) -> Clock {
  {
    story_id: c.story_id,
    rules_version: c.rules_version,
    origin: c.origin.format(),
    current_time: c.current_time.format(),
    carry_seconds: c.carry_seconds,
    jumps_used: c.jumps_used,
    max_jumps: c.max_jumps,
    active_action_count: c.active_action_count,
    memory_count: c.memory_count,
    history_epoch: c.history_epoch,
  }
}

///|
fn[V, T, A, M] pack(
  p : @sim.Progress[V, T, A, M],
  encode_view : (V) -> Json,
  encode_move : (T) -> Json,
  encode_action : (A) -> Json,
  encode_memory : (M) -> Json,
  max_chars : Int32,
) -> Document raise CodecError {
  check_version(p.version)
  let mut remaining = max_chars
  let save = fn(data : @engine.SaveData[A, M]) -> String raise CodecError {
    // Each record needs at least one code unit. Keep save header errors
    // ahead of the derived count limits, which only guard the text budget.
    if remaining == 0 ||
      data.active_actions.length() > remaining ||
      data.memories.length() > remaining {
      checked(@wire.check_header(data))
      raise Invalid(size_error)
    }
    let text = match
      @saves.encode_with(
        data,
        encode_action~,
        encode_memory~,
        limits=save_limits(remaining),
      ) {
      Ok(text) => text
      Err(error) if error == @wire.save_size_error => raise Invalid(size_error)
      Err(error) => raise Invalid(error)
    }
    remaining -= text.length()
    text
  }
  let step = fn(s : @engine.PlanStep[T]) -> Step {
    match s {
      Act(payload) => Act(encode_move(payload))
      WaitMinutes(n) => WaitMinutes(n)
      WaitSeconds(n) => WaitSeconds(n)
      JumpToTime(at) => JumpToTime(at.format())
      JumpToDate(date) => JumpToDate(date.format())
    }
  }
  let doc : Document = {
    version: p.version,
    profile: p.profile,
    order: p.order,
    history: p.history,
    max_depth: p.max_depth,
    max_steps: p.max_steps,
    status: p.status,
    attempted: p.attempted,
    rejected: p.rejected,
    last_rejection: p.last_rejection.map(pack_rejection),
    nodes: p.nodes.map(n => Node::{
      parent: n.parent,
      depth: n.depth,
      clock: pack_clock(n.clock),
      step: n.step.map(step),
      status: n.status,
      view: match n.view {
        Some(v) => [encode_view(v)]
        None => []
      },
    }),
    seen: p.seen,
    ranking: p.ranking,
    frontier: p.frontier.map(f => Frontier::{
      id: f.id,
      moves: f.moves.map(step),
      save: save(f.save),
    }),
    arrivals: p.arrivals.map(a => Arrival::{
      serial: a.serial,
      parent: a.parent,
      step: step(a.step),
      save: save(a.save),
    }),
    anchors: p.anchors.map(a => Anchor::{ id: a.id, save: save(a.save), }),
  }
  doc.check()
  doc
}

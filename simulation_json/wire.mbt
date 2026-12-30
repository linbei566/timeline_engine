///|
/// V1 stores each engine save as a complete save_json document. This lets
/// its own parser validate even duplicate keys and custom payloads unchanged.
/// Ranking scores use MoonBit's decimal string encoding for signed Int64.
#derive(ToJson, FromJson)
priv struct Document {
  version : Int32
  profile : String
  order : @sim.Order
  history : @sim.History
  max_depth : Int32
  max_steps : Int32
  status : @sim.Status
  attempted : Int32
  rejected : Int32
  last_rejection : Rejection?
  nodes : Array[Node]
  seen : Map[String, Int32]?
  ranking : @sim.SavedRanking?
  frontier : Array[Frontier]
  arrivals : Array[Arrival]
  anchors : Array[Anchor]
}

///|
#derive(ToJson, FromJson)
priv struct Node {
  parent : Int32?
  depth : Int32
  clock : Clock
  step : Step?
  status : @sim.NodeStatus
  // [] means evicted. [null] means retained, with a null-valued payload.
  view : Array[Json]
}

///|
#derive(ToJson, FromJson)
priv struct Frontier {
  id : Int32
  moves : Array[Step]
  save : String
}

///|
#derive(ToJson, FromJson)
priv struct Arrival {
  serial : Int32
  parent : Int32
  step : Step
  save : String
}

///|
#derive(ToJson, FromJson)
priv struct Anchor {
  id : Int32
  save : String
}

///|
#derive(ToJson, FromJson)
priv struct Clock {
  story_id : String
  rules_version : String
  origin : String
  current_time : String
  carry_seconds : Int32
  jumps_used : Int32
  max_jumps : Int32?
  active_action_count : Int32
  memory_count : Int32
  history_epoch : Int32
}

///|
#derive(ToJson, FromJson)
priv enum Step {
  Act(Json)
  WaitMinutes(Int32)
  WaitSeconds(Int32)
  JumpToTime(String)
  JumpToDate(String)
}

///|
#derive(ToJson, FromJson)
priv enum Rejection {
  ActionRejected(String)
  ArrivalBlocked(String)
  SameDayRejected
  BeforeOrigin
  AfterMaxDate
  NoJumpsRemaining
  NegativeDuration
}

///|
priv suberror CodecError {
  Invalid(@engine.EngineError)
}

///|
fn[T] checked(result : Result[T, @engine.EngineError]) -> T raise CodecError {
  match result {
    Ok(value) => value
    Err(error) => raise Invalid(error)
  }
}

///|
/// The outer text budget also bounds the number of records in any one
/// engine save, without imposing the browser demos' 4096-record limit.
fn save_limits(max_chars : Int32) -> @saves.Limits {
  { max_chars, max_actions: max_chars, max_memories: max_chars, }
}

///|
fn check_version(version : Int32) -> Unit raise CodecError {
  if version != @sim.progress_version {
    raise Invalid(
      SaveVersionMismatch("unsupported simulation progress version \{version}"),
    )
  }
}

///|
/// Only check the representation and elementary ranges here. The traversal
/// owns graph invariants, policy, and whether a particular session can load.
fn Document::check(self : Document) -> Unit raise CodecError {
  if self.max_depth < 0 ||
    self.max_steps < 0 ||
    self.attempted < 0 ||
    self.rejected < 0 {
    raise Invalid(CorruptedSave("negative simulation limit or counter"))
  }
  for n in self.nodes {
    let c = n.clock
    if n.view.length() > 1 ||
      n.depth < 0 ||
      (n.parent is Some(p) && p < 0) ||
      (n.status is Merged(id) && id < 0) {
      raise Invalid(CorruptedSave("invalid simulation node"))
    }
    ignore(
      checked(
        @wire.check_counters(c.carry_seconds, 1, c.jumps_used, c.max_jumps),
      ),
    )
    if c.active_action_count < 0 || c.memory_count < 0 || c.history_epoch < 0 {
      raise Invalid(CorruptedSave("invalid simulation clock counters"))
    }
  }
  if self.seen is Some(seen) {
    for _, id in seen {
      if id < 0 {
        raise Invalid(CorruptedSave("negative state-key index"))
      }
    }
  }
  if self.ranking is Some(r) && (r.limit < 0 || r.scores.any(s => s.id < 0)) {
    raise Invalid(CorruptedSave("negative ranking limit or node index"))
  }
  if self.frontier.any(f => f.id < 0) ||
    self.arrivals.any(a => a.serial < 0 || a.parent < 0) ||
    self.anchors.any(a => a.id < 0) {
    raise Invalid(CorruptedSave("negative simulation branch index"))
  }
}

///|
/// An action or a read-only observation. Waits and jumps stay ordinary PlanSteps.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Move[A, O] {
  Do(A)
  Observe(O)
}

///|
/// The current world and the character's memories, including facts that
/// survived a rewind. Never includes the host's cross-save guide.
#derive(Eq, Debug, ToJson, FromJson)
pub struct Knowledge[W, M] {
  world : W
  memories : Array[M]
}

///|
/// Construct a view for a custom decoder or a standalone decision test.
/// The memory array is always detached. Supply clone hooks when the world
/// or individual entries are mutable and shared with another owner.
pub fn[W, M] Knowledge::new(
  world : W,
  memories : Array[M],
  clone_world~ : ((W) -> W)? = None,
  clone_memory~ : ((M) -> M)? = None,
) -> Knowledge[W, M] {
  {
    world: copy_world(clone_world, world),
    memories: match clone_memory {
      Some(f) => memories.map(f)
      None => memories.copy()
    },
  }
}

///|
fn[W, A, E, M, O] knowledge(
  branch : @engine.TimelineEngine[W, A, E, M, O],
) -> Knowledge[W, M] {
  { world: branch.world_snapshot(), memories: branch.memories_snapshot(), }
}

///|
fn[A, O] copy_payload(
  value : Move[A, O],
  clone_action : ((A) -> A)?,
  clone_observation : ((O) -> O)?,
) -> Move[A, O] {
  match value {
    Do(a) => Do(copy_world(clone_action, a))
    Observe(o) => Observe(copy_world(clone_observation, o))
  }
}

///|
fn[A, O] clone_move(
  step : @engine.PlanStep[Move[A, O]],
  clone_action : ((A) -> A)?,
  clone_observation : ((O) -> O)?,
) -> @engine.PlanStep[Move[A, O]] {
  match step {
    Act(m) => Act(copy_payload(m, clone_action, clone_observation))
    _ => step
  }
}

///|
fn is_rejection(error : @engine.EngineError) -> Bool {
  match error {
    ActionRejected(_)
    | ArrivalBlocked(_)
    | SameDayRejected
    | BeforeOrigin
    | AfterMaxDate
    | NoJumpsRemaining
    | NegativeDuration => true
    _ => false
  }
}

///|
/// A single live operation. Observations spend an edge but never create
/// an action record. The engine owns the time, memory and quota rules.
fn[T, W, A : Eq, E, M : Eq, O] apply_operation(
  branch : @engine.TimelineEngine[W, A, E, M, O],
  step : @engine.PlanStep[T],
  interpret : (T) -> Move[A, O],
) -> Result[Unit, @engine.EngineError] {
  let result = match step {
    Act(value) =>
      match interpret(value) {
        Do(a) => branch.act(a)
        Observe(o) =>
          return match branch.observe(o) {
            Ok(_) => Ok(())
            Err(error) => Err(error)
          }
      }
    WaitMinutes(n) => branch.advance_minutes(n)
    WaitSeconds(n) => branch.advance_seconds(n)
    JumpToTime(t) => branch.jump_to_time(t)
    JumpToDate(d) => branch.jump_to_date(d)
  }
  match result {
    Ok(_) => Ok(())
    Err(error) => Err(error)
  }
}

///|
fn[W, A : Eq, E, M : Eq, O] apply_informed(
  branch : @engine.TimelineEngine[W, A, E, M, O],
  step : @engine.PlanStep[Move[A, O]],
) -> Result[Unit, @engine.EngineError] {
  apply_operation(branch, step, m => m)
}

///|
/// Replay a complete informed witness on one isolated fork. Supply a deep
/// copy for mutable observations if the host can mutate them on receipt.
pub fn[W, A : Eq, E, M : Eq, O] try_informed(
  source : @engine.TimelineEngine[W, A, E, M, O],
  steps : Array[@engine.PlanStep[Move[A, O]]],
  clones~ : CloneHooks[W, A, M, O] = CloneHooks::new(),
  clone_observation~ : ((O) -> O)? = clones.observation,
) -> Result[@engine.TimelineEngine[W, A, E, M, O], @engine.EngineError] {
  let branch = match source.fork() {
    Ok(child) => child
    Err(error) => return Err(error)
  }
  for step in steps {
    if apply_informed(
        branch,
        clone_move(step, clones.action, clone_observation),
      )
      is Err(error) {
      return Err(error)
    }
  }
  Ok(branch)
}

///|
/// Explore observations, actions, waits and jumps together. The callback,
/// scorer and key can see actual memories. Include all relevant facts in
/// the key, or omit it. ByTime rejects backwards arrivals as in start().
/// Supply deep clone hooks for mutable values in addition to engine hooks.
pub fn[W, A, E, M, O] start_informed(
  source : @engine.TimelineEngine[W, A, E, M, O],
  decide : (@engine.ClockStatus, Knowledge[W, M]) -> Decision[Move[A, O]],
  max_depth~ : Int32,
  max_steps~ : Int32,
  order~ : Order = ByDepth,
  ranking~ : Ranking[Knowledge[W, M], Move[A, O]]? = None,
  history~ : History = Full,
  state_key~ : ((@engine.ClockStatus, Knowledge[W, M]) -> String)? = None,
  clones~ : CloneHooks[W, A, M, O] = CloneHooks::new(),
  clone_world~ : ((W) -> W)? = clones.world,
  clone_action~ : ((A) -> A)? = clones.action,
  clone_memory~ : ((M) -> M)? = clones.memory,
  clone_observation~ : ((O) -> O)? = clones.observation,
) -> Result[InformedSimulation[W, A, E, M, O], @engine.EngineError] {
  new_informed(
    decide,
    max_depth~,
    max_steps~,
    order~,
    ranking~,
    history~,
    state_key~,
    clone_world~,
    clone_action~,
    clone_memory~,
    clone_observation~,
  ).begin(source)
}

///|
fn[W, A, E, M, O] new_informed(
  decide : (@engine.ClockStatus, Knowledge[W, M]) -> Decision[Move[A, O]],
  max_depth~ : Int32,
  max_steps~ : Int32,
  order~ : Order,
  ranking~ : Ranking[Knowledge[W, M], Move[A, O]]?,
  history~ : History,
  state_key~ : ((@engine.ClockStatus, Knowledge[W, M]) -> String)?,
  clone_world~ : ((W) -> W)?,
  clone_action~ : ((A) -> A)?,
  clone_memory~ : ((M) -> M)?,
  clone_observation~ : ((O) -> O)?,
) -> InformedSimulation[W, A, E, M, O] {
  let copy = fn(k : Knowledge[W, M]) -> Knowledge[W, M] {
    Knowledge::new(k.world, k.memories, clone_world~, clone_memory~)
  }
  let copy_input = if clone_action is None && clone_observation is None {
    None
  } else {
    Some(fn(m) { copy_payload(m, clone_action, clone_observation) })
  }
  // An observer can edit its argument. Keep the captured witness separate.
  let interpret = fn(m : Move[A, O]) {
    match (m, clone_observation) {
      (Observe(o), Some(f)) => Move::Observe(f(o))
      _ => m
    }
  }
  new_traversal(
    decide,
    knowledge,
    interpret,
    max_depth~,
    max_steps~,
    order~,
    ranking~,
    history~,
    state_key~,
    clone_world=Some(copy),
    clone_action=copy_input,
  )
}

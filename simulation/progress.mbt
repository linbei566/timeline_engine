///|
/// Opaque callbacks and acceleration caches never enter a checkpoint.
/// The array offset is the stable ID. Only retained snapshots have a view.
#derive(Eq, Debug)
pub(all) struct SavedNode[V, T] {
  parent : Int32?
  depth : Int32
  clock : @engine.ClockStatus
  step : @engine.PlanStep[T]?
  status : NodeStatus
  view : V?
}

///|
#derive(Eq, Debug)
pub(all) struct SavedFrontier[T, A, M] {
  id : Int32
  moves : Array[@engine.PlanStep[T]]
  save : @engine.SaveData[A, M]
}

///|
#derive(Eq, Debug)
pub(all) struct SavedArrival[T, A, M] {
  serial : Int32
  parent : Int32
  step : @engine.PlanStep[T]
  save : @engine.SaveData[A, M]
}

///|
#derive(Eq, Debug)
pub(all) struct SavedAnchor[A, M] {
  id : Int32
  save : @engine.SaveData[A, M]
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct SavedScore {
  id : Int32
  goal : Bool
  score : Int64
}

///|
#derive(Eq, Debug, ToJson, FromJson)
pub(all) struct SavedRanking {
  objective : Objective
  limit : Int32
  scores : Array[SavedScore]
}

///|
/// A portable tree and its exact continuation at a layer boundary.
/// Profile identifies the host's choices, pruning, scoring and payload codecs.
#derive(Eq, Debug)
pub(all) struct Progress[V, T, A, M] {
  version : Int32
  profile : String
  order : Order
  history : History
  max_depth : Int32
  max_steps : Int32
  status : Status
  attempted : Int32
  rejected : Int32
  last_rejection : @engine.EngineError?
  nodes : Array[SavedNode[V, T]]
  seen : Map[String, Int32]?
  ranking : SavedRanking?
  frontier : Array[SavedFrontier[T, A, M]]
  arrivals : Array[SavedArrival[T, A, M]]
  anchors : Array[SavedAnchor[A, M]]
}

///|
/// Format of the separate search checkpoint. Engine saves keep their own version.
pub let progress_version : Int32 = 1

///|
fn[V, T] Leaders::saved(self : Leaders[V, T]) -> SavedRanking? {
  guard self is Enabled(config, heap, _) else { return None }
  let scores = heap
    .to_array()
    .map(fn(r) {
      SavedScore::{
        id: r.id,
        goal: !r.fallback,
        score: config.objective.rank_key(r.key),
      }
    })
  scores.rev_in_place()
  Some({ objective: config.objective, limit: config.limit, scores, })
}

///|
/// Export the discovered tree, captured moves and live sessions. Save before
/// reaching a hard limit if more work may be needed. Failed searches cannot
/// be resumed. Callbacks and the acceleration cache stay in the host process.
pub fn[V, T, W, A, E, M, O] Traversal::checkpoint(
  self : Traversal[V, T, W, A, E, M, O],
  profile : String,
) -> Result[Progress[V, T, A, M], @engine.EngineError] {
  if self.failure is Some(e) {
    return Err(e)
  }
  if profile == "" {
    return Err(SaveVersionMismatch("missing simulation profile"))
  }
  let copy = fn(step) { copy_move(self.clone_action, step) }
  let nodes = self.nodes.map(fn(n) {
    SavedNode::{
      parent: n.parent,
      depth: n.depth,
      clock: n.clock,
      step: n.step.map(copy),
      status: n.status,
      view: n.world.map(v => copy_world(self.clone_world, v)),
    }
  })
  let frontier = self.frontier.map(fn(item) {
    SavedFrontier::{
      id: item.id,
      moves: item.moves.map(copy),
      save: item.branch.save(),
    }
  })
  let arrivals = self.arrivals
    .to_array()
    .map(fn(item) {
      SavedArrival::{
        parent: item.parent,
        serial: item.serial,
        step: copy(item.step),
        save: item.branch.save(),
      }
    })
  let anchors = []
  for id, anchor in self.anchors {
    anchors.push(SavedAnchor::{ id, save: anchor.branch.save(), })
  }
  Ok({
    version: progress_version,
    profile,
    order: self.order,
    history: self.history,
    max_steps: self.max_steps.max(0),
    max_depth: self.max_depth.max(0),
    status: self.status,
    attempted: self.attempted,
    rejected: self.rejected,
    last_rejection: self.last_rejection,
    nodes,
    seen: if self.state_key is None {
      None
    } else {
      Some(self.seen.copy())
    },
    ranking: self.leaders.saved(),
    frontier,
    arrivals,
    anchors,
  })
}

///|
/// Restore from a trusted checkpoint. The loader must construct a fresh engine
/// per call with the original rules, schedules and clone hooks. Bump profile
/// whenever a decision, key, score or payload contract changes. Limits are
/// absolute and may grow while the search is live, before choices are discarded.
pub fn[W, A : Eq, E, M : Eq, O] resume_search(
  p : Progress[W, A, A, M],
  load : (@engine.SaveData[A, M]) -> Result[
    @engine.TimelineEngine[W, A, E, M, O],
    @engine.EngineError,
  ],
  decide : (@engine.ClockStatus, W) -> Decision[A],
  profile~ : String,
  max_depth~ : Int32 = p.max_depth,
  max_steps~ : Int32 = p.max_steps,
  ranking~ : Ranking[W, A]? = None,
  state_key~ : ((@engine.ClockStatus, W) -> String)? = None,
  clones~ : CloneHooks[W, A, M, O] = CloneHooks::new(),
  clone_world~ : ((W) -> W)? = clones.world,
  clone_action~ : ((A) -> A)? = clones.action,
) -> Result[Simulation[W, A, E, M, O], @engine.EngineError] {
  new_traversal(
    decide,
    branch => branch.world_snapshot(),
    a => Do(a),
    max_depth~,
    max_steps~,
    order=p.order,
    history=p.history,
    ranking~,
    state_key~,
    clone_world~,
    clone_action~,
  ).restore(p, load, profile)
}

///|
/// Resume a search with observations and concrete memories. Old host
/// decisions and scores are not recomputed. See resume_search for the loader contract.
pub fn[W, A : Eq, E, M : Eq, O] resume_informed(
  p : Progress[Knowledge[W, M], Move[A, O], A, M],
  load : (@engine.SaveData[A, M]) -> Result[
    @engine.TimelineEngine[W, A, E, M, O],
    @engine.EngineError,
  ],
  decide : (@engine.ClockStatus, Knowledge[W, M]) -> Decision[Move[A, O]],
  profile~ : String,
  max_depth~ : Int32 = p.max_depth,
  max_steps~ : Int32 = p.max_steps,
  ranking~ : Ranking[Knowledge[W, M], Move[A, O]]? = None,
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
    order=p.order,
    history=p.history,
    ranking~,
    state_key~,
    clone_world~,
    clone_action~,
    clone_memory~,
    clone_observation~,
  ).restore(p, load, profile)
}

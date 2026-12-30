///|
/// A host can label any result, including a loss. Options([]) is shorthand
/// for Terminal("dead-end"). Option order breaks ties within a depth.
#derive(Eq, Debug)
pub(all) enum Decision[A] {
  Options(Array[@engine.PlanStep[A]])
  Terminal(String)
}

///|
/// A merged node keeps its own parent and step. Its target is an earlier
/// representative with the same key and no more steps. Cut means incomplete.
#derive(Eq, Debug)
pub(all) enum NodeStatus {
  Live
  Expanded
  Terminal(String)
  Merged(Int32)
  Cut
}

///|
/// Snapshots have stable, zero-based discovery IDs. Only the root lacks a
/// parent and step. Inspect a node again after stepping for its latest status.
#derive(Eq, Debug)
pub struct Node[W, A] {
  id : Int32
  parent : Int32?
  depth : Int32
  world : W
  clock : @engine.ClockStatus
  step : @engine.PlanStep[A]?
  status : NodeStatus
}

///|
/// Exhausted covers only moves supplied by the host, modulo its state key.
/// A limit or a failure leaves some candidates unexplored.
#derive(Eq, Debug)
pub(all) enum Status {
  Running
  Exhausted
  DepthLimit
  StepLimit
  Failed
}

///|
/// Depth is the deepest admitted node. Each attempt costs one step, even
/// when rejected or merged. Live counts ready nodes and moves in flight.
#derive(Eq, Debug)
pub struct Summary {
  status : Status
  depth : Int32
  attempted : Int32
  rejected : Int32
  merged : Int32
  terminals : Int32
  nodes : Int32
  live : Int32
  last_rejection : @engine.EngineError?
}

///|
priv struct Pending[W, A, E, M, O] {
  id : Int32
  branch : @engine.TimelineEngine[W, A, E, M, O]
  moves : Array[@engine.PlanStep[A]]
}

///|
/// The ready frontier is separate from successful moves still in transit.
struct Simulation[W, A, E, M, O] {
  decide : (@engine.ClockStatus, W) -> Decision[A]
  state_key : ((@engine.ClockStatus, W) -> String)?
  clone_world : ((W) -> W)?
  clone_action : ((A) -> A)?
  max_depth : Int32
  max_steps : Int32
  order : Order
  arrivals : @pq.PriorityQueue[Arrival[W, A, E, M, O]]
  leaders : Leaders[W, A]
  mut deepest : Int32
  mut truncated : Bool
  seen : Map[String, Int32]
  history : History
  anchors : Map[
    Int32,
    (Array[@engine.PlanStep[A]]) -> Result[W, @engine.EngineError],
  ]
  nodes : Array[Node[W?, A]]
  terminals : Array[Int32]
  mut frontier : Array[Pending[W, A, E, M, O]]
  mut status : Status
  mut attempted : Int32
  mut rejected : Int32
  mut merged : Int32
  mut last_rejection : @engine.EngineError?
  mut failure : @engine.EngineError?
}

///|
fn[W] copy_world(clone : ((W) -> W)?, world : W) -> W {
  match clone {
    Some(f) => f(world)
    None => world
  }
}

///|
fn[A] copy_move(
  clone : ((A) -> A)?,
  step : @engine.PlanStep[A],
) -> @engine.PlanStep[A] {
  match (clone, step) {
    (Some(f), Act(a)) => Act(f(a))
    _ => step
  }
}

///|
fn[W, A, E, M, O] Simulation::snapshot(
  self : Simulation[W, A, E, M, O],
  record : Node[W?, A],
  world : W,
) -> Node[W, A] {
  {
    id: record.id,
    parent: record.parent,
    depth: record.depth,
    clock: record.clock,
    status: record.status,
    world: copy_world(self.clone_world, world),
    step: if self.clone_action is None {
      record.step
    } else {
      record.step.map(m => copy_move(self.clone_action, m))
    },
  }
}

///|
/// O(1) counters without traversing the frontier or cloning a world.
pub fn[W, A, E, M, O] Simulation::summary(
  self : Simulation[W, A, E, M, O],
) -> Summary {
  {
    status: self.status,
    depth: self.deepest,
    attempted: self.attempted,
    rejected: self.rejected,
    merged: self.merged,
    terminals: self.terminals.length(),
    nodes: self.nodes.length(),
    live: self.frontier.length() + self.in_flight(),
    last_rejection: self.last_rejection,
  }
}

///|
/// Reconstruct the exact incoming moves in O(depth). A merged node follows
/// the path that reached it, not the path to its canonical representative.
pub fn[W, A, E, M, O] Simulation::path(
  self : Simulation[W, A, E, M, O],
  id : Int32,
) -> Array[@engine.PlanStep[A]]? {
  guard self.nodes.get(id) is Some(node) else { return None }
  let moves = Array(capacity=node.depth)
  let mut current = node
  while current.parent is Some(parent) {
    moves.push(copy_move(self.clone_action, current.step.unwrap()))
    current = self.nodes[parent]
  }
  moves.rev_in_place()
  Some(moves)
}

///|
/// Ready node IDs in expansion order. In-flight moves do not have IDs yet.
pub fn[W, A, E, M, O] Simulation::frontier_ids(
  self : Simulation[W, A, E, M, O],
) -> Array[Int32] {
  self.frontier.map(p => p.id)
}

///|
/// Canonical terminal IDs in discovery order, across all completed layers.
pub fn[W, A, E, M, O] Simulation::terminal_ids(
  self : Simulation[W, A, E, M, O],
) -> Array[Int32] {
  self.terminals.copy()
}

///|
/// Evaluate each newly discovered state once. The decision is captured now
/// so a subsequent layer never depends on the inspector's returned objects.
fn[W, A, E, M, O] Simulation::admit(
  self : Simulation[W, A, E, M, O],
  branch : @engine.TimelineEngine[W, A, E, M, O],
  parent : Int32?,
  step : @engine.PlanStep[A]?,
  output : Array[Node[W, A]]?,
) -> Unit {
  let id = self.nodes.length()
  let world = branch.world_snapshot()
  let clock = branch.clock_status()
  // Internal forks start fresh epochs, but an inspected witness corresponds
  // to a single fork of the source followed by all of its successful steps.
  let (depth, clock) = match parent {
    None => (0, clock)
    Some(p) => {
      let from = self.nodes[p]
      let rewound = if clock.current_time < from.clock.current_time {
        1
      } else {
        0
      }
      (
        from.depth + 1,
        { ..clock, history_epoch: from.clock.history_epoch + rewound, },
      )
    }
  }
  let previous = match self.state_key {
    None => None
    Some(key) => {
      let k = key(clock, copy_world(self.clone_world, world))
      // In time order, a later but shallower path can still have enough
      // depth budget to reach a goal that an earlier arrival missed.
      match self.seen.get(k) {
        Some(best) if self.nodes[best].depth <= depth => Some(best)
        _ => {
          self.seen[k] = id
          None
        }
      }
    }
  }
  let status : NodeStatus = match previous {
    Some(first) => {
      self.merged += 1
      Merged(first)
    }
    None =>
      match (self.decide)(clock, copy_world(self.clone_world, world)) {
        Terminal(label) => {
          self.terminals.push(id)
          Terminal(label)
        }
        Options(moves) =>
          if moves.is_empty() {
            self.terminals.push(id)
            Terminal("dead-end")
          } else if depth >= self.max_depth {
            self.truncated = true
            Cut
          } else {
            self.frontier.push({
              id,
              branch,
              moves: moves.map(m => copy_move(self.clone_action, m)),
            })
            Live
          }
      }
  }
  self.deepest = self.deepest.max(depth)
  // Compact histories only keep the root until its first expansion.
  let record : Node[W?, A] = {
    id,
    parent,
    depth,
    clock,
    step,
    status,
    world: if self.history == Full || id == 0 {
      Some(world)
    } else {
      None
    },
  }
  self.nodes.push(record)
  if output is Some(batch) {
    batch.push(self.snapshot(record, world))
  }
  if status is Terminal(_) && self.leaders.enabled() {
    self.leaders.consider(self.snapshot(record, world))
  }
}

///|
fn[W, A, E, M, O] Simulation::cut(
  self : Simulation[W, A, E, M, O],
  pending : Array[Pending[W, A, E, M, O]],
) -> Unit {
  for item in pending {
    let n = self.nodes[item.id]
    if n.status == Live {
      self.nodes[item.id] = { ..n, status: Cut, }
    }
  }
}

///|
/// Spending the final step on the final leaf still exhausts the search.
/// A budget matters only when it actually prevents further exploration.
fn[W, A, E, M, O] Simulation::finish_layer(
  self : Simulation[W, A, E, M, O],
) -> Unit {
  if self.status == Failed {
    self.arrivals.clear()
    self.cut(self.frontier)
    self.frontier = []
    return
  }
  if self.attempted >= self.max_steps && !self.frontier.is_empty() {
    self.truncated = true
    self.cut(self.frontier)
    self.frontier = []
  }
  // Already-paid moves still arrive even if no new move can be tried.
  if self.frontier.is_empty() && self.arrivals.is_empty() {
    self.status = if !self.truncated {
      Exhausted
    } else if self.attempted >= self.max_steps {
      StepLimit
    } else {
      DepthLimit
    }
  }
}

///|
/// Start an isolated simulation (breadth first by default). The root is
/// classified immediately at depth zero. Negative limits act like zero.
///
/// Supply pure, stationary callbacks. Without state_key, every path is
/// distinct. A key merges into an earlier arrival of equal or lower depth,
/// including the root and terminal nodes. Equal keys must imply equivalent
/// futures, or the first state must dominate later ones for the specific
/// objective. For example, the earliest arrival at a cell with the same
/// inventory may suffice if a gate can close but never reopen. Encode any
/// relevant clock, inventory, history or quota. Omit the key when uncertain.
///
/// W and A are immutable by default. For mutable values provide deep
/// clone_world and clone_action hooks here as well as the engine's clone
/// hooks. These isolate decisions, stored snapshots and returned witnesses.
pub fn[W, A, E, M, O] start(
  source : @engine.TimelineEngine[W, A, E, M, O],
  decide : (@engine.ClockStatus, W) -> Decision[A],
  max_depth~ : Int32,
  max_steps~ : Int32,
  order~ : Order = ByDepth,
  ranking~ : Ranking[W, A]? = None,
  history~ : History = Full,
  state_key~ : ((@engine.ClockStatus, W) -> String)? = None,
  clone_world~ : ((W) -> W)? = None,
  clone_action~ : ((A) -> A)? = None,
) -> Result[Simulation[W, A, E, M, O], @engine.EngineError] {
  let root = match source.fork() {
    Ok(branch) => branch
    Err(error) => return Err(error)
  }
  let sim : Simulation[W, A, E, M, O] = {
    decide,
    state_key,
    clone_world,
    clone_action,
    max_depth,
    max_steps,
    order,
    arrivals: @pq.PriorityQueue([]),
    leaders: Leaders::new(ranking),
    deepest: 0,
    truncated: false,
    seen: Map([]),
    history,
    anchors: Map([]),
    nodes: [],
    terminals: [],
    frontier: [],
    status: Running,
    attempted: 0,
    rejected: 0,
    merged: 0,
    last_rejection: None,
    failure: None,
  }
  sim.admit(root, None, None, None)
  sim.finish_layer()
  Ok(sim)
}

///|
/// Reuse the parent on its last step unless retained as a replay anchor.
/// A one-way corridor between anchors therefore needs no extra forks.
fn[W, A : Eq, E, M : Eq, O] advance(
  pending : Pending[W, A, E, M, O],
  index : Int32,
  anchored : Bool,
) -> Result[@engine.TimelineEngine[W, A, E, M, O], @engine.EngineError] {
  let step = pending.moves[index]
  if anchored || index + 1 < pending.moves.length() {
    return pending.branch.try_plan([step])
  }
  let branch = pending.branch
  let outcome = match step {
    Act(a) => branch.act(a)
    WaitMinutes(n) => branch.advance_minutes(n)
    WaitSeconds(n) => branch.advance_seconds(n)
    JumpToTime(t) => branch.jump_to_time(t)
    JumpToDate(d) => branch.jump_to_date(d)
  }
  match outcome {
    Ok(_) => Ok(branch)
    Err(error) => Err(error)
  }
}

///|
/// Expand the ready frontier. Return newly admitted nodes for one depth
/// or the next arrival time. Pause by retaining the simulation between
/// calls. The total step budget may truncate a layer. A completed simulation
/// returns Ok([]) on later calls. A fatal engine error stops exploration
/// and remains observable through Err. Ordinary rejections cost one attempt.
pub fn[W, A : Eq, E, M : Eq, O] Simulation::step(
  self : Simulation[W, A, E, M, O],
) -> Result[Array[Node[W, A]], @engine.EngineError] {
  let output = []
  if self.expand(Some(output)) is Err(error) {
    return Err(error)
  }
  // Reaching the total budget can turn freshly discovered Live nodes into
  // Cut nodes, even in a batch containing terminals.
  if self.attempted >= self.max_steps {
    for i, node in output {
      if node.status == Live && self.nodes[node.id].status == Cut {
        output[i] = { ..node, status: Cut, }
      }
    }
  }
  Ok(output)
}

///|
/// Finish without materializing batches of snapshots for the caller.
/// Use best(), ranked(), or terminal_ids() to inspect the results.
pub fn[W, A : Eq, E, M : Eq, O] Simulation::run(
  self : Simulation[W, A, E, M, O],
) -> Result[Summary, @engine.EngineError] {
  if self.failure is Some(error) {
    return Err(error)
  }
  while self.status == Running {
    if self.expand(None) is Err(error) {
      return Err(error)
    }
  }
  Ok(self.summary())
}

///|
fn[W, A : Eq, E, M : Eq, O] Simulation::expand(
  self : Simulation[W, A, E, M, O],
  output : Array[Node[W, A]]?,
) -> Result[Unit, @engine.EngineError] {
  if self.failure is Some(error) {
    return Err(error)
  }
  if self.status != Running {
    return Ok(())
  }
  let layer = self.frontier
  self.frontier = []
  for pending in layer {
    let count = pending.moves.length().min(self.max_steps - self.attempted)
    let anchored = count > 0 && self.anchor(pending)
    for i in 0..<count {
      self.attempted += 1
      match advance(pending, i, anchored) {
        Ok(branch) =>
          match self.order {
            ByDepth =>
              self.admit(
                branch,
                Some(pending.id),
                Some(pending.moves[i]),
                output,
              )
            ByTime => self.schedule(branch, pending.id, pending.moves[i])
          }
        Err(error) =>
          match error {
            ActionRejected(_)
            | ArrivalBlocked(_)
            | SameDayRejected
            | BeforeOrigin
            | AfterMaxDate
            | NoJumpsRemaining
            | NegativeDuration => {
              self.rejected += 1
              self.last_rejection = Some(error)
            }
            _ => {
              self.failure = Some(error)
              self.status = Failed
              self.cut(layer)
              self.finish_layer()
              return Err(error)
            }
          }
      }
    }
    if count < pending.moves.length() {
      self.truncated = true
      self.cut(layer)
      break
    }
    self.nodes[pending.id] = { ..self.nodes[pending.id], status: Expanded, }
  }
  if self.order == ByTime {
    self.settle(output)
  }
  self.finish_layer()
  Ok(())
}

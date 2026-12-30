///|
/// Full stores one world snapshot per node. PathsOnly keeps just the root
/// session for replay. Every(k) additionally retains expanded parents at
/// depths divisible by k. Nonpositive intervals behave like PathsOnly.
#derive(Eq, Debug)
pub(all) enum History {
  Full
  PathsOnly
  Every(Int32)
}

///|
/// Capture only the isolated branch, never the simulation or the choices.
/// Its children all fork, including the last. Keeping the replay operation
/// here lets node() remain usable without extra trait bounds.
fn[W, A : Eq, E, M : Eq, O] Simulation::anchor(
  self : Simulation[W, A, E, M, O],
  pending : Pending[W, A, E, M, O],
) -> Bool {
  if self.history == Full {
    return false
  }
  let id = pending.id
  let record = self.nodes[id]
  if id != 0 {
    guard self.history is Every(k) && k > 0 && record.depth % k == 0 else {
      return false
    }
  } else {
    self.nodes[0] = { ..record, world: None, }
  }
  let branch = pending.branch
  // Inspection forks from this frontier. No child inherits its old cache.
  branch.clear_checkpoints()
  self.anchors[id] = fn(steps) {
    if steps.is_empty() {
      return Ok(branch.world_snapshot())
    }
    match branch.try_plan(steps) {
      Ok(child) => Ok(child.world_snapshot())
      Err(error) => Err(error)
    }
  }
  true
}

///|
/// Number of direct historical snapshots or replay anchors. This excludes
/// the active frontier and in-flight moves. Anchors also hold engine history,
/// so this count is not a byte estimate.
pub fn[W, A, E, M, O] Simulation::retained_worlds(
  self : Simulation[W, A, E, M, O],
) -> Int32 {
  if self.history == Full {
    self.nodes.length()
  } else {
    self.anchors.length().max(1)
  }
}

///|
/// Inspect the world at a node. Unknown IDs return Ok(None). Compact modes
/// replay the suffix from the nearest anchor without rerunning decide,
/// state_key or score. Engine callbacks must be deterministic. An error
/// during inspection does not change the simulation's progress.
pub fn[W, A, E, M, O] Simulation::try_node(
  self : Simulation[W, A, E, M, O],
  id : Int32,
) -> Result[Node[W, A]?, @engine.EngineError] {
  guard self.nodes.get(id) is Some(node) else { return Ok(None) }
  if node.world is Some(world) {
    return Ok(Some(self.snapshot(node, world)))
  }
  let suffix = []
  let mut current = node
  while self.anchors.get(current.id) is None {
    suffix.push(copy_move(self.clone_action, current.step.unwrap()))
    current = self.nodes[current.parent.unwrap()]
  }
  suffix.rev_in_place()
  let restore = self.anchors[current.id]
  match restore(suffix) {
    Ok(world) => Ok(Some(self.snapshot(node, world)))
    Err(error) => Err(error)
  }
}

///|
/// O(1) lookup in Full mode plus clone hooks. Compact histories may replay
/// a suffix. For details of a replay failure use try_node instead.
pub fn[W, A, E, M, O] Simulation::node(
  self : Simulation[W, A, E, M, O],
  id : Int32,
) -> Node[W, A]? {
  match self.try_node(id) {
    Ok(node) => node
    Err(_) => None
  }
}

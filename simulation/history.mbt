///|
/// Full stores one world snapshot per node. PathsOnly keeps just the root
/// session for replay. Every(k) additionally retains expanded parents at
/// depths divisible by k. Nonpositive intervals behave like PathsOnly.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum History {
  Full
  PathsOnly
  Every(Int32)
}

///|
priv struct Anchor[V, T, W, A, E, M, O] {
  branch : @engine.TimelineEngine[W, A, E, M, O]
  replay : (Array[@engine.PlanStep[T]]) -> Result[V, @engine.EngineError]
}

///|
/// Capture only the isolated branch, never the simulation or the choices.
/// Its children all fork, including the last. Keeping the replay operation
/// here lets node() remain usable without extra trait bounds.
fn[V, T, W, A : Eq, E, M : Eq, O] Traversal::anchor(
  self : Traversal[V, T, W, A, E, M, O],
  pending : Pending[T, W, A, E, M, O],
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
  self.retain(id, pending.branch)
  true
}

///|
fn[V, T, W, A : Eq, E, M : Eq, O] Traversal::retain(
  self : Traversal[V, T, W, A, E, M, O],
  id : Int32,
  branch : @engine.TimelineEngine[W, A, E, M, O],
) -> Unit {
  // Inspection forks from this frontier. No child inherits its old cache.
  branch.clear_checkpoints()
  let project = self.project
  let interpret = self.interpret
  self.anchors[id] = {
    branch,
    replay: fn(steps) {
      if steps.is_empty() {
        return Ok(project(branch))
      }
      let child = match branch.fork() {
        Ok(c) => c
        Err(error) => return Err(error)
      }
      for step in steps {
        if apply_operation(child, step, interpret) is Err(error) {
          return Err(error)
        }
      }
      Ok(project(child))
    },
  }
}

///|
/// Number of direct historical snapshots or replay anchors. This excludes
/// the active frontier and in-flight moves. Anchors also hold engine history,
/// so this count is not a byte estimate.
pub fn[V, T, W, A, E, M, O] Traversal::retained_worlds(
  self : Traversal[V, T, W, A, E, M, O],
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
pub fn[V, T, W, A, E, M, O] Traversal::try_node(
  self : Traversal[V, T, W, A, E, M, O],
  id : Int32,
) -> Result[Node[V, T]?, @engine.EngineError] {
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
  let restore = self.anchors[current.id].replay
  match restore(suffix) {
    Ok(world) => Ok(Some(self.snapshot(node, world)))
    Err(error) => Err(error)
  }
}

///|
/// O(1) lookup in Full mode plus clone hooks. Compact histories may replay
/// a suffix. For details of a replay failure use try_node instead.
pub fn[V, T, W, A, E, M, O] Traversal::node(
  self : Traversal[V, T, W, A, E, M, O],
  id : Int32,
) -> Node[V, T]? {
  match self.try_node(id) {
    Ok(node) => node
    Err(_) => None
  }
}

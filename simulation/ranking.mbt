///|
/// Whether lower or higher scores are preferable within each outcome class.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Objective {
  Minimize
  Maximize
}

///|
/// Every goal outranks every fallback. Ignored outcomes do not occupy a slot.
#derive(Eq, Debug)
pub(all) enum Merit {
  Goal(Int64)
  Fallback(Int64)
  Ignore
}

///|
/// Retain up to `limit` terminal outcomes. A nonpositive limit disables scoring.
/// The pure callback receives each admitted terminal once, including a terminal
/// root. Merged nodes are not scored. A later, shallower arrival admitted
/// separately in ByTime order can earn its own place. Only the additional
/// ranking records are bounded. The simulation still stores discovered nodes.
pub(all) struct Ranking[W, A] {
  score : (Node[W, A]) -> Merit
  objective : Objective
  limit : Int32
}

///|
/// A replayable witness. Only an Exhausted search sets `complete` at the
/// time of this read, within the host's choices and state-key pruning.
/// Results are provisional while running, after a limit or on failure.
#derive(Eq, Debug)
pub struct RankedPlan[A] {
  id : Int32
  score : Int64
  goal : Bool
  steps : Array[@engine.PlanStep[A]]
  complete : Bool
}

///|
/// Field order defines the lexicographic rank, best first. The maximum
/// element is the worst retained candidate, ready to evict in a max-heap.
#derive(Eq, Compare)
priv struct RankEntry {
  fallback : Bool
  key : Int64
  depth : Int32
  id : Int32
}

///|
/// Complement reverses the full signed range, including Int64.MIN_VALUE.
/// The same operation recovers the original score for display.
fn Objective::rank_key(self : Objective, value : Int64) -> Int64 {
  match self {
    Minimize => value
    Maximize => value.lnot()
  }
}

///|
priv enum Leaders[W, A] {
  Disabled
  Enabled(Ranking[W, A], @pq.PriorityQueue[RankEntry], Ref[RankEntry?])
}

///|
fn[W, A] Leaders::new(ranking : Ranking[W, A]?) -> Leaders[W, A] {
  match ranking {
    Some(config) if config.limit > 0 =>
      Enabled(config, @pq.PriorityQueue([]), Ref(None))
    _ => Disabled
  }
}

///|
fn[W, A] Leaders::enabled(self : Leaders[W, A]) -> Bool {
  self is Enabled(_, _, _)
}

///|
/// One bounded heap and a pointer to its best entry. No worlds or paths
/// are retained by the ranking, even if a large limit was requested.
fn[W, A] Leaders::consider(self : Leaders[W, A], node : Node[W, A]) -> Unit {
  guard self is Enabled(config, heap, first) else { return }
  let (fallback, score) = match (config.score)(node) {
    Goal(value) => (false, value)
    Fallback(value) => (true, value)
    Ignore => return
  }
  let entry : RankEntry = {
    fallback,
    key: config.objective.rank_key(score),
    depth: node.depth,
    id: node.id,
  }
  if heap.length() == config.limit {
    if entry >= heap.peek().unwrap() {
      return
    }
    ignore(heap.pop())
  }
  heap.push(entry)
  if first.val is None || entry < first.val.unwrap() {
    first.val = Some(entry)
  }
}

///|
fn[V, T, W, A, E, M, O] Traversal::ranked_plan(
  self : Traversal[V, T, W, A, E, M, O],
  objective : Objective,
  entry : RankEntry,
) -> RankedPlan[T] {
  {
    id: entry.id,
    score: objective.rank_key(entry.key),
    goal: !entry.fallback,
    steps: self.path(entry.id).unwrap(),
    complete: self.status == Exhausted,
  }
}

///|
/// Best outcome so far, or None when there are no scored candidates. Ties
/// favor shorter paths, then earlier discovery. Lookup takes O(1) before
/// reconstructing this path and applying any action clone hook.
pub fn[V, T, W, A, E, M, O] Traversal::best(
  self : Traversal[V, T, W, A, E, M, O],
) -> RankedPlan[T]? {
  guard self.leaders is Enabled(config, _, first) else { return None }
  first.val.map(entry => self.ranked_plan(config.objective, entry))
}

///|
/// Return the retained outcomes best first. Each call sorts a snapshot of
/// the k retained entries in O(k log k), then reconstructs fresh paths
/// without rerunning the scorer.
pub fn[V, T, W, A, E, M, O] Traversal::ranked(
  self : Traversal[V, T, W, A, E, M, O],
) -> Array[RankedPlan[T]] {
  guard self.leaders is Enabled(config, heap, _) else { return [] }
  let entries = heap.to_array()
  entries.rev_in_place()
  entries.map(entry => self.ranked_plan(config.objective, entry))
}

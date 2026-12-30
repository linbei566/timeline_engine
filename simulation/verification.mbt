///|
/// Reachable carries the first terminal's ID. Use traversal.path(id) for
/// a replayable witness, including on partial or failed searches.
#derive(Eq, Debug)
pub(all) enum Reachability {
  Reachable(Int32)
  Unreachable
  Unknown
}

///|
#derive(Eq, Debug)
pub struct EndingResult {
  label : String
  status : Reachability
}

///|
/// Invariant predicates must hold; MissedWindow predicates signal a problem
/// when true. Both inspect every admitted node, including merges and cuts.
pub(all) enum StoryCheck[V, T] {
  Invariant(String, (Node[V, T]) -> Bool)
  MissedWindow(String, (Node[V, T]) -> Bool)
}

///|
/// One entry per failing check, with the first witness and total failures.
#derive(Eq, Debug, ToJson)
pub struct Violation {
  name : String
  id : Int32
  count : Int32
  missed_window : Bool
}

///|
/// A cyclic strongly connected component with no outgoing transition.
/// Members are representative IDs. The witness is an actual merged node
/// whose parent and target lie in this component. cycle lists incoming
/// edge IDs for one full round trip, starting with that same witness.
#derive(Eq, Debug, ToJson)
pub struct ClosedLoop {
  members : Array[Int32]
  id : Int32
  cycle : Array[Int32]
}

///|
/// A snapshot of the traversal. IDs refer to that traversal only.
/// Complete requires both explicit host certification and exhaustion.
#derive(Eq, Debug)
pub struct StoryReport {
  summary : Summary
  certified : Bool
  complete : Bool
  endings : Array[EndingResult]
  undeclared : Array[EndingResult]
  dead_ends : Array[Int32]
  rejected_only : Array[Int32]
  cuts : Array[Int32]
  violations : Array[Violation]
  closed_loops : Array[ClosedLoop]
  failure : @engine.EngineError?
}

///|
/// Inspect a partial or completed search without advancing it. By setting
/// certified=true, the host attests that all relevant choices are included
/// and that any merged states have equivalent futures for these checks.
/// Only a certified, exhausted graph supports absence and closed-loop claims.
/// The "dead-end" label includes Options([]). A fully expanded node with
/// only rejections has no terminal label. Compact history replay errors
/// propagate through Err; a traversal's own failure stays in the report.
pub fn[V, T, W, A, E, M, O] Traversal::verify(
  self : Traversal[V, T, W, A, E, M, O],
  declared : Array[String],
  certified~ : Bool = false,
  checks~ : Array[StoryCheck[V, T]] = [],
) -> Result[StoryReport, @engine.EngineError] {
  let complete = certified && self.status == Exhausted
  let first : Map[String, Int32] = Map([])
  let has_move = Array::make(self.nodes.length(), false)
  for node in self.nodes {
    if node.parent is Some(p) {
      has_move[p] = true
    }
    if node.status is Terminal(label) && !first.contains(label) {
      first[label] = node.id
    }
  }
  for arrival in self.arrivals.to_array() {
    has_move[arrival.parent] = true
  }
  let labels : Map[String, Bool] = Map([])
  let endings : Array[EndingResult] = []
  for label in declared {
    if !labels.contains(label) {
      labels[label] = true
      let status : Reachability = match first.get(label) {
        Some(id) => Reachable(id)
        None => if complete { Unreachable } else { Unknown }
      }
      endings.push({ label, status, })
    }
  }
  let undeclared : Array[EndingResult] = []
  let dead_ends = []
  let rejected_only = []
  let cuts = []
  // A failed time-ordered run discarded pending arrivals. Their parents
  // might have succeeded, so absence of an admitted child is inconclusive.
  let can_infer = self.order == ByDepth || self.status != Failed
  for node in self.nodes {
    match node.status {
      Terminal(label) => {
        if !labels.contains(label) && first[label] == node.id {
          undeclared.push({ label, status: Reachable(node.id), })
        }
        if label == "dead-end" {
          dead_ends.push(node.id)
        }
      }
      Expanded if can_infer && !has_move[node.id] => {
        rejected_only.push(node.id)
        dead_ends.push(node.id)
      }
      Cut => cuts.push(node.id)
      _ => ()
    }
  }
  let violations = match self.evaluate_checks(checks) {
    Err(e) => return Err(e)
    Ok(found) => found
  }
  Ok({
    summary: self.summary(),
    certified,
    complete,
    endings,
    undeclared,
    dead_ends,
    rejected_only,
    cuts,
    violations,
    closed_loops: if complete && self.merged > 0 {
      closed_components(self.nodes)
    } else {
      []
    },
    failure: self.failure,
  })
}

///|
/// Restore at most once per node. Give each check an isolated snapshot
/// instead of letting an earlier predicate mutate the next one's inputs.
fn[V, T, W, A, E, M, O] Traversal::evaluate_checks(
  self : Traversal[V, T, W, A, E, M, O],
  checks : Array[StoryCheck[V, T]],
) -> Result[Array[Violation], @engine.EngineError] {
  if checks.is_empty() {
    return Ok([])
  }
  let first = Array::make(checks.length(), -1)
  let count = Array::make(checks.length(), 0)
  for record in self.nodes {
    let node = match self.try_node(record.id) {
      Err(e) => return Err(e)
      Ok(n) => n.unwrap()
    }
    for i, check in checks {
      let input = if i + 1 == checks.length() {
        node
      } else {
        self.snapshot(record, node.world)
      }
      let fails = match check {
        Invariant(_, holds) => !holds(input)
        MissedWindow(_, missed) => missed(input)
      }
      if fails {
        if count[i] == 0 {
          first[i] = node.id
        }
        count[i] += 1
      }
    }
  }
  let failures : Array[Violation] = []
  for i, check in checks {
    if count[i] > 0 {
      let (name, missed_window) = match check {
        Invariant(name, _) => (name, false)
        MissedWindow(name, _) => (name, true)
      }
      failures.push({ name, id: first[i], count: count[i], missed_window, })
    }
  }
  Ok(failures)
}

///|
/// Iterative Kosaraju on the reachable quotient graph. The forward lists
/// keep original edge IDs for witnesses, the reverse lists use node IDs.
/// Every representative is reachable from the root via its parent chain.
fn[V, T] closed_components(nodes : Array[Node[V, T]]) -> Array[ClosedLoop] {
  let target = fn(edge : Int32) {
    match nodes[edge].status {
      Merged(to) => to
      _ => edge
    }
  }
  let n = nodes.length()
  let outgoing : Array[Array[Int32]] = Array::makei(n, _ => [])
  let incoming : Array[Array[Int32]] = Array::makei(n, _ => [])
  for node in nodes {
    if node.parent is Some(p) {
      outgoing[p].push(node.id)
      incoming[target(node.id)].push(p)
    }
  }
  let seen = Array::make(n, false)
  let stack = [(0, false)]
  let order = []
  while stack.pop() is Some((v, finish)) {
    if finish {
      order.push(v)
    } else if !seen[v] {
      seen[v] = true
      stack.push((v, true))
      for edge in outgoing[v] {
        stack.push((target(edge), false))
      }
    }
  }
  let loops : Array[ClosedLoop] = []
  let owner = Array::make(n, -1)
  let via = Array::make(n, -1)
  while order.pop() is Some(root) {
    if owner[root] >= 0 {
      continue
    }
    let members = [root]
    owner[root] = root
    for i = 0; i < members.length(); i = i + 1 {
      for p in incoming[members[i]] {
        if owner[p] < 0 {
          owner[p] = root
          members.push(p)
        }
      }
    }
    // A singleton without a self-loop is a leaf. Every cycle contains at
    // least one merge because ordinary edges increase discovery depth.
    let mut witness = None
    let mut closed = true
    for v in members {
      for edge in outgoing[v] {
        let to = target(edge)
        if owner[to] != root {
          closed = false
        } else if edge != to && witness is None {
          witness = Some(edge)
        }
      }
    }
    if closed && witness is Some(id) {
      // A merge can cross between branches. Find a return path inside
      // this sink component instead of assuming the target is an ancestor.
      // Components are disjoint, so all return searches together are linear.
      let start = target(id)
      let end = nodes[id].parent.unwrap()
      let queue = [start]
      via[start] = id
      for i = 0; via[end] < 0; i = i + 1 {
        for edge in outgoing[queue[i]] {
          let to = target(edge)
          if via[to] < 0 {
            via[to] = edge
            queue.push(to)
          }
        }
      }
      let cycle = []
      let mut current = end
      while current != start {
        cycle.push(via[current])
        current = nodes[via[current]].parent.unwrap()
      }
      cycle.push(id)
      cycle.rev_in_place()
      loops.push({ members, id, cycle, })
    }
  }
  loops
}

///|
pub impl ToJson for EndingResult with fn to_json(self) {
  let (status, id) = match self.status {
    Reachable(id) => ("reachable", Json(id))
    Unreachable => ("unreachable", Json::null())
    Unknown => ("unknown", Json::null())
  }
  { "label": Json(self.label), "status": Json(status), "id": id }
}

///|
/// Export diagnostics without requiring serializable host worlds or moves.
pub impl ToJson for StoryReport with fn to_json(self) {
  let message = fn(error : @engine.EngineError?) -> Json {
    match error {
      Some(e) => Json(e.to_message())
      None => Json::null()
    }
  }
  let s = self.summary
  let status = match s.status {
    Running => "running"
    Exhausted => "exhausted"
    StepLimit => "step_limit"
    DepthLimit => "depth_limit"
    Failed => "failed"
  }
  {
    "summary": {
      "status": Json(status),
      "nodes": Json(s.nodes),
      "terminals": Json(s.terminals),
      "depth": Json(s.depth),
      "attempted": Json(s.attempted),
      "rejected": Json(s.rejected),
      "merged": Json(s.merged),
      "live": Json(s.live),
      "last_rejection": message(s.last_rejection),
    },
    "certified": Json(self.certified),
    "complete": Json(self.complete),
    "endings": Json(self.endings),
    "undeclared": Json(self.undeclared),
    "dead_ends": Json(self.dead_ends),
    "rejected_only": Json(self.rejected_only),
    "cuts": Json(self.cuts),
    "violations": Json(self.violations),
    "closed_loops": Json(self.closed_loops),
    "failure": message(self.failure),
  }
}

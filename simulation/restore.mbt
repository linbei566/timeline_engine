///|
/// In-flight moves obey the same bounds as admitted edges. Only ByDepth
/// permits rewinding and pruning active actions. One move may add many memories.
fn valid_edge_counts(
  order : Order,
  parent : @engine.ClockStatus,
  actions~ : Int32,
  memories~ : Int32,
  jumps~ : Int32,
) -> Bool {
  memories >= parent.memory_count &&
  jumps >= parent.jumps_used &&
  jumps - parent.jumps_used <= 1 &&
  (
    order == ByDepth ||
    (
      actions >= parent.active_action_count &&
      actions - parent.active_action_count <= 1
    )
  )
}

///|
/// Structural checks run before any host loader. They prevent broken indices,
/// cycles, missing replay roots and inconsistent accounting. They do not
/// establish authenticity or semantic equivalence of arbitrary host payloads.
fn[V, T, A, M] Progress::validate(
  p : Progress[V, T, A, M],
  profile : String,
  max_depth : Int32,
  max_steps : Int32,
  keyed : Bool,
) -> Result[Unit, @engine.EngineError] {
  if p.version != progress_version ||
    p.profile != profile ||
    profile == "" ||
    keyed != (p.seen is Some(_)) {
    return Err(
      SaveVersionMismatch("simulation version, profile or key changed"),
    )
  }
  guard p.nodes.get(0) is Some(root) &&
    root.parent is None &&
    root.step is None &&
    root.depth == 0 &&
    root.clock.history_epoch == 0 &&
    root.clock.origin.is_valid() else {
    return Err(CorruptedSave("invalid simulation root"))
  }
  if p.status == Failed ||
    p.max_depth < 0 ||
    p.max_steps < 0 ||
    p.attempted < 0 ||
    p.attempted > p.max_steps ||
    p.rejected < 0 ||
    p.attempted.to_int64() !=
    p.rejected.to_int64() +
    (p.nodes.length() - 1).to_int64() +
    p.arrivals.length().to_int64() ||
    (p.rejected == 0) != (p.last_rejection is None) ||
    (p.last_rejection is Some(e) && !is_rejection(e)) ||
    (p.order == ByDepth && !p.arrivals.is_empty()) {
    return Err(CorruptedSave("invalid simulation counters or order"))
  }
  let mut live = 0
  let mut cut = false
  let mut previous = root
  let mut expanded = 0
  // A child or a paid arrival proves that even a Cut parent was attempted.
  // A Cut leaf may have been skipped or had all its attempts rejected.
  let explored = Array::make(p.nodes.length(), false)
  explored[0] = p.attempted > 0
  for id, n in p.nodes {
    let c = n.clock
    if c.story_id != root.clock.story_id ||
      c.rules_version != root.clock.rules_version ||
      c.origin != root.clock.origin ||
      c.max_jumps != root.clock.max_jumps ||
      !c.current_time.is_valid() ||
      c.current_time < c.origin ||
      c.carry_seconds < 0 ||
      c.carry_seconds >= 60 ||
      c.active_action_count < 0 ||
      c.memory_count < 0 ||
      c.jumps_used < 0 ||
      (c.max_jumps is Some(limit) && c.jumps_used > limit) ||
      n.depth > p.max_depth ||
      (p.order == ByTime && timestamp(c) < timestamp(previous.clock)) ||
      (p.order == ByDepth && n.depth < previous.depth) {
      return Err(CorruptedSave("bad node clock or depth"))
    }
    if id > 0 {
      guard n.parent is Some(pid) && pid >= 0 && pid < id && n.step is Some(_) else {
        return Err(CorruptedSave("invalid parent or incoming move"))
      }
      let parent = p.nodes[pid]
      let rewind = if c.current_time < parent.clock.current_time {
        1
      } else {
        0
      }
      if !(parent.status is (Expanded | Cut)) ||
        n.depth != parent.depth + 1 ||
        c.history_epoch != parent.clock.history_epoch + rewind ||
        !valid_edge_counts(
          p.order,
          parent.clock,
          actions=c.active_action_count,
          memories=c.memory_count,
          jumps=c.jumps_used,
        ) {
        return Err(CorruptedSave("invalid edge"))
      }
      explored[pid] = true
    }
    if (n.view is Some(_)) !=
      (p.history == Full || (id == 0 && p.attempted == 0)) {
      return Err(CorruptedSave("wrong snapshot retention"))
    }
    match n.status {
      Live => {
        if n.depth >= p.max_depth ||
          p.attempted >= p.max_steps ||
          !(p.frontier.get(live) is Some(f) && f.id == id && !f.moves.is_empty()) {
          return Err(CorruptedSave("invalid ready frontier"))
        }
        live += 1
      }
      Expanded => {
        if n.depth >= p.max_depth {
          return Err(CorruptedSave("expanded beyond depth"))
        }
        expanded += 1
        explored[id] = true
      }
      Cut => {
        if n.depth < p.max_depth && p.attempted < p.max_steps {
          return Err(CorruptedSave("unexplained cut"))
        }
        cut = true
      }
      Merged(target) =>
        if !keyed ||
          target < 0 ||
          target >= id ||
          p.nodes[target].status is Merged(_) ||
          p.nodes[target].depth > n.depth {
          return Err(CorruptedSave("invalid representative"))
        }
      Terminal(_) => ()
    }
    previous = n
  }
  if live != p.frontier.length() || expanded > p.attempted {
    return Err(CorruptedSave("inconsistent frontier"))
  }
  for item in p.frontier {
    let node = p.nodes[item.id]
    if (p.order == ByDepth && node.depth != previous.depth) ||
      (p.order == ByTime && timestamp(node.clock) != timestamp(previous.clock)) {
      return Err(CorruptedSave("frontier spans multiple batches"))
    }
  }
  let expected : Status = if live > 0 || !p.arrivals.is_empty() {
    Running
  } else if !cut {
    Exhausted
  } else if p.attempted >= p.max_steps {
    StepLimit
  } else {
    DepthLimit
  }
  if p.status != expected {
    return Err(CorruptedSave("inconsistent simulation status"))
  }
  if max_depth < p.max_depth ||
    max_steps < p.max_steps ||
    (max_depth > p.max_depth && (cut || p.status != Running)) ||
    (
      max_steps > p.max_steps &&
      (p.status != Running || (cut && p.attempted == p.max_steps))
    ) {
    return Err(
      CorruptedSave("extend budgets before reaching the corresponding limit"),
    )
  }
  let unique : Map[Int32, Bool] = Map([])
  for a in p.arrivals {
    guard a.serial > 0 &&
      a.serial <= p.attempted &&
      !unique.contains(a.serial) &&
      p.nodes.get(a.parent) is Some(parent) &&
      parent.status is (Expanded | Cut) &&
      parent.depth < p.max_depth &&
      valid_edge_counts(
        p.order,
        parent.clock,
        actions=a.save.active_actions.length(),
        memories=a.save.memories.length(),
        jumps=a.save.jumps_used,
      ) else {
      return Err(CorruptedSave("invalid pending arrival"))
    }
    unique[a.serial] = true
    explored[a.parent] = true
  }
  unique.clear()
  let is_anchor_depth = fn(id : Int32) {
    id == 0 || (p.history is Every(k) && k > 0 && p.nodes[id].depth % k == 0)
  }
  for a in p.anchors {
    guard p.nodes.get(a.id) is Some(n) &&
      p.history != Full &&
      is_anchor_depth(a.id) &&
      n.status is (Expanded | Cut) &&
      n.depth < p.max_depth &&
      p.attempted > 0 &&
      !unique.contains(a.id) else {
      return Err(CorruptedSave("invalid replay anchor"))
    }
    unique[a.id] = true
  }
  if p.history != Full {
    for id, attempted in explored {
      if attempted && is_anchor_depth(id) && !unique.contains(id) {
        return Err(CorruptedSave("missing replay anchor"))
      }
    }
  }
  if p.seen is Some(index) {
    unique.clear()
    for _, id in index {
      guard p.nodes.get(id) is Some(n) &&
        !(n.status is Merged(_)) &&
        !unique.contains(id) else {
        return Err(CorruptedSave("bad state key index"))
      }
      unique[id] = true
    }
    if !unique.contains(0) {
      return Err(CorruptedSave("missing root key"))
    }
    if p.order == ByDepth {
      for id, n in p.nodes {
        if !(n.status is Merged(_)) && !unique.contains(id) {
          return Err(CorruptedSave("missing state key"))
        }
      }
    }
  }
  Ok(())
}

///|
fn[V, T, W, A, E, M, O] Traversal::restore_scores(
  self : Traversal[V, T, W, A, E, M, O],
  scores : SavedRanking?,
) -> Result[Unit, @engine.EngineError] {
  match (self.leaders, scores) {
    (Disabled, None) => Ok(())
    (Enabled(config, heap, first), Some(saved)) if saved.limit == config.limit &&
      saved.objective == config.objective => {
      if saved.scores.length() > config.limit {
        return Err(CorruptedSave("rank overflow"))
      }
      let used : Map[Int32, Bool] = Map([])
      for s in saved.scores {
        guard self.nodes.get(s.id) is Some(n) &&
          n.status is Terminal(_) &&
          !used.contains(s.id) else {
          return Err(CorruptedSave("invalid ranked terminal"))
        }
        used[s.id] = true
        let entry : RankEntry = {
          id: s.id,
          depth: n.depth,
          key: config.objective.rank_key(s.score),
          fallback: !s.goal,
        }
        if heap.peek() is Some(last) && last >= entry {
          return Err(CorruptedSave("unsorted terminal scores"))
        }
        if first.val is None {
          first.val = Some(entry)
        }
        heap.push(entry)
      }
      Ok(())
    }
    _ => Err(SaveVersionMismatch("ranking changed"))
  }
}

///|
/// Fetch fresh sessions for the continuation only. Previous tree nodes never
/// trigger decide, state_key, score, or re-execution of their incoming steps.
fn[V, T, W, A : Eq, E, M : Eq, O] Traversal::restore(
  self : Traversal[V, T, W, A, E, M, O],
  p : Progress[V, T, A, M],
  load : (@engine.SaveData[A, M]) -> Result[
    @engine.TimelineEngine[W, A, E, M, O],
    @engine.EngineError,
  ],
  profile : String,
) -> Result[Traversal[V, T, W, A, E, M, O], @engine.EngineError] {
  if p.validate(
      profile,
      self.max_depth,
      self.max_steps,
      self.state_key is Some(_),
    )
    is Err(e) {
    return Err(e)
  }
  let copy = fn(step) { copy_move(self.clone_action, step) }
  for id, n in p.nodes {
    self.nodes.push({
      id,
      parent: n.parent,
      depth: n.depth,
      clock: n.clock,
      world: n.view.map(v => copy_world(self.clone_world, v)),
      step: n.step.map(copy),
      status: n.status,
    })
    self.deepest = self.deepest.max(n.depth)
    match n.status {
      Merged(_) => self.merged += 1
      Terminal(_) => self.terminals.push(id)
      Cut => self.truncated = true
      _ => ()
    }
  }
  if self.restore_scores(p.ranking) is Err(e) {
    return Err(e)
  }
  if p.seen is Some(index) {
    for k, id in index {
      self.seen[k] = id
    }
  }
  let read = fn(
    data : @engine.SaveData[A, M],
    id : Int32?,
  ) -> Result[@engine.TimelineEngine[W, A, E, M, O], @engine.EngineError] {
    let b = match load(data) {
      Ok(b) => b
      Err(e) => return Err(e)
    }
    let c = b.clock_status()
    let root = self.nodes[0].clock
    if c.story_id != root.story_id ||
      c.rules_version != root.rules_version ||
      c.max_jumps != root.max_jumps ||
      c.origin != root.origin ||
      b.save() != data {
      return Err(CorruptedSave("session does not match checkpoint"))
    }
    if id is Some(i) {
      let expected = self.nodes[i].clock
      if { ..c, history_epoch: expected.history_epoch, } != expected {
        return Err(CorruptedSave("session does not match node clock"))
      }
    }
    Ok(b)
  }
  for item in p.frontier {
    match read(item.save, Some(item.id)) {
      Err(e) => return Err(e)
      Ok(branch) =>
        self.frontier.push({ id: item.id, branch, moves: item.moves.map(copy), })
    }
  }
  for item in p.anchors {
    match read(item.save, Some(item.id)) {
      Err(e) => return Err(e)
      Ok(branch) => self.retain(item.id, branch)
    }
  }
  let last = timestamp(self.nodes[self.nodes.length() - 1].clock)
  for a in p.arrivals {
    let branch = match read(a.save, None) {
      Err(e) => return Err(e)
      Ok(b) => b
    }
    let at = timestamp(branch.clock_status())
    if at <= last {
      return Err(CorruptedSave("arrival has already settled"))
    }
    self.arrivals.push({
      at,
      branch,
      serial: a.serial,
      parent: a.parent,
      step: copy(a.step),
    })
  }
  self.status = p.status
  self.attempted = p.attempted
  self.rejected = p.rejected
  self.last_rejection = p.last_rejection
  Ok(self)
}

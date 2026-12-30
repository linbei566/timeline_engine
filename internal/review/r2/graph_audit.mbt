///|
fn graph_rules() -> @engine.StoryRules[Int32, Int32, Unit, Int32, Unit] {
  let origin = @engine.GameTime::new(2026, 2, 1, 0, 0).unwrap()
  {
    story_id: "r2.graph",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(2).unwrap(),
    max_jumps: Some(3),
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, a) {
      if a < 0 {
        Err("blocked")
      } else {
        Ok({ duration_minutes: 0, committed_payload: a, })
      }
    },
    apply_action: fn(_, r) { { world: r.payload, summary: "", } },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
fn next_seed(x : Int32) -> Int32 {
  (x * 75 + 74) % 65537
}

///|
fn graph_contains_mask(xs : Array[Int32], mask : Int32) -> Bool {
  for x in xs {
    if x == mask {
      return true
    }
  }
  false
}

///|
fn graph_node_worlds(
  sim : @sim.Simulation[Int32, Int32, Unit, Int32, Unit],
  ids : Array[Int32],
) -> Array[Int32] {
  ids.map(id => sim.node(id).unwrap().world)
}

///|
priv struct GraphStats {
  mut self_loop_cases : Int32
  mut multi_cases : Int32
  mut rejected_cases : Int32
  mut merged_total : Int32
  mut closed_total : Int32
  mut cross_branch_cases : Int32
  mut non_self_closed_cases : Int32
  mut sample_seed : Int32
  mut sample_loop_id : Int32
  mut sample_members : Array[Int32]
  mut sample_cycle : Array[Int32]
}

///|
fn graph_is_ancestor(
  sim : @sim.Simulation[Int32, Int32, Unit, Int32, Unit],
  ancestor : Int32,
  start : Int32,
) -> Bool {
  let mut at = Some(start)
  while at is Some(id) {
    if id == ancestor {
      return true
    }
    at = sim.node(id).unwrap().parent
  }
  false
}

///|
fn graph_run_case(seed : Int32, stats : GraphStats) -> Unit {
  let n = 4 + seed % 7
  let rejected_count = 1 + seed % 3
  let special_start = n - rejected_count
  let mut state = seed * 131 + 17
  let adj = Array::make(n * n, false)
  for i in 0..<n {
    if i >= special_start {
      continue
    }
    for j in 0..<n {
      state = next_seed(state)
      if state % 100 < 38 {
        adj[i * n + j] = true
      }
    }
  }
  // Guarantee one outgoing edge at the root so every graph has a nontrivial
  // search shape, while leaving plenty of terminal and rejected-only states.
  adj[seed % n] = true
  let reach = adj.copy()
  for k in 0..<n {
    for i in 0..<n {
      for j in 0..<n {
        if reach[i * n + k] && reach[k * n + j] {
          reach[i * n + j] = true
        }
      }
    }
  }
  let reached = Array::make(n, false)
  reached[0] = true
  for j in 0..<n {
    if reach[j] {
      reached[j] = true
    }
  }
  let mut reachable_count = 0
  for x in reached {
    if x {
      reachable_count += 1
    }
  }
  let expected_sinks : Array[Int32] = []
  let expected_dead_terminal = Array::make(n, false)
  let expected_rejected_only = Array::make(n, false)
  let mut expected_edges = 0
  let mut special_targets = 0
  let mut reachable_special = 0
  let mut multi = 0
  let mut reachable_self_loop = false
  for i in 0..<n {
    if !reached[i] {
      continue
    }
    if i >= special_start {
      reachable_special += 1
      expected_rejected_only[i] = true
      continue
    }
    let mut out = 0
    for j in 0..<n {
      if adj[i * n + j] {
        out += 1
        expected_edges += 1
        if j >= special_start {
          special_targets += 1
        }
        if j == i {
          reachable_self_loop = true
        }
      }
    }
    if out > 1 {
      multi += 1
    }
    if out == 0 {
      expected_sinks.push(i)
      if i % 2 == 0 {
        expected_dead_terminal[i] = true
      }
    }
  }
  let expected_terminals = expected_sinks.length()
  let expected_attempted = expected_edges + reachable_special * 2
  let expected_rejected = reachable_special * 2
  let expected_nodes = 1 + expected_edges
  let expected_merged = expected_edges - (reachable_count - 1)
  let sim = @sim.start(
    @engine.TimelineEngine::start(graph_rules(), minute_jumps=true),
    fn(_, w) {
      if w >= special_start {
        Options([Act(-1), WaitSeconds(-1)])
      } else {
        let moves : Array[@engine.PlanStep[Int32]] = []
        for j in 0..<n {
          if adj[w * n + j] {
            moves.push(Act(j))
          }
        }
        if moves.is_empty() {
          if w % 2 == 0 {
            Options([])
          } else {
            Terminal("leaf")
          }
        } else {
          Options(moves)
        }
      }
    },
    state_key=Some((_, w) => w.to_string()),
    max_depth=n + 2,
    max_steps=n * n + 2 * n,
  ).unwrap()
  let summary = sim.run().unwrap()
  if summary.status != @sim.Exhausted ||
    summary.nodes != expected_nodes ||
    summary.terminals != expected_terminals ||
    summary.attempted != expected_attempted ||
    summary.rejected != expected_rejected ||
    summary.merged != expected_merged ||
    sim.retained_worlds() != expected_nodes ||
    sim.in_flight() != 0 {
    println(
      "GRAPH_BAD summary seed=\{seed} n=\{n} status nodes/term/att/rej/merged=\{summary.nodes}/\{expected_nodes} \{summary.terminals}/\{expected_terminals} \{summary.attempted}/\{expected_attempted} \{summary.rejected}/\{expected_rejected} \{summary.merged}/\{expected_merged}",
    )
    abort("graph summary")
  }
  let labels = ["leaf", "absent", "dead-end", "leaf"]
  let report = sim
    .verify(labels, certified=true, checks=[
      Invariant("only-root", node => node.id == 0),
      Invariant("always", _ => true),
      MissedWindow("special", node => node.world >= special_start),
    ])
    .unwrap()
  if !report.complete ||
    !report.certified ||
    report.cuts.length() != 0 ||
    report.failure is Some(_) {
    println("GRAPH_BAD completeness seed=\{seed}")
    abort("graph completeness")
  }
  if report.endings.length() != 3 ||
    report.endings[0].label != "leaf" ||
    report.endings[1].label != "absent" ||
    report.endings[2].label != "dead-end" {
    println("GRAPH_BAD declaration dedup seed=\{seed}")
    abort("graph labels")
  }
  let leaf_exists = sim
    .terminal_ids()
    .exists(id => sim.node(id).unwrap().status == @sim.Terminal("leaf"))
  let deadterm_exists = sim
    .terminal_ids()
    .exists(id => sim.node(id).unwrap().status == @sim.Terminal("dead-end"))
  let ok_status = fn(status : @sim.Reachability, want : Bool) {
    match status {
      Reachable(_) => want
      Unreachable => !want && report.complete
      Unknown => false
    }
  }
  if !ok_status(report.endings[0].status, leaf_exists) ||
    report.endings[1].status != @sim.Unreachable ||
    !ok_status(report.endings[2].status, deadterm_exists) {
    println("GRAPH_BAD ending status seed=\{seed}")
    abort("graph ending status")
  }
  let declared_report = sim.verify(["leaf", "absent"]).unwrap()
  if declared_report.complete ||
    declared_report.certified ||
    declared_report.endings[1].status != @sim.Unknown ||
    declared_report.closed_loops.length() != 0 {
    println("GRAPH_BAD uncertified seed=\{seed}")
    abort("graph uncertified")
  }
  let declared_again = sim.verify(["leaf", "absent"], certified=true).unwrap()
  let has_declared_dead = declared_again.undeclared.exists(e => {
    e.label == "dead-end"
  })
  if has_declared_dead != deadterm_exists ||
    declared_again.undeclared.length() != (if deadterm_exists { 1 } else { 0 }) {
    println("GRAPH_BAD undeclared seed=\{seed}")
    abort("graph undeclared")
  }
  let actual_dead = graph_node_worlds(sim, report.dead_ends)
  let actual_rej = graph_node_worlds(sim, report.rejected_only)
  let expected_dead_worlds : Array[Int32] = []
  for i in 0..<n {
    if expected_dead_terminal[i] || expected_rejected_only[i] {
      expected_dead_worlds.push(i)
    }
  }
  actual_dead.sort()
  expected_dead_worlds.sort()
  if actual_dead != expected_dead_worlds ||
    actual_rej.length() != reachable_special {
    println(
      "GRAPH_BAD dead ends seed=\{seed} actual_dead_len=\{actual_dead.length()} expected=\{expected_dead_worlds.length()}",
    )
    abort("graph deadends")
  }
  for _, id in report.rejected_only {
    let w = sim.node(id).unwrap().world
    if w < special_start || !expected_rejected_only[w] {
      println("GRAPH_BAD rejected-only seed=\{seed} world=\{w}")
      abort("graph rejectonly")
    }
    if sim.node(id).unwrap().status != @sim.Expanded ||
      (sim.path(id).unwrap().length() == 0 && id != 0) {
      println("GRAPH_BAD rejected node status seed=\{seed}")
      abort("graph rejectonly status")
    }
  }
  // Violation counts include terminal, expanded, merged and (if any) cut nodes.
  if report.violations.is_empty() ||
    report.violations[0].name != "only-root" ||
    report.violations[0].count != summary.nodes - 1 ||
    report.violations[0].id != 1 ||
    report.violations[0].missed_window {
    abort(
      "GRAPH_BAD invariant violation seed=\{seed} nviol=\{report.violations.length()} v0name=\{report.violations[0].name} v0count=\{report.violations[0].count} nodes=\{summary.nodes} v0id=\{report.violations[0].id} v0mw=\{report.violations[0].missed_window}",
    )
  }
  let expected_violation_count = if special_targets > 0 { 2 } else { 1 }
  if report.violations.length() != expected_violation_count {
    println(
      "GRAPH_BAD violation count seed=\{seed} got=\{report.violations.length()} special_targets=\{special_targets}",
    )
    abort("graph violations")
  }
  if special_targets == 0 {
    // With no matching special node, only the Invariant record remains.
    if report.violations[0].name != "only-root" {
      println("GRAPH_BAD missing-window absence seed=\{seed}")
      abort("graph missed absence")
    }
  } else if report.violations[1].name != "special" ||
    report.violations[1].count != special_targets ||
    !report.violations[1].missed_window {
    println("GRAPH_BAD missed window seed=\{seed}")
    abort("graph missed window")
  }
  // Independent nonempty transitive closure determines exactly which SCCs
  // are sink SCCs containing a cycle.
  let expected_masks : Array[Int32] = []
  for i in 0..<n {
    if !reached[i] || !reach[i * n + i] {
      continue
    }
    let mut mask = 0
    let mut closed = true
    for j in 0..<n {
      if j == i || reach[i * n + j] {
        mask += 1 << j
        if j != i && !reach[j * n + i] {
          closed = false
        }
      }
    }
    if closed && !graph_contains_mask(expected_masks, mask) {
      expected_masks.push(mask)
    }
  }
  if report.closed_loops.length() != expected_masks.length() {
    println(
      "GRAPH_BAD loop count seed=\{seed} actual=\{report.closed_loops.length()} expected=\{expected_masks.length()}",
    )
    abort("graph loop count")
  }
  let matched = Array::make(expected_masks.length(), false)
  for group in report.closed_loops {
    let mut mask = 0
    for id in group.members {
      mask += 1 << sim.node(id).unwrap().world
    }
    let mut at = -1
    for i, expected_mask in expected_masks {
      if expected_mask == mask {
        at = i
      }
    }
    if at < 0 || matched[at] {
      println("GRAPH_BAD loop members seed=\{seed} mask=\{mask}")
      abort("graph loop members")
    }
    matched[at] = true
    if stats.sample_seed == 0 {
      stats.sample_seed = seed
      stats.sample_loop_id = group.id
      stats.sample_members = group.members.copy()
      stats.sample_cycle = group.cycle.copy()
    }
    for id in group.members {
      let ns = sim.node(id).unwrap().status
      if ns is @sim.Merged(_) {
        println("GRAPH_BAD nonrepresentative member seed=\{seed}")
        abort("graph group member")
      }
    }
    let witness = sim.node(group.id).unwrap()
    let target = match witness.status {
      Merged(to) => to
      _ => -1
    }
    if target < 0 || group.cycle.is_empty() || group.cycle[0] != group.id {
      println("GRAPH_BAD witness seed=\{seed} loopid=\{group.id}")
      abort("graph witness")
    }
    let entry = witness.parent.unwrap()
    if !graph_is_ancestor(sim, target, entry) {
      stats.cross_branch_cases += 1
    }
    let path = sim.path(entry).unwrap()
    let mut current_world = sim.node(entry).unwrap().world
    for edge in group.cycle {
      let en = sim.node(edge).unwrap()
      let es = en.step.unwrap()
      match es {
        Act(dest) => {
          if !adj[current_world * n + dest] || en.world != dest {
            println(
              "GRAPH_BAD cycle edge seed=\{seed} edge=\{edge} from=\{current_world} dest=\{dest}",
            )
            abort("graph cycle edge")
          }
          current_world = dest
          path.push(es)
        }
        _ => {
          println("GRAPH_BAD non-action cycle seed=\{seed}")
          abort("graph cycle action")
        }
      }
    }
    let replay = @engine.TimelineEngine::start(graph_rules(), minute_jumps=true)
      .try_plan(path)
      .unwrap()
    if replay.world_snapshot() != sim.node(entry).unwrap().world ||
      current_world != sim.node(entry).unwrap().world {
      println("GRAPH_BAD replay cycle seed=\{seed} loopid=\{group.id}")
      abort("graph cycle replay")
    }
  }
  if reachable_self_loop {
    stats.self_loop_cases += 1
  }
  if multi > 0 {
    stats.multi_cases += 1
  }
  if reachable_special > 0 {
    stats.rejected_cases += 1
  }
  stats.merged_total += expected_merged
  stats.closed_total += report.closed_loops.length()
  if report.closed_loops.length() > 0 && !reachable_self_loop {
    stats.non_self_closed_cases += 1
  }
}

///|
fn run_graph_matrix(count : Int32) -> Unit {
  let stats : GraphStats = {
    self_loop_cases: 0,
    multi_cases: 0,
    rejected_cases: 0,
    merged_total: 0,
    closed_total: 0,
    cross_branch_cases: 0,
    non_self_closed_cases: 0,
    sample_seed: 0,
    sample_loop_id: 0,
    sample_members: [],
    sample_cycle: [],
  }
  for seed in 1..<=count {
    graph_run_case(seed, stats)
  }
  println(
    "GRAPH_MATRIX_OK seeds=\{count} n_range=4..10 self_loop_cases=\{stats.self_loop_cases} multi_cases=\{stats.multi_cases} rejected_cases=\{stats.rejected_cases} merged_total=\{stats.merged_total} closed_total=\{stats.closed_total} non_self_closed_cases=\{stats.non_self_closed_cases} cross_branch_merge_witnesses=\{stats.cross_branch_cases}",
  )
  if stats.sample_seed != 0 {
    println(
      "GRAPH_SAMPLE seed=\{stats.sample_seed} loop_id=\{stats.sample_loop_id} members=[\{ints_text(stats.sample_members)}] cycle=[\{ints_text(stats.sample_cycle)}]",
    )
  }
}

///|
fn ints_text(xs : Array[Int32]) -> String {
  xs.map(x => x.to_string()).join(",")
}

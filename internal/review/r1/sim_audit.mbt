///|
type SimNode = @sim.Node[@sim.Knowledge[Int32, Int32], @sim.Move[Int32, Int32]]

///|
fn sim_order_text(order : @sim.Order) -> String {
  match order {
    ByDepth => "depth"
    ByTime => "time"
  }
}

///|
fn sim_history_text(history : @sim.History) -> String {
  match history {
    Full => "full"
    PathsOnly => "paths"
    Every(k) => "every-\{k}"
  }
}

///|
fn sim_status_text(status : @sim.NodeStatus) -> String {
  match status {
    Live => "live"
    Expanded => "expanded"
    Terminal(label) => "terminal-\{label}"
    Merged(id) => "merged-\{id}"
    Cut => "cut"
  }
}

///|
fn sim_decide(
  seed : Int32,
  clock : @engine.ClockStatus,
  k : @sim.Knowledge[Int32, Int32],
) -> @sim.Decision[@sim.Move[Int32, Int32]] {
  let mut finger = hash_mix(
    seed,
    clock.history_epoch * 43 + clock.carry_seconds,
  )
  finger = hash_mix(
    finger,
    clock.jumps_used * 67 + clock.active_action_count * 113 + k.world,
  )
  for m in k.memories {
    finger = hash_mix(finger, m * 19 + k.memories.length())
  }
  if finger % 13 == 0 {
    return Terminal("stop-\{finger % 17}")
  }
  let moves = audit_alternatives(
    seed + 50000,
    [],
    clock.history_epoch * 7 +
    clock.active_action_count * 11 +
    k.memories.length(),
    clock,
    k.world,
    k.memories,
  )
  if moves.is_empty() {
    Terminal("dead-\{finger % 17}")
  } else {
    Options(moves)
  }
}

///|
fn sim_merit(seed : Int32, node : SimNode) -> @sim.Merit {
  let k = node.world
  let mut x = hash_mix(seed + 2049, k.world + node.clock.history_epoch * 13)
  for m in k.memories {
    x = hash_mix(x, m + node.clock.carry_seconds)
  }
  let score = (x % 1009).to_int64() +
    node.clock.carry_seconds.to_int64() * 2000L
  match x % 11 {
    0 | 1 => Ignore
    2 | 3 | 4 => Fallback(score)
    _ => Goal(score)
  }
}

///|
fn rank_better(
  objective : @sim.Objective,
  goal_a : Bool,
  score_a : Int64,
  depth_a : Int32,
  id_a : Int32,
  goal_b : Bool,
  score_b : Int64,
  depth_b : Int32,
  id_b : Int32,
) -> Bool {
  if goal_a != goal_b {
    return goal_a
  }
  if score_a != score_b {
    return match objective {
      Minimize => score_a < score_b
      Maximize => score_a > score_b
    }
  }
  if depth_a != depth_b {
    return depth_a < depth_b
  }
  id_a < id_b
}

///|
fn check_sim_run(
  source : @engine.TimelineEngine[Int32, Int32, Unit, Int32, Int32],
  seed : Int32,
  order : @sim.Order,
  history : @sim.History,
  with_key : Bool,
) -> Unit {
  let objective : @sim.Objective = if seed % 2 == 0 {
    @sim.Minimize
  } else {
    @sim.Maximize
  }
  let limit = 1 + seed % 5
  let sim = @sim.start_informed(
    source,
    fn(c, k) { sim_decide(seed, c, k) },
    order~,
    history~,
    state_key=if with_key { Some(memo_key) } else { None },
    ranking=Some({ objective, limit, score: node => sim_merit(seed, node), }),
    max_depth=4,
    max_steps=100000,
  ).unwrap()
  let summary = sim.run().unwrap()
  if summary.live != 0 || summary.attempted > 100000 {
    println(
      "SIM_BAD live seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} with_key=\{with_key} summary.live=\{summary.live}",
    )
    abort("bad live")
  }
  if sim.in_flight() != 0 {
    println("SIM_BAD inflight seed=\{seed}")
    abort("bad inflight")
  }
  for id in 0..<summary.nodes {
    let path = sim.path(id).unwrap()
    let replay = @sim.try_informed(source, path).unwrap()
    let checked = match sim.try_node(id) {
      Ok(Some(n)) => n
      _ => {
        println(
          "SIM_BAD try_node seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} key=\{with_key} id=\{id}",
        )
        abort("bad try_node")
      }
    }
    let n = sim.node(id).unwrap()
    let raw_clock = replay.clock_status()
    let raw_world = replay.world_snapshot()
    let raw_mem = replay.memories_snapshot()
    let image_bad = checked.world.world != raw_world ||
      checked.world.memories != raw_mem ||
      checked.clock != raw_clock ||
      n.world.world != raw_world ||
      n.world.memories != raw_mem ||
      n.clock != raw_clock ||
      n.id != id ||
      n.depth != path.length()
    if image_bad {
      println(
        "SIM_BAD node image seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} key=\{with_key} id=\{id} checked_world=\{checked.world.world} raw_world=\{raw_world} checked_epoch=\{checked.clock.history_epoch} raw_epoch=\{raw_clock.history_epoch}",
      )
      abort("bad node image")
    }
    if id == 0 {
      if n.parent is Some(_) || n.step is Some(_) {
        println("SIM_BAD root metadata seed=\{seed}")
        abort("bad root metadata")
      }
    } else {
      let parent = n.parent.unwrap()
      if parent < 0 || parent >= id {
        println("SIM_BAD parent range seed=\{seed} id=\{id} parent=\{parent}")
        abort("bad parent")
      }
      let parent_path = sim.path(parent).unwrap()
      let mut parent_ok = path.length() == parent_path.length() + 1 &&
        n.step.unwrap() == path[path.length() - 1]
      if parent_ok {
        for i, p in parent_path {
          if path[i] != p {
            parent_ok = false
          }
        }
      }
      if !parent_ok {
        println(
          "SIM_BAD parent path seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} key=\{with_key} id=\{id} parent=\{parent}",
        )
        abort("bad parent path")
      }
    }
  }
  for id in sim.terminal_ids() {
    let n = sim.try_node(id).unwrap().unwrap()
    let d = sim_decide(seed, n.clock, n.world)
    let expected_terminal = match d {
      Terminal(label) => label
      Options(moves) => if moves.is_empty() { "dead-end" } else { "" }
    }
    if n.status != Terminal(expected_terminal) {
      println(
        "SIM_BAD terminal seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} key=\{with_key} id=\{id} actual=\{sim_status_text(n.status)} expect=\{expected_terminal}",
      )
      abort("bad terminal")
    }
  }
  // Independently select top-k terminal outcomes from the replay-verified nodes.
  let ids : Array[Int32] = []
  let goals : Array[Bool] = []
  let scores : Array[Int64] = []
  let depths : Array[Int32] = []
  for id in sim.terminal_ids() {
    let n = sim.try_node(id).unwrap().unwrap()
    match sim_merit(seed, n) {
      Ignore => ()
      Goal(s) => {
        ids.push(id)
        goals.push(true)
        scores.push(s)
        depths.push(n.depth)
      }
      Fallback(s) => {
        ids.push(id)
        goals.push(false)
        scores.push(s)
        depths.push(n.depth)
      }
    }
  }
  let used = Array::make(ids.length(), false)
  let actual = sim.ranked()
  let expected_len = ids.length().min(limit)
  if actual.length() != expected_len {
    println(
      "SIM_BAD ranked length seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} key=\{with_key} actual=\{actual.length()} expect=\{expected_len}",
    )
    abort("bad ranked length")
  }
  for k in 0..<expected_len {
    let mut best = -1
    for i in 0..<ids.length() {
      if used[i] {
        continue
      }
      let choose = best < 0 ||
        rank_better(
          objective,
          goals[i],
          scores[i],
          depths[i],
          ids[i],
          goals[best],
          scores[best],
          depths[best],
          ids[best],
        )
      if choose {
        best = i
      }
    }
    used[best] = true
    let plan = actual[k]
    let ranked_bad = plan.id != ids[best] ||
      plan.goal != goals[best] ||
      plan.score != scores[best] ||
      plan.steps != sim.path(ids[best]).unwrap() ||
      plan.complete != (summary.status == @sim.Exhausted)
    if ranked_bad {
      println(
        "SIM_BAD ranked seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} key=\{with_key} k=\{k} actual_id=\{plan.id} expect_id=\{ids[best]} actual_score=\{plan.score} expect_score=\{scores[best]} actual_goal=\{plan.goal} expect_goal=\{goals[best]}",
      )
      abort("bad ranking")
    }
  }
  if expected_len > 0 {
    let b = sim.best().unwrap()
    if b != actual[0] {
      println("SIM_BAD best pointer seed=\{seed}")
      abort("bad best")
    }
  } else if sim.best() is Some(_) {
    println("SIM_BAD nonempty best seed=\{seed}")
    abort("bad best pointer")
  }
  if summary.terminals != sim.terminal_ids().length() {
    println("SIM_BAD terminal count seed=\{seed}")
    abort("bad terminal count")
  }
  let _ = sim.retained_worlds()
}

///|
fn run_sim_fuzz(seed_count : Int32) -> Unit {
  let source = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  let mut runs = 0
  let mut nodes = 0
  let mut terminals = 0
  let mut scored = 0
  let histories : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(0),
    @sim.Every(-2),
    @sim.Every(1),
    @sim.Every(2),
    @sim.Every(3),
    @sim.Every(5),
  ]
  for seed in 1..<=seed_count {
    for order in [@sim.ByDepth, @sim.ByTime] {
      for history in histories {
        let before = @sim.start_informed(
          source,
          fn(c, k) { sim_decide(seed, c, k) },
          order~,
          history~,
          max_depth=4,
          max_steps=100000,
        ).unwrap()
        let r = before.run().unwrap()
        // Validate one run just to size the coverage counters; check_sim_run
        // below reruns all combinations with a ranking callback.
        nodes += r.nodes
        terminals += r.terminals
        check_sim_run(source, seed, order, history, false)
        runs += 1
      }
    }
  }
  // This run checks replay only. The key captures visible state, but it
  // may merge paths with different outcomes after a later rewind.
  let source2 = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  for seed in 1..<=seed_count.min(48) {
    for order in [@sim.ByDepth, @sim.ByTime] {
      for history in histories {
        let sim = @sim.start_informed(
          source2,
          fn(c, k) { sim_decide(seed, c, k) },
          order~,
          history~,
          max_depth=4,
          max_steps=100000,
          state_key=Some(memo_key),
        ).unwrap()
        let r = sim.run().unwrap()
        nodes += r.nodes
        terminals += r.terminals
        scored += r.merged
        for id in 0..<r.nodes {
          let path = sim.path(id).unwrap()
          let replay = @sim.try_informed(source2, path).unwrap()
          let n = sim.try_node(id).unwrap().unwrap()
          let keyed_bad = n.world.world != replay.world_snapshot() ||
            n.world.memories != replay.memories_snapshot() ||
            n.clock != replay.clock_status()
          if keyed_bad {
            println(
              "SIM_BAD keyed replay seed=\{seed} order=\{sim_order_text(order)} history=\{sim_history_text(history)} id=\{id} status=\{sim_status_text(n.status)}",
            )
            abort("bad keyed replay")
          }
        }
        runs += 1
      }
    }
  }
  println(
    "SIM_FUZZ_OK seeds=\{seed_count} runs=\{runs} nodes_recounted=\{nodes} terminal_recounted=\{terminals} keyed_merged_seen=\{scored}",
  )
}

///|
fn run_budget_history_fuzz(seed_count : Int32) -> Unit {
  let source = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  let budgets = [0, 1, 2, 3, 5, 8, 13, 21]
  let hist : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(1),
    @sim.Every(2),
    @sim.Every(3),
  ]
  let mut runs = 0
  let mut nodes_checked = 0
  let mut complete_runs = 0
  for seed in 1..<=seed_count {
    for order in [@sim.ByDepth, @sim.ByTime] {
      for budget in budgets {
        let base = @sim.start_informed(
          source,
          fn(c, k) { sim_decide(seed, c, k) },
          order~,
          max_depth=4,
          max_steps=budget,
          ranking=Some({
            objective: @sim.Minimize,
            limit: 3,
            score: n => sim_merit(seed, n),
          }),
        ).unwrap()
        let base_summary = base.run().unwrap()
        let base_terms = base.terminal_ids().copy()
        let base_ranked = base.ranked().map(p => p.id)
        if base_summary.live != 0 || base.in_flight() != 0 {
          println("BUDGET_BAD drain seed=\{seed} budget=\{budget}")
          abort("budget not drained")
        }
        if base_summary.status == @sim.Exhausted {
          complete_runs += 1
        }
        for history in hist[1:] {
          let sim = @sim.start_informed(
            source,
            fn(c, k) { sim_decide(seed, c, k) },
            order~,
            history~,
            max_depth=4,
            max_steps=budget,
            ranking=Some({
              objective: @sim.Minimize,
              limit: 3,
              score: n => sim_merit(seed, n),
            }),
          ).unwrap()
          let s = sim.run().unwrap()
          if s != base_summary ||
            sim.terminal_ids() != base_terms ||
            sim.ranked().map(p => p.id) != base_ranked {
            println(
              "BUDGET_BAD parity seed=\{seed} order=\{sim_order_text(order)} budget=\{budget} history=\{sim_history_text(history)} nodes=\{s.nodes}/\{base_summary.nodes} attempted=\{s.attempted}/\{base_summary.attempted} status=\{sim_status_text(sim.node(0).unwrap().status)}",
            )
            abort("budget parity")
          }
          for id in 0..<s.nodes {
            let full = base.try_node(id).unwrap().unwrap()
            let compact = sim.try_node(id).unwrap().unwrap()
            if full != compact {
              println(
                "BUDGET_BAD node parity seed=\{seed} order=\{sim_order_text(order)} budget=\{budget} history=\{sim_history_text(history)} id=\{id}",
              )
              abort("budget node parity")
            }
            let path = sim.path(id).unwrap()
            let replay = @sim.try_informed(source, path).unwrap()
            if compact.world.world != replay.world_snapshot() ||
              compact.world.memories != replay.memories_snapshot() ||
              compact.clock != replay.clock_status() {
              println(
                "BUDGET_BAD replay seed=\{seed} order=\{sim_order_text(order)} budget=\{budget} history=\{sim_history_text(history)} id=\{id}",
              )
              abort("budget replay")
            }
            nodes_checked += 1
          }
          runs += 1
        }
      }
    }
  }
  println(
    "BUDGET_HISTORY_FUZZ_OK seeds=\{seed_count} compact_runs=\{runs} nodes_checked=\{nodes_checked} exhausted_baselines=\{complete_runs}",
  )
}

///|
fn memo_key(
  c : @engine.ClockStatus,
  k : @sim.Knowledge[Int32, Int32],
) -> String {
  let facts = k.memories.map(m => m.to_string()).join(",")
  "\{c.current_time.to_epoch_minutes()}/\{c.carry_seconds}/\{c.jumps_used}/\{c.active_action_count}/\{c.memory_count}/\{c.history_epoch}/\{k.world}/[\{facts}]"
}

///|
fn scenario_decide(
  c : @engine.ClockStatus,
  k : @sim.Knowledge[Int32, Int32],
) -> @sim.Decision[@sim.Move[Int32, Int32]] {
  let elapsed = c.current_time.to_epoch_minutes() - c.origin.to_epoch_minutes()
  let mem = k.memories
  if c.history_epoch == 0 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.is_empty() {
    return Options([
      Act(Observe(10)),
      Act(Observe(20)),
      Act(Observe(-1)),
      Act(Observe(10)),
    ])
  }
  if c.history_epoch == 0 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.length() == 2 {
    if mem == [10, 11] {
      return Options([Act(Do(1))])
    } else if mem == [20, 21] {
      return Options([Act(Do(4))])
    }
  }
  if c.history_epoch == 0 &&
    elapsed == 1L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] || mem == [20, 21, 4] {
      return Options([JumpToTime(c.origin)])
    }
  }
  if c.history_epoch == 1 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] || mem == [20, 21, 4] {
      return Options([WaitSeconds(60)])
    }
  }
  if c.history_epoch == 1 &&
    elapsed == 1L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] || mem == [20, 21, 4] {
      return Options([JumpToTime(c.origin)])
    }
  }
  if c.history_epoch == 2 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] {
      return Terminal("ten")
    } else if mem == [20, 21, 4] {
      return Terminal("twenty")
    }
  }
  Terminal(
    "unexpected-\{c.history_epoch}-\{elapsed}-\{c.carry_seconds}-\{mem.length()}",
  )
}

///|
fn scenario_score(
  node : @sim.Node[@sim.Knowledge[Int32, Int32], @sim.Move[Int32, Int32]],
) -> @sim.Merit {
  let k = node.world
  if k.memories.is_empty() {
    Fallback(0L)
  } else {
    Goal(k.memories[0].to_int64())
  }
}

///|
fn scenario_audit() -> Unit {
  let source = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  let histories : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(0),
    @sim.Every(-1),
    @sim.Every(1),
    @sim.Every(2),
    @sim.Every(3),
    @sim.Every(5),
  ]
  let retained_with_key = [12, 1, 1, 1, 9, 5, 3, 1]
  let retained_without_key = [16, 1, 1, 1, 13, 7, 4, 1]
  let mut run_count = 0
  let mut replay_count = 0
  for with_key in [true, false] {
    for objective in [@sim.Maximize, @sim.Minimize] {
      for hi, history in histories {
        let sim = @sim.start_informed(
          source,
          scenario_decide,
          order=ByDepth,
          history~,
          state_key=if with_key { Some(memo_key) } else { None },
          ranking=Some({ objective, limit: 5, score: scenario_score, }),
          max_depth=6,
          max_steps=1000,
        ).unwrap()
        let s = sim.run().unwrap()
        run_count += 1
        let expect_nodes = if with_key { 12 } else { 16 }
        let expect_terminals = if with_key { 2 } else { 3 }
        let expect_attempted = if with_key { 12 } else { 16 }
        let expect_merged = if with_key { 1 } else { 0 }
        let expect_retained = if with_key {
          retained_with_key[hi]
        } else {
          retained_without_key[hi]
        }
        if s.status != @sim.Exhausted ||
          s.nodes != expect_nodes ||
          s.terminals != expect_terminals ||
          s.attempted != expect_attempted ||
          s.rejected != 1 ||
          s.merged != expect_merged ||
          sim.retained_worlds() != expect_retained {
          println(
            "SCENARIO_BAD counts key=\{with_key} history=\{sim_history_text(history)} nodes=\{s.nodes}/\{expect_nodes} terminals=\{s.terminals}/\{expect_terminals} attempted=\{s.attempted}/\{expect_attempted} rejected=\{s.rejected} merged=\{s.merged}/\{expect_merged} retained=\{sim.retained_worlds()}/\{expect_retained}",
          )
          abort("scenario counts")
        }
        for id in 0..<s.nodes {
          replay_count += 1
          let path = sim.path(id).unwrap()
          let replay = @sim.try_informed(source, path).unwrap()
          let checked = sim.try_node(id).unwrap().unwrap()
          if checked.world.world != replay.world_snapshot() ||
            checked.world.memories != replay.memories_snapshot() ||
            checked.clock != replay.clock_status() {
            println(
              "SCENARIO_BAD replay key=\{with_key} history=\{sim_history_text(history)} id=\{id}",
            )
            abort("scenario replay")
          }
          if with_key && id == 3 {
            if checked.status != @sim.Merged(1) ||
              replay.memories_snapshot() != [10, 11] {
              println(
                "SCENARIO_BAD duplicate merge id3 status=\{sim_status_text(checked.status)}",
              )
              abort("scenario merge")
            }
          }
        }
        let ranked = sim.ranked()
        let expect_n = if with_key { 2 } else { 3 }
        if ranked.length() != expect_n {
          println(
            "SCENARIO_BAD ranking length key=\{with_key} history=\{sim_history_text(history)} got=\{ranked.length()} expect=\{expect_n}",
          )
          abort("scenario ranking length")
        }
        let expected_scores : Array[Int64] = if with_key {
          if objective == @sim.Maximize {
            [20L, 10L]
          } else {
            [10L, 20L]
          }
        } else if objective == @sim.Maximize {
          [20L, 10L, 10L]
        } else {
          [10L, 10L, 20L]
        }
        let expected_ids : Array[Int32] = if with_key {
          if objective == @sim.Maximize {
            [11, 10]
          } else {
            [10, 11]
          }
        } else if objective == @sim.Maximize {
          [14, 13, 15]
        } else {
          [13, 15, 14]
        }
        for i, plan in ranked {
          if plan.score != expected_scores[i] || plan.id != expected_ids[i] {
            println(
              "SCENARIO_BAD ranking key=\{with_key} history=\{sim_history_text(history)} i=\{i} gotid=\{plan.id} gotscore=\{plan.score}",
            )
            abort("scenario ranking")
          }
          if !plan.complete || plan.steps != sim.path(plan.id).unwrap() {
            println(
              "SCENARIO_BAD ranking witness key=\{with_key} history=\{sim_history_text(history)} i=\{i}",
            )
            abort("scenario ranking witness")
          }
          if plan.id == (if with_key { 11 } else { 14 }) &&
            plan.steps.length() != 5 {
            println("SCENARIO_BAD best length")
            abort("scenario best length")
          }
        }
      }
    }
  }
  println("SCENARIO_OK runs=\{run_count} node_replays=\{replay_count}")
}

///|
fn bytime_decide(
  c : @engine.ClockStatus,
  k : @sim.Knowledge[Int32, Int32],
) -> @sim.Decision[@sim.Move[Int32, Int32]] {
  let elapsed = c.current_time.to_epoch_minutes() - c.origin.to_epoch_minutes()
  if c.history_epoch == 0 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    k.memories.is_empty() {
    return Options([
      WaitSeconds(30),
      Act(Observe(10)),
      WaitSeconds(90),
      Act(Observe(-1)),
      Act(Observe(10)),
      Act(Observe(20)),
    ])
  }
  if c.history_epoch == 0 &&
    elapsed == 0L &&
    c.carry_seconds == 30 &&
    k.memories.is_empty() {
    return Terminal("w30")
  }
  if c.history_epoch == 0 &&
    elapsed == 1L &&
    c.carry_seconds == 30 &&
    k.memories.is_empty() {
    return Terminal("w90")
  }
  if c.carry_seconds == 0 && k.memories.length() == 2 {
    if c.memory_count == 2 {
      return Terminal(if k.memories[0] == 10 { "got10" } else { "got20" })
    }
  }
  Terminal("unexpected-bt")
}

///|
fn bytime_audit() -> Unit {
  let source = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  let mut run_count = 0
  let mut replay_count = 0
  let histories : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(1),
    @sim.Every(2),
    @sim.Every(10),
  ]
  for history in histories {
    run_count += 1
    // All six attempts are spent at the root. Only the observations arrive
    // immediately. The next two steps drain the waits at 30 and 90 seconds.
    let sim = @sim.start_informed(
      source,
      bytime_decide,
      order=ByTime,
      history~,
      state_key=Some(memo_key),
      max_depth=4,
      max_steps=6,
    ).unwrap()
    let first = sim.step().unwrap()
    let s0 = sim.summary()
    if first.map(n => n.step) !=
      [Some(Act(Observe(10))), Some(Act(Observe(10))), Some(Act(Observe(20)))] ||
      s0.attempted != 6 ||
      s0.rejected != 1 ||
      s0.merged != 1 ||
      s0.nodes != 4 ||
      s0.terminals != 2 ||
      s0.live != 2 ||
      s0.status != @sim.Running ||
      sim.in_flight() != 2 ||
      !sim.frontier_ids().is_empty() {
      println("BYTIME_BAD first")
      abort("bytime first")
    }
    for id in 0..<s0.nodes {
      replay_count += 1
      let path = sim.path(id).unwrap()
      let replay = @sim.try_informed(source, path).unwrap()
      let n = sim.try_node(id).unwrap().unwrap()
      if n.world.world != replay.world_snapshot() ||
        n.world.memories != replay.memories_snapshot() ||
        n.clock != replay.clock_status() {
        println(
          "BYTIME_BAD replay history=\{sim_history_text(history)} id=\{id}",
        )
        abort("bytime replay")
      }
    }
    let second = sim.step().unwrap()
    let s1 = sim.summary()
    if second.map(n => n.step) != [Some(WaitSeconds(30))] ||
      s1.attempted != 6 ||
      s1.nodes != 5 ||
      s1.terminals != 3 ||
      s1.live != 1 ||
      sim.in_flight() != 1 ||
      s1.status != @sim.Running {
      println("BYTIME_BAD second history=\{sim_history_text(history)}")
      abort("bytime second")
    }
    let third = sim.step().unwrap()
    let s2 = sim.summary()
    if third.map(n => n.step) != [Some(WaitSeconds(90))] ||
      s2.attempted != 6 ||
      s2.nodes != 6 ||
      s2.terminals != 4 ||
      s2.live != 0 ||
      sim.in_flight() != 0 ||
      s2.status != @sim.Exhausted {
      println("BYTIME_BAD third history=\{sim_history_text(history)}")
      abort("bytime third")
    }
    for id in 0..<s2.nodes {
      replay_count += 1
      let path = sim.path(id).unwrap()
      let replay = @sim.try_informed(source, path).unwrap()
      let n = sim.try_node(id).unwrap().unwrap()
      if n.world.world != replay.world_snapshot() ||
        n.world.memories != replay.memories_snapshot() ||
        n.clock != replay.clock_status() {
        println(
          "BYTIME_BAD final replay history=\{sim_history_text(history)} id=\{id}",
        )
        abort("bytime final replay")
      }
    }
  }
  println("BYTIME_OK runs=\{run_count} node_replays=\{replay_count}")
}

///|
fn wrong_count_only_key(
  c : @engine.ClockStatus,
  k : @sim.Knowledge[Int32, Int32],
) -> String {
  // Deliberately violates the documented key contract: equal knowledge length
  // does not imply equal knowledge. This is a negative control, not an API bug.
  "\{c.current_time.to_epoch_minutes()}/\{c.carry_seconds}/\{c.jumps_used}/\{c.active_action_count}/\{c.memory_count}/\{c.history_epoch}/\{k.world}/\{k.memories.length()}"
}

///|
fn host_contract_negative_control() -> Unit {
  let source = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  let sim = @sim.start_informed(
    source,
    scenario_decide,
    order=ByDepth,
    state_key=Some(wrong_count_only_key),
    ranking=Some({ objective: @sim.Maximize, limit: 5, score: scenario_score, }),
    max_depth=6,
    max_steps=1000,
  ).unwrap()
  let s = sim.run().unwrap()
  if s.status != @sim.Exhausted ||
    s.nodes != 8 ||
    s.terminals != 1 ||
    s.attempted != 8 ||
    s.rejected != 1 ||
    s.merged != 2 ||
    sim.ranked().map(p => p.score) != [10L] ||
    sim.node(2).unwrap().status != @sim.Merged(1) {
    println(
      "CONTRACT_CONTROL_UNEXPECTED nodes=\{s.nodes} terminals=\{s.terminals} merged=\{s.merged}",
    )
    abort("contract control")
  }
  println(
    "HOST_CONTRACT_NEGATIVE_CONTROL_OK count-only key loses the [20,21] branch",
  )
}

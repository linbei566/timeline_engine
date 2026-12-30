///|
test "verify reports first witnesses, missing labels, undeclared endings and both kinds of dead end" {
  let source = @engine.TimelineEngine::start(toy_rules())
  let sim = @simulation.start(
    source,
    (_, w) => {
      match w {
        0 => Options([Act(1), Act(2), Act(3), Act(4), Act(5), Act(6)])
        1 | 7 => Terminal("pass")
        2 => Options([])
        3 => Options([Act(-1), WaitSeconds(-1)])
        4 => Options([Act(7)])
        _ => Terminal("surprise")
      }
    },
    max_steps=9,
    max_depth=2,
  ).unwrap()
  let labels = ["pass", "absent", "pass"]
  ignore(sim.step().unwrap())
  let early = sim.verify(labels, certified=true).unwrap()
  assert_eq(early.summary, sim.summary())
  assert_eq(early.summary.status, Running)
  assert_true(early.certified && !early.complete)
  assert_eq(early.endings.map(e => e.status), [Reachable(1), Unknown])
  assert_eq(early.dead_ends, [2])
  assert_eq(early.undeclared.map(e => e.label), ["dead-end", "surprise"])
  assert_eq(early.undeclared.map(e => e.status), [Reachable(2), Reachable(5)])
  let finished = sim.run().unwrap()
  let basic = sim.verify(labels).unwrap()
  assert_eq(basic.summary.status, Exhausted)
  assert_false(basic.certified || basic.complete)
  assert_eq(basic.endings[1].status, Unknown)
  let report = sim
    .verify(labels, certified=true, checks=[
      Invariant("no transient four", n => n.world != 4),
      Invariant("nonnegative", n => n.world >= 0),
      MissedWindow("late", n => {
        n.world >= 5 && n.clock.current_time > n.clock.origin
      }),
    ])
    .unwrap()
  assert_true(report.complete)
  assert_eq(report.summary, finished)
  assert_eq(report.dead_ends, [2, 3])
  assert_eq(report.rejected_only, [3])
  assert_eq(report.endings.map(e => e.status), [Reachable(1), Unreachable])
  assert_eq(
    report.violations.map(v => (v.name, v.id, v.count, v.missed_window)),
    [("no transient four", 4, 1, false), ("late", 5, 3, true)],
  )
  let path = sim.path(report.violations[0].id).unwrap()
  assert_eq(source.try_plan(path).unwrap().world_snapshot(), 4)
  assert_eq(early.dead_ends, [2])
  assert_eq(early.endings[1].status, Unknown)
  assert_eq(sim.summary(), finished)
  assert_true(
    Json(report)
    is {
      "complete": true,
      "endings": [
        { "label": "pass", "id": 1, "status": "reachable", .. },
        { "label": "absent", "id": Null, "status": "unreachable", .. },
      ],
      "rejected_only": [3],
      ..
    },
  )
}

///|
test "verify never upgrades a cut, an uncertified merge or an outstanding arrival into a proof" {
  let source = @engine.TimelineEngine::start(toy_rules())
  for
    (steps, depth, limit) in [
      (1, 1, @simulation.StepLimit),
      (10, 0, DepthLimit),
    ] {
    let sim = @simulation.start(
      source,
      (_, w) => {
        if w == 0 {
          Options([Act(-1), Act(1)])
        } else {
          Terminal("pass")
        }
      },
      max_steps=steps,
      max_depth=depth,
    ).unwrap()
    ignore(sim.run().unwrap())
    let report = sim
      .verify(["pass"], certified=true, checks=[
        Invariant("cut", n => n.status != Cut),
      ])
      .unwrap()
    assert_eq(report.summary.status, limit)
    assert_eq(report.endings[0].status, Unknown)
    assert_eq(report.cuts, [0])
    assert_eq(report.dead_ends, [])
    assert_eq(sim.path(report.violations[0].id), Some([]))
  }
  let unsafe_key = @simulation.start(
    source,
    (_, w) => if w == 0 { Options([Act(1)]) } else { Terminal("pass") },
    state_key=Some((_, _) => "same"),
    max_steps=1,
    max_depth=1,
    history=PathsOnly,
  ).unwrap()
  ignore(unsafe_key.run().unwrap())
  let report = unsafe_key
    .verify(["pass"], checks=[Invariant("must remain zero", n => n.world == 0)])
    .unwrap()
  assert_eq(report.summary.status, Exhausted)
  assert_eq(report.endings[0].status, Unknown)
  assert_eq(report.closed_loops, [])
  assert_eq(unsafe_key.path(report.violations[0].id), Some([Act(1)]))
  let sim = @simulation.start(
    source,
    (c, w) => {
      if w == 0 {
        Options([Act(1), Act(2)])
      } else if c.current_time == c.origin.try_add_minutes(1L).unwrap() {
        Options([WaitMinutes(if w == 1 { 9 } else { 2 })])
      } else {
        Terminal(if w == 1 { "slow" } else { "fast" })
      }
    },
    order=ByTime,
    max_steps=4,
    max_depth=2,
  ).unwrap()
  ignore(sim.step().unwrap())
  ignore(sim.step().unwrap())
  let early = sim.verify(["slow", "fast"], certified=true).unwrap()
  assert_eq(early.dead_ends, [])
  assert_eq(early.endings.map(e => e.status), [Unknown, Reachable(3)])
  assert_eq(sim.in_flight(), 1)
  ignore(sim.run().unwrap())
  assert_eq(sim.verify(["slow"]).unwrap().endings[0].status, Reachable(4))
}

///|
test "informed checks isolate callback snapshots and replay evidence through rewinds" {
  let source = @engine.TimelineEngine::start(clue_rules(), minute_jumps=true)
  let saved = source.save()
  for history in [@simulation.Full, PathsOnly, Every(2)] {
    let sim = @simulation.start_informed(
      source,
      (c, k) => {
        match (c.history_epoch, k.memories) {
          (0, []) => Options([Act(Observe(3))])
          (0, [3]) => Options([Act(Do(5)), Act(Do(7))])
          (0, _) => Options([JumpToTime(c.origin)])
          _ => Terminal("reset")
        }
      },
      history~,
      max_steps=5,
      max_depth=3,
    ).unwrap()
    let summary = sim.run().unwrap()
    let report = sim
      .verify(["reset"], certified=true, checks=[
        Invariant("private copy", n => {
          n.world.memories.clear()
          true
        }),
        Invariant("length", n => {
          n.world.memories.length() == n.clock.memory_count
        }),
        Invariant("forbidden memory", n => !n.world.memories.contains(7)),
        MissedWindow("too late", n => {
          n.world.world == 5 && n.clock.current_time > n.clock.origin
        }),
      ])
      .unwrap()
    assert_eq(report.violations.map(v => (v.name, v.id, v.count)), [
      ("forbidden memory", 3, 2),
      ("too late", 2, 1),
    ])
    assert_eq(report.endings[0].status, Reachable(4))
    let replay = @simulation.try_informed(
      source,
      sim.path(report.violations[0].id).unwrap(),
    ).unwrap()
    assert_eq(replay.memories_snapshot(), [3, 7])
    assert_eq(sim.node(5).unwrap().world.memories, [3, 7])
    assert_eq(sim.summary(), summary)
    assert_eq(source.save(), saved)
  }
}

///|
fn verification_graph() -> @engine.TimelineEngine[
  Int32,
  Int32,
  Int32,
  Int32,
  Unit,
] {
  let source = @engine.TimelineEngine::start({
    ..toy_rules(),
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    collect_live_memories: (_, _) => [],
  })
  source.enable_acceleration(
    @engine.AccelerationOptions::new(w => w, max_checkpoints=0),
  )
  source
}

///|
/// Independently compute non-empty transitive closure for every directed
/// graph on three vertices. Include isolates, self-loops and cycles with exits.
test "closed loops agree with all 512 three-vertex graphs" {
  let source = verification_graph()
  for mask in 0..<512 {
    let edges = Array::makei(9, i => (mask & (1 << i)) != 0)
    let reaches = edges.copy()
    for k in 0..<3 {
      for i in 0..<3 {
        for j in 0..<3 {
          if reaches[3 * i + k] && reaches[3 * k + j] {
            reaches[3 * i + j] = true
          }
        }
      }
    }
    // For each reachable cyclic vertex all successors must lead back.
    let expected = Array::make(3, 0)
    for i in 0..<3 {
      if (i == 0 || reaches[i]) && reaches[3 * i + i] {
        for j in 0..<3 {
          if reaches[3 * i + j] {
            if !reaches[3 * j + i] {
              expected[i] = 0
              break
            }
            expected[i] += 1 << j
          }
        }
      }
    }
    let sim = @simulation.start(
      source,
      (_, w) => {
        let choices = []
        for j in 0..<3 {
          if edges[w * 3 + j] {
            choices.push(@engine.Act(j))
          }
        }
        Options(choices)
      },
      state_key=Some((_, w) => w.to_string()),
      max_steps=9,
      max_depth=3,
    ).unwrap()
    assert_eq(sim.run().unwrap().status, Exhausted)
    let report = sim.verify(["dead-end"], certified=true).unwrap()
    let actual = Array::make(3, 0)
    for group in report.closed_loops {
      let edge = sim.node(group.id).unwrap()
      assert_true(group.members.contains(edge.parent.unwrap()))
      assert_true(edge.status is Merged(to) && group.members.contains(to))
      let entry = edge.parent.unwrap()
      let path = sim.path(entry).unwrap()
      assert_eq(group.cycle[0], group.id)
      for child in group.cycle {
        path.push(sim.node(child).unwrap().step.unwrap())
      }
      let replay = source.try_plan(path).unwrap()
      assert_eq(replay.world_snapshot(), sim.node(entry).unwrap().world)
      let mut bits = 0
      for id in group.members {
        bits += 1 << sim.node(id).unwrap().world
      }
      for id in group.members {
        let w = sim.node(id).unwrap().world
        assert_eq(actual[w], 0)
        actual[w] = bits
      }
    }
    assert_eq((mask, actual), (mask, expected))
  }
}

///|
test "closed loop checks wait for exhaustion and handle a long cycle iteratively" {
  let source = verification_graph()
  let partial = @simulation.start(
    source,
    (_, w) => {
      match w {
        0 => Options([Act(1), Act(2)])
        1 => Options([Act(1)])
        _ => Options([Act(w + 1)])
      }
    },
    state_key=Some((_, w) => w.to_string()),
    max_steps=4,
    max_depth=4,
  ).unwrap()
  assert_eq(partial.run().unwrap().status, StepLimit)
  assert_eq(partial.verify([], certified=true).unwrap().closed_loops, [])
  let n = 6000
  let sim = @simulation.start(
    source,
    (_, w) => Options([Act((w + 1) % n)]),
    state_key=Some((_, w) => w.to_string()),
    max_steps=n,
    max_depth=n,
    history=PathsOnly,
  ).unwrap()
  assert_eq(sim.run().unwrap().status, Exhausted)
  let report = sim.verify(["end"], certified=true).unwrap()
  assert_eq(report.closed_loops.length(), 1)
  assert_eq(report.closed_loops[0].members.length(), n)
  assert_eq(report.closed_loops[0].id, n)
  assert_eq(report.closed_loops[0].cycle.length(), n)
  assert_eq(sim.path(n).unwrap().length(), n)
  assert_eq(report.endings[0].status, Unreachable)
}

///|
test "verification preserves fatal errors and never counts dropped arrivals as rejections" {
  let base = toy_rules()
  let ev : @engine.ScheduledEvent[Int32] = {
    id: "collision",
    at: base.origin.try_add_minutes(5L).unwrap(),
    payload: 1,
  }
  let source = @engine.TimelineEngine::start({
    ..base,
    scheduled_events: w => if w == 9 { [ev, ev] } else { [] },
  })
  let sim = @simulation.start(
    source,
    (_, w) => {
      match w {
        0 => Options([Act(1), Act(2)])
        1 => Options([WaitMinutes(9)])
        _ => Options([Act(9)])
      }
    },
    order=ByTime,
    max_steps=4,
    max_depth=3,
  ).unwrap()
  assert_true(sim.run() is Err(EventIdConflict(_)))
  let report = sim.verify(["end"], certified=true).unwrap()
  assert_eq(report.summary.status, Failed)
  assert_true(report.failure is Some(EventIdConflict(_)))
  assert_eq(report.endings[0].status, Unknown)
  assert_eq(report.cuts, [2])
  assert_eq(report.rejected_only, [])
}

///|
test "verification returns compact-history inspection errors only when node checks need replay" {
  let mut allow = true
  let source = @engine.TimelineEngine::start({
    ..toy_rules(),
    prepare_action: (_, _, a) => {
      if allow {
        Ok({ duration_minutes: 1, committed_payload: a, })
      } else {
        Err("changed")
      }
    },
  })
  let sim = @simulation.start(
    source,
    (_, w) => if w == 0 { Options([Act(1)]) } else { Terminal("end") },
    history=PathsOnly,
    max_steps=1,
    max_depth=1,
  ).unwrap()
  let done = sim.run().unwrap()
  // Deliberately violate the stationary rule contract after the run.
  allow = false
  assert_eq(sim.verify(["end"]).unwrap().endings[0].status, Reachable(1))
  assert_eq(
    sim.verify([], checks=[Invariant("ok", _ => true)]),
    Err(ActionRejected("changed")),
  )
  assert_eq(sim.summary(), done)
}

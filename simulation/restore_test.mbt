///|
/// Check every legal pause, including a partially explored layer whose
/// successful arrivals have not been admitted yet.
test "every cutoff roundtrips without changing accounting or traversal order" {
  let rules = toy_rules()
  let source = @engine.TimelineEngine::start(rules)
  let moves = fn(
    c : @engine.ClockStatus,
    w : Int32,
  ) -> @simulation.Decision[Int32] {
    if w >= 3 {
      Terminal("arrived")
    } else if c.carry_seconds == 0 {
      Options([Act(w + 1), WaitSeconds(30), Act(-1), Act(w + 2)])
    } else {
      Options([Act(4), WaitSeconds(30)])
    }
  }
  let key = fn(c : @engine.ClockStatus, w : Int32) {
    w.to_string() + "/" + c.carry_seconds.to_string()
  }
  for history in [@simulation.Full, PathsOnly, Every(1), Every(0)] {
    for order in [@simulation.ByDepth, ByTime] {
      for depth in [-1, 1, 2, 5] {
        for limit in -1..<17 {
          let sim = @simulation.start(
            source,
            moves,
            order~,
            history~,
            state_key=Some(key),
            max_depth=depth,
            max_steps=limit,
          ).unwrap()
          while true {
            let p = sim.checkpoint("sample").unwrap()
            let next = @simulation.resume_search(
              p,
              s => @engine.TimelineEngine::load(rules, s),
              moves,
              profile="sample",
              state_key=Some(key),
            ).unwrap()
            assert_eq(next.summary(), sim.summary())
            assert_eq(next.frontier_ids(), sim.frontier_ids())
            assert_eq(next.checkpoint("sample"), Ok(p))
            if sim.summary().status != Running {
              for id in 0..<p.nodes.length() {
                assert_eq(next.try_node(id), sim.try_node(id))
              }
              break
            }
            assert_eq(next.step(), sim.step())
          }
        }
      }
    }
  }
}

///|
test "damaged parent, anchor, representative, ranking and budget cannot silently resume" {
  let rules = toy_rules()
  let decide = fn(
    _ : @engine.ClockStatus,
    w : Int32,
  ) -> @simulation.Decision[Int32] {
    if w == 2 {
      Terminal("found")
    } else {
      Options([Act(1), Act(1), Act(2)])
    }
  }
  let key = fn(_ : @engine.ClockStatus, w : Int32) { w.to_string() }
  let ranking : @simulation.Ranking[Int32, Int32] = {
    objective: Minimize,
    limit: 1,
    score: _ => Goal(1L),
  }
  let sim = @simulation.start(
    @engine.TimelineEngine::start(rules),
    decide,
    state_key=Some(key),
    ranking=Some(ranking),
    max_depth=3,
    max_steps=9,
    history=PathsOnly,
  ).unwrap()
  ignore(sim.step().unwrap())
  let p = sim.checkpoint("r").unwrap()
  let mut loads = 0
  let load = fn(data : @engine.SaveData[Int32, Int32]) {
    loads += 1
    @engine.TimelineEngine::load(rules, data)
  }
  let restore = fn(x : @simulation.Progress[Int32, Int32, Int32, Int32]) {
    @simulation.resume_search(
      x,
      load,
      decide,
      profile="r",
      state_key=Some(key),
      ranking=Some(ranking),
    )
  }
  let invalid = fn(
    x : @simulation.Progress[Int32, Int32, Int32, Int32],
  ) -> Unit raise {
    assert_true(restore(x) is Err(_))
  }
  let bad_parent = p.nodes.copy()
  bad_parent[1] = { ..bad_parent[1], parent: Some(1), }
  let bad_merge = p.nodes.copy()
  bad_merge[2] = { ..bad_merge[2], status: Merged(-1), }
  let bad_clock = p.nodes.copy()
  bad_clock[1] = {
    ..bad_clock[1],
    clock: { ..bad_clock[1].clock, carry_seconds: 61, },
  }
  let broken = {
    ..p.ranking.unwrap(),
    scores: [{ id: 1, score: 1L, goal: true, }],
  }
  invalid({ ..p, version: 2, })
  invalid({ ..p, profile: "other", })
  invalid({ ..p, nodes: bad_parent, })
  invalid({ ..p, nodes: bad_merge, })
  invalid({ ..p, nodes: bad_clock, })
  invalid({ ..p, frontier: [], })
  invalid({ ..p, status: Exhausted, })
  invalid({ ..p, ranking: Some(broken), })
  invalid({ ..p, ranking: None, })
  invalid({ ..p, anchors: [], })
  invalid({ ..p, anchors: [p.anchors[0], p.anchors[0]], })
  invalid({ ..p, seen: Some({ "0": 0 }), })
  invalid({ ..p, attempted: 2147483647, })
  assert_true(
    @simulation.resume_search(
      p,
      load,
      decide,
      profile="r",
      max_steps=8,
      state_key=Some(key),
      ranking=Some(ranking),
    )
    is Err(_),
  )
  assert_eq(loads, 0)
  invalid({ ..p, frontier: [{ ..p.frontier[0], save: p.anchors[0].save, }], })
  assert_eq(restore(p).unwrap().run(), sim.run())
  let done = sim.checkpoint("r").unwrap()
  assert_true(
    @simulation.resume_search(
      done,
      load,
      decide,
      profile="r",
      max_depth=4,
      state_key=Some(key),
      ranking=Some(ranking),
    )
    is Err(_),
  )
}

///|
test "checkpoint refuses failed runs and rejects corrupt arrivals" {
  let base = toy_rules()
  let duplicate : @engine.ScheduledEvent[Int32] = {
    id: "dup",
    at: base.origin.try_add_minutes(2L).unwrap(),
    payload: 2,
  }
  let bad = {
    ..base,
    scheduled_events: w => if w == 1 { [duplicate, duplicate] } else { [] },
  }
  let failed = @simulation.start(
    @engine.TimelineEngine::start(bad),
    (_, _) => Options([Act(1), WaitMinutes(3)]),
    max_steps=12,
    max_depth=4,
  ).unwrap()
  assert_true(failed.run() is Err(_))
  assert_true(failed.checkpoint("r") is Err(_))
  let decide = fn(
    _ : @engine.ClockStatus,
    _ : Int32,
  ) -> @simulation.Decision[Int32] {
    Options([WaitSeconds(1), WaitSeconds(2), WaitSeconds(3)])
  }
  let sim = @simulation.start(
    @engine.TimelineEngine::start(base),
    decide,
    max_steps=12,
    max_depth=4,
    order=ByTime,
  ).unwrap()
  ignore(sim.step().unwrap())
  let p = sim.checkpoint("valid").unwrap()
  let first = p.arrivals[0]
  for
    broken in [
      first,
      { ..first, serial: 0, },
      { ..first, parent: 10, serial: p.arrivals[1].serial, },
      { ..first, serial: p.arrivals[1].serial, save: p.frontier[0].save, },
    ] {
    assert_true(
      @simulation.resume_search(
        { ..p, arrivals: [first, broken], },
        s => @engine.TimelineEngine::load(base, s),
        decide,
        profile="valid",
      )
      is Err(_),
    )
  }
}

///|
test "ByTime checks pending edge counters before loading any session" {
  let rules = {
    ..toy_rules(),
    collect_live_memories: (_, rec) => [rec.payload, rec.payload + 10],
  }
  let source = @engine.TimelineEngine::start(rules)
  ignore(source.act(1).unwrap())
  ignore(
    source.jump_to_date(rules.origin.date().try_add_days(1).unwrap()).unwrap(),
  )
  let decide = fn(
    _ : @engine.ClockStatus,
    _ : Int32,
  ) -> @simulation.Decision[Int32] {
    Options([WaitSeconds(1), Act(2)])
  }
  let sim = @simulation.start(
    source,
    decide,
    order=ByTime,
    max_depth=1,
    max_steps=2,
  ).unwrap()
  ignore(sim.step().unwrap())
  let p = sim.checkpoint("counts").unwrap()
  let a = p.arrivals[0]
  let mut loads = 0
  let restore = fn(x : @simulation.Progress[Int32, Int32, Int32, Int32]) {
    @simulation.resume_search(
      x,
      data => {
        loads += 1
        @engine.TimelineEngine::load(rules, data)
      },
      decide,
      profile="counts",
    )
  }
  // Each save is valid in isolation but cannot follow this parent in one move.
  ignore(source.act(2).unwrap())
  ignore(source.act(3).unwrap())
  for
    save in [
      { ..a.save, memories: [], },
      { ..a.save, jumps_used: 0, },
      { ..a.save, jumps_used: 3, },
      { ..a.save, active_actions: [], next_seq: 1, },
      source.save(),
    ] {
    assert_true(@engine.TimelineEngine::load(rules, save) is Ok(_))
    assert_true(
      restore({ ..p, arrivals: [{ ..a, save, }], }) is Err(CorruptedSave(_)),
    )
  }
  assert_eq(loads, 0)
  // An action may grant multiple memories, even on a branch already in flight.
  let resumed = restore(p).unwrap()
  assert_eq(resumed.step(), sim.step())
  let done = resumed.checkpoint("counts").unwrap()
  assert_eq(restore(done).unwrap().summary(), sim.summary())
  let child = done.nodes[2]
  for count in [0, 3] {
    done.nodes[2] = {
      ..child,
      clock: { ..child.clock, active_action_count: count, },
    }
    assert_true(restore(done) is Err(CorruptedSave(_)))
  }
}

///|
test "ByTime accepts both a final forward jump and a wait at the jump counter limit" {
  let rules = { ..toy_rules(), max_jumps: None, }
  let seed = @engine.TimelineEngine::start(rules).save()
  let tomorrow = rules.origin.date().try_add_days(1).unwrap()
  for
    (used, step) in [
      (2147483646, @engine.JumpToDate(tomorrow)),
      (2147483647, WaitMinutes(1)),
    ] {
    let source = @engine.TimelineEngine::load(rules, {
      ..seed,
      jumps_used: used,
    }).unwrap()
    let decide = fn(
      _ : @engine.ClockStatus,
      _ : Int32,
    ) -> @simulation.Decision[Int32] {
      Options([WaitSeconds(1), step])
    }
    let sim = @simulation.start(
      source,
      decide,
      order=ByTime,
      max_depth=1,
      max_steps=2,
    ).unwrap()
    ignore(sim.step().unwrap())
    let p = sim.checkpoint("limit").unwrap()
    assert_eq(p.arrivals[0].save.jumps_used, 2147483647)
    let restored = @simulation.resume_search(
      p,
      data => @engine.TimelineEngine::load(rules, data),
      decide,
      profile="limit",
    ).unwrap()
    assert_eq(restored.step(), sim.step())
  }
}

///|
test "Every keeps the anchor of a cut parent before and after its child settles" {
  let rules = toy_rules()
  let decide = fn(
    c : @engine.ClockStatus,
    _ : Int32,
  ) -> @simulation.Decision[Int32] {
    match c.carry_seconds {
      0 => Options([WaitSeconds(1), WaitSeconds(2)])
      1 => Options([WaitSeconds(4), WaitSeconds(5)])
      _ => Terminal("end")
    }
  }
  let sim = @simulation.start(
    @engine.TimelineEngine::start(rules),
    decide,
    order=ByTime,
    history=Every(1),
    max_depth=3,
    max_steps=3,
  ).unwrap()
  let restore = fn(p : @simulation.Progress[Int32, Int32, Int32, Int32]) {
    @simulation.resume_search(
      p,
      data => @engine.TimelineEngine::load(rules, data),
      decide,
      profile="cut",
    )
  }
  ignore(sim.step().unwrap())
  ignore(sim.step().unwrap())
  let pending = sim.checkpoint("cut").unwrap()
  assert_eq(pending.nodes[1].status, Cut)
  assert_eq(pending.nodes[2].parent, Some(0))
  assert_eq(pending.arrivals[0].parent, 1)
  assert_eq(restore(pending).unwrap().run(), sim.run())
  let done = sim.checkpoint("cut").unwrap()
  assert_eq(done.nodes[3].parent, Some(1))
  assert_eq(restore(done).unwrap().try_node(3), sim.try_node(3))
  for p in [pending, done] {
    let anchors = p.anchors.filter(a => a.id != 1)
    assert_true(restore({ ..p, anchors, }) is Err(CorruptedSave(_)))
  }
}

///|
test "Every accepts cut leaves with rejected moves and untouched siblings" {
  let rules = toy_rules()
  let decide = fn(
    _ : @engine.ClockStatus,
    w : Int32,
  ) -> @simulation.Decision[Int32] {
    if w == 0 {
      Options([Act(1), Act(2)])
    } else {
      Options([Act(-1), Act(3)])
    }
  }
  let sim = @simulation.start(
    @engine.TimelineEngine::start(rules),
    decide,
    history=Every(1),
    max_depth=3,
    max_steps=3,
  ).unwrap()
  assert_eq(sim.run().unwrap().rejected, 1)
  let p = sim.checkpoint("leaves").unwrap()
  assert_eq(p.nodes.map(n => n.status), [Expanded, Cut, Cut])
  assert_eq(p.anchors.map(a => a.id), [0, 1])
  let restored = @simulation.resume_search(
    p,
    data => @engine.TimelineEngine::load(rules, data),
    decide,
    profile="leaves",
  ).unwrap()
  assert_eq(restored.checkpoint("leaves"), Ok(p))
}

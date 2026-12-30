///|
/// Arrivals paid for before the pause tie with new moves at minute five.
/// The other pending move settles at minute eight after the budget is spent.
test "ByTime resume preserves attempt order, keys and bounded rankings across ties" {
  let rules = travel_rules(fn(from, to) {
    match (from, to) {
      (0, 4 | 5) => 5
      (0, 8) => 8
      (0, _) => 1
      _ => 4
    }
  })
  let source = @engine.TimelineEngine::start(rules)
  ignore(source.advance_seconds(37).unwrap())
  let mut keys = 0
  let mut decisions = 0
  let mut scores = 0
  let decide = fn(
    _ : @engine.ClockStatus,
    w : Int32,
  ) -> @simulation.Decision[Int32] {
    decisions += 1
    match w {
      0 =>
        Options([
          Act(4),
          Act(2),
          WaitMinutes(-1),
          Act(5),
          Act(1),
          Act(8),
          Act(9),
        ])
      1 => Options([Act(2), Act(4), Act(6), Act(7)])
      _ => Terminal("end")
    }
  }
  let key = fn(_ : @engine.ClockStatus, w : Int32) {
    keys += 1
    w.to_string()
  }
  let high = 9223372036854775807L
  let low = -9223372036854775808L
  let ranking : @simulation.Ranking[Int32, Int32] = {
    objective: Maximize,
    limit: 3,
    score: fn(n) {
      scores += 1
      match n.world {
        2 | 6 | 8 => Goal(high)
        9 => Fallback(low)
        _ => Goal(n.world.to_int64())
      }
    },
  }
  let restore = fn(p : @simulation.Progress[Int32, Int32, Int32, Int32]) {
    @simulation.resume_search(
      p,
      data => @engine.TimelineEngine::load(rules, data),
      decide,
      profile="ferries",
      state_key=Some(key),
      ranking=Some(ranking),
    ).unwrap()
  }
  let sim = @simulation.start(
    source,
    decide,
    order=ByTime,
    max_steps=11,
    max_depth=2,
    state_key=Some(key),
    ranking=Some(ranking),
  ).unwrap()
  assert_eq(sim.step().unwrap().map(n => n.world), [2, 1, 9])
  let p = sim.checkpoint("ferries").unwrap()
  let next = restore(p)
  assert_eq((keys, decisions, scores), (4, 4, 2))
  assert_eq(next.summary(), sim.summary())
  assert_eq(next.summary().last_rejection, Some(NegativeDuration))
  assert_eq(next.frontier_ids(), [2])
  assert_eq(next.in_flight(), 3)
  assert_eq(next.ranked(), sim.ranked())
  assert_eq(next.ranked().map(plan => plan.score), [high, low])
  assert_false(next.best().unwrap().complete)
  // Both simulations must own their keys independently of the export.
  p.seen.unwrap().clear()
  p.ranking.unwrap().scores.clear()
  let batch = next.step().unwrap()
  assert_eq(batch, sim.step().unwrap())
  assert_eq(batch.map(n => n.world), [4, 5, 2, 4, 6, 7])
  assert_eq(batch[2].status, Merged(1))
  assert_eq(batch[3].status, Merged(4))
  assert_eq(next.frontier_ids(), [])
  assert_eq(next.in_flight(), 1)
  assert_eq(next.summary().attempted, 11)
  let before = (keys, decisions, scores)
  let final_leg = restore(next.checkpoint("ferries").unwrap())
  assert_eq((keys, decisions, scores), before)
  assert_eq(final_leg.step(), sim.step())
  assert_eq(final_leg.summary(), sim.summary())
  assert_eq(final_leg.summary().status, Exhausted)
  assert_eq(final_leg.terminal_ids(), sim.terminal_ids())
  assert_eq(final_leg.ranked(), sim.ranked())
  assert_eq(final_leg.ranked().map(plan => plan.id), [1, 10, 8])
  assert_true(final_leg.best().unwrap().complete)
  // Both runs classify the same final arrival just once.
  let (k, d, s) = before
  assert_eq((keys, decisions, scores), (k + 2, d + 2, s + 2))
}

///|
/// Pause on every layer, including the unexpanded root and the finished tree.
/// Engine load resets its own epoch. Search callbacks must still see the
/// number of actual rewinds on each witness.
test "informed checkpoints preserve replay anchors, observations and path epochs" {
  let rules = clue_rules()
  let t = rules.origin
  let source = @engine.TimelineEngine::start(rules, minute_jumps=true)
  source.enable_acceleration(@engine.AccelerationOptions::new(w => w))
  ignore(source.act(7).unwrap())
  ignore(source.jump_to_time(t).unwrap())
  ignore(source.advance_seconds(37).unwrap())
  let saved = source.save()
  let mut calls = 0
  let decide = fn(
    c : @engine.ClockStatus,
    k : @simulation.Knowledge[Int32, Int32],
  ) -> @simulation.Decision[@simulation.Move[Int32, Int32]] {
    calls += 1
    match (c.history_epoch, k.world, k.memories) {
      (0, 0, [7]) => Options([Act(Do(1)), Act(Do(2))])
      (0, _, [7, _]) => Options([JumpToTime(t)])
      (1, 0, [7, _]) if c.current_time == t => Options([WaitSeconds(65)])
      (1, 0, [7, clue]) if c.carry_seconds == 5 =>
        Options([Act(Observe(10 + clue))])
      (1, 0, [7, _, _]) => Options([JumpToTime(t)])
      (2, 0, [7, 1, 11]) => Terminal("left")
      (2, 0, [7, 2, 12]) => Terminal("right")
      _ => Terminal("unexpected")
    }
  }
  let ranking : @simulation.Ranking[
    @simulation.Knowledge[Int32, Int32],
    @simulation.Move[Int32, Int32],
  ] = {
    objective: Minimize,
    limit: 1,
    score: fn(n) {
      calls += 1
      Goal(n.world.memories[1].to_int64())
    },
  }
  let reference = @simulation.start_informed(
    source,
    decide,
    max_steps=10,
    max_depth=5,
    ranking=Some(ranking),
  ).unwrap()
  let batches = []
  while reference.summary().status == Running {
    batches.push(reference.step().unwrap())
  }
  assert_eq(batches.length(), 5)
  assert_eq(batches[4].map(n => n.status), [Terminal("left"), Terminal("right")])
  for
    (history, retained) in [
      (@simulation.Full, 11),
      (PathsOnly, 1),
      (Every(2), 5),
    ] {
    let mut sim = @simulation.start_informed(
      source,
      decide,
      history~,
      max_steps=5,
      max_depth=3,
      ranking=Some(ranking),
    ).unwrap()
    for layer in 0..<(batches.length() + 1) {
      let before = calls
      let p = sim.checkpoint("clues").unwrap()
      assert_eq(
        (p.max_depth, p.max_steps),
        if layer <= 2 {
          (3, 5)
        } else {
          (5, 10)
        },
      )
      let more = layer == 2
      let mut loads = 0
      let restored = @simulation.resume_informed(
        p,
        fn(data) {
          loads += 1
          @engine.TimelineEngine::load(rules, data, minute_jumps=true)
        },
        decide,
        profile="clues",
        max_steps=if more { 10 } else { p.max_steps },
        max_depth=if more { 5 } else { p.max_depth },
        ranking=Some(ranking),
      ).unwrap()
      assert_eq(loads, p.frontier.length() + p.anchors.length())
      assert_eq(restored.summary(), sim.summary())
      assert_eq(restored.frontier_ids(), sim.frontier_ids())
      assert_eq(restored.retained_worlds(), sim.retained_worlds())
      for id in 0..<p.nodes.length() {
        assert_eq(restored.try_node(id), sim.try_node(id))
        assert_eq(restored.path(id), sim.path(id))
      }
      assert_eq(calls, before)
      sim = restored
      if layer < batches.length() {
        assert_eq(sim.step().unwrap(), batches[layer])
      }
    }
    assert_eq(sim.retained_worlds(), retained)
    assert_eq(sim.run(), Ok(reference.summary()))
    assert_eq(sim.best(), reference.best())
    assert_eq(sim.terminal_ids(), reference.terminal_ids())
    for id in 0..<reference.summary().nodes {
      assert_eq(sim.node(id), reference.node(id))
    }
  }
  assert_eq(source.save(), saved)
}

///|
test "resuming a paid arrival remembers earlier cuts, including after completion" {
  let rules = toy_rules()
  let source = @engine.TimelineEngine::start(rules)
  let decide = fn(
    c : @engine.ClockStatus,
    _ : Int32,
  ) -> @simulation.Decision[Int32] {
    match c.carry_seconds {
      0 => Options([WaitSeconds(1), WaitSeconds(2)])
      1 => Options([WaitSeconds(3)])
      _ => Terminal("late")
    }
  }
  let restore = fn(p : @simulation.Progress[Int32, Int32, Int32, Int32]) {
    @simulation.resume_search(
      p,
      data => @engine.TimelineEngine::load(rules, data),
      decide,
      profile="cuts",
    ).unwrap()
  }
  for
    (depth, budget, expected) in [
      (1, 3, @simulation.DepthLimit),
      (2, 2, StepLimit),
    ] {
    let sim = @simulation.start(
      source,
      decide,
      order=ByTime,
      history=PathsOnly,
      max_depth=depth,
      max_steps=budget,
    ).unwrap()
    assert_eq(sim.step().unwrap()[0].status, Cut)
    assert_eq(sim.summary().status, Running)
    let pending = restore(sim.checkpoint("cuts").unwrap())
    assert_eq(pending.in_flight(), 1)
    assert_eq(pending.run().unwrap().status, expected)
    assert_eq(pending.summary(), sim.run().unwrap())
    let done = restore(pending.checkpoint("cuts").unwrap())
    assert_eq(done.step(), Ok([]))
    assert_eq(done.summary(), sim.summary())
    assert_eq(done.node(1).unwrap().status, Cut)
    assert_eq(done.terminal_ids(), [2])
  }
}

///|
test "exported mutable payloads stay isolated across checkpoint and restore" {
  let origin = toy_rules().origin
  let rules : @engine.StoryRules[
    Array[Int32],
    Array[Int32],
    Unit,
    Array[Int32],
    Array[Int32],
  ] = {
    story_id: "sim.mutable.progress",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => [],
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: (w, r) => {
      w.push(r.payload[0])
      { world: w, summary: "", }
    },
    collect_live_memories: (_, r) => [r.payload],
    observe_world: (_, _, o) => {
      let fact = o.copy()
      o[0] = -1
      Ok({ fact_id: "read", summary: "", memories: [fact], })
    },
    can_arrive: (_, _) => Ok(()),
  }
  let copy = fn(xs : Array[Int32]) { xs.copy() }
  let source = @engine.TimelineEngine::start(
    rules,
    clone_action=Some(copy),
    clone_memory=Some(copy),
  )
  ignore(source.act([7]).unwrap())
  let decide = fn(
    _ : @engine.ClockStatus,
    k : @simulation.Knowledge[Array[Int32], Array[Int32]],
  ) -> @simulation.Decision[@simulation.Move[Array[Int32], Array[Int32]]] {
    match k.memories {
      [[7]] => Options([Act(Observe([2])), Act(Do([3]))])
      [[7], [2]] => Options([Act(Observe([4]))])
      _ => Terminal("done")
    }
  }
  for history in [@simulation.Full, PathsOnly] {
    let sim = @simulation.start_informed(
      source,
      decide,
      order=ByTime,
      history~,
      max_steps=3,
      max_depth=2,
      clone_world=Some(copy),
      clone_action=Some(copy),
      clone_memory=Some(copy),
      clone_observation=Some(copy),
    ).unwrap()
    ignore(sim.step().unwrap())
    let p = sim.checkpoint("mutable").unwrap()
    let restored = @simulation.resume_informed(
      p,
      data => {
        @engine.TimelineEngine::load(
          rules,
          data,
          clone_action=Some(copy),
          clone_memory=Some(copy),
        )
      },
      decide,
      profile="mutable",
      clone_world=Some(copy),
      clone_action=Some(copy),
      clone_memory=Some(copy),
      clone_observation=Some(copy),
    ).unwrap()
    if p.nodes[1].view is Some(k) {
      k.world[0] = -1
      k.memories[1][0] = -1
    }
    if p.nodes[1].step is Some(Act(Observe(o))) {
      o[0] = -1
    }
    if p.frontier[0].moves[0] is Act(Observe(o)) {
      o[0] = -1
    }
    if p.arrivals[0].step is Act(Do(a)) {
      a[0] = -1
    }
    let saves = [p.frontier[0].save, p.arrivals[0].save]
    for anchor in p.anchors {
      saves.push(anchor.save)
    }
    for data in saves {
      data.active_actions[0].payload[0] = -1
      data.memories[0][0] = -1
    }
    p.frontier[0].moves.clear()
    for current in [sim, restored] {
      assert_eq(current.node(1).unwrap().world.world, [7])
      assert_eq(current.node(1).unwrap().world.memories, [[7], [2]])
      let early = current.step().unwrap()[0]
      assert_eq(early.world.world, [7])
      assert_eq(early.world.memories, [[7], [2], [4]])
      assert_eq(
        current.path(early.id),
        Some([Act(Observe([2])), Act(Observe([4]))]),
      )
      let late = current.step().unwrap()[0]
      assert_eq(late.world.world, [7, 3])
      assert_eq(late.world.memories, [[7], [3]])
      assert_eq(current.path(late.id), Some([Act(Do([3]))]))
      assert_eq(current.summary().status, Exhausted)
    }
  }
  assert_eq(source.memories_snapshot(), [[7]])
}

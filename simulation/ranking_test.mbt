///|
test "ranked terminals respect both Int64 extrema, outcome class and stable top-k ties" {
  let source = @engine.TimelineEngine::start(toy_rules())
  let low = -9223372036854775808L
  let high = 9223372036854775807L
  for objective in [@simulation.Minimize, Maximize] {
    for limit in [1, 3, 7, 2147483647] {
      let calls = []
      let sim = @simulation.start(
        source,
        fn(_, w) {
          match w {
            0 =>
              Options([
                Act(-1),
                Act(1),
                Act(1),
                Act(2),
                Act(3),
                Act(4),
                Act(5),
                Act(6),
                Act(7),
                Act(8),
              ])
            8 => Options([Act(9), Act(10)])
            _ => Terminal("done")
          }
        },
        max_depth=2,
        max_steps=12,
        state_key=Some((_, w) => w.to_string()),
        ranking=Some({
          objective,
          limit,
          score: fn(n) {
            calls.push(n.id)
            match n.world {
              1 => Fallback(high)
              2 => Fallback(low)
              3 => Ignore
              7 => Goal(low)
              10 => Goal(high)
              _ => Goal(0L)
            }
          },
        }),
      ).unwrap()
      assert_eq(sim.best(), None)
      ignore(sim.step().unwrap())
      assert_eq(sim.summary().status, Running)
      let interim = sim.best().unwrap()
      assert_false(interim.complete)
      assert_eq(sim.ranked()[0], interim)
      assert_eq(interim.id, if objective == Minimize { 8 } else { 5 })
      ignore(sim.step().unwrap())
      assert_eq(sim.summary().status, Exhausted)
      assert_eq(sim.summary().rejected, 1)
      assert_eq(sim.summary().merged, 1)
      // Node 10 ties the score of three earlier, shorter goals.
      let expected = if objective == Minimize {
        [8, 5, 6, 7, 10, 11, 3, 1]
      } else {
        [11, 5, 6, 7, 10, 8, 1, 3]
      }
      let results = sim.ranked()
      assert_eq(results.map(p => p.id), expected[:limit.min(8)].to_owned())
      assert_eq(sim.best(), Some(results[0]))
      assert_false(interim.complete)
      for p in results {
        assert_true(p.complete)
        assert_eq(p.goal, p.id != 1 && p.id != 3)
        assert_eq(
          p.score,
          match p.id {
            1 | 11 => high
            3 | 8 => low
            _ => 0L
          },
        )
        let replay = source.try_plan(p.steps).unwrap()
        let node = sim.node(p.id).unwrap()
        assert_eq(replay.world_snapshot(), node.world)
        assert_eq(replay.clock_status(), node.clock)
      }
      // Rejections, merges and live nodes never score. Queries never rescore.
      assert_eq(calls, [1, 3, 4, 5, 6, 7, 8, 10, 11])
    }
  }
  assert_eq(source.active_action_count(), 0)
}

///|
test "a shorter equal-score route wins only when it arrives in ByTime order" {
  let rules = toy_rules()
  let source = @engine.TimelineEngine::start(rules)
  let minute = rules.origin.try_add_minutes(1L).unwrap()
  let sim = @simulation.start(
    source,
    fn(c, _) {
      if c.current_time == rules.origin {
        Options([WaitMinutes(5), WaitMinutes(1)])
      } else if c.current_time == minute {
        Options([WaitMinutes(1)])
      } else {
        Terminal("done")
      }
    },
    order=ByTime,
    max_depth=2,
    max_steps=3,
    state_key=Some((c, _) => {
      if c.current_time > minute {
        "end"
      } else {
        c.current_time.format()
      }
    }),
    ranking=Some({ objective: Minimize, limit: 1, score: _ => Goal(0L), }),
  ).unwrap()
  ignore(sim.step().unwrap())
  assert_eq(sim.best(), None)
  ignore(sim.step().unwrap())
  let early = sim.best().unwrap()
  assert_false(early.complete)
  assert_eq(early.steps, [WaitMinutes(1), WaitMinutes(1)])
  assert_eq(sim.in_flight(), 1)
  ignore(sim.step().unwrap())
  let late = sim.best().unwrap()
  assert_true(late.complete)
  assert_eq(late.steps, [WaitMinutes(5)])
  assert_true(late.id > early.id)
  assert_eq(sim.ranked(), [late])
}

///|
test "terminal root, ignored outcomes, absent and disabled rankings" {
  let source = @engine.TimelineEngine::start(toy_rules())
  let plain = @simulation.start(
    source,
    (_, _) => Terminal("root"),
    max_depth=0,
    max_steps=0,
  ).unwrap()
  assert_eq(plain.best(), None)
  assert_eq(plain.ranked(), [])
  for limit in [-1, 0, 1, 2] {
    let mut calls = 0
    let sim = @simulation.start(
      source,
      (_, _) => Options([]),
      max_depth=0,
      max_steps=0,
      ranking=Some({
        limit,
        objective: Minimize,
        score: fn(n) {
          calls += 1
          if limit == 2 && n.status == Terminal("dead-end") {
            Fallback(-12L)
          } else {
            Ignore
          }
        },
      }),
    ).unwrap()
    assert_eq(calls, if limit > 0 { 1 } else { 0 })
    if limit == 2 {
      let p = sim.best().unwrap()
      assert_eq((p.id, p.score, p.goal, p.complete), (0, -12L, false, true))
      assert_eq(p.steps, [])
      assert_eq(sim.ranked(), [p])
    } else {
      assert_eq(sim.best(), None)
      assert_eq(sim.ranked(), [])
    }
  }
}

///|
test "fallback witnesses stay provisional after step and depth cuts or engine failures" {
  let rules = toy_rules()
  let event : @engine.ScheduledEvent[Int32] = {
    id: "collision",
    at: rules.origin.try_add_minutes(5L).unwrap(),
    payload: 1,
  }
  let source = @engine.TimelineEngine::start({
    ..rules,
    scheduled_events: w => if w == 9 { [event, event] } else { [] },
  })
  for
    (depth, steps, expected) in [
      (1, 4, @simulation.DepthLimit),
      (3, 1, StepLimit),
      (3, 4, Failed),
    ] {
    let sim = @simulation.start(
      source,
      fn(_, w) {
        match w {
          0 => Options([Act(1), Act(2)])
          1 => Terminal("loss")
          _ => Options([Act(9)])
        }
      },
      max_depth=depth,
      max_steps=steps,
      ranking=Some({
        objective: Maximize,
        limit: 2,
        score: n => Fallback(n.world.to_int64()),
      }),
    ).unwrap()
    ignore(sim.step().unwrap())
    if expected == Failed {
      assert_true(sim.step() is Err(EventIdConflict(_)))
    }
    assert_eq(sim.summary().status, expected)
    let p = sim.best().unwrap()
    assert_eq((p.goal, p.score, p.complete), (false, 1L, false))
    assert_eq(p.steps, [Act(1)])
    assert_eq(sim.ranked(), [p])
  }
}

///|
test "ranking isolates mutable scorer inputs and returned action paths" {
  let origin = toy_rules().origin
  let rules : @engine.StoryRules[Array[Int32], Array[Int32], Unit, Unit, Unit] = {
    story_id: "sim.ranking",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => [],
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: (_, rec) => { world: rec.payload.copy(), summary: "", },
    collect_live_memories: (_, _) => [],
    observe_world: (_, _, _) => Err("unused"),
    can_arrive: (_, _) => Ok(()),
  }
  let clone = fn(a : Array[Int32]) { a.copy() }
  let source = @engine.TimelineEngine::start(rules, clone_action=Some(clone))
  source.enable_acceleration(@engine.AccelerationOptions::new(clone))
  let sim = @simulation.start(
    source,
    (_, w) => {
      if w.is_empty() {
        Options([Act([2]), Act([4])])
      } else {
        Terminal("ok")
      }
    },
    max_depth=1,
    max_steps=2,
    clone_world=Some(clone),
    clone_action=Some(clone),
    ranking=Some({
      objective: Maximize,
      limit: 1,
      score: fn(n) {
        let score = n.world[0].to_int64()
        n.world.clear()
        if n.step is Some(Act(a)) {
          a.clear()
        }
        Goal(score)
      },
    }),
  ).unwrap()
  ignore(sim.step().unwrap())
  let results = sim.ranked()
  let best = sim.best().unwrap()
  if results[0].steps[0] is Act(a) {
    a.clear()
  }
  results.clear()
  assert_eq(best.steps, [Act([4])])
  best.steps.clear()
  let fresh = sim.best().unwrap()
  assert_eq(fresh.steps, [Act([4])])
  assert_eq(sim.ranked(), [fresh])
  assert_eq(sim.node(fresh.id).unwrap().world, [4])
  assert_eq(source.try_plan(fresh.steps).unwrap().world_snapshot(), [4])
  assert_eq(source.world_snapshot(), [])
}

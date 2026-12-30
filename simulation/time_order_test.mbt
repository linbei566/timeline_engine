///|
/// A destination is the action payload. Story rules determine travel time
/// from both endpoints.
fn travel_rules(
  minutes : (Int32, Int32) -> Int32,
) -> @engine.StoryRules[Int32, Int32, Int32, Int32, Unit] {
  {
    ..toy_rules(),
    prepare_action: fn(from, _, to) {
      Ok({ duration_minutes: minutes(from, to), committed_payload: to, })
    },
  }
}

///|
test "time order settles a five-leg walk before the direct boat and keeps both witnesses" {
  let rules = travel_rules(fn(from, to) {
    if from == 0 && to == 5 {
      60
    } else {
      5
    }
  })
  let decide = fn(
    _ : @engine.ClockStatus,
    w : Int32,
  ) -> @simulation.Decision[Int32] {
    match w {
      0 => Options([Act(5), Act(1)])
      5 => Terminal("shore")
      _ => Options([Act(w + 1)])
    }
  }
  for accelerated in [true, false] {
    let source = @engine.TimelineEngine::start(rules)
    if accelerated {
      source.enable_acceleration(@engine.AccelerationOptions::new(fn(w) { w }))
    }
    ignore(source.advance_seconds(37).unwrap())
    let saved = source.save()
    let stats = source.acceleration_stats()
    let wave = @simulation.start(
      source,
      decide,
      order=ByTime,
      max_depth=5,
      max_steps=6,
      state_key=Some(fn(_, w) { w.to_string() }),
    ).unwrap()
    for minutes in [5L, 10L, 15L, 20L, 25L, 60L] {
      let layer = wave.step().unwrap()
      assert_eq(layer.length(), 1)
      let n = layer[0]
      assert_eq(
        n.clock.current_time,
        rules.origin.try_add_minutes(minutes).unwrap(),
      )
      assert_eq(n.clock.carry_seconds, 37)
      let replay = source.try_plan(wave.path(n.id).unwrap()).unwrap()
      assert_eq(n.world, replay.world_snapshot())
      assert_eq(n.clock, replay.clock_status())
    }
    // The boat arrives later but uses fewer steps. Neither arrival dominates.
    let ends = wave.terminal_ids()
    assert_eq(ends.length(), 2)
    assert_eq(
      wave.path(ends[0]),
      Some([Act(1), Act(2), Act(3), Act(4), Act(5)]),
    )
    assert_eq(wave.path(ends[1]), Some([Act(5)]))
    assert_eq(wave.summary().depth, 5)
    assert_eq(wave.summary().status, Exhausted)
    let default_wave = @simulation.start(
      source,
      decide,
      max_depth=5,
      max_steps=6,
    ).unwrap()
    assert_eq(default_wave.step().unwrap().map(n => n.world), [5, 1])
    assert_eq(source.acceleration_stats(), stats)
    assert_eq(source.save(), saved)
  }
}

///|
test "an early depth cut does not hide later shallower paths or claim a key on enqueue" {
  let rules = travel_rules(fn(from, to) {
    match (from, to) {
      (0, 7) => 60
      (0, 2) => 2
      (0, 3) => 7
      (2, 7) => 20
      (3, 7) => 65
      _ => 5
    }
  })
  let source = @engine.TimelineEngine::start(rules)
  let wave = @simulation.start(
    source,
    fn(_, w) {
      match w {
        0 => Options([Act(7), Act(1), Act(2), Act(3)])
        7 => Options([Act(9)])
        9 => Terminal("exit")
        _ => Options([Act(7)])
      }
    },
    order=ByTime,
    max_depth=2,
    max_steps=9,
    state_key=Some(fn(_, w) { w.to_string() }),
  ).unwrap()
  // The 22-minute arrival is generated before the 10-minute one.
  let arrivals = []
  for m in [2L, 5L, 7L, 10L, 22L, 60L, 65L, 72L] {
    let layer = wave.step().unwrap()
    assert_eq(layer.length(), 1)
    let n = layer[0]
    assert_eq(n.clock.current_time, rules.origin.try_add_minutes(m).unwrap())
    if n.world == 7 {
      arrivals.push(n)
    }
  }
  assert_eq(arrivals[0].status, Cut)
  assert_eq(arrivals[1].status, Merged(arrivals[0].id))
  assert_eq(wave.path(arrivals[1].id), Some([Act(2), Act(7)]))
  assert_eq(wave.node(arrivals[2].id).unwrap().status, Expanded)
  assert_true(arrivals[3].status is Merged(_))
  assert_eq(wave.summary().merged, 2)
  assert_eq(wave.summary().status, DepthLimit)
  let goals = wave.terminal_ids()
  assert_eq(goals.length(), 1)
  assert_eq(wave.path(goals[0]), Some([Act(7), Act(9)]))
}

///|
test "waits and actions share a closing gate and equal arrivals keep generation order" {
  let base = toy_rules()
  let close = base.origin.try_add_minutes(5L).unwrap()
  for order in [@engine.AutoEventsFirst, ActionsFirst] {
    let rules = {
      ..base,
      policy: { ..base.policy, same_minute_order: order, },
      prepare_action: fn(w, _, target) {
        if w >= 100 {
          Err("closed")
        } else {
          Ok({ duration_minutes: 1, committed_payload: target, })
        }
      },
    }
    let source = @engine.TimelineEngine::start(rules, static_events=[
      { id: "gate", at: close, payload: 100, },
    ])
    let wave = @simulation.start(
      source,
      fn(c, w) {
        if c.current_time == c.origin {
          Options([WaitMinutes(5), WaitMinutes(4), WaitMinutes(3)])
        } else if w == 0 {
          Options([Act(7)])
        } else {
          Terminal(if w == 100 { "closed" } else { "entered" })
        }
      },
      order=ByTime,
      max_depth=2,
      max_steps=5,
    ).unwrap()
    assert_eq(wave.step().unwrap().map(n => n.step), [Some(WaitMinutes(3))])
    // The wait was queued at the root. The action came via minute three.
    assert_eq(wave.step().unwrap().map(n => n.step), [
      Some(WaitMinutes(4)),
      Some(Act(7)),
    ])
    let final_layer = wave.step().unwrap()
    assert_true(final_layer.all(n => n.clock.current_time == close))
    if order == AutoEventsFirst {
      assert_eq(final_layer.map(n => n.world), [100])
      assert_eq(wave.summary().last_rejection, Some(ActionRejected("closed")))
    } else {
      assert_eq(final_layer.map(n => n.world), [100, 107])
      assert_eq(wave.summary().rejected, 0)
    }
    assert_eq(wave.summary().attempted, 5)
    assert_eq(wave.summary().status, Exhausted)
  }
}

///|
test "time order includes carry across midnight and rejects legal backward jumps without spending quota" {
  let origin = @engine.GameTime::new(9998, 12, 30, 23, 59).unwrap()
  let rules = {
    ..toy_rules(),
    origin,
    max_date: origin.date().try_add_days(2).unwrap(),
  }
  let source = @engine.TimelineEngine::start(rules, minute_jumps=true)
  ignore(source.advance_minutes(1440).unwrap())
  ignore(source.advance_seconds(55).unwrap())
  let before = source.save()
  let midnight = before.current_time.try_add_minutes(1L).unwrap()
  let back = origin.date()
  assert_true(source.try_plan([JumpToTime(origin)]) is Ok(_))
  assert_true(source.try_plan([JumpToDate(back)]) is Ok(_))
  let wave = @simulation.start(
    source,
    fn(c, _) {
      if c.current_time == before.current_time && c.carry_seconds == 55 {
        Options([
          WaitSeconds(65),
          WaitMinutes(1),
          WaitSeconds(5),
          WaitSeconds(4),
          JumpToTime(midnight),
          Act(8),
          WaitSeconds(6),
          JumpToTime(origin),
          JumpToDate(back),
        ])
      } else {
        Terminal("landed")
      }
    },
    order=ByTime,
    max_depth=1,
    max_steps=9,
  ).unwrap()
  let expected : Array[Array[@engine.PlanStep[Int32]]] = [
    [WaitSeconds(4)],
    [WaitSeconds(5), JumpToTime(midnight)],
    [WaitSeconds(6)],
    [WaitMinutes(1), Act(8)],
    [WaitSeconds(65)],
  ]
  for group in expected {
    let layer = wave.step().unwrap()
    assert_eq(layer.map(n => n.step.unwrap()), group)
    for n in layer {
      let replay = source.try_plan([n.step.unwrap()]).unwrap()
      assert_eq(n.clock, replay.clock_status())
    }
  }
  let result = wave.summary()
  assert_eq((result.attempted, result.rejected, result.terminals), (9, 2, 7))
  assert_true(result.last_rejection is Some(ArrivalBlocked(_)))
  assert_eq(result.status, Exhausted)
  assert_eq(source.save(), before)
}

///|
test "step limits drain scheduled arrivals and forbid every further attempt" {
  let source = @engine.TimelineEngine::start(toy_rules())
  for extra_root_edge in [true, false] {
    let wave = @simulation.start(
      source,
      fn(c, _) {
        if c.current_time == c.origin && c.carry_seconds == 0 {
          let choices : Array[@engine.PlanStep[Int32]] = [
            WaitSeconds(90),
            WaitSeconds(30),
            WaitSeconds(-1),
            WaitSeconds(120),
          ]
          if extra_root_edge {
            choices.push(WaitSeconds(45))
          }
          Options(choices)
        } else if c.current_time == c.origin {
          Options([WaitSeconds(7)])
        } else {
          Terminal("done")
        }
      },
      order=ByTime,
      max_depth=3,
      max_steps=4,
    ).unwrap()
    for i, seconds in [30, 90, 120] {
      assert_eq(wave.summary().status, Running)
      let layer = wave.step().unwrap()
      assert_eq(layer.map(n => n.step), [Some(WaitSeconds(seconds))])
      assert_eq(wave.summary().attempted, 4)
      // Paid moves have no node ID until arrival, and none can spawn a
      // further attempt once the budget is spent.
      assert_eq(wave.in_flight(), 2 - i)
      assert_eq(wave.summary().live, 2 - i)
      assert_eq(wave.summary().nodes, i + 2)
      assert_eq(wave.frontier_ids(), [])
    }
    let stats = wave.summary()
    assert_eq(
      (stats.status, stats.rejected, stats.terminals),
      (StepLimit, 1, 2),
    )
    assert_eq(stats.last_rejection, Some(NegativeDuration))
    assert_eq(wave.step(), Ok([]))
    assert_eq(wave.summary(), stats)
  }
}

///|
test "zero-time chains settle before later siblings and isolate mutable queued payloads" {
  let t = toy_rules().origin
  let rules : @engine.StoryRules[Array[Int32], Array[Int32], Unit, Unit, Unit] = {
    story_id: "timed",
    rules_version: "1",
    origin: t,
    max_date: t.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { [] },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, a) {
      Ok({ duration_minutes: a[0], committed_payload: a, })
    },
    apply_action: fn(w, record) {
      w.push(record.payload[0])
      { world: w, summary: "", }
    },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
  let copy = fn(xs : Array[Int32]) { xs.copy() }
  let source = @engine.TimelineEngine::start(rules, clone_action=Some(copy))
  source.enable_acceleration(@engine.AccelerationOptions::new(copy))
  let slow = [8]
  let wave = @simulation.start(
    source,
    fn(_, w) {
      match w {
        [] => Options([Act(slow), Act([0])])
        [0] => Options([Act([0])])
        _ => Terminal("done")
      }
    },
    order=ByTime,
    max_depth=2,
    max_steps=3,
    clone_action=Some(copy),
    clone_world=Some(copy),
  ).unwrap()
  let first = wave.step().unwrap()
  assert_eq(first.map(n => n.world), [[0]])
  assert_eq(first[0].clock.current_time, t)
  first[0].world.clear()
  if first[0].step is Some(Act(xs)) {
    xs.clear()
  }
  slow[0] = 9
  let second = wave.step().unwrap()
  assert_eq(second.map(n => n.world), [[0, 0]])
  assert_eq(second[0].clock.current_time, t)
  assert_eq(wave.path(second[0].id), Some([Act([0]), Act([0])]))
  let last = wave.step().unwrap()
  assert_eq(last.map(n => n.world), [[8]])
  assert_eq(last[0].clock.current_time, t.try_add_minutes(8L).unwrap())
  assert_eq(wave.path(last[0].id), Some([Act([8])]))
  assert_eq(wave.summary().status, Exhausted)
  assert_eq(source.world_snapshot(), [])
}

///|
test "first arrivals match bounded edge relaxation on cyclic weighted graphs" {
  for seed in [7, 11, 17] {
    let cost = fn(a : Int32, b : Int32) {
      1 + ((a + seed) * (b + 3) + seed) % 23
    }
    let hops = [1, 2, 4]
    let rules = travel_rules(cost)
    let source = @engine.TimelineEngine::start(rules)
    // Independent dynamic program. Each round permits one more edge, using
    // only the previous round's times. No ordering or visited keys here.
    let mut expected = Array::make(9, 999)
    expected[0] = 0
    for _ in 0..<4 {
      let next = expected.copy()
      for a in 0..<9 {
        for h in hops {
          let b = (a + h) % 9
          next[b] = next[b].min(expected[a] + cost(a, b))
        }
      }
      expected = next
    }
    let wave = @simulation.start(
      source,
      fn(_, w) { Options(hops.map(h => Act((w + h) % 9))) },
      order=ByTime,
      max_depth=4,
      max_steps=120,
      state_key=Some(fn(_, w) { w.to_string() }),
    ).unwrap()
    let actual = Array::make(9, 999)
    actual[0] = 0
    let mut previous = 0
    while wave.summary().status == Running {
      for node in wave.step().unwrap() {
        let minute = (node.clock.current_time.to_epoch_minutes() -
        rules.origin.to_epoch_minutes()).to_int()
        assert_true(minute >= previous)
        previous = minute
        if actual[node.world] == 999 {
          actual[node.world] = minute
        }
      }
    }
    assert_eq(actual, expected)
  }
}

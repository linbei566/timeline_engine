///|
test "ordered search backtracks, charges rejections and returns a replayable plan" {
  let t = @timeline_engine.GameTime::parse("2026-08-01 09:00").unwrap()
  let stop = t.try_add_minutes(5L).unwrap()
  let r = make_toy_rules(t, t.date(), [], max_jumps=Some(1))
  for accelerated in [false, true] {
    let e = @timeline_engine.TimelineEngine::start(
      r,
      minute_jumps=true,
      max_time=Some(stop),
    )
    if accelerated {
      e.enable_acceleration(
        @timeline_engine.AccelerationOptions::new(clone_toy_world),
      )
    }
    ignore(e.advance_seconds(61).unwrap())
    let before = e.save()
    let stats = e.acceleration_stats()
    let last = e.last_step_report()
    let decide = fn(
      c : @timeline_engine.ClockStatus,
      w : ToyWorld,
    ) -> @timeline_engine.PlanDecision[ToyAction] {
      // Mutating the supplied snapshot cannot affect later decisions.
      guard! w.log.length() == c.active_action_count
      w.log.push("outside")
      if c.active_action_count == 1 {
        if c.history_epoch == 1 &&
          c.carry_seconds == 0 &&
          c.current_time == stop &&
          c.memory_count == 1 {
          Reached
        } else {
          Choices([])
        }
      } else if c.jumps_used == 0 {
        Choices([WaitMinutes(4), Act(DoWork("wrong", 1)), JumpToTime(t)])
      } else {
        Choices([JumpToTime(stop), Act(DoWork("goal", 5)), WaitMinutes(1)])
      }
    }
    let result = e.search_plan(decide, max_steps=5, max_depth=2).unwrap()
    assert_eq(result.status, Found)
    assert_eq(result.attempted, 5)
    assert_eq(result.rejected, 2)
    assert_eq(result.last_rejection, Some(NoJumpsRemaining))
    assert_eq(result.steps, [JumpToTime(t), Act(DoWork("goal", 5))])
    let b = e.try_plan(result.steps).unwrap()
    assert_eq(b.world_snapshot().log, ["act:goal"])
    assert_eq(b.clock_status().current_time, stop)
    assert_eq(b.memories_snapshot(), [Remembered("goal")])
    assert_true(
      e.try_plan([WaitSeconds(59), Act(DoWork("too late", 4))])
      is Err(AfterMaxDate),
    )
    assert_eq(
      e.search_plan(decide, max_steps=4, max_depth=2).unwrap().status,
      StepLimit,
    )
    assert_eq(
      e.search_plan(decide, max_steps=20, max_depth=1).unwrap().status,
      DepthLimit,
    )
    assert_eq(e.save(), before)
    assert_eq(e.last_step_report(), last)
    assert_eq(e.acceleration_stats(), stats)
  }
}

///|
test "search distinguishes a finite dead end, bounds, goal at root and rule errors" {
  let t = @timeline_engine.GameTime::parse("2026-08-01 09:00").unwrap()
  let after = t.try_add_minutes(1L).unwrap()
  let r = make_toy_rules(t, t.date(), [
    { id: "blocked", at: after, payload: Ping("x"), },
  ])
  let e = @timeline_engine.TimelineEngine::start(
    r,
    max_events_per_minute=Some(0),
  )
  let won = e
    .search_plan(fn(_, _) { Reached }, max_steps=0, max_depth=0)
    .unwrap()
  assert_eq(won.status, Found)
  assert_eq(won.attempted, 0)
  assert_eq(won.steps, [])
  let dead = e
    .search_plan(fn(_, _) { Choices([]) }, max_steps=0, max_depth=0)
    .unwrap()
  assert_eq(dead.status, Exhausted)
  let invalid = e
    .search_plan(
      fn(_, _) { Choices([JumpToTime(after), WaitMinutes(-1)]) },
      max_steps=2,
      max_depth=1,
    )
    .unwrap()
  assert_eq(invalid.status, Exhausted)
  assert_eq(invalid.rejected, 2)
  assert_eq(invalid.last_rejection, Some(NegativeDuration))
  assert_true(
    e.search_plan(
      fn(_, _) { Choices([WaitMinutes(1)]) },
      max_steps=1,
      max_depth=1,
    )
    is Err(RecurrenceBudgetExceeded(_)),
  )
  let loop_search = e
    .search_plan(
      fn(_, _) { Choices([WaitMinutes(0)]) },
      max_steps=5000,
      max_depth=5001,
    )
    .unwrap()
  assert_eq(loop_search.status, StepLimit)
  assert_eq(loop_search.attempted, 5000)
  assert_eq(e.clock_status().current_time, t)
}

///|
test "search prioritizes step limits at a depth cutoff even without a remaining frame" {
  let t = @timeline_engine.GameTime::parse("2026-08-01 09:00").unwrap()
  let e = @timeline_engine.TimelineEngine::start(
    make_toy_rules(t, t.date(), []),
  )
  let bounded = fn(depth : Int32, budget : Int32, sibling : Bool) {
    let result = e
      .search_plan(
        fn(_, _) {
          if sibling {
            Choices([WaitMinutes(0), WaitMinutes(1)])
          } else {
            Choices([WaitMinutes(0)])
          }
        },
        max_depth=depth,
        max_steps=budget,
      )
      .unwrap()
    (result.status, result.attempted)
  }
  assert_eq(
    [
      bounded(0, 0, false),
      bounded(-1, -2, false),
      bounded(-1, 1, false),
      bounded(1, -2, false),
      bounded(1, 1, true),
      bounded(1, 1, false),
      bounded(1, 2, true),
      bounded(1, 2, false),
    ],
    [
      (StepLimit, 0),
      (StepLimit, 0),
      (DepthLimit, 0),
      (StepLimit, 0),
      (StepLimit, 1),
      (StepLimit, 1),
      (StepLimit, 2),
      (DepthLimit, 1),
    ],
  )
}

///|
test "search keeps earlier cuts pending but still checks the last leaf and goal" {
  let t = @timeline_engine.GameTime::parse("2026-08-01 09:00").unwrap()
  let e = @timeline_engine.TimelineEngine::start(
    make_toy_rules(t, t.date(), []),
  )
  let search = fn(cut_first : Bool, goal : Bool, budget : Int32) {
    e
    .search_plan(
      fn(c, _) {
        match c.current_time.minute {
          0 => Choices([WaitMinutes(1), WaitMinutes(2)])
          1 => if cut_first { Choices([WaitMinutes(3)]) } else { Choices([]) }
          _ => if goal { Reached } else { Choices([]) }
        }
      },
      max_depth=1,
      max_steps=budget,
    )
    .unwrap()
  }
  assert_eq(search(false, false, 2).status, Exhausted)
  let found = search(true, true, 2)
  assert_eq(found.status, Found)
  assert_eq(found.attempted, 2)
  assert_eq(found.steps, [WaitMinutes(2)])
  assert_eq(search(true, false, 3).status, DepthLimit)
  assert_eq(search(true, false, 2).status, StepLimit)
}

///|
test "search uses the host order and keeps siblings at their own clock" {
  let t = @timeline_engine.GameTime::parse("2026-08-01 09:00").unwrap()
  let e = @timeline_engine.TimelineEngine::start(
    make_toy_rules(t, t.date().try_add_days(1).unwrap(), []),
  )
  let tomorrow = t.date().try_add_days(1).unwrap()
  let result = e
    .search_plan(
      fn(c, w) {
        if c.current_time.date() == tomorrow && w.log == ["act:b"] {
          Reached
        } else if c.active_action_count == 0 {
          Choices([
            Act(DoWork("a", 1)),
            Act(DoWork("b", 2)),
            Act(DoWork("b", 3)),
          ])
        } else if c.jumps_used == 0 {
          Choices([JumpToDate(tomorrow)])
        } else {
          Choices([])
        }
      },
      max_steps=9,
      max_depth=2,
    )
    .unwrap()
  assert_eq(result.status, Found)
  assert_eq(result.attempted, 4)
  assert_eq(result.steps, [Act(DoWork("b", 2)), JumpToDate(tomorrow)])
  assert_eq(
    e.try_plan(result.steps).unwrap().clock_status().current_time.minute,
    2,
  )
}

///|
test "trace sees same ID at a different time, a missing tail, or different summary" {
  let t = @timeline_engine.GameTime::parse("2026-08-01 09:00").unwrap()
  let a = t.try_add_minutes(2L).unwrap()
  let b = t.try_add_minutes(3L).unwrap()
  let r = {
    ..make_toy_rules(t, t.date(), []),
    scheduled_events: fn(w) {
      [
        {
          id: "check",
          at: if w.counter == 10 {
            b
          } else {
            a
          },
          payload: Ping("p"),
        },
      ]
    },
    apply_event: fn(w, _) { { world: w, summary: w.counter.to_string(), } },
  }
  let e = @timeline_engine.TimelineEngine::start(r, minute_jumps=true)
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_toy_world),
  )
  let l = e.try_plan([WaitMinutes(3)]).unwrap()
  let r1 = e.try_plan([Act(DoWork("move", 1)), WaitMinutes(2)]).unwrap()
  let r2 = e
    .try_plan([Act(DoWork("one", 0)), Act(DoWork("two", 0)), WaitMinutes(3)])
    .unwrap()
  let before = l.acceleration_stats()
  assert_eq(l.diff(r1).unwrap().left_only_event_ids, [])
  let d = l.first_event_difference(r1).unwrap().unwrap()
  assert_eq(d.index, 0)
  assert_eq(d.left.unwrap().at, a)
  assert_eq(d.right.unwrap().at, b)
  let changed = l.first_event_difference(r2).unwrap().unwrap()
  assert_eq(changed.left.unwrap().at, changed.right.unwrap().at)
  assert_eq(changed.left.unwrap().summary, "0")
  assert_eq(changed.right.unwrap().summary, "20")
  assert_eq(l.first_event_difference(e).unwrap().unwrap().right, None)
  assert_eq(l.first_event_difference(l).unwrap(), None)
  let logs = l.trace_events().unwrap()
  logs.clear()
  assert_eq(l.trace_events().unwrap().length(), 1)
  assert_eq(l.acceleration_stats(), before)
  ignore(l.jump_to_time(t).unwrap())
  assert_eq(l.trace_events().unwrap(), [])
  assert_true(
    l.first_event_difference(@timeline_engine.TimelineEngine::start(r))
    is Err(SaveVersionMismatch(_)),
  )
}

///|
test "search epoch starts at zero even on a rewound source, then follows each path" {
  let origin = @timeline_engine.GameTime::parse("2026-08-01 09:00").unwrap()
  let after = origin.try_add_minutes(1L).unwrap()
  let e = @timeline_engine.TimelineEngine::start(
    make_toy_rules(origin, origin.date(), []),
    minute_jumps=true,
  )
  ignore(e.advance_minutes(2).unwrap())
  ignore(e.jump_to_time(after).unwrap())
  let before = e.clock_status()
  assert_eq(before.history_epoch, 1)
  let observations = []
  let result = e
    .search_plan(
      fn(c, _) {
        observations.push(c.history_epoch)
        if c.current_time == after {
          Choices([JumpToTime(origin)])
        } else if c.active_action_count == 0 {
          Choices([Act(DoWork("x", 0)), Act(DoWork("y", 0))])
        } else {
          Choices([])
        }
      },
      max_depth=2,
      max_steps=3,
    )
    .unwrap()
  assert_eq(result.status, Exhausted)
  assert_eq(observations, [0, 1, 1, 1])
  assert_eq(e.try_plan([]).unwrap().clock_status().history_epoch, 0)
  assert_eq(e.clock_status(), before)
}

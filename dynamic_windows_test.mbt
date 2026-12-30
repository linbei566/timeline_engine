///|
/// Each callback mutates its input to expose payload aliasing. A negative
/// entry in the world trace records an action at its effective minute.
fn dynamic_window_rules(
  origin : @timeline_engine.GameTime,
  schedule : (Array[Int32]) -> Array[
    @timeline_engine.ScheduledEvent[Array[Int32]],
  ],
) -> @timeline_engine.StoryRules[Array[Int32], Int32, Array[Int32], Unit, Unit] {
  {
    story_id: "dynamic.windows",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(2).unwrap(),
    max_jumps: None,
    policy: {
      ..@timeline_engine.EnginePolicy::default(),
      same_minute_order: ActionsFirst,
    },
    initial_world: fn() { [] },
    scheduled_events: schedule,
    apply_event: fn(w, ev) {
      w.push(ev.payload[0])
      ev.payload[0] = -99
      { world: w, summary: ev.id, }
    },
    prepare_action: fn(_, _, n) {
      Ok({ duration_minutes: n, committed_payload: n, })
    },
    apply_action: fn(w, rec) {
      w.push(-rec.payload)
      { world: w, summary: "act", }
    },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("no observations") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
test "dynamic windows: one stable query per default action even with a closed final window" {
  let origin = @timeline_engine.GameTime::parse("2026-01-01 00:00").unwrap()
  let at = origin.try_add_minutes(1L).unwrap()
  let due : @timeline_engine.ScheduledEvent[Array[Int32]] = {
    id: "due",
    at,
    payload: [7],
  }
  let mut queries = 0
  let rules = {
    ..dynamic_window_rules(origin, fn(_) {
      queries = queries + 1
      [due]
    }),
    policy: @timeline_engine.EnginePolicy::default(),
  }
  let mut clones = 0
  let clone_event = Some(fn(p : Array[Int32]) {
    clones = clones + 1
    p.copy()
  })
  for indexed in [true, false] {
    let dynamic_revision = if indexed {
      Some(fn(_ : Array[Int32]) { 0L })
    } else {
      None
    }
    let e = @timeline_engine.TimelineEngine::start(
      rules,
      clone_event~,
      dynamic_revision~,
      max_events_per_minute=Some(1),
    )
    e.enable_acceleration(
      @timeline_engine.AccelerationOptions::new(fn(w) { w.copy() }),
    )
    queries = 0
    clones = 0
    let report = e.act(1).unwrap()
    assert_eq(queries, if indexed { 1 } else { 3 })
    assert_eq(clones, 1)
    assert_eq(report.triggered_events.length(), 1)
    assert_eq(e.world_snapshot(), [7, -1])
    assert_eq(due.payload, [7])
    queries = 0
    let loaded = @timeline_engine.TimelineEngine::load(
      rules,
      e.save(),
      clone_event~,
      dynamic_revision~,
      max_events_per_minute=Some(1),
    ).unwrap()
    assert_eq(queries, if indexed { 1 } else { 4 })
    assert_eq(clones, 2)
    assert_eq(loaded.world_snapshot(), [7, -1])
  }
}

///|
test "dynamic windows: a changed or unseen revision checks all IDs after the action" {
  let origin = @timeline_engine.GameTime::parse("2026-01-01 00:00").unwrap()
  let future : @timeline_engine.ScheduledEvent[Array[Int32]] = {
    id: "later",
    at: origin.try_add_days(1).unwrap(),
    payload: [1],
  }
  let mut queries = 0
  let rules = {
    ..dynamic_window_rules(origin, fn(w) {
      queries = queries + 1
      if w.is_empty() {
        [future]
      } else {
        [future, future]
      }
    }),
    policy: @timeline_engine.EnginePolicy::default(),
  }
  let dynamic_revision = Some(fn(w : Array[Int32]) { w.length().to_int64() })
  let clone_event = Some(fn(_ : Array[Int32]) {
    abort("closed or future event cloned")
  })
  let e = @timeline_engine.TimelineEngine::start(
    rules,
    dynamic_revision~,
    clone_event~,
  )
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(fn(w) { w.copy() }),
  )
  let initial = e.save()
  for duration in [1, 0] {
    queries = 0
    assert_true(e.act(duration) is Err(EventIdConflict(_)))
    assert_eq(queries, if duration == 1 { 2 } else { 1 })
    assert_eq(e.save(), initial)
    assert_eq(e.world_snapshot(), [])
    // A save containing the same bad action must fail during replay too.
    let valid = @timeline_engine.TimelineEngine::start({
      ..rules,
      scheduled_events: fn(_) { [] },
    })
    ignore(valid.act(duration).unwrap())
    assert_true(
      @timeline_engine.TimelineEngine::load(
        rules,
        valid.save(),
        dynamic_revision~,
        clone_event~,
      )
      is Err(EventIdConflict(_)),
    )
  }
}

///|
test "dynamic windows: a canonical ApplyAtStart action can enable a completion event" {
  let origin = @timeline_engine.GameTime::parse("2026-01-01 00:00").unwrap()
  let at = origin.try_add_minutes(1L).unwrap()
  let rules = {
    ..dynamic_window_rules(origin, fn(w) {
      if w.is_empty() {
        []
      } else {
        [{ id: "due", at, payload: [7], }]
      }
    }),
    policy: {
      ..@timeline_engine.EnginePolicy::default(),
      action_completion: ApplyAtStart,
    },
    prepare_action: fn(_, _, _) {
      Ok({ duration_minutes: 1, committed_payload: 1, })
    },
  }
  let dynamic_revision = Some(fn(w : Array[Int32]) {
    if w.is_empty() {
      0L
    } else {
      1L
    }
  })
  let clone_event = Some(fn(p : Array[Int32]) { p.copy() })
  let e = @timeline_engine.TimelineEngine::start(
    rules,
    dynamic_revision~,
    clone_event~,
  )
  let report = e.act(99).unwrap()
  assert_eq(report.triggered_events.length(), 1)
  assert_eq(e.save().active_actions[0].payload, 1)
  assert_eq(e.world_snapshot(), [-1, 7])
  let loaded = @timeline_engine.TimelineEngine::load(
    rules,
    e.save(),
    dynamic_revision~,
    clone_event~,
  ).unwrap()
  assert_eq(loaded.view(), e.view())
}

///|
test "dynamic windows: stable revision spans both action windows and a closed start of load" {
  let t = @timeline_engine.GameTime::parse("1969-12-31 23:58").unwrap()
  let events : Array[@timeline_engine.ScheduledEvent[Array[Int32]]] = [
    4, 2, 0, 3, 1,
  ].map(fn(i) {
    {
      id: i.to_string(),
      at: t.try_add_minutes(i.to_int64()).unwrap(),
      payload: [i],
    }
  })
  let mut queries = 0
  let rules = dynamic_window_rules(t, fn(_) {
    queries = queries + 1
    events
  })
  let dynamic_revision = Some(fn(_ : Array[Int32]) { 0L })
  let mut clones = 0
  let clone_event = Some(fn(payload : Array[Int32]) {
    clones = clones + 1
    payload.copy()
  })
  let e = @timeline_engine.TimelineEngine::start(
    rules,
    dynamic_revision~,
    clone_event~,
    minute_jumps=true,
  )
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(fn(w) { w.copy() }),
  )
  queries = 0
  ignore(e.act(2).unwrap())
  assert_eq(e.world_snapshot(), [1, -2, 2])
  assert_eq(queries, 1)
  assert_eq(clones, 2)
  ignore(e.act(1).unwrap())
  assert_eq(e.world_snapshot(), [1, -2, 2, -1, 3])
  assert_eq(clones, 3)
  queries = 0
  clones = 0
  let loaded = @timeline_engine.TimelineEngine::load(
    rules,
    e.save(),
    dynamic_revision~,
    clone_event~,
    minute_jumps=true,
  ).unwrap()
  assert_eq(queries, 1)
  assert_eq(clones, 3)
  assert_eq(loaded.world_snapshot(), e.world_snapshot())
  assert_eq(queries, 2)
  assert_eq(clones, 6)
  let back = loaded.preview_jump_to_time(events[1].at).unwrap()
  assert_eq(back.invalidated_event_ids, ["3"])
  assert_eq(clones, 8)
  assert_eq(loaded.fired_events_snapshot(), ["1", "2", "3"])
  assert_eq(events.map(fn(ev) { ev.payload[0] }), [4, 2, 0, 3, 1])
}

///|
/// Equal revisions guarantee equal values, but a mutable payload can refer to
/// the *old* world. Shallow caching would let the first event corrupt the second.
test "dynamic windows: isolate old-world aliases and private copies across sources" {
  let origin = @timeline_engine.GameTime::parse("2026-01-01 00:00").unwrap()
  let at = origin.try_add_minutes(1L).unwrap()
  let source = [7]
  let rules = {
    ..dynamic_window_rules(origin, fn(w) {
      [{ id: "b", at, payload: w, }, { id: "c", at, payload: w, }]
    }),
    initial_world: fn() { [7] },
    apply_event: fn(w, ev) {
      let next = w.copy()
      w[0] = -1
      let n = ev.payload[0]
      ev.payload[0] = -2
      { world: next, summary: n.to_string(), }
    },
  }
  let recurring : @timeline_engine.RecurringRule[Array[Int32]] = {
    rule_id: "r",
    pattern: Daily,
    start_date: at.date(),
    end_date: at.date(),
    hour: at.hour,
    minute: at.minute,
    payload: fn(_) { source },
  }
  for indexed in [true, false] {
    let dynamic_revision = if indexed {
      Some(fn(_ : Array[Int32]) { 0L })
    } else {
      None
    }
    let mut clones = 0
    let clone_event = Some(fn(p : Array[Int32]) {
      clones = clones + 1
      p.copy()
    })
    let e = @timeline_engine.TimelineEngine::start(
      rules,
      dynamic_revision~,
      clone_event~,
      minute_jumps=true,
      static_events=[{ id: "a", at, payload: source, }],
      recurring_rules=[recurring],
    )
    clones = 0
    let trial = e.preview_jump_to_time(at).unwrap()
    assert_eq(trial.triggered_events.map(fn(log) { log.summary }), [
      "7", "7", "7", "7",
    ])
    assert_eq(clones, 4)
    assert_eq(e.jump_to_time(at).unwrap(), trial)
    assert_eq(source, [7])
    assert_eq(e.world_snapshot(), [7])
  }
}

///|
test "dynamic windows: out-of-range ID conflicts after a transition still roll back" {
  let origin = @timeline_engine.GameTime::parse("2026-01-01 00:00").unwrap()
  let at = origin.try_add_minutes(1L).unwrap()
  let first : @timeline_engine.ScheduledEvent[Array[Int32]] = {
    id: "first",
    at,
    payload: [1],
  }
  let later = { ..first, id: "later", at: at.try_add_days(1).unwrap(), }
  let fixed = { ..later, id: "fixed", }
  let recurring : @timeline_engine.RecurringRule[Array[Int32]] = {
    rule_id: "r",
    pattern: Daily,
    start_date: later.at.date(),
    end_date: later.at.date(),
    hour: 0,
    minute: 1,
    payload: fn(_) { [1] },
  }
  let reserved = { ..later, id: "r@" + later.at.format(), }
  for conflict in [later, fixed, reserved] {
    let rules = dynamic_window_rules(origin, fn(w) {
      if w.is_empty() {
        [first]
      } else {
        [first, later, conflict]
      }
    })
    for indexed in [true, false] {
      let dynamic_revision = if indexed {
        Some(fn(w : Array[Int32]) { w.length().to_int64() })
      } else {
        None
      }
      let clone_event = Some(fn(p : Array[Int32]) { p.copy() })
      let e = @timeline_engine.TimelineEngine::start(
        rules,
        dynamic_revision~,
        clone_event~,
        minute_jumps=true,
        static_events=[fixed],
        recurring_rules=[recurring],
      )
      let initial = e.save()
      assert_true(e.preview_jump_to_time(at) is Err(EventIdConflict(_)))
      assert_true(e.advance_minutes(1) is Err(EventIdConflict(_)))
      assert_eq(e.save(), initial)
      assert_eq(e.fired_events_snapshot(), [])
      assert_true(
        @timeline_engine.TimelineEngine::load(
          rules,
          { ..initial, current_time: at, },
          dynamic_revision~,
          clone_event~,
          minute_jumps=true,
          static_events=[fixed],
          recurring_rules=[recurring],
        )
        is Err(EventIdConflict(_)),
      )
    }
  }
}

///|
test "dynamic windows: one-minute preview of 2048 mutable events clones one payload" {
  let t = @timeline_engine.GameTime::parse("2026-01-01 00:00").unwrap()
  let n = 2048
  let events : Array[@timeline_engine.ScheduledEvent[Array[Int32]]] = Array::makei(
    n,
    fn(i) {
      let delay = n - i
      {
        id: delay.to_string(),
        at: t.try_add_minutes(delay.to_int64()).unwrap(),
        payload: [delay],
      }
    },
  )
  let mut queries = 0
  let rules = dynamic_window_rules(t, fn(_) {
    queries = queries + 1
    events
  })
  let mut clones = 0
  let clone_event = Some(fn(payload : Array[Int32]) {
    clones = clones + 1
    payload.copy()
  })
  for indexed in [true, false] {
    let dynamic_revision = if indexed {
      Some(fn(_ : Array[Int32]) { 0L })
    } else {
      None
    }
    let e = @timeline_engine.TimelineEngine::start(
      rules,
      clone_event~,
      dynamic_revision~,
      minute_jumps=true,
    )
    e.enable_acceleration(
      @timeline_engine.AccelerationOptions::new(fn(w) { w.copy() }),
    )
    let initial = e.save()
    let at = events[n - 1].at
    clones = 0
    queries = 0
    let preview = e.preview_jump_to_time(at).unwrap()
    assert_eq(preview.triggered_events.length(), 1)
    assert_eq(preview.triggered_events[0].id, "1")
    assert_eq(clones, 1)
    assert_eq(queries, if indexed { 1 } else { 2 })
    assert_eq(e.save(), initial)
    assert_eq(e.world_snapshot(), [])
    assert_eq(e.jump_to_time(at).unwrap(), preview)
    assert_eq(clones, 2)
    assert_eq(e.world_snapshot(), [1])
    assert_eq(events[0].id, n.to_string())
    assert_eq(events[n - 1].payload, [1])
    let loaded = @timeline_engine.TimelineEngine::load(
      rules,
      e.save(),
      clone_event~,
      dynamic_revision~,
      minute_jumps=true,
    ).unwrap()
    assert_eq(clones, 3)
    assert_eq(loaded.world_snapshot(), [1])
    assert_eq(clones, 4)
    assert_eq(events[n - 1].payload, [1])
  }
}

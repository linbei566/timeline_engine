///|
fn lazy_ping(
  rule_id : String,
  pattern : @timeline_engine.RecurrencePattern,
  start : @timeline_engine.GameTime,
  end : @timeline_engine.GameTime,
) -> @timeline_engine.RecurringRule[ToyEvent] {
  {
    rule_id,
    pattern,
    start_date: start.date(),
    end_date: end.date(),
    hour: start.hour,
    minute: start.minute,
    payload: fn(at) { Ping(at.format()) },
  }
}

///|
/// An early static event enables a dynamic event. The intervening recurring
/// occurrence cancels that candidate and spawns a lower-ID replacement.
/// Choosing any source in batches would yield a different trace.
test "lazy: a same-minute occurrence cancels and spawns dynamic events" {
  let origin = @timeline_engine.GameTime::parse("2024-02-29 11:59").unwrap()
  let at = origin.try_add_minutes(1L).unwrap()
  let a : @timeline_engine.ScheduledEvent[ToyEvent] = {
    id: "a@2024-02-29 12:00",
    at,
    payload: Ping("first"),
  }
  let z : @timeline_engine.ScheduledEvent[ToyEvent] = {
    id: "z@2024-02-29 12:00",
    at,
    payload: Ping("cancelled"),
  }
  let b : @timeline_engine.ScheduledEvent[ToyEvent] = {
    id: "b@2024-02-29 12:00",
    at,
    payload: Ping("spawned"),
  }
  let tail : @timeline_engine.ScheduledEvent[ToyEvent] = {
    id: "w@2024-02-29 12:00",
    at,
    payload: Ping("tail"),
  }
  let y : @timeline_engine.ScheduledEvent[ToyEvent] = {
    id: "y@2024-02-29 12:00",
    at,
    payload: Ping("last"),
  }
  let m = lazy_ping("m", Daily, at, at)
  let n = lazy_ping("n", Daily, at, at)
  let rules = {
    ..make_toy_rules(origin, at.date(), []),
    scheduled_events: fn(w) {
      match w.counter {
        0 => []
        1 => [z]
        _ => [tail, b]
      }
    },
  }
  let lazy_eng = @timeline_engine.TimelineEngine::start(
    rules,
    static_events=[y, a],
    recurring_rules=[n, m],
    minute_jumps=true,
    max_events_per_minute=Some(6),
  )
  let eager = @timeline_engine.TimelineEngine::start(
    rules,
    static_events=[
      y,
      a,
      @timeline_engine.generate_recurring_events(m).unwrap()[0],
      @timeline_engine.generate_recurring_events(n).unwrap()[0],
    ],
    minute_jumps=true,
    max_events_per_minute=Some(6),
  )
  // Once m has fired, an unsorted two-event list stays unchanged. b fires
  // first, n wins the next comparison and w must still be pending after n.
  let indexed = @timeline_engine.TimelineEngine::start(
    rules,
    static_events=[y, a],
    recurring_rules=[m, n],
    dynamic_revision=Some(fn(w) {
      if w.counter >= 2 {
        2L
      } else {
        w.counter.to_int64()
      }
    }),
    minute_jumps=true,
    max_events_per_minute=Some(6),
  )
  let expected = check_minute_jump(eager, at)
  assert_eq(check_minute_jump(lazy_eng, at), expected)
  assert_eq(check_minute_jump(indexed, at), expected)
  assert_engines_identical(indexed, eager)
  assert_eq(lazy_eng.view().fired_event_ids, [
    a.id,
    "m@2024-02-29 12:00",
    b.id,
    "n@2024-02-29 12:00",
    tail.id,
    y.id,
  ])
  assert_engines_identical(lazy_eng, eager)
  // Three sources share a single budget. Failed attempts cannot consume a cursor.
  let tight = @timeline_engine.TimelineEngine::start(
    rules,
    static_events=[y, a],
    recurring_rules=[m, n],
    minute_jumps=true,
    max_events_per_minute=Some(5),
  )
  tight.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_toy_world),
  )
  ignore(tight.advance_seconds(59).unwrap())
  assert_true(check_minute_jump(tight, at) is Err(RecurrenceBudgetExceeded(_)))
  assert_true(tight.advance_seconds(1) is Err(RecurrenceBudgetExceeded(_)))
  assert_eq(tight.clock_status().carry_seconds, 59)
  assert_eq(tight.view().fired_event_ids, [])
  assert_true(
    @timeline_engine.TimelineEngine::load(
      rules,
      lazy_eng.save(),
      static_events=[y, a],
      recurring_rules=[m, n],
      minute_jumps=true,
      max_events_per_minute=Some(5),
    )
    is Err(RecurrenceBudgetExceeded(_)),
  )
}

///|
test "lazy: clipped leap-month schedules agree with eager after checkpoint rewinds and reload" {
  let start = @timeline_engine.GameTime::parse("2023-12-31 12:00").unwrap()
  let origin = @timeline_engine.GameTime::parse("2024-01-31 12:00").unwrap()
  let leap = @timeline_engine.GameTime::parse("2024-02-29 12:00").unwrap()
  let end = @timeline_engine.GameTime::parse("2024-03-31 12:00").unwrap()
  let until = end.try_add_days(32).unwrap()
  let days : Array[@timeline_engine.Weekday] = [Thu, Thu, Sun]
  let recurring_rules = [
    lazy_ping("month", Monthly(31, ClampToMonthEnd), start, until),
    lazy_ping("skip", Monthly(31, Skip), start, until),
    lazy_ping("stride", EveryNDays(17), start, until),
    lazy_ping("week", Weekly(days), start, until),
    lazy_ping("later", EveryNDays(1), start.try_add_minutes(1L).unwrap(), until),
  ]
  let expanded = []
  for rule in recurring_rules {
    for ev in @timeline_engine.generate_recurring_events(rule).unwrap() {
      if ev.at > origin && ev.at <= end {
        expanded.push(ev)
      }
    }
  }
  let order : Array[@timeline_engine.SameMinuteOrder] = [
    AutoEventsFirst,
    ActionsFirst,
  ]
  for same_minute_order in order {
    let rules = make_toy_rules(origin, end.date(), [], policy={
      ..@timeline_engine.EnginePolicy::default(),
      same_minute_order,
    })
    let eager = @timeline_engine.TimelineEngine::start(
      rules,
      static_events=expanded,
      minute_jumps=true,
      max_time=Some(end),
    )
    let cached = @timeline_engine.TimelineEngine::try_start(
      rules,
      recurring_rules~,
      minute_jumps=true,
      max_time=Some(end),
    ).unwrap()
    assert_eq(cached.recurring_rule_count(), 5)
    assert_eq(cached.static_event_count(), 0)
    cached.enable_acceleration(
      @timeline_engine.AccelerationOptions::new(
        clone_toy_world,
        checkpoint_interval=1,
      ),
    )
    days[0] = Mon
    days[1] = Mon
    assert_eq(
      check_minute_jump(cached, leap.try_add_minutes(-1L).unwrap()),
      check_minute_jump(eager, leap.try_add_minutes(-1L).unwrap()),
    )
    for act in [DoWork("checkpoint", 0), DoWork("on leap", 1)] {
      assert_eq(cached.act(act), eager.act(act))
    }
    assert_engines_identical(cached, eager)
    let mid = leap.try_add_days(3).unwrap()
    for t in [end, mid, leap.try_add_minutes(-1L).unwrap(), end] {
      assert_eq(check_minute_jump(cached, t), check_minute_jump(eager, t))
      assert_engines_identical(cached, eager)
    }
    assert_eq(cached.acceleration_stats().checkpoint_hits, 2)
    assert_eq(cached.view().fired_event_ids.length(), expanded.length())
    days[0] = Thu
    days[1] = Thu
    let loaded = @timeline_engine.TimelineEngine::load(
      rules,
      cached.save(),
      recurring_rules~,
      minute_jumps=true,
      max_time=Some(end),
    ).unwrap()
    loaded.enable_acceleration(
      @timeline_engine.AccelerationOptions::new(clone_toy_world),
    )
    assert_eq(loaded.view(), eager.view())
  }
}

///|
test "lazy: a long daily schedule does not build future payloads" {
  let first = @timeline_engine.GameTime::parse("0001-01-01 12:00").unwrap()
  let origin = @timeline_engine.GameTime::parse("2024-02-29 11:00").unwrap()
  let end = @timeline_engine.GameTime::parse("9999-12-31 23:59").unwrap()
  let rules = make_toy_rules(origin, end.date(), [])
  let calls : Ref[Int32] = Ref(0)
  let rule = {
    ..lazy_ping("daily", Daily, first, end),
    payload: fn(at) {
      calls.val = calls.val + 1
      Ping(at.format())
    },
  }
  let eng = @timeline_engine.TimelineEngine::try_start(rules, recurring_rules=[
    rule,
  ]).unwrap()
  eng.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_toy_world),
  )
  ignore(eng.advance_minutes(59).unwrap())
  assert_eq(calls.val, 0)
  let report = eng.advance_minutes(1).unwrap()
  assert_eq(report.triggered_events[0].id, "daily@2024-02-29 12:00")
  assert_eq(calls.val, 1)
}

///|
test "lazy: validate reserved occurrence IDs even when the calendar skips that date" {
  let origin = @timeline_engine.GameTime::parse("2024-02-01 12:00").unwrap()
  let end = @timeline_engine.GameTime::parse("2024-03-31 12:00").unwrap()
  let rule = lazy_ping("month", Monthly(31, Skip), origin, end)
  let collision : @timeline_engine.ScheduledEvent[ToyEvent] = {
    id: "month@2024-02-29 12:00",
    at: end,
    payload: Ping("conflict"),
  }
  let base = make_toy_rules(origin, end.date(), [])
  assert_true(
    @timeline_engine.validate_rules_and_events(base, recurring_rules=[
      rule, rule,
    ])
    is Err(EventIdConflict(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::try_start(base, recurring_rules=[rule], static_events=[
      collision,
    ])
    is Err(EventIdConflict(_)),
  )
  let dynamic = make_toy_rules(origin, end.date(), [collision])
  assert_true(
    @timeline_engine.validate_rules_and_events(dynamic, recurring_rules=[rule])
    is Err(EventIdConflict(_)),
  )
  let rules = {
    ..base,
    scheduled_events: fn(w) { if w.counter > 0 { [collision] } else { [] } },
  }
  let eng = @timeline_engine.TimelineEngine::start(
    rules,
    recurring_rules=[rule],
    minute_jumps=true,
  )
  let initial = eng.save()
  assert_true(eng.act(DoWork("spawn", 0)) is Err(EventIdConflict(_)))
  assert_eq(eng.save(), initial)
  assert_true(check_minute_jump(eng, end) is Err(EventIdConflict(_)))
}

///|
test "revision key refreshes a replaced payload and never sorts the caller array" {
  let origin = @timeline_engine.GameTime::parse("2026-04-01 09:00").unwrap()
  let t1 = origin.try_add_minutes(1L).unwrap()
  let t2 = origin.try_add_minutes(2L).unwrap()
  let t3 = origin.try_add_minutes(3L).unwrap()
  let items : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = [
    { id: "tail", at: t3, payload: Ping("old"), },
    { id: "head", at: t1, payload: Ping("first"), },
    { id: "second", at: t2, payload: Ping("second"), },
  ]
  let updated = items.copy()
  updated[0] = { ..items[0], payload: Ping("changed"), }
  let mut calls = 0
  let r = {
    ..make_toy_rules(origin, origin.date(), []),
    scheduled_events: fn(w) {
      calls = calls + 1
      if w.counter >= 2 {
        updated
      } else {
        items
      }
    },
  }
  let revision = Some(fn(w : ToyWorld) { if w.counter >= 2 { 1L } else { 0L } })
  let e = @timeline_engine.TimelineEngine::start(
    r,
    dynamic_revision=revision,
    minute_jumps=true,
  )
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_toy_world),
  )
  calls = 0
  let pre = e.preview_jump_to_time(t3).unwrap()
  assert_eq(calls, 2)
  assert_eq(e.jump_to_time(t3).unwrap(), pre)
  assert_eq(calls, 4)
  assert_eq(items[0].id, "tail")
  assert_eq(updated[0].id, "tail")
  assert_eq(e.world_snapshot().log, [
    "ev:head:first", "ev:second:second", "ev:tail:changed",
  ])
  let ids = e.fired_events_snapshot()
  ids.clear()
  assert_eq(e.fired_events_snapshot(), ["head", "second", "tail"])
  let replay = @timeline_engine.TimelineEngine::load(
    r,
    e.save(),
    minute_jumps=true,
  ).unwrap()
  assert_eq(replay.view(), e.view())
}

///|
test "indexed schedule rechecks ID conflicts on revision and rolls back a failed jump" {
  let t = @timeline_engine.GameTime::parse("2020-05-01 00:00").unwrap()
  let first : @timeline_engine.ScheduledEvent[ToyEvent] = {
    id: "head",
    at: t.try_add_minutes(1L).unwrap(),
    payload: Ping("change"),
  }
  let r = {
    ..make_toy_rules(t, t.date(), []),
    scheduled_events: fn(w) {
      if w.counter == 0 {
        [first]
      } else {
        [first, first]
      }
    },
  }
  let e = @timeline_engine.TimelineEngine::start(
    r,
    dynamic_revision=Some(fn(w) { w.counter.to_int64() }),
    minute_jumps=true,
  )
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_toy_world),
  )
  assert_true(check_minute_jump(e, first.at) is Err(EventIdConflict(_)))
  assert_true(e.advance_minutes(1) is Err(EventIdConflict(_)))
  assert_eq(e.fired_events_snapshot(), [])
  assert_eq(e.clock_status().current_time, t)
}

///|
test "recurrence does not build payloads past a zero event budget" {
  let t = @timeline_engine.GameTime::parse("9999-12-31 23:58").unwrap()
  let at = t.try_add_minutes(1L).unwrap()
  let zero = {
    ..lazy_ping("z@🌱", Daily, at, at),
    payload: fn(_) { abort("over budget") },
  }
  let e = @timeline_engine.TimelineEngine::start(
    make_toy_rules(t, t.date(), []),
    recurring_rules=[zero],
    max_events_per_minute=Some(0),
  )
  assert_true(e.advance_minutes(1) is Err(RecurrenceBudgetExceeded(_)))
  assert_eq(e.clock_status().current_time, t)
}

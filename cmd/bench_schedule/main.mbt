///|
/// Run with moon run cmd/bench_schedule --target js --release.
#cfg(target="js")
extern "js" fn now_ms() -> Double =
  #| (() => performance.now())

///|
#cfg(not(target="js"))
fn now_ms() -> Double {
  abort("Use moon run cmd/bench_schedule --target js --release.")
}

///|
fn scenario() -> @engine.StoryRules[Int32, Unit, Int32, Unit, Unit] {
  {
    story_id: "bench.schedule",
    rules_version: "1",
    origin: @engine.GameTime::new(2000, 1, 1, 0, 0).unwrap(),
    max_date: @engine.CalendarDate::new(2099, 12, 31).unwrap(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, ev) { { world: w + ev.payload, summary: ev.id, } },
    prepare_action: fn(_, _, _) { Err("no actions") },
    apply_action: fn(w, _) { { world: w, summary: "", } },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("no observations") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
/// Both modes bind a schedule spanning 2000..2099 and visit only week one.
/// The counters observe callbacks without changing their return values.
fn first_week(lazy_mode : Bool) -> (Double, Int32) {
  let rules = scenario()
  let mut calls = 0
  let rule : @engine.RecurringRule[Int32] = {
    rule_id: "noon",
    start_date: rules.origin.date(),
    end_date: rules.max_date,
    pattern: Daily,
    hour: 12,
    minute: 0,
    payload: fn(t) {
      calls = calls + 1
      t.day
    },
  }
  let until = rules.origin.date().try_add_days(7).unwrap()
  let start = now_ms()
  let eng = if lazy_mode {
    @engine.TimelineEngine::start(rules, recurring_rules=[rule])
  } else {
    let all = @engine.generate_recurring_events(rule, max_events=36525).unwrap()
    @engine.TimelineEngine::start(rules, static_events=all)
  }
  eng.enable_acceleration(@engine.AccelerationOptions::new(fn(w) { w }))
  let report = eng.jump_to_date(until).unwrap()
  let elapsed = now_ms() - start
  let expected = if lazy_mode { 7 } else { 36525 }
  if calls != expected ||
    report.triggered_events.length() != 7 ||
    eng.world_snapshot() != 28 {
    abort("first-week mismatch: \{calls} payload calls, expected \{expected}")
  }
  (elapsed, calls)
}

///|
/// One event per minute, newest first. The 1,024th event changes the
/// world enough to cancel the last event and enable a replacement.
/// Only time the jump. Initial binding and fixture creation are excluded.
fn dynamic_jump(indexed : Bool) -> (Double, Int32) {
  let base = scenario()
  let n = 2048
  let events : Array[@engine.ScheduledEvent[Int32]] = Array::makei(n, fn(i) {
    let offset = n - i
    {
      id: "minute-" + offset.to_string(),
      at: base.origin.try_add_minutes(offset.to_int64()).unwrap(),
      payload: offset,
    }
  })
  let changed = events.copy()
  changed[0] = { ..events[0], id: "replacement", payload: n + 1, }
  let threshold = n / 2 * (n / 2 + 1) / 2
  let mut calls = 0
  let rules = {
    ..base,
    scheduled_events: fn(world) {
      calls = calls + 1
      if world >= threshold {
        changed
      } else {
        events
      }
    },
  }
  let revision : ((Int32) -> Int64)? = if indexed {
    Some(fn(w) { if w >= threshold { 1L } else { 0L } })
  } else {
    None
  }
  let eng = @engine.TimelineEngine::start(rules, dynamic_revision=revision)
  eng.enable_acceleration(@engine.AccelerationOptions::new(fn(w) { w }))
  let until = base.origin.date().try_add_days(2).unwrap()
  calls = 0
  let start = now_ms()
  let report = eng.jump_to_date(until).unwrap()
  let elapsed = now_ms() - start
  let expected = if indexed { 2 } else { n + 1 }
  if calls != expected ||
    report.triggered_events.length() != n ||
    eng.world_snapshot() != n * (n + 1) / 2 + 1 {
    abort("dynamic mismatch: \{calls} schedule calls, expected \{expected}")
  }
  for i = 0; i < n; i = i + 1 {
    let ev = changed[n - 1 - i]
    let log = report.triggered_events[i]
    if log.id != ev.id || log.at != ev.at {
      abort("dynamic order mismatch")
    }
  }
  (elapsed, calls)
}

///|
fn measure(label : String, sample : (Bool) -> (Double, Int32)) -> Unit {
  let times : Array[Array[Double]] = [[], []]
  let counts = [0, 0]
  for round = 0; round < 9; round = round + 1 {
    for i = 0; i < 2; i = i + 1 {
      let mode = (round + i) % 2
      let (ms, calls) = sample(mode == 1)
      counts[mode] = calls
      if round >= 2 {
        times[mode].push(ms)
      }
    }
  }
  let us = times.map(fn(samples) {
    samples.sort()
    (samples[3] * 1000.0 + 0.5).to_int()
  })
  println(
    "\{label}: \{us[0]} -> \{us[1]} us, calls \{counts[0]} -> \{counts[1]}",
  )
}

///|
fn main {
  println(
    "Median of 7 alternating runs after 2 warmups. Checks run on every sample.",
  )
  measure("100 years, startup + week 1 (eager -> lazy), payload", first_week)
  measure(
    "2,048 candidates, one mid-jump change (rescan -> revision), schedule", dynamic_jump,
  )
}

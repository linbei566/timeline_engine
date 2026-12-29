///|
/// Run with moon run cmd/bench_rewind --target js --release.
#cfg(target="js")
extern "js" fn now_ms() -> Double =
  #| (() => performance.now())

///|
#cfg(not(target="js"))
fn now_ms() -> Double {
  abort(
    "The rewind benchmark uses the JS performance clock. Run with --target js --release.",
  )
}

///|
/// Every hour, one scheduled event adds 1 then one action adds 3.
/// An immutable scalar world keeps deep-clone costs out of the measurement.
fn scenario(
  origin : @engine.GameTime,
) -> @engine.StoryRules[Int32, Int32, Int32, Unit, Unit] {
  {
    story_id: "bench.rewind",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(500).unwrap(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, ev) { { world: w + ev.payload, summary: ev.id, } },
    prepare_action: fn(_, _, a) {
      Ok({ duration_minutes: 60, committed_payload: a, })
    },
    apply_action: fn(w, rec) { { world: w + rec.payload, summary: "", } },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("no observations") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
/// Seed both histories with acceleration, outside the timed sections. Rewind
/// twelve one-day steps (97.6% retained), then leap forward by the same dates.
/// Only the 288 pruned events should reappear on the return leg, not actions.
fn sample(
  rules : @engine.StoryRules[Int32, Int32, Int32, Unit, Unit],
  events : Array[@engine.ScheduledEvent[Int32]],
  accelerated : Bool,
) -> (Double, Double) {
  let eng = @engine.TimelineEngine::start(rules, static_events=events)
  eng.enable_acceleration(
    @engine.AccelerationOptions::new(
      fn(v) { v },
      checkpoint_interval=120,
      max_checkpoints=16,
    ),
  )
  let n = events.length()
  for i = 0; i < n; i = i + 1 {
    ignore(eng.act(3).unwrap())
  }
  if !accelerated {
    eng.disable_acceleration()
  }
  if eng.world_snapshot() != n * 4 {
    abort("seed mismatch")
  }
  let dates = Array::makei(13, fn(i) {
    rules.max_date.try_add_days(i - 12).unwrap()
  })
  let begin = now_ms()
  for i = 11; i >= 0; i = i - 1 {
    let r = eng.jump_to_date(dates[i]).unwrap()
    if r.invalidated_event_ids.length() != 24 ||
      r.pruned_actions.length() != 24 ||
      r.invalidated_event_ids[0] != events[n - (12 - i) * 24].id ||
      !r.jump_consumed {
      abort("rewind mismatch")
    }
  }
  let rewind_ms = now_ms() - begin
  if eng.world_snapshot() != (n - 288) * 4 ||
    (accelerated && eng.acceleration_stats().checkpoint_hits != 12) {
    abort("retained prefix mismatch")
  }
  let mid = now_ms()
  for i = 1; i <= 12; i = i + 1 {
    let r = eng.jump_to_date(dates[i]).unwrap()
    if r.triggered_events.length() != 24 ||
      r.triggered_events[23].id != events[n - (12 - i) * 24 - 1].id ||
      !r.jump_consumed {
      abort("forward mismatch")
    }
  }
  let forward_ms = now_ms() - mid
  if eng.world_snapshot() != n * 4 - 288 * 3 ||
    eng.active_action_count() != n - 288 ||
    eng.clock_status().jumps_used != 24 {
    abort("final world mismatch")
  }
  (rewind_ms, forward_ms)
}

///|
fn median_us(ms : Array[Double]) -> Int32 {
  ms.sort()
  (ms[ms.length() / 2] * 1000.0 + 0.5).to_int()
}

///|
fn hourly_events(
  origin : @engine.GameTime,
  n : Int32,
) -> Array[@engine.ScheduledEvent[Int32]] {
  let events : Array[@engine.ScheduledEvent[Int32]] = Array::makei(n, fn(i) {
    {
      id: "hour-" + i.to_string(),
      at: origin.try_add_minutes((i + 1).to_int64() * 60L).unwrap(),
      payload: 1,
    }
  })
  events
}

///|
/// Retain 144 events of 12k or 24k. Both runs target the same minute, with
/// either a usable checkpoint at hour 120 or an explicitly cleared cache.
fn deep_sample(
  rules : @engine.StoryRules[Int32, Int32, Int32, Unit, Unit],
  events : Array[@engine.ScheduledEvent[Int32]],
  hit : Bool,
) -> Double {
  let e = @engine.TimelineEngine::start(rules, static_events=events)
  e.enable_acceleration(
    @engine.AccelerationOptions::new(
      fn(w) { w },
      checkpoint_interval=120,
      max_checkpoints=events.length() / 24,
    ),
  )
  for _ in events {
    ignore(e.act(3).unwrap())
  }
  if !hit {
    e.clear_checkpoints()
  }
  let target = rules.origin.date().try_add_days(6).unwrap()
  let start = now_ms()
  let report = e.jump_to_date(target).unwrap()
  let elapsed = now_ms() - start
  let dropped = events.length() - 144
  let stats = e.acceleration_stats()
  if stats.checkpoint_hits != (if hit { 1 } else { 0 }) ||
    stats.full_replays != (if hit { 0 } else { 1 }) ||
    report.pruned_actions.length() != dropped ||
    report.invalidated_event_ids.length() != dropped ||
    report.invalidated_event_ids[0] != events[144].id ||
    report.invalidated_event_ids[dropped - 1] != events[events.length() - 1].id ||
    e.world_snapshot() != 144 * 4 ||
    e.active_action_count() != 144 {
    abort("deep rewind mismatch")
  }
  let next = e.advance_minutes(60).unwrap()
  if next.triggered_events.length() != 1 ||
    next.triggered_events[0].id != events[144].id {
    abort("discarded event did not refire")
  }
  elapsed
}

///|
fn measure_deep(origin : @engine.GameTime, n : Int32) -> Unit {
  let rules = {
    ..scenario(origin),
    max_date: origin.date().try_add_days(n / 24).unwrap(),
  }
  let events = hourly_events(origin, n)
  let hits = []
  let misses = []
  for round = 0; round < 9; round = round + 1 {
    for mode in 0..<2 {
      let hit = (round + mode) % 2 == 0
      let ms = deep_sample(rules, events, hit)
      if round >= 2 {
        if hit {
          hits.push(ms)
        } else {
          misses.push(ms)
        }
      }
    }
  }
  println(
    "deep n=\{n} keep=144 (us per jump) hit=\{median_us(hits)} miss=\{median_us(misses)}",
  )
}

///|
fn main {
  let rules = scenario(@engine.GameTime::new(2012, 1, 1, 0, 0).unwrap())
  let events = hourly_events(rules.origin, 12000)
  let full_back = []
  let full_forward = []
  let cached_back = []
  let cached_forward = []
  for round = 0; round < 9; round = round + 1 {
    for mode = 0; mode < 2; mode = mode + 1 {
      let accelerated = (round + mode) % 2 == 1
      let (back, forward) = sample(rules, events, accelerated)
      if round >= 2 {
        if accelerated {
          cached_back.push(back)
          cached_forward.push(forward)
        } else {
          full_back.push(back)
          full_forward.push(forward)
        }
      }
    }
  }
  println(
    "12,000 actions + 12,000 static events. Median of 7 runs after 2 warmups (us per 12 jumps).",
  )
  println(
    "uncached rewind=\{median_us(full_back)} forward=\{median_us(full_forward)}",
  )
  println(
    "accelerated rewind=\{median_us(cached_back)} forward=\{median_us(cached_forward)}",
  )
  measure_deep(rules.origin, 12000)
  measure_deep(rules.origin, 24000)
}

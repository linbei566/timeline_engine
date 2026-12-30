///|
fn minute_events(
  origin : @timeline_engine.GameTime,
  n : Int32,
) -> Array[@timeline_engine.ScheduledEvent[ToyEvent]] {
  Array::makei(n, fn(i) {
    {
      id: i.to_string(),
      at: origin.try_add_minutes(i.to_int64() + 1L).unwrap(),
      payload: Ping("tick"),
    }
  })
}

///|
test "adaptive checkpoints reduce event-only rewind work at identical commit boundaries" {
  let t = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let events = minute_events(t, 256)
  let base = make_toy_rules(t, t.date(), [])
  let make = fn(calls : Ref[Int32]) {
    let rules = {
      ..base,
      apply_event: fn(w, ev) {
        calls.val = calls.val + 1
        (base.apply_event)(w, ev)
      },
    }
    let e = @timeline_engine.TimelineEngine::start(
      rules,
      static_events=events,
      minute_jumps=true,
    )
    e.enable_acceleration(
      @timeline_engine.AccelerationOptions::new(
        clone_toy_world,
        checkpoint_interval=32,
        max_checkpoints=16,
      ),
    )
    e
  }
  let baseline_calls = Ref(0)
  let adaptive_calls = Ref(0)
  let baseline = make(baseline_calls)
  let adaptive = make(adaptive_calls)
  adaptive.set_checkpoint_work_limit(Some(16))
  for _ in events {
    assert_eq(baseline.advance_minutes(1), adaptive.advance_minutes(1))
  }
  assert_eq(baseline.acceleration_stats().checkpoint_count, 0)
  assert_eq(adaptive.acceleration_stats().checkpoint_count, 16)
  assert_eq(baseline_calls.val, 256)
  assert_eq(adaptive_calls.val, 256)
  baseline_calls.val = 0
  adaptive_calls.val = 0
  for minute in [239L, 191L, 127L, 63L] {
    let target = t.try_add_minutes(minute).unwrap()
    assert_eq(
      baseline.jump_to_time(target).unwrap(),
      adaptive.jump_to_time(target).unwrap(),
    )
    assert_engines_identical(baseline, adaptive)
  }
  assert_eq(baseline_calls.val, 620)
  assert_eq(adaptive_calls.val, 60)
  assert_eq(baseline.acceleration_stats().full_replays, 4)
  assert_eq(adaptive.acceleration_stats().full_replays, 0)
  assert_eq(adaptive.acceleration_stats().checkpoint_hits, 4)
}

///|
test "adaptive cadence counts committed actions and events but ignores failed and idle work" {
  let t = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let at = fn(m : Int64) { t.try_add_minutes(m).unwrap() }
  let rules = {
    ..make_toy_rules(t, t.date(), []),
    can_arrive: fn(_, target) {
      if target == at(3L) {
        Err("closed")
      } else {
        Ok(())
      }
    },
  }
  let e = @timeline_engine.TimelineEngine::start(
    rules,
    static_events=minute_events(t, 17),
    minute_jumps=true,
  )
  let opts = @timeline_engine.AccelerationOptions::new(
    clone_toy_world,
    checkpoint_interval=2,
  )
  e.set_checkpoint_work_limit(Some(1))
  e.enable_acceleration(opts)
  e.set_checkpoint_work_limit(Some(4))
  let count = fn() { e.acceleration_stats().checkpoint_count }
  ignore(e.act(DoWork("one", 1)).unwrap())
  assert_eq(count(), 0)
  assert_true(check_minute_jump(e, at(3L)) is Err(ArrivalBlocked(_)))
  ignore(e.preview_jump_to_time(at(10L)).unwrap())
  ignore(e.advance_seconds(119).unwrap())
  assert_eq(count(), 0)
  ignore(e.advance_seconds(1).unwrap())
  assert_eq(count(), 1)
  // Crossing several thresholds in one transaction freezes only its end.
  ignore(e.jump_to_time(at(17L)).unwrap())
  assert_eq(count(), 2)
  ignore(e.advance_minutes(10).unwrap())
  ignore(e.act(DoWork("two", 0)).unwrap())
  assert_eq(count(), 2)
  ignore(e.act(DoWork("three", 0)).unwrap())
  assert_eq(count(), 3)
  // The fixed interval and the work limit can coincide on the same step.
  e.set_checkpoint_work_limit(Some(2))
  ignore(e.act(DoWork("four", 0)).unwrap())
  ignore(e.act(DoWork("five", 0)).unwrap())
  assert_eq(count(), 4)
  for off in [None, Some(0), Some(-1)] {
    e.set_checkpoint_work_limit(Some(1))
    e.set_checkpoint_work_limit(off)
    ignore(e.act(DoWork("six", 0)).unwrap())
    assert_eq(count(), 4)
    ignore(e.act(DoWork("seven", 0)).unwrap())
    assert_eq(count(), 5)
    assert_true(e.drop_checkpoint_at(4))
  }
  e.set_checkpoint_work_limit(Some(1))
  e.disable_acceleration()
  e.enable_acceleration(opts)
  let before = count()
  ignore(e.act(DoWork("fresh", 0)).unwrap())
  assert_eq(count(), before)
}

///|
test "adaptive checkpoints seed loaded histories and rebase at fork and rewind" {
  let t = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let at = fn(m : Int64) { t.try_add_minutes(m).unwrap() }
  let rules = make_toy_rules(t, t.date(), [])
  let static_events = minute_events(t, 24)
  let original = @timeline_engine.TimelineEngine::start(
    rules,
    static_events~,
    minute_jumps=true,
  )
  ignore(original.advance_minutes(12).unwrap())
  let save = original.save()
  let e = @timeline_engine.TimelineEngine::load(
    rules,
    save,
    static_events~,
    minute_jumps=true,
  ).unwrap()
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(
      clone_toy_world,
      checkpoint_interval=0,
    ),
  )
  let count = fn() { e.acceleration_stats().checkpoint_count }
  assert_eq(count(), 0)
  e.set_checkpoint_work_limit(Some(6))
  e.set_checkpoint_work_limit(Some(6))
  assert_eq(count(), 1)
  assert_eq(e.acceleration_stats().full_replays, 0)
  assert_eq(e.save(), save)
  let child = e.fork().unwrap()
  assert_eq(child.acceleration_stats().checkpoint_count, 0)
  ignore(child.advance_minutes(5).unwrap())
  assert_eq(child.acceleration_stats().checkpoint_count, 0)
  ignore(child.advance_minutes(1).unwrap())
  assert_eq(child.acceleration_stats().checkpoint_count, 1)
  assert_eq(count(), 1)
  assert_eq(e.save(), save)
  // After dropping the minute-19 checkpoint, 4 retained events follow
  // minute 12. Two more are sufficient to refill the work limit.
  ignore(e.advance_minutes(7).unwrap())
  assert_eq(count(), 2)
  ignore(check_minute_jump(e, at(16L)).unwrap())
  assert_eq(count(), 1)
  ignore(e.advance_minutes(1).unwrap())
  assert_eq(count(), 1)
  ignore(e.advance_minutes(1).unwrap())
  assert_eq(count(), 2)
  assert_eq(e.view(), { ..child.view(), jumps_used: 1, })
  // Clearing after two more events must also discard that partial interval.
  ignore(child.advance_minutes(2).unwrap())
  child.clear_checkpoints()
  ignore(child.advance_minutes(4).unwrap())
  assert_eq(child.acceleration_stats().checkpoint_count, 0)
  // A deep miss is expensive enough to freeze the new target. Returning
  // there after refilling the suffix should hit without creating duplicates.
  ignore(check_minute_jump(e, at(9L)).unwrap())
  assert_eq(count(), 1)
  assert_eq(e.acceleration_stats().full_replays, 1)
  ignore(e.advance_minutes(15).unwrap())
  ignore(check_minute_jump(e, at(9L)).unwrap())
  assert_eq(count(), 1)
  assert_eq(e.acceleration_stats().checkpoint_hits, 2)
  assert_eq(e.world_snapshot().counter, 9)
}

///|
test "an oversized fixed-interval checkpoint preserves every admitted checkpoint" {
  let t = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let e = @timeline_engine.TimelineEngine::start(
    make_toy_rules(t, t.date(), []),
    minute_jumps=true,
  )
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(
      clone_toy_world,
      checkpoint_interval=1,
      max_checkpoints=2,
      estimate_world_size=Some(fn(w) { if w.counter > 20 { 5L } else { 2L } }),
      memory_budget=Some(4L),
    ),
  )
  ignore(e.act(DoWork("a", 1)).unwrap())
  ignore(e.act(DoWork("b", 1)).unwrap())
  assert_eq(e.acceleration_stats().checkpoint_count, 2)
  ignore(e.act(DoWork("oversized", 1)).unwrap())
  let stats = e.acceleration_stats()
  assert_eq((stats.checkpoint_count, stats.estimated_checkpoint_units), (2, 4L))
  for m in [2L, 1L] {
    ignore(e.jump_to_time(t.try_add_minutes(m).unwrap()).unwrap())
    assert_eq(e.world_snapshot().counter, m.to_int() * 10)
  }
  assert_eq(e.acceleration_stats().checkpoint_hits, 2)
}

///|
test "fork clones one frontier, never probes or freezes it, then counts only new work" {
  let t = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let rules = make_toy_rules(t, t.date(), [])
  let static_events = minute_events(t, 12)
  for estimate in [false, true] {
    for limit in [None, Some(4)] {
      let clones = Ref(0)
      let probes = Ref(0)
      let opts = @timeline_engine.AccelerationOptions::new(
        fn(w) {
          clones.val += 1
          clone_toy_world(w)
        },
        estimate_world_size=if estimate {
          Some(fn(_) {
            probes.val += 1
            1L
          })
        } else {
          None
        },
      )
      let e = @timeline_engine.TimelineEngine::start(
        rules,
        static_events~,
        minute_jumps=true,
      )
      e.enable_acceleration(opts)
      e.set_checkpoint_work_limit(limit)
      ignore(e.act(DoWork("seed", 4)).unwrap())
      ignore(e.advance_minutes(3).unwrap())
      let saved = e.save()
      let stats = e.acceleration_stats()
      clones.val = 0
      probes.val = 0
      let child = e.fork().unwrap()
      let initial = child.acceleration_stats()
      assert_eq((clones.val, probes.val, initial.checkpoint_count), (1, 0, 0))
      assert_true(initial.frontier_valid)
      assert_eq(e.acceleration_stats(), stats)
      assert_eq(child.save(), saved)
      // Reset neither cadence explicitly. The parent already had one action
      // and, in adaptive mode, three uncheckpointed events before the fork.
      if limit is Some(_) {
        ignore(child.advance_minutes(3).unwrap())
      } else {
        for _ in 0..<31 {
          ignore(child.act(DoWork("new", 0)).unwrap())
        }
      }
      let before = child.acceleration_stats().checkpoint_count
      if limit is Some(_) {
        ignore(child.advance_minutes(1).unwrap())
      } else {
        ignore(child.act(DoWork("new", 0)).unwrap())
      }
      let after = child.acceleration_stats().checkpoint_count
      assert_eq((before, after), (0, 1))
      let at_checkpoint = child.view()
      ignore(child.advance_minutes(1).unwrap())
      ignore(child.jump_to_time(at_checkpoint.current_time).unwrap())
      assert_eq(child.acceleration_stats().checkpoint_hits, 1)
      assert_eq(child.view(), { ..at_checkpoint, jumps_used: 1, })
      assert_eq(e.save(), saved)
      // Explicitly enabling acceleration on a trusted load still seeds it.
      let loaded = @timeline_engine.TimelineEngine::load(
        rules,
        saved,
        static_events~,
        minute_jumps=true,
      ).unwrap()
      loaded.enable_acceleration(opts)
      assert_eq(loaded.acceleration_stats().checkpoint_count, 1)
      assert_eq(loaded.acceleration_stats().full_replays, 0)
    }
  }
}

///|
test "fixed cadence keeps event-only checkpoints spread after the work limit is disabled" {
  let t = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let base = make_toy_rules(t, t.date(), [])
  let calls = Ref(0)
  let rules = {
    ..base,
    apply_event: fn(w, ev) {
      calls.val += 1
      (base.apply_event)(w, ev)
    },
  }
  for event_only in [false, true] {
    let e = @timeline_engine.TimelineEngine::start(
      rules,
      static_events=minute_events(t, 60),
      minute_jumps=true,
    )
    e.enable_acceleration(
      @timeline_engine.AccelerationOptions::new(
        clone_toy_world,
        checkpoint_interval=1,
        max_checkpoints=4,
      ),
    )
    if event_only {
      e.set_checkpoint_work_limit(Some(5))
    }
    for minutes in [30, 5, 5, 20] {
      if event_only {
        ignore(e.advance_minutes(minutes).unwrap())
      } else {
        ignore(e.act(DoWork("step", minutes)).unwrap())
      }
    }
    assert_eq(e.acceleration_stats().checkpoint_count, 4)
    e.set_checkpoint_work_limit(None)
    ignore(e.act(DoWork("evict", 0)).unwrap())
    calls.val = 0
    ignore(e.jump_to_time(t.try_add_minutes(35L).unwrap()).unwrap())
    let replay_to_35 = calls.val
    ignore(e.jump_to_time(t.try_add_minutes(30L).unwrap()).unwrap())
    let stats = e.acceleration_stats()
    // With equal action prefixes the dense middle (35) goes. A pure
    // fixed-interval history retains its old action-distance tie break.
    assert_eq(
      (replay_to_35, calls.val, stats.checkpoint_hits),
      if event_only {
        (5, 5, 2)
      } else {
        (0, 30, 1)
      },
    )
  }
}

///|
test "adaptive eviction preserves distant event-only prefixes and respects count and size limits" {
  let t = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let rules = make_toy_rules(t, t.date(), [])
  let static_events = minute_events(t, 80)
  let make = fn(opts : @timeline_engine.AccelerationOptions[ToyWorld]) {
    let e = @timeline_engine.TimelineEngine::start(
      rules,
      static_events~,
      minute_jumps=true,
    )
    e.enable_acceleration(opts)
    e.set_checkpoint_work_limit(Some(4))
    e
  }
  let opts = @timeline_engine.AccelerationOptions::new(
    clone_toy_world,
    max_checkpoints=4,
  )
  let e = make(opts)
  for _ in 0..<20 {
    ignore(e.advance_minutes(4).unwrap())
    assert_true(e.acceleration_stats().checkpoint_count <= 4)
  }
  assert_eq(e.acceleration_stats().checkpoint_count, 4)
  // All checkpoints have action prefix zero. FIFO would only retain
  // minutes 68..80 and force a full replay to get back to minute 30.
  ignore(e.jump_to_time(t.try_add_minutes(30L).unwrap()).unwrap())
  assert_eq(e.acceleration_stats().checkpoint_hits, 1)
  assert_eq(e.world_snapshot().counter, 30)
  let probes = Ref(0)
  let sized = make({
    ..opts,
    memory_budget: Some(4L),
    estimate_world_size: Some(fn(w) {
      probes.val = probes.val + 1
      w.log.push("estimator")
      if w.counter >= 16 {
        5L
      } else {
        2L
      }
    }),
  })
  for _ in 0..<4 {
    ignore(sized.advance_minutes(4).unwrap())
    assert_true(sized.acceleration_stats().estimated_checkpoint_units <= 4L)
  }
  // A candidate larger than the entire budget must not flush the cache.
  assert_eq(sized.acceleration_stats().checkpoint_count, 2)
  assert_eq(probes.val, 4)
  ignore(sized.advance_minutes(1).unwrap())
  assert_eq(probes.val, 4)
  ignore(sized.jump_to_time(t.try_add_minutes(12L).unwrap()).unwrap())
  assert_eq(sized.acceleration_stats().checkpoint_hits, 1)
  assert_eq(sized.world_snapshot().log.length(), 12)
  for
    disabled in [
      { ..opts, max_checkpoints: 0, },
      { ..opts, memory_budget: Some(0L), },
    ] {
    let no_cp = make(disabled)
    ignore(no_cp.advance_minutes(8).unwrap())
    assert_eq(no_cp.acceleration_stats().checkpoint_count, 0)
  }
}

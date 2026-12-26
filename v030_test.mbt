///|
/// Comprehensive black-box & adversarial test suite for v0.3.0:
/// - Direction A: opaque TimelineEngine, read-only CalendarDate/GameTime, RulesMeta, memories_snapshot, try_add_days
/// - Direction B: StaticEventIndex validation, O(log E + K) merge, no-batching iron law, ID collision rejection
/// - Direction C: Weekday O(1) parity, Daily/EveryNDays/Weekly/Monthly(Skip|ClampToMonthEnd), budget guard
/// - Direction E2: zero redundant full replay on enable_acceleration() after load()
/// - Random Event-Source Migration Differential Test (1,000 fixed events + dynamic events across 4 splits & 16 policies)

///|
#derive(Eq, Debug)
struct V3World {
  log : Array[String]
  cancel_b : Bool
  spawn_b : Bool
  tick_sum : Int32
}

///|
#derive(Eq, Debug)
enum V3Action {
  Step(String, Int32)
  FlipCancel(Bool)
  FlipSpawn(Bool)
}

///|
#derive(Eq, Debug)
enum V3Event {
  Fixed(String, Int32)
  CancelB
  SpawnB
  DynB
}

///|
#derive(Eq, Debug)
enum V3Mem {
  Saw(Int32)
}

///|
enum V3Obs {
  ReadSum
}

///|
fn clone_v3_world(w : V3World) -> V3World {
  let log_copy : Array[String] = []
  for i = 0; i < w.log.length(); i = i + 1 {
    log_copy.push(w.log[i])
  }
  {
    log: log_copy,
    cancel_b: w.cancel_b,
    spawn_b: w.spawn_b,
    tick_sum: w.tick_sum,
  }
}

///|
fn v3_equal(a : V3World, b : V3World) -> Bool {
  a.log == b.log &&
  a.cancel_b == b.cancel_b &&
  a.spawn_b == b.spawn_b &&
  a.tick_sum == b.tick_sum
}

///|
test "v0.3 Direction A: rules_meta, memories_snapshot isolation, read-only date pattern match, and try_add_days" {
  let origin = @timeline_engine.GameTime::new(2024, 2, 28, 10, 15).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  // Read-only pub struct supports field reading and pattern matching externally
  let { year, month, day, hour, minute, } = origin
  assert_eq(year, 2024)
  assert_eq(month, 2)
  assert_eq(day, 28)
  assert_eq(hour, 10)
  assert_eq(minute, 15)
  assert_eq(origin.try_add_days(1).unwrap().format(), "2024-02-29 10:15")
  assert_eq(origin.try_add_days(-28).unwrap().format(), "2024-01-31 10:15")

  let rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.meta",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: Some(5),
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _ev) { { world: w, summary: "", } },
    prepare_action: fn(_w, _at, a) {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: fn(w, _rec) { { world: w, summary: "ok", } },
    collect_live_memories: fn(_w, _rec) { [Saw(7)] },
    observe_world: fn(w, _at, _o) {
      Ok({ summary: "sum", fact_id: "s", memories: [Saw(w.tick_sum)], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
  let eng = @timeline_engine.TimelineEngine::try_start(rules).unwrap()
  let meta = eng.rules_meta()
  assert_eq(meta.story_id, "v03.meta")
  assert_eq(meta.rules_version, "1.0.0")
  assert_eq(meta.origin, origin)
  assert_eq(meta.max_date, max_d)
  assert_eq(meta.max_jumps, Some(5))
  assert_eq(eng.static_event_count(), 0)

  let _ = eng.act(Step("a", 0)).unwrap()
  let mems = eng.memories_snapshot()
  assert_eq(mems, [Saw(7)])
  // Mutating returned memories_snapshot must NOT pollute engine internals
  mems.push(Saw(999))
  assert_eq(eng.memories_snapshot(), [Saw(7)])
}

///|
test "v0.3 Direction E2: enable_acceleration after load avoids redundant full replay" {
  let origin = @timeline_engine.GameTime::new(2025, 1, 1, 8, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 12, 31).unwrap()
  let init_calls : Ref[Int32] = Ref(0)
  let apply_calls : Ref[Int32] = Ref(0)
  let ev1_at = origin.try_add_minutes(5L).unwrap()
  let static_evs : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "st_1", at: ev1_at, payload: Fixed("st_1", 10), },
  ]
  let rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.e2",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      init_calls.val = init_calls.val + 1
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, ev) {
      let nw = clone_v3_world(w)
      match ev.payload {
        Fixed(id, v) => {
          nw.log.push("ev:" + id)
          { world: { ..nw, tick_sum: nw.tick_sum + v, }, summary: id, }
        }
        _ => { world: nw, summary: "", }
      }
    },
    prepare_action: fn(_w, _at, a) {
      match a {
        Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
        _ => Ok({ duration_minutes: 0, committed_payload: a, })
      }
    },
    apply_action: fn(w, rec) {
      apply_calls.val = apply_calls.val + 1
      let nw = clone_v3_world(w)
      match rec.payload {
        Step(tag, _) => {
          nw.log.push("act:" + tag)
          { world: { ..nw, tick_sum: nw.tick_sum + 1, }, summary: tag, }
        }
        _ => { world: nw, summary: "", }
      }
    },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(w, _at, _o) {
      Ok({ summary: "ok", fact_id: "o", memories: [Saw(w.tick_sum)], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
  let src = @timeline_engine.TimelineEngine::try_start(
    rules,
    static_events=static_evs,
  ).unwrap()
  let _ = src.act(Step("s1", 10)).unwrap()
  let _ = src.act(Step("s2", 10)).unwrap()
  let _ = src.act(Step("s3", 10)).unwrap()
  let saved = src.save()
  let expected_world = src.world_snapshot()

  // Reset counters right before load() + enable_acceleration()
  init_calls.val = 0
  apply_calls.val = 0
  let restored = @timeline_engine.TimelineEngine::load(
    rules,
    saved,
    static_events=static_evs,
  ).unwrap()
  assert_eq(init_calls.val, 1)
  assert_eq(apply_calls.val, 3)

  // Calling enable_acceleration immediately after load MUST NOT re-run initial_world or apply_action!
  restored.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  assert_eq(init_calls.val, 1)
  assert_eq(apply_calls.val, 3)
  assert_eq(restored.acceleration_stats().full_replays, 0)
  assert_true(restored.acceleration_stats().frontier_valid)
  assert_true(v3_equal(restored.world_snapshot(), expected_world))
  assert_eq(init_calls.val, 1)
  assert_eq(apply_calls.val, 3)

  // Subsequent act advances directly from adopted Frontier (only +1 apply_action, 0 initial_world!)
  let _ = restored.act(Step("s4", 5)).unwrap()
  assert_eq(init_calls.val, 1)
  assert_eq(apply_calls.val, 4)
  assert_eq(restored.world_snapshot().tick_sum, 14)
}

///|
test "v0.3 Direction B: static validation, no-batching iron law, caller-array isolation, and ID collision rollback" {
  let origin = @timeline_engine.GameTime::new(2025, 5, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 5, 31).unwrap()
  let t10 = origin.try_add_minutes(10L).unwrap()
  let before_origin = origin.try_add_minutes(-1L).unwrap()
  let after_max = @timeline_engine.GameTime::new(2025, 6, 1, 0, 0).unwrap()

  // 1. Static validation rejects at <= origin, at > max_date, and duplicate IDs
  assert_true(
    @timeline_engine.validate_static_events(origin, max_d, [
      { id: "bad_origin", at: origin, payload: Fixed("x", 1), },
    ])
    is Err(InvalidStaticEvent(_)),
  )
  assert_true(
    @timeline_engine.validate_static_events(origin, max_d, [
      { id: "bad_before", at: before_origin, payload: Fixed("x", 1), },
    ])
    is Err(InvalidStaticEvent(_)),
  )
  assert_true(
    @timeline_engine.validate_static_events(origin, max_d, [
      { id: "bad_after", at: after_max, payload: Fixed("x", 1), },
    ])
    is Err(InvalidStaticEvent(_)),
  )
  assert_true(
    @timeline_engine.validate_static_events(origin, max_d, [
      { id: "dup", at: t10, payload: Fixed("a", 1), },
      {
        id: "dup",
        at: t10.try_add_minutes(1L).unwrap(),
        payload: Fixed("b", 2),
      },
    ])
    is Err(EventIdConflict(_)),
  )

  // 2. Iron Law #1 (No Batching): static "ev_a_sta" cancels same-minute dynamic "ev_b_dyn"
  //    before static "ev_c_sta" runs (equal-length IDs preserve a < b < c under MoonBit String Compare)
  let cancel_rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.nobatch.cancel",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(w) {
      if w.cancel_b {
        []
      } else {
        [{ id: "ev_b_dyn", at: t10, payload: DynB, }]
      }
    },
    apply_event: fn(w, ev) {
      let nw = clone_v3_world(w)
      nw.log.push(ev.id)
      match ev.payload {
        CancelB => { world: { ..nw, cancel_b: true, }, summary: "cancel_b", }
        _ => { world: nw, summary: ev.id, }
      }
    },
    prepare_action: fn(_w, _at, a) {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: fn(w, _rec) { { world: w, summary: "", } },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(_w, _at, _o) {
      Ok({ summary: "", fact_id: "o", memories: [], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
  let caller_static : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "ev_c_sta", at: t10, payload: Fixed("c", 1), },
    { id: "ev_a_sta", at: t10, payload: CancelB, },
  ]
  let eng_cancel = @timeline_engine.TimelineEngine::try_start(
    cancel_rules,
    static_events=caller_static,
  ).unwrap()
  // Mutating caller's array after start must NOT affect engine's immutable static index
  caller_static.push({ id: "ev_z_inj", at: t10, payload: Fixed("z", 99), })
  assert_eq(eng_cancel.static_event_count(), 2)
  let rep_cancel = eng_cancel.advance_minutes(10).unwrap()
  assert_eq(rep_cancel.triggered_events.length(), 2)
  assert_eq(eng_cancel.view().fired_event_ids, ["ev_a_sta", "ev_c_sta"])
  assert_eq(eng_cancel.world_snapshot().log, ["ev_a_sta", "ev_c_sta"])

  // 3. Reverse Iron Law #1: static "ev_a_sta" spawns same-minute dynamic "ev_b_dyn" BEFORE static "ev_c_sta" runs
  let spawn_rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    ..cancel_rules,
    story_id: "v03.nobatch.spawn",
    scheduled_events: fn(w) {
      if w.spawn_b {
        [{ id: "ev_b_dyn", at: t10, payload: DynB, }]
      } else {
        []
      }
    },
    apply_event: fn(w, ev) {
      let nw = clone_v3_world(w)
      nw.log.push(ev.id)
      match ev.payload {
        SpawnB => { world: { ..nw, spawn_b: true, }, summary: "spawn_b", }
        _ => { world: nw, summary: ev.id, }
      }
    },
  }
  let eng_spawn = @timeline_engine.TimelineEngine::try_start(spawn_rules, static_events=[
    { id: "ev_c_sta", at: t10, payload: Fixed("c", 1), },
    { id: "ev_a_sta", at: t10, payload: SpawnB, },
  ]).unwrap()
  let _ = eng_spawn.advance_minutes(10).unwrap()
  assert_eq(eng_spawn.view().fired_event_ids, [
    "ev_a_sta", "ev_b_dyn", "ev_c_sta",
  ])

  // 4. Iron Law #2: Static/dynamic ID collision rejected atomically on try_start, act, AND event-triggered advance,
  //    preserving 100% parity between accelerated and uncached engines with ZERO state pollution
  let collide_rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    ..cancel_rules,
    story_id: "v03.collide",
    scheduled_events: fn(w) {
      if w.spawn_b {
        // Collides with static event "c_static"!
        [{ id: "c_static", at: t10, payload: DynB, }]
      } else {
        []
      }
    },
    apply_action: fn(w, rec) {
      let nw = clone_v3_world(w)
      match rec.payload {
        FlipSpawn(flag) => { world: { ..nw, spawn_b: flag, }, summary: "flip", }
        _ => { world: nw, summary: "", }
      }
    },
  }
  let collide_static : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "c_static", at: t10, payload: Fixed("c", 1), },
  ]
  // 4a. try_start rejects initial world already colliding with static_events
  let init_collide_rules = {
    ..collide_rules,
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: true, tick_sum: 0, }
    },
  }
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      init_collide_rules,
      static_events=collide_static,
    )
    is Err(EventIdConflict(_)),
  )

  // 4b. validate_static_events rejects origin.date() > max_date even on empty static list
  let empty_evs : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  assert_true(
    @timeline_engine.validate_static_events(
      @timeline_engine.GameTime::new(2025, 6, 1, 0, 0).unwrap(),
      max_d,
      empty_evs,
    )
    is Err(CorruptedSave(_)),
  )

  // 4c. Action introducing a colliding dynamic event aborts atomically on BOTH accelerated & uncached
  let eng_acc = @timeline_engine.TimelineEngine::try_start(
    collide_rules,
    static_events=collide_static,
  ).unwrap()
  eng_acc.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  let eng_unc = @timeline_engine.TimelineEngine::try_start(
    collide_rules,
    static_events=collide_static,
  ).unwrap()
  let before_clock = eng_acc.clock_status()
  let before_world = eng_acc.world_snapshot()
  assert_true(eng_acc.act(FlipSpawn(true)) is Err(EventIdConflict(_)))
  assert_true(eng_unc.act(FlipSpawn(true)) is Err(EventIdConflict(_)))
  assert_eq(eng_acc.clock_status(), before_clock)
  assert_eq(eng_unc.clock_status(), before_clock)
  assert_true(v3_equal(eng_acc.world_snapshot(), before_world))
  assert_true(v3_equal(eng_unc.world_snapshot(), before_world))
  // Subsequent valid action succeeds identically on BOTH accelerated and uncached (no divergence!)
  assert_true(eng_acc.act(FlipSpawn(false)) is Ok(_))
  assert_true(eng_unc.act(FlipSpawn(false)) is Ok(_))
  assert_eq(eng_acc.save(), eng_unc.save())

  // 4d. Earlier event mutating world into a static/dynamic collision aborts advance/jump atomically
  let ev_collide_rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    ..collide_rules,
    story_id: "v03.ev_collide",
    apply_event: fn(w, ev) {
      let nw = clone_v3_world(w)
      nw.log.push(ev.id)
      match ev.payload {
        SpawnB => { world: { ..nw, spawn_b: true, }, summary: "spawn_collide", }
        _ => { world: nw, summary: ev.id, }
      }
    },
  }
  let t5 = origin.try_add_minutes(5L).unwrap()
  let ev_collide_static : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "a_trigger", at: t5, payload: SpawnB, },
    { id: "c_static", at: t10, payload: Fixed("c", 1), },
  ]
  let eng_ev_acc = @timeline_engine.TimelineEngine::try_start(
    ev_collide_rules,
    static_events=ev_collide_static,
  ).unwrap()
  eng_ev_acc.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  let eng_ev_unc = @timeline_engine.TimelineEngine::try_start(
    ev_collide_rules,
    static_events=ev_collide_static,
  ).unwrap()
  assert_true(eng_ev_acc.advance_minutes(10) is Err(EventIdConflict(_)))
  assert_true(eng_ev_unc.advance_minutes(10) is Err(EventIdConflict(_)))
  assert_true(eng_ev_acc.jump_to_ymd(2025, 5, 2) is Err(EventIdConflict(_)))
  assert_true(eng_ev_unc.jump_to_ymd(2025, 5, 2) is Err(EventIdConflict(_)))
  assert_eq(eng_ev_acc.clock_status().current_time, origin)
  assert_eq(eng_ev_unc.clock_status().current_time, origin)

  // 5. StepReport isolation: mutating returned StepReport arrays must NOT corrupt last_step_report()
  let rep_iso = eng_spawn.advance_minutes(0).unwrap()
  let rep_act = eng_acc.advance_minutes(10).unwrap()
  assert_eq(rep_act.triggered_events.length(), 1)
  rep_act.triggered_events.clear()
  let stored = eng_acc.last_step_report().unwrap()
  assert_eq(stored.triggered_events.length(), 1)
  let _ = rep_iso
}

///|
test "v0.3 Direction C: Weekday O(1) parity and Recurrence (Daily/EveryNDays/Weekly/Monthly/Budget)" {
  // Known historical & boundary weekdays
  assert_eq(
    @timeline_engine.CalendarDate::new(1, 1, 1).unwrap().weekday(),
    @timeline_engine.Weekday::Mon,
  )
  assert_eq(
    @timeline_engine.CalendarDate::new(1970, 1, 1).unwrap().weekday(),
    @timeline_engine.Weekday::Thu,
  )
  assert_eq(
    @timeline_engine.CalendarDate::new(2000, 2, 29).unwrap().weekday(),
    @timeline_engine.Weekday::Tue,
  )
  assert_eq(
    @timeline_engine.CalendarDate::new(2012, 7, 28).unwrap().weekday(),
    @timeline_engine.Weekday::Sat,
  )
  assert_eq(
    @timeline_engine.CalendarDate::new(2024, 2, 29).unwrap().weekday(),
    @timeline_engine.Weekday::Thu,
  )
  assert_eq(
    @timeline_engine.CalendarDate::new(2026, 7, 28).unwrap().weekday(),
    @timeline_engine.Weekday::Tue,
  )
  assert_eq(
    @timeline_engine.CalendarDate::new(2026, 12, 25).unwrap().weekday(),
    @timeline_engine.Weekday::Fri,
  )
  assert_eq(
    @timeline_engine.CalendarDate::new(9999, 12, 31).unwrap().weekday(),
    @timeline_engine.Weekday::Fri,
  )

  // Daily == EveryNDays(1)
  let d1 = @timeline_engine.CalendarDate::new(2026, 7, 1).unwrap()
  let d10 = @timeline_engine.CalendarDate::new(2026, 7, 10).unwrap()
  let daily_evs = @timeline_engine.generate_recurring_events({
    rule_id: "r",
    pattern: Daily,
    start_date: d1,
    end_date: d10,
    hour: 9,
    minute: 0,
    payload: fn(_) { 1 },
  }).unwrap()
  let every1_evs = @timeline_engine.generate_recurring_events({
    rule_id: "r",
    pattern: EveryNDays(1),
    start_date: d1,
    end_date: d10,
    hour: 9,
    minute: 0,
    payload: fn(_) { 1 },
  }).unwrap()
  assert_eq(daily_evs.length(), 10)
  assert_eq(daily_evs, every1_evs)

  // EveryNDays(3) sub-window preserves phase anchored at rule.start_date (2026-07-01 -> 1, 4, 7, 10)
  let win_evs = @timeline_engine.generate_recurring_events_in_window(
    {
      rule_id: "step3",
      pattern: EveryNDays(3),
      start_date: d1,
      end_date: d10,
      hour: 12,
      minute: 30,
      payload: fn(_) { 3 },
    },
    @timeline_engine.CalendarDate::new(2026, 7, 3).unwrap(),
    @timeline_engine.CalendarDate::new(2026, 7, 9).unwrap(),
  ).unwrap()
  assert_eq(win_evs.length(), 2)
  assert_eq(win_evs[0].at.format(), "2026-07-04 12:30")
  assert_eq(win_evs[1].at.format(), "2026-07-07 12:30")

  // Weekly deduplicates duplicate weekday entries
  let wk_evs = @timeline_engine.generate_recurring_events({
    rule_id: "wk",
    pattern: Weekly([Mon, Sat, Sat]),
    start_date: @timeline_engine.CalendarDate::new(2012, 7, 23).unwrap(),
    end_date: @timeline_engine.CalendarDate::new(2012, 7, 29).unwrap(),
    hour: 14,
    minute: 0,
    payload: fn(_) { 7 },
  }).unwrap()
  assert_eq(wk_evs.length(), 2)
  assert_eq(wk_evs[0].at.format(), "2012-07-23 14:00")
  assert_eq(wk_evs[1].at.format(), "2012-07-28 14:00")

  // Monthly(31, ClampToMonthEnd): Jan 31 -> Feb 29 (2024 leap) -> Mar 31 -> Apr 30 -> May 31 (ZERO drift!)
  let clamp_evs = @timeline_engine.generate_recurring_events({
    rule_id: "m31",
    pattern: Monthly(31, ClampToMonthEnd),
    start_date: @timeline_engine.CalendarDate::new(2024, 1, 1).unwrap(),
    end_date: @timeline_engine.CalendarDate::new(2024, 5, 31).unwrap(),
    hour: 18,
    minute: 0,
    payload: fn(_) { 31 },
  }).unwrap()
  assert_eq(clamp_evs.length(), 5)
  assert_eq(clamp_evs[0].at.format(), "2024-01-31 18:00")
  assert_eq(clamp_evs[1].at.format(), "2024-02-29 18:00")
  assert_eq(clamp_evs[2].at.format(), "2024-03-31 18:00")
  assert_eq(clamp_evs[3].at.format(), "2024-04-30 18:00")
  assert_eq(clamp_evs[4].at.format(), "2024-05-31 18:00")

  // Monthly(31, Skip) on non-leap 2025: Jan 31, Mar 31, May 31 only
  let skip_evs = @timeline_engine.generate_recurring_events({
    rule_id: "m31s",
    pattern: Monthly(31, Skip),
    start_date: @timeline_engine.CalendarDate::new(2025, 1, 1).unwrap(),
    end_date: @timeline_engine.CalendarDate::new(2025, 5, 31).unwrap(),
    hour: 18,
    minute: 0,
    payload: fn(_) { 31 },
  }).unwrap()
  assert_eq(skip_evs.length(), 3)
  assert_eq(skip_evs[0].at.format(), "2025-01-31 18:00")
  assert_eq(skip_evs[1].at.format(), "2025-03-31 18:00")
  assert_eq(skip_evs[2].at.format(), "2025-05-31 18:00")

  // Explicit budget protection: exact budget passes, budget-1 rejects (never silently truncates!),
  // and 8000-year range rejects immediately without hanging.
  assert_true(
    @timeline_engine.generate_recurring_events(
      {
        rule_id: "cap",
        pattern: Daily,
        start_date: d1,
        end_date: d10,
        hour: 8,
        minute: 0,
        payload: fn(_) { 1 },
      },
      max_events=10,
    )
    is Ok(_),
  )
  assert_true(
    @timeline_engine.generate_recurring_events(
      {
        rule_id: "cap",
        pattern: Daily,
        start_date: d1,
        end_date: d10,
        hour: 8,
        minute: 0,
        payload: fn(_) { 1 },
      },
      max_events=9,
    )
    is Err(RecurrenceBudgetExceeded(_)),
  )
  assert_true(
    @timeline_engine.generate_recurring_events(
      {
        rule_id: "huge",
        pattern: Daily,
        start_date: @timeline_engine.CalendarDate::new(1, 1, 1).unwrap(),
        end_date: @timeline_engine.CalendarDate::new(9999, 12, 31).unwrap(),
        hour: 0,
        minute: 0,
        payload: fn(_) { 1 },
      },
      max_events=5,
    )
    is Err(RecurrenceBudgetExceeded(_)),
  )
}

///|
/// Deterministic PRNG for Random Event-Source Migration Differential Test.
fn v3_lcg(seed : Ref[Int64]) -> Int32 {
  seed.val = (seed.val * 1103515245L + 12345L) & 0x7FFFFFFFL
  (seed.val >> 16).to_int()
}

///|
/// v0.3.0 Acceptance Gate: Random Event-Source Migration Differential Test.
/// Splits 1,000 fixed events across 4 engines (0/1000 pure dynamic, 1000/0 pure static,
/// 500/500 half split, random seeded split) alongside world-dependent dynamic events,
/// running identical randomized actions, jumps, rewinds, cache drops, and save/load
/// across all 16 EnginePolicy combinations + 9999-12-31 23:59 boundary.
test "v0.3 gate: random event-source migration across 1000 fixed + dynamic events and 16 policies" {
  let origin = @timeline_engine.GameTime::new(2025, 1, 1, 8, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 6, 30).unwrap()
  let fixed_all : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  let seed : Ref[Int64] = Ref(20260300L)

  // 1,000 fixed events distributed across Jan..May (4-way same-minute ties every 12h -> ~125 days)
  for i = 0; i < 1000; i = i + 1 {
    let min_offset = i / 4 * 720 + 5
    let at = origin.try_add_minutes(min_offset.to_int64()).unwrap()
    let id = "fx_" + (1000 + i).to_string()
    fixed_all.push({ id, at, payload: Fixed(id, i % 7 + 1), })
  }

  let split_500_st : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  let split_500_dy : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  let split_rnd_st : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  let split_rnd_dy : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  for i = 0; i < fixed_all.length(); i = i + 1 {
    let ev = fixed_all[i]
    if i % 2 == 0 {
      split_500_st.push(ev)
    } else {
      split_500_dy.push(ev)
    }
    if v3_lcg(seed) % 2 == 0 {
      split_rnd_st.push(ev)
    } else {
      split_rnd_dy.push(ev)
    }
  }

  let dyn_at_1 = origin.try_add_minutes(150L).unwrap()
  let dyn_at_2 = origin.try_add_minutes(400L).unwrap()

  let make_rules = fn(
    policy : @timeline_engine.EnginePolicy,
    dyn_fixed : Array[@timeline_engine.ScheduledEvent[V3Event]],
  ) -> @timeline_engine.StoryRules[V3World, V3Action, V3Event, V3Mem, V3Obs] {
    {
      story_id: "v03.migrate",
      rules_version: "1.0.0",
      origin,
      max_date: max_d,
      max_jumps: None,
      policy,
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(w) {
        let out : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
        for i = 0; i < dyn_fixed.length(); i = i + 1 {
          out.push(dyn_fixed[i])
        }
        // Truly world-dependent dynamic events always remain in dynamic source
        if !w.cancel_b {
          out.push({ id: "dyn_cond_1", at: dyn_at_1, payload: DynB, })
        }
        if w.spawn_b {
          out.push({ id: "dyn_cond_2", at: dyn_at_2, payload: DynB, })
        }
        out
      },
      apply_event: fn(w, ev) {
        let nw = clone_v3_world(w)
        match ev.payload {
          Fixed(id, v) => {
            nw.log.push(id)
            { world: { ..nw, tick_sum: nw.tick_sum + v, }, summary: id, }
          }
          DynB => {
            nw.log.push(ev.id)
            { world: { ..nw, tick_sum: nw.tick_sum + 100, }, summary: ev.id, }
          }
          _ => { world: nw, summary: "", }
        }
      },
      prepare_action: fn(_w, _at, a) {
        match a {
          Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
          _ => Ok({ duration_minutes: 0, committed_payload: a, })
        }
      },
      apply_action: fn(w, rec) {
        let nw = clone_v3_world(w)
        match rec.payload {
          Step(tag, _) => {
            nw.log.push("act:" + tag)
            { world: { ..nw, tick_sum: nw.tick_sum + 3, }, summary: tag, }
          }
          FlipCancel(f) => {
            nw.log.push("cancel:" + f.to_string())
            { world: { ..nw, cancel_b: f, }, summary: "cancel", }
          }
          FlipSpawn(f) => {
            nw.log.push("spawn:" + f.to_string())
            { world: { ..nw, spawn_b: f, }, summary: "spawn", }
          }
        }
      },
      collect_live_memories: fn(w, _rec) { [Saw(w.tick_sum % 13)] },
      observe_world: fn(w, _at, _o) {
        Ok({ summary: "s", fact_id: "f", memories: [Saw(w.tick_sum % 17)], })
      },
      can_arrive: fn(_w, _at) { Ok(()) },
    }
  }

  let orders : Array[@timeline_engine.SameMinuteOrder] = [
    AutoEventsFirst,
    ActionsFirst,
  ]
  let same_days : Array[@timeline_engine.SameDayJumpPolicy] = [NoOp, Reject]
  let before_origins : Array[@timeline_engine.BeforeOriginPolicy] = [
    Unreachable,
    ClampToOrigin,
  ]
  let completions : Array[@timeline_engine.ActionCompletionPolicy] = [
    ApplyAtCompletion,
    ApplyAtStart,
  ]

  let mut p_idx = 0
  for oi = 0; oi < orders.length(); oi = oi + 1 {
    for si = 0; si < same_days.length(); si = si + 1 {
      for bi = 0; bi < before_origins.length(); bi = bi + 1 {
        for ci = 0; ci < completions.length(); ci = ci + 1 {
          let policy : @timeline_engine.EnginePolicy = {
            same_minute_order: orders[oi],
            same_day_jump: same_days[si],
            before_origin: before_origins[bi],
            action_completion: completions[ci],
          }
          let r0 = make_rules(policy, fixed_all)
          let r1 = make_rules(policy, [])
          let r2 = make_rules(policy, split_500_dy)
          let r3 = make_rules(policy, split_rnd_dy)

          let e0 = @timeline_engine.TimelineEngine::try_start(r0).unwrap()
          let e1 = @timeline_engine.TimelineEngine::try_start(
            r1,
            static_events=fixed_all,
          ).unwrap()
          let e2 = @timeline_engine.TimelineEngine::try_start(
            r2,
            static_events=split_500_st,
          ).unwrap()
          let e3 = @timeline_engine.TimelineEngine::try_start(
            r3,
            static_events=split_rnd_st,
          ).unwrap()

          // Enable acceleration with varied checkpoint intervals on e1/e2/e3 while keeping e0 uncached oracle!
          e1.enable_acceleration(
            @timeline_engine.AccelerationOptions::new(
              clone_v3_world,
              checkpoint_interval=2,
              max_checkpoints=4,
            ),
          )
          e2.enable_acceleration(
            @timeline_engine.AccelerationOptions::new(
              clone_v3_world,
              checkpoint_interval=3,
              max_checkpoints=2,
            ),
          )
          e3.enable_acceleration(
            @timeline_engine.AccelerationOptions::new(
              clone_v3_world,
              checkpoint_interval=1,
              max_checkpoints=3,
            ),
          )

          let engs = [e0, e1, e2, e3]
          for step = 0; step < 24; step = step + 1 {
            // Randomly destroy/toggle cache on e2 and e3 BEFORE each op
            let chaos = v3_lcg(seed) % 6
            if chaos == 0 {
              e3.clear_checkpoints()
            } else if chaos == 1 {
              let _ = e3.drop_checkpoint_at(0)
            } else if chaos == 2 {
              e3.disable_acceleration()
            } else if chaos == 3 {
              e3.enable_acceleration(
                @timeline_engine.AccelerationOptions::new(
                  clone_v3_world,
                  checkpoint_interval=1,
                  max_checkpoints=3,
                ),
              )
            } else if chaos == 4 {
              let _ = e2.drop_checkpoint_at(0)
            }

            let op = v3_lcg(seed) % 6
            let arg_dur = v3_lcg(seed) % 4 * 37
            let arg_flag = v3_lcg(seed) % 2 == 0
            let arg_adv = v3_lcg(seed) % 120 + 1
            let arg_day = v3_lcg(seed) % 12 + 1
            let step_tag = "w" + p_idx.to_string() + "_" + step.to_string()

            let reps : Array[
              Result[
                @timeline_engine.StepReport[V3Action, V3Mem],
                @timeline_engine.EngineError,
              ],
            ] = []
            for k = 0; k < engs.length(); k = k + 1 {
              let e = engs[k]
              let r = if op == 0 {
                e.act(Step(step_tag, arg_dur))
              } else if op == 1 {
                e.act(FlipCancel(arg_flag))
              } else if op == 2 {
                e.act(FlipSpawn(arg_flag))
              } else if op == 3 {
                e.advance_minutes(arg_adv)
              } else if op == 4 {
                e.jump_to_ymd(2025, 1, arg_day)
              } else {
                let _ = e.observe(ReadSum)
                e.advance_minutes(0)
              }
              reps.push(r)
            }

            let v0 = e0.view()
            for k = 1; k < engs.length(); k = k + 1 {
              assert_eq(reps[k], reps[0])
              let vk = engs[k].view()
              assert_true(v3_equal(vk.world, v0.world))
              assert_eq(vk.current_time, v0.current_time)
              assert_eq(vk.fired_event_ids, v0.fired_event_ids)
              assert_eq(vk.active_actions, v0.active_actions)
              assert_eq(vk.memories, v0.memories)
              assert_eq(vk.jumps_used, v0.jumps_used)
              assert_eq(engs[k].save(), e0.save())
            }
          }

          // Also run a deterministic dense sequence hitting same-minute ties, rewinds & dynamic flips
          let sync_ops : Array[(Int32, Int32)] = [
            (0, 0),
            (1, 37),
            (2, 1),
            (3, 120),
            (4, 1),
            (0, 74),
            (5, 5),
            (5, 1),
            (2, 0),
            (1, 0),
            (5, 8),
            (5, 2),
            (3, 500),
            (5, 1),
          ]
          for si2 = 0; si2 < sync_ops.length(); si2 = si2 + 1 {
            let (kind, arg) = sync_ops[si2]
            if si2 % 3 == 0 {
              let _ = e2.drop_checkpoint_at(0)
              e3.clear_checkpoints()
            }
            let reps : Array[
              Result[
                @timeline_engine.StepReport[V3Action, V3Mem],
                @timeline_engine.EngineError,
              ],
            ] = []
            for k = 0; k < engs.length(); k = k + 1 {
              let e = engs[k]
              let r = if kind == 0 {
                e.act(
                  Step("s" + p_idx.to_string() + "_" + si2.to_string(), arg),
                )
              } else if kind == 1 {
                e.advance_minutes(arg)
              } else if kind == 2 {
                e.act(FlipCancel(arg == 1))
              } else if kind == 3 {
                e.act(FlipSpawn(true))
              } else if kind == 4 {
                let _ = e.observe(ReadSum)
                e.advance_minutes(0)
              } else {
                e.jump_to_ymd(2025, 1, arg)
              }
              reps.push(r)
            }
            let v0 = e0.view()
            for k = 1; k < engs.length(); k = k + 1 {
              assert_eq(reps[k], reps[0])
              let vk = engs[k].view()
              assert_true(v3_equal(vk.world, v0.world))
              assert_eq(vk.current_time, v0.current_time)
              assert_eq(vk.fired_event_ids, v0.fired_event_ids)
              assert_eq(vk.active_actions, v0.active_actions)
              assert_eq(vk.memories, v0.memories)
              assert_eq(vk.jumps_used, v0.jumps_used)
              assert_eq(engs[k].save(), e0.save())
            }
          }

          // Final full sweep to 2025-05-31 so ALL 1,000 fixed events fire & compare identically across all 4 engines!
          let sweep_reps = [
            e0.jump_to_ymd(2025, 5, 31),
            e1.jump_to_ymd(2025, 5, 31),
            e2.jump_to_ymd(2025, 5, 31),
            e3.jump_to_ymd(2025, 5, 31),
          ]
          let v0_end = e0.view()
          assert_true(v0_end.fired_event_ids.length() >= 1000)
          for k = 1; k < engs.length(); k = k + 1 {
            assert_eq(sweep_reps[k], sweep_reps[0])
            let vk = engs[k].view()
            assert_true(v3_equal(vk.world, v0_end.world))
            assert_eq(vk.fired_event_ids, v0_end.fired_event_ids)
          }

          // Cross-verify save -> load parity for all 4 event-source splits!
          let s_final = e0.save()
          let l1 = @timeline_engine.TimelineEngine::load(
            r1,
            s_final,
            static_events=fixed_all,
          ).unwrap()
          let l2 = @timeline_engine.TimelineEngine::load(
            r2,
            s_final,
            static_events=split_500_st,
          ).unwrap()
          let l3 = @timeline_engine.TimelineEngine::load(
            r3,
            s_final,
            static_events=split_rnd_st,
          ).unwrap()
          assert_true(v3_equal(l1.world_snapshot(), v0_end.world))
          assert_true(v3_equal(l2.world_snapshot(), v0_end.world))
          assert_true(v3_equal(l3.world_snapshot(), v0_end.world))
          assert_eq(l1.view().fired_event_ids, v0_end.fired_event_ids)
          assert_eq(l2.view().fired_event_ids, v0_end.fired_event_ids)
          assert_eq(l3.view().fired_event_ids, v0_end.fired_event_ids)
          p_idx = p_idx + 1
        }
      }
    }
  }
}

///|
test "v0.3 gate: static + dynamic mixed events at 9999-12-31 23:59 boundary" {
  let origin = @timeline_engine.GameTime::new(9999, 12, 31, 23, 50).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(9999, 12, 31).unwrap()
  let t_end = @timeline_engine.GameTime::new(9999, 12, 31, 23, 59).unwrap()
  let rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.max9999",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: {
      ..@timeline_engine.EnginePolicy::default(),
      same_minute_order: ActionsFirst,
    },
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(w) {
      if w.spawn_b {
        [{ id: "z_dyn_9999", at: t_end, payload: DynB, }]
      } else {
        []
      }
    },
    apply_event: fn(w, ev) {
      let nw = clone_v3_world(w)
      nw.log.push(ev.id)
      { world: nw, summary: ev.id, }
    },
    prepare_action: fn(_w, _at, a) {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: fn(w, rec) {
      let nw = clone_v3_world(w)
      match rec.payload {
        FlipSpawn(f) => {
          nw.log.push("act:spawn")
          { world: { ..nw, spawn_b: f, }, summary: "spawn", }
        }
        _ => { world: nw, summary: "", }
      }
    },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(_w, _at, _o) {
      Ok({ summary: "", fact_id: "o", memories: [], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
  let st_evs : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "a_static_9999", at: t_end, payload: Fixed("a", 1), },
  ]
  let eng = @timeline_engine.TimelineEngine::try_start(
    rules,
    static_events=st_evs,
  ).unwrap()
  eng.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  let _ = eng.advance_minutes(9).unwrap()
  assert_eq(eng.view().fired_event_ids, ["a_static_9999"])
  // Zero-duration action at 9999-12-31 23:59 spawns a dynamic event at the SAME minute:
  // must NOT fire retroactively on view() or load()!
  let _ = eng.act(FlipSpawn(true)).unwrap()
  assert_eq(eng.view().fired_event_ids, ["a_static_9999"])
  let reloaded = @timeline_engine.TimelineEngine::load(
    rules,
    eng.save(),
    static_events=st_evs,
  ).unwrap()
  assert_eq(reloaded.view().fired_event_ids, ["a_static_9999"])
  assert_eq(reloaded.world_snapshot().log, ["a_static_9999", "act:spawn"])
}

///|
test "v0.3 gate: load rejects static/dynamic ID collisions at origin, tail after_minute_events, and intermediate steps" {
  let origin = @timeline_engine.GameTime::new(2025, 3, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 3, 31).unwrap()
  let t10 = origin.try_add_minutes(10L).unwrap()
  let st_evs : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "c_static", at: t10, payload: Fixed("c", 1), },
  ]
  let make_collide_rules = fn(
    init_spawn : Bool,
    completion : @timeline_engine.ActionCompletionPolicy,
  ) -> @timeline_engine.StoryRules[V3World, V3Action, V3Event, V3Mem, V3Obs] {
    {
      story_id: "v03.load_collide",
      rules_version: "1.0.0",
      origin,
      max_date: max_d,
      max_jumps: None,
      policy: {
        ..@timeline_engine.EnginePolicy::default(),
        action_completion: completion,
      },
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: init_spawn, tick_sum: 0, }
      },
      scheduled_events: fn(w) {
        if w.spawn_b {
          [{ id: "c_static", at: t10, payload: DynB, }]
        } else {
          []
        }
      },
      apply_event: fn(w, ev) {
        let nw = clone_v3_world(w)
        nw.log.push(ev.id)
        { world: nw, summary: ev.id, }
      },
      prepare_action: fn(_w, _at, a) {
        Ok({ duration_minutes: 0, committed_payload: a, })
      },
      apply_action: fn(w, rec) {
        let nw = clone_v3_world(w)
        match rec.payload {
          FlipSpawn(flag) => {
            nw.log.push("spawn:" + flag.to_string())
            { world: { ..nw, spawn_b: flag, }, summary: "flip", }
          }
          _ => { world: nw, summary: "", }
        }
      },
      collect_live_memories: fn(_w, _rec) { [] },
      observe_world: fn(_w, _at, _o) {
        Ok({ summary: "", fact_id: "o", memories: [], })
      },
      can_arrive: fn(_w, _at) { Ok(()) },
    }
  }

  // 1. Save at origin with colliding initial_world -> load() MUST reject with EventIdConflict (matching try_start!)
  let clean_rules = make_collide_rules(false, ApplyAtCompletion)
  let init_collide_rules = make_collide_rules(true, ApplyAtCompletion)
  let clean_eng = @timeline_engine.TimelineEngine::try_start(
    clean_rules,
    static_events=st_evs,
  ).unwrap()
  let origin_save = clean_eng.save()
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      init_collide_rules,
      static_events=st_evs,
    )
    is Err(EventIdConflict(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(
      init_collide_rules,
      origin_save,
      static_events=st_evs,
    )
    is Err(EventIdConflict(_)),
  )

  // 2. Forged save whose final action at current_time (after_minute_events == true) introduces collision -> rejected
  let forged_tail_save : @timeline_engine.SaveData[V3Action, V3Mem] = {
    ..origin_save,
    next_seq: 2,
    active_actions: [
      {
        seq: 1,
        started_at: origin,
        completed_at: origin,
        after_minute_events: true,
        payload: FlipSpawn(true),
      },
    ],
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(
      clean_rules,
      forged_tail_save,
      static_events=st_evs,
    )
    is Err(EventIdConflict(_)),
  )

  // 3. Same check under ApplyAtStart policy
  let start_rules = make_collide_rules(false, ApplyAtStart)
  let start_tail_save : @timeline_engine.SaveData[V3Action, V3Mem] = {
    ..forged_tail_save,
    policy: start_rules.policy,
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(
      start_rules,
      start_tail_save,
      static_events=st_evs,
    )
    is Err(EventIdConflict(_)),
  )

  // 4. Forged save with intermediate collision [FlipSpawn(true), FlipSpawn(false)] at same minute -> rejected
  let forged_mid_save : @timeline_engine.SaveData[V3Action, V3Mem] = {
    ..origin_save,
    next_seq: 3,
    active_actions: [
      {
        seq: 1,
        started_at: origin,
        completed_at: origin,
        after_minute_events: true,
        payload: FlipSpawn(true),
      },
      {
        seq: 2,
        started_at: origin,
        completed_at: origin,
        after_minute_events: true,
        payload: FlipSpawn(false),
      },
    ],
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(
      clean_rules,
      forged_mid_save,
      static_events=st_evs,
    )
    is Err(EventIdConflict(_)),
  )

  // 5. Valid origin save still loads cleanly and enables E2 acceleration with 0 full replays
  let reloaded = @timeline_engine.TimelineEngine::load(
    clean_rules,
    origin_save,
    static_events=st_evs,
  ).unwrap()
  reloaded.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  assert_true(reloaded.acceleration_stats().frontier_valid)
  assert_eq(reloaded.acceleration_stats().full_replays, 0)
}

///|
#derive(Eq, Debug)
enum MutAction {
  Tagged(Array[String], Int32)
}

///|
enum MutEvent {
  NoteEv(Array[String])
}

///|
fn clone_str_arr(src : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
  out
}

///|
fn clone_mut_action(a : MutAction) -> MutAction {
  match a {
    Tagged(arr, d) => Tagged(clone_str_arr(arr), d)
  }
}

///|
fn clone_mut_event(e : MutEvent) -> MutEvent {
  match e {
    NoteEv(arr) => NoteEv(clone_str_arr(arr))
  }
}

///|
test "v0.3 core redteam: optional clone_action/clone_event/clone_memory deep-isolate mutable A/E/M across all boundaries" {
  let origin = @timeline_engine.GameTime::new(2025, 4, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 4, 30).unwrap()
  let ev_at = origin.try_add_minutes(10L).unwrap()
  let rules : @timeline_engine.StoryRules[
    V3World,
    MutAction,
    MutEvent,
    Array[String],
    V3Obs,
  ] = {
    story_id: "v03.mut_iso",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(_w) { [] },
    apply_event: fn(w, ev) {
      let nw = clone_v3_world(w)
      match ev.payload {
        NoteEv(arr) => {
          let label = if arr.is_empty() { "" } else { arr[0] }
          // Even if apply_event mutates its received event payload, static index stays clean!
          arr.push("in_place_ev_mut")
          nw.log.push("ev:" + label)
          { world: nw, summary: label, }
        }
      }
    },
    prepare_action: fn(_w, _at, a) {
      match a {
        Tagged(arr, d) =>
          Ok({ duration_minutes: d, committed_payload: Tagged(arr, d), })
      }
    },
    apply_action: fn(w, rec) {
      let nw = clone_v3_world(w)
      match rec.payload {
        Tagged(arr, _) => {
          let label = if arr.is_empty() { "" } else { arr[0] }
          nw.log.push("act:" + label)
          { world: nw, summary: label, }
        }
      }
    },
    collect_live_memories: fn(_w, _rec) { [["mem-1"]] },
    observe_world: fn(_w, _at, _o) {
      Ok({ summary: "ok", fact_id: "o", memories: [["obs-1"]], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }

  let ev_arr : Array[String] = ["safe"]
  let st_evs : Array[@timeline_engine.ScheduledEvent[MutEvent]] = [
    { id: "ev_mut", at: ev_at, payload: NoteEv(ev_arr), },
  ]
  let eng = @timeline_engine.TimelineEngine::try_start(
    rules,
    static_events=st_evs,
    clone_action=Some(clone_mut_action),
    clone_event=Some(clone_mut_event),
    clone_memory=Some(clone_str_arr),
  ).unwrap()

  // 1. Mutating caller's static event payload after binding must NOT affect StaticEventIndex
  ev_arr[0] = "tampered_after_bind"

  // 2. Mutating caller's input action array + returned StepReport/snapshots/save/actions_since must NOT leak
  let act_arr : Array[String] = ["orig"]
  let rep = eng.act(Tagged(act_arr, 0)).unwrap()
  act_arr[0] = "caller_mut"
  rep.added_memories[0].push("report_leak")
  eng.memories_snapshot()[0].push("snap_leak")
  eng.save().memories[0].push("save_mem_leak")
  eng.view().memories[0].push("view_mem_leak")
  eng.last_step_report().unwrap().added_memories[0].push("last_rep_leak")
  assert_eq(eng.memories_snapshot(), [["mem-1"]])
  assert_eq(eng.last_step_report().unwrap().added_memories, [["mem-1"]])

  match eng.recent_actions(1)[0].payload {
    Tagged(a, _) => a[0] = "recent_leak"
  }
  match eng.save().active_actions[0].payload {
    Tagged(a, _) => a[0] = "save_act_leak"
  }
  match eng.view().active_actions[0].payload {
    Tagged(a, _) => a[0] = "view_act_leak"
  }
  match eng.actions_since(0, 0) {
    Appended(_, arr) | FullResync(_, arr) =>
      match arr[0].payload {
        Tagged(a, _) => a[0] = "delta_leak"
      }
  }
  assert_eq(eng.world_snapshot().log, ["act:orig"])

  // 3. Static event fires cleanly with "safe" and stays identical after enable_acceleration & load
  let rep_ev = eng.advance_minutes(10).unwrap()
  assert_eq(rep_ev.triggered_events[0].summary, "safe")
  assert_eq(eng.world_snapshot().log, ["act:orig", "ev:safe"])

  let saved = eng.save()
  let reloaded = @timeline_engine.TimelineEngine::load(
    rules,
    saved,
    static_events=[{ id: "ev_mut", at: ev_at, payload: NoteEv(["safe"]), }],
    clone_action=Some(clone_mut_action),
    clone_event=Some(clone_mut_event),
    clone_memory=Some(clone_str_arr),
  ).unwrap()
  // Mutating saved arrays after load must not affect reloaded engine
  saved.memories[0].push("post_load_mem_leak")
  match saved.active_actions[0].payload {
    Tagged(a, _) => a[0] = "post_load_act_leak"
  }
  reloaded.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  assert_eq(reloaded.world_snapshot().log, ["act:orig", "ev:safe"])
  assert_eq(reloaded.memories_snapshot(), [["mem-1"]])
}

///|
test "v0.3 core redteam: mutating estimator never corrupts checkpoints & negative estimate fails closed on zero budget" {
  let origin = @timeline_engine.GameTime::new(2025, 1, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 1, 31).unwrap()
  let rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.est_iso",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(_w) { [] },
    apply_event: fn(w, _ev) { { world: w, summary: "", } },
    prepare_action: fn(_w, _at, a) {
      match a {
        Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
        _ => Ok({ duration_minutes: 0, committed_payload: a, })
      }
    },
    apply_action: fn(w, rec) {
      let nw = clone_v3_world(w)
      match rec.payload {
        Step(tag, _) => {
          nw.log.push("act:" + tag)
          { world: { ..nw, tick_sum: nw.tick_sum + 1, }, summary: tag, }
        }
        _ => { world: nw, summary: "", }
      }
    },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(_w, _at, _o) {
      Ok({ summary: "", fact_id: "o", memories: [], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }

  let mutating_opts = @timeline_engine.AccelerationOptions::new(
    clone_v3_world,
    checkpoint_interval=1,
    max_checkpoints=4,
    estimate_world_size=Some(fn(w) {
      w.log.push("ESTIMATOR_MUTATION")
      1L
    }),
  )

  // 1. Live commit checkpoint creation
  let oracle = @timeline_engine.TimelineEngine::try_start(rules).unwrap()
  let attacked = @timeline_engine.TimelineEngine::try_start(rules).unwrap()
  attacked.enable_acceleration(mutating_opts)
  let _ = oracle.act(Step("a", 1440)).unwrap()
  let _ = attacked.act(Step("a", 1440)).unwrap()
  let _ = oracle.act(Step("b", 1440)).unwrap()
  let _ = attacked.act(Step("b", 1440)).unwrap()
  let _ = oracle.jump_to_ymd(2025, 1, 2).unwrap()
  let _ = attacked.jump_to_ymd(2025, 1, 2).unwrap()
  assert_eq(attacked.world_snapshot().log, oracle.world_snapshot().log)
  assert_eq(attacked.world_snapshot().log, ["act:a"])

  // 2. E2 load() -> enable_acceleration() checkpoint creation
  let saved = oracle.save()
  let e2_eng = @timeline_engine.TimelineEngine::load(rules, saved).unwrap()
  e2_eng.enable_acceleration(mutating_opts)
  let _ = e2_eng.advance_minutes(1500).unwrap()
  let _ = e2_eng.jump_to_ymd(2025, 1, 2).unwrap()
  assert_eq(e2_eng.world_snapshot().log, ["act:a"])

  // 3. Negative estimator returns (Int64::MIN / -100L) fail closed to 1L under memory_budget=Some(0L)
  let i64_min : Int64 = -9223372036854775807L - 1L
  for neg_val in [i64_min, -100L] {
    let eng_neg = @timeline_engine.TimelineEngine::try_start(rules).unwrap()
    eng_neg.enable_acceleration(
      @timeline_engine.AccelerationOptions::new(
        clone_v3_world,
        checkpoint_interval=1,
        max_checkpoints=4,
        estimate_world_size=Some(fn(_w) { neg_val }),
        memory_budget=Some(0L),
      ),
    )
    let _ = eng_neg.act(Step("x1", 10)).unwrap()
    let _ = eng_neg.act(Step("x2", 10)).unwrap()
    assert_eq(eng_neg.acceleration_stats().checkpoint_count, 0)
    assert_eq(eng_neg.acceleration_stats().estimated_checkpoint_units, 0L)
  }
}

///|
test "v0.3 core redteam: completion canonical mismatch rejected in act(), duplicate dynamic IDs rejected, recurrence fail-fast" {
  let origin = @timeline_engine.GameTime::new(2025, 6, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 6, 30).unwrap()

  // 1. P2-1: Non-idempotent completion-time prepare_action rejected in act() under BOTH SameMinuteOrder policies
  for
    order in [
      @timeline_engine.SameMinuteOrder::AutoEventsFirst,
      @timeline_engine.SameMinuteOrder::ActionsFirst,
    ] {
    let non_idem_rules : @timeline_engine.StoryRules[
      V3World,
      V3Action,
      V3Event,
      V3Mem,
      V3Obs,
    ] = {
      story_id: "v03.non_idem",
      rules_version: "1.0.0",
      origin,
      max_date: max_d,
      max_jumps: None,
      policy: {
        ..@timeline_engine.EnginePolicy::default(),
        same_minute_order: order,
      },
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(_w) { [] },
      apply_event: fn(w, _ev) { { world: w, summary: "", } },
      prepare_action: fn(_w, now, a) {
        match a {
          Step("raw", mins) =>
            if now == origin {
              Ok({
                duration_minutes: mins,
                committed_payload: Step("mid", mins),
              })
            } else {
              Ok({ duration_minutes: mins, committed_payload: a, })
            }
          Step("mid", mins) =>
            if now > origin {
              Ok({
                duration_minutes: mins,
                committed_payload: Step("final", mins),
              })
            } else {
              Ok({ duration_minutes: mins, committed_payload: a, })
            }
          _ => Ok({ duration_minutes: 0, committed_payload: a, })
        }
      },
      apply_action: fn(w, _rec) { { world: w, summary: "ok", } },
      collect_live_memories: fn(_w, _rec) { [] },
      observe_world: fn(_w, _at, _o) {
        Ok({ summary: "", fact_id: "o", memories: [], })
      },
      can_arrive: fn(_w, _at) { Ok(()) },
    }
    let eng = @timeline_engine.TimelineEngine::try_start(non_idem_rules).unwrap()
    assert_true(eng.act(Step("raw", 5)) is Err(ActionRejected(_)))
    assert_eq(eng.clock_status().active_action_count, 0)
  }

  // 2. P2-2: Late-emitted duplicate dynamic event IDs rejected deterministically regardless of order or count (2 and 3)
  let t10 = origin.try_add_minutes(10L).unwrap()
  let dup2_ab : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "dup", at: t10, payload: Fixed("first", 1), },
    { id: "dup", at: t10, payload: Fixed("second", 2), },
  ]
  let dup2_ba : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "dup", at: t10, payload: Fixed("second", 2), },
    { id: "dup", at: t10, payload: Fixed("first", 1), },
  ]
  let dup3 : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    { id: "ok1", at: t10, payload: Fixed("a", 1), },
    { id: "dup", at: t10, payload: Fixed("first", 1), },
    { id: "dup", at: t10, payload: Fixed("second", 2), },
  ]
  for batch in [dup2_ab, dup2_ba, dup3] {
    let dup_rules : @timeline_engine.StoryRules[
      V3World,
      V3Action,
      V3Event,
      V3Mem,
      V3Obs,
    ] = {
      story_id: "v03.dyn_dup",
      rules_version: "1.0.0",
      origin,
      max_date: max_d,
      max_jumps: None,
      policy: @timeline_engine.EnginePolicy::default(),
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(w) {
        if w.spawn_b {
          batch
        } else {
          [
            {
              id: "arm",
              at: origin.try_add_minutes(5L).unwrap(),
              payload: SpawnB,
            },
          ]
        }
      },
      apply_event: fn(w, ev) {
        let nw = clone_v3_world(w)
        match ev.payload {
          SpawnB => { world: { ..nw, spawn_b: true, }, summary: "arm", }
          _ => { world: nw, summary: ev.id, }
        }
      },
      prepare_action: fn(_w, _at, a) {
        Ok({ duration_minutes: 0, committed_payload: a, })
      },
      apply_action: fn(w, rec) {
        let nw = clone_v3_world(w)
        match rec.payload {
          FlipSpawn(f) => { world: { ..nw, spawn_b: f, }, summary: "flip", }
          _ => { world: nw, summary: "", }
        }
      },
      collect_live_memories: fn(_w, _rec) { [] },
      observe_world: fn(_w, _at, _o) {
        Ok({ summary: "", fact_id: "o", memories: [], })
      },
      can_arrive: fn(_w, _at) { Ok(()) },
    }
    let eng_ev = @timeline_engine.TimelineEngine::try_start(dup_rules).unwrap()
    assert_true(eng_ev.advance_minutes(10) is Err(EventIdConflict(_)))
    assert_eq(eng_ev.clock_status().current_time, origin)
    // Also rejected atomically on act() introducing duplicate dynamic IDs
    assert_true(eng_ev.act(FlipSpawn(true)) is Err(EventIdConflict(_)))
  }

  // 3. P3-1: Weekly([]) and reversed window_start > window_end fail-fast with InvalidStaticEvent
  let d1 = @timeline_engine.CalendarDate::new(2025, 6, 1).unwrap()
  let d10 = @timeline_engine.CalendarDate::new(2025, 6, 10).unwrap()
  assert_true(
    @timeline_engine.generate_recurring_events({
      rule_id: "empty_wk",
      pattern: Weekly([]),
      start_date: d1,
      end_date: d10,
      hour: 9,
      minute: 0,
      payload: fn(_) { 1 },
    })
    is Err(InvalidStaticEvent(_)),
  )
  let valid_rule : @timeline_engine.RecurringRule[Int32] = {
    rule_id: "ok_daily",
    pattern: Daily,
    start_date: d1,
    end_date: d10,
    hour: 9,
    minute: 0,
    payload: fn(_) { 1 },
  }
  assert_true(
    @timeline_engine.generate_recurring_events_in_window(valid_rule, d10, d1)
    is Err(InvalidStaticEvent(_)),
  )
  // Valid non-overlapping window (d15..d20) still returns Ok([])
  let d15 = @timeline_engine.CalendarDate::new(2025, 6, 15).unwrap()
  let d20 = @timeline_engine.CalendarDate::new(2025, 6, 20).unwrap()
  assert_eq(
    @timeline_engine.generate_recurring_events_in_window(valid_rule, d15, d20)
    .unwrap()
    .length(),
    0,
  )
}

///|
test "v0.3 formal audit: start-time duration idempotency, ApplyAtStart & next_seq reachability, duplicate memories" {
  let origin = @timeline_engine.GameTime::new(2025, 1, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 1, 31).unwrap()

  // 1. Formal audit P1-01: prepare_action normalizing Step("0", 0) -> (dur=1, Step("1", 0)) while
  //    Step("1", 0) -> (dur=2, Step("1", 0)) MUST be rejected in act() under BOTH completion policies!
  for
    comp in [
      @timeline_engine.ActionCompletionPolicy::ApplyAtCompletion,
      @timeline_engine.ActionCompletionPolicy::ApplyAtStart,
    ] {
    let dur_rules : @timeline_engine.StoryRules[
      V3World,
      V3Action,
      V3Event,
      V3Mem,
      V3Obs,
    ] = {
      story_id: "v03.dur_idem",
      rules_version: "1.0.0",
      origin,
      max_date: max_d,
      max_jumps: None,
      policy: {
        ..@timeline_engine.EnginePolicy::default(),
        action_completion: comp,
      },
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(_w) { [] },
      apply_event: fn(w, _ev) { { world: w, summary: "", } },
      prepare_action: fn(_w, _at, a) {
        match a {
          Step("0", _) =>
            Ok({ duration_minutes: 1, committed_payload: Step("1", 0), })
          Step("1", _) =>
            Ok({ duration_minutes: 2, committed_payload: Step("1", 0), })
          _ => Ok({ duration_minutes: 0, committed_payload: a, })
        }
      },
      apply_action: fn(w, _rec) { { world: w, summary: "ok", } },
      collect_live_memories: fn(_w, _rec) { [] },
      observe_world: fn(_w, _at, _o) {
        Ok({ summary: "", fact_id: "o", memories: [], })
      },
      can_arrive: fn(_w, _at) { Ok(()) },
    }
    let eng = @timeline_engine.TimelineEngine::try_start(dur_rules).unwrap()
    assert_true(eng.act(Step("0", 0)) is Err(ActionRejected(_)))
    assert_eq(eng.clock_status().active_action_count, 0)
  }

  // 2. Formal audit P1-02: ApplyAtStart unreachable mid-action / overlapping saves with insufficient jumps_used rejected
  let aas_rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.aas_bound",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: Some(0),
    policy: {
      ..@timeline_engine.EnginePolicy::default(),
      action_completion: ApplyAtStart,
    },
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(_w) { [] },
    apply_event: fn(w, _ev) { { world: w, summary: "", } },
    prepare_action: fn(_w, _at, a) {
      Ok({ duration_minutes: 60, committed_payload: a, })
    },
    apply_action: fn(w, _rec) { { world: w, summary: "ok", } },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(_w, _at, _o) {
      Ok({ summary: "", fact_id: "o", memories: [], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
  let base_save = @timeline_engine.TimelineEngine::try_start(aas_rules)
    .unwrap()
    .save()
  let t30 = origin.try_add_minutes(30L).unwrap()
  let t60 = origin.try_add_minutes(60L).unwrap()
  let t15 = origin.try_add_minutes(15L).unwrap()
  let t75 = origin.try_add_minutes(75L).unwrap()
  let forged_mid = {
    ..base_save,
    current_time: t30,
    next_seq: 2,
    active_actions: [
      {
        seq: 1,
        started_at: origin,
        completed_at: t60,
        payload: Step("a", 60),
        after_minute_events: true,
      },
    ],
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(aas_rules, forged_mid)
    is Err(CorruptedSave(_)),
  )
  // Two overlapping actions + ending before 2nd completion needs at least 2 rewinds -> jumps_used=1 rejected, jumps_used=2 ok
  let aas_unlimited = { ..aas_rules, max_jumps: None, }
  let two_overlap = {
    ..base_save,
    max_jumps: None,
    current_time: t30,
    next_seq: 3,
    jumps_used: 1,
    active_actions: [
      {
        seq: 1,
        started_at: origin,
        completed_at: t60,
        payload: Step("a", 60),
        after_minute_events: true,
      },
      {
        seq: 2,
        started_at: t15,
        completed_at: t75,
        payload: Step("b", 60),
        after_minute_events: true,
      },
    ],
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(aas_unlimited, two_overlap)
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(aas_unlimited, {
      ..two_overlap,
      jumps_used: 2,
    })
    is Ok(_),
  )

  // 3. Formal audit P1-03: jumps_used=0 with forged next_seq=MAX or non-contiguous seq rejected
  assert_true(
    @timeline_engine.TimelineEngine::load(aas_rules, {
      ..base_save,
      next_seq: 2147483647,
    })
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(aas_rules, {
      ..base_save,
      current_time: t60,
      next_seq: 3,
      active_actions: [
        {
          seq: 2,
          started_at: origin,
          completed_at: t60,
          payload: Step("a", 60),
          after_minute_events: true,
        },
      ],
    })
    is Err(CorruptedSave(_)),
  )

  // 4. Formal audit P2-01: load() rejects duplicate memories (both default Eq and bucketed memory_key)
  let dup_mem_save = { ..base_save, memories: [Saw(7), Saw(7)], }
  assert_true(
    @timeline_engine.TimelineEngine::load(aas_rules, dup_mem_save)
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(
      aas_rules,
      dup_mem_save,
      memory_key=Some(fn(m) {
        match m {
          Saw(k) => k.to_string()
        }
      }),
    )
    is Err(CorruptedSave(_)),
  )
}

///|
test "v0.3 formal audit: deferred failed telemetry, read-only callback W isolation, step event budget & sub-minute report" {
  let origin = @timeline_engine.GameTime::new(2025, 2, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 2, 28).unwrap()

  // 1. Formal audit P2-02 + P2-03 + read-only callback symmetry:
  //    - Failed act / jump leaves frontier_hits, checkpoint_hits, full_replays untouched
  //    - Mutating prepare_action / collect_live_memories / can_arrive cannot taint Frontier under acceleration
  let ro_rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.ro_iso",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(_w) { [] },
    apply_event: fn(w, _ev) { { world: w, summary: "", } },
    prepare_action: fn(w, _at, a) {
      w.log.push("PREP_TAINT")
      match a {
        Step("deny", _) => Err("denied")
        Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
        _ => Ok({ duration_minutes: 0, committed_payload: a, })
      }
    },
    apply_action: fn(w, rec) {
      let nw = clone_v3_world(w)
      match rec.payload {
        Step(tag, _) => {
          nw.log.push("act:" + tag)
          { world: nw, summary: tag, }
        }
        _ => { world: nw, summary: "", }
      }
    },
    collect_live_memories: fn(w, _rec) {
      w.log.push("MEM_TAINT")
      [Saw(1)]
    },
    observe_world: fn(_w, _at, _o) {
      Ok({ summary: "", fact_id: "o", memories: [], })
    },
    can_arrive: fn(w, at) {
      w.log.push("ARRIVE_TAINT")
      if at.date().day == 5 {
        Err("blocked day 5")
      } else {
        Ok(())
      }
    },
  }
  let eng = @timeline_engine.TimelineEngine::try_start(ro_rules).unwrap()
  eng.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(
      clone_v3_world,
      checkpoint_interval=1,
      max_checkpoints=4,
    ),
  )
  // Failed act must leave telemetry completely unchanged
  assert_true(eng.act(Step("deny", 0)) is Err(ActionRejected(_)))
  let st0 = eng.acceleration_stats()
  assert_eq(st0.frontier_hits, 0)
  assert_eq(st0.checkpoint_hits, 0)
  assert_eq(st0.full_replays, 0)

  // Successful act + failed forward jump: failed jump leaves telemetry unchanged!
  assert_true(eng.act(Step("ok1", 1440)) is Ok(_))
  assert_true(eng.jump_to_ymd(2025, 2, 5) is Err(ArrivalBlocked(_)))
  let st_after_fail_fwd = eng.acceleration_stats()
  assert_eq(st_after_fail_fwd.frontier_hits, 1) // only the 1 committed act
  assert_eq(st_after_fail_fwd.full_replays, 0)

  assert_true(eng.jump_to_ymd(2025, 2, 3) is Ok(_))
  assert_eq(eng.world_snapshot().log, ["act:ok1"])
  // Verify uncached replay produces exact same clean log (no PREP_TAINT / MEM_TAINT / ARRIVE_TAINT!)
  eng.disable_acceleration()
  assert_eq(eng.world_snapshot().log, ["act:ok1"])

  // 2. Sub-minute advance_seconds preserves last_step_report()
  let last_before = eng.last_step_report().unwrap()
  let sec_rep = eng.advance_seconds(25).unwrap()
  assert_eq(sec_rep.direction, @timeline_engine.JumpDirection::NoChange)
  assert_eq(eng.clock_status().carry_seconds, 25)
  assert_eq(eng.last_step_report().unwrap(), last_before)

  // 3. Formal audit P2-04: compositional max_events_per_minute stops infinite same-minute chains
  //    while staying 100% equivalent across Frontier, uncached replay, and save()->load() across distinct minutes!
  let t1 = origin.try_add_minutes(1L).unwrap()
  let inf_rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v03.inf_chain",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(w) {
      [{ id: "loop_" + w.tick_sum.to_string(), at: t1, payload: DynB, }]
    },
    apply_event: fn(w, _ev) {
      { world: { ..w, tick_sum: w.tick_sum + 1, }, summary: "loop", }
    },
    prepare_action: fn(_w, _at, a) {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: fn(w, _rec) { { world: w, summary: "", } },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(_w, _at, _o) {
      Ok({ summary: "", fact_id: "o", memories: [], })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      inf_rules,
      max_events_per_minute=Some(-1),
    )
    is Err(RecurrenceBudgetExceeded(_)),
  )
  let guarded = @timeline_engine.TimelineEngine::try_start(
    inf_rules,
    max_events_per_minute=Some(16),
  ).unwrap()
  assert_true(guarded.advance_minutes(1) is Err(RecurrenceBudgetExceeded(_)))
  assert_eq(guarded.clock_status().current_time, origin)
  assert_eq(guarded.world_snapshot().tick_sum, 0)

  // Multi-minute compositional parity: 2 events/min across 3 minutes (total 6 > cap 2) MUST succeed
  // identically on Frontier-accelerated, uncached full replay, and save()->load()!
  let multi_min_evs : Array[@timeline_engine.ScheduledEvent[V3Event]] = [
    {
      id: "m1_a",
      at: origin.try_add_minutes(1L).unwrap(),
      payload: Fixed("a", 1),
    },
    {
      id: "m1_b",
      at: origin.try_add_minutes(1L).unwrap(),
      payload: Fixed("b", 1),
    },
    {
      id: "m2_a",
      at: origin.try_add_minutes(2L).unwrap(),
      payload: Fixed("c", 1),
    },
    {
      id: "m2_b",
      at: origin.try_add_minutes(2L).unwrap(),
      payload: Fixed("d", 1),
    },
    {
      id: "m3_a",
      at: origin.try_add_minutes(3L).unwrap(),
      payload: Fixed("e", 1),
    },
    {
      id: "m3_b",
      at: origin.try_add_minutes(3L).unwrap(),
      payload: Fixed("f", 1),
    },
  ]
  let multi_rules = {
    ..inf_rules,
    story_id: "v03.multi_min",
    scheduled_events: fn(_w) { [] },
  }
  let e_acc = @timeline_engine.TimelineEngine::try_start(
    multi_rules,
    static_events=multi_min_evs,
    max_events_per_minute=Some(2),
  ).unwrap()
  e_acc.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  let e_unc = @timeline_engine.TimelineEngine::try_start(
    multi_rules,
    static_events=multi_min_evs,
    max_events_per_minute=Some(2),
  ).unwrap()
  for _step = 0; _step < 3; _step = _step + 1 {
    assert_true(e_acc.advance_minutes(1) is Ok(_))
    assert_true(e_unc.advance_minutes(1) is Ok(_))
  }
  assert_eq(e_acc.world_snapshot().tick_sum, 6)
  assert_eq(e_unc.world_snapshot().tick_sum, 6)
  let e_loaded = @timeline_engine.TimelineEngine::load(
    multi_rules,
    e_acc.save(),
    static_events=multi_min_evs,
    max_events_per_minute=Some(2),
  ).unwrap()
  assert_eq(e_loaded.world_snapshot().tick_sum, 6)
}

///|
test "v0.3.1 load(): disjoint seq gaps, OR-merged ApplyAtStart overlap, max_date & single-day reachability" {
  let origin = @timeline_engine.GameTime::new(2026, 6, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2026, 6, 5).unwrap()
  let make_rules = fn(
    orig : @timeline_engine.GameTime,
    mx : @timeline_engine.CalendarDate,
    pol : @timeline_engine.EnginePolicy,
    mj : Int32?,
  ) -> @timeline_engine.StoryRules[V3World, V3Action, V3Event, V3Mem, V3Obs] {
    {
      story_id: "v031.reachability",
      rules_version: "1.0.0",
      origin: orig,
      max_date: mx,
      max_jumps: mj,
      policy: pol,
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(_w) { [] },
      apply_event: fn(w, _ev) { { world: w, summary: "", } },
      prepare_action: fn(_w, _at, a) {
        match a {
          Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
          _ => Ok({ duration_minutes: 0, committed_payload: a, })
        }
      },
      apply_action: fn(w, rec) {
        let copy = clone_v3_world(w)
        copy.log.push("seq:" + rec.seq.to_string())
        { world: { ..copy, tick_sum: copy.tick_sum + 1, }, summary: "ok", }
      },
      collect_live_memories: fn(_w, _r) { [] },
      observe_world: fn(w, _t, _o) {
        Ok({ summary: "", fact_id: "f", memories: [Saw(w.tick_sum)], })
      },
      can_arrive: fn(_w, _t) { Ok(()) },
    }
  }

  // 1. Disjoint sequence gaps: seq=[1,3,5], next_seq=6 requires >= 2 rewinds
  let r_gap = make_rules(
    origin,
    max_d,
    @timeline_engine.EnginePolicy::default(),
    Some(2),
  )
  let e_gap = @timeline_engine.TimelineEngine::try_start(r_gap).unwrap()
  assert_true(e_gap.act(Step("one", 5)) is Ok(_))
  assert_true(e_gap.act(Step("gone1", 1440)) is Ok(_))
  assert_true(e_gap.jump_to_date(origin.date()) is Ok(_))
  assert_true(e_gap.act(Step("three", 5)) is Ok(_))
  assert_true(e_gap.act(Step("gone2", 1440)) is Ok(_))
  assert_true(e_gap.jump_to_date(origin.date()) is Ok(_))
  assert_true(e_gap.act(Step("five", 5)) is Ok(_))
  let good_gap = e_gap.save()
  assert_eq(good_gap.jumps_used, 2)
  assert_true(@timeline_engine.TimelineEngine::load(r_gap, good_gap) is Ok(_))
  // Reducing jumps_used from 2 to 1 must be rejected
  assert_true(
    @timeline_engine.TimelineEngine::load(r_gap, { ..good_gap, jumps_used: 1, })
    is Err(CorruptedSave(_)),
  )
  // Leading + trailing disjoint gaps (seq=[2], next_seq=4) also require >= 2 rewinds
  let lead_tail : @timeline_engine.SaveData[V3Action, V3Mem] = {
    ..good_gap,
    next_seq: 4,
    active_actions: [
      {
        seq: 2,
        started_at: origin,
        completed_at: origin.try_add_minutes(5L).unwrap(),
        payload: Step("mid", 5),
        after_minute_events: true,
      },
    ],
    current_time: origin.try_add_minutes(5L).unwrap(),
    jumps_used: 1,
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(r_gap, lead_tail)
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(r_gap, { ..lead_tail, jumps_used: 2, })
    is Ok(_),
  )

  // 2. Anti-false-positive OR merge: ONE rewind in ApplyAtStart that BOTH prunes seq=2
  //    AND lands inside seq=1 [10:00..12:00] must count as 1 rewind (not 2!).
  let pol_aas : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    action_completion: ApplyAtStart,
  }
  let r_aas = make_rules(origin, max_d, pol_aas, Some(2))
  let e_or = @timeline_engine.TimelineEngine::try_start(r_aas).unwrap()
  // seq=1 starts 06-01 10:00, finishes 06-02 12:00 (1560 min)
  assert_true(e_or.act(Step("long", 1560)) is Ok(_))
  // seq=2 at 06-02 12:00 (10 min) -> now at 06-02 12:10
  assert_true(e_or.act(Step("pruned", 10)) is Ok(_))
  // Single rewind back to 06-01 12:10: prunes seq=2 AND lands before seq=1.completed_at (06-02 12:00)!
  assert_true(e_or.jump_to_date(origin.date()) is Ok(_))
  let tail_or_save = e_or.save()
  assert_eq(tail_or_save.jumps_used, 1)
  assert_true(
    @timeline_engine.TimelineEngine::load(r_aas, tail_or_save) is Ok(_),
  )
  // Follow-up seq=3 at 06-01 12:10 creates BOTH a seq gap (1 -> 3) AND overlap (< 06-02 12:00) on 1 jump
  assert_true(e_or.act(Step("after", 5)) is Ok(_))
  let mid_or_save = e_or.save()
  assert_eq(mid_or_save.jumps_used, 1)
  assert_true(
    @timeline_engine.TimelineEngine::load(r_aas, mid_or_save) is Ok(_),
  )

  // 3. ApplyAtStart action on max_date cannot be rewound into mid-execution (multi-day story)
  let e_max = @timeline_engine.TimelineEngine::try_start(r_aas).unwrap()
  assert_true(e_max.jump_to_date(max_d) is Ok(_))
  assert_true(e_max.act(Step("last_day", 60)) is Ok(_))
  let good_max = e_max.save()
  assert_true(@timeline_engine.TimelineEngine::load(r_aas, good_max) is Ok(_))
  let forged_max_mid = {
    ..good_max,
    current_time: @timeline_engine.GameTime::new(2026, 6, 5, 10, 30).unwrap(),
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(r_aas, forged_max_mid)
    is Err(CorruptedSave(_)),
  )
  // Even under multi-day ClampToOrigin, clamping jumps to 06-01 which prunes 06-05 actions
  let r_aas_clamp = make_rules(
    origin,
    max_d,
    { ..pol_aas, before_origin: ClampToOrigin, },
    Some(3),
  )
  let e_max_c = @timeline_engine.TimelineEngine::try_start(r_aas_clamp).unwrap()
  assert_true(e_max_c.jump_to_date(max_d) is Ok(_))
  assert_true(e_max_c.act(Step("last_day", 60)) is Ok(_))
  assert_true(
    @timeline_engine.TimelineEngine::load(r_aas_clamp, {
      ..e_max_c.save(),
      current_time: @timeline_engine.GameTime::new(2026, 6, 5, 10, 30).unwrap(),
    })
    is Err(CorruptedSave(_)),
  )

  // 4. Anti-false-positive single-day ClampToOrigin: action started EXACTLY at origin on max_date
  //    CAN legitimately be rewound into via jumping to < origin.date() (which clamps to origin)!
  let single_orig = @timeline_engine.GameTime::new(2026, 6, 5, 10, 0).unwrap()
  let r_single_clamp = make_rules(
    single_orig,
    max_d,
    { ..pol_aas, before_origin: ClampToOrigin, },
    Some(3),
  )
  let e_sc = @timeline_engine.TimelineEngine::try_start(r_single_clamp).unwrap()
  assert_true(e_sc.act(Step("at_origin", 60)) is Ok(_))
  assert_true(e_sc.jump_to_ymd(2026, 6, 4) is Ok(_)) // clamps back to 2026-06-05 10:00, retaining seq=1
  assert_true(e_sc.advance_minutes(30) is Ok(_)) // now at 10:30 < 11:00!
  let valid_sc_save = e_sc.save()
  assert_eq(valid_sc_save.jumps_used, 1)
  assert_true(
    @timeline_engine.TimelineEngine::load(r_single_clamp, valid_sc_save)
    is Ok(_),
  )
  // But an action started AFTER origin (10:15) on that single day is pruned on clamp, so mid-state is impossible
  let e_sc_late = @timeline_engine.TimelineEngine::try_start(r_single_clamp).unwrap()
  assert_true(e_sc_late.advance_minutes(15) is Ok(_))
  assert_true(e_sc_late.act(Step("after_origin", 60)) is Ok(_))
  assert_true(
    @timeline_engine.TimelineEngine::load(r_single_clamp, {
      ..e_sc_late.save(),
      current_time: @timeline_engine.GameTime::new(2026, 6, 5, 10, 30).unwrap(),
      jumps_used: 1,
    })
    is Err(CorruptedSave(_)),
  )

  // 5. Single-day unjumpable story rejects forged jumps_used > 0
  let r_single_unreach = make_rules(
    single_orig,
    max_d,
    { ..pol_aas, before_origin: Unreachable, },
    Some(3),
  )
  let e_su = @timeline_engine.TimelineEngine::try_start(r_single_unreach).unwrap()
  assert_true(
    @timeline_engine.TimelineEngine::load(r_single_unreach, {
      ..e_su.save(),
      jumps_used: 1,
    })
    is Err(CorruptedSave(_)),
  )
  // 0001-01-01 single-day even with ClampToOrigin has no valid earlier date
  let min_orig = @timeline_engine.GameTime::new(1, 1, 1, 10, 0).unwrap()
  let min_max = @timeline_engine.CalendarDate::new(1, 1, 1).unwrap()
  let r_min_day = make_rules(
    min_orig,
    min_max,
    { ..pol_aas, before_origin: ClampToOrigin, },
    Some(3),
  )
  let e_md = @timeline_engine.TimelineEngine::try_start(r_min_day).unwrap()
  assert_true(
    @timeline_engine.TimelineEngine::load(r_min_day, {
      ..e_md.save(),
      jumps_used: 1,
    })
    is Err(CorruptedSave(_)),
  )
}

///|
test "v0.3.1 Frontier FiredTracker delta overlay rollback, clear_checkpoints, and failed observe() zero telemetry drift" {
  let origin = @timeline_engine.GameTime::new(2026, 7, 1, 8, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2026, 7, 10).unwrap()
  let statics : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  for i = 0; i < 200; i = i + 1 {
    statics.push({
      id: "st_" + (1000 + i).to_string(),
      at: origin.try_add_minutes(((i + 1) * 5).to_int64()).unwrap(),
      payload: Fixed("s", 1),
    })
  }
  let block_day4 = @timeline_engine.CalendarDate::new(2026, 7, 4).unwrap()
  let rules : @timeline_engine.StoryRules[
    V3World,
    V3Action,
    V3Event,
    V3Mem,
    V3Obs,
  ] = {
    story_id: "v031.overlay",
    rules_version: "1.0.0",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
    },
    scheduled_events: fn(w) {
      if w.spawn_b {
        [
          {
            id: "st_1000", // collides with static index!
            at: origin.try_add_minutes(60L).unwrap(),
            payload: DynB,
          },
        ]
      } else {
        []
      }
    },
    apply_event: fn(w, _ev) {
      { world: { ..w, tick_sum: w.tick_sum + 1, }, summary: "ev", }
    },
    prepare_action: fn(_w, _at, a) {
      match a {
        Step("reject", _) => Err("denied")
        Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
        FlipSpawn(_) => Ok({ duration_minutes: 10, committed_payload: a, })
        FlipCancel(_) => Ok({ duration_minutes: 0, committed_payload: a, })
      }
    },
    apply_action: fn(w, rec) {
      match rec.payload {
        FlipSpawn(flag) => { world: { ..w, spawn_b: flag, }, summary: "flip", }
        FlipCancel(flag) =>
          { world: { ..w, cancel_b: flag, }, summary: "cancel", }
        Step(_, _) =>
          { world: { ..w, tick_sum: w.tick_sum + 10, }, summary: "s", }
      }
    },
    collect_live_memories: fn(_w, _r) { [] },
    observe_world: fn(w, _t, _o) {
      if w.cancel_b {
        Err("observation blocked")
      } else {
        Ok({ summary: "ok", fact_id: "ok", memories: [Saw(w.tick_sum)], })
      }
    },
    can_arrive: fn(_w, target) {
      if target.date() == block_day4 {
        Err("day4 blocked")
      } else {
        Ok(())
      }
    },
  }
  let acc = @timeline_engine.TimelineEngine::try_start(
    rules,
    static_events=statics,
  ).unwrap()
  let unc = @timeline_engine.TimelineEngine::try_start(
    rules,
    static_events=statics,
  ).unwrap()
  acc.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(
      clone_v3_world,
      checkpoint_interval=2,
      max_checkpoints=4,
    ),
  )

  // Fire first 100 static events (500 min)
  assert_true(acc.advance_minutes(500) is Ok(_))
  assert_true(unc.advance_minutes(500) is Ok(_))
  assert_eq(acc.world_snapshot().tick_sum, 100)
  assert_eq(acc.view().fired_event_ids.length(), 100)

  // Failed observe() MUST NOT mutate acceleration_stats() (zero telemetry drift)
  assert_true(acc.act(FlipCancel(true)) is Ok(_))
  assert_true(unc.act(FlipCancel(true)) is Ok(_))
  let st_before_obs = acc.acceleration_stats()
  assert_true(acc.observe(ReadSum) is Err(ActionRejected(_)))
  assert_eq(acc.acceleration_stats(), st_before_obs)
  // Succeeding observe() DOES record frontier_hits +1 and appends memory
  assert_true(acc.act(FlipCancel(false)) is Ok(_))
  assert_true(unc.act(FlipCancel(false)) is Ok(_))
  let st_before_ok_obs = acc.acceleration_stats()
  assert_true(acc.observe(ReadSum) is Ok(_))
  assert_true(unc.observe(ReadSum) is Ok(_))
  assert_eq(
    acc.acceleration_stats().frontier_hits,
    st_before_ok_obs.frontier_hits + 1,
  )

  // Failed forward jump (ArrivalBlocked on day 4) runs 100 trial static events in FiredTracker::overlay,
  // then rolls back: NONE of those 100 trial events may leak into frontier.fired_event_ids or fired_set!
  let view_before_blocked = acc.view()
  let stats_before_blocked = acc.acceleration_stats()
  assert_true(acc.jump_to_date(block_day4) is Err(ArrivalBlocked(_)))
  assert_eq(acc.acceleration_stats(), stats_before_blocked)
  assert_eq(acc.view(), view_before_blocked)

  // Failed act (FlipSpawn(true) triggers EventIdConflict after advancing 10 min with 2 trial events)
  let stats_before_conflict = acc.acceleration_stats()
  assert_true(acc.act(FlipSpawn(true)) is Err(EventIdConflict(_)))
  assert_eq(acc.acceleration_stats(), stats_before_conflict)
  assert_eq(acc.view(), view_before_blocked)

  // Now advance through the remaining 100 static events (to 2026-07-02 08:20 so HH:MM >= origin 08:00):
  // ALL 100 rolled-back trial events MUST fire!
  assert_true(acc.advance_minutes(960) is Ok(_))
  assert_true(unc.advance_minutes(960) is Ok(_))
  assert_eq(acc.world_snapshot().tick_sum, 200)
  assert_eq(acc.view(), unc.view())

  // clear_checkpoints + backward jump + disable/re-enable acceleration must stay 100% identical to oracle
  acc.clear_checkpoints()
  assert_true(acc.jump_to_ymd(2026, 7, 1) is Ok(_))
  assert_true(unc.jump_to_ymd(2026, 7, 1) is Ok(_))
  assert_eq(acc.view(), unc.view())
  acc.disable_acceleration()
  acc.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_v3_world),
  )
  assert_true(acc.act(Step("after_reenable", 30)) is Ok(_))
  assert_true(unc.act(Step("after_reenable", 30)) is Ok(_))
  assert_eq(acc.view(), unc.view())
}

///|
test "v0.3.1 mixed Unicode/shortlex same-minute ordering parity & independent initial_world isolation" {
  let origin = @timeline_engine.GameTime::new(2026, 6, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2026, 6, 5).unwrap()
  let at = origin.try_add_minutes(1L).unwrap()
  let ids = [
    "z", "aa", "😀", "ab", "中", "\u{E000}", "\u{10000}", "🐱", "___", "__proto__",
    "0", "y",
  ]
  let statics : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  let dynamics : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  let all : Array[@timeline_engine.ScheduledEvent[V3Event]] = []
  for i = ids.length() - 1; i >= 0; i = i - 1 {
    let ev : @timeline_engine.ScheduledEvent[V3Event] = {
      id: ids[i],
      at,
      payload: Fixed(ids[i], 1),
    }
    all.push(ev)
    if i % 2 == 0 {
      statics.push(ev)
    } else {
      dynamics.push(ev)
    }
  }
  let make_ord_rules = fn(
    dyn_evs : Array[@timeline_engine.ScheduledEvent[V3Event]],
  ) -> @timeline_engine.StoryRules[V3World, V3Action, V3Event, V3Mem, V3Obs] {
    {
      story_id: "v031.unicode_order",
      rules_version: "1.0.0",
      origin,
      max_date: max_d,
      max_jumps: None,
      policy: @timeline_engine.EnginePolicy::default(),
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(_w) { dyn_evs },
      apply_event: fn(w, ev) {
        let copy = clone_v3_world(w)
        copy.log.push(ev.id)
        { world: { ..copy, tick_sum: copy.tick_sum + 1, }, summary: ev.id, }
      },
      prepare_action: fn(_w, _at, a) {
        Ok({ duration_minutes: 0, committed_payload: a, })
      },
      apply_action: fn(w, _r) { { world: w, summary: "", } },
      collect_live_memories: fn(_w, _r) { [] },
      observe_world: fn(_w, _t, _o) {
        Ok({ summary: "", fact_id: "f", memories: [], })
      },
      can_arrive: fn(_w, _t) { Ok(()) },
    }
  }
  let eng_split = @timeline_engine.TimelineEngine::try_start(
    make_ord_rules(dynamics),
    static_events=statics,
  ).unwrap()
  let eng_base = @timeline_engine.TimelineEngine::try_start(make_ord_rules(all)).unwrap()
  assert_eq(eng_split.advance_minutes(1), eng_base.advance_minutes(1))
  assert_eq(eng_split.view().fired_event_ids, eng_base.view().fired_event_ids)
  assert_eq(eng_split.view().fired_event_ids.length(), ids.length())

  // Independent initial_world factory keeps concurrent sessions & views isolated (both unaccel & accel)
  for accel_on in [false, true] {
    let r = make_ord_rules([])
    let one = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    let two = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    if accel_on {
      one.enable_acceleration(
        @timeline_engine.AccelerationOptions::new(clone_v3_world),
      )
    }
    one.view().world.log.push("external_mutation")
    assert_eq(one.world_snapshot().log, [])
    assert_eq(two.world_snapshot().log, [])
  }
}

///|
struct V32CountMem {
  id : Int32
  tag : Array[String]
  calls : Ref[Int32]
}

///|
impl Eq for V32CountMem with fn equal(self, other) {
  self.calls.val = self.calls.val + 1
  self.id == other.id && self.tag == other.tag
}

///|
test "v0.3.2 load(): last-day sequence gaps, single-day ClampToOrigin control, and narrow locked-HH:MM 2-rewind lower bound" {
  let t = @timeline_engine.GameTime::new(2026, 6, 1, 10, 0).unwrap()
  let d2 = @timeline_engine.CalendarDate::new(2026, 6, 2).unwrap()
  let d3 = @timeline_engine.CalendarDate::new(2026, 6, 3).unwrap()
  let make_r = fn(
    orig : @timeline_engine.GameTime,
    mx : @timeline_engine.CalendarDate,
    pol : @timeline_engine.EnginePolicy,
    mj : Int32?,
  ) -> @timeline_engine.StoryRules[V3World, V3Action, V3Event, V3Mem, V3Obs] {
    {
      story_id: "v032.load_bounds",
      rules_version: "1",
      origin: orig,
      max_date: mx,
      max_jumps: mj,
      policy: pol,
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(_) { [] },
      apply_event: fn(w, _ev) { { world: w, summary: "", } },
      prepare_action: fn(_w, _at, a) {
        match a {
          Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
          _ => Ok({ duration_minutes: 0, committed_payload: a, })
        }
      },
      apply_action: fn(w, rec) {
        { world: { ..w, tick_sum: w.tick_sum + rec.seq, }, summary: "ok", }
      },
      collect_live_memories: fn(_w, _r) { [] },
      observe_world: fn(w, _t, _o) {
        Ok({ summary: "", fact_id: "f", memories: [Saw(w.tick_sum)], })
      },
      can_arrive: fn(_w, _t) { Ok(()) },
    }
  }

  // 1. Last-day retained action cannot have an internal or trailing sequence gap (both completion policies)
  for
    completion in [
      @timeline_engine.ApplyAtCompletion,
      @timeline_engine.ApplyAtStart,
    ] {
    let pol : @timeline_engine.EnginePolicy = {
      ..@timeline_engine.EnginePolicy::default(),
      action_completion: completion,
    }
    let r = make_r(t, d2, pol, Some(1))
    let e = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e.jump_to_date(d2) is Ok(_))
    assert_true(e.act(Step("last", 1)) is Ok(_))
    // Positive control: day-1 retained action + pruned day-2 suffix MUST still load Ok
    let ctrl = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(ctrl.act(Step("day1", 1)) is Ok(_))
    assert_true(ctrl.advance_minutes(1440) is Ok(_))
    assert_true(ctrl.act(Step("pruned", 0)) is Ok(_))
    assert_true(ctrl.jump_to_date(t.date()) is Ok(_))
    for mid in [false, true] {
      if mid {
        assert_true(e.act(Step("next", 0)) is Ok(_))
        assert_true(ctrl.act(Step("next", 0)) is Ok(_))
      }
      assert_eq(
        @timeline_engine.TimelineEngine::load(r, ctrl.save()).unwrap().view(),
        ctrl.view(),
      )
      let ok_sv = e.save()
      let fake = { ..ok_sv, next_seq: ok_sv.next_seq + 1, }
      if mid {
        fake.active_actions[1] = { ..fake.active_actions[1], seq: 3, }
      }
      assert_true(
        @timeline_engine.TimelineEngine::load(r, fake) is Err(CorruptedSave(_)),
      )
    }
  }

  // 2. Positive control: single-day ClampToOrigin with origin-effective action CAN prune a suffix
  let single_pol : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    action_completion: ApplyAtStart,
    before_origin: ClampToOrigin,
  }
  let r_single = make_r(t, t.date(), single_pol, Some(1))
  let e_sc = @timeline_engine.TimelineEngine::try_start(r_single).unwrap()
  assert_true(e_sc.act(Step("kept", 5)) is Ok(_))
  assert_true(e_sc.act(Step("pruned", 1)) is Ok(_))
  assert_true(e_sc.jump_to_ymd(2026, 5, 31) is Ok(_))
  assert_eq(
    @timeline_engine.TimelineEngine::load(r_single, e_sc.save()).unwrap().view(),
    e_sc.view(),
  )

  // 3. Narrow locked-HH:MM 2-rewind lower bound:
  //    2026-06-01 10:00..2026-06-02, ApplyAtStart, Unreachable, 34h action -> 06-02 20:00.
  //    Reaching 06-01 11:00 requires 2 rewinds; forging jumps_used=1 must fail.
  let pol_2rw : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    action_completion: ApplyAtStart,
    before_origin: Unreachable,
  }
  let r_2rw = make_r(t, d2, pol_2rw, Some(2))
  let e2 = @timeline_engine.TimelineEngine::try_start(r_2rw).unwrap()
  assert_true(e2.act(Step("34h", 2040)) is Ok(_)) // finishes 06-02 20:00
  assert_true(e2.jump_to_date(t.date()) is Ok(_)) // 06-01 20:00 (1 jump -> valid!)
  assert_true(@timeline_engine.TimelineEngine::load(r_2rw, e2.save()) is Ok(_))
  assert_true(e2.advance_minutes(900) is Ok(_)) // 06-02 11:00
  assert_true(e2.jump_to_date(t.date()) is Ok(_)) // 06-01 11:00 (2 jumps -> valid!)
  let sv_2 = e2.save()
  assert_eq(sv_2.jumps_used, 2)
  assert_true(@timeline_engine.TimelineEngine::load(r_2rw, sv_2) is Ok(_))
  assert_true(
    @timeline_engine.TimelineEngine::load(r_2rw, { ..sv_2, jumps_used: 1, })
    is Err(CorruptedSave(_)),
  )

  // 4. Anti-false-positive controls for locked-HH:MM:
  //    (a) ClampToOrigin on same 2-day story CAN reach 06-01 11:00 in 1 jump (clamp to 10:00 + 60m)!
  let r_clamp_1 = make_r(
    t,
    d2,
    { ..pol_2rw, before_origin: ClampToOrigin, },
    Some(1),
  )
  let ec1 = @timeline_engine.TimelineEngine::try_start(r_clamp_1).unwrap()
  assert_true(ec1.act(Step("34h", 2040)) is Ok(_))
  assert_true(ec1.jump_to_ymd(2026, 5, 31) is Ok(_)) // clamps to 06-01 10:00
  assert_true(ec1.advance_minutes(60) is Ok(_)) // 06-01 11:00 in 1 jump!
  assert_eq(ec1.save().jumps_used, 1)
  assert_true(
    @timeline_engine.TimelineEngine::load(r_clamp_1, ec1.save()) is Ok(_),
  )

  //    (b) 3-day story (06-01..06-03): action [06-01 10:00 .. 06-03 20:00] CAN reach 06-02 11:00 in 1 jump
  //        (jump to 06-01 20:00 + advance 900 min -> 06-02 11:00)!
  let r_3day = make_r(t, d3, pol_2rw, Some(1))
  let e3 = @timeline_engine.TimelineEngine::try_start(r_3day).unwrap()
  assert_true(e3.act(Step("58h", 3480)) is Ok(_)) // finishes 06-03 20:00
  assert_true(e3.jump_to_date(t.date()) is Ok(_)) // lands 06-01 20:00 (retaining action!)
  assert_true(e3.advance_minutes(900) is Ok(_)) // lands 06-02 11:00 in 1 jump!
  assert_eq(e3.save().jumps_used, 1)
  assert_true(@timeline_engine.TimelineEngine::load(r_3day, e3.save()) is Ok(_))
}

///|
test "v0.3.2 live O(1) memory_key bucketed dedup across observe/act/rewind/load + hash collision & clone isolation" {
  let origin = @timeline_engine.GameTime::new(2026, 6, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2026, 6, 5).unwrap()
  let calls = Ref(0)
  let clone_cm = fn(m : V32CountMem) -> V32CountMem {
    let t : Array[String] = []
    for s in m.tag {
      t.push(s)
    }
    { id: m.id, tag: t, calls: m.calls, }
  }
  let rules : @timeline_engine.StoryRules[
    Int32,
    Int32,
    Int32,
    V32CountMem,
    Int32,
  ] = {
    story_id: "v032.live_mem_key",
    rules_version: "1",
    origin,
    max_date: max_d,
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _e) { { world: w, summary: "", } },
    prepare_action: fn(_w, _t, a) {
      Ok({ duration_minutes: 10, committed_payload: a, })
    },
    apply_action: fn(w, r) { { world: w + r.payload, summary: "a", } },
    collect_live_memories: fn(_w, r) {
      [{ id: r.payload, tag: ["act"], calls, }]
    },
    observe_world: fn(_w, _t, obs_id) {
      Ok({
        summary: "",
        fact_id: obs_id.to_string(),
        memories: [{ id: obs_id, tag: ["obs"], calls, }],
      })
    },
    can_arrive: fn(_w, _t) { Ok(()) },
  }
  let mk = fn(m : V32CountMem) {
    let prefix = if m.tag.is_empty() { "" } else { m.tag[0] }
    prefix + ":" + m.id.to_string()
  }

  let e = @timeline_engine.TimelineEngine::try_start(
    rules,
    clone_memory=Some(clone_cm),
    memory_key=Some(mk),
  ).unwrap()
  e.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(fn(w) { w }, max_checkpoints=0),
  )

  // 1. 2,000 distinct memories via observe() -> ZERO Eq comparisons (vs 1,999,000 without memory_key)
  for i = 0; i < 2000; i = i + 1 {
    let rep = e.observe(i).unwrap()
    if i == 0 {
      // Mutating returned added_memories must not taint engine's internal memory_buckets
      rep.added_memories[0].tag.push("external_tamper")
    }
  }
  assert_eq(e.memory_count(), 2000)
  assert_eq(calls.val, 0)

  // Duplicate of id=0 still matches clean internal ["obs"] in 1 Eq comparison!
  assert_eq(e.observe(0).unwrap().added_memories.length(), 0)
  assert_eq(calls.val, 1)

  // 2. Rewind preserves BOTH self.memories and self.memory_buckets (Layer-2 lifetime)
  assert_true(e.advance_minutes(1440) is Ok(_))
  assert_true(e.act(777) is Ok(_)) // adds ("act", 777) -> still 0 extra Eq calls!
  assert_eq(e.memory_count(), 2001)
  assert_eq(calls.val, 1)
  assert_true(e.jump_to_date(origin.date()) is Ok(_))
  assert_eq(e.memory_count(), 2001)
  let before_dup = calls.val
  assert_eq(e.observe(1999).unwrap().added_memories.length(), 0)
  assert_eq(calls.val - before_dup, 1)

  // 3. save() -> load(memory_key=Some(mk)) rebuilds buckets cleanly (including 1-memory edge case!)
  let loaded = @timeline_engine.TimelineEngine::load(
    rules,
    e.save(),
    clone_memory=Some(clone_cm),
    memory_key=Some(mk),
  ).unwrap()
  let c_after_load = calls.val
  assert_eq(loaded.observe(1999).unwrap().added_memories.length(), 0)
  assert_eq(calls.val - c_after_load, 1)
  assert_eq(loaded.observe(9999).unwrap().added_memories.length(), 1)
  assert_eq(calls.val - c_after_load, 1)

  // 1-memory save load edge case: buckets must index that single memory too!
  let e1 = @timeline_engine.TimelineEngine::try_start(
    rules,
    memory_key=Some(mk),
  ).unwrap()
  ignore(e1.observe(42).unwrap())
  let loaded1 = @timeline_engine.TimelineEngine::load(
    rules,
    e1.save(),
    memory_key=Some(mk),
  ).unwrap()
  assert_eq(loaded1.observe(42).unwrap().added_memories.length(), 0)
  assert_eq(loaded1.memory_count(), 1)

  // 4. Deliberate total hash collision (`fn(_) { "collide" }`) stays 100% exact via Eq fallback
  let e_col = @timeline_engine.TimelineEngine::try_start(
    rules,
    memory_key=Some(fn(_) { "collide" }),
  ).unwrap()
  assert_eq(e_col.observe(1).unwrap().added_memories.length(), 1)
  assert_eq(e_col.observe(2).unwrap().added_memories.length(), 1)
  assert_eq(e_col.observe(1).unwrap().added_memories.length(), 0)
  assert_eq(e_col.memory_count(), 2)
}

///|
test "v0.3.2 load(): multi-day (3/4/5-day) ApplyAtStart 2-rewind bound, waiting 1-jump controls, extremes & 16 policies" {
  let make_r = fn(
    orig : @timeline_engine.GameTime,
    mx : @timeline_engine.CalendarDate,
    pol : @timeline_engine.EnginePolicy,
    mj : Int32?,
  ) -> @timeline_engine.StoryRules[V3World, V3Action, V3Event, V3Mem, V3Obs] {
    {
      story_id: "v032.multiday_bound",
      rules_version: "1",
      origin: orig,
      max_date: mx,
      max_jumps: mj,
      policy: pol,
      initial_world: fn() {
        { log: [], cancel_b: false, spawn_b: false, tick_sum: 0, }
      },
      scheduled_events: fn(_) { [] },
      apply_event: fn(w, _ev) { { world: w, summary: "", } },
      prepare_action: fn(_w, _at, a) {
        match a {
          Step(_, d) => Ok({ duration_minutes: d, committed_payload: a, })
          _ => Ok({ duration_minutes: 0, committed_payload: a, })
        }
      },
      apply_action: fn(w, rec) {
        { world: { ..w, tick_sum: w.tick_sum + rec.seq, }, summary: "ok", }
      },
      collect_live_memories: fn(_w, _r) { [] },
      observe_world: fn(w, _t, _o) {
        Ok({ summary: "", fact_id: "f", memories: [Saw(w.tick_sum)], })
      },
      can_arrive: fn(_w, _t) { Ok(()) },
    }
  }
  let pol_aas_u : @timeline_engine.EnginePolicy = {
    same_minute_order: AutoEventsFirst,
    same_day_jump: NoOp,
    before_origin: Unreachable,
    action_completion: ApplyAtStart,
  }

  // 1. 3-day story (07-10..07-12): D1 10:00 -> D3 14:00 (max_date), target D1 12:00 (tail & mid-action)
  {
    let orig = @timeline_engine.GameTime::new(2026, 7, 10, 9, 0).unwrap()
    let mx = @timeline_engine.CalendarDate::new(2026, 7, 12).unwrap()
    let r = make_r(orig, mx, pol_aas_u, Some(5))
    let e = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e.advance_minutes(60) is Ok(_)) // 07-10 10:00
    assert_true(e.act(Step("3d", 3120)) is Ok(_)) // 07-10 10:00 -> 07-12 14:00
    assert_true(e.jump_to_ymd(2026, 7, 10) is Ok(_)) // J1 -> 07-10 14:00
    assert_true(e.advance_minutes(1320) is Ok(_)) // -> 07-11 12:00
    assert_true(e.jump_to_ymd(2026, 7, 10) is Ok(_)) // J2 -> 07-10 12:00
    let sv_tail = e.save()
    assert_eq(sv_tail.jumps_used, 2)
    assert_true(@timeline_engine.TimelineEngine::load(r, sv_tail) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r, { ..sv_tail, jumps_used: 1, })
      is Err(CorruptedSave(_)),
    )
    // Mid-sequence action starting at D1 12:00 also strictly requires >= 2 rewinds
    assert_true(e.act(Step("seq2", 30)) is Ok(_))
    let sv_mid = e.save()
    assert_true(@timeline_engine.TimelineEngine::load(r, sv_mid) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r, { ..sv_mid, jumps_used: 1, })
      is Err(CorruptedSave(_)),
    )
  }

  // 2. 4-day story (06-01..06-04): start on D2 (06-02 10:00) -> D4 20:00 (max_date), target D2 11:00
  {
    let orig = @timeline_engine.GameTime::new(2026, 6, 1, 10, 0).unwrap()
    let mx = @timeline_engine.CalendarDate::new(2026, 6, 4).unwrap()
    let r = make_r(orig, mx, pol_aas_u, Some(5))
    let e = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e.advance_minutes(1440) is Ok(_)) // 06-02 10:00
    assert_true(e.act(Step("4d", 3480)) is Ok(_)) // 06-02 10:00 -> 06-04 20:00
    assert_true(e.jump_to_ymd(2026, 6, 2) is Ok(_)) // J1 -> 06-02 20:00
    assert_true(e.advance_minutes(900) is Ok(_)) // -> 06-03 11:00
    assert_true(e.jump_to_ymd(2026, 6, 2) is Ok(_)) // J2 -> 06-02 11:00
    let sv = e.save()
    assert_eq(sv.jumps_used, 2)
    assert_true(@timeline_engine.TimelineEngine::load(r, sv) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r, { ..sv, jumps_used: 1, })
      is Err(CorruptedSave(_)),
    )
  }

  // 3. 5-day story (2024-01-01..01-05): D1 20:00 -> D5 23:00 (max_date), target D1 21:00
  {
    let orig = @timeline_engine.GameTime::new(2024, 1, 1, 20, 0).unwrap()
    let mx = @timeline_engine.CalendarDate::new(2024, 1, 5).unwrap()
    let r = make_r(orig, mx, pol_aas_u, Some(5))
    let e = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e.act(Step("5d", 5940)) is Ok(_)) // 01-01 20:00 -> 01-05 23:00
    assert_true(e.jump_to_ymd(2024, 1, 2) is Ok(_)) // J1 -> 01-02 23:00
    assert_true(e.advance_minutes(1320) is Ok(_)) // -> 01-03 21:00
    assert_true(e.jump_to_ymd(2024, 1, 1) is Ok(_)) // J2 -> 01-01 21:00
    let sv = e.save()
    assert_eq(sv.jumps_used, 2)
    assert_true(@timeline_engine.TimelineEngine::load(r, sv) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r, { ..sv, jumps_used: 1, })
      is Err(CorruptedSave(_)),
    )
  }

  // 4. Positive control: waiting before jumping reaches intermediate day in ONE jump!
  //    origin=2026-06-01 23:00, max_date=2026-06-03, Unreachable, ApplyAtStart:
  //    seq1: 06-01 23:00 -> 06-03 08:00 (1980 min); wait +15h -> 06-03 23:00;
  //    1 jump -> 06-01 23:00 (retains seq1); advance +8h -> 06-02 07:00; seq2 at 06-02 07:00!
  {
    let orig = @timeline_engine.GameTime::new(2026, 6, 1, 23, 0).unwrap()
    let mx = @timeline_engine.CalendarDate::new(2026, 6, 3).unwrap()
    let r = make_r(orig, mx, pol_aas_u, Some(1))
    let e = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e.act(Step("wait_ctrl", 1980)) is Ok(_)) // 06-03 08:00
    assert_true(e.advance_minutes(900) is Ok(_)) // 06-03 23:00 (still on max_date!)
    assert_true(e.jump_to_ymd(2026, 6, 1) is Ok(_)) // 06-01 23:00 (J1, retains seq1!)
    assert_true(e.advance_minutes(480) is Ok(_)) // 06-02 07:00
    assert_true(e.act(Step("at_d2", 0)) is Ok(_)) // seq2 at 06-02 07:00
    let sv = e.save()
    assert_eq(sv.jumps_used, 1)
    assert_true(@timeline_engine.TimelineEngine::load(r, sv) is Ok(_))
  }

  // 5. Positive control: empty-history return to origin in 1 jump via advance_minutes(1440) + jump
  {
    let orig = @timeline_engine.GameTime::new(2026, 6, 1, 10, 0).unwrap()
    let mx = @timeline_engine.CalendarDate::new(2026, 6, 3).unwrap()
    let r = make_r(orig, mx, pol_aas_u, Some(1))
    let e = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e.advance_minutes(1440) is Ok(_))
    assert_true(e.jump_to_date(orig.date()) is Ok(_))
    let sv = e.save()
    assert_eq(sv.current_time, orig)
    assert_eq(sv.active_actions.length(), 0)
    assert_eq(sv.jumps_used, 1)
    assert_true(@timeline_engine.TimelineEngine::load(r, sv) is Ok(_))
  }

  // 6. ClampToOrigin legal 1-jump exception on 3-day story (prev_rec.started_at == origin, origin > 0001-01-01)
  //    AND 0001-01-01 extreme date (no earlier date to clamp -> still requires 2 jumps!)
  //    AND 9999-12-31 extreme max_date (3-day 9999-12-29..31 -> requires 2 jumps!)
  {
    let pol_aas_c : @timeline_engine.EnginePolicy = {
      ..pol_aas_u,
      before_origin: ClampToOrigin,
    }
    // Legal 1-jump ClampToOrigin on 3-day story
    let orig = @timeline_engine.GameTime::new(2026, 7, 10, 10, 0).unwrap()
    let mx = @timeline_engine.CalendarDate::new(2026, 7, 12).unwrap()
    let r_ok = make_r(orig, mx, pol_aas_c, Some(1))
    let e_ok = @timeline_engine.TimelineEngine::try_start(r_ok).unwrap()
    assert_true(e_ok.act(Step("3d_c", 3120)) is Ok(_)) // 07-10 10:00 -> 07-12 14:00
    assert_true(e_ok.jump_to_ymd(2026, 7, 9) is Ok(_)) // clamps to 07-10 10:00 in 1 jump
    assert_true(e_ok.advance_minutes(120) is Ok(_)) // 07-10 12:00 (< 14:00)
    assert_eq(e_ok.save().jumps_used, 1)
    assert_true(
      @timeline_engine.TimelineEngine::load(r_ok, e_ok.save()) is Ok(_),
    )

    // 0001-01-01..0001-01-03 under ClampToOrigin: no valid day < 0001-01-01 -> requires 2 jumps!
    let orig_min = @timeline_engine.GameTime::new(1, 1, 1, 10, 0).unwrap()
    let mx_min = @timeline_engine.CalendarDate::new(1, 1, 3).unwrap()
    let r_min = make_r(orig_min, mx_min, pol_aas_c, Some(3))
    let e_min = @timeline_engine.TimelineEngine::try_start(r_min).unwrap()
    assert_true(e_min.act(Step("min3d", 3120)) is Ok(_)) // 0001-01-01 10:00 -> 0001-01-03 14:00
    assert_true(e_min.jump_to_ymd(1, 1, 1) is Ok(_)) // J1 -> 01-01 14:00
    assert_true(e_min.advance_minutes(1320) is Ok(_)) // -> 01-02 12:00
    assert_true(e_min.jump_to_ymd(1, 1, 1) is Ok(_)) // J2 -> 01-01 12:00
    let sv_min = e_min.save()
    assert_eq(sv_min.jumps_used, 2)
    assert_true(@timeline_engine.TimelineEngine::load(r_min, sv_min) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r_min, { ..sv_min, jumps_used: 1, })
      is Err(CorruptedSave(_)),
    )

    // 9999-12-29..9999-12-31 under Unreachable: requires 2 jumps!
    let orig_max = @timeline_engine.GameTime::new(9999, 12, 29, 10, 0).unwrap()
    let mx_max = @timeline_engine.CalendarDate::new(9999, 12, 31).unwrap()
    let r_max = make_r(orig_max, mx_max, pol_aas_u, Some(3))
    let e_max = @timeline_engine.TimelineEngine::try_start(r_max).unwrap()
    assert_true(e_max.act(Step("max3d", 3120)) is Ok(_)) // 12-29 10:00 -> 12-31 14:00
    assert_true(e_max.jump_to_ymd(9999, 12, 29) is Ok(_)) // J1 -> 12-29 14:00
    assert_true(e_max.advance_minutes(1320) is Ok(_)) // -> 12-30 12:00
    assert_true(e_max.jump_to_ymd(9999, 12, 29) is Ok(_)) // J2 -> 12-29 12:00
    let sv_max = e_max.save()
    assert_eq(sv_max.jumps_used, 2)
    assert_true(@timeline_engine.TimelineEngine::load(r_max, sv_max) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r_max, { ..sv_max, jumps_used: 1, })
      is Err(CorruptedSave(_)),
    )
  }

  // 7. Same-boundary seq gap + 3-day locked-HH:MM (MUST take max=2, NOT 1+2=3!)
  //    AND multi-boundary combination (leading gap 1 + 3-day locked-HH:MM 2 = 3; forged 2 rejected!)
  {
    let orig = @timeline_engine.GameTime::new(2026, 7, 10, 9, 0).unwrap()
    let mx = @timeline_engine.CalendarDate::new(2026, 7, 12).unwrap()
    let r = make_r(orig, mx, pol_aas_u, Some(5))

    // Same boundary: seq1 (D1 10:00->D3 14:00), seq2 (D3 14:00->14:30) pruned on J1 -> D1 14:30,
    // advance -> D2 12:00, J2 -> D1 12:00, seq3 at D1 12:00 => gap + locked-HH:MM on SAME boundary = 2 jumps!
    let e_same = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e_same.advance_minutes(60) is Ok(_)) // D1 10:00
    assert_true(e_same.act(Step("s1", 3120)) is Ok(_)) // D3 14:00
    assert_true(e_same.act(Step("pruned", 30)) is Ok(_)) // D3 14:30
    assert_true(e_same.jump_to_ymd(2026, 7, 10) is Ok(_)) // J1 -> D1 14:30 (prunes seq2)
    assert_true(e_same.advance_minutes(1290) is Ok(_)) // -> D2 12:00
    assert_true(e_same.jump_to_ymd(2026, 7, 10) is Ok(_)) // J2 -> D1 12:00
    assert_true(e_same.act(Step("s3", 10)) is Ok(_)) // seq3 at D1 12:00
    let sv_same = e_same.save()
    assert_eq(sv_same.jumps_used, 2)
    assert_true(@timeline_engine.TimelineEngine::load(r, sv_same) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r, { ..sv_same, jumps_used: 1, })
      is Err(CorruptedSave(_)),
    )

    // Multi-boundary: leading gap (1) + 3-day locked-HH:MM (2) = 3 jumps!
    let e_multi = @timeline_engine.TimelineEngine::try_start(r).unwrap()
    assert_true(e_multi.advance_minutes(120) is Ok(_)) // D1 11:00
    assert_true(e_multi.act(Step("gone", 1380)) is Ok(_)) // seq1: D1 11:00 -> D2 10:00
    assert_true(e_multi.jump_to_ymd(2026, 7, 10) is Ok(_)) // J1 -> D1 10:00 (prunes seq1!)
    assert_true(e_multi.act(Step("keep", 3120)) is Ok(_)) // seq2: D1 10:00 -> D3 14:00
    assert_true(e_multi.jump_to_ymd(2026, 7, 10) is Ok(_)) // J2 -> D1 14:00
    assert_true(e_multi.advance_minutes(1320) is Ok(_)) // -> D2 12:00
    assert_true(e_multi.jump_to_ymd(2026, 7, 10) is Ok(_)) // J3 -> D1 12:00
    let sv_multi = e_multi.save()
    assert_eq(sv_multi.jumps_used, 3)
    assert_true(@timeline_engine.TimelineEngine::load(r, sv_multi) is Ok(_))
    assert_true(
      @timeline_engine.TimelineEngine::load(r, { ..sv_multi, jumps_used: 2, })
      is Err(CorruptedSave(_)),
    )
  }

  // 8. All 16 EnginePolicy combinations applicability & zero false positives on 3-day story
  let orders : Array[@timeline_engine.SameMinuteOrder] = [
    AutoEventsFirst,
    ActionsFirst,
  ]
  let same_days : Array[@timeline_engine.SameDayJumpPolicy] = [NoOp, Reject]
  let before_origs : Array[@timeline_engine.BeforeOriginPolicy] = [
    Unreachable,
    ClampToOrigin,
  ]
  let completions : Array[@timeline_engine.ActionCompletionPolicy] = [
    ApplyAtCompletion,
    ApplyAtStart,
  ]
  let orig16 = @timeline_engine.GameTime::new(2026, 7, 10, 9, 0).unwrap()
  let mx16 = @timeline_engine.CalendarDate::new(2026, 7, 12).unwrap()
  for ord in orders {
    for sd in same_days {
      for bo in before_origs {
        for ac in completions {
          let pol : @timeline_engine.EnginePolicy = {
            same_minute_order: ord,
            same_day_jump: sd,
            before_origin: bo,
            action_completion: ac,
          }
          let r16 = make_r(orig16, mx16, pol, Some(5))
          let e16 = @timeline_engine.TimelineEngine::try_start(r16).unwrap()
          // Start action AFTER origin (10:00 > 09:00), so even ClampToOrigin cannot retain seq1 on clamp
          assert_true(e16.advance_minutes(60) is Ok(_))
          assert_true(e16.act(Step("p16", 3120)) is Ok(_)) // D1 10:00 -> D3 14:00
          assert_true(e16.jump_to_ymd(2026, 7, 10) is Ok(_)) // J1 -> D1 14:00
          assert_true(e16.advance_minutes(1320) is Ok(_)) // -> D2 12:00
          assert_true(e16.jump_to_ymd(2026, 7, 10) is Ok(_)) // J2 -> D1 12:00
          let sv16 = e16.save()
          assert_eq(sv16.jumps_used, 2)
          // Valid save MUST load under ALL 16 policies
          assert_true(@timeline_engine.TimelineEngine::load(r16, sv16) is Ok(_))
          match ac {
            ApplyAtStart =>
              // Under ApplyAtStart, seq1 is retained (effective_time D1 10:00 <= D1 12:00)
              // and forged jumps_used=1 MUST be rejected across all 8 ApplyAtStart policies!
              assert_true(
                @timeline_engine.TimelineEngine::load(r16, {
                  ..sv16,
                  jumps_used: 1,
                })
                is Err(CorruptedSave(_)),
              )
            ApplyAtCompletion =>
              // Under ApplyAtCompletion, seq1 was pruned on J1 (leading gap only -> 1 rewind suffices)
              assert_eq(sv16.active_actions.length(), 0)
          }
        }
      }
    }
  }
}

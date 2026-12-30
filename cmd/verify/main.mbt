///|
/// Reproducible in-repo verification harness (`cmd/verify`) for `linbei566/timeline_engine`.
/// Run on any target without slowing down everyday `moon test`:
///   moon run cmd/verify --target js --release
///   moon run cmd/verify --target native --release
///
/// Covers:
/// 1. Exhaustive Gregorian calendar & independent Sakamoto weekday oracle across all
///    3,652,059 dates (0001-01-01 .. 9999-12-31).
/// 2. 4,096-scenario / 262,144-step 16-policy random event-source migration differential fuzz
///    (16 EnginePolicy x 64 seeds x 4 static/dynamic splits x 64 ops; uncached dynamic oracle vs
///    StaticEventIndex + Frontier/Checkpoint accelerated engine + periodic E2 load checks).
/// 3. Direction C recurrence boundaries & `max_events_per_minute` compositional invariance.

///|
fn fnv1a_step(hash : UInt64, val : Int64) -> UInt64 {
  let mixed = hash ^ val.reinterpret_as_uint64()
  mixed * 1099511628211UL
}

///|
fn u64_to_hex(x : UInt64) -> String {
  let digits = "0123456789abcdef"
  let buf = StringBuilder()
  let mut shift = 60
  while shift >= 0 {
    let nib = ((x >> shift) & 15UL).to_int()
    buf.write_char(digits.code_unit_at(nib).to_int().unsafe_to_char())
    shift = shift - 4
  }
  buf.to_string()
}

///|
fn weekday_index(w : @engine.Weekday) -> Int32 {
  match w {
    Mon => 0
    Tue => 1
    Wed => 2
    Thu => 3
    Fri => 4
    Sat => 5
    Sun => 6
  }
}

///|
/// Independent Tomohiko Sakamoto weekday oracle (returns 0=Mon .. 6=Sun).
fn sakamoto_weekday_mon0(year : Int32, month : Int32, day : Int32) -> Int32 {
  let t : Array[Int32] = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
  let y = if month < 3 { year - 1 } else { year }
  let sun0 = (y + y / 4 - y / 100 + y / 400 + t[(month - 1).to_int()] + day) % 7
  // Convert 0=Sun..6=Sat to 0=Mon..6=Sun
  (sun0 + 6) % 7
}

///|
fn ref_is_leap(year : Int32) -> Bool {
  (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
}

///|
fn ref_days_in_month(year : Int32, month : Int32) -> Int32 {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if ref_is_leap(year) { 29 } else { 28 }
    _ => 0
  }
}

///|
fn verify_exhaustive_gregorian_calendar() -> (Int64, String) {
  let mut count = 0L
  let mut expected_wd : Int32 = 0 // 0001-01-01 is Monday
  let mut expected_y : Int32 = 1
  let mut expected_m : Int32 = 1
  let mut expected_d : Int32 = 1
  let mut hash = 14695981039346656037UL

  let mut epoch = @engine.min_epoch_days
  while epoch <= @engine.max_epoch_days {
    guard @engine.CalendarDate::try_from_epoch_days(epoch) is Some(dt) else {
      abort("calendar oracle failure: try_from_epoch_days returned None")
    }
    if !dt.is_valid() {
      abort("calendar oracle failure: invalid date produced")
    }
    if dt.year != expected_y || dt.month != expected_m || dt.day != expected_d {
      abort("calendar oracle failure: date sequence mismatch")
    }
    if dt.to_epoch_days() != epoch {
      abort("calendar oracle failure: roundtrip epoch mismatch")
    }
    let got_wd = weekday_index(dt.weekday())
    let ref_wd = sakamoto_weekday_mon0(dt.year, dt.month, dt.day)
    if got_wd != expected_wd || got_wd != ref_wd {
      abort("calendar oracle failure: weekday mismatch")
    }
    if @engine.is_leap_year(dt.year) != ref_is_leap(dt.year) {
      abort("calendar oracle failure: leap year mismatch")
    }
    if @engine.days_in_month(dt.year, dt.month) !=
      ref_days_in_month(dt.year, dt.month) {
      abort("calendar oracle failure: days_in_month mismatch")
    }
    if epoch < @engine.max_epoch_days {
      guard dt.try_add_days(1) is Some(next_dt) else {
        abort("calendar oracle failure: try_add_days(1) returned None")
      }
      if next_dt.to_epoch_days() != epoch + 1L {
        abort("calendar oracle failure: try_add_days(1) epoch mismatch")
      }
    } else if dt.try_add_days(1) is Some(_) {
      abort("calendar oracle failure: 9999-12-31 + 1 day should be None")
    }

    hash = fnv1a_step(
      hash,
      dt.year.to_int64() * 100000L +
      dt.month.to_int64() * 1000L +
      dt.day.to_int64() * 10L +
      got_wd.to_int64(),
    )

    // Advance independent Gregorian triple
    expected_wd = (expected_wd + 1) % 7
    let dim = ref_days_in_month(expected_y, expected_m)
    if expected_d < dim {
      expected_d = expected_d + 1
    } else {
      expected_d = 1
      if expected_m < 12 {
        expected_m = expected_m + 1
      } else {
        expected_m = 1
        expected_y = expected_y + 1
      }
    }
    count = count + 1L
    epoch = epoch + 1L
  }
  if count != 3652059L {
    abort("calendar oracle failure: expected 3,652,059 dates")
  }
  (count, u64_to_hex(hash))
}

///|
#derive(Eq, Debug)
struct FuzzWorld {
  score : Int64
  steps : Int32
  armed : Bool
  canceled_flag : Bool
  last_tag : Int32
}

///|
#derive(Eq, Debug)
enum FuzzAction {
  DoWork(Int32, Int32) // (raw_dur, delta)
  ToggleArm(Bool)
  RejectMe
}

///|
#derive(Eq, Debug)
enum FuzzEvent {
  FixedTick(Int32)
  FlipArm(Bool)
  DynamicBonus(Int32)
}

///|
#derive(Eq, Debug)
enum FuzzMem {
  Observed(Int64, Bool)
  ActTag(Int32)
}

///|
enum FuzzObs {
  Snapshot
}

///|
fn clone_fuzz_world(w : FuzzWorld) -> FuzzWorld {
  {
    score: w.score,
    steps: w.steps,
    armed: w.armed,
    canceled_flag: w.canceled_flag,
    last_tag: w.last_tag,
  }
}

///|
struct Rng {
  mut state : UInt64
}

///|
fn Rng::new(seed : UInt64) -> Rng {
  { state: seed ^ 0x9E3779B97F4A7C15UL, }
}

///|
fn Rng::next_u32(self : Rng) -> Int32 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  ((self.state >> 33) & 0x7FFFFFFFUL).to_int()
}

///|
fn Rng::next_bound(self : Rng, bound : Int32) -> Int32 {
  self.next_u32() % bound
}

///|
fn all_16_policies() -> Array[@engine.EnginePolicy] {
  let orders : Array[@engine.SameMinuteOrder] = [AutoEventsFirst, ActionsFirst]
  let same_days : Array[@engine.SameDayJumpPolicy] = [NoOp, Reject]
  let before_origins : Array[@engine.BeforeOriginPolicy] = [
    Unreachable,
    ClampToOrigin,
  ]
  let completions : Array[@engine.ActionCompletionPolicy] = [
    ApplyAtCompletion,
    ApplyAtStart,
  ]
  let out : Array[@engine.EnginePolicy] = []
  for o in orders {
    for s in same_days {
      for b in before_origins {
        for c in completions {
          out.push({
            same_minute_order: o,
            same_day_jump: s,
            before_origin: b,
            action_completion: c,
          })
        }
      }
    }
  }
  out
}

///|
fn build_fixed_events() -> Array[@engine.ScheduledEvent[FuzzEvent]] {
  // 12 deterministic fixed events spanning 2026-07-01 .. 2026-07-05, including
  // same-minute clusters and shortlex ID diversity ("a", "b", "aa", "z").
  let specs : Array[(String, Int32, Int32, Int32, FuzzEvent)] = [
    ("ev_d1_a", 1, 10, 0, FixedTick(11)),
    ("ev_d1_b", 1, 10, 0, FlipArm(false)),
    ("ev_d1_aa", 1, 10, 0, FixedTick(13)),
    ("ev_d1_late", 1, 16, 30, FixedTick(17)),
    ("ev_d2_morn", 2, 9, 0, FlipArm(true)),
    ("ev_d2_a", 2, 12, 0, FixedTick(23)),
    ("ev_d2_z", 2, 12, 0, FixedTick(29)),
    ("ev_d3_flip", 3, 10, 0, FlipArm(false)),
    ("ev_d3_noon", 3, 12, 0, FixedTick(31)),
    ("ev_d4_morn", 4, 8, 30, FlipArm(true)),
    ("ev_d4_eve", 4, 18, 0, FixedTick(37)),
    ("ev_d5_end", 5, 20, 0, FixedTick(41)),
  ]
  let out : Array[@engine.ScheduledEvent[FuzzEvent]] = []
  for sp in specs {
    let (id, day, h, m, payload) = sp
    let at = @engine.GameTime::new(2026, 7, day, h, m).unwrap()
    out.push({ id, at, payload, })
  }
  out
}

///|
fn make_fuzz_rules(
  policy : @engine.EnginePolicy,
  dynamic_fixed : Array[@engine.ScheduledEvent[FuzzEvent]],
) -> @engine.StoryRules[FuzzWorld, FuzzAction, FuzzEvent, FuzzMem, FuzzObs] {
  let origin = @engine.GameTime::new(2026, 7, 1, 8, 0).unwrap()
  let max_date = @engine.CalendarDate::new(2026, 7, 6).unwrap()
  let dyn_at_1 = @engine.GameTime::new(2026, 7, 1, 10, 0).unwrap()
  let dyn_at_2 = @engine.GameTime::new(2026, 7, 2, 12, 0).unwrap()
  let dyn_at_3 = @engine.GameTime::new(2026, 7, 3, 10, 0).unwrap()
  let dyn_at_4 = @engine.GameTime::new(2026, 7, 4, 18, 0).unwrap()
  {
    story_id: "verify.fuzz.v030",
    rules_version: "0.3.0",
    origin,
    max_date,
    max_jumps: Some(40),
    policy,
    initial_world: fn() {
      { score: 0L, steps: 0, armed: true, canceled_flag: false, last_tag: 0, }
    },
    scheduled_events: fn(w) {
      let evs : Array[@engine.ScheduledEvent[FuzzEvent]] = []
      for e in dynamic_fixed {
        evs.push(e)
      }
      if w.armed {
        evs.push({ id: "dyn_d1_c", at: dyn_at_1, payload: DynamicBonus(101), })
        evs.push({ id: "dyn_d2_m", at: dyn_at_2, payload: DynamicBonus(202), })
        evs.push({ id: "dyn_d3_k", at: dyn_at_3, payload: DynamicBonus(303), })
      }
      if w.steps >= 2 {
        evs.push({ id: "dyn_d4_s", at: dyn_at_4, payload: DynamicBonus(404), })
      }
      evs
    },
    apply_event: fn(w, ev) {
      match ev.payload {
        FixedTick(v) =>
          {
            world: {
              ..w,
              score: w.score * 3L + v.to_int64(),
              steps: w.steps + 1,
              last_tag: v,
            },
            summary: ev.id,
          }
        FlipArm(next_arm) =>
          {
            world: {
              ..w,
              armed: next_arm,
              canceled_flag: !next_arm,
              steps: w.steps + 1,
              last_tag: if next_arm {
                1
              } else {
                2
              },
            },
            summary: ev.id,
          }
        DynamicBonus(v) =>
          {
            world: {
              ..w,
              score: w.score + v.to_int64(),
              steps: w.steps + 1,
              last_tag: v,
            },
            summary: ev.id,
          }
      }
    },
    prepare_action: fn(_w, _at, act) {
      match act {
        DoWork(raw_dur, delta) => {
          // Canonicalize raw_dur into {0, 15, 60, 120} (idempotent!)
          let canon_dur : Int32 = if raw_dur <= 0 {
            0
          } else if raw_dur <= 15 {
            15
          } else if raw_dur <= 60 {
            60
          } else {
            120
          }
          Ok({
            duration_minutes: canon_dur,
            committed_payload: DoWork(canon_dur, delta),
          })
        }
        ToggleArm(_) => Ok({ duration_minutes: 0, committed_payload: act, })
        RejectMe => Err("intentional rejection")
      }
    },
    apply_action: fn(w, rec) {
      match rec.payload {
        DoWork(_, delta) =>
          {
            world: {
              ..w,
              score: w.score + delta.to_int64() + rec.seq.to_int64(),
              steps: w.steps + 1,
              last_tag: delta,
            },
            summary: "work",
          }
        ToggleArm(flag) =>
          {
            world: {
              ..w,
              armed: flag,
              steps: w.steps + 1,
              last_tag: if flag {
                7
              } else {
                8
              },
            },
            summary: "toggle",
          }
        RejectMe => { world: w, summary: "never", }
      }
    },
    collect_live_memories: fn(_w, rec) {
      match rec.payload {
        DoWork(_, delta) => if delta % 3 == 0 { [ActTag(delta)] } else { [] }
        _ => []
      }
    },
    observe_world: fn(w, _at, _obs) {
      Ok({
        summary: "obs",
        fact_id: "s:" + w.score.to_string(),
        memories: [Observed(w.score % 97L, w.armed)],
      })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
}

///|
fn assert_engines_match(
  oracle : @engine.TimelineEngine[
    FuzzWorld,
    FuzzAction,
    FuzzEvent,
    FuzzMem,
    FuzzObs,
  ],
  cand : @engine.TimelineEngine[
    FuzzWorld,
    FuzzAction,
    FuzzEvent,
    FuzzMem,
    FuzzObs,
  ],
  same_session : Bool,
  context : String,
) -> UInt64 {
  let oc = oracle.clock_status()
  let cc = cand.clock_status()
  if same_session {
    if oc != cc {
      abort("differential mismatch (clock_status): " + context)
    }
  } else if { ..oc, history_epoch: 0, } != cc {
    abort("differential mismatch (post-load clock_status): " + context)
  }
  let ow = oracle.world_snapshot()
  let cw = cand.world_snapshot()
  if ow != cw {
    abort("differential mismatch (world_snapshot): " + context)
  }
  if oracle.memories_snapshot() != cand.memories_snapshot() {
    abort("differential mismatch (memories_snapshot): " + context)
  }
  if oracle.recent_actions(8) != cand.recent_actions(8) {
    abort("differential mismatch (recent_actions): " + context)
  }
  if oracle.save() != cand.save() {
    abort("differential mismatch (save): " + context)
  }
  let mut h = 14695981039346656037UL
  h = fnv1a_step(h, oc.current_time.to_epoch_minutes())
  h = fnv1a_step(h, oc.carry_seconds.to_int64())
  h = fnv1a_step(h, oc.jumps_used.to_int64())
  h = fnv1a_step(h, oc.active_action_count.to_int64())
  h = fnv1a_step(h, oc.memory_count.to_int64())
  h = fnv1a_step(h, ow.score)
  h = fnv1a_step(h, ow.steps.to_int64())
  h = fnv1a_step(h, if ow.armed { 1L } else { 0L })
  h = fnv1a_step(h, ow.last_tag.to_int64())
  h
}

///|
fn verify_4096_differential_fuzz() -> (Int32, Int64, Int32, String) {
  let policies = all_16_policies()
  let fixed_all = build_fixed_events()
  let mut scenarios : Int32 = 0
  let mut total_ops : Int64 = 0L
  let mut e2_checks : Int32 = 0
  let mut digest = 14695981039346656037UL

  let mut p_idx = 0
  while p_idx < policies.length() {
    let policy = policies[p_idx]
    let mut seed = 0
    while seed < 64 {
      let mut split = 0
      while split < 4 {
        let rng = Rng::new(
          (p_idx.to_int64() * 10000L +
          seed.to_int64() * 10L +
          split.to_int64() +
          1L).reinterpret_as_uint64(),
        )
        let static_part : Array[@engine.ScheduledEvent[FuzzEvent]] = []
        let dynamic_part : Array[@engine.ScheduledEvent[FuzzEvent]] = []
        let mut i = 0
        while i < fixed_all.length() {
          let ev = fixed_all[i]
          let put_static = match split {
            0 => true
            1 => i % 2 == 0
            2 => rng.next_bound(2) == 0
            _ => false
          }
          if put_static {
            static_part.push(ev)
          } else {
            dynamic_part.push(ev)
          }
          i = i + 1
        }

        let oracle_rules = make_fuzz_rules(policy, fixed_all)
        let cand_rules = make_fuzz_rules(policy, dynamic_part)
        let oracle = match @engine.TimelineEngine::try_start(oracle_rules) {
          Ok(e) => e
          Err(_) => abort("oracle try_start failed")
        }
        let cand = match
          @engine.TimelineEngine::try_start(
            cand_rules,
            static_events=static_part,
          ) {
          Ok(e) => e
          Err(_) => abort("candidate try_start failed")
        }
        let accel_opts = @engine.AccelerationOptions::new(
          clone_fuzz_world,
          checkpoint_interval=4,
          max_checkpoints=6,
        )
        cand.enable_acceleration(accel_opts)

        let mut step = 0
        while step < 64 {
          let op = rng.next_bound(10)
          if op == 0 || op == 1 || op == 2 {
            // DoWork with mixed durations (0, 10->15, 45->60, 150->120)
            let raw_dur : Int32 = match rng.next_bound(4) {
              0 => 0
              1 => 10
              2 => 45
              _ => 150
            }
            let delta = rng.next_bound(19) - 9
            let r1 = oracle.act(DoWork(raw_dur, delta))
            let r2 = cand.act(DoWork(raw_dur, delta))
            if (r1 is Ok(_)) != (r2 is Ok(_)) {
              abort("act(DoWork) ok/err mismatch")
            }
          } else if op == 3 {
            let flag = rng.next_bound(2) == 0
            let r1 = oracle.act(ToggleArm(flag))
            let r2 = cand.act(ToggleArm(flag))
            if (r1 is Ok(_)) != (r2 is Ok(_)) {
              abort("act(ToggleArm) ok/err mismatch")
            }
          } else if op == 4 {
            // Intentional rejection must keep states and stats identical
            let stats_before = cand.acceleration_stats()
            let r1 = oracle.act(RejectMe)
            let r2 = cand.act(RejectMe)
            if !(r1 is Err(_)) || !(r2 is Err(_)) {
              abort("RejectMe should fail")
            }
            if cand.acceleration_stats() != stats_before {
              abort("failed act mutated acceleration_stats")
            }
          } else if op == 5 {
            let mins = rng.next_bound(240)
            let r1 = oracle.advance_minutes(mins)
            let r2 = cand.advance_minutes(mins)
            if (r1 is Ok(_)) != (r2 is Ok(_)) {
              abort("advance_minutes ok/err mismatch")
            }
          } else if op == 6 {
            let secs = rng.next_bound(185)
            let r1 = oracle.advance_seconds(secs)
            let r2 = cand.advance_seconds(secs)
            if (r1 is Ok(_)) != (r2 is Ok(_)) {
              abort("advance_seconds ok/err mismatch")
            }
          } else if op == 7 || op == 8 {
            // Jump across days (including 2026-06-30 before-origin & 2026-07-07 after-max)
            let choice = rng.next_bound(8)
            let (m, d) : (Int32, Int32) = if choice == 0 {
              (6, 30)
            } else if choice == 7 {
              (7, 7)
            } else {
              (7, choice)
            }
            let r1 = oracle.jump_to_ymd(2026, m, d)
            let r2 = cand.jump_to_ymd(2026, m, d)
            if (r1 is Ok(_)) != (r2 is Ok(_)) {
              abort("jump_to_ymd ok/err mismatch")
            }
          } else {
            let r1 = oracle.observe(Snapshot)
            let r2 = cand.observe(Snapshot)
            if (r1 is Ok(_)) != (r2 is Ok(_)) {
              abort("observe ok/err mismatch")
            }
          }

          // Random cache churn on split == 3 or every 19 steps
          if split == 3 && step % 7 == 3 {
            if cand.acceleration_stats().enabled {
              cand.disable_acceleration()
            } else {
              cand.enable_acceleration(accel_opts)
            }
          } else if step % 19 == 11 {
            cand.clear_checkpoints()
          }

          let step_h = assert_engines_match(
            oracle,
            cand,
            true,
            "p=" +
            p_idx.to_string() +
            " s=" +
            seed.to_string() +
            " sp=" +
            split.to_string() +
            " step=" +
            step.to_string(),
          )
          digest = fnv1a_step(digest, step_h.reinterpret_as_int64())

          // Periodic save -> load -> E2 zero-double-replay check (every 32 steps)
          if step == 31 || step == 63 {
            let sv = cand.save()
            let reloaded = match
              @engine.TimelineEngine::load(
                cand_rules,
                sv,
                static_events=static_part,
              ) {
              Ok(e) => e
              Err(_) => abort("valid live save rejected by load()")
            }
            reloaded.enable_acceleration(accel_opts)
            let st = reloaded.acceleration_stats()
            if st.full_replays != 0 || !st.frontier_valid {
              abort("E2 load->enable_acceleration performed redundant replay")
            }
            let _ = assert_engines_match(
              oracle, reloaded, false, "post-load-e2",
            )
            e2_checks = e2_checks + 1
          }

          total_ops = total_ops + 1L
          step = step + 1
        }
        scenarios = scenarios + 1
        split = split + 1
      }
      seed = seed + 1
    }
    p_idx = p_idx + 1
  }

  (scenarios, total_ops, e2_checks, u64_to_hex(digest))
}

///|
fn verify_recurrence_and_budget() -> Int32 {
  let mut checks : Int32 = 0
  // 1. Monthly(31, ClampToMonthEnd) across 2024 leap year & non-drifting Mar 31
  let r_clamp : @engine.RecurringRule[Int32] = {
    rule_id: "m31_clamp",
    start_date: @engine.CalendarDate::new(2024, 1, 1).unwrap(),
    end_date: @engine.CalendarDate::new(2024, 5, 31).unwrap(),
    hour: 9,
    minute: 0,
    pattern: Monthly(31, ClampToMonthEnd),
    payload: fn(d) { d.day },
  }
  guard @engine.generate_recurring_events(r_clamp, max_events=10) is Ok(ev_c) else {
    abort("monthly clamp failed")
  }
  if ev_c.length() != 5 ||
    ev_c[0].at.day != 31 ||
    ev_c[1].at.day != 29 ||
    ev_c[2].at.day != 31 ||
    ev_c[3].at.day != 30 ||
    ev_c[4].at.day != 31 {
    abort("monthly clamp dates mismatch")
  }
  checks = checks + 1

  // 2. EveryNDays(2147483647) max int32 step across full 9999-year span without overflow
  let r_huge : @engine.RecurringRule[Int32] = {
    rule_id: "huge_step",
    start_date: @engine.CalendarDate::new(1, 1, 1).unwrap(),
    end_date: @engine.CalendarDate::new(9999, 12, 31).unwrap(),
    hour: 0,
    minute: 0,
    pattern: EveryNDays(2147483647),
    payload: fn(d) { d.year },
  }
  guard @engine.generate_recurring_events(r_huge, max_events=10) is Ok(ev_h) else {
    abort("huge EveryNDays failed")
  }
  if ev_h.length() != 1 || ev_h[0].at.year != 1 {
    abort("huge EveryNDays unexpected count")
  }
  checks = checks + 1

  // 3. Budget guard exact boundary (exact N passes, N-1 fails with RecurrenceBudgetExceeded)
  let r_budget : @engine.RecurringRule[Int32] = {
    rule_id: "budget",
    start_date: @engine.CalendarDate::new(2026, 7, 1).unwrap(),
    end_date: @engine.CalendarDate::new(2026, 7, 10).unwrap(),
    hour: 12,
    minute: 0,
    pattern: Daily,
    payload: fn(d) { d.day },
  }
  guard @engine.generate_recurring_events(r_budget, max_events=10) is Ok(b10) &&
    b10.length() == 10 else {
    abort("exact budget=10 should succeed")
  }
  guard @engine.generate_recurring_events(r_budget, max_events=9)
    is Err(RecurrenceBudgetExceeded(_)) else {
    abort("budget=9 should fail with RecurrenceBudgetExceeded")
  }
  checks = checks + 1

  // 4. max_events_per_minute compositional equivalence: fine 1-min steps vs coarse jump vs load()
  let origin = @engine.GameTime::new(2026, 7, 1, 9, 0).unwrap()
  let max_date = @engine.CalendarDate::new(2026, 7, 2).unwrap()
  let evs : Array[@engine.ScheduledEvent[Int32]] = [
    {
      id: "m1_a",
      at: @engine.GameTime::new(2026, 7, 1, 9, 1).unwrap(),
      payload: 1,
    },
    {
      id: "m1_b",
      at: @engine.GameTime::new(2026, 7, 1, 9, 1).unwrap(),
      payload: 2,
    },
    {
      id: "m2_a",
      at: @engine.GameTime::new(2026, 7, 1, 9, 2).unwrap(),
      payload: 3,
    },
    {
      id: "m2_b",
      at: @engine.GameTime::new(2026, 7, 1, 9, 2).unwrap(),
      payload: 4,
    },
  ]
  let rules : @engine.StoryRules[Int32, Int32, Int32, Int32, Int32] = {
    story_id: "verify.budget.comp",
    rules_version: "0.3.0",
    origin,
    max_date,
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, ev) { { world: w + ev.payload, summary: ev.id, } },
    prepare_action: fn(_w, _t, a) {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: fn(w, r) { { world: w + r.payload, summary: "a", } },
    collect_live_memories: fn(_w, _r) { [] },
    observe_world: fn(_w, _t, _o) {
      Ok({ summary: "", fact_id: "f", memories: [], })
    },
    can_arrive: fn(_w, _t) { Ok(()) },
  }
  guard @engine.TimelineEngine::try_start(
      rules,
      static_events=evs,
      max_events_per_minute=Some(2),
    )
    is Ok(e_fine) else {
    abort("budget e_fine start failed")
  }
  guard @engine.TimelineEngine::try_start(
      rules,
      static_events=evs,
      max_events_per_minute=Some(2),
    )
    is Ok(e_coarse) else {
    abort("budget e_coarse start failed")
  }
  e_coarse.enable_acceleration(@engine.AccelerationOptions::new(fn(w) { w }))
  guard e_fine.advance_minutes(1) is Ok(_) else { abort("fine step 1 failed") }
  guard e_fine.advance_minutes(1) is Ok(_) else { abort("fine step 2 failed") }
  guard e_coarse.advance_minutes(2) is Ok(_) else {
    abort("coarse step failed")
  }
  if e_fine.world_snapshot() != 10 || e_coarse.world_snapshot() != 10 {
    abort("max_events_per_minute=2 should fire all 4 events across 2 minutes")
  }
  guard @engine.TimelineEngine::load(
      rules,
      e_coarse.save(),
      static_events=evs,
      max_events_per_minute=Some(2),
    )
    is Ok(e_loaded) else {
    abort("budget load failed")
  }
  if e_loaded.world_snapshot() != 10 {
    abort("budget load world mismatch")
  }
  // Strict limit Some(1) rejects the 2-event minute atomically
  guard @engine.TimelineEngine::try_start(
      rules,
      static_events=evs,
      max_events_per_minute=Some(1),
    )
    is Ok(e_tight) else {
    abort("budget tight start failed")
  }
  guard e_tight.advance_minutes(2) is Err(_) else {
    abort("max_events_per_minute=1 should reject 2-event minute")
  }
  if e_tight.world_snapshot() != 0 ||
    e_tight.clock_status().current_time != origin {
    abort("budget tight rejection must roll back cleanly")
  }
  checks = checks + 1
  checks
}

///|
fn main {
  println(
    "=== timeline_engine v0.6.0-rc.2 Reproducible In-Repo Verification Harness ===",
  )

  let (cal_days, cal_hash) = verify_exhaustive_gregorian_calendar()
  println(
    "[1/3] Exhaustive Gregorian Calendar (0001-01-01..9999-12-31): " +
    cal_days.to_string() +
    " dates verified (roundtrip + leap + days_in_month + Sakamoto weekday oracle), 0 failures | fnv1a64=" +
    cal_hash,
  )

  let (scenarios, ops, e2_checks, fuzz_hash) = verify_4096_differential_fuzz()
  println(
    "[2/3] 16-Policy Random Event-Source Migration Differential Fuzz: " +
    scenarios.to_string() +
    " scenarios (16 policies x 64 seeds x 4 splits), " +
    ops.to_string() +
    " ops, " +
    e2_checks.to_string() +
    " E2 load->accel zero-replay checks, 0 failures | fnv1a64=" +
    fuzz_hash,
  )

  let rec_checks = verify_recurrence_and_budget()
  println(
    "[3/3] Direction C Recurrence & max_events_per_minute Compositional Checks: " +
    rec_checks.to_string() +
    "/" +
    rec_checks.to_string() +
    " PASS",
  )

  println("VERIFY_HARNESS_PASS")
}

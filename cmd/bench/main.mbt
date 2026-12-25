///|
/// Reproducible interleaved A/B core scaling benchmark:
/// compares uncached full replay (`v0.1.0` path) vs opt-in Incremental Frontier + Bounded Checkpoints (`v0.2.0`)
/// across N = 500 / 2,000 / 10,000 actions, 100x world_snapshot(), 100x view(), and 90%/50%/25% rewinds.
/// Run with: `moon run cmd/bench --target js --release`

///|
#derive(Eq, Debug)
struct BenchWorld {
  applied : Int32
  checksum : Int64
}

///|
#derive(Eq, Debug)
enum BenchAction {
  BStep(Int32)
}

///|
#derive(Eq, Debug)
enum BenchEvent {
  BEvent(Int32)
}

///|
#derive(Eq, Debug)
enum BenchMem {
  BMem
}

///|
#derive(Eq, Debug)
enum BenchObs {
  BObs
}

///|
fn clone_bench_world(w : BenchWorld) -> BenchWorld {
  { applied: w.applied, checksum: w.checksum, }
}

///|
fn bench_rules() -> @engine.StoryRules[
  BenchWorld,
  BenchAction,
  BenchEvent,
  BenchMem,
  BenchObs,
] {
  let origin = @engine.GameTime::new(2012, 1, 1, 0, 0).unwrap()
  let max_date = @engine.CalendarDate::new(2080, 12, 31).unwrap()
  {
    story_id: "bench.v020",
    rules_version: "1",
    origin,
    max_date,
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { { applied: 0, checksum: 0L, } },
    scheduled_events: fn(_w) { [] },
    apply_event: fn(w, ev) {
      match ev.payload {
        BEvent(x) =>
          {
            world: {
              applied: w.applied + 1,
              checksum: w.checksum + x.to_int64(),
            },
            summary: "",
          }
      }
    },
    prepare_action: fn(_w, _now, a) {
      match a {
        BStep(m) => Ok({ duration_minutes: m, committed_payload: a, })
      }
    },
    apply_action: fn(w, rec) {
      {
        world: {
          applied: w.applied + 1,
          checksum: w.checksum + rec.seq.to_int64(),
        },
        summary: "",
      }
    },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(_w, _now, _o) {
      let _ = BMem
      let _ = BEvent(0)
      Ok({ summary: "", fact_id: "o", memories: [], })
    },
    can_arrive: fn(_w, _t) { Ok(()) },
  }
}

///|
struct BenchSample {
  acts_ms : Double
  view100_ms : Double
  wsnap100_ms : Double
  rew_total_ms : Double
  checksum : Int64
  applied : Int32
  cps : Int32
  f_hits : Int32
  cp_hits : Int32
  full_replays : Int32
}

///|
fn run_one(n : Int32, accelerated : Bool) -> BenchSample {
  let rules = bench_rules()
  let eng = @engine.TimelineEngine::try_start(rules).unwrap()
  if accelerated {
    eng.enable_acceleration(
      @engine.AccelerationOptions::new(
        clone_bench_world,
        checkpoint_interval=50,
        max_checkpoints=32,
      ),
    )
  }
  let t0 = bench_now_ms()
  for i = 0; i < n; i = i + 1 {
    let _ = i
    ignore(eng.act(BStep(60)).unwrap())
  }
  let t1 = bench_now_ms()
  let mut snap_sum = 0L
  for i = 0; i < 100; i = i + 1 {
    let _ = i
    snap_sum = snap_sum + eng.view().world.checksum
  }
  let t2 = bench_now_ms()
  for i = 0; i < 100; i = i + 1 {
    let _ = i
    snap_sum = snap_sum + eng.world_snapshot().checksum
  }
  let t3 = bench_now_ms()
  let origin = rules.origin
  let d90 = origin
    .try_add_minutes((n * 9 / 10).to_int64() * 60L)
    .unwrap()
    .date()
  let d50 = origin.try_add_minutes((n / 2).to_int64() * 60L).unwrap().date()
  let d25 = origin.try_add_minutes((n / 4).to_int64() * 60L).unwrap().date()
  let j0 = bench_now_ms()
  ignore(eng.jump_to_date(d90).unwrap())
  ignore(eng.jump_to_date(d50).unwrap())
  ignore(eng.jump_to_date(d25).unwrap())
  let j1 = bench_now_ms()
  let fin = eng.world_snapshot()
  let stats = eng.acceleration_stats()
  {
    acts_ms: t1 - t0,
    view100_ms: t2 - t1,
    wsnap100_ms: t3 - t2,
    rew_total_ms: j1 - j0,
    checksum: fin.checksum + snap_sum,
    applied: fin.applied,
    cps: stats.checkpoint_count,
    f_hits: stats.frontier_hits,
    cp_hits: stats.checkpoint_hits,
    full_replays: stats.full_replays,
  }
}

///|
fn median3(a : Double, b : Double, c : Double) -> Double {
  if (a <= b && b <= c) || (c <= b && b <= a) {
    b
  } else if (b <= a && a <= c) || (c <= a && a <= b) {
    a
  } else {
    c
  }
}

///|
fn fmt2(v : Double) -> String {
  let scaled = (v * 100.0 + 0.5).to_int64()
  let whole = scaled / 100L
  let frac = scaled % 100L
  let f_str = if frac < 10L { "0" + frac.to_string() } else { frac.to_string() }
  whole.to_string() + "." + f_str
}

///|
fn fmt_ratio(base : Double, fast : Double) -> String {
  if fast <= 0.0001 {
    "inf"
  } else {
    fmt2(base / fast) + "x"
  }
}

///|
fn run_interleaved_scale(n : Int32) -> Unit {
  let u_runs : Array[BenchSample] = []
  let a_runs : Array[BenchSample] = []
  // 3 interleaved rounds alternating order (U-A, A-U, U-A) to neutralize CPU load bias
  for r = 0; r < 3; r = r + 1 {
    if r % 2 == 0 {
      let u = run_one(n, false)
      let a = run_one(n, true)
      if u.applied != a.applied || u.checksum != a.checksum {
        abort("parity mismatch at n=" + n.to_string())
      }
      u_runs.push(u)
      a_runs.push(a)
    } else {
      let a = run_one(n, true)
      let u = run_one(n, false)
      if u.applied != a.applied || u.checksum != a.checksum {
        abort("parity mismatch at n=" + n.to_string())
      }
      u_runs.push(u)
      a_runs.push(a)
    }
  }
  let u_acts = median3(u_runs[0].acts_ms, u_runs[1].acts_ms, u_runs[2].acts_ms)
  let a_acts = median3(a_runs[0].acts_ms, a_runs[1].acts_ms, a_runs[2].acts_ms)
  let u_ws = median3(
    u_runs[0].wsnap100_ms,
    u_runs[1].wsnap100_ms,
    u_runs[2].wsnap100_ms,
  )
  let a_ws = median3(
    a_runs[0].wsnap100_ms,
    a_runs[1].wsnap100_ms,
    a_runs[2].wsnap100_ms,
  )
  let u_vw = median3(
    u_runs[0].view100_ms,
    u_runs[1].view100_ms,
    u_runs[2].view100_ms,
  )
  let a_vw = median3(
    a_runs[0].view100_ms,
    a_runs[1].view100_ms,
    a_runs[2].view100_ms,
  )
  let u_rw = median3(
    u_runs[0].rew_total_ms,
    u_runs[1].rew_total_ms,
    u_runs[2].rew_total_ms,
  )
  let a_rw = median3(
    a_runs[0].rew_total_ms,
    a_runs[1].rew_total_ms,
    a_runs[2].rew_total_ms,
  )
  let last_a = a_runs[2]
  println(
    "N=" +
    n.to_string() +
    " | acts(med3): " +
    fmt2(u_acts) +
    "ms -> " +
    fmt2(a_acts) +
    "ms (" +
    fmt_ratio(u_acts, a_acts) +
    ") | wsnap100: " +
    fmt2(u_ws) +
    "ms -> " +
    fmt2(a_ws) +
    "ms (" +
    fmt_ratio(u_ws, a_ws) +
    ") | view100: " +
    fmt2(u_vw) +
    "ms -> " +
    fmt2(a_vw) +
    "ms (" +
    fmt_ratio(u_vw, a_vw) +
    ") | rew(90/50/25%): " +
    fmt2(u_rw) +
    "ms -> " +
    fmt2(a_rw) +
    "ms | cps=" +
    last_a.cps.to_string() +
    " f_hits=" +
    last_a.f_hits.to_string() +
    " cp_hits=" +
    last_a.cp_hits.to_string() +
    " full=" +
    last_a.full_replays.to_string(),
  )
}

///|
fn make_fixed_events(
  origin : @engine.GameTime,
  count : Int32,
) -> Array[@engine.ScheduledEvent[BenchEvent]] {
  let out : Array[@engine.ScheduledEvent[BenchEvent]] = []
  for i = 0; i < count; i = i + 1 {
    let at = origin.try_add_minutes(((i + 1) * 15).to_int64()).unwrap()
    let id = "ev_" + (100000 + i).to_string()
    out.push({ id, at, payload: BEvent(i % 13 + 1), })
  }
  out
}

///|
struct EventBenchSample {
  init_ms : Double
  sweep_ms : Double
  stepped_ms : Double
  applied : Int32
  checksum : Int64
}

///|
fn run_event_density_one(count : Int32, use_static : Bool) -> EventBenchSample {
  let base_rules = bench_rules()
  let fixed = make_fixed_events(base_rules.origin, count)
  let dyn_ev_at = base_rules.origin.try_add_minutes(90L).unwrap()
  let end_date = base_rules.origin
    .try_add_minutes(((count + 10) * 15).to_int64())
    .unwrap()
    .date()
  let rules : @engine.StoryRules[
    BenchWorld,
    BenchAction,
    BenchEvent,
    BenchMem,
    BenchObs,
  ] = {
    ..base_rules,
    story_id: "bench.v030.events",
    scheduled_events: fn(w) {
      let dyn_list : Array[@engine.ScheduledEvent[BenchEvent]] = []
      if !use_static {
        for i = 0; i < fixed.length(); i = i + 1 {
          dyn_list.push(fixed[i])
        }
      }
      if w.applied >= 0 {
        dyn_list.push({ id: "dyn_cond", at: dyn_ev_at, payload: BEvent(99), })
      }
      dyn_list
    },
  }
  let t0 = bench_now_ms()
  let eng = if use_static {
    @engine.TimelineEngine::try_start(rules, static_events=fixed).unwrap()
  } else {
    @engine.TimelineEngine::try_start(rules).unwrap()
  }
  eng.enable_acceleration(
    @engine.AccelerationOptions::new(
      clone_bench_world,
      checkpoint_interval=64,
      max_checkpoints=16,
    ),
  )
  let t1 = bench_now_ms()
  // Workload 1: single forward jump sweeping all E events + 1 dynamic event
  ignore(eng.jump_to_date(end_date).unwrap())
  let t2 = bench_now_ms()
  let sweep_fin = eng.world_snapshot()

  // Workload 2: fresh engine stepping through the schedule in 100 incremental acts
  let eng2 = if use_static {
    @engine.TimelineEngine::try_start(rules, static_events=fixed).unwrap()
  } else {
    @engine.TimelineEngine::try_start(rules).unwrap()
  }
  eng2.enable_acceleration(
    @engine.AccelerationOptions::new(
      clone_bench_world,
      checkpoint_interval=64,
      max_checkpoints=16,
    ),
  )
  let step_mins = if count >= 100 { count * 15 / 100 } else { 15 }
  let t3 = bench_now_ms()
  for i = 0; i < 100; i = i + 1 {
    let _ = i
    ignore(eng2.act(BStep(step_mins)).unwrap())
  }
  let t4 = bench_now_ms()
  let step_fin = eng2.world_snapshot()
  {
    init_ms: t1 - t0,
    sweep_ms: t2 - t1,
    stepped_ms: t4 - t3,
    applied: sweep_fin.applied + step_fin.applied,
    checksum: sweep_fin.checksum + step_fin.checksum,
  }
}

///|
fn run_interleaved_events(count : Int32) -> Unit {
  let d_runs : Array[EventBenchSample] = []
  let s_runs : Array[EventBenchSample] = []
  for r = 0; r < 3; r = r + 1 {
    if r % 2 == 0 {
      let d = run_event_density_one(count, false)
      let s = run_event_density_one(count, true)
      if d.applied != s.applied || d.checksum != s.checksum {
        abort("event-density parity mismatch at E=" + count.to_string())
      }
      d_runs.push(d)
      s_runs.push(s)
    } else {
      let s = run_event_density_one(count, true)
      let d = run_event_density_one(count, false)
      if d.applied != s.applied || d.checksum != s.checksum {
        abort("event-density parity mismatch at E=" + count.to_string())
      }
      d_runs.push(d)
      s_runs.push(s)
    }
  }
  let d_sw = median3(d_runs[0].sweep_ms, d_runs[1].sweep_ms, d_runs[2].sweep_ms)
  let s_sw = median3(s_runs[0].sweep_ms, s_runs[1].sweep_ms, s_runs[2].sweep_ms)
  let d_st = median3(
    d_runs[0].stepped_ms,
    d_runs[1].stepped_ms,
    d_runs[2].stepped_ms,
  )
  let s_st = median3(
    s_runs[0].stepped_ms,
    s_runs[1].stepped_ms,
    s_runs[2].stepped_ms,
  )
  let s_init = median3(s_runs[0].init_ms, s_runs[1].init_ms, s_runs[2].init_ms)
  println(
    "E=" +
    count.to_string() +
    " | sweep(med3): " +
    fmt2(d_sw) +
    "ms -> " +
    fmt2(s_sw) +
    "ms (" +
    fmt_ratio(d_sw, s_sw) +
    ") | 100x_stepped(med3): " +
    fmt2(d_st) +
    "ms -> " +
    fmt2(s_st) +
    "ms (" +
    fmt_ratio(d_st, s_st) +
    ") | static_index_build: " +
    fmt2(s_init) +
    "ms",
  )
}

///|
fn main {
  let _ = BObs
  println(
    "=== timeline_engine v0.2.0 Interleaved Core Scaling Benchmark (3-round median, U-A / A-U / U-A) ===",
  )
  // Short warmup
  ignore(run_one(100, false))
  ignore(run_one(100, true))
  run_interleaved_scale(500)
  run_interleaved_scale(2000)
  run_interleaved_scale(10000)
  println(
    "=== timeline_engine v0.3.0 High-Density Event Index Benchmark (3-round median, Dynamic O(E^2) vs StaticIndex O(log E + K)) ===",
  )
  ignore(run_event_density_one(200, false))
  ignore(run_event_density_one(200, true))
  run_interleaved_events(1000)
  run_interleaved_events(5000)
}

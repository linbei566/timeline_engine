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
}

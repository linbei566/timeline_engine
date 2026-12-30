///|
#cfg(target="js")
extern "js" fn now_ms() -> Double =
  #| (() => performance.now())

///|
#cfg(not(target="js"))
fn now_ms() -> Double {
  abort("Use moon run cmd/bench_fork --target js --release.")
}

///|
let n = 4096

///|
let batch = 64

///|
/// An immutable Int32 world isolates the cost of copying histories. One extra
/// scheduled event lets the child's first action edit every populated index.
fn measure(indexed : Bool, interval : Int32) -> Unit {
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  let rules : @engine.StoryRules[Int32, Int32, Int32, Int32, Unit] = {
    story_id: "bench.fork",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(3).unwrap(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => 0,
    scheduled_events: _ => [],
    apply_event: (w, ev) => { world: w + ev.payload, summary: ev.id, },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: (w, rec) => { world: w + rec.payload, summary: "", },
    collect_live_memories: (_, rec) => if indexed { [rec.seq] } else { [] },
    observe_world: (_, _, _) => Err("unused"),
    can_arrive: (_, _) => Ok(()),
  }
  let static_events : Array[@engine.ScheduledEvent[Int32]] = Array::makei(
    n + 1,
    i => {
      id: i.to_string(),
      at: origin.try_add_minutes((i + 1).to_int64()).unwrap(),
      payload: 1,
    },
  )
  let mut keys = 0
  let mut clones = 0
  let memory_key : ((Int32) -> String)? = if indexed {
    Some(fn(i) {
      keys += 1
      i.to_string()
    })
  } else {
    None
  }
  let source = @engine.TimelineEngine::start(rules, static_events~, memory_key~)
  source.enable_acceleration(
    @engine.AccelerationOptions::new(
      fn(w) {
        clones += 1
        w
      },
      checkpoint_interval=interval,
    ),
  )
  for _ in 0..<n {
    ignore(source.act(3).unwrap())
  }
  let before = source.view()
  let sibling = source.fork().unwrap()
  if before.world != n * 4 ||
    before.fired_event_ids.length() != n ||
    before.active_actions.length() != n ||
    before.memories.length() != (if indexed { n } else { 0 }) {
    abort("seed mismatch")
  }
  let samples : Array[Array[Double]] = [[], []]
  let counts : Array[(Int32, Int32)?] = [None, None]
  for round in 0..<9 {
    for mode in 0..<2 {
      let k = (round + mode) % 2
      let write = k == 1
      let mut child = sibling
      clones = 0
      keys = 0
      let start = now_ms()
      for _ in 0..<batch {
        child = source.fork().unwrap()
        if write {
          ignore(child.act(7).unwrap())
        }
      }
      let elapsed = now_ms() - start
      let calls = (clones, keys)
      if counts[k] is Some(prev) && prev != calls {
        abort("callback count changed between batches")
      }
      counts[k] = Some(calls)
      if round >= 2 {
        samples[k].push(elapsed)
      }
      let after = child.view()
      if write {
        if after.world != n * 4 + 8 ||
          after.active_actions.length() != n + 1 ||
          after.active_actions[n].payload != 7 ||
          after.fired_event_ids.length() != n + 1 ||
          after.fired_event_ids[n] != static_events[n].id ||
          after.memories.length() != (if indexed { n + 1 } else { 0 }) ||
          (indexed && after.memories[n] != n + 1) {
          abort("child write mismatch")
        }
      } else if after != before {
        abort("fork mismatch")
      }
      if source.view() != before || sibling.view() != before {
        abort("fork contaminated source or sibling")
      }
    }
  }
  // An aliased position or memory index could still hide behind equal arrays.
  let report = sibling.act(5).unwrap()
  if report.triggered_events.length() != 1 ||
    report.triggered_events[0].id != static_events[n].id ||
    report.added_memories.length() != (if indexed { 1 } else { 0 }) ||
    sibling.world_snapshot() != n * 4 + 6 ||
    source.view() != before {
    abort("sibling index mismatch")
  }
  for k in 0..<2 {
    samples[k].sort()
    let us = (samples[k][3] * 1000.0 + 0.5).to_int()
    let (world_clones, memory_keys) = counts[k].unwrap()
    println(
      "interval=\{interval} indexed_memories=\{indexed} write=\{k == 1} median_us=\{us} world_clones=\{world_clones} memory_key_calls=\{memory_keys}",
    )
  }
}

///|
fn main {
  println(
    "\{n} actions + events, \{batch} forks per batch. Batch totals, median of 7 runs after 2 warmups.",
  )
  // Show the public default as well as the frontier-only control.
  let default_interval = @engine.AccelerationOptions::new(fn(w : Int32) { w }).checkpoint_interval
  for interval in [0, default_interval] {
    measure(false, interval)
    measure(true, interval)
  }
}

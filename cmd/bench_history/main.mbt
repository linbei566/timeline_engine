///|
/// Run with moon run cmd/bench_history --target js --release.
/// [Node.js 20.16+ on 20.x or 22.3+](https://nodejs.org/api/process.html#processgetbuiltinmoduleid).
#cfg(target="js")
extern "js" fn gc_meter() -> () -> Double =
  #| (() => {
  #|   if (typeof process === 'undefined' || !process.getBuiltinModule) {
  #|     throw new Error('Use Node.js 20.x >= 20.16 or Node.js >= 22.3.');
  #|   }
  #|   console.log('Node', process.version, process.platform, process.arch);
  #|   process.getBuiltinModule('node:v8').setFlagsFromString('--expose-gc');
  #|   const collect = process.getBuiltinModule('node:vm').runInNewContext('gc');
  #|   return () => {
  #|     collect();
  #|     collect();
  #|     const {heapUsed, arrayBuffers} = process.memoryUsage();
  #|     return heapUsed + arrayBuffers;
  #|   };
  #| })

///|
#cfg(not(target="js"))
fn gc_meter() -> () -> Double {
  abort("Use moon run cmd/bench_history --target js --release.")
}

///|
let steps = 1024

///|
type Grid = FixedArray[Int32]

///|
/// Start from an accelerated source with no automatic checkpoints. Each
/// action advances a minute and changes one cell of a flat, mutable array.
fn sample(
  cells : Int32,
  history : @simulation.History,
  bytes : () -> Double,
) -> Int64 {
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  let rules : @engine.StoryRules[Grid, Int32, Unit, Unit, Unit] = {
    story_id: "bench.history",
    rules_version: "1/\{cells}",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => FixedArray::make(cells, 0),
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, cell) => {
      Ok({ duration_minutes: 1, committed_payload: cell, })
    },
    apply_action: (w, record) => {
      w[record.payload] += 1
      { world: w, summary: "", }
    },
    collect_live_memories: (_, _) => [],
    observe_world: (_, _, _) => Err("unused"),
    can_arrive: (_, _) => Ok(()),
  }
  let copy = fn(w : Grid) { w.copy() }
  let source = @engine.TimelineEngine::start(rules)
  source.enable_acceleration(
    @engine.AccelerationOptions::new(copy, max_checkpoints=0),
  )
  let baseline = bytes()
  let wave = @simulation.start(
    source,
    fn(clock, _) {
      let i = clock.active_action_count
      if i == steps {
        Terminal("done")
      } else {
        Options([Act(i % cells)])
      }
    },
    history~,
    max_depth=steps,
    max_steps=steps,
    clone_world=Some(copy),
  ).unwrap()
  let summary = wave.run().unwrap()
  guard! summary.status == Exhausted && summary.nodes == steps + 1
  let delta = bytes() - baseline
  // Both source and simulation must stay reachable across the measurement.
  let expected = match history {
    Full => steps + 1
    PathsOnly => 1
    Every(k) => (steps + k - 1) / k
  }
  guard! wave.retained_worlds() == expected
  // Inspect a non-anchor and compare its clock and world to a full replay.
  let id = steps - 1
  let node = wave.try_node(id).unwrap().unwrap()
  let replay = source.try_plan(wave.path(id).unwrap()).unwrap()
  guard! node.clock == replay.clock_status() &&
    node.world == replay.world_snapshot()
  for i in 0..<cells {
    guard! node.world[i] == id / cells + (if i < id % cells { 1 } else { 0 })
  }
  delta.to_int64()
}

///|
fn measure(cells : Int32, bytes : () -> Double) -> Unit {
  let histories = [@simulation.Full, PathsOnly, Every(32)]
  let names = ["Full", "PathsOnly", "Every(32)"]
  let samples : Array[Array[Int64]] = [[], [], []]
  // Rotate the order so each measured mode runs first, middle and last.
  for round in 0..<5 {
    for turn in 0..<3 {
      let i = (round + turn) % 3
      let delta = sample(cells, histories[i], bytes)
      if round >= 2 {
        samples[i].push(delta)
      }
    }
  }
  for i in 0..<3 {
    samples[i].sort()
    println(
      "cells=\{cells} history=\{names[i]} median_delta_bytes=\{samples[i][1]}",
    )
  }
}

///|
fn main {
  let bytes = gc_meter()
  println(
    "\{steps} steps, heapUsed + arrayBuffers after GC, median of 3 after 2 warmups.",
  )
  measure(8192, bytes)
  measure(4, bytes)
}

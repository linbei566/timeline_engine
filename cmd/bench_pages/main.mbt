///|
#cfg(target="js")
extern "js" fn now_ms() -> Double =
  #| (() => performance.now())

///|
#cfg(not(target="js"))
fn now_ms() -> Double {
  abort("Use moon run cmd/bench_pages --target js --release.")
}

///|
let cells : Int32 = 512 * 512

///|
let page_size = 256

///|
/// Every action changes either 16 adjacent cells in a distinct page, or the
/// entire grid. Exclude setup, initialization and verification from timings.
fn[W] sample(
  actions : Int32,
  dense : Bool,
  make : () -> W,
  copy : (W) -> W,
  add : (W, Int32) -> Unit,
  read : (W, Int32) -> Int32,
) -> (Double, Int32) {
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  let rules : @engine.StoryRules[W, Int32, Unit, Unit, Unit] = {
    story_id: "bench.pages",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: make,
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: fn(w, rec) {
      let start = if dense { 0 } else { rec.payload * page_size }
      let count = if dense { cells } else { 16 }
      for i in start..<(start + count) {
        add(w, i)
      }
      { world: w, summary: "", }
    },
    collect_live_memories: (_, _) => [],
    observe_world: (_, _, _) => Err("unused"),
    can_arrive: (_, _) => Ok(()),
  }
  let mut clones = 0
  let game = @engine.TimelineEngine::start(rules)
  game.enable_acceleration(
    @engine.AccelerationOptions::new(
      fn(w) {
        clones += 1
        copy(w)
      },
      checkpoint_interval=8,
      max_checkpoints=8,
    ),
  )
  let saved = game.world_snapshot()
  clones = 0
  let start = now_ms()
  for i in 0..<actions {
    ignore(game.act(i).unwrap())
  }
  let elapsed = now_ms() - start
  let calls = clones
  let world = game.world_snapshot()
  if game.acceleration_stats().checkpoint_count != actions / 8 {
    abort("checkpoint count mismatch")
  }
  for i in 0..<cells {
    let expected = if dense {
      actions
    } else if i / page_size < actions && i % page_size < 16 {
      1
    } else {
      0
    }
    if read(world, i) != expected || read(saved, i) != 0 {
      abort("grid mismatch at \{i}")
    }
  }
  (elapsed, calls)
}

///|
fn measure(actions : Int32, dense : Bool) -> Unit {
  let flat = []
  let paged = []
  let mut calls = 0
  for round in 0..<9 {
    for mode in 0..<2 {
      let use_pages = (round + mode) % 2 == 0
      let (ms, clones) = if use_pages {
        sample(
          actions,
          dense,
          () => @engine.PagedArray::makei(cells, _ => 0, page_size~),
          w => w.copy(),
          (w, i) => w[i] += 1,
          (w, i) => w[i],
        )
      } else {
        sample(
          actions,
          dense,
          () => FixedArray::make(cells, 0),
          w => w.copy(),
          (w, i) => w[i] += 1,
          (w, i) => w[i],
        )
      }
      if calls != 0 && clones != calls {
        abort("clone count mismatch")
      }
      calls = clones
      if round >= 2 {
        (if use_pages { paged } else { flat }).push(ms)
      }
    }
  }
  flat.sort()
  paged.sort()
  let changed = if dense { cells } else { 16 }
  let flat_us = (1000.0 * flat[3] + 0.5).to_int()
  let paged_us = (1000.0 * paged[3] + 0.5).to_int()
  println(
    "actions=\{actions} edits/action=\{changed} clone calls=\{calls} flat=\{flat_us} us paged=\{paged_us} us",
  )
}

///|
fn main {
  println(
    "512x512 Int32 grid, 256 cells/page. Median of 7 runs after 2 warmups.",
  )
  measure(64, false)
  measure(8, true)
  measure_search()
}

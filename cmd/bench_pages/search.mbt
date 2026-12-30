///|
/// A shallow branching search can cost more to clone than to replay. Start
/// with a nonempty history so any unnecessary freeze on fork is measurable.
fn[W] search_sample(
  make : () -> W,
  copy : (W) -> W,
  add : (W, Int32) -> Unit,
  read : (W, Int32) -> Int32,
  interval : Int32?,
) -> (Double, Int32) {
  let t = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  let r : @engine.StoryRules[W, Int32, Unit, Unit, Unit] = {
    story_id: "bench.pages.search",
    rules_version: "1",
    origin: t,
    max_date: t.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: make,
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: fn(w, rec) {
      add(w, rec.payload * page_size)
      { world: w, summary: "", }
    },
    collect_live_memories: (_, _) => [],
    observe_world: (_, _, _) => Err("unused"),
    can_arrive: (_, _) => Ok(()),
  }
  let e = @engine.TimelineEngine::start(r)
  let mut clones = 0
  if interval is Some(k) {
    e.enable_acceleration(
      @engine.AccelerationOptions::new(
        fn(w) {
          clones += 1
          copy(w)
        },
        checkpoint_interval=k,
      ),
    )
  }
  for _ in 0..<32 {
    ignore(e.act(0).unwrap())
  }
  clones = 0
  let before = e.clock_status()
  let moves : Array[@engine.PlanStep[Int32]] = [Act(0), Act(1), Act(2), Act(3)]
  let start = now_ms()
  let result = e
    .search_plan(
      fn(clock, w) {
        let sum = read(w, 0) +
          read(w, page_size) +
          read(w, 2 * page_size) +
          read(w, 3 * page_size)
        guard! sum == clock.active_action_count
        if sum == 36 {
          Choices([])
        } else {
          Choices(moves)
        }
      },
      max_depth=4,
      max_steps=340,
    )
    .unwrap()
  let elapsed = now_ms() - start
  let calls = clones
  guard! result.status == Exhausted &&
    result.attempted == 340 &&
    result.rejected == 0
  guard! e.clock_status() == before && read(e.world_snapshot(), 0) == 32
  (elapsed, calls)
}

///|
fn measure_search() -> Unit {
  let size = 16384
  let names = [
    "flat replay", "flat interval=0", "flat interval=32", "paged interval=0", "paged interval=32",
  ]
  let timings : Array[Array[Double]] = Array::makei(names.length(), _ => [])
  let counts = Array::make(names.length(), -1)
  for round in 0..<9 {
    for i in 0..<names.length() {
      let k = (round + i) % names.length()
      let interval = if k == 0 {
        None
      } else if k % 2 == 0 {
        Some(32)
      } else {
        Some(0)
      }
      let (ms, calls) = if k < 3 {
        search_sample(
          () => FixedArray::make(size, 0),
          w => w.copy(),
          (w, i) => w[i] += 1,
          (w, i) => w[i],
          interval,
        )
      } else {
        search_sample(
          () => @engine.PagedArray::makei(size, _ => 0, page_size~),
          w => w.copy(),
          (w, i) => w[i] += 1,
          (w, i) => w[i],
          interval,
        )
      }
      guard! counts[k] == -1 || counts[k] == calls
      counts[k] = calls
      if round >= 2 {
        timings[k].push(ms)
      }
    }
  }
  println(
    "search: 16,384 cells, 32 initial actions, 340 attempted edges, 4 choices x 4 levels",
  )
  for i in 0..<names.length() {
    timings[i].sort()
    let us = (timings[i][3] * 1000.0 + 0.5).to_int()
    println("\{names[i]} median_us=\{us} world_clones=\{counts[i]}")
  }
}

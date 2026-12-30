///|
test "paged arrays handle empty, short, and uneven pages without padding" {
  let empty = @timeline_engine.PagedArray::makei(0, i => i)
  assert_eq(empty.copy().length(), 0)
  assert_eq(empty.get(0), None)
  for size in [1, 3, 4, 2147483647] {
    let a = @timeline_engine.PagedArray::makei(8, i => i, page_size=size)
    assert_eq(a.length(), 8)
    assert_eq(a.get(-1), None)
    assert_eq(a.get(8), None)
    assert_eq(a.get(7), Some(7))
    for i in 0..<8 {
      assert_eq(a[i], i)
    }
    a[7] = -1
    assert_eq(a.at(7), -1)
  }
}

///|
test "panic paged arrays reject a zero page size even when empty" {
  ignore(@timeline_engine.PagedArray::makei(0, i => i, page_size=0))
}

///|
test "panic paged arrays reject a negative length" {
  ignore(@timeline_engine.PagedArray::makei(-1, i => i))
}

///|
test "panic paged arrays reject writes beyond the last partial page" {
  let a = @timeline_engine.PagedArray::makei(5, i => i, page_size=3)
  a[5] = 10
}

///|
test "panic paged arrays reject negative indices" {
  let a = @timeline_engine.PagedArray::makei(5, i => i)
  ignore(a[-1])
}

///|
test "paged copies isolate repeated edits in both directions and across generations" {
  let a = @timeline_engine.PagedArray::makei(5, i => i, page_size=2)
  let b = a.copy()
  let c = a.copy()
  a[0] = 10
  b[1] = 11
  let d = b.copy()
  b[1] = 21
  d[0] = 30
  d[2] = 32
  c[2] = 42
  c[4] = 44
  a[4] = 14
  assert_eq(a.to_array(), [10, 1, 2, 3, 14])
  assert_eq(b.to_array(), [0, 21, 2, 3, 4])
  assert_eq(c.to_array(), [0, 1, 42, 3, 44])
  assert_eq(d.to_array(), [30, 11, 32, 3, 4])
}

///|
test "clone_item protects input and output aliases across detached pages" {
  let seed = [[1]]
  let a = @timeline_engine.PagedArray::makei(
    2,
    _ => seed,
    clone_item=Some(rows => rows.map(row => row.copy())),
  )
  seed[0][0] = 2
  let b = a.copy()
  let read = a[0]
  read[0][0] = 3
  assert_eq(a[0], [[1]])
  b[0] = read
  read[0].push(4)
  b.get(1).unwrap()[0].clear()
  assert_eq(a[0], [[1]])
  assert_eq(a[1], [[1]])
  assert_eq(b[0], [[3]])
  assert_eq(b[1], [[1]])
}

///|
#derive(Eq, Debug)
struct PagedWorld {
  cells : @timeline_engine.PagedArray[Array[Int32]]
  scores : Array[Int32]
}

///|
test "paged equality and debug use values regardless of page layout" {
  let empty = @timeline_engine.PagedArray::makei(0, i => i)
  assert_eq(empty, @timeline_engine.PagedArray::makei(0, i => i, page_size=1))
  assert_eq(empty.iter().next(), None)
  assert_eq(empty.to_array(), [])
  debug_inspect(empty, content="[]")
  let a = @timeline_engine.PagedArray::makei(5, i => i, page_size=2)
  assert_not_eq(a, empty)
  assert_not_eq(a, @timeline_engine.PagedArray::makei(4, i => i, page_size=2))
  for size in [1, 2, 3, 5, 2147483647] {
    let b = @timeline_engine.PagedArray::makei(5, i => i, page_size=size)
    assert_eq(a, b)
    assert_eq(repr(a), repr(b.to_array()))
    b[4] = 9
    assert_not_eq(a, b)
    assert_not_eq(b, a)
  }
  let world : PagedWorld = {
    cells: @timeline_engine.PagedArray::makei(
      2,
      i => [i],
      page_size=1,
      clone_item=Some(xs => xs.copy()),
    ),
    scores: [3],
  }
  debug_inspect(world, content="{ cells: [[0], [1]], scores: [3] }")
}

///|
test "paged iteration is lazy and stable across writes, exported items are isolated" {
  let mut clones = 0
  let a = @timeline_engine.PagedArray::makei(
    5,
    i => [i],
    page_size=2,
    clone_item=Some(fn(xs) {
      clones += 1
      xs.copy()
    }),
  )
  clones = 0
  let iter = a.iter()
  assert_eq(clones, 0)
  let first = iter.next().unwrap()
  assert_eq(clones, 1)
  first.clear()
  assert_eq(a[0], [0])
  a[1] = [10]
  a[4] = [40]
  let rest = iter.to_array()
  assert_eq(rest, [[1], [2], [3], [4]])
  rest[1].push(9)
  let exported = a.to_array()
  assert_eq(exported, [[0], [10], [2], [3], [40]])
  exported[0].clear()
  exported[1] = [1]
  exported.clear()
  let seen = []
  for xs in a {
    seen.push(xs[0])
    xs.clear()
    a[4] = [99]
  }
  assert_eq(seen, [0, 10, 2, 3, 40])
  assert_eq(a.to_array(), [[0], [10], [2], [3], [99]])
}

///|
struct PagedProbe {
  data : Array[Int32]
  compared : () -> Unit
}

///|
// Deliberately destructive probes catch accidental access to internal slots.
impl Eq for PagedProbe with fn equal(self, other) {
  (self.compared)()
  let same = self.data == other.data
  self.data.clear()
  other.data.clear()
  same
}

///|
impl Debug for PagedProbe with fn to_repr(self) {
  let value = self.data[0]
  self.data.clear()
  Repr(value)
}

///|
test "paged equality skips shared pages and protects items from Eq and Debug" {
  let mut calls = 0
  let make = fn(size) {
    @timeline_engine.PagedArray::makei(
      11,
      i => { data: [i], compared: () => calls += 1, },
      page_size=size,
      clone_item=Some(x => { ..x, data: x.data.copy(), }),
    )
  }
  let a = make(4)
  let b = a.copy()
  assert_eq(a, b)
  assert_eq(calls, 0)
  b[10] = a[10]
  assert_eq(a, b)
  assert_eq(calls, 3)
  calls = 0
  b[4] = a[0]
  assert_not_eq(a, b)
  assert_eq(calls, 1)
  calls = 0
  assert_eq(a, make(3))
  assert_eq(calls, 11)
  assert_eq(repr(a), repr(Array::makei(11, i => i)))
  for i in 0..<11 {
    assert_eq(a[i].data, [i])
    assert_eq(b[i].data, [if i == 4 { 0 } else { i }])
  }
}

///|
test "paged worlds isolate failed actions, snapshots, forks and checkpoint rewinds" {
  let origin = @timeline_engine.GameTime::parse("2026-07-01 08:00").unwrap()
  let rules : @timeline_engine.StoryRules[PagedWorld, Int32, Unit, Unit, Unit] = {
    story_id: "paged.world",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() {
      {
        cells: @timeline_engine.PagedArray::makei(
          513,
          _ => [0],
          clone_item=Some(x => x.copy()),
        ),
        scores: [],
      }
    },
    scheduled_events: _ => [],
    apply_event: fn(w, _) {
      w.cells[512] = [1]
      { world: w, summary: "closed", }
    },
    prepare_action: fn(w, _, a) {
      if a < 0 && w.cells[512][0] == 1 {
        Err("closed")
      } else {
        Ok({ duration_minutes: 1, committed_payload: a, })
      }
    },
    apply_action: fn(w, rec) {
      let cell = w.cells[0]
      cell[0] += rec.payload
      w.cells[0] = cell
      w.scores.push(rec.payload)
      { world: w, summary: "updated", }
    },
    collect_live_memories: (_, _) => [],
    observe_world: (_, _, _) => Err("unused"),
    can_arrive: (_, _) => Ok(()),
  }
  let static_events : Array[@timeline_engine.ScheduledEvent[Unit]] = [
    { id: "close", at: origin.try_add_minutes(2L).unwrap(), payload: (), },
  ]
  let a = @timeline_engine.TimelineEngine::start(
    rules,
    static_events~,
    minute_jumps=true,
  )
  a.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(
      w => { cells: w.cells.copy(), scores: w.scores.copy(), },
      checkpoint_interval=1,
    ),
  )
  ignore(a.act(10).unwrap())
  let before = a.world_snapshot()
  let b = a.fork().unwrap()
  // An event edits the working copy before the completion check rejects it.
  assert_true(a.act(-1) is Err(ActionRejected("closed")))
  assert_eq(a.world_snapshot().cells[512], [0])
  assert_eq(a.fired_events_snapshot(), [])
  ignore(a.act(2).unwrap())
  ignore(b.act(3).unwrap())
  let d = a.diff(b).unwrap()
  assert_eq(d.left_world.cells[0], [12])
  assert_eq(d.right_world.cells[0], [13])
  d.left_world.cells[0] = [100]
  d.right_world.scores.clear()
  assert_eq(before.cells[0], [10])
  before.cells[512] = [9]
  assert_eq(a.world_snapshot().cells[0], [12])
  assert_eq(a.world_snapshot().cells[512], [1])
  let rewind = a.jump_to_time(origin.try_add_minutes(1L).unwrap()).unwrap()
  assert_eq(rewind.invalidated_event_ids, ["close"])
  assert_eq(a.acceleration_stats().checkpoint_hits, 1)
  assert_eq(a.world_snapshot().cells[0], [10])
  assert_eq(a.world_snapshot().cells[512], [0])
  assert_eq(a.world_snapshot().scores, [10])
  assert_eq(b.world_snapshot().cells[0], [13])
  assert_eq(b.world_snapshot().scores, [10, 3])
  let restored = @timeline_engine.TimelineEngine::load(
    rules,
    a.save(),
    static_events~,
    minute_jumps=true,
  ).unwrap()
  assert_eq(a.act(4).unwrap(), restored.act(4).unwrap())
  assert_eq(a.view(), restored.view())
  assert_eq(a.world_snapshot().cells[512], [1])
}

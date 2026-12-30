///|
test "generated openings are reciprocal and connect every cell even without crossing the exit" {
  for size in 0..<3 {
    for seed in [1, 2130, 999999] {
      let maze = generate(size, seed, Key).unwrap()
      let n = maze.width * maze.height
      let w = maze.width
      let masks = maze.openings()
      assert_true(masks == generate(size, seed, Plain).unwrap().openings())
      assert_eq(masks.length(), n)
      assert_eq(masks[0], 6)
      assert_eq(masks[n - 1], 9)
      assert_eq(masks[maze.key_cell].popcnt(), 1)
      let seen = Array::make(n, false)
      let queue = [0]
      seen[0] = true
      let mut leaves = 0
      let mut links = 0
      for i = 0; i < queue.length(); i = i + 1 {
        let a = queue[i]
        if masks[a].popcnt() == 1 {
          leaves += 1
        }
        for d in 0..<4 {
          if (masks[a] & (1 << d)) == 0 {
            continue
          }
          links += 1
          let b = a + [-w, 1, w, -1][d]
          assert_true(b >= 0 && b < n)
          assert_true((b % w - a % w).abs() + (b / w - a / w).abs() == 1)
          assert_true((masks[b] & [4, 8, 1, 2][d]) != 0)
          if !seen[b] && b != n - 1 {
            seen[b] = true
            queue.push(b)
          }
        }
      }
      assert_eq(queue.length(), n - 1)
      assert_true(links > 2 * n && leaves > n / 10)
      masks[0] = 0
      assert_eq(maze.openings()[0], 6)
    }
  }
}

///|
test "plain wave visits cells once, keeps both exit approaches and exhausts the largest board" {
  let maze = generate(2, 2130, Plain).unwrap()
  let wave = maze.simulate()
  let n = maze.width * maze.height
  let seen = Array::make(n, false)
  seen[0] = true
  let exits = []
  let mut peak = 0
  while wave.summary().status == Running {
    let depth = wave.summary().depth + 1
    let layer = wave.step().unwrap()
    let live = wave.summary().live
    if live > peak {
      peak = live
    }
    for node in layer {
      assert_eq(node.depth, depth)
      assert_eq(
        node.clock.current_time,
        node.clock.origin.try_add_minutes(depth.to_int64()).unwrap(),
      )
      let parent = wave.node(node.parent.unwrap()).unwrap()
      assert_eq(parent.depth + 1, depth)
      assert_true(parent.world.previous != node.world.cell)
      if node.status is Merged(id) {
        let first = wave.node(id).unwrap()
        assert_true(id < node.id && first.depth <= depth)
        assert_eq(first.world.cell, node.world.cell)
      } else if node.world.cell == n - 1 {
        assert_eq(node.status, Terminal("exit"))
        exits.push(parent.world.cell)
      } else {
        assert_false(seen[node.world.cell])
        seen[node.world.cell] = true
      }
    }
  }
  let summary = wave.summary()
  assert_eq(summary.status, Exhausted)
  assert_eq(summary.rejected, 0)
  assert_eq(summary.nodes - summary.merged, n + 1)
  assert_true(summary.merged > 0 && peak >= 30)
  exits.sort()
  assert_eq(exits, [n - 1 - maze.width, n - 2])
  assert_true(wave.step().unwrap().is_empty())
}

///|
test "key pickup unlocks a second visit to the same cells and both routes replay" {
  let maze = generate(1, 2130, Key).unwrap()
  let engine = maze.engine()
  let wave = maze.simulate()
  let locked = []
  let wins = []
  let mut reversed = false
  while wave.summary().status == Running {
    for node in wave.step().unwrap() {
      let world = node.world
      if node.status is Merged(id) {
        assert_eq(world.has_key, wave.node(id).unwrap().world.has_key)
      }
      if world.cell != maze.edges.length() - 1 {
        let parent = wave.node(node.parent.unwrap()).unwrap()
        if parent.world.cell == maze.key_cell && !(node.status is Merged(_)) {
          let before = wave.node(parent.parent.unwrap()).unwrap()
          assert_eq(before.world.cell, world.cell)
          assert_true(!before.world.has_key && world.has_key)
          reversed = true
        }
        continue
      }
      let plan = wave.path(node.id).unwrap()
      let replay = engine.try_plan(plan).unwrap()
      assert_eq(replay.world_snapshot(), world)
      if world.has_key {
        assert_eq(node.status, Terminal("exit"))
        wins.push(node.depth)
      } else {
        assert_eq(node.status, Terminal("locked"))
        locked.push(node.depth)
      }
    }
  }
  assert_true(reversed)
  assert_eq(locked, [118, 144])
  assert_eq(wins, [158, 204])
  assert_eq(wave.summary().status, Exhausted)
  assert_eq(engine.active_action_count(), 0)
}

///|
test "strict timed gate closes by the engine event before arrivals at the same minute" {
  for
    (seed, deadline, expected) in [
      (2130, 0, ["exit", "late"]),
      (2130, 78, ["late", "late"]),
      (2130, 84, ["exit", "late"]),
      (2130, 85, ["exit", "exit"]),
      (4, 0, ["exit", "exit"]),
      (4, 72, ["late", "late"]),
    ] {
    let maze = generate(0, seed, Timed, deadline~).unwrap()
    let engine = maze.engine()
    let wave = maze.simulate()
    let outcomes = []
    while wave.summary().status == Running {
      for node in wave.step().unwrap() {
        if node.status is Terminal(label) && label != "dead" {
          outcomes.push(label)
          let replay = engine.try_plan(wave.path(node.id).unwrap()).unwrap()
          let events = replay.trace_events().unwrap()
          if node.depth >= maze.deadline {
            assert_true(node.world.closed)
            assert_eq(events.length(), 1)
            assert_eq(events[0].id, "gate.close")
            assert_eq(
              events[0].at,
              node.clock.origin
              .try_add_minutes(maze.deadline.to_int64())
              .unwrap(),
            )
          } else {
            assert_false(node.world.closed)
            assert_true(events.is_empty())
          }
        }
      }
    }
    assert_eq(outcomes, expected)
    assert_eq(wave.summary().status, Exhausted)
  }
}

///|
test "invalid settings and illegal movements never advance the engine" {
  assert_true(generate(-1, 1, Plain) is None)
  assert_true(generate(3, 1, Plain) is None)
  assert_true(generate(1, 0, Plain) is None)
  assert_true(generate(1, 1000000, Key) is None)
  assert_true(generate(1, 1, Timed, deadline=-1) is None)
  assert_true(generate(1, 1, Timed, deadline=30001) is None)
  let engine = generate(0, 1, Plain).unwrap().engine()
  let initial = engine.clock_status()
  for target in [-1, 0, 2, 40, 1025] {
    assert_true(engine.act(target) is Err(ActionRejected(_)))
  }
  assert_eq(engine.clock_status(), initial)
}

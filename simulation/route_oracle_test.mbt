///|
/// An eight-stage route offers a one-minute bypass or a slower stamp at
/// each stop. The graph reconverges at (stage, stamp count), but the trip
/// duration and path matter, so leave state_key unset. The goal is exactly
/// two stamps. Within each class, minimize elapsed minutes.
test "ranked stamp routes match direct enumeration across orders and histories" {
  // Independent oracle: a subset of stops has a unique binary surcharge.
  // Enumerating the 256 subsets by surcharge already gives time order.
  let expected : Array[(Bool, Int32)] = []
  for goal in [true, false] {
    for extra in 0..<256 {
      if (extra.popcnt() == 2) == goal {
        expected.push((goal, extra))
      }
    }
  }
  let rules = {
    ..toy_rules(),
    prepare_action: (_, _, duration) => {
      Ok({ duration_minutes: duration, committed_payload: duration, })
    },
    apply_action: (stamps, action) => {
      world: if action.payload == 1 {
        stamps
      } else {
        stamps + 1
      },
      summary: "",
    },
  }
  let source = @engine.TimelineEngine::start(rules)
  source.enable_acceleration(
    @engine.AccelerationOptions::new(w => w, max_checkpoints=0),
  )
  let initial = source.save()
  let costs = [2, 3, 5, 9, 17, 33, 65, 129]
  let elapsed = fn(c : @engine.ClockStatus) {
    c.current_time.to_epoch_minutes() - c.origin.to_epoch_minutes()
  }
  for order in [@simulation.ByDepth, ByTime] {
    for history in [@simulation.Full, PathsOnly, Every(2)] {
      let sim = @simulation.start(
        source,
        fn(c, _) {
          let stage = c.active_action_count
          if stage == costs.length() {
            Terminal("arrived")
          } else {
            Options([Act(costs[stage]), Act(1)])
          }
        },
        order~,
        history~,
        max_depth=8,
        max_steps=510,
        ranking=Some({
          limit: 32, // 28 goals and four fallbacks
          objective: Minimize,
          score: n => {
            if n.world == 2 {
              Goal(elapsed(n.clock))
            } else {
              Fallback(elapsed(n.clock))
            }
          },
        }),
      ).unwrap()
      // Also cover a paused simulation with a slower move still in flight.
      if history == Every(2) {
        ignore(sim.step().unwrap())
      }
      let stats = sim.run().unwrap()
      assert_eq(stats.status, Exhausted)
      assert_eq((stats.nodes, stats.terminals, stats.merged), (511, 256, 0))
      let retained = match history {
        Full => 511
        PathsOnly => 1
        Every(_) => 85 // expanded parents at depths 0, 2, 4 and 6
      }
      assert_eq(sim.retained_worlds(), retained)
      for i, id in sim.terminal_ids() {
        let n = sim.try_node(id).unwrap().unwrap()
        let minutes = elapsed(n.clock).to_int()
        assert_eq(n.world, (minutes - 8).popcnt())
        if order == ByTime {
          assert_eq(minutes, 8 + i)
        } else {
          // Depth order takes stamp first, with stop 0 the high bit.
          let mut arrival = 8
          for j, cost in costs {
            if (i & (128 >> j)) == 0 {
              arrival += cost - 1
            }
          }
          assert_eq(minutes, arrival)
        }
      }
      let ranked = sim.ranked()
      assert_eq(ranked.length(), 32)
      assert_eq(sim.best(), Some(ranked[0]))
      for i, plan in ranked {
        let (goal, extra) = expected[i]
        assert_true(plan.complete)
        assert_eq((plan.goal, plan.score), (goal, (8 + extra).to_int64()))
        let path = Array::makei(8, j => @engine.Act(1 + (extra & (1 << j))))
        assert_eq(plan.steps, path)
        let trial = source.try_plan(plan.steps).unwrap()
        let node = sim.try_node(plan.id).unwrap().unwrap()
        assert_eq(node.clock, trial.clock_status())
        assert_eq(node.world, trial.world_snapshot())
      }
      assert_eq(sim.run(), Ok(stats))
      assert_eq(source.save(), initial)
    }
  }
}

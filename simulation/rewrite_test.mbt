///|
fn rewrite_sum_rules() -> @engine.StoryRules[Int32, Int32, Int32, Int32, Unit] {
  {
    ..toy_rules(),
    apply_action: (w, rec) => { world: w + rec.payload, summary: "", },
  }
}

///|
/// The last two edits together reach the goal. One earlier edit is better.
/// Stopping immediately after the first success must not claim optimality.
test "rewrite reports the incumbent at budget and improves it with more work" {
  let source = @engine.TimelineEngine::start(rewrite_sum_rules())
  let solve = fn(steps : Int32, locked : Array[Int32]) {
    @simulation.minimum_rewrite(
      source,
      [Act(Do(0)), Act(Do(0)), Act(Do(0))],
      fn(i, _, _) { if i == 0 { [Act(Do(2))] } else { [Act(Do(1))] } },
      (_, k) => k.world == 2,
      max_steps=steps,
      protected_slots=locked,
    ).unwrap()
  }
  let stopped = solve(6, [])
  assert_false(stopped.complete)
  assert_eq(stopped.best, None)
  let partial = solve(7, [])
  assert_false(partial.complete)
  assert_eq(partial.attempted, 7)
  assert_eq(partial.best.unwrap().changed, [1, 2])
  let two = @simulation.try_informed(source, partial.best.unwrap().steps).unwrap()
  assert_eq(two.world_snapshot(), 2)
  let full = solve(10, [])
  assert_true(full.complete)
  assert_eq(full.attempted, 10)
  assert_eq(full.best.unwrap().changed, [0])
  assert_eq(full.best.unwrap().steps, [Act(Do(2)), Act(Do(0)), Act(Do(0))])
  let locked = solve(7, [0, 0, -1, 3])
  assert_true(locked.complete)
  assert_eq(locked.best, partial.best)
  let impossible = solve(10, [0, 1])
  assert_true(impossible.complete)
  assert_eq(impossible.best, None)
}

///|
/// Independent enumeration of all subsets. The first slot is the high bit:
/// among equal popcounts a smaller mask retains a longer original prefix
/// and uses the host's order to break any remaining ties.
test "minimum rewrite matches exhaustive subset costs, protected slots and deterministic ties" {
  let source = @engine.TimelineEngine::start(rewrite_sum_rules())
  source.enable_acceleration(@engine.AccelerationOptions::new(w => w))
  let weights = [7, 4, 1, 2, 2, 5, 1]
  let n = weights.length()
  let original : Array[@engine.PlanStep[@simulation.Move[Int32, Unit]]] = Array::make(
    n,
    Act(Do(0)),
  )
  for target in 0..<24 {
    let mut expected : Array[Int32]? = None
    for mask in 0..<(1 << n) {
      if (mask & (1 << (n - 1 - 2))) != 0 {
        continue
      }
      let mut sum = 0
      let changed = []
      for i, weight in weights {
        if (mask & (1 << (n - 1 - i))) != 0 {
          sum += weight
          changed.push(i)
        }
      }
      if sum == target &&
        !(expected is Some(previous) && previous.length() <= changed.length()) {
        expected = Some(changed)
      }
    }
    let result = @simulation.minimum_rewrite(
      source,
      original,
      fn(i, _, _) {
        guard i != 2 else { abort("protected slot offered") }
        [Act(Do(0)), Act(Do(weights[i]))]
      },
      (_, k) => k.world == target,
      protected_slots=[2],
      max_steps=255,
    ).unwrap()
    assert_true(result.complete)
    assert_eq(result.best.map(plan => plan.changed), expected)
    if result.best is Some(plan) {
      let trial = @simulation.try_informed(source, plan.steps).unwrap()
      assert_eq(trial.world_snapshot(), target)
      assert_eq(trial.active_action_count(), n)
      for i, step in plan.steps {
        assert_eq(step != original[i], plan.changed.contains(i))
      }
    }
  }
  // Two different replacements at the last slot both work. Once this
  // branch wins, all other one-edit solutions have already lost the tie.
  let tie = @simulation.minimum_rewrite(
    source,
    original,
    (_, _, _) => [Act(Do(0)), Act(Do(4)), Act(Do(3))],
    (_, k) => k.world >= 3,
    max_steps=n + 1,
  ).unwrap()
  assert_true(tie.complete)
  assert_eq(tie.best.unwrap().changed, [n - 1])
  assert_eq(tie.best.unwrap().steps[n - 1], Act(Do(4)))
}

///|
test "rewrite from a rewound session uses memories, carries and single-replay epochs" {
  let rules = clue_rules()
  let t = rules.origin
  for accelerated in [false, true] {
    let source = @engine.TimelineEngine::start(rules, minute_jumps=true)
    if accelerated {
      source.enable_acceleration(@engine.AccelerationOptions::new(w => w))
    }
    ignore(source.act(42).unwrap())
    ignore(source.jump_to_time(t).unwrap())
    ignore(source.advance_seconds(45).unwrap())
    let saved = source.save()
    let clock = source.clock_status()
    let stats = source.acceleration_stats()
    let report = source.last_step_report()
    let result = @simulation.minimum_rewrite(
      source,
      [
        Act(Observe(0)),
        WaitSeconds(20),
        JumpToTime(t),
        Act(Do(2)),
        JumpToTime(t),
        WaitSeconds(17),
      ],
      fn(i, c, k) {
        match (i, c.history_epoch, k.memories) {
          (0, 0, [42]) => [Act(Observe(-1)), Act(Observe(1))]
          (3, 1, [42, 1]) => [Act(Do(7))]
          (5, 2, _) => [WaitSeconds(10)]
          _ => []
        }
      },
      fn(c, k) {
        c.history_epoch == 2 &&
        c.jumps_used == 3 &&
        c.carry_seconds == 17 &&
        k.world == 0 &&
        k.memories == [42, 1, 7]
      },
      max_steps=100,
    ).unwrap()
    assert_true(result.complete)
    assert_eq(result.rejected, 1)
    assert_eq(result.last_rejection, Some(ActionRejected("sealed")))
    let plan = result.best.unwrap()
    assert_eq(plan.changed, [0, 3])
    let replay = @simulation.try_informed(source, plan.steps).unwrap()
    assert_eq(replay.world_snapshot(), 0)
    assert_eq(replay.memories_snapshot(), [42, 1, 7])
    assert_eq(replay.clock_status().history_epoch, 2)
    assert_eq(source.save(), saved)
    assert_eq(source.clock_status(), clock)
    assert_eq(source.acceleration_stats(), stats)
    assert_eq(source.last_step_report(), report)
  }
}

///|
test "rewrite distinguishes an empty success, truncation, ordinary rejections and a fatal error" {
  let rules = toy_rules()
  let event : @engine.ScheduledEvent[Int32] = {
    id: "double",
    at: rules.origin.try_add_minutes(3L).unwrap(),
    payload: 1,
  }
  let source = @engine.TimelineEngine::start({
    ..rules,
    scheduled_events: w => if w == 9 { [event, event] } else { [] },
  })
  let empty = @simulation.minimum_rewrite(
    source,
    [],
    (_, _, _) => [],
    (_, k) => k.world == 0,
    max_steps=0,
  ).unwrap()
  assert_true(empty.complete)
  assert_eq(empty.attempted, 0)
  assert_eq(empty.best.unwrap().changed, [])
  assert_eq(empty.best.unwrap().steps, [])
  let run = fn(budget : Int32) {
    @simulation.minimum_rewrite(
      source,
      [Act(Do(-1))],
      (_, _, _) => [WaitSeconds(-1), Act(Do(9)), Act(Do(1))],
      (_, _) => true,
      max_steps=budget,
    )
  }
  let start = run(-1).unwrap()
  assert_false(start.complete)
  assert_eq(start.attempted, 0)
  let cut = run(2).unwrap()
  assert_false(cut.complete)
  assert_eq((cut.attempted, cut.rejected), (2, 2))
  assert_eq(cut.last_rejection, Some(NegativeDuration))
  assert_eq(cut.best, None)
  assert_true(run(3) is Err(EventIdConflict(_)))
  let fixed = @simulation.minimum_rewrite(
    source,
    [Act(Do(-1))],
    (_, _, _) => [Act(Do(1))],
    (_, k) => k.world == 1,
    max_steps=2,
  ).unwrap()
  assert_true(fixed.complete)
  assert_eq(fixed.best.unwrap().changed, [0])
  assert_eq(fixed.last_rejection, Some(ActionRejected("blocked")))
  assert_eq(source.active_action_count(), 0)
}

///|
test "rewrite isolates mutable operations, callback snapshots, proposals and replay witnesses" {
  let origin = toy_rules().origin
  let rules : @engine.StoryRules[
    Array[Int32],
    Array[Int32],
    Unit,
    Array[Int32],
    Array[Int32],
  ] = {
    story_id: "sim.mutable.rewrite",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => [],
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: (w, rec) => {
      w.push(rec.payload[0])
      { world: w, summary: "", }
    },
    collect_live_memories: (_, rec) => [rec.payload],
    observe_world: (_, _, input) => {
      let memory = input.copy()
      input.clear()
      Ok({ summary: "", fact_id: "seen", memories: [memory], })
    },
    can_arrive: (_, _) => Ok(()),
  }
  let clone = fn(xs : Array[Int32]) { xs.copy() }
  let source = @engine.TimelineEngine::start(
    rules,
    clone_action=Some(clone),
    clone_memory=Some(clone),
  )
  source.enable_acceleration(@engine.AccelerationOptions::new(clone))
  ignore(source.act([42]).unwrap())
  let old = [1]
  let clue = [2]
  let new_action = [3]
  let new_clue = [4]
  let result = @simulation.minimum_rewrite(
    source,
    [Act(Do(old)), Act(Observe(clue)), Act(Do(old))],
    fn(i, _, k) {
      k.world.clear()
      k.memories[0].clear()
      k.memories.clear()
      if i == 0 {
        [Act(Do(new_action))]
      } else {
        // Simulate the host reusing storage from an earlier proposal.
        new_action[0] = 99
        if i == 1 {
          [Act(Observe(new_clue))]
        } else {
          []
        }
      }
    },
    (_, k) => k.world == [42, 3, 1] && k.memories == [[42], [3], [4], [1]],
    max_steps=40,
    clone_action=Some(clone),
    clone_observation=Some(clone),
  ).unwrap()
  assert_true(result.complete)
  let plan = result.best.unwrap()
  assert_eq(plan.changed, [0, 1])
  assert_eq(clue, [2])
  assert_eq(new_clue, [4])
  old.clear()
  new_clue.clear()
  let trial = @simulation.try_informed(
    source,
    plan.steps,
    clone_observation=Some(clone),
  ).unwrap()
  assert_eq(trial.memories_snapshot(), [[42], [3], [4], [1]])
  assert_eq(plan.steps, [Act(Do([3])), Act(Observe([4])), Act(Do([1]))])
  assert_eq(source.world_snapshot(), [42])
  assert_eq(source.memories_snapshot(), [[42]])
}

///|
test "rewrite uses an iterative stack and checks the goal only at the end of a long transcript" {
  let n = 12000
  let source = @engine.TimelineEngine::start(toy_rules())
  source.enable_acceleration(@engine.AccelerationOptions::new(w => w))
  let mut calls = 0
  let result = @simulation.minimum_rewrite(
    source,
    Array::make(n, WaitSeconds(1)),
    (_, _, _) => [],
    fn(_, _) {
      calls += 1
      true
    },
    max_steps=n,
  ).unwrap()
  assert_eq(calls, 1)
  assert_true(result.complete)
  assert_eq(result.attempted, n)
  assert_eq(result.best.unwrap().steps.length(), n)
  assert_eq(result.best.unwrap().changed, [])
}

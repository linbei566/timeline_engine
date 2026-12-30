///|
fn mutable_hook_rules() -> @engine.StoryRules[
  Array[Int32],
  Array[Int32],
  Unit,
  Array[Int32],
  Array[Int32],
] {
  let origin = toy_rules().origin
  {
    story_id: "sim.clone.hooks",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => [10],
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: (w, r) => { world: [w[0] + r.payload[0]], summary: "", },
    collect_live_memories: (_, r) => [[r.payload[0] + 1]],
    observe_world: (_, _, o) => {
      Ok({ fact_id: "read", summary: "", memories: [[o[0] + 1]], })
    },
    can_arrive: (_, _) => Ok(()),
  }
}

///|
test "informed checks isolate mutable snapshots before and after restoring a StepLimit cut" {
  let rules = mutable_hook_rules()
  let copy = fn(xs : Array[Int32]) { xs.copy() }
  let hooks = @simulation.CloneHooks::new(
    world=copy,
    action=copy,
    memory=copy,
    observation=copy,
  )
  let source = @engine.TimelineEngine::start(
    rules,
    clone_action=hooks.action,
    clone_memory=hooks.memory,
  )
  let decide = fn(
    c : @engine.ClockStatus,
    _ : @simulation.Knowledge[Array[Int32], Array[Int32]],
  ) -> @simulation.Decision[@simulation.Move[Array[Int32], Array[Int32]]] {
    if c.memory_count == 0 {
      Options([Act(Do([20]))])
    } else {
      Options([Act(Observe([40]))])
    }
  }
  let intact = fn(
    n : @simulation.Node[
      @simulation.Knowledge[Array[Int32], Array[Int32]],
      @simulation.Move[Array[Int32], Array[Int32]],
    ],
  ) {
    match (n.id, n.world.world, n.world.memories, n.step) {
      (0, [10], [], None)
      | (1, [30], [[21]], Some(Act(Do([20]))))
      | (2, [30], [[21], [41]], Some(Act(Observe([40])))) => true
      _ => false
    }
  }
  for history in [@simulation.Full, PathsOnly] {
    let sim = @simulation.start_informed(
      source,
      decide,
      max_depth=3,
      max_steps=2,
      history~,
      clones=hooks,
    ).unwrap()
    assert_eq(sim.run().unwrap().status, StepLimit)
    let saved = sim.checkpoint("hooks").unwrap()
    let restored = @simulation.resume_informed(
      saved,
      data => {
        @engine.TimelineEngine::load(
          rules,
          data,
          clone_action=hooks.action,
          clone_memory=hooks.memory,
        )
      },
      decide,
      profile="hooks",
      clones=hooks,
    ).unwrap()
    for current in [sim, restored] {
      let inspected = []
      let report = current
        .verify([], checks=[
          Invariant("mutate snapshot", n => {
            inspected.push(n.id)
            n.world.world[0] = -1
            for memory in n.world.memories {
              memory[0] = -2
            }
            n.world.memories.clear()
            match n.step {
              Some(Act(Do(a))) => a[0] = -3
              Some(Act(Observe(o))) => o[0] = -4
              _ => ()
            }
            true
          }),
          Invariant("independent snapshot", intact),
        ])
        .unwrap()
      assert_eq(inspected, [0, 1, 2])
      assert_eq(report.summary.status, StepLimit)
      assert_eq(report.cuts, [2])
      assert_eq(report.violations, [])
      for id in 0..<3 {
        assert_true(intact(current.node(id).unwrap()))
      }
      assert_eq(current.path(2), Some([Act(Do([20])), Act(Observe([40]))]))
    }
  }
}

///|
test "ordinary search reuses world and action hooks for captured choices and resumed nodes" {
  let rules = mutable_hook_rules()
  let copy = fn(xs : Array[Int32]) { xs.copy() }
  let hooks = @simulation.CloneHooks::new(world=copy, action=copy)
  let source = @engine.TimelineEngine::start(
    rules,
    clone_action=hooks.action,
    clone_memory=Some(copy),
  )
  let action = [20]
  let decide = fn(
    _ : @engine.ClockStatus,
    w : Array[Int32],
  ) -> @simulation.Decision[Array[Int32]] {
    if w[0] == 10 {
      Options([Act(action)])
    } else {
      Terminal("done")
    }
  }
  let sim = @simulation.start(
    source,
    decide,
    max_depth=1,
    max_steps=1,
    clones=hooks,
  ).unwrap()
  action[0] = -1
  let saved = sim.checkpoint("ordinary").unwrap()
  let restored = @simulation.resume_search(
    saved,
    data => {
      @engine.TimelineEngine::load(
        rules,
        data,
        clone_action=hooks.action,
        clone_memory=Some(copy),
      )
    },
    decide,
    profile="ordinary",
    clones=hooks,
  ).unwrap()
  if saved.frontier[0].moves[0] is Act(a) {
    a[0] = -2
  }
  for current in [sim, restored] {
    let node = current.step().unwrap()[0]
    node.world.clear()
    if node.step is Some(Act(a)) {
      a[0] = -2
    }
    assert_eq(current.node(1).unwrap().world, [30])
    assert_eq(current.path(1), Some([Act([20])]))
  }
}

///|
test "external decoders can build Knowledge without JSON or an engine" {
  let entries = ["map"]
  let k = @simulation.Knowledge::new(10, entries)
  entries.clear()
  assert_eq(k.world, 10)
  assert_eq(k.memories, ["map"])
  let copy = fn(xs : Array[Int32]) { xs.copy() }
  let world = [11]
  let facts = [[12]]
  let view = @simulation.Knowledge::new(
    world,
    facts,
    clone_world=Some(copy),
    clone_memory=Some(copy),
  )
  world.clear()
  facts[0][0] = 99
  assert_eq(view.world, [11])
  assert_eq(view.memories, [[12]])
}

///|
test "rewrite and witness replay share the policy, individual overrides affect only one field" {
  let rules = {
    ..mutable_hook_rules(),
    observe_world: fn(_, _, o) {
      let fact = o.copy()
      o.clear()
      Ok({ fact_id: "clue", summary: "", memories: [fact], })
    },
  }
  let copy = fn(xs : Array[Int32]) { xs.copy() }
  let hooks = @simulation.CloneHooks::new(
    action=copy,
    observation=copy,
    memory=copy,
  )
  let source = @engine.TimelineEngine::start(
    rules,
    clone_action=hooks.action,
    clone_memory=hooks.memory,
  )
  let action = [1]
  let clue = [2]
  let mut overridden = 0
  let result = @simulation.minimum_rewrite(
    source,
    [Act(Do(action)), Act(Observe(clue))],
    (_, _, _) => [],
    (_, k) => k.world == [11] && k.memories == [[2]],
    max_steps=2,
    clones=hooks,
    clone_action=Some(fn(a) {
      overridden += 1
      a.copy()
    }),
  ).unwrap()
  assert_true(overridden > 0)
  assert_eq(clue, [2])
  let steps = result.best.unwrap().steps
  action.clear()
  clue.clear()
  let replay = @simulation.try_informed(source, steps, clones=hooks).unwrap()
  assert_eq(replay.world_snapshot(), [11])
  assert_eq(replay.memories_snapshot(), [[2]])
  assert_eq(steps, [Act(Do([1])), Act(Observe([2]))])
}

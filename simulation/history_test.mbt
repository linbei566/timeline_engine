///|
/// Count live memory collections (one per successful action). This distinguishes a replay
/// of the selected suffix from a full-path rerun or a hidden world cache.
test "history policy bounds replay length and keeps the original starting state" {
  let mut attempts = 0
  let mut decisions = 0
  let rules = {
    ..toy_rules(),
    collect_live_memories: fn(_, _) {
      attempts += 1
      []
    },
    apply_action: (w, rec) => { world: w + rec.payload, summary: "", },
  }
  for
    (history, retained, replay) in [
      (@simulation.Full, 65, 0),
      (PathsOnly, 1, 61),
      (Every(0), 1, 61),
      (Every(-3), 1, 61),
      (Every(8), 8, 5),
      (Every(1), 64, 0),
    ] {
    let source = @engine.TimelineEngine::start(rules)
    source.enable_acceleration(@engine.AccelerationOptions::new(w => w))
    ignore(source.act(100).unwrap())
    let sim = @simulation.start(
      source,
      fn(_, w) {
        decisions += 1
        if w == 164 {
          Terminal("done")
        } else {
          Options([Act(1)])
        }
      },
      history~,
      max_steps=64,
      max_depth=64,
    ).unwrap()
    assert_eq(sim.retained_worlds(), 1)
    assert_eq(sim.node(0).unwrap().world, 100)
    ignore(source.act(777).unwrap())
    assert_eq(sim.step().unwrap()[0].world, 101)
    let result = sim.run().unwrap()
    assert_eq(result.status, Exhausted)
    assert_eq(sim.run(), Ok(result))
    assert_eq(sim.step(), Ok([]))
    assert_eq(sim.retained_worlds(), retained)
    let before = decisions
    attempts = 0
    assert_eq(sim.try_node(65), Ok(None))
    assert_eq(sim.node(-1), None)
    assert_eq(sim.path(64).unwrap().length(), 64)
    assert_eq(sim.node(0).unwrap().world, 100)
    assert_eq(attempts, 0)
    assert_eq(sim.node(61).unwrap().world, 161)
    assert_eq(attempts, replay)
    assert_eq(sim.try_node(64).unwrap().unwrap().world, 164)
    assert_eq(sim.retained_worlds(), retained)
    assert_eq(sim.summary(), result)
    assert_eq(decisions, before)
    assert_eq(source.world_snapshot(), 877)
  }
}

///|
test "compact history handles terminal roots, partial frontiers and merged witnesses" {
  let source = @engine.TimelineEngine::start(toy_rules())
  for history in [@simulation.PathsOnly, Every(1)] {
    let leaf = @simulation.start(
      source,
      (_, _) => Terminal("root"),
      history~,
      max_depth=0,
      max_steps=0,
    ).unwrap()
    assert_eq(leaf.run().unwrap().status, Exhausted)
    assert_eq(leaf.node(0).unwrap().world, 0)
    assert_eq(leaf.retained_worlds(), 1)
    let sim = @simulation.start(
      source,
      (_, w) => {
        if w == 0 {
          Options([Act(1), Act(11), Act(2)])
        } else {
          Options([Act(w + 2), Act(w + 3)])
        }
      },
      state_key=Some((_, w) => (w % 10).to_string()),
      history~,
      max_depth=4,
      max_steps=4,
    ).unwrap()
    assert_eq(sim.run().unwrap().status, StepLimit)
    assert_eq(sim.node(1).unwrap().status, Cut)
    assert_eq(sim.node(2).unwrap().status, Merged(1))
    assert_eq(sim.node(2).unwrap().world, 11)
    assert_eq(sim.node(3).unwrap().status, Cut)
    assert_eq(sim.node(4).unwrap().status, Cut)
    assert_eq(sim.node(4).unwrap().world, 3)
  }
}

///|
test "a failed run leaves already admitted nodes replayable and drops in-flight branches" {
  let base = toy_rules()
  let event : @engine.ScheduledEvent[Int32] = {
    id: "collision",
    at: base.origin.try_add_minutes(5L).unwrap(),
    payload: 1,
  }
  let rules = {
    ..base,
    scheduled_events: w => if w == 9 { [event, event] } else { [] },
  }
  let source = @engine.TimelineEngine::start(rules)
  for order in [@simulation.ByDepth, ByTime] {
    let sim = @simulation.start(
      source,
      (_, w) => {
        if w == 0 {
          Options([Act(1), WaitMinutes(7)])
        } else {
          Options([Act(9)])
        }
      },
      order~,
      history=Every(1),
      max_depth=3,
      max_steps=12,
    ).unwrap()
    let err = sim.run()
    assert_true(err is Err(EventIdConflict(_)))
    assert_eq(sim.run(), err)
    assert_true(sim.step() is Err(EventIdConflict(_)))
    assert_eq(sim.summary().status, Failed)
    assert_eq(sim.summary().live, 0)
    assert_eq(sim.in_flight(), 0)
    assert_eq(sim.node(1).unwrap().world, 1)
    assert_eq(sim.node(1).unwrap().status, Cut)
  }
}

///|
/// Intentionally change the rules after the search to exercise try_node's
/// diagnostic path. Normal callers keep the callbacks stationary.
test "inspection errors never invalidate a completed search" {
  let mut allow = true
  let source = @engine.TimelineEngine::start({
    ..toy_rules(),
    prepare_action: (_, _, a) => {
      if allow {
        Ok({ duration_minutes: 1, committed_payload: a, })
      } else {
        Err("changed")
      }
    },
  })
  let sim = @simulation.start(
    source,
    (_, w) => if w == 0 { Options([Act(3)]) } else { Terminal("end") },
    history=PathsOnly,
    max_depth=1,
    max_steps=1,
  ).unwrap()
  let summary = sim.run().unwrap()
  allow = false
  assert_eq(sim.try_node(1), Err(ActionRejected("changed")))
  assert_eq(sim.node(1), None)
  assert_eq(sim.summary(), summary)
  assert_eq(sim.path(1), Some([Act(3)]))
  allow = true
  assert_eq(sim.node(1).unwrap().world, 3)
}

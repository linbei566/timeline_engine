///|
fn toy_rules() -> @engine.StoryRules[Int32, Int32, Int32, Int32, Unit] {
  let origin = @engine.GameTime::new(2026, 7, 1, 8, 0).unwrap()
  {
    story_id: "sim.test",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(7).unwrap(),
    max_jumps: Some(3),
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, ev) { { world: w + ev.payload, summary: ev.id, } },
    prepare_action: fn(_, _, a) {
      if a < 0 {
        Err("blocked")
      } else {
        Ok({ duration_minutes: 1, committed_payload: a, })
      }
    },
    apply_action: fn(_, record) { { world: record.payload, summary: "enter", } },
    collect_live_memories: fn(_, record) { [record.payload] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
test "a 6000-step corridor keeps a single pending engine and an iterative witness" {
  let source = @engine.TimelineEngine::start(
    toy_rules(),
    memory_key=Some(fn(i) { i.to_string() }),
  )
  source.enable_acceleration(
    @engine.AccelerationOptions::new(fn(w) { w }, max_checkpoints=0),
  )
  let s = @simulation.start(
    source,
    fn(_, i) {
      if i == 6000 {
        Terminal("exit")
      } else {
        Options([Act(i + 1)])
      }
    },
    max_depth=6000,
    max_steps=6000,
    state_key=Some(fn(_, i) { i.to_string() }),
  ).unwrap()
  for i in 0..<6000 {
    assert_eq(s.summary().live, 1)
    let layer = s.step().unwrap()
    assert_eq(layer.length(), 1)
    assert_eq(layer[0].parent, Some(i))
  }
  assert_eq(s.summary().status, Exhausted)
  assert_eq(s.summary().nodes, 6001)
  let steps = s.path(6000).unwrap()
  assert_eq(steps.length(), 6000)
  assert_eq(steps[0], Act(1))
  assert_eq(steps[5999], Act(6000))
  assert_eq(source.active_action_count(), 0)
}

///|
test "layer order, global key, exact witnesses, distinct key inventory and terminal outcomes" {
  let source = @engine.TimelineEngine::start(toy_rules())
  source.enable_acceleration(@engine.AccelerationOptions::new(fn(w) { w }))
  // Rooms 1 and 11 represent the same position without/with a key.
  let decide = fn(
    _ : @engine.ClockStatus,
    w : Int32,
  ) -> @simulation.Decision[Int32] {
    match w {
      0 => Options([Act(-1), Act(1), Act(2), Act(3)])
      1 => Options([Act(0), Act(4)])
      2 => Options([Act(4), Act(5)])
      3 => Options([])
      4 => Options([Act(11), Act(5)])
      5 => Terminal("lost")
      11 => Options([Act(6)])
      _ => Terminal("exit")
    }
  }
  let s = @simulation.start(
    source,
    decide,
    max_depth=4,
    max_steps=11,
    state_key=Some(fn(_, w) { w.to_string() }),
  ).unwrap()
  assert_eq(s.frontier_ids(), [0])
  assert_eq(s.path(0), Some([]))
  assert_eq(s.node(-1), None)
  assert_eq(s.path(1), None)
  let layer = s.step().unwrap()
  assert_eq(layer.map(n => n.world), [1, 2, 3])
  assert_eq(s.node(0).unwrap().status, Expanded)
  assert_eq(s.node(3).unwrap().status, Terminal("dead-end"))
  assert_eq(s.frontier_ids(), [1, 2])
  assert_eq(s.summary().depth, 1)
  assert_eq(s.summary().rejected, 1)
  assert_eq(s.summary().last_rejection, Some(ActionRejected("blocked")))
  layer.clear()
  s.frontier_ids().clear()
  s.terminal_ids().clear()
  assert_eq(s.summary().live, 2)
  let second = s.step().unwrap()
  assert_eq(second.map(n => n.parent), [Some(1), Some(1), Some(2), Some(2)])
  assert_eq(second.map(n => n.status), [
    Merged(0),
    Live,
    Merged(5),
    Terminal("lost"),
  ])
  assert_eq(s.path(6), Some([Act(2), Act(4)]))
  assert_eq(s.path(5), Some([Act(1), Act(4)]))
  assert_eq(s.step().unwrap().map(n => n.status), [Live, Merged(7)])
  let last = s.step().unwrap()
  assert_eq(last.map(n => n.status), [Terminal("exit")])
  assert_eq(s.path(10), Some([Act(1), Act(4), Act(11), Act(6)]))
  assert_eq(s.terminal_ids(), [3, 7, 10])
  let result = s.summary()
  assert_eq(
    (result.depth, result.attempted, result.nodes, result.merged),
    (4, 11, 11, 3),
  )
  assert_eq((result.status, result.live, result.terminals), (Exhausted, 0, 3))
  assert_eq(s.step(), Ok([]))
  assert_eq(s.summary(), result)
}

///|
test "every discovered clock and world matches a single isolated replay, including two rewinds" {
  for history in [@simulation.Full, PathsOnly, Every(2), Every(1)] {
    check_rewinds(history)
  }
}

///|
fn check_rewinds(history : @simulation.History) -> Unit raise {
  let rules = toy_rules()
  let t = rules.origin
  let at = fn(i : Int64) { t.try_add_minutes(i).unwrap() }
  for accelerated in [true, false] {
    let source = @engine.TimelineEngine::start(rules, minute_jumps=true, static_events=[
      { id: "tick", at: at(2L), payload: 100, },
    ])
    if accelerated {
      source.enable_acceleration(
        @engine.AccelerationOptions::new(fn(w) { w }, checkpoint_interval=1),
      )
    }
    ignore(source.act(10).unwrap())
    ignore(source.jump_to_time(at(3L)).unwrap())
    ignore(source.advance_seconds(47).unwrap())
    let saved = source.save()
    let before = source.clock_status()
    let report = source.last_step_report()
    let stats = source.acceleration_stats()
    let s = @simulation.start(
      source,
      fn(c, _) {
        match c.jumps_used {
          1 =>
            if c.carry_seconds == 47 {
              Options([WaitSeconds(15)])
            } else {
              Options([JumpToTime(t)])
            }
          2 =>
            if c.current_time == t {
              Options([Act(11), Act(10)])
            } else {
              Options([JumpToTime(t)])
            }
          _ =>
            if c.current_time == t {
              Options([JumpToTime(at(1L)), WaitMinutes(1)])
            } else {
              Terminal("complete")
            }
        }
      },
      history~,
      max_depth=5,
      max_steps=10,
    ).unwrap()
    assert_eq(s.node(0).unwrap().world, 110)
    while s.summary().status == Running {
      for n in s.step().unwrap() {
        let replay = source.try_plan(s.path(n.id).unwrap()).unwrap()
        assert_eq(n.clock, replay.clock_status())
        assert_eq(n.world, replay.world_snapshot())
        assert_eq(s.try_node(n.id), Ok(Some(n)))
      }
    }
    assert_eq(s.node(1).unwrap().clock.carry_seconds, 2)
    assert_eq(s.node(2).unwrap().clock.carry_seconds, 0)
    assert_eq(s.summary().status, Exhausted)
    assert_eq(s.summary().last_rejection, Some(NoJumpsRemaining))
    assert_eq(s.summary().rejected, 2)
    let ends = s.terminal_ids().map(id => s.node(id).unwrap().clock)
    assert_eq(ends.map(c => c.history_epoch), [2, 2])
    assert_eq(ends.map(c => c.memory_count), [2, 1])
    assert_eq(source.save(), saved)
    assert_eq(source.clock_status(), before)
    assert_eq(source.last_step_report(), report)
    assert_eq(source.acceleration_stats(), stats)
  }
}

///|
test "limits never hide a terminal leaf and never report exhaustion after truncation" {
  let source = @engine.TimelineEngine::start(toy_rules())
  let make = fn(depth : Int32, steps : Int32) {
    @simulation.start(
      source,
      fn(_, w) {
        match w {
          0 => Options([Act(-1), Act(1), Act(2), Act(3)])
          2 => Terminal("middle")
          _ => Options([Act(4)])
        }
      },
      max_depth=depth,
      max_steps=steps,
    ).unwrap()
  }
  assert_eq(make(-1, 9).summary().status, DepthLimit)
  assert_eq(make(9, -1).summary().status, StepLimit)
  let stopped = make(4, 3)
  assert_eq(stopped.step().unwrap().map(n => n.status), [
    Cut,
    Terminal("middle"),
  ])
  assert_eq(stopped.node(0).unwrap().status, Cut)
  assert_eq(stopped.summary().attempted, 3)
  assert_eq(stopped.summary().rejected, 1)
  assert_eq(stopped.summary().status, StepLimit)
  assert_eq(stopped.step(), Ok([]))
  assert_eq(stopped.frontier_ids(), [])
  let shallow = make(1, 5)
  assert_eq(shallow.step().unwrap().map(n => n.status), [
    Cut,
    Terminal("middle"),
    Cut,
  ])
  assert_eq(shallow.summary().status, DepthLimit)
  assert_eq(shallow.node(0).unwrap().status, Expanded)
  // Unexplored choices at the last allowed step must have the same
  // priority as in search_plan, with or without another pending sibling.
  assert_eq(make(0, 0).summary().status, StepLimit)
  let tie = make(1, 4)
  ignore(tie.step().unwrap())
  assert_eq(tie.summary().status, StepLimit)
  assert_eq(tie.terminal_ids().length(), 1)
  for complete in [true, false] {
    let one = @simulation.start(
      source,
      fn(_, w) {
        if w == 0 || !complete {
          Options([Act(1)])
        } else {
          Terminal("done")
        }
      },
      max_depth=1,
      max_steps=1,
    ).unwrap()
    ignore(one.step().unwrap())
    assert_eq(
      one.summary().status,
      if complete {
        Exhausted
      } else {
        StepLimit
      },
    )
    assert_eq(one.summary().live, 0)
  }
  let leaf = @simulation.start(
    source,
    fn(_, _) { Terminal("root") },
    max_depth=0,
    max_steps=0,
  ).unwrap()
  assert_eq(leaf.summary().status, Exhausted)
  assert_eq(leaf.terminal_ids(), [0])
  let rejected = @simulation.start(
    source,
    fn(_, _) { Options([WaitMinutes(-1)]) },
    max_depth=1,
    max_steps=1,
  ).unwrap()
  assert_eq(rejected.step(), Ok([]))
  assert_eq(rejected.summary().status, Exhausted)
  assert_eq(rejected.summary().last_rejection, Some(NegativeDuration))
}

///|
test "engine faults propagate and permanently release pending branches" {
  let base = toy_rules()
  let event : @engine.ScheduledEvent[Int32] = {
    id: "collision",
    at: base.origin.try_add_minutes(5L).unwrap(),
    payload: 1,
  }
  let rules = {
    ..base,
    scheduled_events: fn(w) { if w == 9 { [event, event] } else { [] } },
  }
  let source = @engine.TimelineEngine::start(rules)
  let s = @simulation.start(
    source,
    fn(_, _) { Options([Act(1), Act(9)]) },
    max_depth=3,
    max_steps=12,
  ).unwrap()
  let err = s.step()
  assert_true(err is Err(EventIdConflict(_)))
  assert_eq(s.summary().status, Failed)
  assert_eq(s.summary().live, 0)
  assert_eq(s.summary().attempted, 2)
  assert_eq(s.summary().rejected, 0)
  assert_eq(s.node(1).unwrap().status, Cut)
  assert_eq(s.step(), err)
  assert_eq(source.active_action_count(), 0)
}

///|
test "mutable callback inputs, proposed actions, inspected nodes and routes stay isolated" {
  for history in [@simulation.Full, PathsOnly, Every(2), Every(1)] {
    check_mutable_history(history)
  }
}

///|
fn check_mutable_history(history : @simulation.History) -> Unit raise {
  let t = toy_rules().origin
  let rules : @engine.StoryRules[Array[Int32], Array[Int32], Unit, Unit, Unit] = {
    story_id: "sim.mutable",
    rules_version: "1",
    origin: t,
    max_date: t.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { [] },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, a) {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: fn(w, record) {
      w.push(record.payload[0])
      { world: w, summary: "", }
    },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
  let clone = fn(values : Array[Int32]) { values.copy() }
  let source = @engine.TimelineEngine::start(rules, clone_action=Some(clone))
  source.enable_acceleration(@engine.AccelerationOptions::new(clone))
  let a = [1]
  let choices : Array[@engine.PlanStep[Array[Int32]]] = [Act(a)]
  let s = @simulation.start(
    source,
    fn(_, w) {
      let length = w.length()
      w.clear()
      match length {
        0 => Options(choices)
        1 => Options([Act([2])])
        _ => Terminal("ok")
      }
    },
    state_key=Some(fn(_, w) {
      let key = w.length().to_string()
      w.push(-1)
      key
    }),
    max_depth=2,
    max_steps=2,
    history~,
    clone_world=Some(clone),
    clone_action=Some(clone),
  ).unwrap()
  choices.clear()
  a[0] = 9
  let first = s.step().unwrap()[0]
  first.world.clear()
  if first.step is Some(Act(payload)) {
    payload.clear()
  }
  if s.path(1).unwrap()[0] is Act(payload) {
    payload.clear()
  }
  assert_eq(s.node(1).unwrap().world, [1])
  assert_eq(s.step().unwrap()[0].world, [1, 2])
  assert_eq(s.path(2), Some([Act([1]), Act([2])]))
  s.node(2).unwrap().world.clear()
  assert_eq(s.node(2).unwrap().world, [1, 2])
  assert_eq(s.node(1).unwrap().world, [1])
  assert_eq(s.node(0).unwrap().world, [])
  assert_eq(source.world_snapshot(), [])
}

///|
/// Public aliases support both explicit type annotations and qualified methods.
test "ordinary simulation keeps its five-parameter API" {
  let source = @engine.TimelineEngine::start(toy_rules())
  let sim : @simulation.Simulation[Int32, Int32, Int32, Int32, Unit] = @simulation.start(
    source,
    (_, w) => if w == 0 { Options([Act(1)]) } else { Terminal("ok") },
    max_depth=1,
    max_steps=1,
  ).unwrap()
  assert_eq(@simulation.Simulation::run(sim).unwrap().status, Exhausted)
  assert_eq(@simulation.Simulation::path(sim, 1), Some([Act(1)]))
}

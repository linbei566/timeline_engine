///|
fn clue_rules() -> @engine.StoryRules[Int32, Int32, Int32, Int32, Int32] {
  clue_rules_for(c => c)
}

///|
fn[O] clue_rules_for(
  read : (O) -> Int32,
) -> @engine.StoryRules[Int32, Int32, Int32, Int32, O] {
  let base = toy_rules()
  {
    story_id: "sim.clues",
    rules_version: base.rules_version,
    origin: base.origin,
    max_date: base.max_date,
    max_jumps: base.max_jumps,
    policy: base.policy,
    initial_world: base.initial_world,
    scheduled_events: base.scheduled_events,
    apply_event: base.apply_event,
    prepare_action: base.prepare_action,
    apply_action: base.apply_action,
    collect_live_memories: base.collect_live_memories,
    observe_world: (_, _, request) => {
      let clue = read(request)
      if clue < 0 {
        Err("sealed")
      } else {
        Ok({ fact_id: "clue", summary: "", memories: [clue, clue], })
      }
    },
    can_arrive: base.can_arrive,
  }
}

///|
/// The two routes have identical clocks and worlds after each rewind.
/// Only the observation and the memory of the pruned action distinguish them.
test "informed decisions, pruning and ranking use memory contents through two rewinds" {
  let rules = clue_rules()
  let t = rules.origin
  let source = @engine.TimelineEngine::start(
    rules,
    minute_jumps=true,
    memory_key=Some(_ => "same bucket"),
  )
  source.enable_acceleration(@engine.AccelerationOptions::new(w => w))
  ignore(source.act(7).unwrap())
  ignore(source.advance_minutes(1).unwrap())
  ignore(source.jump_to_time(t.try_add_minutes(1L).unwrap()).unwrap())
  ignore(source.advance_seconds(37).unwrap())
  let saved = source.save()
  let stats = source.acceleration_stats()
  let report = source.last_step_report()
  assert_eq(source.clock_status().history_epoch, 1)
  for
    (history, retained) in [
      (@simulation.Full, 10),
      (PathsOnly, 1),
      (Every(2), 3),
    ] {
    let mut decisions = 0
    let mut scores = 0
    let sim = @simulation.start_informed(
      source,
      fn(c, k) {
        decisions += 1
        match (c.history_epoch, k.world, k.memories) {
          (0, 7, [7]) =>
            Options([Act(Observe(1)), Act(Observe(2)), Act(Observe(7))])
          (0, 7, [7, _]) => Options([JumpToTime(t)])
          (1, 0, [7, clue]) => Options([Act(Do(10 + clue))])
          (1, _, [7, _, _]) => Options([JumpToTime(t)])
          (2, 0, [7, 1, 11]) => Terminal("loss")
          (2, 0, [7, 2, 12]) => Terminal("exit")
          _ => Terminal("unexpected")
        }
      },
      state_key=Some(fn(c, k) {
        let facts = k.memories.map(m => m.to_string()).join(",")
        // The outer array must be private even without a clone_memory hook.
        k.memories.clear()
        "\{c.history_epoch}/\{k.world}/\{facts}"
      }),
      ranking=Some({
        objective: Maximize,
        limit: 2,
        score: fn(n) {
          scores += 1
          Goal(n.world.memories[1].to_int64())
        },
      }),
      history~,
      max_steps=9,
      max_depth=4,
    ).unwrap()
    let result = sim.run().unwrap()
    assert_eq(
      (result.status, result.attempted, result.merged),
      (Exhausted, 9, 1),
    )
    assert_eq(sim.node(3).unwrap().status, Merged(0))
    assert_eq(sim.retained_worlds(), retained)
    let ends = sim.terminal_ids().map(id => sim.node(id).unwrap())
    assert_eq(ends.map(n => n.status), [Terminal("loss"), Terminal("exit")])
    assert_eq(ends[0].clock, ends[1].clock)
    assert_eq(ends[0].clock.history_epoch, 2)
    assert_eq(ends[0].clock.active_action_count, 0)
    assert_eq(sim.ranked().map(p => p.score), [2L, 1L])
    let best = sim.best().unwrap()
    assert_true(best.complete)
    assert_eq(best.steps, [
      Act(Observe(2)),
      JumpToTime(t),
      Act(Do(12)),
      JumpToTime(t),
    ])
    for id in 0..<result.nodes {
      let n = sim.try_node(id).unwrap().unwrap()
      let replay = @simulation.try_informed(source, sim.path(id).unwrap()).unwrap()
      assert_eq(n.clock, replay.clock_status())
      assert_eq(n.world.world, replay.world_snapshot())
      assert_eq(n.world.memories, replay.memories_snapshot())
    }
    assert_eq((decisions, scores), (9, 2))
    assert_eq(sim.summary(), result)
  }
  assert_eq(source.save(), saved)
  assert_eq(source.acceleration_stats(), stats)
  assert_eq(source.last_step_report(), report)
}

///|
test "ByTime charges rejected observations, batches ties and drains paid arrivals" {
  let source = @engine.TimelineEngine::start(clue_rules())
  ignore(source.advance_seconds(37).unwrap())
  let saved = source.save()
  let sim = @simulation.start_informed(
    source,
    fn(c, k) {
      match (c.carry_seconds, k.memories) {
        (37, []) =>
          Options([
            WaitSeconds(1),
            Act(Observe(3)),
            Act(Observe(-1)),
            Act(Observe(1)),
          ])
        (37, [_]) => Options([Act(Observe(2))])
        (37, [3, 2]) => Terminal("now")
        (38, []) => Terminal("later")
        _ => Terminal("unexpected")
      }
    },
    order=ByTime,
    history=PathsOnly,
    max_depth=2,
    max_steps=5,
  ).unwrap()
  let first = sim.step().unwrap()
  assert_eq(first.map(n => n.world.memories), [[3], [1]])
  assert_eq(first.map(n => n.clock.carry_seconds), [37, 37])
  assert_eq(first.map(n => n.clock.active_action_count), [0, 0])
  assert_eq(sim.frontier_ids(), [1, 2])
  assert_eq(sim.in_flight(), 1)
  let partial = sim.summary()
  assert_eq((partial.attempted, partial.rejected), (4, 1))
  assert_eq(partial.last_rejection, Some(ActionRejected("sealed")))
  assert_eq(sim.step().unwrap().map(n => n.status), [Terminal("now")])
  assert_eq(sim.node(2).unwrap().status, Cut)
  assert_eq(sim.in_flight(), 1)
  assert_eq(sim.step().unwrap().map(n => n.status), [Terminal("later")])
  assert_eq(sim.node(3).unwrap().world.memories, [3, 2])
  assert_eq(sim.path(4), Some([WaitSeconds(1)]))
  let done = sim.summary()
  assert_eq((done.status, done.attempted, done.live), (StepLimit, 5, 0))
  assert_true(
    @simulation.try_informed(source, [Act(Do(4)), Act(Observe(-1))])
    is Err(ActionRejected("sealed")),
  )
  assert_eq(source.save(), saved)
}

///|
test "informed snapshots and paths survive mutable inputs, observers and source changes" {
  let origin = toy_rules().origin
  let rules : @engine.StoryRules[
    Array[Int32],
    Array[Int32],
    Unit,
    Array[Int32],
    Array[Int32],
  ] = {
    story_id: "sim.mutable.clues",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => [],
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, a) => {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: (_, r) => { world: r.payload.copy(), summary: "", },
    collect_live_memories: (_, r) => [r.payload],
    observe_world: fn(_, _, o) {
      let fact = o.copy()
      o[0] = -1
      Ok({ fact_id: "read", summary: "", memories: [fact], })
    },
    can_arrive: (_, _) => Ok(()),
  }
  let copy = fn(xs : Array[Int32]) { xs.copy() }
  let initial = @engine.TimelineEngine::start(
    rules,
    clone_action=Some(copy),
    clone_memory=Some(copy),
  )
  initial.enable_acceleration(@engine.AccelerationOptions::new(copy))
  ignore(initial.observe([5]).unwrap())
  let spoil = fn(k : @simulation.Knowledge[Array[Int32], Array[Int32]]) {
    k.world.push(-1)
    k.memories[0][0] = -1
    k.memories.push([-1])
  }
  for history in [@simulation.Full, PathsOnly, Every(1)] {
    let source = initial.fork().unwrap()
    let action = [1]
    let observation = [2]
    let sim = @simulation.start_informed(
      source,
      fn(_, k) {
        let count = k.memories.length()
        spoil(k)
        match count {
          1 => Options([Act(Do(action))])
          2 => Options([Act(Observe(observation))])
          _ => Terminal("done")
        }
      },
      state_key=Some(fn(_, k) {
        let key = k.memories.length().to_string()
        spoil(k)
        key
      }),
      ranking=Some({
        objective: Maximize,
        limit: 1,
        score: fn(n) {
          let value = n.world.memories[2][0]
          spoil(n.world)
          if n.step is Some(Act(Observe(o))) {
            o[0] = -1
          }
          Goal(value.to_int64())
        },
      }),
      history~,
      max_steps=2,
      max_depth=2,
      clone_world=Some(copy),
      clone_action=Some(copy),
      clone_memory=Some(copy),
      clone_observation=Some(copy),
    ).unwrap()
    action[0] = 99
    ignore(source.act([88]).unwrap())
    let first = sim.step().unwrap()[0]
    spoil(first.world)
    if first.step is Some(Act(Do(a))) {
      a[0] = -1
    }
    observation[0] = 99
    let last = sim.step().unwrap()[0]
    assert_eq(last.step, Some(Act(Observe([2]))))
    assert_eq(last.world.memories, [[5], [1], [2]])
    spoil(last.world)
    if last.step is Some(Act(Observe(o))) {
      o[0] = -1
    }
    if sim.ranked()[0].steps[1] is Act(Observe(o)) {
      o[0] = -1
    }
    let best = sim.best().unwrap()
    assert_eq(best.score, 2L)
    assert_eq(best.steps, [Act(Do([1])), Act(Observe([2]))])
    let replay = @simulation.try_informed(
      initial,
      best.steps,
      clone_observation=Some(copy),
    ).unwrap()
    assert_eq(best.steps, [Act(Do([1])), Act(Observe([2]))])
    assert_eq(replay.memories_snapshot(), [[5], [1], [2]])
    assert_eq(sim.node(0).unwrap().world.memories, [[5]])
    assert_eq(sim.node(1).unwrap().world.memories, [[5], [1]])
    let fresh = sim.try_node(2).unwrap().unwrap()
    assert_eq(fresh.world.memories, replay.memories_snapshot())
    assert_eq(fresh.world.world, [1])
    assert_eq(sim.path(2), Some(best.steps))
    assert_eq(source.memories_snapshot(), [[5], [88]])
    assert_eq(initial.memories_snapshot(), [[5]])
  }
}

///|
/// An observation need not implement Eq. Reading the same fact again is
/// still a successful move and is not merged without an explicit key.
test "compact informed history keeps its starting quota and cuts repeated reads at depth" {
  let base = clue_rules_for(fn(read : () -> Int32) { read() })
  let rules = { ..base, max_jumps: Some(1), }
  let source = @engine.TimelineEngine::start(rules)
  let start = source.fork().unwrap()
  let tomorrow = rules.origin.date().try_add_days(1).unwrap()
  let sim = @simulation.start_informed(
    source,
    fn(c, _) {
      if c.jumps_used == 0 {
        Options([JumpToDate(tomorrow)])
      } else if c.current_time.minute == 0 {
        Options([WaitMinutes(1)])
      } else {
        Options([Act(Observe(() => 4))])
      }
    },
    history=PathsOnly,
    max_depth=4,
    max_steps=5,
  ).unwrap()
  ignore(source.jump_to_date(rules.max_date).unwrap())
  let done = sim.run().unwrap()
  assert_eq((done.status, done.attempted, done.merged), (DepthLimit, 4, 0))
  let cut = sim.node(4).unwrap()
  assert_eq(cut.status, Cut)
  assert_eq(cut.world.memories, [4])
  assert_eq(cut.clock, sim.node(3).unwrap().clock)
  let path = sim.path(4).unwrap()
  let replay = @simulation.try_informed(start, path).unwrap()
  assert_eq(replay.clock_status(), cut.clock)
  assert_eq(replay.memories_snapshot(), [4])
  assert_true(@simulation.try_informed(source, path) is Err(NoJumpsRemaining))
}

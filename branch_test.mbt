///|
test "fork inherits spent quota, seconds, schedules and pruned sequence gaps in both modes" {
  let t = @timeline_engine.GameTime::parse("2026-07-01 11:57").unwrap()
  let at = fn(m : Int64) { t.try_add_minutes(m).unwrap() }
  let rules = {
    ..make_toy_rules(t, t.date(), [], max_jumps=Some(2)),
    scheduled_events: fn(w) {
      if w.log.contains("act:left") {
        [
          { id: "late", at: at(5L), payload: Ping("late"), },
          { id: "early", at: at(4L), payload: Ping("early"), },
        ]
      } else if w.log.contains("act:right") {
        [{ id: "other", at: at(4L), payload: Ping("other"), }]
      } else {
        []
      }
    },
  }
  let noon : @timeline_engine.RecurringRule[ToyEvent] = {
    rule_id: "noon",
    pattern: Daily,
    start_date: t.date(),
    end_date: t.date(),
    hour: 12,
    minute: 0,
    payload: fn(_) { Ping("lunch") },
  }
  for accelerate in [true, false] {
    let parent = @timeline_engine.TimelineEngine::start(
      rules,
      minute_jumps=true,
      max_time=Some(at(6L)),
      static_events=[{ id: "common", at: at(1L), payload: Ping("common"), }],
      recurring_rules=[noon],
      dynamic_revision=Some(fn(w) { w.counter.to_int64() }),
    )
    if accelerate {
      parent.enable_acceleration(
        @timeline_engine.AccelerationOptions::new(
          clone_toy_world,
          checkpoint_interval=1,
        ),
      )
    }
    ignore(parent.act(DoWork("keep", 1)).unwrap())
    ignore(parent.act(DoWork("remove", 1)).unwrap())
    ignore(parent.jump_to_time(at(1L)).unwrap())
    ignore(parent.advance_seconds(19).unwrap())
    let before = parent.save()
    let last = parent.last_step_report()
    let stats = parent.acceleration_stats()
    let child = parent.fork().unwrap()
    assert_eq(parent.acceleration_stats(), stats)
    assert_eq(parent.last_step_report(), last)
    assert_eq(parent.clock_status().history_epoch, 1)
    assert_eq(child.save(), before)
    assert_eq(child.clock_status().history_epoch, 0)
    assert_true(child.last_step_report() is None)
    assert_eq(child.acceleration_stats().enabled, accelerate)
    assert_eq(child.acceleration_stats().frontier_hits, 0)
    assert_eq(child.static_event_count(), 1)
    assert_eq(child.recurring_rule_count(), 1)
    child.clear_checkpoints()
    assert_eq(parent.acceleration_stats(), stats)

    ignore(child.act(DoWork("right", 1)).unwrap())
    let preview = child.preview_jump_to_time(at(4L)).unwrap()
    assert_eq(preview.triggered_events[0].id, "noon@2026-07-01 12:00")
    assert_eq(child.clock_status().carry_seconds, 19)
    assert_eq(child.jump_to_time(at(4L)).unwrap(), preview)
    assert_true(child.jump_to_time(at(7L)) is Err(AfterMaxDate))
    assert_true(child.jump_to_time(at(1L)) is Err(NoJumpsRemaining))
    assert_eq(parent.save(), before)

    ignore(parent.act(DoWork("left", 1)).unwrap())
    ignore(parent.jump_to_time(at(5L)).unwrap())
    let left_stats = parent.acceleration_stats()
    let right_stats = child.acceleration_stats()
    let diff = parent.diff(child).unwrap()
    assert_eq(parent.acceleration_stats(), left_stats)
    assert_eq(child.acceleration_stats(), right_stats)
    assert_eq(diff.common_actions, 1)
    assert_eq(diff.left_actions[0].seq, 3)
    assert_eq(diff.right_actions[0].seq, 3)
    assert_eq(diff.left_actions[0].payload, DoWork("left", 1))
    assert_eq(diff.right_actions[0].payload, DoWork("right", 1))
    assert_eq(diff.left_time, at(5L))
    assert_eq(diff.right_time, at(4L))
    assert_eq(diff.left_only_event_ids, ["early", "late"])
    assert_eq(diff.right_only_event_ids, ["other"])
    assert_eq(diff.left_world.counter, 24)
    assert_eq(diff.right_world.counter, 23)
  }
}

///|
test "fork and diff isolate mutable worlds, payloads and colliding memory buckets" {
  let origin = @timeline_engine.GameTime::parse("2026-07-01 08:00").unwrap()
  let rules : @timeline_engine.StoryRules[
    Array[String],
    Array[String],
    Unit,
    Array[String],
    Unit,
  ] = {
    story_id: "mutable.branch",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() { [] },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, a) {
      Ok({ duration_minutes: 0, committed_payload: a, })
    },
    apply_action: fn(w, rec) {
      w.push(rec.payload[0])
      { world: w, summary: "done", }
    },
    collect_live_memories: fn(_, rec) { [rec.payload] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
  let a = @timeline_engine.TimelineEngine::start(
    rules,
    clone_action=Some(clone_log),
    clone_memory=Some(clone_log),
    memory_key=Some(fn(_) { "one" }),
  )
  a.enable_acceleration(@timeline_engine.AccelerationOptions::new(clone_log))
  ignore(a.act(["start"]).unwrap())
  let offered = ["test"]
  let plan = a
    .search_plan(
      fn(_, w) {
        if w.length() == 2 {
          Reached
        } else {
          Choices([Act(offered)])
        }
      },
      max_steps=1,
      max_depth=1,
    )
    .unwrap()
  offered[0] = "changed"
  let trial = a.try_plan(plan.steps).unwrap()
  assert_eq(trial.world_snapshot(), ["start", "test"])
  assert_eq(trial.memories_snapshot(), [["start"], ["test"]])
  assert_eq(a.memories_snapshot(), [["start"]])
  let b = a.fork().unwrap()
  ignore(a.act(["left"]).unwrap())
  ignore(b.act(["start"]).unwrap())
  let d = a.diff(b).unwrap()
  assert_eq(d.left_memory_count, 2)
  assert_eq(d.right_memory_count, 1)
  d.left_actions[0].payload[0] = "changed"
  d.right_actions[0].payload.push("changed")
  d.left_world.push("changed")
  d.right_world.clear()
  b.memories_snapshot()[0].push("changed")
  assert_eq(a.world_snapshot(), ["start", "left"])
  assert_eq(b.world_snapshot(), ["start", "start"])
  assert_eq(a.recent_actions(1)[0].payload, ["left"])
  assert_eq(b.recent_actions(1)[0].payload, ["start"])
  // If the child borrowed the parent's buckets, this memory would be missing.
  ignore(b.act(["left"]).unwrap())
  assert_eq(b.memories_snapshot(), [["start"], ["left"]])
  let same = a.diff(a).unwrap()
  same.left_world.clear()
  assert_eq(same.right_world, ["start", "left"])
  assert_eq(same.common_actions, 2)
  assert_true(same.left_actions.is_empty() && same.right_actions.is_empty())
}

///|
test "diff rejects incompatible stories and time contracts before replay" {
  let t = @timeline_engine.GameTime::parse("2026-07-01 08:00").unwrap()
  let r = make_toy_rules(t, t.date(), [])
  let a = @timeline_engine.TimelineEngine::start(r)
  let wrong = @timeline_engine.TimelineEngine::start({
    ..r,
    story_id: "different",
  })
  assert_true(a.diff(wrong) is Err(SaveStoryMismatch(_)))
  for
    other in [
      @timeline_engine.TimelineEngine::start({ ..r, rules_version: "2", }),
      @timeline_engine.TimelineEngine::start({ ..r, max_jumps: Some(0), }),
      @timeline_engine.TimelineEngine::start(r, minute_jumps=true),
      @timeline_engine.TimelineEngine::start(r, max_time=Some(t)),
      @timeline_engine.TimelineEngine::start(r, max_events_per_minute=Some(0)),
    ] {
    assert_true(a.diff(other) is Err(SaveVersionMismatch(_)))
  }
}

///|
test "multi-generation forks detach actions, event indices and memory buckets independently" {
  let t = @timeline_engine.GameTime::parse("2026-07-01 08:00").unwrap()
  let at = fn(n : Int64) { t.try_add_minutes(n).unwrap() }
  let events : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = Array::makei(
    12,
    fn(i) {
      { id: i.to_string(), at: at(i.to_int64() + 1L), payload: Ping("tick"), }
    },
  )
  let r = {
    ..make_toy_rules(t, t.date(), []),
    observe_world: fn(_, _, _) {
      Ok({ fact_id: "peek", summary: "", memories: [Remembered("seen")], })
    },
  }
  for accelerated in [true, false] {
    let key = Some(fn(_ : ToyMemory) { "collisions" })
    let a = @timeline_engine.TimelineEngine::start(
      r,
      static_events=events,
      minute_jumps=true,
      memory_key=key,
    )
    let options = @timeline_engine.AccelerationOptions::new(
      clone_toy_world,
      checkpoint_interval=2,
    )
    if accelerated {
      a.enable_acceleration(options)
    }
    for i = 0; i < 8; i = i + 1 {
      ignore(a.act(DoWork(i.to_string(), 1)).unwrap())
    }
    let before = a.save()
    let b = a.fork().unwrap()
    let c = b.fork().unwrap()
    let d = c.fork().unwrap()
    // The writer here is the original owner; its own checkpoint replays one event.
    ignore(a.jump_to_time(at(7L)).unwrap())
    assert_eq(b.save(), before)
    assert_eq(b.fired_events_snapshot().length(), 8)
    ignore(b.advance_minutes(2).unwrap())
    ignore(b.observe(Peek).unwrap())
    assert_eq(b.memory_count(), 9)
    assert_eq(c.save(), before)
    assert_eq(c.fired_events_snapshot().length(), 8)
    // A zero-minute write detaches actions but must leave event ownership intact.
    ignore(c.act(DoWork("seen", 0)).unwrap())
    assert_eq(c.memory_count(), 9)
    ignore(c.act(DoWork("c", 1)).unwrap())
    assert_eq(d.save(), before)
    assert_eq(d.fired_events_snapshot().length(), 8)
    d.disable_acceleration()
    d.enable_acceleration(options)
    ignore(d.jump_to_time(at(1L)).unwrap())
    ignore(d.act(DoWork("d", 2)).unwrap())
    assert_eq(a.act(DoWork("seen", 1)).unwrap().added_memories, [
      Remembered("seen"),
    ])
    assert_eq(a.fired_events_snapshot().length(), 8)
    assert_eq(b.fired_events_snapshot().length(), 10)
    assert_eq(c.fired_events_snapshot().length(), 9)
    assert_eq(d.fired_events_snapshot().length(), 3)
    for branch in [a, b, c, d] {
      let loaded = @timeline_engine.TimelineEngine::load(
        r,
        branch.save(),
        static_events=events,
        minute_jumps=true,
        memory_key=key,
      ).unwrap()
      assert_eq(branch.view(), loaded.view())
      assert_eq(
        branch.advance_minutes(1).unwrap(),
        loaded.advance_minutes(1).unwrap(),
      )
      assert_eq(branch.view(), loaded.view())
    }
  }
}

///|
test "writing a fork never recomputes keys for existing memories" {
  let t = @timeline_engine.GameTime::parse("2026-07-01 08:00").unwrap()
  let mut calls = 0
  let eng = @timeline_engine.TimelineEngine::start(
    make_toy_rules(t, t.date(), []),
    memory_key=Some(fn(_) {
      calls += 1
      "collision"
    }),
  )
  eng.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(clone_toy_world),
  )
  for i in 0..<32 {
    ignore(eng.act(DoWork(i.to_string(), 1)).unwrap())
  }
  calls = 0
  let child = eng.fork().unwrap()
  assert_eq(calls, 0)
  assert_eq(child.act(DoWork("0", 1)).unwrap().added_memories, [])
  assert_eq(calls, 1)
  assert_eq(child.act(DoWork("x", 1)).unwrap().added_memories, [Remembered("x")])
  assert_eq(calls, 2)
  assert_eq(eng.act(DoWork("x", 1)).unwrap().added_memories, [Remembered("x")])
  assert_eq(calls, 3)
}

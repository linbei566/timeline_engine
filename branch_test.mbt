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

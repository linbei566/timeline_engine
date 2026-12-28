///|
test "opt-in minute jumps preserve legacy date behavior, carry, clamp and quota" {
  let origin = @timeline_engine.GameTime::parse("2026-12-07 20:00").unwrap()
  let earlier = origin.try_add_minutes(-1L).unwrap()
  let later = origin.try_add_minutes(1L).unwrap()
  let policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    same_day_jump: Reject,
    before_origin: ClampToOrigin,
  }
  let r = make_toy_rules(origin, origin.date(), [], policy~, max_jumps=Some(2))
  let legacy = @timeline_engine.TimelineEngine::start(r)
  assert_true(legacy.preview_jump_to_time(later) is Err(ArrivalBlocked(_)))
  assert_true(legacy.jump_to_time(later) is Err(ArrivalBlocked(_)))
  let eng = @timeline_engine.TimelineEngine::try_start(r, minute_jumps=true).unwrap()
  assert_true(eng.preview_jump_to_date(origin.date()) is Err(SameDayRejected))
  assert_true(eng.jump_to_date(origin.date()) is Err(SameDayRejected))
  ignore(eng.advance_seconds(59).unwrap())
  assert_false(eng.jump_to_time(earlier).unwrap().jump_consumed)
  assert_eq(eng.clock_status().carry_seconds, 59)
  let pre = eng.preview_jump_to_time(later).unwrap()
  assert_eq(pre.direction, Forward)
  assert_true(pre.jump_consumed)
  assert_eq(eng.clock_status().jumps_used, 0)
  assert_eq(eng.clock_status().carry_seconds, 59)
  assert_eq(eng.jump_to_time(later).unwrap(), pre)
  assert_eq(eng.clock_status().carry_seconds, 0)
  assert_eq(eng.jump_to_time(earlier).unwrap().to_time, origin)
  assert_eq(eng.clock_status().history_epoch, 1)
  assert_eq(eng.clock_status().jumps_used, 2)
  assert_false(eng.jump_to_time(origin).unwrap().jump_consumed)
  assert_true(eng.preview_jump_to_time(later) is Err(NoJumpsRemaining))
  assert_true(eng.jump_to_time(later) is Err(NoJumpsRemaining))
}

///|
test "deadline is exact to the second across waiting, acting, jumping, validation and load" {
  let at = @timeline_engine.GameTime::parse("1934-12-14 22:00").unwrap()
  let late = at.try_add_minutes(1L).unwrap()
  let origin = at.try_add_minutes(-1L).unwrap()
  let rules = make_toy_rules(origin, at.date(), [])
  let limit = Some(at)
  let bad : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = [
    { id: "late", at: late, payload: Ping("not reachable"), },
  ]
  assert_true(
    @timeline_engine.validate_static_events(
      origin,
      at.date(),
      bad,
      max_time=limit,
    )
    is Err(InvalidStaticEvent(_)),
  )
  assert_true(
    @timeline_engine.validate_rules_and_events(
      rules,
      static_events=bad,
      max_time=limit,
    )
    is Err(InvalidStaticEvent(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      rules,
      max_time=origin.try_add_days(1),
    )
    is Err(_),
  )
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      rules,
      max_time=origin.try_add_minutes(-1L),
    )
    is Err(_),
  )
  let eng = @timeline_engine.TimelineEngine::start(
    rules,
    minute_jumps=true,
    max_time=limit,
  )
  ignore(eng.advance_seconds(59).unwrap())
  let before = eng.save()
  assert_true(eng.advance_seconds(2) is Err(AfterMaxDate))
  assert_true(eng.advance_minutes(1) is Err(AfterMaxDate))
  assert_true(eng.act(DoWork("late", 1)) is Err(AfterMaxDate))
  assert_true(eng.jump_to_time(late) is Err(AfterMaxDate))
  assert_true(eng.preview_jump_to_time(late) is Err(AfterMaxDate))
  assert_eq(eng.save(), before)
  assert_eq(eng.advance_seconds(1).unwrap().to_time, at)
  assert_eq(eng.clock_status().carry_seconds, 0)
  assert_true(eng.advance_seconds(1) is Err(AfterMaxDate))
  let final_save = eng.save()
  assert_true(
    @timeline_engine.TimelineEngine::load(
      rules,
      final_save,
      minute_jumps=true,
      max_time=limit,
    )
    is Ok(_),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(
      rules,
      { ..final_save, carry_seconds: 1, },
      minute_jumps=true,
      max_time=limit,
    )
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(
      rules,
      { ..final_save, current_time: late, },
      minute_jumps=true,
      max_time=limit,
    )
    is Err(CorruptedSave(_)),
  )
  ignore(eng.jump_to_time(origin).unwrap())
  assert_eq(eng.act(DoWork("on time", 1)).unwrap().to_time, at)
}

///|
test "date preview obeys final HH:MM even across midnight and can_arrive sees settled events" {
  let origin = @timeline_engine.GameTime::parse("1934-12-13 23:45").unwrap()
  let deadline = @timeline_engine.GameTime::parse("1934-12-14 22:00").unwrap()
  let r = make_toy_rules(origin, deadline.date(), [
    { id: "shutdown", at: deadline, payload: Ping("closed"), },
  ])
  let rules = {
    ..r,
    can_arrive: fn(w, _) { if w.counter > 0 { Err("closed") } else { Ok(()) } },
  }
  let eng = @timeline_engine.TimelineEngine::start(
    rules,
    minute_jumps=true,
    max_time=Some(deadline),
  )
  let before = eng.save()
  assert_true(eng.preview_jump_to_date(deadline.date()) is Err(AfterMaxDate))
  assert_true(eng.jump_to_ymd(1934, 12, 14) is Err(AfterMaxDate))
  assert_true(
    eng.preview_jump_to_time(deadline) is Err(ArrivalBlocked("closed")),
  )
  assert_true(eng.jump_to_time(deadline) is Err(ArrivalBlocked("closed")))
  assert_eq(eng.save(), before)
  assert_true(eng.last_step_report() is None)
  assert_eq(
    eng.advance_minutes(1335).unwrap().triggered_events[0].id,
    "shutdown",
  )
  let pre = eng.preview_jump_to_date(deadline.date()).unwrap()
  assert_false(pre.jump_consumed)
  assert_eq(eng.last_step_report().unwrap().triggered_events.length(), 1)
}

///|
test "minute ApplyAtStart retains overlapping actions and counts disjoint gaps on the last day" {
  let t = @timeline_engine.GameTime::parse("9999-12-31 23:50").unwrap()
  let end = t.try_add_minutes(9L).unwrap()
  let policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    action_completion: ApplyAtStart,
  }
  let rules = make_toy_rules(t, t.date(), [], policy~)
  let eng = @timeline_engine.TimelineEngine::start(
    rules,
    minute_jumps=true,
    max_time=Some(end),
  )
  for label in ["a", "b"] {
    ignore(eng.act(DoWork(label, 9)).unwrap())
    ignore(eng.act(DoWork("future", 0)).unwrap())
    let back = eng.jump_to_time(t).unwrap()
    assert_eq(back.pruned_actions.length(), 1)
    assert_eq(back.pruned_actions[0].payload, DoWork("future", 0))
  }
  let save = eng.save()
  assert_eq(eng.view().world.log, ["act:a", "act:b"])
  assert_eq(eng.memory_count(), 3)
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, save) is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(
      rules,
      { ..save, jumps_used: 1, },
      minute_jumps=true,
    )
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(
      rules,
      save,
      minute_jumps=true,
      max_time=end.try_add_minutes(-1L),
    )
    is Err(CorruptedSave(_)),
  )
  let restored = @timeline_engine.TimelineEngine::load(
    rules,
    save,
    minute_jumps=true,
    max_time=Some(end),
  ).unwrap()
  assert_eq(restored.view(), eng.view())
  ignore(restored.jump_to_time(end).unwrap())
  ignore(restored.act(DoWork("last", 0)).unwrap())
  let tail = restored.save()
  assert_true(
    @timeline_engine.TimelineEngine::load(
      rules,
      { ..tail, next_seq: tail.next_seq + 1, jumps_used: 9, },
      minute_jumps=true,
    )
    is Err(CorruptedSave(_)),
  )
}

///|
test "mutating preview payload cannot change history or change the next commit" {
  let origin = @timeline_engine.GameTime::parse("2020-01-01 10:00").unwrap()
  let next = origin.try_add_days(1).unwrap()
  let rules : @timeline_engine.StoryRules[Int32, MutAction, Unit, Unit, Unit] = {
    origin,
    max_date: next.date(),
    story_id: "mutable.preview",
    rules_version: "1",
    max_jumps: Some(2),
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, a) {
      Ok({ duration_minutes: 5, committed_payload: a, })
    },
    apply_action: fn(w, _) { { world: w + 1, summary: "act", } },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("no observation") },
    can_arrive: fn(_, _) { Ok(()) },
  }
  let eng = @timeline_engine.TimelineEngine::start(
    rules,
    clone_action=Some(clone_mut_action),
  )
  let forward = eng.preview_jump_to_date(next.date()).unwrap()
  assert_eq(eng.jump_to_date(next.date()).unwrap(), forward)
  ignore(eng.act(Tagged(["original"], 5)).unwrap())
  let pre = eng.preview_jump_to_date(origin.date()).unwrap()
  match pre.pruned_actions[0].payload {
    Tagged(arr, _) => arr[0] = "changed"
  }
  assert_eq(eng.recent_actions(1)[0].payload, Tagged(["original"], 5))
  let actual = eng.jump_to_date(origin.date()).unwrap()
  assert_eq(actual.pruned_actions[0].payload, Tagged(["original"], 5))
  assert_eq(eng.clock_status().jumps_used, 2)
}

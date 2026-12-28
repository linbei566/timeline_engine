///|
/// Preview and failed arrival must leave even session-local fields unchanged.
/// Inspect telemetry before calling view(), which itself records a frontier hit.
fn check_minute_jump(
  eng : @timeline_engine.TimelineEngine[
    ToyWorld,
    ToyAction,
    ToyEvent,
    ToyMemory,
    ToyObs,
  ],
  target : @timeline_engine.GameTime,
) -> Result[
  @timeline_engine.StepReport[ToyAction, ToyMemory],
  @timeline_engine.EngineError,
] raise {
  let state = eng.view()
  let before = eng.save()
  let clock = eng.clock_status()
  let last = eng.last_step_report()
  let stats = eng.acceleration_stats()
  let preview = eng.preview_jump_to_time(target)
  assert_eq(eng.acceleration_stats(), stats)
  assert_eq(eng.clock_status(), clock)
  assert_eq(eng.last_step_report(), last)
  assert_eq(eng.save(), before)
  assert_eq(eng.view(), state)
  let precommit_stats = eng.acceleration_stats()
  let actual = eng.jump_to_time(target)
  assert_eq(actual, preview)
  if actual is Err(_) {
    assert_eq(eng.acceleration_stats(), precommit_stats)
    assert_eq(eng.clock_status(), clock)
    assert_eq(eng.last_step_report(), last)
    assert_eq(eng.save(), before)
    assert_eq(eng.view(), state)
  }
  actual
}

///|
test "minute checkpoint retains one event and refires a discarded ID on a different branch" {
  let origin = @timeline_engine.GameTime::new(2024, 2, 28, 23, 58).unwrap()
  let at = fn(i : Int64) { origin.try_add_minutes(i).unwrap() }
  let events : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = [
    { id: "a", at: at(1L), payload: Ping("prefix"), },
    { id: "z", at: at(3L), payload: Ping("static"), },
  ]
  let base = make_toy_rules(origin, at(5L).date(), [])
  let rules = {
    ..base,
    scheduled_events: fn(w) {
      if w.log.contains("act:old") {
        [{ id: "b", at: at(3L), payload: Ping("old"), }]
      } else {
        [{ id: "b", at: at(4L), payload: Ping("new"), }]
      }
    },
    can_arrive: fn(_, t) { if t == at(2L) { Err("blocked") } else { Ok(()) } },
  }
  let eng = @timeline_engine.TimelineEngine::start(
    rules,
    static_events=events,
    minute_jumps=true,
    max_time=Some(at(5L)),
  )
  eng.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(
      clone_toy_world,
      checkpoint_interval=1,
    ),
  )
  ignore(eng.act(DoWork("keep", 1)).unwrap())
  ignore(eng.act(DoWork("old", 1)).unwrap())
  ignore(eng.advance_seconds(137).unwrap())
  assert_eq(eng.view().fired_event_ids, ["a", "b", "z"])
  assert_true(check_minute_jump(eng, at(2L)) is Err(ArrivalBlocked(_)))
  let rewind = check_minute_jump(eng, at(1L)).unwrap()
  assert_eq(eng.acceleration_stats().checkpoint_hits, 1)
  assert_eq(eng.acceleration_stats().checkpoint_count, 1)
  assert_eq(rewind.invalidated_event_ids, ["b", "z"])
  assert_eq(rewind.pruned_actions[0].payload, DoWork("old", 1))
  assert_eq(eng.clock_status().carry_seconds, 0)
  ignore(eng.act(DoWork("new", 1)).unwrap())
  ignore(check_minute_jump(eng, at(5L)).unwrap())
  assert_eq(eng.view().fired_event_ids, ["a", "z", "b"])
  assert_eq(eng.world_snapshot().log, [
    "ev:a:prefix", "act:keep", "act:new", "ev:z:static", "ev:b:new",
  ])
  // Resume between the two events: the old suffix must not mask b or repeat z.
  let second = check_minute_jump(eng, at(3L)).unwrap()
  assert_eq(second.invalidated_event_ids, ["b"])
  assert_eq(eng.acceleration_stats().checkpoint_hits, 2)
  assert_eq(check_minute_jump(eng, at(4L)).unwrap().triggered_events[0].id, "b")
  assert_eq(eng.view().fired_event_ids, ["a", "z", "b"])
}

///|
test "generated minute traces: mixed jumps, actions, seconds and reload across four policies" {
  let origin = @timeline_engine.GameTime::new(2026, 12, 31, 23, 54).unwrap()
  let at = fn(i : Int64) { origin.try_add_minutes(i).unwrap() }
  let max_time = Some(at(24L))
  let orders : Array[@timeline_engine.SameMinuteOrder] = [
    AutoEventsFirst,
    ActionsFirst,
  ]
  let policies : Array[@timeline_engine.ActionCompletionPolicy] = [
    ApplyAtStart,
    ApplyAtCompletion,
  ]
  for same_minute_order in orders {
    for action_completion in policies {
      let policy : @timeline_engine.EnginePolicy = {
        ..@timeline_engine.EnginePolicy::default(),
        same_minute_order,
        action_completion,
      }
      let rules = make_toy_rules(
        origin,
        at(24L).date(),
        [
          { id: "b", at: at(3L), payload: Ping("early"), },
          { id: "d", at: at(6L), payload: Ping("midnight"), },
        ],
        policy~,
        blocked_after=Some(at(23L)),
      )
      let static_events : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = [
        { id: "a", at: at(3L), payload: Ping("early"), },
        { id: "c", at: at(6L), payload: Ping("midnight"), },
        { id: "e", at: at(20L), payload: Ping("late"), },
      ]
      let make = fn() {
        @timeline_engine.TimelineEngine::start(
          rules,
          static_events~,
          minute_jumps=true,
          max_time~,
        )
      }
      let plain = make()
      let cached = make()
      cached.enable_acceleration(
        @timeline_engine.AccelerationOptions::new(
          clone_toy_world,
          checkpoint_interval=2,
          max_checkpoints=4,
        ),
      )
      for eng in [plain, cached] {
        ignore(eng.act(DoWork("first", 3)).unwrap())
        let order = if action_completion == ApplyAtCompletion &&
          same_minute_order == AutoEventsFirst {
          ["ev:a:early", "ev:b:early", "act:first"]
        } else {
          ["act:first", "ev:a:early", "ev:b:early"]
        }
        assert_eq(eng.world_snapshot().log, order)
      }
      let mut seed = 173L
      for step = 0; step < 160; step = step + 1 {
        seed = seed * 48271L % 2147483647L
        match seed % 5L {
          0L | 1L => {
            let act : ToyAction = DoWork(
              step.to_string(),
              (seed / 5L % 5L).to_int(),
            )
            assert_eq(plain.act(act), cached.act(act))
          }
          2L => {
            let seconds = (seed / 7L % 184L).to_int()
            assert_eq(
              plain.advance_seconds(seconds),
              cached.advance_seconds(seconds),
            )
          }
          _ => {
            let t = at(seed / 5L % 27L - 1L)
            assert_eq(check_minute_jump(plain, t), check_minute_jump(cached, t))
          }
        }
        assert_engines_identical(plain, cached)
        assert_eq(plain.last_step_report(), cached.last_step_report())
        let restored = @timeline_engine.TimelineEngine::load(
          rules,
          cached.save(),
          static_events~,
          minute_jumps=true,
          max_time~,
        ).unwrap()
        // Adopt the validated load state directly so view() cannot mask a bad load
        // by rebuilding it from the action log.
        restored.enable_acceleration(
          @timeline_engine.AccelerationOptions::new(clone_toy_world),
        )
        assert_eq(restored.view(), cached.view())
      }
    }
  }
}

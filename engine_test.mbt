///|
/// Core library black-box unit tests (completely domain-agnostic).

///|
#derive(Eq, Debug)
struct ToyWorld {
  log : Array[String]
  counter : Int32
  blocked_after : @timeline_engine.GameTime?
}

///|
#derive(Eq, Debug)
enum ToyAction {
  DoWork(String, Int32)
}

///|
#derive(Eq, Debug)
enum ToyEvent {
  Ping(String)
}

///|
#derive(Eq, Debug)
enum ToyMemory {
  Remembered(String)
}

///|
#derive(Eq, Debug)
enum ToyObs {
  Peek
}

///|
fn clone_log(src : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < src.length(); i = i + 1 {
    out.push(src[i])
  }
  out
}

///|
fn make_toy_rules(
  origin : @timeline_engine.GameTime,
  max_date : @timeline_engine.CalendarDate,
  events : Array[@timeline_engine.ScheduledEvent[ToyEvent]],
  max_jumps~ : Int32? = None,
  blocked_after~ : @timeline_engine.GameTime? = None,
  policy~ : @timeline_engine.EnginePolicy = @timeline_engine.EnginePolicy::default(),
) -> @timeline_engine.StoryRules[
  ToyWorld,
  ToyAction,
  ToyEvent,
  ToyMemory,
  ToyObs,
] {
  {
    story_id: "core.toy",
    rules_version: "1.0.0",
    origin,
    max_date,
    max_jumps,
    policy,
    initial_world: fn() { { log: [], counter: 0, blocked_after, } },
    scheduled_events: fn(_w) { events },
    apply_event: fn(w, ev) {
      let l = clone_log(w.log)
      match ev.payload {
        Ping(tag) => l.push("ev:" + ev.id + ":" + tag)
      }
      { world: { ..w, log: l, counter: w.counter + 1, }, summary: ev.id, }
    },
    prepare_action: fn(_w, _now, act) {
      match act {
        DoWork(label, mins) =>
          Ok({ duration_minutes: mins, committed_payload: DoWork(label, mins), })
      }
    },
    apply_action: fn(w, rec) {
      let l = clone_log(w.log)
      match rec.payload {
        DoWork(label, _) => l.push("act:" + label)
      }
      { world: { ..w, log: l, counter: w.counter + 10, }, summary: "done", }
    },
    collect_live_memories: fn(_w, rec) {
      match rec.payload {
        DoWork(label, _) => [Remembered(label)]
      }
    },
    observe_world: fn(w, _now, _obs) {
      Ok({
        summary: "count=" + w.counter.to_string(),
        fact_id: "peek:" + w.counter.to_string(),
        memories: [],
      })
    },
    can_arrive: fn(w, target) {
      match w.blocked_after {
        Some(limit) =>
          if target >= limit {
            Err("arrival_blocked")
          } else {
            Ok(())
          }
        None => Ok(())
      }
    },
  }
}

///|
test "calendar validation, leap years, cross-year and epoch roundtrip" {
  assert_true(@timeline_engine.CalendarDate::new(2024, 2, 29) is Some(_))
  assert_true(@timeline_engine.CalendarDate::new(2026, 2, 29) is None)
  assert_true(@timeline_engine.CalendarDate::new(2000, 2, 29) is Some(_))
  assert_true(@timeline_engine.CalendarDate::new(2100, 2, 29) is None)
  assert_true(@timeline_engine.CalendarDate::new(2026, 4, 31) is None)
  assert_true(@timeline_engine.CalendarDate::new(2026, 13, 1) is None)
  let leap = @timeline_engine.CalendarDate::new(2024, 2, 29).unwrap()
  assert_eq(
    @timeline_engine.CalendarDate::try_from_epoch_days(leap.to_epoch_days()).unwrap(),
    leap,
  )
  let year_end = @timeline_engine.GameTime::new(2026, 12, 31, 23, 50).unwrap()
  let next_year = year_end.try_add_minutes(25L).unwrap()
  assert_eq(next_year.format(), "2027-01-01 00:15")
  assert_eq(
    @timeline_engine.GameTime::try_from_epoch_minutes(
      next_year.to_epoch_minutes(),
    ).unwrap(),
    next_year,
  )
  assert_eq(
    @timeline_engine.CalendarDate::parse("2024-02-29").unwrap().format(),
    "2024-02-29",
  )
  assert_true(@timeline_engine.CalendarDate::parse("2026-02-29") is None)
}

///|
test "same-minute event ordering and configurable policy" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let t10 = @timeline_engine.GameTime::new(2020, 1, 1, 10, 10).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let events : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = [
    { id: "b_second", at: t10, payload: Ping("B"), },
    { id: "a_first", at: t10, payload: Ping("A"), },
  ]
  // Default: AutoEventsFirst (sorted by stable id), then action
  let eng1 = @timeline_engine.TimelineEngine::start(
    make_toy_rules(origin, max_d, events),
  )
  assert_true(eng1.act(DoWork("work", 10)) is Ok(_))
  assert_eq(eng1.view().world.log, ["ev:a_first:A", "ev:b_second:B", "act:work"])
  // Alternate policy: ActionsFirst on the same minute
  let alt_policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    same_minute_order: ActionsFirst,
  }
  let eng2 = @timeline_engine.TimelineEngine::start(
    make_toy_rules(origin, max_d, events, policy=alt_policy),
  )
  assert_true(eng2.act(DoWork("work", 10)) is Ok(_))
  assert_eq(eng2.view().world.log, ["act:work", "ev:a_first:A", "ev:b_second:B"])
}

///|
test "sub-minute carry seconds and read-only view/observe do not advance clock" {
  let origin = @timeline_engine.GameTime::new(2020, 5, 1, 16, 50).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let ev1 = @timeline_engine.GameTime::new(2020, 5, 1, 17, 0).unwrap()
  let ev2 = @timeline_engine.GameTime::new(2020, 5, 1, 17, 8).unwrap()
  let events : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = [
    { id: "msg_1", at: ev1, payload: Ping("m1"), },
    { id: "msg_2", at: ev2, payload: Ping("m2"), },
  ]
  // Single 22-minute call
  let e_whole = @timeline_engine.TimelineEngine::start(
    make_toy_rules(origin, max_d, events),
  )
  assert_true(e_whole.advance_minutes(22) is Ok(_))
  assert_eq(e_whole.view().current_time.format(), "2020-05-01 17:12")
  assert_eq(e_whole.view().world.log, ["ev:msg_1:m1", "ev:msg_2:m2"])
  // Segmented seconds adding up to 22m 35s (600s + 450s + 305s = 1355s = 22m35s)
  let e_seg = @timeline_engine.TimelineEngine::start(
    make_toy_rules(origin, max_d, events),
  )
  assert_true(e_seg.advance_seconds(600) is Ok(_)) // 17:00
  assert_eq(e_seg.view().world.log, ["ev:msg_1:m1"])
  assert_true(e_seg.advance_seconds(450) is Ok(_)) // +7m30s -> 17:07, carry 30s
  assert_eq(e_seg.view().current_time.format(), "2020-05-01 17:07")
  assert_eq(e_seg.view().carry_seconds, 30)
  assert_eq(e_seg.view().world.log, ["ev:msg_1:m1"])
  assert_true(e_seg.advance_seconds(305) is Ok(_)) // +5m5s + 30s = +5m35s -> 17:12, carry 35s
  assert_eq(e_seg.view().current_time.format(), "2020-05-01 17:12")
  assert_eq(e_seg.view().carry_seconds, 35)
  assert_eq(e_seg.view().world.log, ["ev:msg_1:m1", "ev:msg_2:m2"])
  // Reading / observing does not advance time or carry_seconds
  let _ = e_seg.view()
  assert_true(e_seg.observe(Peek) is Ok(_))
  assert_eq(e_seg.view().current_time.format(), "2020-05-01 17:12")
  assert_eq(e_seg.view().carry_seconds, 35)
}

///|
test "transactional jump failure preserves state and save snapshot verbatim" {
  let origin = @timeline_engine.GameTime::new(2020, 6, 10, 14, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 12, 31).unwrap()
  let dead_at = @timeline_engine.GameTime::new(2023, 1, 1, 0, 0).unwrap()
  let rules = make_toy_rules(
    origin,
    max_d,
    [],
    max_jumps=Some(1),
    blocked_after=Some(dead_at),
  )
  let eng = @timeline_engine.TimelineEngine::start(rules)
  assert_true(eng.advance_minutes(30) is Ok(_)) // 2020-06-10 14:30
  let snap_before = eng.save()
  // Invalid date
  assert_true(eng.jump_to_ymd(2021, 2, 29) is Err(InvalidDate(_)))
  assert_eq(eng.save(), snap_before)
  // Before origin
  assert_true(eng.jump_to_ymd(2020, 6, 9) is Err(BeforeOrigin))
  assert_eq(eng.save(), snap_before)
  // After max date
  assert_true(eng.jump_to_ymd(2026, 1, 1) is Err(AfterMaxDate))
  assert_eq(eng.save(), snap_before)
  // Arrival blocked (e.g. deceased)
  assert_true(eng.jump_to_ymd(2024, 5, 1) is Err(ArrivalBlocked(_)))
  assert_eq(eng.save(), snap_before)
  // Same day NoOp does not consume jump
  assert_true(eng.jump_to_ymd(2020, 6, 10) is Ok(rep) && !rep.jump_consumed)
  assert_eq(eng.save(), snap_before)
  // Consume the single allowed jump
  assert_true(eng.jump_to_ymd(2021, 6, 10) is Ok(rep) && rep.jump_consumed)
  assert_eq(eng.view().jumps_used, 1)
  let snap_after_one = eng.save()
  // Exhausted jumps
  assert_true(eng.jump_to_ymd(2020, 6, 11) is Err(NoJumpsRemaining))
  assert_eq(eng.save(), snap_after_one)
}

///|
test "save/load isolation, version validation, and corrupted save rejection" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let rules = make_toy_rules(origin, max_d, [])
  let eng = @timeline_engine.TimelineEngine::start(rules)
  assert_true(eng.act(DoWork("alpha", 15)) is Ok(_))
  let save_a = eng.save()
  // Continue mutating original session; save_a must stay unaffected
  assert_true(eng.act(DoWork("beta", 15)) is Ok(_))
  assert_eq(save_a.active_actions.length(), 1)
  // Load save_a into a fresh session and mutate it; save_a must remain untouched
  let loaded = @timeline_engine.TimelineEngine::load(rules, save_a).unwrap()
  assert_eq(loaded.view().world.log, ["act:alpha"])
  assert_true(loaded.act(DoWork("gamma", 10)) is Ok(_))
  assert_eq(save_a.active_actions.length(), 1)
  // Reject mismatched format_version, story_id, rules_version, and corrupted timestamps
  let bad_fmt = { ..save_a, format_version: 999, }
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, bad_fmt)
    is Err(SaveVersionMismatch(_)),
  )
  let bad_story = { ..save_a, story_id: "other.story", }
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, bad_story)
    is Err(SaveStoryMismatch(_)),
  )
  let bad_rules = { ..save_a, rules_version: "9.9.9", }
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, bad_rules)
    is Err(SaveVersionMismatch(_)),
  )
  let bad_carry = { ..save_a, carry_seconds: 75, }
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, bad_carry)
    is Err(CorruptedSave(_)),
  )
}

///|
test "review: ActionsFirst must preserve events already observed before zero minute action" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    same_minute_order: ActionsFirst,
  }
  let r = make_toy_rules(
    t,
    max,
    [{ id: "a", at: t.try_add_minutes(10L).unwrap(), payload: Ping("A"), }],
    policy~,
  )
  let e = @timeline_engine.TimelineEngine::start(r)
  ignore(e.advance_minutes(10).unwrap())
  ignore(e.act(DoWork("now", 0)).unwrap())
  let loaded = @timeline_engine.TimelineEngine::load(r, e.save()).unwrap()
  assert_eq(loaded.view().world.log, e.view().world.log)
  assert_eq(loaded.view().world.log, ["ev:a:A", "act:now"])
}

///|
test "review: dynamic events cannot retroactively fire on load" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let base = make_toy_rules(t, max, [])
  let r = {
    ..base,
    scheduled_events: fn(w) {
      if w.counter >= 10 {
        [{ id: "a", at: t.try_add_minutes(5L).unwrap(), payload: Ping("A"), }]
      } else {
        []
      }
    },
  }
  let e = @timeline_engine.TimelineEngine::start(r)
  ignore(e.act(DoWork("later", 10)).unwrap())
  ignore(e.advance_minutes(1).unwrap())
  let loaded = @timeline_engine.TimelineEngine::load(r, e.save()).unwrap()
  assert_eq(loaded.view().world.log, e.view().world.log)
  assert_eq(loaded.view().world.log, ["act:later"])
}

///|
test "ActionsFirst interleaved same-minute timed action -> event -> zero-minute action matches replay" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    same_minute_order: ActionsFirst,
  }
  let r = make_toy_rules(
    t,
    max,
    [{ id: "a", at: t.try_add_minutes(10L).unwrap(), payload: Ping("A"), }],
    policy~,
  )
  let e = @timeline_engine.TimelineEngine::start(r)
  ignore(e.act(DoWork("timed", 10)).unwrap())
  ignore(e.act(DoWork("after_ev", 0)).unwrap())
  assert_eq(e.view().world.log, ["act:timed", "ev:a:A", "act:after_ev"])
  let loaded = @timeline_engine.TimelineEngine::load(r, e.save()).unwrap()
  assert_eq(loaded.view().world.log, e.view().world.log)
}

///|
test "review: rejected arrival cannot change a mutable world" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let base = make_toy_rules(
    t,
    max,
    [{ id: "a", at: t.try_add_minutes(10L).unwrap(), payload: Ping("A"), }],
    blocked_after=Some(t.try_add_minutes(15L).unwrap()),
  )
  let r = {
    ..base,
    apply_event: fn(w, _ev) {
      w.log.push("leak")
      { world: w, summary: "new event", }
    },
  }
  let e = @timeline_engine.TimelineEngine::start(r)
  assert_true(e.jump_to_ymd(2020, 1, 2) is Err(ArrivalBlocked(_)))
  assert_eq(e.view().world.log.length(), 0)
}

///|
test "review: mutating a returned view must not affect engine" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let e = @timeline_engine.TimelineEngine::start(make_toy_rules(t, max, []))
  e.view().world.log.push("external")
  assert_eq(e.view().world.log.length(), 0)
}

///|
test "review: empty history must still reject zero next_seq" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let r = make_toy_rules(t, max, [])
  let e = @timeline_engine.TimelineEngine::start(r)
  let data = { ..e.save(), next_seq: 0, }
  assert_true(
    @timeline_engine.TimelineEngine::load(r, data) is Err(CorruptedSave(_)),
  )
}

///|
test "load rejects mismatched max_jumps quota and mismatched policy" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let limited_rules = make_toy_rules(t, max, [], max_jumps=Some(1))
  let unlimited_rules = make_toy_rules(t, max, [], max_jumps=None)
  let e = @timeline_engine.TimelineEngine::start(limited_rules)
  ignore(e.jump_to_ymd(2020, 1, 2).unwrap())
  let saved = e.save()
  assert_true(
    @timeline_engine.TimelineEngine::load(unlimited_rules, saved)
    is Err(SaveVersionMismatch(_)),
  )
  let alt_policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    same_minute_order: ActionsFirst,
  }
  let alt_rules = make_toy_rules(
    t,
    max,
    [],
    max_jumps=Some(1),
    policy=alt_policy,
  )
  assert_true(
    @timeline_engine.TimelineEngine::load(alt_rules, saved)
    is Err(SaveVersionMismatch(_)),
  )
}

///|
test "review: public date API rejects Feb 30" {
  let t = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2030, 12, 31).unwrap()
  let e = @timeline_engine.TimelineEngine::start(make_toy_rules(t, max, []))
  assert_true(
    e.jump_to_date({ year: 2020, month: 2, day: 30, }) is Err(InvalidDate(_)),
  )
}

///|
test "audit: tampered after_minute_events flag is rejected by load" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2100, 12, 31).unwrap()
  let rules = make_toy_rules(origin, max, [
    { id: "e", at: origin.try_add_minutes(10L).unwrap(), payload: Ping("E"), },
  ])
  let eng = @timeline_engine.TimelineEngine::start(rules)
  assert_true(eng.act(DoWork("work", 10)) is Ok(_))
  assert_eq(eng.view().world.log, ["ev:e:E", "act:work"])
  let good = eng.save()
  let bad_rec = { ..good.active_actions[0], after_minute_events: false, }
  let bad = { ..good, active_actions: [bad_rec], }
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, bad) is Err(CorruptedSave(_)),
  )
}

///|
test "audit: ApplyAtStart mid-action rewind followed by new action reloads cleanly" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2100, 12, 31).unwrap()
  let policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    action_completion: ApplyAtStart,
  }
  let rules = make_toy_rules(origin, max, [], policy~)
  let eng = @timeline_engine.TimelineEngine::start(rules)
  assert_true(eng.act(DoWork("long", 1440)) is Ok(_))
  assert_true(eng.jump_to_date(origin.date()) is Ok(_))
  assert_true(eng.act(DoWork("short", 0)) is Ok(_))
  let saved = eng.save()
  assert_eq(saved.active_actions.length(), 2)
  let reloaded = @timeline_engine.TimelineEngine::load(rules, saved).unwrap()
  assert_eq(reloaded.view().world.log, eng.view().world.log)
  assert_eq(reloaded.view().world.log, ["act:long", "act:short"])
}

///|
test "audit: next_seq max Int32 guard prevents overflow and poisoned save" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2100, 12, 31).unwrap()
  let rules = make_toy_rules(origin, max, [])
  let eng = @timeline_engine.TimelineEngine::start(rules)
  assert_true(eng.act(DoWork("a", 0)) is Ok(_))
  let maxed = { ..eng.save(), next_seq: 2147483647, }
  let loaded = @timeline_engine.TimelineEngine::load(rules, maxed).unwrap()
  assert_true(loaded.act(DoWork("b", 0)) is Err(ActionRejected(_)))
  // Save remains reloadable and clean
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, loaded.save()) is Ok(_),
  )
}

///|
test "audit: advance_seconds large positive input does not overflow to NegativeDuration" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2100, 12, 31).unwrap()
  let eng = @timeline_engine.TimelineEngine::start(
    make_toy_rules(origin, max, []),
  )
  assert_true(eng.advance_seconds(50) is Ok(_))
  // 2147483647 seconds is ~68 years -> valid forward advance within 2100-12-31, never NegativeDuration
  let res = eng.advance_seconds(2147483647)
  assert_true(res is Ok(_))
  assert_true(eng.view().current_time > origin)
  // Now exceeding 2100-12-31 cleanly yields AfterMaxDate
  assert_true(eng.advance_seconds(2147483647) is Err(AfterMaxDate))
}

///|
test "audit: rejected prepare_action cannot mutate live engine world" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2100, 12, 31).unwrap()
  let base = make_toy_rules(origin, max, [])
  let rules = {
    ..base,
    prepare_action: fn(w, _now, act) {
      match act {
        DoWork("reject", _) => {
          w.log.push("leaked")
          Err("reject")
        }
        DoWork("gate", _) =>
          if w.log.length() > 0 {
            Ok({ duration_minutes: 0, committed_payload: act, })
          } else {
            Err("clean world rejects")
          }
        DoWork(_, mins) =>
          Ok({ duration_minutes: mins, committed_payload: act, })
      }
    },
  }
  let eng = @timeline_engine.TimelineEngine::start(rules)
  assert_true(eng.act(DoWork("reject", 0)) is Err(ActionRejected(_)))
  assert_eq(eng.view().world.log, [])
  // Subsequent action must still see a clean world and be rejected
  assert_true(eng.act(DoWork("gate", 0)) is Err(ActionRejected(_)))
}

///|
test "audit: checked calendar arithmetic guards invalid structs and extreme epoch boundaries" {
  let bad_d : @timeline_engine.CalendarDate = { year: 2020, month: 2, day: 30, }
  assert_true(bad_d.try_add_days(1) is None)
  assert_true(
    @timeline_engine.CalendarDate::try_from_epoch_days(9223372036854775807L)
    is None,
  )
  assert_true(
    @timeline_engine.GameTime::try_from_epoch_minutes(9223372036854775807L)
    is None,
  )
  let g0 = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  assert_true(g0.try_with_date(bad_d) is None)
  let min_t = @timeline_engine.GameTime::new(1, 1, 1, 0, 0).unwrap()
  assert_true(min_t.try_add_minutes(-1L) is None)
  let max_t = @timeline_engine.GameTime::new(9999, 12, 31, 23, 59).unwrap()
  assert_true(max_t.try_add_minutes(1L) is None)
}

///|
test "audit2: ApplyAtStart load rejects forged action completing after rules.max_date" {
  let origin = @timeline_engine.GameTime::new(2020, 1, 1, 10, 0).unwrap()
  let max = @timeline_engine.CalendarDate::new(2020, 1, 10).unwrap()
  let policy : @timeline_engine.EnginePolicy = {
    ..@timeline_engine.EnginePolicy::default(),
    action_completion: ApplyAtStart,
  }
  let rules = make_toy_rules(origin, max, [], policy~)
  let live = @timeline_engine.TimelineEngine::start(rules)
  // Completing on 2020-01-11 (max_date + 1) is rejected live
  assert_true(live.act(DoWork("over", 14400)) is Err(AfterMaxDate))
  // Forged SaveData with completed_at = 2020-01-11 10:00 must also be rejected on load
  let bad_rec : @timeline_engine.ActionRecord[ToyAction] = {
    seq: 1,
    started_at: origin,
    completed_at: origin.try_add_minutes(14400L).unwrap(),
    payload: DoWork("over", 14400),
    after_minute_events: true,
  }
  let forged : @timeline_engine.SaveData[ToyAction, ToyMemory] = {
    format_version: @timeline_engine.current_save_format_version,
    story_id: "core.toy",
    rules_version: "1.0.0",
    max_jumps: None,
    policy,
    current_time: origin,
    carry_seconds: 0,
    next_seq: 2,
    active_actions: [bad_rec],
    memories: [],
    jumps_used: 0,
  }
  assert_true(
    @timeline_engine.TimelineEngine::load(rules, forged)
    is Err(CorruptedSave(_)),
  )
  // Exact boundary completing on 2020-01-10 10:00 (== max_date) is accepted both live and on load
  assert_true(live.act(DoWork("exact", 12960)) is Ok(_))
  assert_true(live.jump_to_date(origin.date()) is Ok(_))
  let reloaded = @timeline_engine.TimelineEngine::load(rules, live.save()).unwrap()
  assert_eq(reloaded.view().world.log, ["act:exact"])
}

///|
test "fuzz: 9999-12-31 23:59 dynamic same-minute event never fires retroactively on view/load" {
  let origin = @timeline_engine.GameTime::new(9999, 12, 31, 23, 50).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(9999, 12, 31).unwrap()
  let end_t = @timeline_engine.GameTime::new(9999, 12, 31, 23, 59).unwrap()
  let base = make_toy_rules(origin, max_d, [])
  let rules = {
    ..base,
    scheduled_events: fn(w) {
      if w.counter >= 9 {
        [{ id: "e_end_dyn", at: end_t, payload: Ping("END"), }]
      } else {
        []
      }
    },
  }
  let eng = @timeline_engine.TimelineEngine::start(rules)
  let rep = eng.act(DoWork("at_end", 9)).unwrap()
  assert_eq(rep.triggered_events.length(), 0)
  assert_eq(eng.view().world.log, ["act:at_end"])
  let loaded = @timeline_engine.TimelineEngine::load(rules, eng.save()).unwrap()
  assert_eq(loaded.view().world.log, ["act:at_end"])
}

///|
test "fuzz: all 16 EnginePolicy combinations maintain exact live vs save/load replay parity" {
  let orders : Array[@timeline_engine.SameMinuteOrder] = [
    AutoEventsFirst,
    ActionsFirst,
  ]
  let same_days : Array[@timeline_engine.SameDayJumpPolicy] = [NoOp, Reject]
  let before_origs : Array[@timeline_engine.BeforeOriginPolicy] = [
    Unreachable,
    ClampToOrigin,
  ]
  let completions : Array[@timeline_engine.ActionCompletionPolicy] = [
    ApplyAtCompletion,
    ApplyAtStart,
  ]
  let origin = @timeline_engine.GameTime::new(2025, 1, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 1, 20).unwrap()
  let t10 = @timeline_engine.GameTime::new(2025, 1, 1, 10, 10).unwrap()
  let t20 = @timeline_engine.GameTime::new(2025, 1, 1, 10, 20).unwrap()
  let t_past = @timeline_engine.GameTime::new(2025, 1, 1, 10, 5).unwrap()
  let t_day2 = @timeline_engine.GameTime::new(2025, 1, 2, 10, 0).unwrap()
  let mut combo = 0
  for oi = 0; oi < orders.length(); oi = oi + 1 {
    for si = 0; si < same_days.length(); si = si + 1 {
      for bi = 0; bi < before_origs.length(); bi = bi + 1 {
        for ci = 0; ci < completions.length(); ci = ci + 1 {
          combo = combo + 1
          let policy : @timeline_engine.EnginePolicy = {
            same_minute_order: orders[oi],
            same_day_jump: same_days[si],
            before_origin: before_origs[bi],
            action_completion: completions[ci],
          }
          let base = make_toy_rules(origin, max_d, [], policy~)
          let rules = {
            ..base,
            scheduled_events: fn(w) {
              let evs : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = [
                { id: "e1", at: t10, payload: Ping("1"), },
                { id: "e2", at: t20, payload: Ping("2"), },
                { id: "e3", at: t_day2, payload: Ping("3"), },
              ]
              if w.counter >= 10 {
                evs.push({ id: "e_past_dyn", at: t_past, payload: Ping("P"), })
              }
              evs
            },
          }
          let eng = @timeline_engine.TimelineEngine::start(rules)
          let mut seed = 10007 + combo * 97
          for step = 0; step < 30; step = step + 1 {
            seed = ((seed.to_int64() * 1103515245L + 12345L) & 0x7FFFFFFFL).to_int()
            let op = seed % 5
            let snap = eng.save()
            let ok = match op {
              0 => {
                let durs : Array[Int32] = [0, 5, 10, 15, 60, 1440]
                let dur = durs[seed / 5 % durs.length()]
                eng.act(DoWork("s" + step.to_string(), dur)) is Ok(_)
              }
              1 => eng.advance_minutes(seed / 5 % 25) is Ok(_)
              2 => eng.advance_seconds(seed / 5 % 130) is Ok(_)
              3 => eng.jump_to_ymd(2025, 1, 1 + seed / 5 % 18) is Ok(_)
              _ => eng.jump_to_ymd(2024, 12, 31) is Ok(_)
            }
            if !ok {
              assert_eq(eng.save(), snap)
            }
            let loaded = @timeline_engine.TimelineEngine::load(
              rules,
              eng.save(),
            ).unwrap()
            let lv = eng.view()
            let rv = loaded.view()
            assert_eq(lv.world, rv.world)
            assert_eq(lv.fired_event_ids, rv.fired_event_ids)
            assert_eq(lv.current_time, rv.current_time)
            assert_eq(lv.active_actions, rv.active_actions)
            assert_eq(lv.memories, rv.memories)
            assert_eq(lv.jumps_used, rv.jumps_used)
            assert_eq(lv.carry_seconds, rv.carry_seconds)
          }
        }
      }
    }
  }
}

///|
test "final_audit: try_start rejects invalid StoryRules, load rejects uncanonical committed_payload, and O(1) counts match" {
  let valid_origin = @timeline_engine.GameTime::new(2025, 1, 1, 10, 0).unwrap()
  let valid_max = @timeline_engine.CalendarDate::new(2025, 12, 31).unwrap()
  let bad_origin : @timeline_engine.GameTime = {
    year: 2020,
    month: 2,
    day: 30,
    hour: 10,
    minute: 0,
  }
  // 1. try_start rejects invalid origin, origin > max_date, and negative max_jumps
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      make_toy_rules(bad_origin, valid_max, []),
    )
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      make_toy_rules(
        valid_origin,
        @timeline_engine.CalendarDate::new(2024, 12, 31).unwrap(),
        [],
      ),
    )
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @timeline_engine.TimelineEngine::try_start(
      make_toy_rules(valid_origin, valid_max, [], max_jumps=Some(-1)),
    )
    is Err(CorruptedSave(_)),
  )

  // 2. load rejects uncanonical payload when prepare_action normalizes committed_payload
  let base = make_toy_rules(valid_origin, valid_max, [])
  let norm_rules = {
    ..base,
    prepare_action: fn(_w, _now, act) {
      match act {
        DoWork(label, mins) => {
          let trimmed = label.trim().to_owned()
          if trimmed == "" {
            Err("empty label")
          } else {
            Ok({
              duration_minutes: mins,
              committed_payload: DoWork(trimmed, mins),
            })
          }
        }
      }
    },
  }
  let eng = @timeline_engine.TimelineEngine::try_start(norm_rules).unwrap()
  assert_eq(eng.active_action_count(), 0)
  assert_eq(eng.memory_count(), 0)
  assert_true(eng.act(DoWork("  sword  ", 0)) is Ok(_))
  assert_eq(eng.active_action_count(), 1)
  assert_eq(eng.memory_count(), 1)
  assert_eq(eng.view().world.log, ["act:sword"])
  // Forged SaveData with un-trimmed "  sword  " must be rejected by load()
  let saved = eng.save()
  let forged_rec = {
    ..saved.active_actions[0],
    payload: DoWork("  sword  ", 0),
  }
  let forged = { ..saved, active_actions: [forged_rec], }
  assert_true(
    @timeline_engine.TimelineEngine::load(norm_rules, forged)
    is Err(CorruptedSave(_)),
  )
  // Valid canonical save reloads cleanly
  assert_true(@timeline_engine.TimelineEngine::load(norm_rules, saved) is Ok(_))

  // 3. EngineError::to_message and calendar negative pad2 sanity
  assert_true(
    @timeline_engine.EngineError::AfterMaxDate.to_message().length() > 0,
  )
  let neg_d : @timeline_engine.CalendarDate = { year: -5, month: -1, day: -2, }
  assert_eq(neg_d.format(), "-5--1--2")
}

///|
test "final_audit: 1000 dense same-minute events settle deterministically via O(1) fired_set lookup" {
  let origin = @timeline_engine.GameTime::new(2025, 1, 1, 10, 0).unwrap()
  let max_d = @timeline_engine.CalendarDate::new(2025, 12, 31).unwrap()
  let t1 = origin.try_add_minutes(1L).unwrap()
  let evs : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = []
  for i = 0; i < 1000; i = i + 1 {
    let id = "ev_" + i.to_string()
    evs.push({ id, at: t1, payload: Ping(id), })
  }
  let rules = make_toy_rules(origin, max_d, evs)
  let eng = @timeline_engine.TimelineEngine::try_start(rules).unwrap()
  let rep = eng.advance_minutes(1).unwrap()
  assert_eq(rep.triggered_events.length(), 1000)
  assert_eq(eng.view().fired_event_ids.length(), 1000)
}

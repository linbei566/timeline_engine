///|
/// Whitebox defense-in-depth tests for package-internal invalid `CalendarDate`/`GameTime` structs.
/// External packages cannot construct invalid `CalendarDate`/`GameTime` literals at compile time
/// because both types are read-only `pub struct`s in v0.3.0; these package-internal tests verify
/// that internal validation layers still guard against invalid structs.

///|
test "wb: internal checked calendar APIs reject invalid raw struct literals" {
  let bad_d : CalendarDate = { year: 2020, month: 2, day: 30, }
  assert_false(bad_d.is_valid())
  assert_true(bad_d.try_add_days(1) is None)
  assert_true(bad_d.try_weekday() is None)

  let g0 = GameTime::new(2020, 1, 1, 10, 0).unwrap()
  assert_true(g0.try_with_date(bad_d) is None)

  let bad_t : GameTime = { year: 2020, month: 2, day: 30, hour: 10, minute: 0, }
  assert_false(bad_t.is_valid())
  assert_true(bad_t.try_add_minutes(1L) is None)
  assert_true(bad_t.try_add_days(1) is None)

  let neg_d : CalendarDate = { year: -5, month: -1, day: -2, }
  assert_false(neg_d.is_valid())
  assert_eq(neg_d.format(), "-5--1--2")
}

///|
test "wb: engine jump_to_date and try_start still guard invalid internal date/time structs" {
  let valid_origin = GameTime::new(2025, 1, 1, 10, 0).unwrap()
  let valid_max = CalendarDate::new(2025, 12, 31).unwrap()
  let bad_origin : GameTime = {
    year: 2020,
    month: 2,
    day: 30,
    hour: 10,
    minute: 0,
  }
  let make_rules = fn(
    origin : GameTime,
  ) -> StoryRules[Int32, Int32, Int32, Int32, Int32] {
    {
      story_id: "wb.calendar",
      rules_version: "1.0.0",
      origin,
      max_date: valid_max,
      max_jumps: None,
      policy: EnginePolicy::default(),
      initial_world: fn() { 0 },
      scheduled_events: fn(_) { [] },
      apply_event: fn(w, _ev) { { world: w, summary: "", } },
      prepare_action: fn(_w, _at, a) {
        Ok({ duration_minutes: 0, committed_payload: a, })
      },
      apply_action: fn(w, _rec) { { world: w, summary: "", } },
      collect_live_memories: fn(_w, _rec) { [] },
      observe_world: fn(_w, _at, _o) {
        Ok({ summary: "", fact_id: "wb", memories: [], })
      },
      can_arrive: fn(_w, _at) { Ok(()) },
    }
  }
  assert_true(
    TimelineEngine::try_start(make_rules(bad_origin)) is Err(CorruptedSave(_)),
  )
  let eng = TimelineEngine::start(make_rules(valid_origin))
  assert_true(
    eng.jump_to_date({ year: 2020, month: 2, day: 30, }) is Err(InvalidDate(_)),
  )
}

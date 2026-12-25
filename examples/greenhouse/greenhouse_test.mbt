///|
/// Tests for Scenario 2: Greenhouse Watering (zero core changes).

///|
test "greenhouse: unwatered plant wilts on day 3; rewind to day 1 and open valve saves it" {
  let eng = @greenhouse.start_greenhouse_session()
  assert_eq(eng.view().current_time.format(), "2026-04-01 08:00")
  // Advance to 13:00 on day 1 so jumping to day 3 lands at 13:00 (after 12:00 settlement)
  assert_true(eng.act(WaitHours(5)) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2026-04-01 13:00")

  // Jump straight to Day 3 without opening the valve -> plant wilts
  assert_true(eng.jump_to_ymd(2026, 4, 3) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2026-04-03 13:00")
  assert_eq(eng.view().world.plant, Wilted)
  assert_true(eng.observe(InspectPlant) is Ok(_))
  assert_eq(eng.view().memories, [SawPlantOutcome(Wilted)])

  // Rewind to Day 1 -> open valve -> jump back to Day 3 -> plant thrives!
  assert_true(eng.jump_to_ymd(2026, 4, 1) is Ok(_))
  assert_eq(eng.view().world.plant, Seedling)
  assert_false(eng.view().world.valve_open)
  assert_true(eng.act(OpenValve) is Ok(_))
  assert_true(eng.jump_to_ymd(2026, 4, 3) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2026-04-03 13:05")
  assert_eq(eng.view().world.plant, Thriving)
  assert_true(eng.observe(InspectPlant) is Ok(_))
  // Protagonist remembers seeing both the wilted timeline and the thriving timeline
  assert_eq(eng.view().memories, [
    SawPlantOutcome(Wilted),
    SawPlantOutcome(Thriving),
  ])
}

///|
test "greenhouse: jumping exactly onto settlement minute triggers day3_settlement" {
  let eng = @greenhouse.start_greenhouse_session()
  assert_true(eng.act(WaitHours(4)) is Ok(_)) // 2026-04-01 12:00
  assert_true(eng.act(OpenValve) is Ok(_)) // 12:05 -> wait: test exact 12:00 without valve
  let eng2 = @greenhouse.start_greenhouse_session()
  assert_true(eng2.act(WaitHours(4)) is Ok(_)) // 2026-04-01 12:00
  let rep = eng2.jump_to_ymd(2026, 4, 3).unwrap() // lands at exact 2026-04-03 12:00
  assert_eq(eng2.view().current_time.format(), "2026-04-03 12:00")
  assert_eq(rep.triggered_events.length(), 2)
  assert_eq(rep.triggered_events[1].id, "day3_settlement")
  assert_eq(eng2.view().world.plant, Wilted)
  let _ = eng
}

///|
test "audit: huge WaitHours rejected instead of wrapping to zero or 44 minutes" {
  let eng = @greenhouse.start_greenhouse_session()
  assert_eq(eng.static_event_count(), 2)
  assert_true(eng.act(WaitHours(1073741824)) is Err(ActionRejected(_)))
  assert_true(eng.act(WaitHours(71582789)) is Err(ActionRejected(_)))
}

///|
/// Full acceptance tests for the Time Capsule story module.

///|
test "full section-2 walkthrough: apple route -> pear route -> load B -> load A" {
  let rules = @time_capsule.capsule_story_rules()
  let eng = @engine.TimelineEngine::start(rules)
  assert_eq(eng.view().current_time.format(), "2012-07-27 14:00")
  assert_eq(eng.view().jumps_used, 0)

  // Save Slot A before doing anything
  let save_a = eng.save()

  // Sleep 1 day -> 2012-07-28 14:00, activity opens, jumps still 0
  let sleep1 = eng.act(SleepDays(1)).unwrap()
  assert_eq(eng.view().current_time.format(), "2012-07-28 14:00")
  assert_true(eng.view().world.activity_open)
  assert_eq(eng.view().jumps_used, 0)
  assert_eq(sleep1.triggered_events.length(), 1)
  assert_eq(sleep1.triggered_events[0].id, "01_activity_open")

  // Ask desk mate favorite (10 mins) -> 14:10, both chat log and protagonist memory get "苹果"
  let ask_rep = eng.act(AskDeskMateFavorite).unwrap()
  assert_eq(eng.view().current_time.format(), "2012-07-28 14:10")
  assert_eq(ask_rep.added_memories, [KnowsFavorite("苹果")])
  assert_true(eng.view().world.chat_log.length() >= 3)
  assert_eq(eng.view().memories, [KnowsFavorite("苹果")])

  // Jump back to 2012-07-27 -> lands on 14:10; chat log vanished; memory kept; jumps = 1
  let back1 = eng.jump_to_ymd(2012, 7, 27).unwrap()
  assert_eq(back1.direction, Backward)
  assert_eq(eng.view().current_time.format(), "2012-07-27 14:10")
  assert_eq(eng.view().world.chat_log.length(), 0)
  assert_false(eng.view().world.activity_open)
  assert_eq(eng.view().memories, [KnowsFavorite("苹果")])
  assert_eq(eng.view().jumps_used, 1)

  // Sleep 1 day (28th 14:10) -> write "苹果" (14:20) -> seal (14:30) -> bet (14:40)
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 14:10")
  assert_true(eng.act(WriteAnswer("苹果")) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 14:20")
  assert_true(eng.act(SealCapsule) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 14:30")
  assert_true(eng.act(MakeColaBet) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 14:40")
  assert_true(eng.view().world.bet_placed)

  // Jump to 2026-07-28 -> lands on 14:40, desk mate owes player a cola, jumps = 2
  let fwd1 = eng.jump_to_ymd(2026, 7, 28).unwrap()
  assert_eq(fwd1.direction, Forward)
  assert_eq(eng.view().current_time.format(), "2026-07-28 14:40")
  assert_eq(eng.view().jumps_used, 2)
  assert_eq(eng.view().world.capsule_status, Public)
  assert_eq(eng.view().world.debt, DeskMateOwesPlayer)
  // Protagonist hasn't opened capsule yet -> SawPublicOutcome not in memory yet!
  assert_eq(eng.view().memories, [KnowsFavorite("苹果")])

  // Open capsule explicitly (observe) -> protagonist witnesses result
  let obs1 = eng.observe(OpenCapsule).unwrap()
  assert_eq(obs1.fact_id, "capsule_open:desk_mate_owes:val:苹果")
  assert_eq(eng.view().current_time.format(), "2026-07-28 14:40")
  assert_eq(eng.view().memories, [
    KnowsFavorite("苹果"),
    SawPublicOutcome("苹果", DeskMateOwesPlayer),
  ])

  // Save Slot B
  let save_b = eng.save()

  // Jump back to 2012-07-27 (14:40, jumps=3) -> sleep 1d -> write "梨" -> seal -> bet (15:10) -> jump 2026-07-28 (15:10, jumps=4)
  assert_true(eng.jump_to_ymd(2012, 7, 27) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-27 14:40")
  assert_eq(eng.view().jumps_used, 3)
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_true(eng.act(WriteAnswer("梨")) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_))
  assert_true(eng.act(MakeColaBet) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 15:10")
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2026-07-28 15:10")
  assert_eq(eng.view().jumps_used, 4)

  // Verify world completely flipped and no stale apple/chat/debt leaked in
  assert_eq(eng.view().world.answer, Some("梨"))
  assert_eq(eng.view().world.debt, PlayerOwesDeskMate)
  // Verify no "苹果" appears anywhere in world chat log (since we didn't ask in this timeline)
  for i = 0; i < eng.view().world.chat_log.length(); i = i + 1 {
    assert_false(eng.view().world.chat_log[i].text.contains("苹果"))
  }
  // Open capsule -> protagonist remembers BOTH old apple win and new pear loss
  let obs2 = eng.observe(OpenCapsule).unwrap()
  assert_eq(obs2.fact_id, "capsule_open:player_owes:val:梨")
  assert_eq(eng.view().memories, [
    KnowsFavorite("苹果"),
    SawPublicOutcome("苹果", DeskMateOwesPlayer),
    SawPublicOutcome("梨", PlayerOwesDeskMate),
  ])

  // Load Slot B -> restores apple and 2 jumps
  let restored_b = @engine.TimelineEngine::load(rules, save_b).unwrap()
  assert_eq(restored_b.view().current_time.format(), "2026-07-28 14:40")
  assert_eq(restored_b.view().world.answer, Some("苹果"))
  assert_eq(restored_b.view().world.debt, DeskMateOwesPlayer)
  assert_eq(restored_b.view().jumps_used, 2)

  // Load Slot A -> back before asking, 0 jumps, protagonist knows nothing
  let restored_a = @engine.TimelineEngine::load(rules, save_a).unwrap()
  assert_eq(restored_a.view().current_time.format(), "2012-07-27 14:00")
  assert_eq(restored_a.view().jumps_used, 0)
  assert_eq(restored_a.view().memories.length(), 0)
  assert_eq(restored_a.view().world.answer, None)
}

///|
test "causality isolation: knowing answer in memory without acting yields NO debt in 2026" {
  let eng = @time_capsule.start_capsule_session()
  // Learn "苹果" on 2012-07-28
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_true(eng.act(AskDeskMateFavorite) is Ok(_))
  assert_eq(eng.view().memories, [KnowsFavorite("苹果")])
  // Jump back to 2012-07-27 -> do NOTHING -> jump straight to 2026-07-28
  assert_true(eng.jump_to_ymd(2012, 7, 27) is Ok(_))
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  // Protagonist still remembers "苹果", but world has no answer, no bet, and NO debt
  assert_eq(eng.view().memories, [KnowsFavorite("苹果")])
  assert_eq(eng.view().world.answer, None)
  assert_false(eng.view().world.bet_placed)
  assert_eq(eng.view().world.debt, NoDebt)
  let obs = eng.observe(OpenCapsule).unwrap()
  assert_eq(obs.fact_id, "capsule_open:no_debt:empty")
  assert_eq(obs.added_memories, [SawPublicOutcome("", NoDebt)])
}

///|
test "blind guess wins without asking, no bet means no debt, repeated open is idempotent" {
  // Case 1: never bet -> go to 2026 -> no debt
  let eng1 = @time_capsule.start_capsule_session()
  assert_true(eng1.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng1.view().world.debt, NoDebt)
  // Case 2: guess "苹果" directly without asking -> seal -> bet -> jump 2026 -> win
  let eng2 = @time_capsule.start_capsule_session()
  assert_true(eng2.act(SleepDays(1)) is Ok(_))
  // Cannot bet before sealing
  assert_true(eng2.act(MakeColaBet) is Err(ActionRejected(_)))
  assert_true(eng2.act(WriteAnswer("苹果")) is Ok(_))
  assert_true(eng2.act(SealCapsule) is Ok(_))
  // Cannot overwrite after sealing
  assert_true(eng2.act(WriteAnswer("梨")) is Err(ActionRejected(_)))
  assert_true(eng2.act(MakeColaBet) is Ok(_))
  assert_true(eng2.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng2.view().world.debt, DeskMateOwesPlayer)
  // Repeated open does not stack debt or duplicate memories
  let o1 = eng2.observe(OpenCapsule).unwrap()
  let o2 = eng2.observe(OpenCapsule).unwrap()
  assert_eq(o1.fact_id, o2.fact_id)
  assert_eq(o2.added_memories.length(), 0)
  assert_eq(eng2.view().world.debt, DeskMateOwesPlayer)
}

///|
test "rewind after seal and before bet retains answer, revokes bet, never auto-restores bet" {
  let eng = @time_capsule.start_capsule_session()
  // Day 2 (2012-07-28): write and seal at 14:20
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_true(eng.act(WriteAnswer("苹果")) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_)) // 2012-07-28 14:20
  // Day 3 (2012-07-29): make bet at 14:30
  assert_true(eng.act(SleepDays(1)) is Ok(_)) // 2012-07-29 14:20
  assert_true(eng.act(MakeColaBet) is Ok(_)) // 2012-07-29 14:30
  assert_true(eng.view().world.bet_placed)
  // Jump back to 2012-07-28 -> lands at 14:30 (after 14:20 seal, before 07-29 bet)
  assert_true(eng.jump_to_ymd(2012, 7, 28) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 14:30")
  assert_eq(eng.view().world.capsule_status, Sealed)
  assert_eq(eng.view().world.answer, Some("苹果"))
  assert_false(eng.view().world.bet_placed)
  // Advance past 2012-07-29 and jump to 2026: bet must NOT reappear automatically
  assert_true(eng.act(SleepDays(2)) is Ok(_))
  assert_false(eng.view().world.bet_placed)
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng.view().world.answer, Some("苹果"))
  assert_eq(eng.view().world.debt, NoDebt)
}

///|
test "16:50 + 22min minigame triggers 17:00 and 17:08 messages once each; reading does not advance" {
  let eng = @time_capsule.start_capsule_session()
  // Move to 2012-07-28 16:50 (1 day + 170 minutes from 07-27 14:00)
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_true(eng.advance_minutes(170) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 16:50")
  let rep = eng.advance_minutes(22).unwrap()
  assert_eq(eng.view().current_time.format(), "2012-07-28 17:12")
  assert_eq(rep.triggered_events.length(), 2)
  assert_eq(rep.triggered_events[0].id, "03_evening_invite")
  assert_eq(rep.triggered_events[1].id, "04_evening_left")
  // Reading chat log does not advance clock
  assert_true(eng.observe(ReadChatLog) is Ok(_))
  assert_eq(eng.view().current_time.format(), "2012-07-28 17:12")
}

///|
test "deceased protagonist blocks jump without mutating state or jump count" {
  let cfg : @time_capsule.CapsuleConfig = {
    ..@time_capsule.CapsuleConfig::default(),
    max_jumps: Some(2),
    death_at: Some(@engine.GameTime::new(2043, 5, 1, 0, 0).unwrap()),
  }
  let eng = @time_capsule.start_capsule_session(config=cfg)
  let before = eng.save()
  assert_true(eng.jump_to_ymd(2045, 1, 1) is Err(ArrivalBlocked(_)))
  assert_eq(eng.save(), before)
  assert_eq(eng.view().jumps_used, 0)
  // Valid alive date still works
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng.view().jumps_used, 1)
}

///|
test "asking without rewinding rejects same-timeline bet; rewinding restores bet eligibility" {
  let eng = @time_capsule.start_capsule_session()
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  // Ask desk mate in this timeline, do NOT rewind
  assert_true(eng.act(AskDeskMateFavorite) is Ok(_))
  assert_true(eng.view().world.told_favorite_in_this_timeline)
  assert_true(eng.act(WriteAnswer("苹果")) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_))
  // Desk mate remembers telling you and refuses the bet
  assert_true(eng.act(MakeColaBet) is Err(ActionRejected(_)))
  assert_false(eng.view().world.bet_placed)
  // Jumping straight to 2026 yields NO debt because no bet was accepted
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng.view().world.debt, NoDebt)
  // Now rewind before asking: world flag resets, protagonist memory still knows "苹果"
  assert_true(eng.jump_to_ymd(2012, 7, 27) is Ok(_))
  assert_false(eng.view().world.told_favorite_in_this_timeline)
  assert_eq(eng.view().memories, [KnowsFavorite("苹果")])
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_true(eng.act(WriteAnswer("苹果")) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_))
  assert_true(eng.act(MakeColaBet) is Ok(_))
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng.view().world.debt, DeskMateOwesPlayer)
}

///|
test "sealing before asking allows betting afterwards since answer is already locked" {
  let eng = @time_capsule.start_capsule_session()
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  // Write "香蕉" and seal BEFORE asking desk mate
  assert_true(eng.act(WriteAnswer("香蕉")) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_))
  assert_false(eng.view().world.sealed_after_asking)
  // Ask desk mate afterwards -> allowed to bet since capsule was already sealed
  assert_true(eng.act(AskDeskMateFavorite) is Ok(_))
  assert_true(eng.act(MakeColaBet) is Ok(_))
  assert_true(eng.view().world.bet_placed)
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng.view().world.debt, PlayerOwesDeskMate)
}

///|
test "JSON save/load roundtrip preserves world, memories, jumps; rejects corrupted or wrong version safely" {
  let eng = @time_capsule.start_capsule_session()
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_true(eng.act(AskDeskMateFavorite) is Ok(_))
  assert_true(eng.jump_to_ymd(2012, 7, 27) is Ok(_))
  assert_true(eng.act(SleepDays(1)) is Ok(_))
  assert_true(eng.act(WriteAnswer("苹果")) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_))
  assert_true(eng.act(MakeColaBet) is Ok(_))
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_true(eng.observe(OpenCapsule) is Ok(_))
  let json_str = @time_capsule.encode_save_json(eng.save())

  // Roundtrip restore must match exactly
  let restored = @time_capsule.load_capsule_from_json(json_str).unwrap()
  assert_eq(restored.save(), eng.save())
  assert_eq(restored.view().world.debt, DeskMateOwesPlayer)
  assert_eq(restored.view().memories.length(), 2)

  // Corrupted syntax
  assert_true(
    @time_capsule.load_capsule_from_json("{not valid json")
    is Err(CorruptedSave(_)),
  )
  // Missing fields
  assert_true(
    @time_capsule.load_capsule_from_json("{}") is Err(CorruptedSave(_)),
  )
  // Wrong story_id
  let wrong_story = json_str.replace(
    old="demo.time_capsule",
    new="demo.other_game",
  )
  assert_true(
    @time_capsule.load_capsule_from_json(wrong_story)
    is Err(SaveStoryMismatch(_)),
  )
  // Wrong rules_version
  let wrong_rules = json_str.replace(old="\"0.2.0\"", new="\"9.9.9\"")
  assert_true(
    @time_capsule.load_capsule_from_json(wrong_rules)
    is Err(SaveVersionMismatch(_)),
  )
  // Wrong format_version
  let wrong_fmt = json_str.replace(
    old="\"format_version\":2",
    new="\"format_version\":99",
  )
  assert_true(
    @time_capsule.load_capsule_from_json(wrong_fmt)
    is Err(SaveVersionMismatch(_)),
  )
}

///|
test "jumping exactly onto publish minute 2026-07-28 14:00 triggers publish" {
  let eng = @time_capsule.start_capsule_session()
  // Origin is 2012-07-27 14:00 -> jump directly to 2026-07-28 lands at exact 14:00
  let rep = eng.jump_to_ymd(2026, 7, 28).unwrap()
  assert_eq(eng.view().current_time.format(), "2026-07-28 14:00")
  assert_eq(eng.view().world.capsule_status, Public)
  assert_true(rep.triggered_events.length() >= 2)
}

///|
fn setup_near_publish(
  is_sealed : Bool,
  minute : Int32,
) -> @engine.TimelineEngine[
  @time_capsule.CapsuleWorld,
  @time_capsule.CapsuleAction,
  @time_capsule.CapsuleEvent,
  @time_capsule.CapsuleMemory,
  @time_capsule.CapsuleObservation,
] {
  let eng = @time_capsule.start_capsule_session()
  ignore(eng.act(SleepDays(1)).unwrap())
  ignore(eng.act(WriteAnswer("苹果")).unwrap())
  if is_sealed {
    ignore(eng.act(SealCapsule).unwrap())
  }
  ignore(eng.jump_to_ymd(2026, 7, 27).unwrap())
  // Current time is 2026-07-27 14:10 (unsealed) or 14:20 (sealed).
  // Advance to 2026-07-28 13:<minute>.
  let cur_min = if is_sealed { 20 } else { 10 }
  let delta = 23 * 60 + minute - cur_min
  ignore(eng.advance_minutes(delta).unwrap())
  eng
}

///|
test "cutoff boundaries 13:49 / 13:50 / 13:51 for sealing and betting with save/load parity" {
  let rules = @time_capsule.capsule_story_rules()

  // 13:49 seal finishes at 13:59 (before 14:00 publish) -> succeeds, then 14:00 publishes cleanly
  let s49 = setup_near_publish(false, 49)
  assert_eq(s49.view().current_time.format(), "2026-07-28 13:49")
  assert_true(s49.act(SealCapsule) is Ok(_))
  assert_eq(s49.view().current_time.format(), "2026-07-28 13:59")
  assert_eq(s49.view().world.capsule_status, Sealed)
  assert_true(s49.advance_minutes(1) is Ok(_))
  assert_eq(s49.view().world.capsule_status, Public)
  assert_true(s49.observe(OpenCapsule) is Ok(_))
  let s49_loaded = @engine.TimelineEngine::load(rules, s49.save()).unwrap()
  assert_eq(s49_loaded.view().world, s49.view().world)

  // 13:50 seal overlaps 14:00 publish -> rejected atomically, capsule NOT locked over public
  let s50 = setup_near_publish(false, 50)
  assert_eq(s50.view().current_time.format(), "2026-07-28 13:50")
  let snap50 = s50.save()
  assert_true(s50.act(SealCapsule) is Err(ActionRejected(_)))
  assert_eq(s50.save(), snap50)
  assert_eq(s50.view().world.capsule_status, Draft)
  // Advancing 10 minutes naturally still publishes and remains openable
  assert_true(s50.advance_minutes(10) is Ok(_))
  assert_eq(s50.view().world.capsule_status, Public)
  assert_true(s50.observe(OpenCapsule) is Ok(_))

  // 13:51 seal crosses 14:00 publish -> rejected atomically
  let s51 = setup_near_publish(false, 51)
  let snap51 = s51.save()
  assert_true(s51.act(SealCapsule) is Err(ActionRejected(_)))
  assert_eq(s51.save(), snap51)

  // 13:49 bet finishes at 13:59 -> succeeds, then 14:00 publishes and settles debt!
  let b49 = setup_near_publish(true, 49)
  assert_eq(b49.view().current_time.format(), "2026-07-28 13:49")
  assert_true(b49.act(MakeColaBet) is Ok(_))
  assert_eq(b49.view().current_time.format(), "2026-07-28 13:59")
  assert_true(b49.view().world.bet_placed)
  assert_true(b49.advance_minutes(1) is Ok(_))
  assert_eq(b49.view().world.capsule_status, Public)
  assert_eq(b49.view().world.debt, DeskMateOwesPlayer)
  let b49_loaded = @engine.TimelineEngine::load(rules, b49.save()).unwrap()
  assert_eq(b49_loaded.view().world, b49.view().world)

  // 13:50 bet overlaps 14:00 publish -> rejected atomically (no unsettled bet_placed=true + debt=none)
  let b50 = setup_near_publish(true, 50)
  let bsnap50 = b50.save()
  assert_true(b50.act(MakeColaBet) is Err(ActionRejected(_)))
  assert_eq(b50.save(), bsnap50)
  assert_false(b50.view().world.bet_placed)

  // 13:51 bet crosses 14:00 publish -> rejected atomically
  let b51 = setup_near_publish(true, 51)
  let bsnap51 = b51.save()
  assert_true(b51.act(MakeColaBet) is Err(ActionRejected(_)))
  assert_eq(b51.save(), bsnap51)
  assert_false(b51.view().world.bet_placed)
}

///|
test "tampered save removing seal_capsule before make_bet is rejected on load" {
  let eng = @time_capsule.start_capsule_session()
  ignore(eng.act(SleepDays(1)).unwrap())
  ignore(eng.act(WriteAnswer("苹果")).unwrap())
  ignore(eng.act(SealCapsule).unwrap())
  ignore(eng.act(MakeColaBet).unwrap())
  let saved = eng.save()
  let tampered_actions : Array[
    @engine.ActionRecord[@time_capsule.CapsuleAction],
  ] = []
  for i = 0; i < saved.active_actions.length(); i = i + 1 {
    let rec = saved.active_actions[i]
    if rec.payload != SealCapsule {
      tampered_actions.push(rec)
    }
  }
  let tampered_save = { ..saved, active_actions: tampered_actions, }
  let tampered_json = @time_capsule.encode_save_json(tampered_save)
  assert_true(
    @time_capsule.load_capsule_from_json(tampered_json) is Err(CorruptedSave(_)),
  )
}

///|
test "one-jump save preserves its jump limit when loaded via save-config preserving loader" {
  let cfg : @time_capsule.CapsuleConfig = {
    ..@time_capsule.CapsuleConfig::default(),
    max_jumps: Some(1),
  }
  let eng = @time_capsule.start_capsule_session(config=cfg)
  ignore(eng.jump_to_ymd(2012, 7, 28).unwrap())
  let raw = @time_capsule.encode_save_json(eng.save())
  // Reject loading directly into an unlimited config
  assert_true(
    @time_capsule.load_capsule_from_json(raw) is Err(SaveVersionMismatch(_)),
  )
  // Preserving loader restores the bound limit=1 so further jumps remain blocked
  let (restored, limit) = @time_capsule.load_capsule_preserving_save_config(
    raw,
    host_config=@time_capsule.CapsuleConfig::default(),
  ).unwrap()
  assert_eq(limit, Some(1))
  assert_true(restored.jump_to_ymd(2012, 7, 29) is Err(NoJumpsRemaining))
}

///|
test "audit: SleepDays overflow rejected, forged after_minute_events & policy switch rejected, host death_at preserved" {
  // 1. SleepDays wraparound rejected
  let eng = @time_capsule.start_capsule_session()
  assert_true(eng.act(SleepDays(134217728)) is Err(ActionRejected(_)))

  // 2. Policy switch in save JSON rejected by host-anchored loader
  let e2 = @time_capsule.start_capsule_session()
  ignore(e2.act(SleepDays(1)).unwrap())
  ignore(e2.act(WriteAnswer("苹果")).unwrap())
  ignore(e2.act(SealCapsule).unwrap())
  let raw2 = @time_capsule.encode_save_json(e2.save())
  let switched = raw2.replace(
    old="\"action_completion\":\"apply_at_completion\"",
    new="\"action_completion\":\"apply_at_start\"",
  )
  assert_true(
    @time_capsule.load_capsule_preserving_save_config(
      switched,
      host_config=@time_capsule.CapsuleConfig::default(),
    )
    is Err(SaveVersionMismatch(_)),
  )

  // 3. Forged after_minute_events=false at 13:50 deadline rejected
  let e3 = setup_near_publish(true, 50)
  let base = e3.save()
  let forged_rec : @engine.ActionRecord[@time_capsule.CapsuleAction] = {
    seq: base.next_seq,
    started_at: @engine.GameTime::new(2026, 7, 28, 13, 50).unwrap(),
    completed_at: @engine.GameTime::new(2026, 7, 28, 14, 0).unwrap(),
    payload: MakeColaBet,
    after_minute_events: false,
  }
  let acts = base.active_actions.copy()
  acts.push(forged_rec)
  let forged_raw = @time_capsule.encode_save_json({
    ..base,
    current_time: @engine.GameTime::new(2026, 7, 28, 14, 0).unwrap(),
    next_seq: base.next_seq + 1,
    active_actions: acts,
  })
  assert_true(
    @time_capsule.load_capsule_from_json(forged_raw) is Err(CorruptedSave(_)),
  )

  // 4. Custom host death_at & enable_evening_messages preserved across load
  let custom_cfg : @time_capsule.CapsuleConfig = {
    ..@time_capsule.CapsuleConfig::default(),
    death_at: Some(@engine.GameTime::new(2043, 5, 1, 0, 0).unwrap()),
    enable_evening_messages: false,
  }
  let e4 = @time_capsule.start_capsule_session(config=custom_cfg)
  let raw4 = @time_capsule.encode_save_json(e4.save())
  let (restored4, _) = @time_capsule.load_capsule_preserving_save_config(
    raw4,
    host_config=custom_cfg,
  ).unwrap()
  assert_true(restored4.view().world.death_at is Some(_))
  assert_true(restored4.jump_to_ymd(2045, 1, 1) is Err(ArrivalBlocked(_)))

  // 5. Loading unlimited save into stricter host (max_jumps=1) retains host limit=1
  let unlim = @time_capsule.start_capsule_session()
  let unlim_raw = @time_capsule.encode_save_json(unlim.save())
  let strict_host : @time_capsule.CapsuleConfig = {
    ..@time_capsule.CapsuleConfig::default(),
    max_jumps: Some(1),
  }
  let (restored5, eff_limit) = @time_capsule.load_capsule_preserving_save_config(
    unlim_raw,
    host_config=strict_host,
  ).unwrap()
  assert_eq(eff_limit, Some(1))
  assert_true(restored5.jump_to_ymd(2012, 7, 28) is Ok(_))
  assert_true(restored5.jump_to_ymd(2012, 7, 29) is Err(NoJumpsRemaining))

  // 6. Untrimmed write_answer and duplicate memories rejected in save JSON
  let bad_ans = raw2.replace(old="\"苹果\"", new="\" 苹果 \"")
  assert_true(
    @time_capsule.load_capsule_from_json(bad_ans) is Err(CorruptedSave(_)),
  )
  let dup_mem = raw2.replace(
    old="\"memories\":[]",
    new="\"memories\":[{\"kind\":\"knows_favorite\",\"food\":\"苹果\"},{\"kind\":\"knows_favorite\",\"food\":\"苹果\"}]",
  )
  assert_true(
    @time_capsule.load_capsule_from_json(dup_mem) is Err(CorruptedSave(_)),
  )
}

///|
test "audit2: rules_version 0.1.0 rejected directly, explicit migrator upgrades valid saves and rejects legacy over-cap" {
  let eng = @time_capsule.start_capsule_session()
  ignore(eng.act(SleepDays(1)).unwrap())
  ignore(eng.act(WriteAnswer("苹果")).unwrap())
  let v02_json = @time_capsule.encode_save_json(eng.save())
  let v01_json = v02_json.replace(old="\"0.2.0\"", new="\"0.1.0\"")
  let default_host = @time_capsule.CapsuleConfig::default()

  // Direct load rejects older rules_version with SaveVersionMismatch (not CorruptedSave)
  assert_true(
    @time_capsule.load_capsule_from_json(v01_json)
    is Err(SaveVersionMismatch(_)),
  )
  assert_true(
    @time_capsule.load_capsule_preserving_save_config(
      v01_json,
      host_config=default_host,
    )
    is Err(SaveVersionMismatch(_)),
  )

  // Explicit migrator upgrades a valid 0.1.0 save to 0.2.0
  let migrated = @time_capsule.migrate_capsule_save_0_1_to_0_2(
    v01_json,
    host_config=default_host,
  ).unwrap()
  let (loaded, _) = @time_capsule.load_capsule_preserving_save_config(
    migrated,
    host_config=default_host,
  ).unwrap()
  assert_eq(loaded.view().world.answer, Some("苹果"))

  // Legacy 0.1.0 save containing now-disallowed SleepDays(36501) fails migration cleanly
  let long_host : @time_capsule.CapsuleConfig = {
    ..default_host,
    max_date: @engine.CalendarDate::new(2200, 12, 31).unwrap(),
  }
  let over_cap_raw = v01_json
    .replace(old="\"days\":1", new="\"days\":36501")
    .replace(old="2012-07-28 14:00", new="2112-07-04 14:00")
  assert_true(
    @time_capsule.migrate_capsule_save_0_1_to_0_2(
      over_cap_raw,
      host_config=long_host,
    )
    is Err(CorruptedSave(_)),
  )
}

///|
test "audit2: memories UTF-16 surrogate rejected, sanitize_utf16 prevents encode panic, O(n) memory dedup" {
  // Construct a string containing a literal unpaired low surrogate U+DC00
  let lone = String::from_array([Int32::unsafe_to_char(0xDC00)])
  assert_false(@time_capsule.is_well_formed_utf16(lone))
  let eng = @time_capsule.start_capsule_session()
  let base = eng.save()
  // Even if an in-memory SaveData holds a lone surrogate, encode_save_json never panics
  let poisoned : @engine.SaveData[
    @time_capsule.CapsuleAction,
    @time_capsule.CapsuleMemory,
  ] = { ..base, memories: [KnowsFavorite(lone)], }
  let safe_encoded = @time_capsule.encode_save_json(poisoned)
  assert_true(@time_capsule.decode_save_json(safe_encoded) is Ok(_))

  // Raw JSON containing an actual U+DC00 code unit in memories is rejected at decode time
  let base_json = @time_capsule.encode_save_json(base)
  let bad_mem_json = base_json.replace(
    old="\"memories\":[]",
    new="\"memories\":[{\"kind\":\"knows_favorite\",\"food\":\"" + lone + "\"}]",
  )
  assert_true(
    @time_capsule.decode_save_json(bad_mem_json) is Err(CorruptedSave(_)),
  )
  let bad_outcome_json = base_json.replace(
    old="\"memories\":[]",
    new="\"memories\":[{\"kind\":\"saw_public_outcome\",\"answer\":\"" +
      lone +
      "\",\"debt\":\"none\"}]",
  )
  assert_true(
    @time_capsule.decode_save_json(bad_outcome_json) is Err(CorruptedSave(_)),
  )

  // O(n) dedup handles hundreds of distinct memories effortlessly and rejects duplicates
  let buf = StringBuilder()
  buf.write_string("\"memories\":[")
  for i = 0; i < 600; i = i + 1 {
    if i > 0 {
      buf.write_char(',')
    }
    buf.write_string("{\"kind\":\"knows_favorite\",\"food\":\"f")
    buf.write_string(i.to_string())
    buf.write_string("\"}")
  }
  buf.write_char(']')
  let many_json = base_json.replace(old="\"memories\":[]", new=buf.to_string())
  let decoded = @time_capsule.decode_save_json(many_json).unwrap()
  assert_eq(decoded.memories.length(), 600)
}

///|
test "audit3: WriteAnswer max_answer_chars and try_encode_save_json enforce symmetric live/export/decode bounds" {
  let eng = @time_capsule.start_capsule_session()
  ignore(eng.act(SleepDays(1)).unwrap())
  // Build exact max_answer_chars (200) and over-limit (201) answers
  let ok_buf = StringBuilder()
  for i = 0; i < @time_capsule.max_answer_chars; i = i + 1 {
    let _ = i
    ok_buf.write_char('a')
  }
  let max_ans = ok_buf.to_string()
  let over_ans = max_ans + "x"
  // Over-limit answer rejected at live prepare_action
  assert_true(eng.act(WriteAnswer(over_ans)) is Err(ActionRejected(_)))
  // Exact max_answer_chars succeeds live -> try_encode -> decode -> load roundtrip
  assert_true(eng.act(WriteAnswer(max_ans)) is Ok(_))
  let encoded = @time_capsule.try_encode_save_json(eng.save()).unwrap()
  let loaded = @time_capsule.load_capsule_from_json(encoded).unwrap()
  assert_eq(loaded.view().world.answer, Some(max_ans))
  // Over-limit answer inside raw JSON is also rejected by decode_save_json
  let bad_json = encoded.replace(old=max_ans, new=over_ans)
  assert_true(@time_capsule.decode_save_json(bad_json) is Err(CorruptedSave(_)))
}

///|
test "final_audit: OpenCapsule blank vs literal placeholder distinct and memory length bounds enforced" {
  // 1. Blank capsule vs literal "（未填写答案）" produce distinct fact_ids and memories
  let eng = @time_capsule.start_capsule_session()
  ignore(eng.jump_to_ymd(2026, 7, 28).unwrap())
  let obs_empty = eng.observe(OpenCapsule).unwrap()
  assert_eq(obs_empty.fact_id, "capsule_open:no_debt:empty")
  assert_eq(obs_empty.added_memories, [SawPublicOutcome("", NoDebt)])
  ignore(eng.jump_to_ymd(2012, 7, 27).unwrap())
  ignore(eng.act(SleepDays(1)).unwrap())
  ignore(eng.act(WriteAnswer("（未填写答案）")).unwrap())
  ignore(eng.jump_to_ymd(2026, 7, 28).unwrap())
  let obs_lit = eng.observe(OpenCapsule).unwrap()
  assert_eq(obs_lit.fact_id, "capsule_open:no_debt:val:（未填写答案）")
  assert_eq(obs_lit.added_memories, [
    SawPublicOutcome("（未填写答案）", NoDebt),
  ])
  assert_eq(eng.view().memories.length(), 2)

  // 2. Oversized memory strings (> max_answer_chars) rejected by decode_save_json
  let buf = StringBuilder()
  for i = 0; i <= @time_capsule.max_answer_chars; i = i + 1 {
    let _ = i
    buf.write_char('m')
  }
  let over_mem = buf.to_string()
  let base_json = @time_capsule.encode_save_json(
    @time_capsule.start_capsule_session().save(),
  )
  let bad_fav = base_json.replace(
    old="\"memories\":[]",
    new="\"memories\":[{\"kind\":\"knows_favorite\",\"food\":\"" +
      over_mem +
      "\"}]",
  )
  assert_true(@time_capsule.decode_save_json(bad_fav) is Err(CorruptedSave(_)))
  let bad_out = base_json.replace(
    old="\"memories\":[]",
    new="\"memories\":[{\"kind\":\"saw_public_outcome\",\"answer\":\"" +
      over_mem +
      "\",\"debt\":\"none\"}]",
  )
  assert_true(@time_capsule.decode_save_json(bad_out) is Err(CorruptedSave(_)))
}

///|
test "v0.3.0 backward compatibility: frozen v0.2.2 format_version=2 save JSON loads cleanly" {
  // Exact save payload format produced by v0.2.2 (format_version = 2, rules_version = "0.2.0")
  let frozen_v022_json = "{\"format_version\":2,\"story_id\":\"demo.time_capsule\",\"rules_version\":\"0.2.0\",\"max_jumps\":null,\"policy\":{\"same_minute_order\":\"auto_events_first\",\"same_day_jump\":\"no_op\",\"before_origin\":\"unreachable\",\"action_completion\":\"apply_at_completion\"},\"current_time\":\"2026-07-28 14:40\",\"carry_seconds\":0,\"jumps_used\":2,\"next_seq\":6,\"active_actions\":[{\"seq\":2,\"started_at\":\"2012-07-27 14:10\",\"completed_at\":\"2012-07-28 14:10\",\"after_minute_events\":true,\"payload\":{\"type\":\"sleep_days\",\"days\":1}},{\"seq\":3,\"started_at\":\"2012-07-28 14:10\",\"completed_at\":\"2012-07-28 14:20\",\"after_minute_events\":true,\"payload\":{\"type\":\"write_answer\",\"answer\":\"苹果\"}},{\"seq\":4,\"started_at\":\"2012-07-28 14:20\",\"completed_at\":\"2012-07-28 14:30\",\"after_minute_events\":true,\"payload\":{\"type\":\"seal_capsule\"}},{\"seq\":5,\"started_at\":\"2012-07-28 14:30\",\"completed_at\":\"2012-07-28 14:40\",\"after_minute_events\":true,\"payload\":{\"type\":\"make_bet\"}}],\"memories\":[{\"kind\":\"knows_favorite\",\"food\":\"苹果\"},{\"kind\":\"saw_public_outcome\",\"answer\":\"苹果\",\"debt\":\"desk_mate_owes\"}]}"
  let restored = @time_capsule.load_capsule_from_json(frozen_v022_json).unwrap()
  assert_eq(restored.view().current_time.format(), "2026-07-28 14:40")
  assert_eq(restored.view().jumps_used, 2)
  assert_eq(restored.view().world.answer, Some("苹果"))
  assert_eq(restored.view().world.debt, DeskMateOwesPlayer)
  assert_eq(restored.view().memories.length(), 2)
  // Acceleration enabled directly from trusted loaded world with zero extra replay
  let stats = restored.acceleration_stats()
  assert_true(stats.enabled)
  assert_eq(stats.full_replays, 0)

  // Raw unpaired UTF-16 surrogates must return Err(CorruptedSave) instead of panicking inside @json.parse
  let lone_low = String::from_array([(0xDE00).unsafe_to_char()])
  let lone_high = String::from_array([(0xD83D).unsafe_to_char()])
  assert_true(@time_capsule.decode_save_json(lone_low) is Err(CorruptedSave(_)))
  assert_true(
    @time_capsule.decode_save_json(lone_low + lone_high)
    is Err(CorruptedSave(_)),
  )
  assert_true(
    @time_capsule.migrate_capsule_save_0_1_to_0_2(
      lone_low,
      host_config=@time_capsule.CapsuleConfig::default(),
    )
    is Err(CorruptedSave(_)),
  )
}

///|
test "checked v2 exporter rejects invalid envelope counters and version before encoding" {
  let data = @time_capsule.start_capsule_session().save()
  for
    bad in [
      { ..data, carry_seconds: 60, },
      { ..data, next_seq: 0, },
      { ..data, max_jumps: Some(0), jumps_used: 1, },
    ] {
    assert_true(
      @time_capsule.try_encode_save_json(bad) is Err(CorruptedSave(_)),
    )
    assert_true(
      @time_capsule.decode_save_json(@time_capsule.encode_save_json(bad))
      is Err(CorruptedSave(_)),
    )
  }
  assert_true(
    @time_capsule.try_encode_save_json({ ..data, format_version: 1, })
    is Err(SaveVersionMismatch(_)),
  )
}

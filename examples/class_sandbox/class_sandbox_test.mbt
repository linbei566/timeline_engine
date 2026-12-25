///|
/// Acceptance tests for the v0.3.0 High-Freedom 2012 Class Time Capsule Micro-Sandbox.

///|
test "class_sandbox: static event count, Saturday weekday, pre-unlock countdown, and genuine cancellation" {
  let eng = @class_sandbox.start_sandbox_session()
  // 6 fixed milestone events + 14 daily summer check-in recurring events = 20 static events
  assert_eq(eng.static_event_count(), 20)
  let t0 = eng.clock_status().current_time
  assert_eq(t0.format(), "2012-07-28 14:00")
  assert_eq(t0.weekday(), @engine.Weekday::Sat)

  // Jumping straight to 2026-07-28 at 14:00 arrives 30 minutes BEFORE 14:30 public reveal!
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_eq(eng.clock_status().current_time.format(), "2026-07-28 14:00")
  assert_eq(eng.clock_status().current_time.weekday(), @engine.Weekday::Tue)
  assert_false(eng.world_snapshot().public_wall_open)
  assert_true(eng.observe(InspectPublicCapsule(BestFriend)) is Err(_))

  // Waiting 40 minutes crosses 14:30 public reveal + 14:35 BestFriend confession!
  let rep = eng.act(SleepMinutes(40)).unwrap()
  assert_true(eng.world_snapshot().public_wall_open)
  assert_true(eng.world_snapshot().bf_confession_revealed)
  assert_true(eng.view().fired_event_ids.contains("dyn_bf_confession_reveal"))
  assert_true(rep.triggered_events.length() >= 2)
  // Observe BestFriend & Teacher capsules -> acquires Layer 2 memories
  assert_true(eng.observe(InspectPublicCapsule(BestFriend)) is Ok(_))
  assert_true(eng.observe(InspectPublicCapsule(Teacher)) is Ok(_))
  assert_true(eng.observe(InspectPublicCapsule(Monitor)) is Ok(_))
  assert_true(eng.observe(InspectPublicCapsule(DeskMate)) is Ok(_))
  assert_true(eng.memories_snapshot().contains(KnownSecret(DeskMateFruit)))
  assert_true(eng.memories_snapshot().contains(KnownSecret(TeacherWarmth)))

  // Rewind to 2012-07-27 -> ClampToOrigin lands cleanly back at 2012-07-28 14:00 with ALL memories intact!
  assert_true(eng.jump_to_ymd(2012, 7, 27) is Ok(_))
  assert_eq(eng.clock_status().current_time.format(), "2012-07-28 14:00")
  assert_false(eng.world_snapshot().public_wall_open)
  assert_true(eng.memories_snapshot().contains(KnownSecret(DeskMateFruit)))

  // Forward BestFriend's secret confession directly to Teacher!
  assert_true(eng.act(ForwardMessage("m_bf_1", Teacher)) is Ok(_))
  assert_true(eng.world_snapshot().bf_exposed_to_teacher)
  assert_true(eng.world_snapshot().bf_confession_cancelled)

  // Jump back to 2026-07-28 and pass 45 minutes: dyn_bf_confession_reveal is GENUINELY CANCELLED (absent from fired_event_ids!)
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_true(eng.act(SleepMinutes(45)) is Ok(_))
  assert_true(eng.world_snapshot().public_wall_open)
  assert_false(eng.world_snapshot().bf_confession_revealed)
  assert_false(eng.view().fired_event_ids.contains("dyn_bf_confession_reveal"))
}

///|
test "class_sandbox: emergent multi-verb stacking (poke teacher 3x + prophecy book + cola bet + echo)" {
  let eng = @class_sandbox.start_sandbox_session()
  // 1. Poke Teacher 3 times -> schedules dynamic homework raid +15 min later
  assert_true(eng.act(Poke(Teacher)) is Ok(_))
  assert_true(eng.act(Poke(Teacher)) is Ok(_))
  assert_true(eng.act(Poke(Teacher)) is Ok(_))
  assert_eq(eng.world_snapshot().poke_teacher, 3)
  assert_true(eng.world_snapshot().teacher_raid_at is Some(_))
  assert_true(eng.act(SleepMinutes(20)) is Ok(_))
  assert_true(eng.world_snapshot().teacher_raid_fired)
  assert_true(eng.view().fired_event_ids.contains("dyn_teacher_homework_raid"))

  // 2. Forward DeskMate's own message right back to her (self-echo!)
  assert_true(eng.act(ForwardMessage("m_dm_1", DeskMate)) is Ok(_))
  assert_true(eng.world_snapshot().forwarded_echo)

  // 3. Use future TeacherWarmth secret directly on Teacher
  assert_true(eng.act(UseMemory(TeacherWarmth, Teacher)) is Ok(_))
  assert_true(eng.world_snapshot().teacher_touched)

  // 4. Write《2026 预言书》with 3 secrets + seal + Cola Bet (without asking DeskMate in this timeline!)
  assert_true(
    eng.act(
      WriteCapsule("致2026年的全班：芒果干管够！", [
        DeskMateFruit,
        MonitorDream,
        TeacherWarmth,
      ]),
    )
    is Ok(_),
  )
  assert_true(eng.act(SealCapsule) is Ok(_))
  assert_true(eng.act(StartColaBet) is Ok(_))

  // Jump to 2026-07-28 (clock is already past 14:40 -> all 2026 events fire together!)
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  let w = eng.world_snapshot()
  assert_true(w.public_wall_open)
  assert_eq(w.cola_debt, DeskMateOwesPlayer)
  assert_true(w.prophet_uproar_fired)
  assert_true(w.teacher_raid_fired)
  assert_true(w.teacher_touched)
  assert_true(w.forwarded_echo)

  // Dynamic 2026 desktop memo reflects ALL stacked consequences without a single meta-popup
  let memo = @class_sandbox.synthesize_desktop_memo(
    w,
    eng.clock_status().current_time,
    eng.clock_status().jumps_used,
  )
  assert_true(memo.length() >= 5)

  // Save/load JSON roundtrip preserves everything and enables acceleration with 0 extra full replay (E2!)
  let raw = @class_sandbox.try_encode_sandbox_save_json(eng.save()).unwrap()
  let loaded = @class_sandbox.load_sandbox_from_json(raw).unwrap()
  assert_eq(loaded.save(), eng.save())
  assert_eq(loaded.world_snapshot(), w)
  assert_eq(loaded.acceleration_stats().full_replays, 0)
  assert_true(loaded.acceleration_stats().enabled)
}

///|
test "class_sandbox: asking DeskMate before sealing blocks same-timeline bet; rewind restores eligibility" {
  let eng = @class_sandbox.start_sandbox_session()
  assert_true(eng.act(Talk(DeskMate, ProbeSecret)) is Ok(_))
  assert_true(eng.memories_snapshot().contains(KnownSecret(DeskMateFruit)))
  assert_true(eng.act(WriteCapsule("芒果干", [])) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_))
  // DeskMate remembers telling you in this timeline -> rejects bet
  assert_true(eng.act(StartColaBet) is Err(ActionRejected(_)))

  // Rewind to 2012-07-27 (clamps to 2012-07-28 14:00) -> memory kept, world flag cleared
  assert_true(eng.jump_to_ymd(2012, 7, 27) is Ok(_))
  assert_false(eng.world_snapshot().asked_dm_in_this_timeline)
  assert_true(eng.memories_snapshot().contains(KnownSecret(DeskMateFruit)))
  assert_true(eng.act(WriteCapsule("芒果干", [DeskMateFruit])) is Ok(_))
  assert_true(eng.act(SealCapsule) is Ok(_))
  assert_true(eng.act(StartColaBet) is Ok(_))
  assert_true(eng.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_true(eng.act(SleepMinutes(25)) is Ok(_))
  assert_eq(eng.world_snapshot().cola_debt, DeskMateOwesPlayer)
}

///|
test "class_sandbox: decode_sandbox_save_json rejects raw unpaired UTF-16 surrogates without panicking" {
  let lone_low = String::from_array([(0xDE00).unsafe_to_char()])
  let lone_high = String::from_array([(0xD83D).unsafe_to_char()])
  let swapped = lone_low + lone_high
  assert_true(
    @class_sandbox.decode_sandbox_save_json(lone_low) is Err(CorruptedSave(_)),
  )
  assert_true(
    @class_sandbox.decode_sandbox_save_json(lone_high) is Err(CorruptedSave(_)),
  )
  assert_true(
    @class_sandbox.decode_sandbox_save_json(swapped) is Err(CorruptedSave(_)),
  )
  assert_true(
    @class_sandbox.load_sandbox_from_json("{\"a\":\"" + lone_low + "\"}")
    is Err(CorruptedSave(_)),
  )
}

///|
test "class_sandbox: host-anchored load rejects policy/quota hijacking and try_encode enforces 2MB symmetry" {
  let eng = @class_sandbox.start_sandbox_session()
  let raw_unlimited = @class_sandbox.try_encode_sandbox_save_json(eng.save()).unwrap()

  // 1. Loading an unlimited save into a host with max_jumps=1 must enforce effective_limit = Some(1)
  let strict_cfg : @class_sandbox.SandboxConfig = {
    ..@class_sandbox.SandboxConfig::default(),
    max_jumps: Some(1),
  }
  let (restored, eff_lim) = @class_sandbox.load_sandbox_preserving_save_config(
    raw_unlimited,
    host_config=strict_cfg,
  ).unwrap()
  assert_eq(eff_lim, Some(1))
  assert_eq(restored.rules_meta().max_jumps, Some(1))
  assert_true(restored.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_true(restored.jump_to_ymd(2012, 7, 28) is Err(NoJumpsRemaining))

  // 2. Tampering policy from clamp_to_origin -> unreachable is rejected
  let bad_pol = raw_unlimited.replace(
    old="\"before_origin\":\"clamp_to_origin\"",
    new="\"before_origin\":\"unreachable\"",
  )
  assert_true(
    @class_sandbox.load_sandbox_preserving_save_config(
      bad_pol,
      host_config=@class_sandbox.SandboxConfig::default(),
    )
    is Err(SaveVersionMismatch(_)),
  )

  // 3. Empty SawPublicCapsule.text or WitnessedTimelineTag.tag is rejected
  let bad_empty_tag = raw_unlimited.replace(
    old="\"memories\":[]",
    new="\"memories\":[{\"kind\":\"witnessed_timeline_tag\",\"tag\":\"\"}]",
  )
  assert_true(
    @class_sandbox.decode_sandbox_save_json(bad_empty_tag)
    is Err(CorruptedSave(_)),
  )

  // 4. try_encode_sandbox_save_json rejects >2,000,000-char payloads symmetrically with decode
  let pad_buf = StringBuilder()
  for i = 0; i < 790; i = i + 1 {
    let _ = i
    pad_buf.write_char('Z')
  }
  let pad_str = pad_buf.to_string()
  let huge_mems : Array[@class_sandbox.SandboxMemory] = []
  for i = 0; i < 2450; i = i + 1 {
    huge_mems.push(
      SawPublicCapsule(Monitor, "m" + i.to_string() + "_" + pad_str),
    )
  }
  let over_save = { ..eng.save(), memories: huge_mems, }
  assert_true(
    @class_sandbox.try_encode_sandbox_save_json(over_save)
    is Err(CorruptedSave(_)),
  )
}

///|
test "class_sandbox: post-seal ask blocks risk-free bet, post-reveal report keeps history consistent, and sanitize_utf16 preserves astral emoji" {
  // 1. Sealing BEFORE asking DeskMate, then asking DeskMate -> StartColaBet MUST be rejected
  let eng1 = @class_sandbox.start_sandbox_session()
  assert_true(eng1.act(WriteCapsule("西瓜", [])) is Ok(_))
  assert_true(eng1.act(SealCapsule) is Ok(_))
  assert_true(eng1.act(Talk(DeskMate, ProbeSecret)) is Ok(_))
  assert_true(eng1.world_snapshot().asked_dm_in_this_timeline)
  assert_false(eng1.world_snapshot().sealed_after_asking_dm)
  assert_true(eng1.act(StartColaBet) is Err(ActionRejected(_)))

  // 2. Reporting BestFriend AFTER 2026 public reveal must NOT contradict bf_confession_revealed
  let eng2 = @class_sandbox.start_sandbox_session()
  assert_true(eng2.jump_to_ymd(2026, 7, 28) is Ok(_))
  assert_true(eng2.act(SleepMinutes(40)) is Ok(_))
  assert_true(eng2.world_snapshot().public_wall_open)
  assert_true(eng2.world_snapshot().bf_confession_revealed)
  assert_false(eng2.world_snapshot().bf_confession_cancelled)
  assert_true(eng2.act(ForwardMessage("m_bf_1", Teacher)) is Ok(_))
  assert_true(eng2.act(ForwardMessage("m_bf_1", Group)) is Ok(_))
  assert_true(eng2.act(UseMemory(BestFriendConfess, Teacher)) is Ok(_))
  assert_true(eng2.act(UseMemory(BestFriendConfess, Group)) is Ok(_))
  assert_true(eng2.world_snapshot().bf_confession_revealed)
  assert_false(eng2.world_snapshot().bf_confession_cancelled)

  // 3. Exact 2012-07-28 23:59 DeadlineSeal minute: AutoEventsFirst locks capsules BEFORE action applies,
  //    so ForwardMessage and UseMemory completing at 23:59 MUST NOT cancel BestFriend's confession!
  for
    target in [
      @class_sandbox.ContactId::Teacher,
      @class_sandbox.ContactId::Group,
    ] {
    let eng_fwd = @class_sandbox.start_sandbox_session()
    assert_true(eng_fwd.advance_minutes(596) is Ok(_)) // 23:56; ForwardMessage takes 3 min -> completes at 23:59
    assert_true(eng_fwd.act(ForwardMessage("m_bf_1", target)) is Ok(_))
    assert_eq(eng_fwd.clock_status().current_time.format(), "2012-07-28 23:59")
    assert_eq(eng_fwd.world_snapshot().capsule_status, Expired)
    assert_false(eng_fwd.world_snapshot().bf_confession_cancelled)

    let eng_mem = @class_sandbox.start_sandbox_session()
    assert_true(eng_mem.act(Talk(BestFriend, ProbeSecret)) is Ok(_)) // 14:05
    assert_true(eng_mem.advance_minutes(590) is Ok(_)) // 23:55; UseMemory takes 4 min -> completes at 23:59
    assert_true(eng_mem.act(UseMemory(BestFriendConfess, target)) is Ok(_))
    assert_eq(eng_mem.clock_status().current_time.format(), "2012-07-28 23:59")
    assert_eq(eng_mem.world_snapshot().capsule_status, Expired)
    assert_false(eng_mem.world_snapshot().bf_confession_cancelled)
  }

  // 4. sanitize_utf16 synthesizes proper Unicode scalar for valid astral emoji while replacing lone surrogates
  let lone_low = String::from_array([(0xDE00).unsafe_to_char()])
  let mixed = "🍉" + lone_low + "🚀"
  assert_eq(@class_sandbox.sanitize_utf16(mixed), "🍉\uFFFD🚀")
}

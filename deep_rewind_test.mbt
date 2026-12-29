///|
test "checkpoint event index survives a deep rewind, refill and shallow rewind" {
  let origin = @timeline_engine.GameTime::new(2026, 7, 1, 0, 0).unwrap()
  let at = fn(i : Int32) { origin.try_add_minutes(i.to_int64()).unwrap() }
  let static_events : Array[@timeline_engine.ScheduledEvent[ToyEvent]] = []
  let ids : Array[String] = []
  for i = 0; i < 240; i = i + 1 {
    let id = i.to_string()
    ids.push(id)
    static_events.push({ id, at: at(i / 2 + 1), payload: Ping(id), })
  }
  let base = make_toy_rules(origin, origin.date(), [])
  let rules = {
    ..base,
    // Keep one dynamic ID from the checkpoint and one from suffix replay.
    // Missing either in the rebuilt index would fire it twice on refill.
    scheduled_events: fn(w) {
      let early = if w.log.contains("ev:early:x") { at(120) } else { at(1) }
      let late = if w.log.contains("ev:late:x") { at(120) } else { at(2) }
      [
        { id: "early", at: early, payload: Ping("x"), },
        { id: "late", at: late, payload: Ping("x"), },
      ]
    },
  }
  let eng = @timeline_engine.TimelineEngine::start(
    rules,
    static_events~,
    minute_jumps=true,
  )
  eng.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(
      clone_toy_world,
      checkpoint_interval=1,
    ),
  )
  ignore(eng.act(DoWork("prefix", 1)).unwrap())
  ignore(eng.advance_minutes(119).unwrap())
  let full = eng.view().fired_event_ids
  assert_eq(full.length(), 242)
  // One checkpoint at minute 1. Keep six IDs, then keep all but the last pair.
  for minute in [2, 119] {
    let rewind = check_minute_jump(eng, at(minute)).unwrap()
    let dropped = ids[minute * 2:].to_owned()
    assert_eq(rewind.invalidated_event_ids, dropped)
    assert_eq(eng.view().fired_event_ids, full[:minute * 2 + 2].to_owned())
    let restored = @timeline_engine.TimelineEngine::load(
      rules,
      eng.save(),
      static_events~,
      minute_jumps=true,
    ).unwrap()
    assert_eq(eng.view(), restored.view())
    let refill = check_minute_jump(eng, at(120)).unwrap()
    assert_eq(refill.triggered_events.map(fn(ev) { ev.id }), dropped)
    assert_eq(eng.view().fired_event_ids, full)
    assert_eq(restored.jump_to_time(at(120)).unwrap(), refill)
    assert_eq(eng.view(), restored.view())
  }
  assert_eq(eng.acceleration_stats().checkpoint_hits, 2)
}

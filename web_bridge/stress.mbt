///|
/// Independent synthetic workload. Do not touch the lab or player sessions.
/// Return a deterministic verification count, leaving timing to the host.
#export_name("lab_stress")
pub fn lab_stress() -> Int32 {
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  let rules : @engine.StoryRules[Int32, Unit, Unit, Unit, Unit] = {
    story_id: "lab.synthetic",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(7).unwrap(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, _) {
      Ok({ duration_minutes: 1, committed_payload: (), })
    },
    apply_action: fn(w, _) { { world: w + 1, summary: "", } },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("no observations") },
    can_arrive: fn(_, _) { Ok(()) },
  }
  let eng = @engine.TimelineEngine::start(rules, minute_jumps=true)
  eng.enable_acceleration(@engine.AccelerationOptions::new(fn(w) { w }))
  for _ in 0..<10000 {
    if eng.act(()) is Err(_) {
      return -1
    }
  }
  if eng.world_snapshot() != 10000 {
    return -1
  }
  if eng.jump_to_time(origin.try_add_minutes(9900L).unwrap()) is Ok(r) &&
    r.pruned_actions.length() == 100 &&
    eng.world_snapshot() == 9900 &&
    eng.acceleration_stats().checkpoint_hits == 1 {
    return eng.active_action_count()
  }
  -1
}

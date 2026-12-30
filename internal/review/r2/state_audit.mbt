///|
fn fatal_rules() -> @engine.StoryRules[Int32, Int32, Int32, Int32, Unit] {
  let origin = @engine.GameTime::new(2026, 5, 1, 0, 0).unwrap()
  let dup : @engine.ScheduledEvent[Int32] = {
    id: "same-event",
    at: origin.try_add_minutes(1L).unwrap(),
    payload: 3,
  }
  {
    story_id: "r2.fatal",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(1).unwrap(),
    max_jumps: Some(2),
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: w => if w == 9 { [dup, dup] } else { [] },
    apply_event: fn(w, ev) { { world: w + ev.payload, summary: "", } },
    prepare_action: fn(_, _, a) {
      Ok({ duration_minutes: 1, committed_payload: a, })
    },
    apply_action: fn(_, r) { { world: r.payload, summary: "", } },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
fn verification_state_audit() -> Unit {
  let rules = weighted_rules()
  let source = @engine.TimelineEngine::start(rules)
  let outs : Array[Array[Int32]] = [
    [1 * 32 + 0, 2 * 32 + 1],
    [3 * 32 + 1],
    [],
    [],
  ]
  // Running but certified host attestation is not enough until exhaustion.
  let running = @sim.start(
    source,
    fn(c, w) { weighted_decide(2, outs, c, w) },
    order=ByTime,
    state_key=Some((_, w) => w.to_string()),
    max_depth=4,
    max_steps=10,
  ).unwrap()
  let early = running.verify(["leaf", "not-there"], certified=true).unwrap()
  if early.complete ||
    early.summary.status != @sim.Running ||
    early.summary.live != 1 ||
    early.endings[0].status != @sim.Unknown ||
    early.endings[1].status != @sim.Unknown ||
    early.cuts.length() != 0 {
    abort("STATE_BAD running")
  }
  let _ = running.step().unwrap()
  let during = running.verify(["leaf", "not-there"], certified=true).unwrap()
  if during.complete ||
    during.summary.live != 2 ||
    during.summary.status != @sim.Running ||
    during.endings[0].status != @sim.Unknown ||
    during.endings[1].status != @sim.Unknown {
    abort("STATE_BAD running in flight")
  }
  // Budget exhaustion without certification or with a cut never proves absence.
  let limited = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    max_steps=1,
    max_depth=4,
    state_key=Some((_, w) => w.to_string()),
  ).unwrap()
  let ls = limited.run().unwrap()
  let lr = limited.verify(["never"], certified=true).unwrap()
  if ls.status != @sim.StepLimit ||
    lr.complete ||
    lr.endings[0].status != @sim.Unknown ||
    lr.cuts.is_empty() {
    abort("STATE_BAD step limit")
  }
  let shallow = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    max_steps=10,
    max_depth=0,
    state_key=Some((_, w) => w.to_string()),
  ).unwrap()
  let ds = shallow.run().unwrap()
  let dr = shallow.verify(["never"], certified=true).unwrap()
  if ds.status != @sim.DepthLimit ||
    dr.complete ||
    dr.endings[0].status != @sim.Unknown ||
    dr.cuts != [0] ||
    !dr.dead_ends.is_empty() ||
    !dr.rejected_only.is_empty() {
    abort("STATE_BAD depth limit")
  }
  // Fatal engine failure retains evidence already present, but missing labels
  // remain Unknown and conservative rejection inference stays off.
  let failed = @sim.start(
    @engine.TimelineEngine::start(fatal_rules()),
    (_, w) => if w == 0 { Options([Act(9), Act(1)]) } else { Options([]) },
    max_steps=10,
    max_depth=2,
  ).unwrap()
  let failure = failed.run()
  match failure {
    Err(_) => ()
    Ok(_) => abort("STATE_BAD fatal did not fail")
  }
  let fr = failed.verify(["never"], certified=true).unwrap()
  if fr.complete ||
    fr.summary.status != @sim.Failed ||
    fr.failure is None ||
    fr.endings[0].status != @sim.Unknown ||
    fr.closed_loops.length() != 0 ||
    !fr.rejected_only.is_empty() {
    abort("STATE_BAD failed report")
  }
  // Time window is evaluated on actual node clocks. Only the 5-minute action
  // passes a strict > 3-minute threshold; the 2-minute action does not.
  let timed_out : Array[Array[Int32]] = [[1 * 32 + 2, 2 * 32 + 5], [], []]
  let timed_outs = timed_out
  let timed = @sim.start(
    source,
    fn(c, w) { weighted_decide(3, timed_outs, c, w) },
    max_depth=2,
    max_steps=10,
  ).unwrap()
  let summary = timed.run().unwrap()
  let origin = rules.origin
  let tr = timed
    .verify(["late"], certified=true, checks=[
      MissedWindow("over-three", node => {
        node.clock.current_time > origin.try_add_minutes(3L).unwrap()
      }),
      Invariant("really-root", node => node.id == 0),
    ])
    .unwrap()
  if summary.nodes != 3 ||
    summary.terminals != 2 ||
    tr.violations.length() != 2 ||
    tr.violations[0].name != "over-three" ||
    tr.violations[0].id != 2 ||
    tr.violations[0].count != 1 ||
    !tr.violations[0].missed_window ||
    tr.violations[1].name != "really-root" ||
    tr.violations[1].count != 2 ||
    tr.violations[1].missed_window {
    abort("STATE_BAD time window")
  }
  let late_path = timed.path(tr.violations[0].id).unwrap()
  if rules.origin.try_add_minutes(5L).unwrap() !=
    source.try_plan(late_path).unwrap().clock_status().current_time {
    abort("STATE_BAD time witness")
  }
  println(
    "VERIFY_STATES_OK running=2 budgets=step,depth failure=1 time_window=late@5>3 counts=3nodes,2terminals",
  )
}

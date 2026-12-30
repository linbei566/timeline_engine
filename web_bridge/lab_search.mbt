///|
let opening_count = 31

///|
/// Both searches use the same ordered moves. Descending order makes the
/// first success the latest opening without assuming a monotone outcome.
fn opening_moves(
  offset : Int32,
  valve_open : Bool,
  noon : Int32,
  end : Int32,
) -> Array[@engine.PlanStep[@gh.GreenhouseAction]] {
  if offset == 0 {
    Array::makei(opening_count, i => WaitMinutes(noon - i))
  } else if !valve_open {
    [Act(OpenValve)]
  } else {
    [WaitMinutes(end - offset)]
  }
}

///|
/// This experiment has its own fresh engine. Neither selected branch nor
/// their caches are warmed by solving, trying or tracing a plan.
#export_name("lab_solve")
pub fn lab_solve(actions_first : Bool) -> String {
  if !js_is_strict_bool(actions_first) {
    return Json::object({ "ok": Json(false) }).stringify()
  }
  let base = greenhouse_engine(actions_first)
  let schedule = @gh.greenhouse_static_events()
  let start = base.clock_status().origin.to_epoch_minutes()
  let noon = (schedule[0].at.to_epoch_minutes() - start).to_int()
  let end = (schedule[1].at.to_epoch_minutes() - start).to_int()
  let answer = base.search_plan(
    fn(c, w) {
      let offset = (c.current_time.to_epoch_minutes() - start).to_int()
      if offset == end {
        if w.plant == Thriving {
          Reached
        } else {
          Choices([])
        }
      } else {
        Choices(opening_moves(offset, w.valve_open, noon, end))
      }
    },
    max_steps=3 * opening_count,
    max_depth=3,
  )
  guard answer is Ok(search) &&
    search.status == Found &&
    search.steps is [WaitMinutes(at), Act(OpenValve), WaitMinutes(_)] &&
    base.try_plan(search.steps) is Ok(saved) &&
    base.try_plan([WaitMinutes(at + 1), Act(OpenValve)]) is Ok(late) else {
    return Json::object({ "ok": Json(false) }).stringify()
  }
  let late_at = (late.clock_status().current_time.to_epoch_minutes() - start).to_int()
  guard late.advance_minutes(end - late_at) is Ok(_) &&
    saved.first_event_difference(late) is Ok(Some(d)) &&
    d.left is Some(first) &&
    d.right is Some(second) &&
    saved.world_snapshot().plant == Thriving &&
    late.world_snapshot().plant == Wilted else {
    return Json::object({ "ok": Json(false) }).stringify()
  }
  let completed = saved.recent_actions(1)[0].completed_at
  Json::object({
    "ok": Json(true),
    "start": Json(at),
    "completed": Json((completed.to_epoch_minutes() - start).to_int()),
    "lateCompleted": Json(late_at),
    "attempted": Json(search.attempted),
    "candidates": Json(noon - at + 1),
    "event": Json(first.id),
    "eventTime": Json((first.at.to_epoch_minutes() - start).to_int()),
    "earlySummary": Json(first.summary),
    "lateSummary": Json(second.summary),
    "earlyMoisture": Json(saved.world_snapshot().moisture),
    "lateMoisture": Json(late.world_snapshot().moisture),
  }).stringify()
}

///|
/// Keep every starting minute distinct, even when several routes reach the
/// same final plant state. Report only a complete three-layer traversal.
#export_name("lab_enumerate")
pub fn lab_enumerate(actions_first : Bool) -> String {
  let failed = Json::object({ "ok": Json(false) }).stringify()
  guard js_is_strict_bool(actions_first) else { return failed }
  let base = greenhouse_engine(actions_first)
  let schedule = @gh.greenhouse_static_events()
  let origin = base.clock_status().origin.to_epoch_minutes()
  let noon = (schedule[0].at.to_epoch_minutes() - origin).to_int()
  let end = (schedule[1].at.to_epoch_minutes() - origin).to_int()
  let run = @sim.start(
    base,
    fn(c, w) {
      let offset = (c.current_time.to_epoch_minutes() - origin).to_int()
      if offset == end {
        @sim.Terminal(if w.plant == Thriving { "thriving" } else { "wilted" })
      } else {
        @sim.Options(opening_moves(offset, w.valve_open, noon, end))
      }
    },
    max_steps=3 * opening_count,
    max_depth=3,
    clone_world=Some(@gh.clone_greenhouse_world),
  )
  guard run is Ok(sim) else { return failed }
  for _ in 0..<3 {
    if sim.step() is Err(_) {
      return failed
    }
  }
  let summary = sim.summary()
  guard summary.status == Exhausted &&
    summary.terminals == opening_count &&
    summary.attempted == 3 * opening_count else {
    return failed
  }
  let first = noon - opening_count + 1
  let paths = Array::make(opening_count, Json::null())
  let mut successes = 0
  let mut latest = -1
  for id in sim.terminal_ids() {
    guard sim.node(id) is Some(node) &&
      node.clock.current_time == schedule[1].at &&
      node.world.plant != Seedling &&
      sim.path(id) is Some([WaitMinutes(at), Act(OpenValve), WaitMinutes(wait)]) &&
      at >= first &&
      at <= noon &&
      paths[at - first] is Null else {
      return failed
    }
    let success = node.world.plant == Thriving
    if success {
      successes += 1
      latest = latest.max(at)
    }
    // The last wait starts at the actual completion, including a possible
    // tie at noon. Do not duplicate the action duration in the bridge.
    paths[at - first] = {
      "start": Json(at),
      "completed": Json(end - wait),
      "success": Json(success),
      "moisture": Json(node.world.moisture),
    }
  }
  Json::object({
    "ok": Json(true),
    "attempted": Json(summary.attempted),
    "successes": Json(successes),
    "failures": Json(summary.terminals - successes),
    "latest": Json(latest),
    "paths": Json::array(paths),
  }).stringify()
}

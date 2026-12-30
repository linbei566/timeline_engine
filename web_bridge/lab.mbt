///|
/// The diagnostic page owns two independent greenhouse sessions. No world,
/// schedule or clock state is shared with either time-capsule demo.
type LabEngine = @engine.TimelineEngine[
  @gh.GreenhouseWorld,
  @gh.GreenhouseAction,
  @gh.GreenhouseEvent,
  @gh.GreenhouseMemory,
  @gh.GreenhouseObservation,
]

///|
priv struct BranchLab {
  mut a : LabEngine
  mut b : LabEngine
}

///|
let lab_ref : Ref[BranchLab?] = Ref(None)

///|
fn greenhouse_engine(actions_first : Bool) -> LabEngine {
  let schedule = @gh.greenhouse_static_events()
  let noon = schedule[0]
  let end = schedule[1]
  let rules = {
    ..@gh.greenhouse_story_rules(),
    max_date: end.at.date(),
    rules_version: if actions_first {
      "minute-lab-actions"
    } else {
      "minute-lab"
    },
    policy: {
      ..@engine.EnginePolicy::default(),
      same_minute_order: if actions_first {
        ActionsFirst
      } else {
        AutoEventsFirst
      },
    },
  }
  let daily_check : @engine.RecurringRule[@gh.GreenhouseEvent] = {
    rule_id: noon.id,
    pattern: Daily,
    start_date: noon.at.date(),
    end_date: noon.at.date(),
    hour: noon.at.hour,
    minute: noon.at.minute,
    payload: fn(_) { noon.payload },
  }
  let a = @engine.TimelineEngine::start(
    rules,
    static_events=[end],
    recurring_rules=[daily_check],
    minute_jumps=true,
    max_time=Some(end.at),
  )
  a.enable_acceleration(
    @engine.AccelerationOptions::new(
      @gh.clone_greenhouse_world,
      checkpoint_interval=1,
      max_checkpoints=16,
    ),
  )
  a
}

///|
fn new_lab() -> BranchLab {
  let a = greenhouse_engine(false)
  let schedule = @gh.greenhouse_static_events()
  let noon = schedule[0]
  let end = schedule[1]
  // Both start one minute apart. Opening the valve takes five minutes.
  let until_noon = (noon.at.to_epoch_minutes() -
  a.clock_status().origin.to_epoch_minutes()).to_int()
  ignore(a.advance_minutes(until_noon - 6).unwrap())
  let b = a.fork().unwrap()
  ignore(a.advance_minutes(1).unwrap())
  for eng in [a, b] {
    ignore(eng.act(OpenValve).unwrap())
    ignore(eng.jump_to_time(end.at).unwrap())
  }
  { a, b, }
}

///|
/// Reading a diff and snapshots does not increment the frontier hit counters.
fn lab_state(eng : LabEngine, world : @gh.GreenhouseWorld) -> Json {
  let clock = eng.clock_status()
  let stats = eng.acceleration_stats()
  let origin = clock.origin.to_epoch_minutes()
  let actions : Array[Json] = []
  for record in eng.recent_actions(clock.active_action_count) {
    let label = match record.payload {
      OpenValve => "打开灌溉阀"
      CloseValve => "关闭灌溉阀"
      WaitHours(h) => "等待" + h.to_string() + "小时"
    }
    actions.push({
      "time": Json((record.completed_at.to_epoch_minutes() - origin).to_int()),
      "label": Json(label),
    })
  }
  let plant = match world.plant {
    Seedling => "seedling"
    Wilted => "wilted"
    Thriving => "thriving"
  }
  {
    "time": Json((clock.current_time.to_epoch_minutes() - origin).to_int()),
    "moisture": Json(world.moisture),
    "plant": Json(plant),
    "open": Json(world.valve_open),
    "actions": Json(actions),
    "fired": Json(eng.fired_events_snapshot()),
    "jumps": Json(clock.jumps_used),
    "hits": Json(stats.frontier_hits + stats.checkpoint_hits),
    "checkpoints": Json(stats.checkpoint_count),
  }
}

///|
fn lab_reply(
  lab : BranchLab,
  error~ : String? = None,
  preview~ : Json? = None,
) -> String {
  let d = lab.a.diff(lab.b).unwrap()
  let reply : Map[String, Json] = {
    "ok": Json(error is None),
    "a": lab_state(lab.a, d.left_world),
    "b": lab_state(lab.b, d.right_world),
    "common": Json(d.common_actions),
  }
  if error is Some(msg) {
    reply["error"] = Json(msg)
  }
  if preview is Some(p) {
    reply["preview"] = p
  }
  Json::object(reply).stringify()
}

///|
/// Offsets count whole minutes from 2026-04-01 08:00 through 04-03 12:00.
/// Fork replaces the opposite branch. Preview returns the same state as a read.
#export_name("lab_run")
pub fn lab_run(command : String, branch : String, offset : Int32) -> String {
  let valid = js_is_strict_string(command) &&
    js_is_strict_string(branch) &&
    (branch == "A" || branch == "B") &&
    js_is_strict_i32(offset) &&
    offset >= 0 &&
    offset <= 3120
  let lab = match lab_ref.val {
    Some(lab) if !valid || command != "reset" => lab
    _ => {
      let lab = new_lab()
      lab_ref.val = Some(lab)
      lab
    }
  }
  if !valid {
    return lab_reply(lab, error=Some("分支或时间参数无效"))
  }
  let active = if branch == "A" { lab.a } else { lab.b }
  let target = active.clock_status().origin
    .try_add_minutes(offset.to_int64())
    .unwrap()
  let result = match command {
    "state" | "reset" => return lab_reply(lab)
    "preview" =>
      match active.preview_jump_to_time(target) {
        Err(e) => return lab_reply(lab, error=Some(e.to_message()))
        Ok(report) => {
          let p : Json = {
            "target": Json(offset),
            "removed": Json(report.pruned_actions.length()),
            "invalidated": Json(report.invalidated_event_ids),
            "triggered": Json(report.triggered_events.map(fn(ev) { ev.id })),
          }
          return lab_reply(lab, preview=Some(p))
        }
      }
    "jump" => active.jump_to_time(target)
    "valve" => {
      let d = lab.a.diff(lab.b).unwrap()
      let world = if branch == "A" { d.left_world } else { d.right_world }
      active.act(if world.valve_open { CloseValve } else { OpenValve })
    }
    "fork" => {
      match active.fork() {
        Err(e) => return lab_reply(lab, error=Some(e.to_message()))
        Ok(child) => if branch == "A" { lab.b = child } else { lab.a = child }
      }
      return lab_reply(lab)
    }
    _ => return lab_reply(lab, error=Some("未知的时间线操作"))
  }
  match result {
    Ok(_) => lab_reply(lab)
    Err(AfterMaxDate) =>
      lab_reply(
        lab,
        error=Some("操作将超过 4 月 3 日 12:00 的截止时间"),
      )
    Err(e) => lab_reply(lab, error=Some(e.to_message()))
  }
}

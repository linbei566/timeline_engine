///|
/// Date jumps keep the time of day. Visit the day after the 14:30 reveal.
pub let public_wall : @engine.CalendarDate = @engine.CalendarDate::new(
  2026, 7, 29,
).unwrap()

///|
/// The classroom is identical on both visits to 2012. Only the reader
/// remembers what was written on the public wall.
pub fn decide(
  clock : @engine.ClockStatus,
  k : @sim.Knowledge[@classroom.SandboxWorld, @classroom.SandboxMemory],
) -> @sim.Decision[
  @sim.Move[@classroom.SandboxAction, @classroom.SandboxObservation],
] {
  let w = k.world
  let knows = k.memories.contains(KnownSecret(DeskMateFruit))
  if w.public_wall_open {
    match w.cola_debt {
      PlayerOwesDeskMate => Terminal("我请客")
      DeskMateOwesPlayer => Terminal("隐藏结局")
      NoDebt if knows => Options([JumpToDate(clock.origin.date())])
      NoDebt => Options([Act(Observe(InspectPublicCapsule(DeskMate)))])
    }
  } else if !knows || w.bet_placed {
    Options([JumpToDate(public_wall)])
  } else if w.player_capsule_text == "" {
    Options([
      Act(Do(WriteCapsule("西瓜", []))),
      Act(Do(WriteCapsule("芒果干", []))),
    ])
  } else if w.capsule_status == Open {
    Options([Act(Do(SealCapsule))])
  } else {
    Options([Act(Do(StartColaBet))])
  }
}

///|
/// Facts shown in both views are measured on real engine sessions.
pub struct Trial {
  origin : String
  future : String
  back : String
  finish : String
  same_world : Bool
  initially_known : Bool
  after_read : Bool
  retained : Bool
  before : @classroom.SandboxWorld
  after : @classroom.SandboxWorld?
  changed : Array[Int32]
  attempts : Int32
  length : Int32
  locked : Bool
}

///|
/// The two offered answers and whether slot 3 is editable are the only
/// controls. Keep the original transcript intact and replay each witness.
pub fn solve(correct : Bool, locked : Bool) -> Trial {
  let source = @classroom.start_sandbox_session()
  let clones = @sim.CloneHooks::new(
    world=@classroom.clone_sandbox_world,
    action=@classroom.clone_sandbox_action,
  )
  let routes = @sim.start_informed(
    source,
    decide,
    max_depth=7,
    max_steps=16,
    clones~,
  ).unwrap()
  guard routes.run().unwrap().status == Exhausted &&
    routes.terminal_ids() is [loss, win] else {
    abort("未能找到赌约的两种结局")
  }
  let baseline = routes.path(if correct { win } else { loss }).unwrap()
  let before = @sim.try_informed(source, baseline, clones~)
    .unwrap()
    .world_snapshot()
  let protected_slots = [0, 1, 2, 4, 5, 6]
  if locked {
    protected_slots.push(3)
  }
  let search = @sim.minimum_rewrite(
    source,
    baseline,
    fn(_, clock, k) {
      match decide(clock, k) {
        Options(steps) => steps
        Terminal(_) => []
      }
    },
    (_, k) => k.world.cola_debt == DeskMateOwesPlayer,
    protected_slots~,
    max_steps=16,
    clones~,
  ).unwrap()
  guard search.complete else { abort("改写搜索未完成") }
  let changed = match search.best {
    Some(plan) => plan.changed
    None => []
  }
  let after = search.best.map(fn(plan) {
    let replay = @sim.try_informed(source, plan.steps, clones~).unwrap()
    let world = replay.world_snapshot()
    guard world.cola_debt == DeskMateOwesPlayer &&
      plan.steps == routes.path(win).unwrap() else {
      abort("改写结果与重放不一致")
    }
    world
  })
  // The first three moves form a shared, deterministic prefix.
  let start = routes.node(0).unwrap()
  let read = routes.node(2).unwrap()
  let back = routes.node(3).unwrap()
  {
    origin: start.clock.current_time.format(),
    future: read.clock.current_time.format(),
    back: back.clock.current_time.format(),
    finish: routes.node(if correct { win } else { loss }).unwrap().clock.current_time.format(),
    same_world: start.world.world == back.world.world,
    initially_known: start.world.memories.contains(KnownSecret(DeskMateFruit)),
    after_read: read.world.memories.contains(KnownSecret(DeskMateFruit)),
    retained: back.world.memories.contains(KnownSecret(DeskMateFruit)),
    before,
    after,
    changed,
    attempts: search.attempted,
    length: baseline.length(),
    locked,
  }
}

///|
/// Only the fictional scenario's public facts are exposed, never the host
/// session, chat logs, save data or arbitrary user input.
#export_name("capsule_trial")
pub fn capsule_trial(correct : Bool, locked : Bool) -> String {
  let t = solve(correct, locked)
  let result : Json = {
    "origin": Json(t.origin),
    "future": Json(t.future),
    "back": Json(t.back),
    "finish": Json(t.finish),
    "worldRestored": Json(t.same_world),
    "knownBefore": Json(t.initially_known),
    "knownAfter": Json(t.after_read),
    "retained": Json(t.retained),
    "fact": Json(@classroom.secret_label(DeskMateFruit)),
    "answer": Json(t.before.player_capsule_text),
    "won": Json(t.before.cola_debt == DeskMateOwesPlayer),
    "result": match t.after {
      Some(w) =>
        {
          "answer": Json(w.player_capsule_text),
          "won": Json(w.cola_debt == DeskMateOwesPlayer),
        }
      None => Json::null()
    },
    "changed": Json(t.changed),
    "length": Json(t.length),
    "attempted": Json(t.attempts),
    "locked": Json(t.locked),
  }
  result.stringify()
}

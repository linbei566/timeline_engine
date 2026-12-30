///|
/// Run with moon run cmd/capsule --target js.
/// Date jumps keep the time of day. Visit the day after the 14:30 reveal.
let public_wall : @engine.CalendarDate = @engine.CalendarDate::new(2026, 7, 29).unwrap()

///|
/// The classroom is identical on both visits to 2012. Only the reader
/// remembers what was written on the public wall.
fn decide(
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
fn play() -> (@classroom.SandboxWorld, @classroom.SandboxWorld, Array[Int32]) {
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
  let baseline = routes.path(loss).unwrap()
  // Lock the trip, observation, seal, bet and reunion. Only the answer can change.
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
    protected_slots=[0, 1, 2, 4, 5, 6],
    max_steps=16,
    clones~,
  ).unwrap()
  guard search.complete &&
    search.best is Some(plan) &&
    plan.steps == routes.path(win).unwrap() else {
    abort("最小改写未能重现隐藏结局")
  }
  let replay = @sim.try_informed(source, plan.steps, clones~).unwrap()
  (
    routes.node(loss).unwrap().world.world,
    replay.world_snapshot(),
    plan.changed,
  )
}

///|
fn main {
  let (before, after, changed) = play()
  println(
    "2012｜同桌林小雨说，猜中她最爱吃什么，就请我喝冰可乐。",
  )
  println(
    "2026｜拆开她的时间胶囊，原来\{@classroom.secret_label(DeskMateFruit)}。",
  )
  println("回到 2012｜教室里一切照旧，只有我记得答案。")
  println(
    "原结局｜我写了「\{before.player_capsule_text}」，输掉一瓶冰可乐。",
  )
  println(
    "最小改写｜只改第 \{changed[0] + 1} 步，写下「\{after.player_capsule_text}」。",
  )
  println(
    "隐藏结局｜十四年后，林小雨递来一瓶冰可乐。「你当年怎么猜中的？」",
  )
}

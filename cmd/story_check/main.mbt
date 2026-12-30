///|
/// One story in two processes. See scripts/check-progress.mjs for file I/O.
#derive(Eq, Debug, ToJson, FromJson)
enum Place {
  Home
  Board
  Pier
}

///|
#derive(Eq, Debug, ToJson, FromJson)
enum Action {
  ReadSign
  Road
  Shortcut
}

///|
let profile = "last-ferry/1"

///|
type Search = @sim.InformedSimulation[Place, Action, Unit, String, String]

///|
type Archive = @sim.Progress[
  @sim.Knowledge[Place, String],
  @sim.Move[Action, String],
  Action,
  String,
]

///|
fn rules() -> @engine.StoryRules[Place, Action, Unit, String, String] {
  let origin = @engine.GameTime::new(2026, 7, 28, 8, 0).unwrap()
  {
    story_id: "last-ferry",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: Some(0),
    policy: @engine.EnginePolicy::default(),
    initial_world: () => Home,
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, action) => {
      let minutes = match action {
        ReadSign => 1
        Road => 7
        Shortcut => 3
      }
      Ok({ committed_payload: action, duration_minutes: minutes, })
    },
    apply_action: (_, r) => {
      world: if r.payload == ReadSign {
        Board
      } else {
        Pier
      },
      summary: "",
    },
    collect_live_memories: (_, _) => [],
    observe_world: (place, _, sign) => {
      if place == Board && sign == "map" {
        Ok({ fact_id: "map", summary: "", memories: ["path"], })
      } else {
        Err("no map")
      }
    },
    can_arrive: (_, _) => Ok(()),
  }
}

///|
fn late(clock : @engine.ClockStatus) -> Bool {
  clock.current_time.to_epoch_minutes() - clock.origin.to_epoch_minutes() >= 5L
}

///|
fn decide(
  clock : @engine.ClockStatus,
  k : @sim.Knowledge[Place, String],
) -> @sim.Decision[@sim.Move[Action, String]] {
  match k.world {
    Home => Options([Act(Do(Road)), Act(Do(ReadSign))])
    Board if k.memories.contains("path") =>
      Options([Act(Do(Shortcut)), Act(Do(Road))])
    Board => Options([Act(Observe("map"))])
    Pier => if late(clock) { Terminal("missed") } else { Terminal("aboard") }
  }
}

///|
fn begin(limit : Int32) -> Search {
  @sim.start_informed(
    @engine.TimelineEngine::start(rules()),
    decide,
    max_depth=3,
    max_steps=limit,
    order=ByTime,
    history=Every(2),
  ).unwrap()
}

///|
fn reload(text : String) -> Result[Search, @engine.EngineError] {
  let data : Archive = match @wire.decode(text) {
    Ok(p) => p
    Err(e) => return Err(e)
  }
  @sim.resume_informed(
    data,
    save => @engine.TimelineEngine::load(rules(), save),
    decide,
    profile~,
    max_steps=8,
  )
}

///|
fn report(sim : Search) -> @sim.StoryReport {
  sim
  .verify(["aboard", "missed", "cancelled"], certified=true, checks=[
    Invariant("shortcut requires a map", n => {
      n.step != Some(Act(Do(Shortcut))) || n.world.memories.contains("path")
    }),
    MissedWindow("08:05", n => n.world.world == Pier && late(n.clock)),
  ])
  .unwrap()
}

///|
fn main {
  let args = @env.args()
  if args.contains("pause") {
    let sim = begin(4)
    ignore(sim.step().unwrap())
    ignore(sim.step().unwrap())
    println(@wire.encode(sim.checkpoint(profile).unwrap()).unwrap())
  } else {
    let sim = if args.contains("restore") {
      let text = @env.get_env_var("TIMELINE_DEMO_PROGRESS").unwrap_or("")
      match reload(text) {
        Ok(x) => x
        Err(e) => {
          println(e.to_message())
          @env.exit(1)
        }
      }
    } else {
      begin(8)
    }
    ignore(sim.run().unwrap())
    println(Json(report(sim)).stringify())
    println(@wire.encode(sim.checkpoint(profile).unwrap()).unwrap())
  }
}

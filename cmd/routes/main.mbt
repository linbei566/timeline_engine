///|
/// Run with moon run cmd/routes --target js --release.
#derive(Eq)
priv enum Move {
  Boat
  Walk
}

///|
#derive(Eq)
priv struct Traveler {
  position : Int32
  hp : Int32
}

///|
/// The boat goes directly to the far bank. Walking costs one HP per leg.
fn depart(
  distance : Int32,
) -> @engine.TimelineEngine[Traveler, Move, Unit, Unit, Unit] {
  let origin = @engine.GameTime::parse("2026-01-01 08:00").unwrap()
  let rules : @engine.StoryRules[Traveler, Move, Unit, Unit, Unit] = {
    story_id: "demo.routes",
    rules_version: "1/\{distance}",
    origin,
    max_date: origin.date().try_add_days(4).unwrap(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => { position: 0, hp: distance + 5, },
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, leg) => {
      let minutes = if leg == Boat { 60 } else { 5 }
      Ok({ duration_minutes: minutes, committed_payload: leg, })
    },
    apply_action: (w, rec) => {
      let world = match rec.payload {
        Boat => { ..w, position: distance, }
        Walk => { position: w.position + 1, hp: w.hp - 1, }
      }
      { world, summary: "", }
    },
    collect_live_memories: (_, _) => [],
    observe_world: (_, _, _) => Err("unused"),
    can_arrive: (_, _) => Ok(()),
  }
  let source = @engine.TimelineEngine::start(rules)
  source.enable_acceleration(
    @engine.AccelerationOptions::new(w => w, max_checkpoints=0),
  )
  source
}

///|
fn describe(node : @simulation.Node[Traveler, Move]) -> String {
  let route = if node.step is Some(Act(Boat)) { "Boat" } else { "Walk" }
  let time = node.clock.current_time.format()
  "\{route} x\{node.depth} at \{time[11:]}"
}

///|
/// Keep both endpoints. Merging by position would discard a route that may
/// be better under the other objective.
fn crossing(
  order : @simulation.Order,
  objective : @simulation.Objective,
) -> (String, String) {
  let source = depart(5)
  let wave = @simulation.start(
    source,
    fn(_, w) {
      match w.position {
        0 => Options([Act(Boat), Act(Walk)])
        5 => Terminal("shore")
        _ => Options([Act(Walk)])
      }
    },
    order~,
    max_steps=6,
    max_depth=5,
    ranking=Some({
      objective,
      limit: 3,
      score: fn(node) {
        if objective == Maximize {
          return Goal(node.world.hp.to_int64())
        }
        let c = node.clock
        Goal(c.current_time.to_epoch_minutes() - c.origin.to_epoch_minutes())
      },
    }),
  ).unwrap()
  // ByTime settles the first walking leg at 08:05 with the boat in transit.
  ignore(wave.step().unwrap())
  if order == ByTime && (wave.in_flight() != 1 || wave.best() is Some(_)) {
    abort("boat settled too early")
  }
  ignore(wave.run().unwrap())
  let plans = wave.ranked()
  let best = wave.best().unwrap()
  if plans.length() != 2 || best != plans[0] || !best.goal || !best.complete {
    abort("incomplete ranking")
  }
  let arrivals = wave.terminal_ids().map(id => wave.node(id).unwrap())
  let first = if order == ByTime { 5 } else { 1 }
  let expected = if objective == Minimize { [25L, 60L] } else { [10L, 5L] }
  if arrivals[0].depth != first || plans.map(p => p.score) != expected {
    abort("arrival order or scores changed")
  }
  let ends = arrivals.map(describe)
  let unit = if objective == Minimize { "min" } else { "HP" }
  let scores = plans.map(p => {
    let n = wave.node(p.id).unwrap()
    let replay = source.try_plan(p.steps).unwrap()
    if replay.world_snapshot() != n.world || replay.clock_status() != n.clock {
      abort("plan mismatch")
    }
    let name = if n.step is Some(Act(Boat)) { "Boat" } else { "Walk" }
    "\{name} \{p.score} \{unit}"
  })
  ("\{ends[0]} -> \{ends[1]}", "\{scores[0]}, \{scores[1]}")
}

///|
/// Check a node between anchors and the final state. Each retained snapshot
/// or replay anchor counts as one, regardless of its size.
fn retained(history : @simulation.History) -> Int32 {
  let distance = 1024
  let source = depart(distance)
  let wave = @simulation.start(
    source,
    (_, w) => {
      if w.position == distance {
        Terminal("shore")
      } else {
        Options([Act(Walk)])
      }
    },
    history~,
    max_depth=distance,
    max_steps=distance,
  ).unwrap()
  let stats = wave.run().unwrap()
  if stats.status != Exhausted || stats.nodes != distance + 1 {
    abort("incomplete walk")
  }
  for id in [distance - 1, distance] {
    let replay = source.try_plan(wave.path(id).unwrap()).unwrap()
    let node = wave.try_node(id).unwrap().unwrap()
    if node.world != replay.world_snapshot() ||
      node.clock != replay.clock_status() {
      abort("history replay mismatch")
    }
  }
  wave.retained_worlds()
}

///|
fn main {
  // In both searches, the second terminal improves on the first one.
  let (depth, fastest) = crossing(ByDepth, Minimize)
  let (time, strongest) = crossing(ByTime, Maximize)
  println("ByDepth  \{depth}")
  println("ByTime   \{time}")
  println("Earliest  \{fastest}")
  println("Most HP   \{strongest}")
  let full = retained(Full)
  let paths = retained(PathsOnly)
  let sparse = retained(Every(8))
  if (full, paths, sparse) != (1025, 1, 128) {
    abort("unexpected retention")
  }
  println(
    "1024 legs, replay verified. Retained worlds  Full=\{full}  PathsOnly=\{paths}  Every(8)=\{sparse}",
  )
}

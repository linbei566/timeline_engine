///|
#derive(Eq, Debug)
pub struct World {
  cell : Int32
  has_key : Bool
  closed : Bool
  priv previous : Int32
}

///|
/// A move names the destination. Inspect the exit tile to see whether the
/// gate lets this history through. All attempts at the exit end that path.
pub fn Maze::engine(
  self : Maze,
) -> @engine.TimelineEngine[World, Int32, Unit, Unit, Unit] {
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  let goal = self.edges.length() - 1
  let rules : @engine.StoryRules[World, Int32, Unit, Unit, Unit] = {
    story_id: "demo.maze",
    rules_version: "1/\{self.width}/\{self.seed}/\{self.key_cell}/\{self.deadline}",
    origin,
    max_date: origin.date().try_add_days(30).unwrap(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() {
      { cell: 0, previous: -1, has_key: false, closed: false, }
    },
    scheduled_events: fn(_) { [] },
    apply_event: fn(world, _) {
      { world: { ..world, closed: true, }, summary: "闸门关闭", }
    },
    prepare_action: fn(world, _, target) {
      if world.cell == goal {
        return Err("已到达出口")
      }
      for d in 0..<4 {
        if (self.edges[world.cell] & (1 << d)) != 0 &&
          neighbor(world.cell, d, self.width) == target {
          return Ok({ duration_minutes: 1, committed_payload: target, })
        }
      }
      Err("此方向没有通道")
    },
    apply_action: fn(world, record) {
      let cell = record.payload
      let pickup = cell == self.key_cell && !world.has_key
      {
        world: {
          cell,
          // After pickup, returning to the previous cell is a new state.
          previous: if pickup {
            -1
          } else {
            world.cell
          },
          has_key: world.has_key || pickup,
          closed: world.closed,
        },
        summary: if pickup {
          "取得钥匙"
        } else {
          "前进一步"
        },
      }
    },
    collect_live_memories: fn(_, _) { [] },
    observe_world: fn(_, _, _) { Err("无额外信息") },
    can_arrive: fn(_, _) { Ok(()) },
  }
  let events : Array[@engine.ScheduledEvent[Unit]] = if self.mode == Timed {
    [
      {
        id: "gate.close",
        at: origin.try_add_minutes(self.deadline.to_int64()).unwrap(),
        payload: (),
      },
    ]
  } else {
    []
  }
  let engine = @engine.TimelineEngine::start(rules, static_events=events)
  // World and actions are immutable. Frontier snapshots are sufficient for
  // this forward-only wave. Do not retain checkpoints on thousands of forks.
  engine.enable_acceleration(
    @engine.AccelerationOptions::new(fn(w) { w }, max_checkpoints=0),
  )
  engine
}

///|
fn Maze::choices(self : Maze, world : World) -> @sim.Decision[Int32] {
  if world.cell == self.edges.length() - 1 {
    return if self.mode == Key && !world.has_key {
      Terminal("locked")
    } else if world.closed {
      Terminal("late")
    } else {
      Terminal("exit")
    }
  }
  let moves = []
  for d in 0..<4 {
    if (self.edges[world.cell] & (1 << d)) != 0 {
      let next = neighbor(world.cell, d, self.width)
      if next != world.previous {
        moves.push(@engine.Act(next))
      }
    }
  }
  if moves.is_empty() {
    Terminal("dead")
  } else {
    Options(moves)
  }
}

///|
/// Keep the earliest arrival per cell and inventory. A later arrival cannot
/// improve on it because moves cost one minute and the gate never reopens.
/// Distinguish the two final approaches so each has a replayable witness.
/// The only possible gain from an immediate reversal is picking up the key.
pub fn Maze::simulate(
  self : Maze,
) -> @sim.Simulation[World, Int32, Unit, Unit, Unit] {
  let n = self.edges.length()
  let positions = n + 1
  let states = if self.mode == Key { 2 * positions } else { positions }
  @sim.start(
    self.engine(),
    fn(_, world) { self.choices(world) },
    max_depth=states,
    max_steps=4 * states,
    state_key=Some(fn(_, world) {
      let pos = if world.cell == n - 1 && world.previous == n - 2 {
        n
      } else {
        world.cell
      }
      let id = if world.has_key { positions + pos } else { pos }
      id.to_string()
    }),
  ).unwrap()
}

///|
/// One isolated wave per JS module. Each response contains just the new
/// layer. The browser can reconstruct a trail by following node parent IDs.
type MazeWave = @sim.Simulation[@maze.World, Int32, Unit, Unit, Unit]

///|
let maze_wave : Ref[MazeWave?] = Ref(None)

///|
fn maze_error(message : String) -> String {
  Json::object({ "ok": Json(false), "error": Json(message) }).stringify()
}

///|
fn maze_node(node : @sim.Node[@maze.World, Int32]) -> Json {
  let (kind, to) = match node.status {
    Terminal(label) => (label, -1)
    Merged(target) => ("merged", target)
    Live | Expanded | Cut => ("live", -1)
  }
  {
    "id": Json(node.id),
    "parent": Json(node.parent.unwrap_or(-1)),
    "cell": Json(node.world.cell),
    "key": Json(node.world.has_key),
    "kind": Json(kind),
    "to": Json(to),
  }
}

///|
fn maze_reply(
  wave : MazeWave,
  layer : Array[@sim.Node[@maze.World, Int32]],
  board~ : @maze.Maze? = None,
) -> String {
  let s = wave.summary()
  let status = match s.status {
    Running => "running"
    Exhausted => "exhausted"
    DepthLimit | StepLimit => "limit"
    Failed => return maze_error("迷宫推演失败")
  }
  let reply : Map[String, Json] = {
    "ok": Json(true),
    "depth": Json(s.depth),
    "attempted": Json(s.attempted),
    "merged": Json(s.merged),
    "rejected": Json(s.rejected),
    "live": Json(s.live),
    "status": Json(status),
    "nodes": Json::array(layer.map(maze_node)),
  }
  if board is Some(m) {
    reply["width"] = Json(m.width)
    reply["height"] = Json(m.height)
    reply["open"] = Json::array(m.openings().map(mask => Json(mask)))
    reply["keyCell"] = Json(m.key_cell)
    reply["deadline"] = Json(m.deadline)
  }
  Json::object(reply).stringify()
}

///|
/// `maze_reset(size, seed, mode, deadline)` takes four positional Int32 values.
/// Size 0, 1 or 2 selects 41 × 25, 65 × 39 or 101 × 61 cells. Seed is 1..999999.
/// Mode 0 = plain, 1 = key, 2 = timed. Deadline is in minutes (0..30000).
/// Pass zero for the automatic cutoff in timed mode. Example: `maze_reset(1, 2130, 2, 0)`.
/// Returns JSON text. Invalid input returns ok=false without replacing the current maze.
#export_name("maze_reset")
pub fn maze_reset(
  size : Int32,
  seed : Int32,
  mode : Int32,
  deadline : Int32,
) -> String {
  if !js_is_strict_i32(size) ||
    !js_is_strict_i32(seed) ||
    !js_is_strict_i32(mode) ||
    !js_is_strict_i32(deadline) {
    return maze_error("迷宫参数必须为整数")
  }
  let play : @maze.Mode = match mode {
    0 => Plain
    1 => Key
    2 => Timed
    _ => return maze_error("未知的迷宫模式")
  }
  guard @maze.generate(size, seed, play, deadline~) is Some(board) else {
    return maze_error("地图尺寸、种子或限时超出范围")
  }
  let wave = board.simulate()
  maze_wave.val = Some(wave)
  maze_reply(wave, [wave.node(0).unwrap()], board=Some(board))
}

///|
/// Advance by precisely one BFS layer, equivalent to one game minute.
#export_name("maze_step")
pub fn maze_step() -> String {
  guard maze_wave.val is Some(wave) else {
    return maze_error("请先生成迷宫")
  }
  match wave.step() {
    Ok(layer) => maze_reply(wave, layer)
    Err(e) => maze_error(e.to_message())
  }
}

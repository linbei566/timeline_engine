///|
fn corruption_audit() -> Unit {
  let rules = weighted_rules()
  let source = @engine.TimelineEngine::start(rules)
  let outs : Array[Array[Int32]] = [
    [3 * 32 + 5, 1 * 32 + 1],
    [2 * 32 + 1],
    [3 * 32 + 1],
    [4 * 32 + 1],
    [],
  ]
  let ranking : @sim.Ranking[Int32, Int32] = {
    objective: @sim.Minimize,
    limit: 3,
    score: _ => Goal(7L),
  }
  let control = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    order=ByTime,
    history=@sim.Every(2),
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=5,
    max_steps=20,
  ).unwrap()
  let _ = control.step().unwrap()
  let mid = control.checkpoint("weighted").unwrap()
  let _ = control.run().unwrap()
  let done = control.checkpoint("weighted").unwrap()
  if mid.anchors.length() != 1 ||
    mid.frontier.length() != 1 ||
    mid.arrivals.length() != 1 ||
    done.status != @sim.Exhausted ||
    done.ranking is None {
    abort("CORRUPTION_BAD fixture shape")
  }
  let load = fn(data : @engine.SaveData[Int32, Int32]) {
    @engine.TimelineEngine::load(rules, data)
  }
  let decide = fn(c : @engine.ClockStatus, w : Int32) {
    weighted_decide(1, outs, c, w)
  }
  let key = fn(_ : @engine.ClockStatus, w : Int32) { w.to_string() }
  let mut checked = 0
  let must_err = fn(
    label : String,
    result : Result[
      @sim.Simulation[Int32, Int32, Unit, Int32, Unit],
      @engine.EngineError,
    ],
  ) {
    match result {
      Err(_) => checked += 1
      Ok(_) => abort("CORRUPTION_ACCEPTED " + label)
    }
  }
  let restore_weighted = fn(x : @sim.Progress[Int32, Int32, Int32, Int32]) {
    @sim.resume_search(
      x,
      load,
      decide,
      profile="weighted",
      state_key=Some(key),
      ranking=Some(ranking),
    )
  }
  must_err("version", restore_weighted({ ..mid, version: mid.version + 1, }))
  must_err("profile-field", restore_weighted({ ..mid, profile: "other", }))
  must_err(
    "profile-empty",
    @sim.resume_search(
      mid,
      load,
      decide,
      profile="",
      state_key=Some(key),
      ranking=Some(ranking),
    ),
  )
  must_err(
    "profile-mismatch",
    @sim.resume_search(
      mid,
      load,
      decide,
      profile="other",
      state_key=Some(key),
      ranking=Some(ranking),
    ),
  )
  must_err("max-depth-negative", restore_weighted({ ..mid, max_depth: -1, }))
  must_err("max-steps-negative", restore_weighted({ ..mid, max_steps: -1, }))
  must_err("attempted-negative", restore_weighted({ ..mid, attempted: -1, }))
  must_err(
    "attempted-over-budget",
    restore_weighted({ ..mid, attempted: mid.max_steps + 1, }),
  )
  must_err("rejected-negative", restore_weighted({ ..mid, rejected: -1, }))
  must_err(
    "attempt-accounting",
    restore_weighted({ ..mid, attempted: mid.attempted + 1, }),
  )
  must_err(
    "missing-last-rejection",
    restore_weighted({ ..mid, last_rejection: Some(NegativeDuration), }),
  )
  must_err(
    "by-depth-arrivals",
    restore_weighted({ ..mid, order: @sim.ByDepth, }),
  )
  let root_parent = mid.nodes.copy()
  root_parent[0] = { ..root_parent[0], parent: Some(0), }
  must_err("root-parent", restore_weighted({ ..mid, nodes: root_parent, }))
  let root_epoch = mid.nodes.copy()
  root_epoch[0] = {
    ..root_epoch[0],
    clock: { ..root_epoch[0].clock, history_epoch: 1, },
  }
  must_err("root-epoch", restore_weighted({ ..mid, nodes: root_epoch, }))
  let self_parent = mid.nodes.copy()
  self_parent[1] = { ..self_parent[1], parent: Some(1), }
  must_err("parent-self", restore_weighted({ ..mid, nodes: self_parent, }))
  let future_parent = mid.nodes.copy()
  future_parent[1] = { ..future_parent[1], parent: Some(999), }
  must_err("parent-oob", restore_weighted({ ..mid, nodes: future_parent, }))
  let no_step = mid.nodes.copy()
  no_step[1] = { ..no_step[1], step: None, }
  must_err("child-step-none", restore_weighted({ ..mid, nodes: no_step, }))
  let bad_depth = mid.nodes.copy()
  bad_depth[1] = { ..bad_depth[1], depth: bad_depth[1].depth + 1, }
  must_err("child-depth", restore_weighted({ ..mid, nodes: bad_depth, }))
  let bad_epoch = mid.nodes.copy()
  bad_epoch[1] = {
    ..bad_epoch[1],
    clock: { ..bad_epoch[1].clock, history_epoch: 1, },
  }
  must_err("child-epoch", restore_weighted({ ..mid, nodes: bad_epoch, }))
  let bad_carry = mid.nodes.copy()
  bad_carry[1] = {
    ..bad_carry[1],
    clock: { ..bad_carry[1].clock, carry_seconds: 60, },
  }
  must_err("child-carry", restore_weighted({ ..mid, nodes: bad_carry, }))
  let bad_merge = mid.nodes.copy()
  bad_merge[1] = { ..bad_merge[1], status: @sim.Merged(-1), }
  must_err("merge-target", restore_weighted({ ..mid, nodes: bad_merge, }))
  let wrong_status = mid.nodes.copy()
  wrong_status[1] = { ..wrong_status[1], status: @sim.Expanded, }
  must_err(
    "live-as-expanded",
    restore_weighted({ ..mid, nodes: wrong_status, }),
  )
  must_err("frontier-empty", restore_weighted({ ..mid, frontier: [], }))
  let wrong_frontier = mid.frontier.copy()
  wrong_frontier[0] = { ..wrong_frontier[0], id: 0, }
  must_err(
    "frontier-id",
    restore_weighted({ ..mid, frontier: wrong_frontier, }),
  )
  let no_moves = mid.frontier.copy()
  no_moves[0] = { ..no_moves[0], moves: [], }
  must_err(
    "frontier-empty-moves",
    restore_weighted({ ..mid, frontier: no_moves, }),
  )
  must_err(
    "status-exhausted",
    restore_weighted({ ..mid, status: @sim.Exhausted, }),
  )
  must_err("key-missing", restore_weighted({ ..mid, seen: None, }))
  must_err(
    "key-unexpected",
    @sim.resume_search(
      mid,
      load,
      decide,
      profile="weighted",
      ranking=Some(ranking),
    ),
  )
  must_err("anchor-none", restore_weighted({ ..mid, anchors: [], }))
  must_err(
    "anchor-duplicate",
    restore_weighted({ ..mid, anchors: [mid.anchors[0], mid.anchors[0]], }),
  )
  must_err(
    "anchor-oob",
    restore_weighted({ ..mid, anchors: [{ ..mid.anchors[0], id: 999, }], }),
  )
  must_err(
    "anchor-wrong-node",
    restore_weighted({ ..mid, anchors: [{ ..mid.anchors[0], id: 1, }], }),
  )
  must_err(
    "decrease-depth",
    @sim.resume_search(
      mid,
      load,
      decide,
      profile="weighted",
      state_key=Some(key),
      ranking=Some(ranking),
      max_depth=4,
    ),
  )
  must_err(
    "decrease-steps",
    @sim.resume_search(
      mid,
      load,
      decide,
      profile="weighted",
      state_key=Some(key),
      ranking=Some(ranking),
      max_steps=19,
    ),
  )
  // Completed read-only checkpoint: absence and ranking are fixed; widening
  // either hard limit or dropping required scoring state is invalid.
  must_err(
    "done-widen-depth",
    @sim.resume_search(
      done,
      load,
      decide,
      profile="weighted",
      state_key=Some(key),
      ranking=Some(ranking),
      max_depth=6,
    ),
  )
  must_err(
    "done-widen-steps",
    @sim.resume_search(
      done,
      load,
      decide,
      profile="weighted",
      state_key=Some(key),
      ranking=Some(ranking),
      max_steps=21,
    ),
  )
  must_err(
    "done-no-ranking",
    @sim.resume_search(
      done,
      load,
      decide,
      profile="weighted",
      state_key=Some(key),
    ),
  )
  let scores = done.ranking.unwrap().scores
  let bad_id = scores.copy()
  bad_id[0] = { ..bad_id[0], id: 999, }
  must_err(
    "rank-id-oob",
    restore_weighted({
      ..done,
      ranking: Some({ ..done.ranking.unwrap(), scores: bad_id, }),
    }),
  )
  let nonterminal = scores.copy()
  nonterminal[0] = { ..nonterminal[0], id: 0, }
  must_err(
    "rank-nonterminal",
    restore_weighted({
      ..done,
      ranking: Some({ ..done.ranking.unwrap(), scores: nonterminal, }),
    }),
  )
  let dup_rank = scores.copy()
  dup_rank[1] = { ..dup_rank[1], id: dup_rank[0].id, }
  must_err(
    "rank-duplicate",
    restore_weighted({
      ..done,
      ranking: Some({ ..done.ranking.unwrap(), scores: dup_rank, }),
    }),
  )
  let reversed = scores.copy()
  reversed[0] = scores[1]
  reversed[1] = scores[0]
  must_err(
    "rank-order",
    restore_weighted({
      ..done,
      ranking: Some({ ..done.ranking.unwrap(), scores: reversed, }),
    }),
  )
  let overflow : Array[@sim.SavedScore] = [
    scores[0],
    scores[1],
    scores[0],
    scores[1],
  ]
  must_err(
    "rank-overflow",
    restore_weighted({
      ..done,
      ranking: Some({ ..done.ranking.unwrap(), scores: overflow, }),
    }),
  )
  must_err(
    "rank-limit-changed",
    restore_weighted({
      ..done,
      ranking: Some({ ..done.ranking.unwrap(), limit: 4, }),
    }),
  )
  must_err(
    "rank-objective-changed",
    restore_weighted({
      ..done,
      ranking: Some({ ..done.ranking.unwrap(), objective: @sim.Maximize, }),
    }),
  )
  // Two genuinely in-flight paid moves for serial-structure checks.
  let many : Array[Array[Int32]] = [
    [1 * 32 + 5, 2 * 32 + 10, 3 * 32 + 15],
    [],
    [],
    [],
  ]
  let timed = @sim.start(
    source,
    fn(c, w) { weighted_decide(7, many, c, w) },
    order=ByTime,
    history=@sim.Every(1),
    max_depth=3,
    max_steps=3,
  ).unwrap()
  let _ = timed.step().unwrap()
  let two = timed.checkpoint("two").unwrap()
  if two.status != @sim.Running || two.arrivals.length() != 2 {
    abort("CORRUPTION_BAD arrivals fixture")
  }
  let restore_two = fn(x : @sim.Progress[Int32, Int32, Int32, Int32]) {
    @sim.resume_search(
      x,
      load,
      fn(c, w) { weighted_decide(7, many, c, w) },
      profile="two",
    )
  }
  let a0 = two.arrivals[0]
  let a1 = two.arrivals[1]
  must_err(
    "serial-zero",
    restore_two({ ..two, arrivals: [{ ..a0, serial: 0, }, a1], }),
  )
  must_err(
    "serial-negative",
    restore_two({ ..two, arrivals: [{ ..a0, serial: -1, }, a1], }),
  )
  must_err(
    "serial-over-attempted",
    restore_two({ ..two, arrivals: [{ ..a0, serial: two.attempted + 1, }, a1], }),
  )
  must_err(
    "serial-duplicate",
    restore_two({ ..two, arrivals: [a0, { ..a1, serial: a0.serial, }], }),
  )
  must_err(
    "arrival-parent-negative",
    restore_two({ ..two, arrivals: [{ ..a0, parent: -1, }, a1], }),
  )
  must_err(
    "arrival-parent-oob",
    restore_two({ ..two, arrivals: [{ ..a0, parent: 999, }, a1], }),
  )
  must_err(
    "arrival-parent-terminal",
    restore_two({ ..two, arrivals: [{ ..a0, parent: 1, }, a1], }),
  )
  must_err(
    "arrival-settled-timestamp",
    restore_two({ ..two, arrivals: [{ ..a0, save: two.anchors[0].save, }, a1], }),
  )
  must_err("arrival-status", restore_two({ ..two, status: @sim.Exhausted, }))
  println(
    "CORRUPTION_OK rejected_variants=\{checked} fixtures=mid,done,two_arrivals",
  )
}

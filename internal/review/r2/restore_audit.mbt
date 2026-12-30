///|
fn weighted_rules() -> @engine.StoryRules[Int32, Int32, Unit, Int32, Unit] {
  let origin = @engine.GameTime::new(2026, 3, 1, 0, 0).unwrap()
  {
    story_id: "r2.weighted",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(4).unwrap(),
    max_jumps: Some(20),
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, a) {
      if a < 0 {
        Err("blocked")
      } else {
        Ok({ duration_minutes: a % 32, committed_payload: a, })
      }
    },
    apply_action: fn(_, r) { { world: r.payload / 32, summary: "", } },
    collect_live_memories: fn(_, r) { [r.payload % 32] },
    observe_world: fn(_, _, _) { Err("unused") },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
fn weighted_build(seed : Int32) -> (Int32, Array[Array[Int32]]) {
  let n = 4 + seed % 3
  let outs : Array[Array[Int32]] = Array::makei(n, _ => [])
  let weights = [0, 0, 1, 2, 3, 5, 7]
  let mut state = seed * 233 + 47
  for i in 0..<n {
    if i == n - 1 {
      continue
    }
    state = next_seed(state)
    let count = state % 4
    for _k in 0..<count {
      state = next_seed(state)
      let dest = state % n
      state = next_seed(state)
      let weight = weights[state % weights.length()]
      let code = dest * 32 + weight
      if !outs[i].contains(code) {
        outs[i].push(code)
      }
    }
  }
  if outs[0].is_empty() {
    outs[0].push((seed % (n - 1) + 1) * 32 + 1 + seed % 3)
  }
  let sink = (n - 1) * 32 + 1 + seed % 4
  if !outs[0].contains(sink) {
    outs[0].push(sink)
  }
  (n, outs)
}

///|
fn weighted_decide(
  seed : Int32,
  outs : Array[Array[Int32]],
  _ : @engine.ClockStatus,
  w : Int32,
) -> @sim.Decision[Int32] {
  let choices = outs[w]
  if choices.is_empty() {
    if (w + seed) % 3 == 0 {
      Terminal("stop-\{w}")
    } else {
      Options([])
    }
  } else {
    let moves : Array[@engine.PlanStep[Int32]] = []
    for code in choices {
      moves.push(Act(code))
    }
    Options(moves)
  }
}

///|
fn weighted_ranking(seed : Int32) -> @sim.Ranking[Int32, Int32] {
  {
    objective: if seed % 2 == 0 {
      @sim.Minimize
    } else {
      @sim.Maximize
    },
    limit: 1 + seed % 4,
    // Every terminal has the same score and outcome class, so depth and
    // discovery-ID tie breaking is exercised throughout the weighted batch.
    score: _ => @sim.Goal(7L),
  }
}

///|
fn weighted_compare(
  seed : Int32,
  order : @sim.Order,
  history : @sim.History,
  pause : Int32,
  control : @sim.Simulation[Int32, Int32, Unit, Int32, Unit],
  restored : @sim.Simulation[Int32, Int32, Unit, Int32, Unit],
  p : @sim.Progress[Int32, Int32, Int32, Int32],
) -> Unit {
  let s = control.summary()
  if restored.summary() != s ||
    restored.frontier_ids() != control.frontier_ids() ||
    restored.in_flight() != control.in_flight() ||
    restored.terminal_ids() != control.terminal_ids() ||
    restored.ranked() != control.ranked() ||
    restored.best() != control.best() {
    let order_name = if order == @sim.ByDepth { "depth" } else { "time" }
    println(
      "RESTORE_BAD summary seed=\{seed} order=\{order_name} pause=\{pause} history=\{rhistory_text(history)} nodes=\{s.nodes}",
    )
    abort("restore summary")
  }
  let q = restored.checkpoint("weighted").unwrap()
  if q != p || q.seen != p.seen || q.ranking != p.ranking {
    println(
      "RESTORE_BAD checkpoint seed=\{seed} pause=\{pause} history=\{rhistory_text(history)}",
    )
    abort("restore checkpoint")
  }
  for id in 0..<s.nodes {
    if restored.path(id) != control.path(id) ||
      restored.try_node(id) != control.try_node(id) ||
      restored.node(id) != control.node(id) {
      println(
        "RESTORE_BAD node seed=\{seed} pause=\{pause} history=\{rhistory_text(history)} id=\{id}",
      )
      abort("restore node")
    }
  }
}

///|
fn weighted_compare_state(
  label : String,
  control : @sim.Simulation[Int32, Int32, Unit, Int32, Unit],
  restored : @sim.Simulation[Int32, Int32, Unit, Int32, Unit],
) -> Unit {
  let s = control.summary()
  if restored.summary() != s ||
    restored.frontier_ids() != control.frontier_ids() ||
    restored.in_flight() != control.in_flight() ||
    restored.terminal_ids() != control.terminal_ids() ||
    restored.ranked() != control.ranked() ||
    restored.best() != control.best() {
    println("RESTORE_BAD state label=\{label} nodes=\{s.nodes}")
    abort("restore state")
  }
  for id in 0..<s.nodes {
    if restored.path(id) != control.path(id) ||
      restored.try_node(id) != control.try_node(id) {
      println("RESTORE_BAD state node label=\{label} id=\{id}")
      abort("restore state node")
    }
  }
}

///|
fn weighted_late_and_ties() -> Unit {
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
  let histories : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(1),
    @sim.Every(2),
    @sim.Every(3),
  ]
  let mut runs = 0
  let mut pauses = 0
  for history in histories {
    let control = @sim.start(
      source,
      fn(c, w) { weighted_decide(1, outs, c, w) },
      order=ByTime,
      history~,
      state_key=Some((_, w) => w.to_string()),
      ranking=Some(ranking),
      max_depth=5,
      max_steps=20,
    ).unwrap()
    let mut pause = 0
    while true {
      let p = control.checkpoint("weighted").unwrap()
      let restored = @sim.resume_search(
        p,
        data => @engine.TimelineEngine::load(rules, data),
        fn(c, w) { weighted_decide(1, outs, c, w) },
        profile="weighted",
        state_key=Some((_, w) => w.to_string()),
        ranking=Some(ranking),
      ).unwrap()
      weighted_compare(1, ByTime, history, pause, control, restored, p)
      pauses += 1
      let s = control.summary()
      if s.status == @sim.Running {
        let a = control.step().unwrap()
        let b = restored.step().unwrap()
        if a != b {
          println(
            "RESTORE_BAD late next history=\{rhistory_text(history)} pause=\{pause}",
          )
          abort("late next")
        }
        pause += 1
      } else {
        break
      }
    }
    runs += 1
    let s = control.summary()
    if s.status != @sim.Exhausted ||
      s.nodes != 7 ||
      s.terminals != 2 ||
      s.attempted != 6 ||
      s.rejected != 0 ||
      s.merged != 0 ||
      control.node(4).unwrap().depth != 4 ||
      control.node(6).unwrap().depth != 2 ||
      control.ranked().length() != 2 ||
      control.ranked()[0].id != 6 ||
      control.ranked()[1].id != 4 ||
      control.ranked()[0].score != 7L ||
      control.ranked()[1].score != 7L ||
      control.best().unwrap().id != 6 {
      println(
        "LATE_BAD final history=\{rhistory_text(history)} nodes=\{s.nodes} terms=\{s.terminals} rank=\{control.ranked().length()}",
      )
      abort("late final")
    }
    let seen = control.checkpoint("weighted").unwrap().seen.unwrap()
    if seen.get("3") != Some(5) || seen.get("4") != Some(6) {
      println("LATE_BAD seen representative history=\{rhistory_text(history)}")
      abort("late seen")
    }
  }
  println(
    "LATE_SHALLOW_OK runs=\{runs} pause_restores=\{pauses} final_nodes=7 terminals=2 tied_score=7 final_rank_ids=6,4",
  )
}

///|
fn weighted_simultaneous_old_new() -> Unit {
  let rules = weighted_rules()
  let source = @engine.TimelineEngine::start(rules)
  let outs : Array[Array[Int32]] = [
    [1 * 32 + 0, 2 * 32 + 1],
    [3 * 32 + 1],
    [],
    [],
  ]
  let histories : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(1),
    @sim.Every(2),
  ]
  let mut restores = 0
  for history in histories {
    let control = @sim.start(
      source,
      fn(c, w) { weighted_decide(2, outs, c, w) },
      order=ByTime,
      history~,
      state_key=Some((_, w) => w.to_string()),
      max_depth=4,
      max_steps=10,
    ).unwrap()
    let p0 = control.checkpoint("weighted").unwrap()
    let r0 = @sim.resume_search(
      p0,
      data => @engine.TimelineEngine::load(rules, data),
      fn(c, w) { weighted_decide(2, outs, c, w) },
      profile="weighted",
      state_key=Some((_, w) => w.to_string()),
    ).unwrap()
    weighted_compare(2, ByTime, history, 0, control, r0, p0)
    restores += 1
    let first = control.step().unwrap()
    let first_r = r0.step().unwrap()
    if first.map(n => n.world) != [1] || first != first_r {
      println("SIMULTANEOUS_BAD first history=\{rhistory_text(history)}")
      abort("simultaneous first")
    }
    let p1 = control.checkpoint("weighted").unwrap()
    let r1 = @sim.resume_search(
      p1,
      data => @engine.TimelineEngine::load(rules, data),
      fn(c, w) { weighted_decide(2, outs, c, w) },
      profile="weighted",
      state_key=Some((_, w) => w.to_string()),
    ).unwrap()
    weighted_compare(2, ByTime, history, 1, control, r1, p1)
    restores += 1
    if p1.frontier.length() != 1 ||
      p1.arrivals.length() != 1 ||
      p1.arrivals[0].serial != 2 {
      println(
        "SIMULTANEOUS_BAD pause shape history=\{rhistory_text(history)} frontier=\{p1.frontier.length()} arrivals=\{p1.arrivals.length()}",
      )
      abort("simultaneous pause shape")
    }
    let second = control.step().unwrap()
    let second_r = r1.step().unwrap()
    if second.map(n => n.world) != [2, 3] ||
      second != second_r ||
      second[0].depth != 1 ||
      second[1].depth != 2 {
      println("SIMULTANEOUS_BAD second history=\{rhistory_text(history)}")
      abort("simultaneous second")
    }
    let s = control.summary()
    if s.status != @sim.Exhausted ||
      s.nodes != 4 ||
      s.terminals != 2 ||
      s.attempted != 3 ||
      s.rejected != 0 {
      println("SIMULTANEOUS_BAD summary history=\{rhistory_text(history)}")
      abort("simultaneous summary")
    }
    let p2 = control.checkpoint("weighted").unwrap()
    let r2 = @sim.resume_search(
      p2,
      data => @engine.TimelineEngine::load(rules, data),
      fn(c, w) { weighted_decide(2, outs, c, w) },
      profile="weighted",
      state_key=Some((_, w) => w.to_string()),
    ).unwrap()
    weighted_compare(2, ByTime, history, 2, control, r2, p2)
    restores += 1
  }
  println(
    "SIMULTANEOUS_OLD_NEW_OK histories=4 pause_restores=\{restores} first=[1] tied_batch=[2,3] old_serial=2",
  )
}

///|
fn weighted_raise_and_cuts() -> Unit {
  let rules = weighted_rules()
  let source = @engine.TimelineEngine::start(rules)
  let outs : Array[Array[Int32]] = [
    [3 * 32 + 5, 1 * 32 + 1],
    [2 * 32 + 1],
    [3 * 32 + 1],
    [4 * 32 + 1],
    [],
  ]
  let history = @sim.Every(2)
  let ranking : @sim.Ranking[Int32, Int32] = {
    objective: @sim.Minimize,
    limit: 3,
    score: _ => Goal(7L),
  }
  let low = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    order=ByTime,
    history~,
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=2,
    max_steps=4,
  ).unwrap()
  let p = low.checkpoint("weighted").unwrap()
  if p.status != @sim.Running || p.max_depth != 2 || p.max_steps != 4 {
    abort("RAISE_BAD low initial")
  }
  let raised_initial = @sim.resume_search(
    p,
    data => @engine.TimelineEngine::load(rules, data),
    fn(c, w) { weighted_decide(1, outs, c, w) },
    profile="weighted",
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=5,
    max_steps=20,
  ).unwrap()
  let high = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    order=ByTime,
    history~,
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=5,
    max_steps=20,
  ).unwrap()
  weighted_compare_state("raised-at-root", high, raised_initial)
  // Raise after the root has already produced a frontier and spent attempts.
  let low2 = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    order=ByTime,
    history~,
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=2,
    max_steps=4,
  ).unwrap()
  let high2 = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    order=ByTime,
    history~,
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=5,
    max_steps=20,
  ).unwrap()
  let _ = low2.step().unwrap()
  let _ = high2.step().unwrap()
  let p1 = low2.checkpoint("weighted").unwrap()
  if p1.status != @sim.Running || p1.attempted != 2 || p1.max_steps != 4 {
    abort("RAISE_BAD low pause1")
  }
  let raised = @sim.resume_search(
    p1,
    data => @engine.TimelineEngine::load(rules, data),
    fn(c, w) { weighted_decide(1, outs, c, w) },
    profile="weighted",
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=5,
    max_steps=20,
  ).unwrap()
  weighted_compare_state("raised-pause1", high2, raised)
  while high2.summary().status == @sim.Running {
    let a = high2.step().unwrap()
    let b = raised.step().unwrap()
    if a != b {
      abort("RAISE_BAD continuation batch")
    }
    weighted_compare_state("raised-continuation", high2, raised)
  }
  if high2.summary().status != @sim.Exhausted ||
    raised.summary() != high2.summary() ||
    raised.ranked() != high2.ranked() {
    abort("RAISE_BAD final")
  }
  // Once low reaches the depth cut, it cannot be reopened by a larger limit.
  let low3 = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    order=ByTime,
    history~,
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=2,
    max_steps=4,
  ).unwrap()
  let _ = low3.step().unwrap()
  let _ = low3.step().unwrap()
  let cut_state = low3.checkpoint("weighted").unwrap()
  let bad_depth = @sim.resume_search(
    cut_state,
    data => @engine.TimelineEngine::load(rules, data),
    fn(c, w) { weighted_decide(1, outs, c, w) },
    profile="weighted",
    state_key=Some((_, w) => w.to_string()),
    ranking=Some(ranking),
    max_depth=3,
    max_steps=20,
  )
  match bad_depth {
    Err(_) => ()
    Ok(_) => abort("RAISE_BAD reopened depth cut")
  }
  // A budget cut while paid arrivals remain in flight is also Running, but
  // has already discarded a frontier node; it may drain only, not grow.
  let paid = @sim.start(
    source,
    fn(c, w) { weighted_decide(1, outs, c, w) },
    order=ByTime,
    max_depth=2,
    max_steps=2,
  ).unwrap()
  let _ = paid.step().unwrap()
  let paid_p = paid.checkpoint("paid").unwrap()
  if paid_p.status != @sim.Running || paid_p.arrivals.length() != 1 {
    abort("CUT_BAD paid pause")
  }
  let paid_rest = @sim.resume_search(
    paid_p,
    data => @engine.TimelineEngine::load(rules, data),
    fn(c, w) { weighted_decide(1, outs, c, w) },
    profile="paid",
  ).unwrap()
  weighted_compare_state("paid-cut", paid, paid_rest)
  let bad_steps = @sim.resume_search(
    paid_p,
    data => @engine.TimelineEngine::load(rules, data),
    fn(c, w) { weighted_decide(1, outs, c, w) },
    profile="paid",
    max_steps=3,
  )
  match bad_steps {
    Err(_) => ()
    Ok(_) => abort("CUT_BAD reopened paid budget cut")
  }
  let paid_rest2 = @sim.resume_search(
    paid_p,
    data => @engine.TimelineEngine::load(rules, data),
    fn(c, w) { weighted_decide(1, outs, c, w) },
    profile="paid",
  ).unwrap()
  if paid.run().unwrap() != paid_rest2.run().unwrap() ||
    paid.summary().status != @sim.StepLimit {
    abort("CUT_BAD drain parity")
  }
  println(
    "RAISE_CUT_OK legal_raise=max_depth_2_to_5,max_steps_4_to_20 successful_resumes=4 locked_attempts=2",
  )
}

///|
fn weighted_pause_matrix(seed_count : Int32) -> Unit {
  let rules = weighted_rules()
  let source = @engine.TimelineEngine::start(rules)
  let histories : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(1),
    @sim.Every(2),
    @sim.Every(3),
  ]
  let mut runs = 0
  let mut pauses = 0
  let mut nodes = 0
  let mut merged = 0
  let mut terminals = 0
  let mut rng_ranked_ties = 0
  for seed in 1..<=seed_count {
    let (_, outs) = weighted_build(seed)
    let ranking = weighted_ranking(seed)
    for order in [@sim.ByDepth, @sim.ByTime] {
      for history in histories {
        let control = @sim.start(
          source,
          fn(c, w) { weighted_decide(seed, outs, c, w) },
          order~,
          history~,
          state_key=Some((_, w) => w.to_string()),
          ranking=Some(ranking),
          max_depth=4,
          max_steps=60,
        ).unwrap()
        let mut pause = 0
        while true {
          let p = control.checkpoint("weighted").unwrap()
          let restored = @sim.resume_search(
            p,
            data => @engine.TimelineEngine::load(rules, data),
            fn(c, w) { weighted_decide(seed, outs, c, w) },
            profile="weighted",
            state_key=Some((_, w) => w.to_string()),
            ranking=Some(ranking),
          ).unwrap()
          weighted_compare(seed, order, history, pause, control, restored, p)
          pauses += 1
          let s = control.summary()
          nodes += s.nodes
          merged += s.merged
          terminals += s.terminals
          let rk = control.ranked()
          for i in 1..<rk.length() {
            if rk[i - 1].goal == rk[i].goal && rk[i - 1].score == rk[i].score {
              rng_ranked_ties += 1
            }
          }
          if s.status == @sim.Running {
            let a = control.step().unwrap()
            let b = restored.step().unwrap()
            if a != b {
              println(
                "RESTORE_BAD next batch seed=\{seed} pause=\{pause} history=\{rhistory_text(history)}",
              )
              abort("restore next")
            }
            pause += 1
          } else {
            if restored.step().unwrap() != [] {
              println("RESTORE_BAD completed-step seed=\{seed}")
              abort("restore completed step")
            }
            break
          }
        }
        runs += 1
      }
    }
  }
  println(
    "WEIGHTED_PAUSE_OK seeds=\{seed_count} runs=\{runs} pause_positions=\{pauses} cumulative_nodes=\{nodes} cumulative_terminals=\{terminals} cumulative_merged=\{merged} rank_calls_with_ties=\{rng_ranked_ties}",
  )
}

///|
fn rhistory_text(history : @sim.History) -> String {
  match history {
    Full => "full"
    PathsOnly => "paths"
    Every(k) => "every-\{k}"
  }
}

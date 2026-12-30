///|
type AStep = @engine.PlanStep[@sim.Move[Int32, Int32]]

///|
priv struct Outcome {
  steps : Array[AStep]
  changed : Array[Int32]
  world : Int32
  memories : Array[Int32]
  clock : @engine.ClockStatus
}

///|
priv enum GoalKind {
  ByWorld
  ByWorldMemory
  ByFullState
  ByLooseState
  Impossible
}

///|
fn audit_rules() -> @engine.StoryRules[Int32, Int32, Unit, Int32, Int32] {
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  {
    story_id: "r1.audit",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(30).unwrap(),
    max_jumps: Some(40),
    policy: @engine.EnginePolicy::default(),
    initial_world: fn() { 0 },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _) { { world: w, summary: "", } },
    prepare_action: fn(_, _, a) {
      if a < 0 {
        Err("blocked")
      } else {
        Ok({ duration_minutes: a % 3, committed_payload: a, })
      }
    },
    apply_action: fn(w, r) { { world: w * 3 + r.payload + 1, summary: "", } },
    collect_live_memories: fn(_, r) { [r.payload] },
    observe_world: fn(_, _, o) {
      if o < 0 {
        Err("sealed")
      } else {
        Ok({ summary: "", fact_id: "audit", memories: [o, o + 1], })
      }
    },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
fn hash_mix(a : Int32, b : Int32) -> Int32 {
  ((a * 1103515245 + b * 12345 + 67891) & 0x7fffffff) % 1000003
}

///|
fn step_for_code(origin : @engine.GameTime, code : Int32) -> AStep {
  match code % 14 {
    0 => Act(Do(code % 9))
    1 => Act(Do(-1 - code % 3))
    2 => Act(Observe(code % 8))
    3 => Act(Observe(-1 - code % 3))
    4 => WaitSeconds([-3, 0, 1, 11, 59, 60, 61, 125][code % 8])
    5 => WaitMinutes([-1, 0, 1, 2, 7][code % 5])
    6 =>
      JumpToTime(
        origin
        .try_add_minutes([-1, 0, 1, 2, 3, 5][code % 6].to_int64())
        .unwrap(),
      )
    7 =>
      JumpToDate(origin.date().try_add_days([-1, 0, 1, 2][code % 4]).unwrap())
    8 => Act(Do((code * 7 + 3) % 19))
    9 => Act(Observe((code * 5 + 2) % 11))
    10 => WaitSeconds(code * 13 % 3600)
    11 => JumpToDate(origin.date().try_add_days(1 + code % 2).unwrap())
    12 => WaitSeconds(-1)
    _ => Act(Do(code % 5))
  }
}

///|
fn audit_alternatives(
  seed : Int32,
  original : Array[AStep],
  slot : Int32,
  clock : @engine.ClockStatus,
  world : Int32,
  memories : Array[Int32],
) -> Array[AStep] {
  let mut mix = hash_mix(
    seed + slot * 29,
    world +
    clock.carry_seconds +
    clock.history_epoch * 17 +
    clock.jumps_used * 41 +
    memories.length() * 101,
  )
  for m in memories {
    mix = hash_mix(mix, m + 1)
  }
  let count = mix % 4
  let out : Array[AStep] = []
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  for j in 0..<count {
    mix = hash_mix(mix, j * 7919 + slot)
    // Deliberately retain duplicates and occasional originals: the contract
    // skips originals, while first discovery breaks ties among duplicates.
    out.push(step_for_code(origin, mix % 20))
  }
  let original_is_rejected = if slot < original.length() {
    match original[slot] {
      Act(Do(a)) => a < 0
      Act(Observe(o)) => o < 0
      WaitSeconds(n) => n < 0
      WaitMinutes(n) => n < 0
      JumpToDate(_) | JumpToTime(_) => true
    }
  } else {
    false
  }
  if original_is_rejected {
    // Keep a deterministic escape hatch after an illegal baseline move. It
    // replaces at most the last offered alternative, preserving the 0..3 cap.
    let valid : AStep = match (seed + slot) % 7 {
      0 => Act(Do((seed + slot) % 8))
      1 => Act(Observe((seed + slot) % 6))
      2 => WaitSeconds([0, 1, 31, 3601][(seed + slot) % 4])
      3 => WaitMinutes([0, 1, 11][(seed + slot) % 3])
      4 => Act(Do((seed * 3 + slot) % 9))
      5 => Act(Observe((seed * 2 + slot) % 7))
      _ => WaitSeconds([1, 17, 125][(seed + slot) % 3])
    }
    if out.is_empty() {
      out.push(valid)
    } else {
      out[out.length() - 1] = valid
    }
  }
  out
}

///|
fn make_original(seed : Int32, n : Int32) -> Array[AStep] {
  let out : Array[AStep] = []
  let origin = @engine.GameTime::new(2026, 1, 1, 0, 0).unwrap()
  let mut x = seed * 104729 + 31
  for i in 0..<n {
    x = hash_mix(x, i + 97)
    let step : AStep = if seed % 2 == 0 {
      match x % 9 {
        0 => Act(Do(x % 7))
        1 => Act(Observe(x % 5))
        2 => WaitSeconds([0, 1, 17, 59, 3601][x % 5])
        3 => WaitMinutes([0, 1, 2, 13][x % 4])
        4 =>
          JumpToTime(
            origin.try_add_minutes([0, 1, 2, 4][x % 4].to_int64()).unwrap(),
          )
        5 => JumpToDate(origin.date().try_add_days([0, 1, 2][x % 3]).unwrap())
        6 => Act(Do(x % 3 * 3 + 2))
        7 => Act(Observe(x % 3))
        _ => WaitSeconds(0)
      }
    } else {
      step_for_code(origin, x % 20)
    }
    out.push(step)
  }
  out
}

///|
fn make_locked(seed : Int32, n : Int32) -> Array[Int32] {
  match seed % 6 {
    0 => []
    1 => [0]
    2 => [n - 1]
    3 => [0, 1, 0, -1, n + 1]
    4 => [if n > 1 { 1 } else { 0 }, n - 1]
    _ => [if n > 0 { 0 } else { 99 }]
  }
}

///|
fn is_locked(locked : Array[Int32], slot : Int32, n : Int32) -> Bool {
  for i in locked {
    if i == slot && i >= 0 && i < n {
      return true
    }
  }
  false
}

///|
priv struct Enumerator {
  source : @engine.TimelineEngine[Int32, Int32, Unit, Int32, Int32]
  seed : Int32
  original : Array[AStep]
  locked : Array[Int32]
  leaves : Array[Outcome]
  mut attempts : Int32
  mut rejected : Int32
  mut original_rejections : Int32
}

///|
fn Enumerator::walk(
  self : Enumerator,
  prefix : Array[AStep],
  slot : Int32,
) -> Unit {
  if slot == self.original.length() {
    let branch = @sim.try_informed(self.source, prefix).unwrap()
    let changed : Array[Int32] = []
    for i, s in prefix {
      if s != self.original[i] {
        changed.push(i)
      }
    }
    self.leaves.push({
      steps: prefix.copy(),
      changed,
      world: branch.world_snapshot(),
      memories: branch.memories_snapshot(),
      clock: branch.clock_status(),
    })
    return
  }
  let moves : Array[AStep] = [self.original[slot]]
  if !is_locked(self.locked, slot, self.original.length()) {
    let branch = @sim.try_informed(self.source, prefix).unwrap()
    for
      s in audit_alternatives(
        self.seed,
        self.original,
        slot,
        branch.clock_status(),
        branch.world_snapshot(),
        branch.memories_snapshot(),
      ) {
      if s != self.original[slot] {
        moves.push(s)
      }
    }
  }
  for i, s in moves {
    self.attempts += 1
    prefix.push(s)
    match @sim.try_informed(self.source, prefix) {
      Ok(_) => self.walk(prefix, slot + 1)
      Err(_) => {
        self.rejected += 1
        if i == 0 {
          self.original_rejections += 1
        }
      }
    }
    ignore(prefix.pop())
  }
}

///|
fn enumerate(
  source : @engine.TimelineEngine[Int32, Int32, Unit, Int32, Int32],
  seed : Int32,
  original : Array[AStep],
  locked : Array[Int32],
) -> Enumerator {
  let e : Enumerator = {
    source,
    seed,
    original,
    locked,
    leaves: [],
    attempts: 0,
    rejected: 0,
    original_rejections: 0,
  }
  e.walk([], 0)
  e
}

///|
fn goal_holds(
  kind : GoalKind,
  target : Outcome,
  clock : @engine.ClockStatus,
  world : Int32,
  memories : Array[Int32],
) -> Bool {
  match kind {
    ByWorld => world == target.world
    ByWorldMemory => world == target.world && memories == target.memories
    ByFullState =>
      world == target.world &&
      memories == target.memories &&
      clock == target.clock
    ByLooseState =>
      world % 19 == target.world % 19 &&
      memories.length() == target.memories.length()
    Impossible => world == -2147483647
  }
}

///|
fn oracle_best(
  leaves : Array[Outcome],
  kind : GoalKind,
  target : Outcome,
) -> Outcome? {
  let mut best : Outcome? = None
  for leaf in leaves {
    if !goal_holds(kind, target, leaf.clock, leaf.world, leaf.memories) {
      continue
    }
    let replace = match best {
      None => true
      Some(p) => {
        let c = leaf.changed.length()
        let pc = p.changed.length()
        if c != pc {
          c < pc
        } else if c == 0 {
          false
        } else {
          let prefix = leaf.changed[0]
          let pprefix = p.changed[0]
          prefix > pprefix
        }
      }
    }
    if replace {
      best = Some(leaf)
    }
  }
  best
}

///|
fn goal_label(kind : GoalKind) -> String {
  match kind {
    ByWorld => "world"
    ByWorldMemory => "world+mem"
    ByFullState => "full"
    ByLooseState => "loose"
    Impossible => "impossible"
  }
}

///|
fn solve(
  source : @engine.TimelineEngine[Int32, Int32, Unit, Int32, Int32],
  seed : Int32,
  original : Array[AStep],
  locked : Array[Int32],
  kind : GoalKind,
  target : Outcome,
  budget : Int32,
) -> @sim.RewriteSearch[Int32, Int32] {
  @sim.minimum_rewrite(
    source,
    original,
    fn(slot, c, k) {
      audit_alternatives(seed, original, slot, c, k.world, k.memories)
    },
    fn(c, k) { goal_holds(kind, target, c, k.world, k.memories) },
    max_steps=budget,
    protected_slots=locked,
  ).unwrap()
}

///|
fn goal_kinds() -> Array[GoalKind] {
  [ByWorld, ByWorldMemory, ByFullState, ByLooseState, Impossible]
}

///|
fn ints(xs : Array[Int32]) -> String {
  xs.map(x => x.to_string()).join(",")
}

///|
fn plan_text(best : @sim.RewritePlan[Int32, Int32]?) -> String {
  match best {
    None => "None"
    Some(p) => "Some(changed=[\{ints(p.changed)}])"
  }
}

///|
fn run_rewrite_fuzz(seed_count : Int32) -> Unit {
  let source = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  let mut searches = 0
  let mut cases = 0
  let mut valid_leaves = 0
  let mut oracle_attempts = 0
  let mut rejected_leaves = 0
  let mut original_rejected = 0
  let mut solved = 0
  let mut unsolved = 0
  let mut zero_edit = 0
  let mut nonzero_edit = 0
  let mut max_edit = 0
  let mut boundary_cases = 0
  let mut budget_probes = 0
  let mut partial_incumbents = 0
  let mut suboptimal_incumbents = 0
  let mut unreachable_cases = 0
  let mut min_boundary = 1000000
  let mut max_boundary = 0
  let mut menus0 = 0
  let mut menus1 = 0
  let mut menus2 = 0
  let mut menus3 = 0
  for seed in 1..<=seed_count {
    let n = 1 + seed % 5
    let original = make_original(seed, n)
    let locked = make_locked(seed, n)
    let en = enumerate(source, seed, original, locked)
    cases += 1
    valid_leaves += en.leaves.length()
    oracle_attempts += en.attempts
    rejected_leaves += en.rejected
    original_rejected += en.original_rejections
    if en.leaves.length() == 0 {
      unreachable_cases += 1
      continue
    }
    let branch0 = @sim.try_informed(source, []).unwrap()
    let menu0 = audit_alternatives(
      seed,
      [],
      0,
      branch0.clock_status(),
      branch0.world_snapshot(),
      branch0.memories_snapshot(),
    ).length()
    menus0 += if menu0 == 0 { 1 } else { 0 }
    menus1 += if menu0 == 1 { 1 } else { 0 }
    menus2 += if menu0 == 2 { 1 } else { 0 }
    menus3 += if menu0 == 3 { 1 } else { 0 }
    for ki, kind in goal_kinds() {
      let target = en.leaves[(seed * 5 + ki * 3) % en.leaves.length()]
      let expected = oracle_best(en.leaves, kind, target)
      let full = solve(source, seed, original, locked, kind, target, 1000000)
      searches += 1
      let why = "seed=\{seed} n=\{n} kind=\{goal_label(kind)} locked=[\{ints(locked)}] target(world=\{target.world}, mem=[\{ints(target.memories)}], carry=\{target.clock.carry_seconds}, epoch=\{target.clock.history_epoch}, jumps=\{target.clock.jumps_used})"
      if !full.complete {
        abort(
          "MISMATCH incomplete-at-full \{why} got best=\{plan_text(full.best)} attempted=\{full.attempted}",
        )
      }
      let ok = match (expected, full.best) {
        (None, None) => true
        (Some(e), Some(p)) => e.steps == p.steps && e.changed == p.changed
        _ => false
      }
      if !ok {
        let got = plan_text(full.best)
        let exp = match expected {
          Some(e) =>
            "Some(changed=[\{ints(e.changed)}],world=\{e.world},mem=[\{ints(e.memories)}],epoch=\{e.clock.history_epoch},carry=\{e.clock.carry_seconds})"
          None => "None"
        }
        abort(
          "MISMATCH full \{why}\n EXPECT \{exp}\n ACTUAL \{got}\n attempted=\{full.attempted} rejected=\{full.rejected} plainAttempts=\{en.attempts} leaves=\{en.leaves.length()}",
        )
      }
      if full.attempted > en.attempts {
        abort(
          "MISMATCH attempts > plain DFS at full \{why} attempted=\{full.attempted} plain=\{en.attempts}",
        )
      }
      match expected {
        Some(e) => {
          solved += 1
          if e.changed.length() == 0 {
            zero_edit += 1
          } else {
            nonzero_edit += 1
          }
          max_edit = max_edit.max(e.changed.length())
        }
        None => unsolved += 1
      }
      // Find the exact first complete budget. Every earlier budget must
      // return incomplete; the first complete budget must return the
      // independently exhaustively proved optimum.
      let first = if seed <= 128 {
        let mut found = -1
        let mut previous_cost = 1000000
        let mut saw_incumbent = false
        let optimum_cost = match expected {
          Some(e) => e.changed.length()
          None => 1000000
        }
        for b in 0..<=(en.attempts + 1) {
          budget_probes += 1
          let r = solve(source, seed, original, locked, kind, target, b)
          if r.complete {
            found = b
            break
          }
          if r.best is Some(p) {
            partial_incumbents += 1
            let cost = p.changed.length()
            if cost > previous_cost || cost < optimum_cost {
              abort(
                "MISMATCH incumbent regressed seed=\{seed} kind=\{goal_label(kind)} budget=\{b} cost=\{cost} previous=\{previous_cost} optimum=\{optimum_cost}",
              )
            }
            if cost > optimum_cost {
              suboptimal_incumbents += 1
            }
            previous_cost = cost
            saw_incumbent = true
            let witness = @sim.try_informed(source, p.steps).unwrap()
            if !goal_holds(
                kind,
                target,
                witness.clock_status(),
                witness.world_snapshot(),
                witness.memories_snapshot(),
              ) {
              abort(
                "MISMATCH incomplete non-goal witness \{why} b=\{b} plan=\{plan_text(Some(p))}",
              )
            }
          } else if saw_incumbent {
            abort(
              "MISMATCH incumbent disappeared seed=\{seed} kind=\{goal_label(kind)} budget=\{b}",
            )
          }
          if r.attempted != b {
            abort(
              "MISMATCH incomplete attempted seed=\{seed} kind=\{goal_label(kind)} budget=\{b} attempted=\{r.attempted}",
            )
          }
        }
        found
      } else {
        -1
      }
      if seed <= 128 {
        if first < 0 {
          abort(
            "MISMATCH no complete budget through plain DFS total +1: \{why} plain=\{en.attempts}",
          )
        }
        boundary_cases += 1
        min_boundary = min_boundary.min(first)
        max_boundary = max_boundary.max(first)
        let at = solve(source, seed, original, locked, kind, target, first)
        budget_probes += 1
        let ok_at = match (expected, at.best) {
          (None, None) => true
          (Some(e), Some(p)) => e.steps == p.steps && e.changed == p.changed
          _ => false
        }
        if !ok_at || !at.complete {
          abort(
            "MISMATCH first-complete budget \{why} budget=\{first} actual=\{plan_text(at.best)} complete=\{at.complete}",
          )
        }
        if first > 0 {
          let before = solve(
            source,
            seed,
            original,
            locked,
            kind,
            target,
            first - 1,
          )
          budget_probes += 1
          if before.complete {
            abort(
              "MISMATCH budget-minus-one complete \{why} budget=\{first - 1}",
            )
          }
        }
      }
    }
  }
  println(
    "REWRITE_FUZZ_OK seeds=\{seed_count} generated_cases=\{cases} goal_searches=\{searches} unreachable_cases=\{unreachable_cases} valid_full_leaves=\{valid_leaves} plain_attempted_edges=\{oracle_attempts} rejected_attempts=\{rejected_leaves} original_rejected_attempts=\{original_rejected} solved=\{solved} no_solution=\{unsolved} zero_edit=\{zero_edit} nonzero_edit=\{nonzero_edit} max_min_edits=\{max_edit} boundary_cases=\{boundary_cases} budget_probes=\{budget_probes} partial_incumbents=\{partial_incumbents} suboptimal_incumbents=\{suboptimal_incumbents} first_complete_budget_range=\{min_boundary}..\{max_boundary} root_menu_hist_0_1_2_3=\{menus0},\{menus1},\{menus2},\{menus3}",
  )
}

///|
fn rewrite_edges_audit() -> Unit {
  let source = @engine.TimelineEngine::start(audit_rules(), minute_jumps=true)
  let never = fn(
    _ : Int32,
    _ : @engine.ClockStatus,
    _ : @sim.Knowledge[Int32, Int32],
  ) -> Array[AStep] {
    abort("empty transcript must not ask for alternatives")
  }
  for budget in [-7, 0, 3] {
    let yes = @sim.minimum_rewrite(
      source,
      [],
      never,
      fn(_, _) { true },
      max_steps=budget,
    ).unwrap()
    let yes_ok = match yes.best {
      Some(p) => p.steps.is_empty() && p.changed.is_empty()
      None => false
    }
    if !yes.complete || !yes_ok || yes.attempted != 0 || yes.rejected != 0 {
      println("REWRITE_EDGE_BAD empty success budget=\{budget}")
      abort("empty success")
    }
    let no = @sim.minimum_rewrite(
      source,
      [],
      never,
      fn(_, _) { false },
      max_steps=budget,
    ).unwrap()
    let no_ok = match no.best {
      None => true
      Some(_) => false
    }
    if !no.complete || !no_ok || no.attempted != 0 || no.rejected != 0 {
      println("REWRITE_EDGE_BAD empty rejection budget=\{budget}")
      abort("empty rejection")
    }
  }
  let bad : Array[AStep] = [Act(Do(-1))]
  let alternatives = fn(_, _, _) -> Array[AStep] {
    [WaitSeconds(-1), Act(Do(1)), WaitSeconds(-1)]
  }
  let goal = fn(_, k : @sim.Knowledge[Int32, Int32]) { k.world == 2 }
  let none = @sim.minimum_rewrite(source, bad, alternatives, goal, max_steps=-4).unwrap()
  let none_ok = match none.best {
    None => true
    Some(_) => false
  }
  if none.complete || !none_ok || none.attempted != 0 || none.rejected != 0 {
    println("REWRITE_EDGE_BAD negative budget")
    abort("negative budget")
  }
  let short = @sim.minimum_rewrite(source, bad, alternatives, goal, max_steps=2).unwrap()
  let short_cost = match short.best {
    None => 999
    Some(p) => p.changed.length()
  }
  if short.complete ||
    short.attempted != 2 ||
    short.rejected != 2 ||
    short_cost != 999 ||
    short.last_rejection != Some(NegativeDuration) {
    println("REWRITE_EDGE_BAD illegal baseline minus-one budget")
    abort("illegal baseline budget")
  }
  let exact = @sim.minimum_rewrite(source, bad, alternatives, goal, max_steps=3).unwrap()
  let exact_ok = match exact.best {
    Some(p) => p.steps == [Act(Do(1))] && p.changed == [0]
    None => false
  }
  if !exact.complete ||
    exact.attempted != 3 ||
    exact.rejected != 2 ||
    !exact_ok ||
    exact.last_rejection != Some(NegativeDuration) {
    println("REWRITE_EDGE_BAD illegal baseline exact budget")
    abort("illegal baseline exact budget")
  }
  println("REWRITE_EDGES_OK empty_paths=6 budget_cases=2")
}

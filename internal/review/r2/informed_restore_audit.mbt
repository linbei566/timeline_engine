///|
fn rw_rules() -> @engine.StoryRules[Int32, Int32, Unit, Int32, Int32] {
  let origin = @engine.GameTime::new(2026, 4, 1, 0, 0).unwrap()
  {
    story_id: "r2.rewind",
    rules_version: "1",
    origin,
    max_date: origin.date().try_add_days(3).unwrap(),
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
        Ok({ summary: "", fact_id: "r2", memories: [o, o + 1], })
      }
    },
    can_arrive: fn(_, _) { Ok(()) },
  }
}

///|
fn rw_decide(
  c : @engine.ClockStatus,
  k : @sim.Knowledge[Int32, Int32],
) -> @sim.Decision[@sim.Move[Int32, Int32]] {
  let elapsed = c.current_time.to_epoch_minutes() - c.origin.to_epoch_minutes()
  let mem = k.memories
  if c.history_epoch == 0 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.is_empty() {
    return Options([
      Act(Observe(10)),
      Act(Observe(20)),
      Act(Observe(-1)),
      Act(Observe(10)),
    ])
  }
  if c.history_epoch == 0 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.length() == 2 {
    if mem == [10, 11] {
      return Options([Act(Do(1))])
    } else if mem == [20, 21] {
      return Options([Act(Do(4))])
    }
  }
  if c.history_epoch == 0 &&
    elapsed == 1L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] || mem == [20, 21, 4] {
      return Options([JumpToTime(c.origin)])
    }
  }
  if c.history_epoch == 1 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] || mem == [20, 21, 4] {
      return Options([WaitSeconds(60)])
    }
  }
  if c.history_epoch == 1 &&
    elapsed == 1L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] || mem == [20, 21, 4] {
      return Options([JumpToTime(c.origin)])
    }
  }
  if c.history_epoch == 2 &&
    elapsed == 0L &&
    c.carry_seconds == 0 &&
    mem.length() == 3 {
    if mem == [10, 11, 1] {
      return Terminal("ten")
    } else if mem == [20, 21, 4] {
      return Terminal("twenty")
    }
  }
  Terminal("unexpected")
}

///|
fn rw_key(c : @engine.ClockStatus, k : @sim.Knowledge[Int32, Int32]) -> String {
  let facts = k.memories.map(m => m.to_string()).join(",")
  "\{c.current_time.to_epoch_minutes()}/\{c.carry_seconds}/\{c.jumps_used}/\{c.active_action_count}/\{c.memory_count}/\{c.history_epoch}/\{k.world}/[\{facts}]"
}

///|
fn rw_ranking(
  objective : @sim.Objective,
  limit : Int32,
) -> @sim.Ranking[@sim.Knowledge[Int32, Int32], @sim.Move[Int32, Int32]] {
  {
    objective,
    limit,
    score: node => {
      if node.world.memories.is_empty() {
        @sim.Fallback(0L)
      } else {
        @sim.Goal(node.world.memories[0].to_int64())
      }
    },
  }
}

///|
fn rw_check(
  history : @sim.History,
  pause : Int32,
  control : @sim.InformedSimulation[Int32, Int32, Unit, Int32, Int32],
  restored : @sim.InformedSimulation[Int32, Int32, Unit, Int32, Int32],
  p : @sim.Progress[
    @sim.Knowledge[Int32, Int32],
    @sim.Move[Int32, Int32],
    Int32,
    Int32,
  ],
) -> Unit {
  let s = control.summary()
  if restored.summary() != s ||
    restored.frontier_ids() != control.frontier_ids() ||
    restored.in_flight() != control.in_flight() ||
    restored.terminal_ids() != control.terminal_ids() ||
    restored.ranked() != control.ranked() ||
    restored.best() != control.best() {
    println(
      "INFORMED_RESTORE_BAD summary history=\{rhistory_text(history)} pause=\{pause}",
    )
    abort("informed restore summary")
  }
  let q = restored.checkpoint("rw").unwrap()
  if q != p ||
    q.seen != p.seen ||
    q.ranking != p.ranking ||
    q.anchors != p.anchors {
    println(
      "INFORMED_RESTORE_BAD checkpoint history=\{rhistory_text(history)} pause=\{pause}",
    )
    abort("informed restore checkpoint")
  }
  for id in 0..<s.nodes {
    if restored.path(id) != control.path(id) ||
      restored.try_node(id) != control.try_node(id) ||
      restored.node(id) != control.node(id) {
      println(
        "INFORMED_RESTORE_BAD node history=\{rhistory_text(history)} pause=\{pause} id=\{id}",
      )
      abort("informed restore node")
    }
  }
}

///|
fn informed_rewind_pause_matrix() -> Unit {
  let rules = rw_rules()
  let source = @engine.TimelineEngine::start(rules, minute_jumps=true)
  let histories : Array[@sim.History] = [
    @sim.Full,
    @sim.PathsOnly,
    @sim.Every(1),
    @sim.Every(2),
    @sim.Every(3),
  ]
  let mut runs = 0
  let mut restores = 0
  for objective in [@sim.Maximize, @sim.Minimize] {
    let ranking = rw_ranking(objective, 5)
    for history in histories {
      let control = @sim.start_informed(
        source,
        rw_decide,
        history~,
        state_key=Some(rw_key),
        ranking=Some(ranking),
        max_depth=6,
        max_steps=1000,
      ).unwrap()
      let mut pause = 0
      while true {
        let p = control.checkpoint("rw").unwrap()
        let restored = @sim.resume_informed(
          p,
          data => @engine.TimelineEngine::load(rules, data, minute_jumps=true),
          rw_decide,
          profile="rw",
          state_key=Some(rw_key),
          ranking=Some(ranking),
        ).unwrap()
        rw_check(history, pause, control, restored, p)
        restores += 1
        if control.summary().status == @sim.Running {
          let a = control.step().unwrap()
          let b = restored.step().unwrap()
          if a != b {
            println(
              "INFORMED_RESTORE_BAD batch history=\{rhistory_text(history)} pause=\{pause}",
            )
            abort("informed restore batch")
          }
          pause += 1
        } else {
          break
        }
      }
      runs += 1
      let s = control.summary()
      let ranked = control.ranked()
      let best_score = if objective == @sim.Maximize { 20L } else { 10L }
      let second_score = if objective == @sim.Maximize { 10L } else { 20L }
      let best_id = if objective == @sim.Maximize { 11 } else { 10 }
      if s.status != @sim.Exhausted ||
        s.nodes != 12 ||
        s.terminals != 2 ||
        s.attempted != 12 ||
        s.rejected != 1 ||
        s.merged != 1 ||
        ranked.length() != 2 ||
        ranked[0].score != best_score ||
        ranked[1].score != second_score ||
        control.best().unwrap().id != best_id {
        println(
          "INFORMED_RESTORE_BAD final history=\{rhistory_text(history)} nodes=\{s.nodes} ranks=\{ranked.length()}",
        )
        abort("informed restore final")
      }
      let seen = control.checkpoint("rw").unwrap().seen.unwrap()
      let mut root_seen = false
      for _, id in seen {
        if id == 0 {
          root_seen = true
        }
      }
      if !root_seen {
        abort("INFORMED_RESTORE_BAD seen root")
      }
    }
  }
  println(
    "INFORMED_REWIND_PAUSE_OK runs=\{runs} pause_restores=\{restores} nodes_each=12 terminals=2 merged=1 rewinds=2 histories=5 objectives=2",
  )
}

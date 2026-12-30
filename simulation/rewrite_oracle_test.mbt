///|
/// Exhaust all 128 replacement masks in numeric order. Bit 6 represents
/// the first slot, so a smaller mask breaks ties toward later divergence.
/// Alternatives depend on the prefix. Some are rejected by live rules.
test "minimum rewrite agrees with independent subset enumeration and exact budgets" {
  let source = @engine.TimelineEngine::start({
    ..toy_rules(),
    apply_action: (w, r) => { world: (w * 3 + r.payload) % 13, summary: "", },
  })
  source.enable_acceleration(@engine.AccelerationOptions::new(w => w))
  for seed in 1..<13 {
    let locked = seed % 7
    let target = seed * 5 % 13
    let baseline : Array[@engine.PlanStep[@simulation.Move[Int32, Unit]]] = Array::makei(
      7,
      i => Act(Do((seed + i) % 3)),
    )
    let mut expected : Int32? = None
    for mask in 0..<128 {
      if (mask & (64 >> locked)) != 0 {
        continue
      }
      let mut state = 0
      for i in 0..<7 {
        let mut payload = (seed + i) % 3
        if (mask & (64 >> i)) != 0 {
          if state == 9 {
            state = -1
            break
          }
          payload = 3 + state % 4
        }
        state = (state * 3 + payload) % 13
      }
      if state == target &&
        !(expected is Some(x) && x.popcnt() <= mask.popcnt()) {
        expected = Some(mask)
      }
    }
    let run = fn(budget) {
      @simulation.minimum_rewrite(
        source,
        baseline,
        (_, _, k) => [Act(Do(if k.world == 9 { -1 } else { 3 + k.world % 4 }))],
        (_, k) => k.world == target,
        protected_slots=[locked],
        max_steps=budget,
      ).unwrap()
    }
    let result = run(254)
    assert_true(result.complete)
    let exact = result.attempted
    assert_eq(run(exact), result)
    for budget in [0, 7, exact / 2, exact - 1, exact] {
      let search = run(budget)
      assert_eq(search.complete, budget >= exact)
      assert_eq(search.attempted, budget.min(exact))
      let actual = search.best.map(fn(plan) {
        let mut mask = 0
        for i in plan.changed {
          mask = mask | (64 >> i)
        }
        mask
      })
      if search.complete {
        assert_eq(actual, expected)
      }
      if search.best is Some(plan) {
        assert_false(plan.changed.contains(locked))
        assert_eq(
          @simulation.try_informed(source, plan.steps).unwrap().world_snapshot(),
          target,
        )
        for i, op in plan.steps {
          assert_eq(plan.changed.contains(i), op != baseline[i])
        }
      }
    }
  }
  assert_eq(source.world_snapshot(), 0)
}

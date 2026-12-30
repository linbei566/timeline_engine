///|
test "a remembered observation changes the choices in the same classroom" {
  let source = @classroom.start_sandbox_session()
  let routes = @sim.start_informed(
    source,
    @bet.decide,
    max_depth=4,
    max_steps=5,
  ).unwrap()
  assert_eq(routes.step().unwrap()[0].step, Some(JumpToDate(@bet.public_wall)))
  assert_eq(
    routes.step().unwrap()[0].step,
    Some(Act(Observe(InspectPublicCapsule(DeskMate)))),
  )
  let back = routes.step().unwrap()[0]
  assert_eq(back.clock.current_time, source.clock_status().origin)
  assert_eq(back.world.world, source.world_snapshot())
  assert_true(back.world.memories.contains(KnownSecret(DeskMateFruit)))
  assert_true(source.memories_snapshot().is_empty())
  let answers = routes
    .step()
    .unwrap()
    .map(n => n.world.world.player_capsule_text)
  assert_eq(answers, ["西瓜", "芒果干"])
}

///|
test "one protected-history rewrite turns a lost bet into a win" {
  let result = @bet.solve(false, false)
  let before = result.before
  let after = result.after.unwrap()
  let changed = result.changed
  assert_eq(changed, [3])
  assert_eq(before.player_capsule_text, "西瓜")
  assert_eq(before.cola_debt, PlayerOwesDeskMate)
  assert_eq(after.player_capsule_text, "芒果干")
  assert_eq(after.cola_debt, DeskMateOwesPlayer)
  assert_false(after.asked_dm_in_this_timeline)
}

///|
test "a correct answer costs zero and a protected wrong answer has no solution" {
  for locked in [false, true] {
    let good = @bet.solve(true, locked)
    assert_true(
      good.same_world &&
      !good.initially_known &&
      good.after_read &&
      good.retained,
    )
    assert_eq(good.origin, good.back)
    assert_eq(good.changed, [])
    assert_eq(good.length, 7)
    assert_eq(good.after.unwrap().cola_debt, DeskMateOwesPlayer)
  }
  let stuck = @bet.solve(false, true)
  assert_eq(stuck.changed, [])
  assert_true(stuck.after is None)
  assert_eq(stuck.before.cola_debt, PlayerOwesDeskMate)
}

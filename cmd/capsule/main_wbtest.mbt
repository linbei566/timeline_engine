///|
test "a remembered observation changes the choices in the same classroom" {
  let source = @classroom.start_sandbox_session()
  let routes = @sim.start_informed(source, decide, max_depth=4, max_steps=5).unwrap()
  assert_eq(routes.step().unwrap()[0].step, Some(JumpToDate(public_wall)))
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
  let (before, after, changed) = play()
  assert_eq(changed, [3])
  assert_eq(before.player_capsule_text, "西瓜")
  assert_eq(before.cola_debt, PlayerOwesDeskMate)
  assert_eq(after.player_capsule_text, "芒果干")
  assert_eq(after.cola_debt, DeskMateOwesPlayer)
  assert_false(after.asked_dm_in_this_timeline)
}

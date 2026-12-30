///|
test "before and after reloading the ferry search" {
  let sim = begin(4)
  ignore(sim.step().unwrap())
  ignore(sim.step().unwrap())
  assert_eq(report(sim).endings.map(e => e.status), [Unknown, Unknown, Unknown])
  let file = @wire.encode(sim.checkpoint(profile).unwrap()).unwrap()
  let next = reload(file).unwrap()
  assert_eq(next.frontier_ids(), [2])
  assert_eq(next.in_flight(), 1)
  assert_eq(sim.run().unwrap().status, StepLimit)
  assert_eq(report(sim).endings[2].status, Unknown)
  assert_eq(next.run().unwrap().status, Exhausted)
  let verified = report(next)
  assert_eq(verified.endings.map(e => e.status), [
    Reachable(3),
    Reachable(4),
    Unreachable,
  ])
  let path = next.path(3).unwrap()
  assert_eq(path, [Act(Do(ReadSign)), Act(Observe("map")), Act(Do(Shortcut))])
  let source = @engine.TimelineEngine::start(rules())
  let witness = @sim.try_informed(source, path).unwrap()
  assert_false(late(witness.clock_status()))
  assert_eq(witness.memories_snapshot(), ["path"])
  assert_eq(verified.violations[0].count, 2)
  assert_eq(verified.violations[0].id, 4)
  assert_eq(
    next.node(4).unwrap().clock.current_time.format(),
    "2026-07-28 08:07",
  )
  let control = begin(8)
  ignore(control.run().unwrap())
  assert_eq(verified, report(control))
  assert_eq(next.checkpoint(profile), control.checkpoint(profile))
}

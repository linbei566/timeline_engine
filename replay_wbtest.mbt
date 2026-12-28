///|
/// The live frontier still contains the suffix that a checkpoint replay must
/// be able to re-fire. A failed trial must not mutate that frontier.
test "checkpoint overlays ignore future IDs and preserve the source on replay" {
  let names = ["before", "boundary", "future", "later"]
  let positions = fired_map_from_array(names)
  let trial = FiredTracker::overlay(positions, 2)
  assert_true(trial.contains("before"))
  assert_true(trial.contains("boundary"))
  assert_false(trial.contains("future"))
  assert_false(trial.contains("later"))
  trial.record("later")
  trial.record("introduced")
  assert_true(trial.contains("later"))
  assert_true(trial.contains("introduced"))
  assert_false(trial.contains("future"))
  assert_true(trial.added_ids == ["later", "introduced"])
  assert_eq(positions.length(), 4)
  assert_eq(positions["later"], 3)
  assert_false(positions.contains("introduced"))
  let fresh = FiredTracker::overlay(positions, 0)
  assert_false(fresh.contains("before"))
  let forward = FiredTracker::overlay(positions, names.length())
  assert_true(forward.contains("later"))
  assert_false(forward.contains("introduced"))
}

///|
test "an owned replay numbers events from zero in firing order" {
  let owned = FiredTracker::owned([], Map([]))
  owned.record("z")
  owned.record("a")
  assert_true(owned.added_ids == ["z", "a"])
  assert_eq(owned.base_set["z"], 0)
  assert_eq(owned.base_set["a"], 1)
  assert_true(owned.contains("z"))
  assert_true(owned.contains("a"))
  let prefix = FiredTracker::overlay(owned.base_set, 1)
  assert_true(prefix.contains("z"))
  assert_false(prefix.contains("a"))
}

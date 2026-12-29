///|
/// Side-by-side snapshots. The action suffixes start at the first unequal
/// *record*, even if two branches have reused the same sequence number.
/// Event arrays are set differences by ID, in each branch's firing order.
/// Memory counts do not reveal or compare the memories themselves.
#derive(Eq, Debug)
pub struct TimelineDiff[W, A] {
  left_world : W
  right_world : W
  left_time : GameTime
  right_time : GameTime
  common_actions : Int32
  left_actions : Array[ActionRecord[A]]
  right_actions : Array[ActionRecord[A]]
  left_only_event_ids : Array[String]
  right_only_event_ids : Array[String]
  left_memory_count : Int32
  right_memory_count : Int32
}

///|
/// Copy a live session without consuming a jump. Clock (including seconds),
/// sequence cursor, active history, memories and spent quota are inherited.
/// The child starts a new history epoch at zero with no last report. If the
/// parent uses acceleration, the child gets its own frontier and fresh cache.
/// Only immutable configuration, callbacks and schedule metadata are shared.
/// As with save(), provide clone hooks for mutable action/event/memory payloads.
pub fn[W, A, E, M, O] TimelineEngine::fork(
  self : TimelineEngine[W, A, E, M, O],
) -> Result[TimelineEngine[W, A, E, M, O], EngineError] {
  let (world, fired, watermark, _) = match scratch_current_for_mutation(self) {
    Err(e) => return Err(e)
    Ok(state) => state
  }
  let memories = clone_memories_with(self.clone_memory, self.memories)
  // The source already owns a deduplicated list. Rebuild only the optional
  // buckets, referring to the child's copies, even when all keys collide.
  let memory_buckets : Map[String, Array[M]]? = match self.memory_key {
    None => None
    Some(key) => {
      let buckets : Map[String, Array[M]] = Map([])
      for m in memories {
        let k = key(m)
        match buckets.get(k) {
          None => buckets[k] = [m]
          Some(bucket) => bucket.push(m)
        }
      }
      Some(buckets)
    }
  }
  let child = {
    ..self,
    world,
    world_watermark_min: watermark,
    world_trusted_for_frontier: true,
    active_actions: clone_action_records(self.clone_action, self.active_actions),
    fired_event_ids: if fired.overlay {
      clone_strings(self.fired_event_ids)
    } else {
      fired.added_ids
    },
    memories,
    memory_buckets,
    last_report: None,
    history_epoch: 0,
    accel: None,
  }
  if self.accel is Some(cache) {
    child.enable_acceleration(cache.options)
  }
  Ok(child)
}

///|
fn[A] branch_suffix(
  actions : Array[ActionRecord[A]],
  start : Int32,
  clone_action : ((A) -> A)?,
) -> Array[ActionRecord[A]] {
  Array::makei(actions.length() - start, fn(i) {
    clone_action_record(clone_action, actions[start + i])
  })
}

///|
/// Compare two sessions without recording cache hits, executing live actions
/// or touching the clock. Compares rule metadata and time/budget options.
/// As with load(), the host must version changes to callbacks and schedules.
/// Returned worlds and differing action suffixes are isolated from both sessions.
pub fn[W, A : Eq, E, M, O] TimelineEngine::diff(
  self : TimelineEngine[W, A, E, M, O],
  other : TimelineEngine[W, A, E, M, O],
) -> Result[TimelineDiff[W, A], EngineError] {
  if self.rules.story_id != other.rules.story_id {
    return Err(SaveStoryMismatch("branches belong to different stories"))
  }
  if self.rules_meta() != other.rules_meta() ||
    self.max_time != other.max_time ||
    self.minute_jumps != other.minute_jumps ||
    self.max_events_per_minute != other.max_events_per_minute {
    return Err(SaveVersionMismatch("branches use different rules or limits"))
  }
  let (left_world, left_fired, _, _) = match
    scratch_current_for_mutation(self) {
    Err(e) => return Err(e)
    Ok(state) => state
  }
  let (right_world, right_fired, _, _) = match
    scratch_current_for_mutation(other) {
    Err(e) => return Err(e)
    Ok(state) => state
  }
  let left = self.active_actions
  let right = other.active_actions
  let mut common_actions = 0
  while common_actions < left.length() &&
        common_actions < right.length() &&
        left[common_actions] == right[common_actions] {
    common_actions = common_actions + 1
  }
  Ok({
    left_world,
    right_world,
    left_time: self.current_time,
    right_time: other.current_time,
    common_actions,
    left_actions: branch_suffix(left, common_actions, self.clone_action),
    right_actions: branch_suffix(right, common_actions, other.clone_action),
    left_only_event_ids: self.fired_event_ids.filter(fn(id) {
      !right_fired.contains(id)
    }),
    right_only_event_ids: other.fired_event_ids.filter(fn(id) {
      !left_fired.contains(id)
    }),
    left_memory_count: self.memory_count(),
    right_memory_count: other.memory_count(),
  })
}

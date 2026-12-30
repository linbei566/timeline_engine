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
/// parent uses acceleration, the child gets its own frontier and no initial
/// checkpoint. Both checkpoint intervals count new work from the fork.
/// Immutable histories share storage until either branch writes. Provide
/// clone hooks for mutable payloads to eagerly isolate them at fork.
pub fn[W, A, E, M, O] TimelineEngine::fork(
  self : TimelineEngine[W, A, E, M, O],
) -> Result[TimelineEngine[W, A, E, M, O], EngineError] {
  let (world, fired, watermark, _) = match scratch_current_for_mutation(self) {
    Err(e) => return Err(e)
    Ok(state) => state
  }
  // Never expose the backing arrays. Mark BOTH owners before returning.
  // Forking a shared child again leaves all older owners protected as well.
  let actions = if self.clone_action is None {
    self.shared_actions = true
    self.active_actions
  } else {
    clone_action_records(self.clone_action, self.active_actions)
  }
  let (memories, memory_buckets) = if self.clone_memory is None {
    self.shared_memories = true
    (self.memories, self.memory_buckets)
  } else {
    let ms = clone_memories_with(self.clone_memory, self.memories)
    // Buckets hold immutable chains of positions, never the source's M.
    (ms, self.memory_buckets.map(b => b.copy()))
  }
  if fired.overlay {
    self.shared_fired = true
  }
  let child = {
    ..self,
    world,
    world_watermark_min: watermark,
    world_trusted_for_frontier: true,
    active_actions: actions,
    shared_fired: fired.overlay,
    fired_event_ids: if fired.overlay {
      self.fired_event_ids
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
    // scratch_current_for_mutation already isolated the world. The tracker
    // holds a complete positional index in both overlay and replay modes.
    let child_cache = new_accel_cache(
      child,
      cache.options,
      world,
      child.fired_event_ids,
      fired.base_set,
      watermark,
      true,
    )
    child_cache.checkpoint_work_limit = cache.checkpoint_work_limit
    child_cache.checkpoint_work_base = frontier_work(child_cache.frontier)
    child.accel = Some(child_cache)
  }
  Ok(child)
}

///|
fn[W, A, E, M, O] check_branch_contract(
  self : TimelineEngine[W, A, E, M, O],
  other : TimelineEngine[W, A, E, M, O],
) -> Result[Unit, EngineError] {
  if self.rules.story_id != other.rules.story_id {
    return Err(SaveStoryMismatch("branches belong to different stories"))
  }
  if self.rules_meta() != other.rules_meta() ||
    self.max_time != other.max_time ||
    self.minute_jumps != other.minute_jumps ||
    self.max_events_per_minute != other.max_events_per_minute {
    return Err(SaveVersionMismatch("branches use different rules or limits"))
  }
  Ok(())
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
  if check_branch_contract(self, other) is Err(e) {
    return Err(e)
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
  // Unmodified forks share all three histories. IDs can be skipped
  // for a set difference, never for comparing reconstructed summaries.
  let same_ids = physical_equal(self.fired_event_ids, other.fired_event_ids)
  let mut common_actions = if physical_equal(left, right) {
    left.length()
  } else {
    0
  }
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
    left_actions: copy_action_slice(self.clone_action, left[common_actions:]),
    right_actions: copy_action_slice(other.clone_action, right[common_actions:]),
    left_only_event_ids: if same_ids {
      []
    } else {
      self.fired_event_ids.filter(fn(id) { !right_fired.contains(id) })
    },
    right_only_event_ids: if same_ids {
      []
    } else {
      other.fired_event_ids.filter(fn(id) { !left_fired.contains(id) })
    },
    left_memory_count: self.memory_count(),
    right_memory_count: other.memory_count(),
  })
}

///|
/// The first differing position in the two active event streams. A missing
/// log means that side ended after exactly `index` identical entries.
#derive(Eq, Debug)
pub struct EventDifference {
  index : Int32
  left : TriggeredEventLog?
  right : TriggeredEventLog?
}

///|
/// Reconstruct the active event stream, including summaries and timestamps.
/// Full replay is intentional: live storage retains only IDs. Discarded
/// timelines, observations and transient jump reports are not replayed.
/// Does not mutate the session or its acceleration telemetry.
pub fn[W, A, E, M, O] TimelineEngine::trace_events(
  self : TimelineEngine[W, A, E, M, O],
) -> Result[Array[TriggeredEventLog], EngineError] {
  let logs = []
  match
    replay_world_from_state(
      self.rules,
      self.static_index,
      self.clone_action,
      self.clone_event,
      self.max_events_per_minute,
      (self.rules.initial_world)(),
      FiredTracker::owned([], Map([])),
      self.rules.origin.to_epoch_minutes() + 1L,
      self.active_actions[:],
      0,
      self.current_time,
      logs=Some(logs),
    ) {
    Err(e) => Err(e)
    Ok(_) => Ok(logs)
  }
}

///|
/// Compare active streams in firing order, including equal IDs whose
/// timestamps or summaries changed. This identifies observable divergence,
/// not proof of a unique causal explanation or equality of arbitrary worlds.
pub fn[W, A, E, M, O] TimelineEngine::first_event_difference(
  self : TimelineEngine[W, A, E, M, O],
  other : TimelineEngine[W, A, E, M, O],
) -> Result[EventDifference?, EngineError] {
  if check_branch_contract(self, other) is Err(e) {
    return Err(e)
  }
  let left = match self.trace_events() {
    Err(e) => return Err(e)
    Ok(logs) => logs
  }
  let right = match other.trace_events() {
    Err(e) => return Err(e)
    Ok(logs) => logs
  }
  let mut index = 0
  while index < left.length() &&
        index < right.length() &&
        left[index] == right[index] {
    index += 1
  }
  if index == left.length() && index == right.length() {
    Ok(None)
  } else {
    Ok(Some({ index, left: left.get(index), right: right.get(index), }))
  }
}

///|
/// Export a self-contained save snapshot (Layer 1 + Layer 2 only).
/// Modifying the engine afterwards does NOT mutate the exported SaveData.
pub fn[W, A, E, M, O] TimelineEngine::save(
  self : TimelineEngine[W, A, E, M, O],
) -> SaveData[A, M] {
  {
    format_version: current_save_format_version,
    story_id: self.rules.story_id,
    rules_version: self.rules.rules_version,
    max_jumps: self.rules.max_jumps,
    policy: self.rules.policy,
    current_time: self.current_time,
    carry_seconds: self.carry_seconds,
    next_seq: self.next_seq,
    active_actions: clone_action_records(self.clone_action, self.active_actions),
    memories: clone_memories_with(self.clone_memory, self.memories),
    jumps_used: self.jumps_used,
  }
}

///|
/// Restore a session cleanly from a SaveData envelope, optionally binding an immutable
/// `static_events` table (must match the static events used by the story) and optional
/// deep-clone hooks (`clone_action`, `clone_event`, `clone_memory`) for mutable payloads.
/// Validates format_version, story_id, rules_version, quota/policy binding, static events,
/// bounds, and re-validates every historical action against its contemporaneous world state.
/// On failure, returns Err without corrupting any existing session.
pub fn[W, A : Eq, E, M, O] TimelineEngine::load(
  rules : StoryRules[W, A, E, M, O],
  data : SaveData[A, M],
  static_events~ : Array[ScheduledEvent[E]] = [],
  clone_action~ : ((A) -> A)? = None,
  clone_event~ : ((E) -> E)? = None,
  clone_memory~ : ((M) -> M)? = None,
) -> Result[TimelineEngine[W, A, E, M, O], EngineError] {
  match validate_story_rules(rules) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let static_index = match
    build_static_event_index(
      rules.origin,
      rules.max_date,
      static_events,
      clone_event~,
    ) {
    Err(e) => return Err(e)
    Ok(idx) => idx
  }
  if data.format_version != current_save_format_version {
    return Err(
      SaveVersionMismatch(
        "expected format_version=" +
        current_save_format_version.to_string() +
        ", got " +
        data.format_version.to_string(),
      ),
    )
  }
  if data.story_id != rules.story_id {
    return Err(
      SaveStoryMismatch(
        "expected story_id=" + rules.story_id + ", got " + data.story_id,
      ),
    )
  }
  if data.rules_version != rules.rules_version {
    return Err(
      SaveVersionMismatch(
        "expected rules_version=" +
        rules.rules_version +
        ", got " +
        data.rules_version,
      ),
    )
  }
  if data.max_jumps != rules.max_jumps {
    return Err(
      SaveVersionMismatch(
        "saved max_jumps quota does not match active session rules",
      ),
    )
  }
  if data.policy != rules.policy {
    return Err(
      SaveVersionMismatch(
        "saved engine policy does not match active session rules",
      ),
    )
  }
  if data.next_seq < 1 {
    return Err(CorruptedSave("saved next_seq must be at least 1"))
  }
  if !data.current_time.is_valid() {
    return Err(CorruptedSave("saved current_time is not a valid calendar time"))
  }
  if data.current_time < rules.origin ||
    data.current_time.date() > rules.max_date {
    return Err(CorruptedSave("saved current_time out of bounds"))
  }
  if data.carry_seconds < 0 || data.carry_seconds >= 60 {
    return Err(CorruptedSave("saved carry_seconds out of range 0..59"))
  }
  if data.jumps_used < 0 {
    return Err(CorruptedSave("saved jumps_used is negative"))
  }
  match rules.max_jumps {
    Some(limit) =>
      if data.jumps_used > limit {
        return Err(CorruptedSave("saved jumps_used exceeds max_jumps"))
      }
    None => ()
  }
  // Verify actions are chronologically valid, consistent with policy, and within [origin, current_time].
  let kept = clone_action_records(clone_action, data.active_actions)
  let mut last_seq = 0
  let mut last_completed : GameTime? = None
  let mut last_eff : GameTime? = None
  for i = 0; i < kept.length(); i = i + 1 {
    let rec = kept[i]
    if rec.seq <= last_seq || rec.seq >= data.next_seq {
      return Err(CorruptedSave("invalid action sequence ordering"))
    }
    if !rec.started_at.is_valid() || !rec.completed_at.is_valid() {
      return Err(CorruptedSave("invalid action calendar timestamps"))
    }
    if rec.started_at < rules.origin || rec.completed_at < rec.started_at {
      return Err(CorruptedSave("invalid action timestamps"))
    }
    if rec.completed_at.date() > rules.max_date {
      return Err(
        CorruptedSave(
          "action #" +
          rec.seq.to_string() +
          " completed_at exceeds rules.max_date",
        ),
      )
    }
    let expected_after = expected_after_minute_events(
      rules.policy,
      rec.started_at,
      rec.completed_at,
    )
    if rec.after_minute_events != expected_after {
      return Err(
        CorruptedSave(
          "action #" +
          rec.seq.to_string() +
          " after_minute_events does not match policy",
        ),
      )
    }
    match (rules.policy.action_completion, last_completed) {
      (ApplyAtCompletion, Some(prev_end)) =>
        if rec.started_at < prev_end {
          return Err(CorruptedSave("overlapping action timestamps"))
        }
      _ => ()
    }
    let eff = rec.effective_time(rules.policy.action_completion)
    if eff > data.current_time {
      return Err(
        CorruptedSave("action effective_time exceeds saved current_time"),
      )
    }
    match last_eff {
      Some(prev) =>
        if eff < prev {
          return Err(CorruptedSave("actions out of chronological order"))
        }
      None => ()
    }
    last_seq = rec.seq
    last_completed = Some(rec.completed_at)
    last_eff = Some(eff)
  }
  let (rebuilt_world, rebuilt_fired, _, fin_wm) = match
    replay_and_validate_to(
      rules,
      static_index,
      clone_action,
      clone_event,
      kept,
      data.current_time,
    ) {
    Err(e) => return Err(e)
    Ok(res) => res
  }
  Ok({
    rules,
    static_index,
    clone_action,
    clone_event,
    clone_memory,
    current_time: data.current_time,
    carry_seconds: data.carry_seconds,
    world: rebuilt_world,
    world_watermark_min: fin_wm,
    world_trusted_for_frontier: true,
    next_seq: data.next_seq,
    active_actions: kept,
    fired_event_ids: rebuilt_fired,
    memories: clone_memories_with(clone_memory, data.memories),
    jumps_used: data.jumps_used,
    last_report: None,
    history_epoch: 0,
    accel: None,
  })
}

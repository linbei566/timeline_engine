///|
/// Jump to a calendar date, preserving HH:MM and the legacy same-day policy.
pub fn[W, A, E, M, O] TimelineEngine::jump_to_date(
  self : TimelineEngine[W, A, E, M, O],
  target : CalendarDate,
) -> Result[StepReport[A, M], EngineError] {
  date_jump(self, target, preview=false)
}

///|
/// Convenience wrapper that parses raw (year, month, day) before performing transactional jump.
pub fn[W, A, E, M, O] TimelineEngine::jump_to_ymd(
  self : TimelineEngine[W, A, E, M, O],
  year : Int32,
  month : Int32,
  day : Int32,
) -> Result[StepReport[A, M], EngineError] {
  match CalendarDate::new(year, month, day) {
    None =>
      Err(
        InvalidDate(
          year.to_string() + "-" + month.to_string() + "-" + day.to_string(),
        ),
      )
    Some(date) => self.jump_to_date(date)
  }
}

///|
/// Run the full date jump (including can_arrive) without committing any
/// engine state. jump_consumed indicates what a successful commit would cost.
pub fn[W, A, E, M, O] TimelineEngine::preview_jump_to_date(
  self : TimelineEngine[W, A, E, M, O],
  target : CalendarDate,
) -> Result[StepReport[A, M], EngineError] {
  date_jump(self, target, preview=true)
}

///|
fn[W, A, E, M, O] date_jump(
  self : TimelineEngine[W, A, E, M, O],
  target : CalendarDate,
  preview~ : Bool,
) -> Result[StepReport[A, M], EngineError] {
  if !target.is_valid() {
    return Err(InvalidDate(target.format()))
  }
  if target == self.current_time.date() &&
    self.rules.policy.same_day_jump == Reject {
    return Err(SameDayRejected)
  }
  match self.current_time.try_with_date(target) {
    None => Err(InvalidDate(target.format()))
    Some(t) => jump_transaction(self, t, preview~)
  }
}

///|
/// Jump to an exact minute, including within a day. Requires minute_jumps=true
/// on start/load. Only the exact current minute is a no-op. Date-only calls
/// retain their same_day_jump policy. Successful moves reset carry_seconds.
pub fn[W, A, E, M, O] TimelineEngine::jump_to_time(
  self : TimelineEngine[W, A, E, M, O],
  target : GameTime,
) -> Result[StepReport[A, M], EngineError] {
  exact_jump(self, target, preview=false)
}

///|
/// Preview an exact jump. Same checks and report as jump_to_time, with no
/// changes to the clock, quota, memories, last report, history or cache stats.
pub fn[W, A, E, M, O] TimelineEngine::preview_jump_to_time(
  self : TimelineEngine[W, A, E, M, O],
  target : GameTime,
) -> Result[StepReport[A, M], EngineError] {
  exact_jump(self, target, preview=true)
}

///|
fn[W, A, E, M, O] exact_jump(
  self : TimelineEngine[W, A, E, M, O],
  target : GameTime,
  preview~ : Bool,
) -> Result[StepReport[A, M], EngineError] {
  if !self.minute_jumps {
    return Err(ArrivalBlocked("exact jumps require minute_jumps=true"))
  }
  if !target.is_valid() {
    return Err(InvalidDate(target.format()))
  }
  jump_transaction(self, target, preview~)
}

///|
fn[W, A, E, M, O] jump_transaction(
  self : TimelineEngine[W, A, E, M, O],
  requested : GameTime,
  preview~ : Bool,
) -> Result[StepReport[A, M], EngineError] {
  let target = if requested < self.rules.origin {
    match self.rules.policy.before_origin {
      Unreachable => return Err(BeforeOrigin)
      ClampToOrigin => self.rules.origin
    }
  } else {
    requested
  }
  if exceeds_end(target, self.rules.max_date, self.max_time) {
    return Err(AfterMaxDate)
  }
  let from_time = self.current_time
  if target == from_time {
    let report : StepReport[A, M] = {
      direction: NoChange,
      from_time,
      to_time: from_time,
      triggered_events: [],
      invalidated_event_ids: [],
      pruned_actions: [],
      added_memories: [],
      action_summary: None,
      jump_consumed: false,
    }
    if !preview {
      self.last_report = Some(
        clone_step_report_with(report, self.clone_action, self.clone_memory),
      )
    }
    return Ok(report)
  }
  if self.jumps_used >= max_i32 || self.history_epoch >= max_i32 {
    return Err(NoJumpsRemaining)
  }
  if self.rules.max_jumps is Some(limit) && self.jumps_used >= limit {
    return Err(NoJumpsRemaining)
  }
  if target > from_time {
    forward_to(self, target, jump=true, preview~)
  } else {
    rewind_to(self, target, preview~)
  }
}

///|
/// Upper bound, including ALL actions effective at target. Both action
/// policies maintain nondecreasing effective times even after a rewind.
fn[A] retained_count(
  actions : Array[ActionRecord[A]],
  policy : ActionCompletionPolicy,
  target : GameTime,
) -> Int32 {
  let mut lo = 0
  let mut hi = actions.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if actions[mid].effective_time(policy) <= target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Reconstruct just the suffix after the best compatible checkpoint. No
/// retention of the ArrayView beyond this call, no copies of retained actions.
fn[W, A, E, M, O] rewind_to(
  self : TimelineEngine[W, A, E, M, O],
  target : GameTime,
  preview~ : Bool,
) -> Result[StepReport[A, M], EngineError] {
  let n = retained_count(
    self.active_actions,
    self.rules.policy.action_completion,
    target,
  )
  let kept = self.active_actions[:n]
  let target_min = target.to_epoch_minutes()
  let checkpoint = match self.accel {
    Some(cache) =>
      match find_best_checkpoint(cache.checkpoints, kept, target_min) {
        Some(cp) => Some((cache, cp))
        None => None
      }
    None => None
  }
  let (start_world, tracker, wm, idx, kind) = match checkpoint {
    Some((cache, cp)) =>
      (
        (cache.options.clone_world_deep)(cp.world),
        FiredTracker::overlay(cache.frontier.fired_set, cp.fired_count),
        cp.watermark_min,
        cp.prefix_len,
        HitCheckpoint,
      )
    None =>
      (
        (self.rules.initial_world)(),
        FiredTracker::owned([], Map([])),
        self.rules.origin.to_epoch_minutes() + 1L,
        0,
        if self.accel is Some(_) {
          RanFullReplay
        } else {
          NoCache
        },
      )
  }
  let world = match
    replay_world_from_state(
      self.rules,
      self.static_index,
      self.clone_action,
      self.clone_event,
      self.max_events_per_minute,
      start_world,
      tracker,
      wm,
      kept,
      idx,
      target,
    ) {
    Err(e) => return Err(e)
    Ok((w, _)) => w
  }
  if (self.rules.can_arrive)(clone_for_readonly_callback(self, world), target)
    is Err(reason) {
    return Err(ArrivalBlocked(reason))
  }
  // Every pruned action is effective strictly AFTER target. Therefore, up
  // to target the deterministic event stream is a prefix of the old one.
  // The borrowed part was verified when the checkpoint was created.
  let fired_count = tracker.prefix_len + tracker.added_ids.length()
  if fired_count > self.fired_event_ids.length() {
    return Err(
      EventIdConflict("rewind produced more events than the active history"),
    )
  }
  for i = 0; i < tracker.added_ids.length(); i = i + 1 {
    if self.fired_event_ids[tracker.prefix_len + i] != tracker.added_ids[i] {
      return Err(
        EventIdConflict("rewind diverged from the active event history"),
      )
    }
  }
  // Copy the two report suffixes once at their final sizes. A preview must
  // own the returned arrays even though the engine retains its entire history.
  let invalidated = self.fired_event_ids[fired_count:].to_owned()
  let pruned = copy_action_slice(self.clone_action, self.active_actions[n:])
  let report : StepReport[A, M] = {
    direction: Backward,
    from_time: self.current_time,
    to_time: target,
    triggered_events: [],
    invalidated_event_ids: invalidated,
    pruned_actions: pruned,
    added_memories: [],
    action_summary: None,
    jump_consumed: true,
  }
  if preview {
    return Ok(report)
  }
  // Commit only after all fallible work. Retained checkpoints and event IDs
  // still describe the same prefix. Remove just the abandoned suffix.
  if self.accel is Some(cache) {
    while cache.checkpoints.last() is Some(cp) &&
          !checkpoint_matches_prefix(cp, kept, target_min) {
      ignore(cache.checkpoints.pop())
    }
    cache.actions_since_checkpoint = 0
    // Only retained work after the surviving checkpoint can count towards
    // the next adaptive snapshot. A long replay may already be due here.
    cache.checkpoint_work_base = match cache.checkpoints.last() {
      Some(cp) => checkpoint_position(cp, true)
      None => 0L
    }
  }
  if self.shared_actions && n < self.active_actions.length() {
    self.active_actions = kept.to_owned()
    self.shared_actions = false
  } else if !self.shared_actions {
    self.active_actions.truncate(n)
  }
  self.carry_seconds = 0
  self.jumps_used = self.jumps_used + 1
  self.history_epoch = self.history_epoch + 1
  record_cache_step(self, kind)
  commit_step_world_and_frontier(self, world, tracker, target, false)
  self.last_report = Some(
    clone_step_report_with(report, self.clone_action, self.clone_memory),
  )
  Ok(report)
}

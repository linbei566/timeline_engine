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
fn[M : Eq] validate_and_index_memories(
  memories : Array[M],
  memory_key : ((M) -> String)?,
) -> Result[Map[String, Array[M]]?, EngineError] {
  let n = memories.length()
  match memory_key {
    Some(kf) => {
      let buckets : Map[String, Array[M]] = Map([])
      for i = 0; i < n; i = i + 1 {
        let m = memories[i]
        let key = kf(m)
        match buckets.get(key) {
          None => buckets[key] = [m]
          Some(bucket) => {
            for j = 0; j < bucket.length(); j = j + 1 {
              if bucket[j] == m {
                return Err(CorruptedSave("duplicate memory entry in save"))
              }
            }
            bucket.push(m)
          }
        }
      }
      Ok(Some(buckets))
    }
    None => {
      for i = 0; i < n; i = i + 1 {
        let m = memories[i]
        for j = 0; j < i; j = j + 1 {
          if memories[j] == m {
            return Err(CorruptedSave("duplicate memory entry in save"))
          }
        }
      }
      Ok(None)
    }
  }
}

///|
/// A retained action whose `effective_time` lies on `rules.max_date` can survive a backward
/// jump ONLY when `BeforeOriginPolicy::ClampToOrigin` clamps an earlier date back to
/// `rules.origin == eff` (requiring `origin.date() > 0001-01-01`).
fn can_rewind_retaining_last_day_eff(
  policy : EnginePolicy,
  origin : GameTime,
  prev_eff : GameTime,
) -> Bool {
  policy.before_origin == ClampToOrigin &&
  prev_eff == origin &&
  origin.date().to_epoch_days() > min_epoch_days
}

///|
/// Sound necessary lower bound (1 vs 2 rewinds) for an `ApplyAtStart` overlap/incomplete
/// boundary `(prev_rec -> target_t)` where `prev_rec.started_at <= target_t < prev_rec.completed_at`:
/// If `prev_rec` finishes on `max_date`, both `prev_rec.started_at` and `target_t` lie on the
/// same earlier day (`prev_start_day == target_day < max_date`), `target_t`'s HH:MM is strictly
/// earlier than `prev_rec.completed_at`'s HH:MM, and `ClampToOrigin` cannot retain `prev_rec`
/// at `origin`, then any single jump from `F >= prev_rec.completed_at` (pinned to `max_date`
/// with `F_tod >= prev_end_tod`) either lands on `target_day` strictly AFTER `target_t`,
/// lands on a later day `> target_day`, or lands on `< prev_start_day` (pruning `prev_rec`).
/// Thus reaching `target_t` while retaining `prev_rec` strictly requires >= 2 rewinds across
/// 2-day, 3-day, 4-day, 5-day, and arbitrary N-day stories. When `target_day > prev_start_day`,
/// waiting on `max_date` to `max(prev_end_tod, prev_start_tod)` and jumping once to `prev_start_day`
/// reaches `target_t` in 1 jump, so this returns `1L` with zero false positives.
fn[A] min_rewinds_for_apply_at_start_overlap(
  policy : EnginePolicy,
  origin : GameTime,
  max_date : CalendarDate,
  prev_rec : ActionRecord[A],
  target_t : GameTime,
) -> Int64 {
  let last_day = max_date.to_epoch_days()
  let prev_end_day = prev_rec.completed_at.date().to_epoch_days()
  let target_day = target_t.date().to_epoch_days()
  let prev_start_day = prev_rec.started_at.date().to_epoch_days()
  if prev_end_day == last_day &&
    prev_start_day < last_day &&
    target_day == prev_start_day {
    let target_tod = target_t.hour * 60 + target_t.minute
    let prev_end_tod = prev_rec.completed_at.hour * 60 +
      prev_rec.completed_at.minute
    let can_clamp_retain = policy.before_origin == ClampToOrigin &&
      prev_rec.started_at == origin &&
      origin.date().to_epoch_days() > min_epoch_days
    if target_tod < prev_end_tod && !can_clamp_retain {
      return 2L
    }
  }
  1L
}

///|
/// A gap and an ApplyAtStart overlap at the same boundary can share one
/// rewind. Exact jumps lift the locked-HH:MM restriction, but cannot prune
/// anything after an action already effective at the last reachable minute.
fn[A] rewind_cost(
  policy : EnginePolicy,
  origin : GameTime,
  end_time : GameTime,
  minute_jumps : Bool,
  prev : ActionRecord[A],
  target : GameTime,
) -> Result[Int64, EngineError] {
  let eff = prev.effective_time(policy.action_completion)
  if eff >= end_time {
    return Err(CorruptedSave("rewind after final instant is unreachable"))
  }
  if minute_jumps {
    return Ok(1L)
  }
  if eff.date() == end_time.date() &&
    !can_rewind_retaining_last_day_eff(policy, origin, eff) {
    return Err(
      CorruptedSave("rewind after retained max_date action is unreachable"),
    )
  }
  if target < prev.completed_at {
    Ok(
      min_rewinds_for_apply_at_start_overlap(
        policy,
        origin,
        end_time.date(),
        prev,
        target,
      ),
    )
  } else {
    Ok(1L)
  }
}

///|
/// Restore a session cleanly from a `SaveData` envelope, optionally binding an immutable
/// `static_events` table (must match the static events used by the story), optional
/// deep-clone hooks (`clone_action`, `clone_event`, `clone_memory`) for mutable payloads,
/// optional `memory_key` for bucket-indexed memory verification & subsequent live deduplication,
/// and optional `max_events_per_minute` to enforce a compositional per-game-minute event cap.
///
/// `memory_key` contract (caller responsibility):
/// - Must be deterministic, stable, and side-effect-free, and satisfy
///   `m1 == m2 => memory_key(m1) == memory_key(m2)`.
/// - If `M` embeds mutable containers (`Array`/`Map`/`Ref`), provide a true deep-copy
///   `clone_memory` that preserves both `Eq` equality and `memory_key` output.
/// - Complexity: expected `O(1)` per lookup (overall `O(M)` verification) under well-distributed
///   keys; worst-case `O(B)` per bucket scan (`B` = bucket length), degrading to `O(M^2)`
///   cumulative comparisons under full key collision. Omitting `memory_key` keeps the legacy
///   `O(M^2)` linear scan and leaves the loaded session on linear live deduplication (callers
///   must re-pass `memory_key` to `load()` to restore indexed live deduplication).
///
/// Rebind the same recurring_rules, minute_jumps and max_time used by start.
/// dynamic_revision is an optional per-scan optimization with the same contract as start. Like origin,
/// max_date and schedules, these are host rules: version changes with rules_version.
/// Validation scope: verifies `format_version`, `story_id`, `rules_version`, quota/policy
/// binding, static events, memory uniqueness, bounds, deterministic historical replay, and
/// sound necessary-condition screening for chronological/rewind bounds (not a complete proof
/// of full historical reachability for arbitrary tampered saves).
/// Note: `history_epoch` resets to `0` for the newly loaded session; hosts using
/// `actions_since` must reset their cached `(known_epoch, after_seq)` cursor after `load`.
/// On failure, returns `Err` without corrupting any existing session.
pub fn[W, A : Eq, E, M : Eq, O] TimelineEngine::load(
  rules : StoryRules[W, A, E, M, O],
  data : SaveData[A, M],
  static_events~ : Array[ScheduledEvent[E]] = [],
  recurring_rules~ : Array[RecurringRule[E]] = [],
  dynamic_revision~ : ((W) -> Int64)? = None,
  clone_action~ : ((A) -> A)? = None,
  clone_event~ : ((E) -> E)? = None,
  clone_memory~ : ((M) -> M)? = None,
  memory_key~ : ((M) -> String)? = None,
  max_events_per_minute~ : Int32? = None,
  minute_jumps~ : Bool = false,
  max_time~ : GameTime? = None,
) -> Result[TimelineEngine[W, A, E, M, O], EngineError] {
  match validate_story_rules(rules) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match validate_max_events_per_minute(max_events_per_minute) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let static_index = match
    build_schedule_index(
      rules.origin,
      rules.max_date,
      static_events,
      recurring_rules~,
      dynamic_revision~,
      clone_event~,
      max_time~,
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
    exceeds_end(
      data.current_time,
      rules.max_date,
      max_time,
      carry=data.carry_seconds,
    ) {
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
  let end_time = match max_time {
    Some(t) => t
    None =>
      GameTime::new(
        rules.max_date.year,
        rules.max_date.month,
        rules.max_date.day,
        23,
        59,
      ).unwrap()
  }
  // A calendar jump needs a full day of reachable time or a clamp from
  // a later minute. Exact jumps only need two distinct permitted instants.
  let span = end_time.to_epoch_minutes() - rules.origin.to_epoch_minutes()
  let can_ever_jump = span >= 1440L ||
    (
      span > 0L &&
      (
        minute_jumps ||
        (
          rules.policy.before_origin == ClampToOrigin &&
          (
            rules.origin.date().to_epoch_days() > min_epoch_days ||
            end_time.date() > rules.origin.date()
          )
        )
      )
    )
  if !can_ever_jump && data.jumps_used > 0 {
    return Err(
      CorruptedSave("saved jumps_used is unreachable in an unjumpable story"),
    )
  }
  // Verify actions are chronologically valid, consistent with policy, reachable under jumps_used,
  // and within [origin, current_time].
  let kept = clone_action_records(clone_action, data.active_actions)
  let mut last_seq : Int32 = 0
  let mut last_rec : ActionRecord[A]? = None
  let mut last_eff : GameTime? = None
  let mut min_rewinds : Int64 = 0L
  if kept.is_empty() {
    if data.next_seq.to_int64() > 1L {
      min_rewinds = min_rewinds + 1L
    }
  } else if kept[0].seq.to_int64() > 1L {
    min_rewinds = min_rewinds + 1L
  }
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
    if exceeds_end(rec.completed_at, rules.max_date, max_time) {
      return Err(
        CorruptedSave(
          "action #" +
          rec.seq.to_string() +
          " completed_at exceeds timeline end",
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
    match last_rec {
      None => ()
      Some(prev_rec) => {
        let has_seq_gap = rec.seq.to_int64() > prev_rec.seq.to_int64() + 1L
        let overlap = rec.started_at < prev_rec.completed_at
        if overlap && rules.policy.action_completion == ApplyAtCompletion {
          return Err(CorruptedSave("overlapping action timestamps"))
        }
        if has_seq_gap || overlap {
          match
            rewind_cost(
              rules.policy,
              rules.origin,
              end_time,
              minute_jumps,
              prev_rec,
              rec.started_at,
            ) {
            Err(e) => return Err(e)
            Ok(cost) => min_rewinds = min_rewinds + cost
          }
        }
      }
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
    last_rec = Some(rec)
    last_eff = Some(eff)
  }
  match last_rec {
    None => ()
    Some(prev_rec) => {
      let has_tail_gap = data.next_seq.to_int64() > prev_rec.seq.to_int64() + 1L
      let has_tail_incomplete = rules.policy.action_completion == ApplyAtStart &&
        data.current_time < prev_rec.completed_at
      if has_tail_gap || has_tail_incomplete {
        match
          rewind_cost(
            rules.policy,
            rules.origin,
            end_time,
            minute_jumps,
            prev_rec,
            data.current_time,
          ) {
          Err(e) => return Err(e)
          Ok(cost) => min_rewinds = min_rewinds + cost
        }
      }
    }
  }
  if min_rewinds > data.jumps_used.to_int64() {
    return Err(
      CorruptedSave(
        "saved action sequence and timing require more backward jumps than saved jumps_used",
      ),
    )
  }
  let cloned_memories = clone_memories_with(clone_memory, data.memories)
  let memory_buckets = match
    validate_and_index_memories(cloned_memories, memory_key) {
    Err(e) => return Err(e)
    Ok(b) => b
  }
  let (rebuilt_world, rebuilt_fired, fin_wm) = match
    replay_and_validate_to(
      rules,
      static_index,
      clone_action,
      clone_event,
      max_events_per_minute,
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
    memory_key,
    max_events_per_minute,
    minute_jumps,
    max_time,
    current_time: data.current_time,
    carry_seconds: data.carry_seconds,
    world: rebuilt_world,
    world_watermark_min: fin_wm,
    world_trusted_for_frontier: true,
    next_seq: data.next_seq,
    active_actions: kept,
    fired_event_ids: rebuilt_fired,
    memories: cloned_memories,
    memory_buckets,
    jumps_used: data.jumps_used,
    last_report: None,
    history_epoch: 0,
    accel: None,
  })
}

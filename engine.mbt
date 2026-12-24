///|
/// Configurable ordering when automatic scheduled events and player actions
/// complete on the exact same game minute.
#derive(Eq, Debug)
pub(all) enum SameMinuteOrder {
  AutoEventsFirst
  ActionsFirst
}

///|
/// Configurable behavior when jumping to the same calendar day as current_time.
#derive(Eq, Debug)
pub(all) enum SameDayJumpPolicy {
  NoOp
  Reject
}

///|
/// Configurable behavior when target date with preserved clock lands before origin.
#derive(Eq, Debug)
pub(all) enum BeforeOriginPolicy {
  Unreachable
  ClampToOrigin
}

///|
/// Configurable timing when a duration-bearing action takes effect.
#derive(Eq, Debug)
pub(all) enum ActionCompletionPolicy {
  ApplyAtCompletion
  ApplyAtStart
}

///|
/// Strategy configuration keeping game-specific temporal edge decisions pluggable.
#derive(Eq, Debug)
pub(all) struct EnginePolicy {
  same_minute_order : SameMinuteOrder
  same_day_jump : SameDayJumpPolicy
  before_origin : BeforeOriginPolicy
  action_completion : ActionCompletionPolicy
}

///|
/// Default policy: `AutoEventsFirst`, `NoOp` on same-day jump,
/// `Unreachable` before origin, and `ApplyAtCompletion`.
pub fn EnginePolicy::default() -> EnginePolicy {
  {
    same_minute_order: AutoEventsFirst,
    same_day_jump: NoOp,
    before_origin: Unreachable,
    action_completion: ApplyAtCompletion,
  }
}

///|
/// A committed player action stored on the active timeline.
/// Any inputs or evidence confirmed at execution time live inside `payload`,
/// so deterministic replays never read future memories.
#derive(Eq, Debug)
pub(all) struct ActionRecord[A] {
  seq : Int32
  started_at : GameTime
  completed_at : GameTime
  payload : A
  /// True when automatic events on `effective_time` were already settled before this action ran
  /// (e.g. AutoEventsFirst, ApplyAtStart, or a 0-minute action executed after observing that minute's events).
  after_minute_events : Bool
}

///|
/// Effective timestamp governing timeline ordering and backward-jump retention
/// (`completed_at` for `ApplyAtCompletion`, `started_at` for `ApplyAtStart`).
pub fn[A] ActionRecord::effective_time(
  self : ActionRecord[A],
  policy : ActionCompletionPolicy,
) -> GameTime {
  match policy {
    ApplyAtCompletion => self.completed_at
    ApplyAtStart => self.started_at
  }
}

///|
/// A deterministic scheduled event emitted by story rules.
#derive(Eq, Debug)
pub(all) struct ScheduledEvent[E] {
  id : String
  at : GameTime
  payload : E
}

///|
/// Direction of a jump operation.
#derive(Eq, Debug)
pub(all) enum JumpDirection {
  NoChange
  Forward
  Backward
}

///|
/// Failure reasons for actions, time advancement, or timeline jumps.
#derive(Eq, Debug)
pub(all) enum EngineError {
  InvalidDate(String)
  NegativeDuration
  SameDayRejected
  BeforeOrigin
  AfterMaxDate
  NoJumpsRemaining
  ArrivalBlocked(String)
  ActionRejected(String)
  SaveVersionMismatch(String)
  SaveStoryMismatch(String)
  CorruptedSave(String)
}

///|
/// Human-readable English diagnostic message for an `EngineError`.
pub fn EngineError::to_message(self : EngineError) -> String {
  match self {
    InvalidDate(s) => "Invalid date: " + s
    NegativeDuration => "Duration must not be negative"
    SameDayRejected => "Jumping to the same calendar day is rejected by policy"
    BeforeOrigin => "Target time is earlier than story origin"
    AfterMaxDate => "Target date exceeds rules.max_date"
    NoJumpsRemaining => "No timeline jumps remaining"
    ArrivalBlocked(r) => "Arrival blocked: " + r
    ActionRejected(r) => "Action rejected: " + r
    SaveVersionMismatch(r) => "Save version mismatch: " + r
    SaveStoryMismatch(r) => "Save story mismatch: " + r
    CorruptedSave(r) => "Corrupted save: " + r
  }
}

///|
/// Result of preparing a player action before committing it.
#derive(Eq, Debug)
pub(all) struct PreparedAction[A] {
  duration_minutes : Int32
  committed_payload : A
}

///|
/// Result returned when applying a scheduled event to a world state.
#derive(Eq, Debug)
pub(all) struct EventOutcome[W] {
  world : W
  summary : String
}

///|
/// Result returned when applying a committed player action to a world state.
/// Note: replay uses this exact pure function and does NOT access memory layer.
#derive(Eq, Debug)
pub(all) struct ActionOutcome[W] {
  world : W
  summary : String
}

///|
/// Result of observing something already present in the current world
/// (e.g. reading a message or opening a publicly unlocked time capsule).
/// Observations never mutate the world, never advance time, and never enter action history.
#derive(Eq, Debug)
pub(all) struct ObservationOutcome[M] {
  summary : String
  fact_id : String
  memories : Array[M]
}

///|
/// Report returned by `observe()` for UI feedback and host player-guide recording.
#derive(Eq, Debug)
pub(all) struct ObservationReport[M] {
  at : GameTime
  fact_id : String
  summary : String
  added_memories : Array[M]
}

///|
/// Pure story rule bundle injected into the generic TimelineEngine.
/// Core engine knows nothing about concrete domain objects.
///
/// Callback contracts required for determinism and isolation:
/// - `scheduled_events`: must be read-only on `W` (no in-place mutation) and emit
///   unique `id`s per distinct event occurrence (once an `id` has fired on the active
///   timeline, it will not fire again unless invalidated by a backward jump).
///   Events with `at <= origin` or invalid timestamps are never triggered.
/// - `prepare_action`: must be deterministic; `committed_payload` must be canonical
///   and idempotent (re-preparing `committed_payload` must return an equal payload).
/// - `collect_live_memories`, `observe_world`, `can_arrive`: must be read-only on `W`.
pub(all) struct StoryRules[W, A, E, M, O] {
  story_id : String
  rules_version : String
  origin : GameTime
  max_date : CalendarDate
  max_jumps : Int32?
  policy : EnginePolicy
  initial_world : () -> W
  scheduled_events : (W) -> Array[ScheduledEvent[E]]
  apply_event : (W, ScheduledEvent[E]) -> EventOutcome[W]
  prepare_action : (W, GameTime, A) -> Result[PreparedAction[A], String]
  apply_action : (W, ActionRecord[A]) -> ActionOutcome[W]
  /// Called ONLY during live `act()` (never during backward replay) to collect
  /// new persistent memories acquired by the protagonist/companions.
  collect_live_memories : (W, ActionRecord[A]) -> Array[M]
  /// Called ONLY during live `observe()` for read-only inspection (does not mutate world or clock).
  observe_world : (W, GameTime, O) -> Result[ObservationOutcome[M], String]
  /// Checked during transactional jump dry-run before committing.
  can_arrive : (W, GameTime) -> Result[Unit, String]
}

///|
/// Diagnostic record of a single event triggered during a step.
#derive(Eq, Debug)
pub(all) struct TriggeredEventLog {
  id : String
  at : GameTime
  summary : String
}

///|
/// Diagnostic record returned by advance/act/jump for UI & developer views.
#derive(Eq, Debug)
pub(all) struct StepReport[A, M] {
  direction : JumpDirection
  from_time : GameTime
  to_time : GameTime
  triggered_events : Array[TriggeredEventLog]
  invalidated_event_ids : Array[String]
  pruned_actions : Array[ActionRecord[A]]
  added_memories : Array[M]
  action_summary : String?
  jump_consumed : Bool
}

///|
/// Read-only snapshot exposed by `view()` without mutating or advancing time.
#derive(Eq, Debug)
pub(all) struct EngineView[W, A, M] {
  story_id : String
  rules_version : String
  origin : GameTime
  current_time : GameTime
  carry_seconds : Int32
  world : W
  active_actions : Array[ActionRecord[A]]
  fired_event_ids : Array[String]
  memories : Array[M]
  jumps_used : Int32
  max_jumps : Int32?
}

///|
/// Serializable envelope for Layer 1 (world history) + Layer 2 (run memories & jumps).
/// Layer 3 (cross-save player guide) is intentionally excluded and managed by the host.
#derive(Eq, Debug)
pub(all) struct SaveData[A, M] {
  format_version : Int32
  story_id : String
  rules_version : String
  max_jumps : Int32?
  policy : EnginePolicy
  current_time : GameTime
  carry_seconds : Int32
  next_seq : Int32
  active_actions : Array[ActionRecord[A]]
  memories : Array[M]
  jumps_used : Int32
}

///|
/// Active `SaveData` envelope format version (`2`).
/// Older format versions are rejected with `SaveVersionMismatch`.
pub let current_save_format_version : Int32 = 2

///|
let max_i32 : Int32 = 2147483647

///|
/// Canonical derivation of `ActionRecord.after_minute_events` from trusted policy and timestamps.
/// Shared by live `act()` and `load()` validation so tampered saves cannot flip same-minute order.
fn expected_after_minute_events(
  policy : EnginePolicy,
  started_at : GameTime,
  completed_at : GameTime,
) -> Bool {
  match policy.action_completion {
    ApplyAtStart => true
    ApplyAtCompletion =>
      match policy.same_minute_order {
        AutoEventsFirst => true
        ActionsFirst => completed_at == started_at
      }
  }
}

///|
/// Runtime-only acceleration options enabling Incremental Frontier + Bounded Checkpoints.
/// Purely an execution-speed optimization: never serialized into `SaveData` and guaranteed
/// to match uncached full replay provided `clone_world_deep` isolates all mutable state in `W`.
pub(all) struct AccelerationOptions[W] {
  clone_world_deep : (W) -> W
  checkpoint_interval : Int32
  max_checkpoints : Int32
  estimate_world_size : ((W) -> Int64)?
  memory_budget : Int64?
}

///|
/// Build runtime-only acceleration options from a caller-supplied deep-clone function `clone_world_deep`.
/// Negative `checkpoint_interval` or `max_checkpoints` values are clamped to `0`.
/// When `memory_budget` is set without `estimate_world_size`, each retained checkpoint counts as `1L` unit.
pub fn[W] AccelerationOptions::new(
  clone_world_deep : (W) -> W,
  checkpoint_interval~ : Int32 = 32,
  max_checkpoints~ : Int32 = 32,
  estimate_world_size~ : ((W) -> Int64)? = None,
  memory_budget~ : Int64? = None,
) -> AccelerationOptions[W] {
  {
    clone_world_deep,
    checkpoint_interval: if checkpoint_interval < 0 {
      0
    } else {
      checkpoint_interval
    },
    max_checkpoints: if max_checkpoints < 0 {
      0
    } else {
      max_checkpoints
    },
    estimate_world_size,
    memory_budget,
  }
}

///|
/// Lightweight fixed-size clock and metadata snapshot (`O(1)`, zero replay, zero world/history clone).
#derive(Eq, Debug)
pub(all) struct ClockStatus {
  story_id : String
  rules_version : String
  origin : GameTime
  current_time : GameTime
  carry_seconds : Int32
  jumps_used : Int32
  max_jumps : Int32?
  active_action_count : Int32
  memory_count : Int32
  history_epoch : Int32
}

///|
/// Incremental action-history delta aware of backward-jump invalidation.
/// If a backward jump invalidated prior history or `after_seq` is no longer present,
/// `FullResync(current_epoch, all_active_actions)` signals the host to replace its list.
#derive(Eq, Debug)
pub(all) enum ActionDelta[A] {
  Appended(Int32, Array[ActionRecord[A]])
  FullResync(Int32, Array[ActionRecord[A]])
}

///|
/// Runtime telemetry for acceleration cache hits, checkpoint count, and fallback replays.
#derive(Eq, Debug)
pub(all) struct AccelerationStats {
  enabled : Bool
  frontier_valid : Bool
  checkpoint_count : Int32
  estimated_checkpoint_units : Int64
  frontier_hits : Int32
  checkpoint_hits : Int32
  full_replays : Int32
}

///|
priv struct FrozenCheckpoint[W] {
  prefix_len : Int32
  last_action_seq : Int32
  settled_through_min : Int64
  watermark_min : Int64
  world : W
  fired_event_ids : Array[String]
  estimated_units : Int64
}

///|
priv struct FrontierState[W] {
  mut valid : Bool
  mut prefix_len : Int32
  mut last_action_seq : Int32
  mut settled_through_min : Int64
  mut watermark_min : Int64
  mut world : W
  mut fired_event_ids : Array[String]
}

///|
priv struct AccelCache[W] {
  options : AccelerationOptions[W]
  frontier : FrontierState[W]
  mut checkpoints : Array[FrozenCheckpoint[W]]
  mut actions_since_checkpoint : Int32
  mut frontier_hits : Int32
  mut checkpoint_hits : Int32
  mut full_replays : Int32
}

///|
/// Generic deterministic timeline causality engine.
pub struct TimelineEngine[W, A, E, M, O] {
  rules : StoryRules[W, A, E, M, O]
  mut current_time : GameTime
  mut carry_seconds : Int32
  mut world : W
  mut next_seq : Int32
  mut active_actions : Array[ActionRecord[A]]
  mut fired_event_ids : Array[String]
  memories : Array[M]
  mut jumps_used : Int32
  mut last_report : StepReport[A, M]?
  priv mut history_epoch : Int32
  priv mut accel : AccelCache[W]?
}

///|
fn fired_map_from_array(arr : Array[String]) -> Map[String, Bool] {
  let m : Map[String, Bool] = Map([])
  for i = 0; i < arr.length(); i = i + 1 {
    m[arr[i]] = true
  }
  m
}

///|
fn[W, A, E, M, O] validate_story_rules(
  rules : StoryRules[W, A, E, M, O],
) -> Result[Unit, EngineError] {
  if !rules.origin.is_valid() {
    return Err(CorruptedSave("story rules origin is not a valid calendar time"))
  }
  if !rules.max_date.is_valid() {
    return Err(
      CorruptedSave("story rules max_date is not a valid calendar date"),
    )
  }
  if rules.origin.date() > rules.max_date {
    return Err(CorruptedSave("story rules origin date exceeds max_date"))
  }
  match rules.max_jumps {
    Some(limit) =>
      if limit < 0 {
        return Err(CorruptedSave("story rules max_jumps must not be negative"))
      }
    None => ()
  }
  Ok(())
}

///|
fn[T : Eq] append_unique(dst : Array[T], items : Array[T]) -> Array[T] {
  let added : Array[T] = []
  for i = 0; i < items.length(); i = i + 1 {
    let item = items[i]
    let mut exists = false
    for j = 0; j < dst.length(); j = j + 1 {
      if dst[j] == item {
        exists = true
        break
      }
    }
    if !exists {
      dst.push(item)
      added.push(item)
    }
  }
  added
}

///|
fn clone_strings(arr : Array[String]) -> Array[String] {
  let out : Array[String] = []
  for i = 0; i < arr.length(); i = i + 1 {
    out.push(arr[i])
  }
  out
}

///|
fn[T] clone_array(arr : Array[T]) -> Array[T] {
  let out : Array[T] = []
  for i = 0; i < arr.length(); i = i + 1 {
    out.push(arr[i])
  }
  out
}

///|
fn max_i64(a : Int64, b : Int64) -> Int64 {
  if a >= b {
    a
  } else {
    b
  }
}

///|
/// Find the earliest unfired scheduled event in [min_inclusive, max_inclusive] (epoch minutes) strictly after `origin_min`.
/// Ties on the same GameTime are broken deterministically by `event.id` lexicographical order.
/// Uses an O(1) hash lookup (`fired_set`) instead of linear array scanning.
fn[E] pick_next_event_in_window(
  events : Array[ScheduledEvent[E]],
  origin_min : Int64,
  min_inclusive : Int64,
  max_inclusive : Int64,
  fired_set : Map[String, Bool],
) -> ScheduledEvent[E]? {
  if max_inclusive < min_inclusive {
    return None
  }
  let mut best : ScheduledEvent[E]? = None
  let mut best_min = 0L
  for i = 0; i < events.length(); i = i + 1 {
    let ev = events[i]
    if fired_set.contains(ev.id) || !ev.at.is_valid() {
      continue
    }
    let ev_min = ev.at.to_epoch_minutes()
    if ev_min > origin_min && ev_min >= min_inclusive && ev_min <= max_inclusive {
      match best {
        None => {
          best = Some(ev)
          best_min = ev_min
        }
        Some(cur_best) =>
          if ev_min < best_min || (ev_min == best_min && ev.id < cur_best.id) {
            best = Some(ev)
            best_min = ev_min
          }
      }
    }
  }
  best
}

///|
/// Monotonic forward simulation over [min_inclusive, max_inclusive] (Int64 epoch minutes),
/// mutating caller-owned shadow `fired`, `fired_set`, and `logs` buffers in place to avoid
/// per-step array/map cloning.
/// Using Int64 epoch minutes avoids clamping at 9999-12-31 23:59 (`max_epoch_minutes + 1L` stays strictly greater).
fn[W, A, E, M, O] run_forward_window_in_place(
  rules : StoryRules[W, A, E, M, O],
  start_world : W,
  fired : Array[String],
  fired_set : Map[String, Bool],
  logs : Array[TriggeredEventLog],
  min_inclusive : Int64,
  max_inclusive : Int64,
) -> W {
  let mut w = start_world
  if max_inclusive < min_inclusive {
    return w
  }
  let origin_min = rules.origin.to_epoch_minutes()
  let mut watermark = min_inclusive
  while true {
    let candidates = (rules.scheduled_events)(w)
    match
      pick_next_event_in_window(
        candidates, origin_min, watermark, max_inclusive, fired_set,
      ) {
      None => break
      Some(ev) => {
        let outcome = (rules.apply_event)(w, ev)
        w = outcome.world
        fired.push(ev.id)
        fired_set[ev.id] = true
        logs.push({ id: ev.id, at: ev.at, summary: outcome.summary, })
        watermark = max_i64(watermark, ev.at.to_epoch_minutes())
      }
    }
  }
  w
}

///|
/// Deterministic replay from an arbitrary verified prefix state `(start_world, start_fired, start_watermark, start_idx)`
/// up to `target_time`. Returns `(world, fired_ids, fired_set, logs, final_watermark)`.
/// Both full replay from `origin` (`start_idx = 0`) and checkpoint-resumed replay share this exact loop.
fn[W, A, E, M, O] replay_world_from_state(
  rules : StoryRules[W, A, E, M, O],
  start_world : W,
  start_fired : Array[String],
  start_watermark : Int64,
  kept_actions : Array[ActionRecord[A]],
  start_idx : Int32,
  target_time : GameTime,
) -> (W, Array[String], Map[String, Bool], Array[TriggeredEventLog], Int64) {
  let mut w = start_world
  let fired = clone_strings(start_fired)
  let fired_set = fired_map_from_array(start_fired)
  let logs : Array[TriggeredEventLog] = []
  let origin_min = rules.origin.to_epoch_minutes()
  let target_min = target_time.to_epoch_minutes()
  let mut watermark = start_watermark
  let mut idx = start_idx
  let total_actions = kept_actions.length()
  while true {
    let next_ev = pick_next_event_in_window(
      (rules.scheduled_events)(w),
      origin_min,
      watermark,
      target_min,
      fired_set,
    )
    let has_act = idx < total_actions
    match (next_ev, has_act) {
      (None, false) => break
      (Some(ev), false) => {
        let outcome = (rules.apply_event)(w, ev)
        w = outcome.world
        fired.push(ev.id)
        fired_set[ev.id] = true
        logs.push({ id: ev.id, at: ev.at, summary: outcome.summary, })
        watermark = max_i64(watermark, ev.at.to_epoch_minutes())
      }
      (None, true) => {
        let rec = kept_actions[idx]
        let act_min = rec
          .effective_time(rules.policy.action_completion)
          .to_epoch_minutes()
        let outcome = (rules.apply_action)(w, rec)
        w = outcome.world
        let next_floor = if rec.after_minute_events {
          act_min + 1L
        } else {
          act_min
        }
        watermark = max_i64(watermark, next_floor)
        idx = idx + 1
      }
      (Some(ev), true) => {
        let rec = kept_actions[idx]
        let act_min = rec
          .effective_time(rules.policy.action_completion)
          .to_epoch_minutes()
        let ev_min = ev.at.to_epoch_minutes()
        let run_event_first = if ev_min < act_min {
          true
        } else if act_min < ev_min {
          false
        } else {
          rec.after_minute_events
        }
        if run_event_first {
          let outcome = (rules.apply_event)(w, ev)
          w = outcome.world
          fired.push(ev.id)
          fired_set[ev.id] = true
          logs.push({ id: ev.id, at: ev.at, summary: outcome.summary, })
          watermark = max_i64(watermark, ev_min)
        } else {
          let outcome = (rules.apply_action)(w, rec)
          w = outcome.world
          let next_floor = if rec.after_minute_events {
            act_min + 1L
          } else {
            act_min
          }
          watermark = max_i64(watermark, next_floor)
          idx = idx + 1
        }
      }
    }
  }
  (w, fired, fired_set, logs, watermark)
}

///|
/// Pure deterministic full replay from `rules.origin` up to `target_time`,
/// sharing the exact same monotonic Int64 epoch-minute watermark semantics as live execution
/// and honoring each record's `after_minute_events` boundary even at 9999-12-31 23:59.
fn[W, A, E, M, O] replay_world_to_internal(
  rules : StoryRules[W, A, E, M, O],
  kept_actions : Array[ActionRecord[A]],
  target_time : GameTime,
) -> (W, Array[String], Map[String, Bool], Array[TriggeredEventLog], Int64) {
  replay_world_from_state(
    rules,
    (rules.initial_world)(),
    [],
    rules.origin.to_epoch_minutes() + 1L,
    kept_actions,
    0,
    target_time,
  )
}

///|
/// Strict replay used during `load()`: re-validates each historical action's preconditions,
/// canonical committed payload, and duration against the contemporaneous world state
/// (never reading future memories).
fn[W, A : Eq, E, M, O] replay_and_validate_to(
  rules : StoryRules[W, A, E, M, O],
  kept_actions : Array[ActionRecord[A]],
  target_time : GameTime,
) -> Result[(W, Array[String], Array[TriggeredEventLog]), EngineError] {
  let mut w = (rules.initial_world)()
  let fired : Array[String] = []
  let fired_set : Map[String, Bool] = Map([])
  let logs : Array[TriggeredEventLog] = []
  let origin_min = rules.origin.to_epoch_minutes()
  let target_min = target_time.to_epoch_minutes()
  let mut watermark = origin_min + 1L
  for i = 0; i < kept_actions.length(); i = i + 1 {
    let rec = kept_actions[i]
    let started_min = rec.started_at.to_epoch_minutes()
    let completed_min = rec.completed_at.to_epoch_minutes()
    // Settle all events up to rec.started_at before checking start preconditions.
    w = run_forward_window_in_place(
      rules, w, fired, fired_set, logs, watermark, started_min,
    )
    if started_min >= watermark {
      watermark = max_i64(watermark, started_min + 1L)
    }
    let prepared = match
      (rules.prepare_action)(w, rec.started_at, rec.payload) {
      Err(reason) =>
        return Err(
          CorruptedSave(
            "replayed action #" +
            rec.seq.to_string() +
            " failed precondition: " +
            reason,
          ),
        )
      Ok(p) => p
    }
    if prepared.committed_payload != rec.payload {
      return Err(
        CorruptedSave(
          "replayed action #" +
          rec.seq.to_string() +
          " payload is not canonical",
        ),
      )
    }
    if prepared.duration_minutes < 0 {
      return Err(CorruptedSave("replayed action has negative duration"))
    }
    let expected_end = match
      rec.started_at.try_add_minutes(prepared.duration_minutes.to_int64()) {
      None =>
        return Err(
          CorruptedSave(
            "replayed action #" +
            rec.seq.to_string() +
            " duration overflows calendar range",
          ),
        )
      Some(t) => t
    }
    if expected_end != rec.completed_at {
      return Err(
        CorruptedSave(
          "replayed action #" +
          rec.seq.to_string() +
          " completed_at does not match rule duration",
        ),
      )
    }
    if expected_end.date() > rules.max_date {
      return Err(
        CorruptedSave(
          "replayed action #" +
          rec.seq.to_string() +
          " completed_at exceeds rules.max_date",
        ),
      )
    }
    match rules.policy.action_completion {
      ApplyAtStart => {
        let act_out = (rules.apply_action)(w, rec)
        w = act_out.world
        watermark = max_i64(watermark, started_min + 1L)
      }
      ApplyAtCompletion => {
        if completed_min > started_min {
          let pre_end_min = if rec.after_minute_events {
            completed_min
          } else {
            completed_min - 1L
          }
          w = run_forward_window_in_place(
            rules, w, fired, fired_set, logs, watermark, pre_end_min,
          )
          if pre_end_min >= watermark {
            watermark = max_i64(watermark, pre_end_min + 1L)
          }
          match (rules.prepare_action)(w, rec.completed_at, rec.payload) {
            Err(reason) =>
              return Err(
                CorruptedSave(
                  "replayed action #" +
                  rec.seq.to_string() +
                  " failed completion precondition: " +
                  reason,
                ),
              )
            Ok(p_end) =>
              if p_end.committed_payload != rec.payload {
                return Err(
                  CorruptedSave(
                    "replayed action #" +
                    rec.seq.to_string() +
                    " completion payload is not canonical",
                  ),
                )
              }
          }
        }
        let act_out = (rules.apply_action)(w, rec)
        w = act_out.world
        if rec.after_minute_events {
          watermark = max_i64(watermark, completed_min + 1L)
        } else {
          watermark = max_i64(watermark, completed_min)
        }
      }
    }
  }
  w = run_forward_window_in_place(
    rules, w, fired, fired_set, logs, watermark, target_min,
  )
  Ok((w, fired, logs))
}

///|
/// Start a brand-new timeline session at `rules.origin`.
/// Assumes valid `StoryRules`; prefer `TimelineEngine::try_start` when bounds or quotas
/// come from external/untrusted configuration.
pub fn[W, A, E, M, O] TimelineEngine::start(
  rules : StoryRules[W, A, E, M, O],
) -> TimelineEngine[W, A, E, M, O] {
  {
    rules,
    current_time: rules.origin,
    carry_seconds: 0,
    world: (rules.initial_world)(),
    next_seq: 1,
    active_actions: [],
    fired_event_ids: [],
    memories: [],
    jumps_used: 0,
    last_report: None,
    history_epoch: 0,
    accel: None,
  }
}

///|
/// Checked constructor validating `rules.origin`, `rules.max_date`, `origin <= max_date`,
/// and non-negative `rules.max_jumps` before starting a new timeline session.
pub fn[W, A, E, M, O] TimelineEngine::try_start(
  rules : StoryRules[W, A, E, M, O],
) -> Result[TimelineEngine[W, A, E, M, O], EngineError] {
  match validate_story_rules(rules) {
    Err(e) => Err(e)
    Ok(_) => Ok(TimelineEngine::start(rules))
  }
}

///|
fn[A] last_seq_of(actions : Array[ActionRecord[A]]) -> Int32 {
  let n = actions.length()
  if n == 0 {
    0
  } else {
    actions[n - 1].seq
  }
}

///|
let max_i64_val : Int64 = 9223372036854775807L

///|
fn sat_add_i64(a : Int64, b : Int64) -> Int64 {
  if b > max_i64_val - a {
    max_i64_val
  } else {
    a + b
  }
}

///|
fn[W] estimate_units_for(options : AccelerationOptions[W], world : W) -> Int64 {
  match options.estimate_world_size {
    None =>
      // When a host supplies `memory_budget` without a custom estimator, count each
      // checkpoint as 1 unit so `Some(0L)` retains 0 checkpoints and `Some(k)` caps at k.
      match options.memory_budget {
        Some(_) => 1L
        None => 0L
      }
    Some(f) => {
      let u = f(world)
      if u < 0L {
        0L
      } else {
        u
      }
    }
  }
}

///|
fn[W] total_checkpoint_units(cps : Array[FrozenCheckpoint[W]]) -> Int64 {
  let mut sum = 0L
  for i = 0; i < cps.length(); i = i + 1 {
    sum = sat_add_i64(sum, cps[i].estimated_units)
  }
  sum
}

///|
fn[W] checkpoints_exceed_budget(
  cps : Array[FrozenCheckpoint[W]],
  budget : Int64,
) -> Bool {
  let mut sum = 0L
  for i = 0; i < cps.length(); i = i + 1 {
    let u = cps[i].estimated_units
    if u > budget - sum {
      return true
    }
    sum = sum + u
  }
  false
}

///|
fn[W] remove_checkpoint_index(
  cps : Array[FrozenCheckpoint[W]],
  drop_idx : Int32,
) -> Array[FrozenCheckpoint[W]] {
  let next : Array[FrozenCheckpoint[W]] = []
  for i = 0; i < cps.length(); i = i + 1 {
    if i != drop_idx {
      next.push(cps[i])
    }
  }
  next
}

///|
/// Two-tier near-dense / far-sparse checkpoint eviction enforcing `max_checkpoints`
/// and optional `memory_budget` deterministically across all targets without Int64 overflow.
fn[W] evict_checkpoints_if_needed(cache : AccelCache[W]) -> Unit {
  let max_k = cache.options.max_checkpoints
  if max_k <= 0 {
    cache.checkpoints = []
    return
  }
  while cache.checkpoints.length() > max_k {
    let len = cache.checkpoints.length()
    let near_keep = if max_k / 2 < 1 { 1 } else { max_k / 2 }
    let older_end = len - near_keep
    if older_end <= 1 {
      cache.checkpoints = remove_checkpoint_index(cache.checkpoints, 0)
    } else {
      let mut drop_idx = 0
      let mut best_span = cache.checkpoints[1].prefix_len
      for i = 1; i < older_end; i = i + 1 {
        let span = cache.checkpoints[i + 1].prefix_len -
          cache.checkpoints[i - 1].prefix_len
        if span < best_span {
          best_span = span
          drop_idx = i
        }
      }
      cache.checkpoints = remove_checkpoint_index(cache.checkpoints, drop_idx)
    }
  }
  match cache.options.memory_budget {
    None => ()
    Some(raw_budget) => {
      let budget = if raw_budget < 0L { 0L } else { raw_budget }
      while cache.checkpoints.length() > 0 &&
            checkpoints_exceed_budget(cache.checkpoints, budget) {
        cache.checkpoints = remove_checkpoint_index(cache.checkpoints, 0)
      }
    }
  }
}

///|
fn[W, A, E, M, O] frontier_matches_current(
  self : TimelineEngine[W, A, E, M, O],
  cache : AccelCache[W],
) -> Bool {
  let f = cache.frontier
  if !f.valid {
    return false
  }
  let cur_len = self.active_actions.length()
  if f.prefix_len != cur_len ||
    f.settled_through_min != self.current_time.to_epoch_minutes() {
    return false
  }
  if cur_len == 0 {
    f.last_action_seq == 0
  } else {
    self.active_actions[cur_len - 1].seq == f.last_action_seq
  }
}

///|
fn[W, A, E, M, O] snapshot_current_world(
  self : TimelineEngine[W, A, E, M, O],
) -> (W, Array[String]) {
  match self.accel {
    Some(cache) =>
      if frontier_matches_current(self, cache) {
        cache.frontier_hits = cache.frontier_hits + 1
        (
          (cache.options.clone_world_deep)(cache.frontier.world),
          clone_strings(cache.frontier.fired_event_ids),
        )
      } else {
        cache.full_replays = cache.full_replays + 1
        let (w, fired, _, _, _) = replay_world_to_internal(
          self.rules,
          self.active_actions,
          self.current_time,
        )
        (w, fired)
      }
    None => {
      let (w, fired, _, _, _) = replay_world_to_internal(
        self.rules,
        self.active_actions,
        self.current_time,
      )
      (w, fired)
    }
  }
}

///|
fn[W, A, E, M, O] scratch_current_for_mutation(
  self : TimelineEngine[W, A, E, M, O],
) -> (W, Array[String], Map[String, Bool], Int64) {
  let default_wm = self.current_time.to_epoch_minutes() + 1L
  match self.accel {
    Some(cache) =>
      if frontier_matches_current(self, cache) {
        cache.frontier_hits = cache.frontier_hits + 1
        let fired = clone_strings(cache.frontier.fired_event_ids)
        (
          (cache.options.clone_world_deep)(cache.frontier.world),
          fired,
          fired_map_from_array(cache.frontier.fired_event_ids),
          cache.frontier.watermark_min,
        )
      } else {
        cache.full_replays = cache.full_replays + 1
        let (w, fired, fired_set, _, fin_wm) = replay_world_to_internal(
          self.rules,
          self.active_actions,
          self.current_time,
        )
        (w, fired, fired_set, max_i64(fin_wm, default_wm))
      }
    None => {
      let (w, fired, fired_set, _, fin_wm) = replay_world_to_internal(
        self.rules,
        self.active_actions,
        self.current_time,
      )
      (w, fired, fired_set, max_i64(fin_wm, default_wm))
    }
  }
}

///|
fn[W, A, E, M, O] commit_frontier_after_step(
  self : TimelineEngine[W, A, E, M, O],
  committed_world : W,
  committed_fired : Array[String],
  settled_time : GameTime,
  action_added : Bool,
) -> Unit {
  match self.accel {
    None => ()
    Some(cache) => {
      let settled_min = settled_time.to_epoch_minutes()
      let prefix_len = self.active_actions.length()
      let last_seq = last_seq_of(self.active_actions)
      let next_wm = settled_min + 1L
      cache.frontier.valid = true
      cache.frontier.prefix_len = prefix_len
      cache.frontier.last_action_seq = last_seq
      cache.frontier.settled_through_min = settled_min
      cache.frontier.watermark_min = next_wm
      cache.frontier.world = committed_world
      cache.frontier.fired_event_ids = clone_strings(committed_fired)
      if action_added {
        cache.actions_since_checkpoint = cache.actions_since_checkpoint + 1
        let interval = cache.options.checkpoint_interval
        if interval > 0 &&
          cache.options.max_checkpoints > 0 &&
          cache.actions_since_checkpoint >= interval {
          let cp_world = (cache.options.clone_world_deep)(committed_world)
          let est_units = estimate_units_for(cache.options, cp_world)
          cache.checkpoints.push({
            prefix_len,
            last_action_seq: last_seq,
            settled_through_min: settled_min,
            watermark_min: next_wm,
            world: cp_world,
            fired_event_ids: clone_strings(committed_fired),
            estimated_units: est_units,
          })
          cache.actions_since_checkpoint = 0
          evict_checkpoints_if_needed(cache)
        }
      }
    }
  }
}

///|
fn[W, A] checkpoint_matches_prefix(
  cp : FrozenCheckpoint[W],
  kept : Array[ActionRecord[A]],
  target_min : Int64,
) -> Bool {
  if cp.prefix_len > kept.length() || cp.settled_through_min > target_min {
    return false
  }
  if cp.prefix_len == 0 {
    cp.last_action_seq == 0
  } else {
    kept[cp.prefix_len - 1].seq == cp.last_action_seq
  }
}

///|
fn[W, A] find_best_checkpoint(
  cps : Array[FrozenCheckpoint[W]],
  kept : Array[ActionRecord[A]],
  target_min : Int64,
) -> FrozenCheckpoint[W]? {
  let mut best : FrozenCheckpoint[W]? = None
  for i = cps.length() - 1; i >= 0; i = i - 1 {
    let cp = cps[i]
    if checkpoint_matches_prefix(cp, kept, target_min) {
      match best {
        None => best = Some(cp)
        Some(cur) =>
          if cp.prefix_len > cur.prefix_len ||
            (
              cp.prefix_len == cur.prefix_len &&
              cp.settled_through_min > cur.settled_through_min
            ) {
            best = Some(cp)
          }
      }
    }
  }
  best
}

///|
/// Enable runtime-only Incremental Frontier + Bounded Checkpoints using a caller-supplied
/// deep-clone function. Rebuilds a fresh verified Frontier immediately so existing state
/// is cleanly isolated; never alters `SaveData` format or causal semantics.
pub fn[W, A, E, M, O] TimelineEngine::enable_acceleration(
  self : TimelineEngine[W, A, E, M, O],
  options : AccelerationOptions[W],
) -> Unit {
  let (clean_world, clean_fired, _, _, fin_wm) = replay_world_to_internal(
    self.rules,
    self.active_actions,
    self.current_time,
  )
  let settled_min = self.current_time.to_epoch_minutes()
  let next_wm = max_i64(fin_wm, settled_min + 1L)
  let prefix_len = self.active_actions.length()
  let last_seq = last_seq_of(self.active_actions)
  let frontier : FrontierState[W] = {
    valid: true,
    prefix_len,
    last_action_seq: last_seq,
    settled_through_min: settled_min,
    watermark_min: next_wm,
    world: clean_world,
    fired_event_ids: clean_fired,
  }
  let cache : AccelCache[W] = {
    options,
    frontier,
    checkpoints: [],
    actions_since_checkpoint: 0,
    frontier_hits: 0,
    checkpoint_hits: 0,
    full_replays: 0,
  }
  if prefix_len > 0 &&
    options.checkpoint_interval > 0 &&
    options.max_checkpoints > 0 {
    let cp_world = (options.clone_world_deep)(clean_world)
    cache.checkpoints.push({
      prefix_len,
      last_action_seq: last_seq,
      settled_through_min: settled_min,
      watermark_min: next_wm,
      world: cp_world,
      fired_event_ids: clone_strings(clean_fired),
      estimated_units: estimate_units_for(options, cp_world),
    })
    evict_checkpoints_if_needed(cache)
  }
  self.accel = Some(cache)
}

///|
/// Disable runtime acceleration and release all cached Frontier & Checkpoint memory.
/// Engine seamlessly reverts to pure uncached full replay from `rules.origin`.
pub fn[W, A, E, M, O] TimelineEngine::disable_acceleration(
  self : TimelineEngine[W, A, E, M, O],
) -> Unit {
  self.accel = None
}

///|
/// Drop all retained historical checkpoints while keeping Frontier acceleration active.
pub fn[W, A, E, M, O] TimelineEngine::clear_checkpoints(
  self : TimelineEngine[W, A, E, M, O],
) -> Unit {
  match self.accel {
    None => ()
    Some(cache) => {
      cache.checkpoints = []
      cache.actions_since_checkpoint = 0
    }
  }
}

///|
/// Drop a single retained checkpoint by index (0 = oldest). Returns `true` if removed.
pub fn[W, A, E, M, O] TimelineEngine::drop_checkpoint_at(
  self : TimelineEngine[W, A, E, M, O],
  index : Int32,
) -> Bool {
  match self.accel {
    None => false
    Some(cache) =>
      if index < 0 || index >= cache.checkpoints.length() {
        false
      } else {
        cache.checkpoints = remove_checkpoint_index(cache.checkpoints, index)
        true
      }
  }
}

///|
/// Inspect runtime acceleration telemetry (checkpoint count, estimated units, cache hits).
pub fn[W, A, E, M, O] TimelineEngine::acceleration_stats(
  self : TimelineEngine[W, A, E, M, O],
) -> AccelerationStats {
  match self.accel {
    None =>
      {
        enabled: false,
        frontier_valid: false,
        checkpoint_count: 0,
        estimated_checkpoint_units: 0L,
        frontier_hits: 0,
        checkpoint_hits: 0,
        full_replays: 0,
      }
    Some(cache) =>
      {
        enabled: true,
        frontier_valid: frontier_matches_current(self, cache),
        checkpoint_count: cache.checkpoints.length(),
        estimated_checkpoint_units: total_checkpoint_units(cache.checkpoints),
        frontier_hits: cache.frontier_hits,
        checkpoint_hits: cache.checkpoint_hits,
        full_replays: cache.full_replays,
      }
  }
}

///|
/// O(1) count of committed active actions on the current timeline without replaying the world.
pub fn[W, A, E, M, O] TimelineEngine::active_action_count(
  self : TimelineEngine[W, A, E, M, O],
) -> Int32 {
  self.active_actions.length()
}

///|
/// O(1) count of persistent Layer-2 memories without replaying the world.
pub fn[W, A, E, M, O] TimelineEngine::memory_count(
  self : TimelineEngine[W, A, E, M, O],
) -> Int32 {
  self.memories.length()
}

///|
/// Lightweight fixed-size clock and session metadata snapshot (`O(1)`, zero replay or world clone).
pub fn[W, A, E, M, O] TimelineEngine::clock_status(
  self : TimelineEngine[W, A, E, M, O],
) -> ClockStatus {
  {
    story_id: self.rules.story_id,
    rules_version: self.rules.rules_version,
    origin: self.rules.origin,
    current_time: self.current_time,
    carry_seconds: self.carry_seconds,
    jumps_used: self.jumps_used,
    max_jumps: self.rules.max_jumps,
    active_action_count: self.active_actions.length(),
    memory_count: self.memories.length(),
    history_epoch: self.history_epoch,
  }
}

///|
/// Lightweight isolated snapshot of ONLY the current world state (avoids cloning action/event/memory arrays).
/// When acceleration is enabled, performs a single `clone_world_deep` from the live Frontier.
pub fn[W, A, E, M, O] TimelineEngine::world_snapshot(
  self : TimelineEngine[W, A, E, M, O],
) -> W {
  let (w, _) = snapshot_current_world(self)
  w
}

///|
/// Return up to the most recent `limit` committed actions without cloning the full history.
pub fn[W, A, E, M, O] TimelineEngine::recent_actions(
  self : TimelineEngine[W, A, E, M, O],
  limit : Int32,
) -> Array[ActionRecord[A]] {
  let out : Array[ActionRecord[A]] = []
  if limit <= 0 {
    return out
  }
  let n = self.active_actions.length()
  let start = if n > limit { n - limit } else { 0 }
  for i = start; i < n; i = i + 1 {
    out.push(self.active_actions[i])
  }
  out
}

///|
/// Epoch-aware incremental action sync for UI/host layers.
/// Returns `Appended(epoch, delta)` when `known_epoch` matches the current timeline revision
/// and `after_seq` is still on the active timeline; returns `FullResync(epoch, full_list)`
/// whenever a backward jump invalidated previous actions or `after_seq` is unknown.
pub fn[W, A, E, M, O] TimelineEngine::actions_since(
  self : TimelineEngine[W, A, E, M, O],
  known_epoch : Int32,
  after_seq : Int32,
) -> ActionDelta[A] {
  if known_epoch != self.history_epoch || after_seq < 0 {
    return FullResync(self.history_epoch, clone_array(self.active_actions))
  }
  if after_seq == 0 {
    return Appended(self.history_epoch, clone_array(self.active_actions))
  }
  let n = self.active_actions.length()
  let mut found_idx = -1
  for i = n - 1; i >= 0; i = i - 1 {
    let seq = self.active_actions[i].seq
    if seq == after_seq {
      found_idx = i
      break
    }
    if seq < after_seq {
      break
    }
  }
  if found_idx < 0 {
    return FullResync(self.history_epoch, clone_array(self.active_actions))
  }
  let delta : Array[ActionRecord[A]] = []
  for i = found_idx + 1; i < n; i = i + 1 {
    delta.push(self.active_actions[i])
  }
  Appended(self.history_epoch, delta)
}

///|
/// Read-only view of the session. Guaranteed not to advance time or mutate state.
/// Returns a fresh isolated world snapshot (from Frontier when accelerated, or full replay otherwise)
/// so external mutation of returned views can never corrupt internal engine state.
pub fn[W, A, E, M, O] TimelineEngine::view(
  self : TimelineEngine[W, A, E, M, O],
) -> EngineView[W, A, M] {
  let (isolated_world, isolated_fired) = snapshot_current_world(self)
  {
    story_id: self.rules.story_id,
    rules_version: self.rules.rules_version,
    origin: self.rules.origin,
    current_time: self.current_time,
    carry_seconds: self.carry_seconds,
    world: isolated_world,
    active_actions: clone_array(self.active_actions),
    fired_event_ids: isolated_fired,
    memories: clone_array(self.memories),
    jumps_used: self.jumps_used,
    max_jumps: self.rules.max_jumps,
  }
}

///|
/// Return an isolated copy of the most recent `StepReport` emitted by `act`,
/// `advance_minutes`, `advance_seconds`, or `jump_to_date`.
pub fn[W, A, E, M, O] TimelineEngine::last_step_report(
  self : TimelineEngine[W, A, E, M, O],
) -> StepReport[A, M]? {
  match self.last_report {
    None => None
    Some(r) =>
      Some({
        direction: r.direction,
        from_time: r.from_time,
        to_time: r.to_time,
        triggered_events: clone_array(r.triggered_events),
        invalidated_event_ids: clone_strings(r.invalidated_event_ids),
        pruned_actions: clone_array(r.pruned_actions),
        added_memories: clone_array(r.added_memories),
        action_summary: r.action_summary,
        jump_consumed: r.jump_consumed,
      })
  }
}

///|
/// Perform a read-only observation of the current world (e.g. reading messages or inspecting a result).
/// Never mutates world state, never advances clock, never records an action in history.
pub fn[W, A, E, M : Eq, O] TimelineEngine::observe(
  self : TimelineEngine[W, A, E, M, O],
  observation : O,
) -> Result[ObservationReport[M], EngineError] {
  let (isolated_world, _) = snapshot_current_world(self)
  match
    (self.rules.observe_world)(isolated_world, self.current_time, observation) {
    Err(reason) => Err(ActionRejected(reason))
    Ok(outcome) => {
      let added_memories = append_unique(self.memories, outcome.memories)
      Ok({
        at: self.current_time,
        fact_id: outcome.fact_id,
        summary: outcome.summary,
        added_memories,
      })
    }
  }
}

///|
fn[W, A, E, M, O] advance_minutes_i64(
  self : TimelineEngine[W, A, E, M, O],
  minutes : Int64,
) -> Result[StepReport[A, M], EngineError] {
  if minutes < 0L {
    return Err(NegativeDuration)
  }
  let from_time = self.current_time
  if minutes == 0L {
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
    self.last_report = Some(report)
    return Ok(report)
  }
  let to_time = match from_time.try_add_minutes(minutes) {
    None => return Err(AfterMaxDate)
    Some(t) => t
  }
  if to_time.date() > self.rules.max_date {
    return Err(AfterMaxDate)
  }
  let (shadow_world, shadow_fired, shadow_fired_set, start_wm) = scratch_current_for_mutation(
    self,
  )
  let logs : Array[TriggeredEventLog] = []
  let next_world = run_forward_window_in_place(
    self.rules,
    shadow_world,
    shadow_fired,
    shadow_fired_set,
    logs,
    start_wm,
    to_time.to_epoch_minutes(),
  )
  self.world = next_world
  self.fired_event_ids = shadow_fired
  self.current_time = to_time
  commit_frontier_after_step(self, next_world, shadow_fired, to_time, false)
  let report : StepReport[A, M] = {
    direction: Forward,
    from_time,
    to_time,
    triggered_events: logs,
    invalidated_event_ids: [],
    pruned_actions: [],
    added_memories: [],
    action_summary: None,
    jump_consumed: false,
  }
  self.last_report = Some(report)
  Ok(report)
}

///|
/// Advance in-game time by an explicit number of whole minutes (e.g. waiting or minigame time).
/// Executes any scheduled events in (current_time, target_time] in deterministic order.
pub fn[W, A, E, M, O] TimelineEngine::advance_minutes(
  self : TimelineEngine[W, A, E, M, O],
  minutes : Int32,
) -> Result[StepReport[A, M], EngineError] {
  advance_minutes_i64(self, minutes.to_int64())
}

///|
/// Advance time by elapsed real-time seconds (e.g. during embedded minigames),
/// accumulating sub-minute remainders across calls without double-charging on exit.
/// Uses 64-bit arithmetic to prevent Int32 addition wraparound.
pub fn[W, A, E, M, O] TimelineEngine::advance_seconds(
  self : TimelineEngine[W, A, E, M, O],
  seconds : Int32,
) -> Result[StepReport[A, M], EngineError] {
  if seconds < 0 {
    return Err(NegativeDuration)
  }
  let total_secs = self.carry_seconds.to_int64() + seconds.to_int64()
  let whole_minutes = total_secs / 60L
  let rem_secs = (total_secs % 60L).to_int()
  if whole_minutes > 0L {
    match self.current_time.try_add_minutes(whole_minutes) {
      None => return Err(AfterMaxDate)
      Some(target) =>
        if target.date() > self.rules.max_date {
          return Err(AfterMaxDate)
        }
    }
  }
  match advance_minutes_i64(self, whole_minutes) {
    Err(e) => Err(e)
    Ok(report) => {
      self.carry_seconds = rem_secs
      Ok(report)
    }
  }
}

///|
/// Execute a player action on the live timeline.
/// Builds an isolated shadow world BEFORE calling `prepare_action` so rejected actions
/// can never leak in-place mutations into `self.world`.
pub fn[W, A, E, M : Eq, O] TimelineEngine::act(
  self : TimelineEngine[W, A, E, M, O],
  action : A,
) -> Result[StepReport[A, M], EngineError] {
  if self.next_seq >= max_i32 {
    return Err(ActionRejected("action sequence counter reached maximum limit"))
  }
  let from_time = self.current_time
  let (shadow_world, shadow_fired, shadow_fired_set, _) = scratch_current_for_mutation(
    self,
  )
  let prepared = match
    (self.rules.prepare_action)(shadow_world, from_time, action) {
    Err(reason) => return Err(ActionRejected(reason))
    Ok(p) => p
  }
  if prepared.duration_minutes < 0 {
    return Err(NegativeDuration)
  }
  let completed_at = match
    from_time.try_add_minutes(prepared.duration_minutes.to_int64()) {
    None => return Err(AfterMaxDate)
    Some(t) => t
  }
  if completed_at.date() > self.rules.max_date {
    return Err(AfterMaxDate)
  }
  let after_minute_events = expected_after_minute_events(
    self.rules.policy,
    from_time,
    completed_at,
  )
  let record : ActionRecord[A] = {
    seq: self.next_seq,
    started_at: from_time,
    completed_at,
    payload: prepared.committed_payload,
    after_minute_events,
  }
  let mut w = shadow_world
  let fired = shadow_fired
  let fired_set = shadow_fired_set
  let logs : Array[TriggeredEventLog] = []
  let mut action_summary = ""
  let from_min = from_time.to_epoch_minutes()
  let comp_min = completed_at.to_epoch_minutes()
  match self.rules.policy.action_completion {
    ApplyAtStart => {
      let act_out = (self.rules.apply_action)(w, record)
      w = act_out.world
      action_summary = act_out.summary
      if comp_min > from_min {
        w = run_forward_window_in_place(
          self.rules,
          w,
          fired,
          fired_set,
          logs,
          from_min + 1L,
          comp_min,
        )
      }
    }
    ApplyAtCompletion =>
      match self.rules.policy.same_minute_order {
        AutoEventsFirst => {
          if comp_min > from_min {
            w = run_forward_window_in_place(
              self.rules,
              w,
              fired,
              fired_set,
              logs,
              from_min + 1L,
              comp_min,
            )
            // Re-validate preconditions on the candidate world at completion time
            // so actions overlapping a cutoff event (e.g. deadline/publication) cannot corrupt settled state.
            match (self.rules.prepare_action)(w, completed_at, record.payload) {
              Err(reason) => return Err(ActionRejected(reason))
              Ok(_) => ()
            }
          }
          let act_out = (self.rules.apply_action)(w, record)
          w = act_out.world
          action_summary = act_out.summary
        }
        ActionsFirst => {
          if comp_min > from_min {
            let before_end_min = comp_min - 1L
            if before_end_min > from_min {
              w = run_forward_window_in_place(
                self.rules,
                w,
                fired,
                fired_set,
                logs,
                from_min + 1L,
                before_end_min,
              )
            }
            match (self.rules.prepare_action)(w, completed_at, record.payload) {
              Err(reason) => return Err(ActionRejected(reason))
              Ok(_) => ()
            }
          }
          let act_out = (self.rules.apply_action)(w, record)
          w = act_out.world
          action_summary = act_out.summary
          if comp_min > from_min {
            w = run_forward_window_in_place(
              self.rules,
              w,
              fired,
              fired_set,
              logs,
              comp_min,
              comp_min,
            )
          }
        }
      }
  }
  // Collect new persistent memories ONLY during live execution (never during replay).
  let candidate_memories = (self.rules.collect_live_memories)(w, record)
  let added_memories = append_unique(self.memories, candidate_memories)
  // Commit atomically.
  self.world = w
  self.fired_event_ids = fired
  self.current_time = completed_at
  self.next_seq = self.next_seq + 1
  self.active_actions.push(record)
  commit_frontier_after_step(self, w, fired, completed_at, true)
  let direction = if completed_at > from_time { Forward } else { NoChange }
  let report : StepReport[A, M] = {
    direction,
    from_time,
    to_time: completed_at,
    triggered_events: logs,
    invalidated_event_ids: [],
    pruned_actions: [],
    added_memories,
    action_summary: Some(action_summary),
    jump_consumed: false,
  }
  self.last_report = Some(report)
  Ok(report)
}

///|
/// Transactional calendar-date jump: preserves current hour:minute,
/// dry-runs world arrival & story constraints, and commits atomically on success.
/// On failure, world, history, memories, jump count, and clock remain completely unchanged.
pub fn[W, A, E, M, O] TimelineEngine::jump_to_date(
  self : TimelineEngine[W, A, E, M, O],
  target_date : CalendarDate,
) -> Result[StepReport[A, M], EngineError] {
  if !target_date.is_valid() {
    return Err(InvalidDate(target_date.format()))
  }
  let from_time = self.current_time
  if target_date == from_time.date() {
    match self.rules.policy.same_day_jump {
      NoOp => {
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
        self.last_report = Some(report)
        return Ok(report)
      }
      Reject => return Err(SameDayRejected)
    }
  }
  if target_date > self.rules.max_date {
    return Err(AfterMaxDate)
  }
  let mut target_time = match from_time.try_with_date(target_date) {
    Some(t) => t
    None => return Err(InvalidDate(target_date.format()))
  }
  if target_time < self.rules.origin {
    match self.rules.policy.before_origin {
      Unreachable => return Err(BeforeOrigin)
      ClampToOrigin => target_time = self.rules.origin
    }
  }
  if target_time == from_time {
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
    self.last_report = Some(report)
    return Ok(report)
  }
  if self.jumps_used >= max_i32 {
    return Err(NoJumpsRemaining)
  }
  match self.rules.max_jumps {
    Some(limit) => if self.jumps_used >= limit { return Err(NoJumpsRemaining) }
    None => ()
  }
  // Dry-run candidate world on an isolated copy (from Frontier/Checkpoint when accelerated,
  // or full replay otherwise). Never mutates self or prunes checkpoints before `can_arrive` passes.
  if target_time > from_time {
    let (cand_world, cand_fired, logs) = match self.accel {
      Some(cache) =>
        if frontier_matches_current(self, cache) {
          cache.frontier_hits = cache.frontier_hits + 1
          let start_w = (cache.options.clone_world_deep)(cache.frontier.world)
          let start_fired = clone_strings(cache.frontier.fired_event_ids)
          let start_fired_set = fired_map_from_array(
            cache.frontier.fired_event_ids,
          )
          let delta_logs : Array[TriggeredEventLog] = []
          let next_w = run_forward_window_in_place(
            self.rules,
            start_w,
            start_fired,
            start_fired_set,
            delta_logs,
            cache.frontier.watermark_min,
            target_time.to_epoch_minutes(),
          )
          (next_w, start_fired, delta_logs)
        } else {
          cache.full_replays = cache.full_replays + 1
          let (cw, cf, _, all_logs, _) = replay_world_to_internal(
            self.rules,
            self.active_actions,
            target_time,
          )
          let prev_fired_set = fired_map_from_array(self.fired_event_ids)
          let delta_logs : Array[TriggeredEventLog] = []
          for i = 0; i < all_logs.length(); i = i + 1 {
            let ev = all_logs[i]
            if !prev_fired_set.contains(ev.id) {
              delta_logs.push(ev)
            }
          }
          (cw, cf, delta_logs)
        }
      None => {
        let (cw, cf, _, all_logs, _) = replay_world_to_internal(
          self.rules,
          self.active_actions,
          target_time,
        )
        let prev_fired_set = fired_map_from_array(self.fired_event_ids)
        let delta_logs : Array[TriggeredEventLog] = []
        for i = 0; i < all_logs.length(); i = i + 1 {
          let ev = all_logs[i]
          if !prev_fired_set.contains(ev.id) {
            delta_logs.push(ev)
          }
        }
        (cw, cf, delta_logs)
      }
    }
    match (self.rules.can_arrive)(cand_world, target_time) {
      Err(reason) => return Err(ArrivalBlocked(reason))
      Ok(_) => ()
    }
    // Commit atomically (carry_seconds strictly resets to 0 per v0.1.0 semantics).
    self.world = cand_world
    self.fired_event_ids = cand_fired
    self.current_time = target_time
    self.carry_seconds = 0
    self.jumps_used = self.jumps_used + 1
    commit_frontier_after_step(self, cand_world, cand_fired, target_time, false)
    let report : StepReport[A, M] = {
      direction: Forward,
      from_time,
      to_time: target_time,
      triggered_events: logs,
      invalidated_event_ids: [],
      pruned_actions: [],
      added_memories: [],
      action_summary: None,
      jump_consumed: true,
    }
    self.last_report = Some(report)
    Ok(report)
  } else {
    // Backward jump: partition active_actions into retained vs pruned.
    let kept : Array[ActionRecord[A]] = []
    let pruned : Array[ActionRecord[A]] = []
    for i = 0; i < self.active_actions.length(); i = i + 1 {
      let rec = self.active_actions[i]
      if rec.effective_time(self.rules.policy.action_completion) <= target_time {
        kept.push(rec)
      } else {
        pruned.push(rec)
      }
    }
    let target_min = target_time.to_epoch_minutes()
    let (cand_world, cand_fired, cand_fired_set, _, _) = match self.accel {
      Some(cache) =>
        match find_best_checkpoint(cache.checkpoints, kept, target_min) {
          Some(cp) => {
            cache.checkpoint_hits = cache.checkpoint_hits + 1
            let start_w = (cache.options.clone_world_deep)(cp.world)
            replay_world_from_state(
              self.rules,
              start_w,
              cp.fired_event_ids,
              cp.watermark_min,
              kept,
              cp.prefix_len,
              target_time,
            )
          }
          None => {
            cache.full_replays = cache.full_replays + 1
            replay_world_to_internal(self.rules, kept, target_time)
          }
        }
      None => replay_world_to_internal(self.rules, kept, target_time)
    }
    match (self.rules.can_arrive)(cand_world, target_time) {
      Err(reason) => return Err(ArrivalBlocked(reason))
      Ok(_) => ()
    }
    let invalidated : Array[String] = []
    for i = 0; i < self.fired_event_ids.length(); i = i + 1 {
      let old_id = self.fired_event_ids[i]
      if !cand_fired_set.contains(old_id) {
        invalidated.push(old_id)
      }
    }
    // Commit atomically ONLY AFTER can_arrive succeeds:
    // - memories preserved intact, jumps_used increments once, carry_seconds resets to 0
    // - history_epoch increments so actions_since callers know to resync
    // - invalidated checkpoints pruned ONLY NOW (never before transaction commits)
    self.world = cand_world
    self.fired_event_ids = cand_fired
    self.active_actions = kept
    self.current_time = target_time
    self.carry_seconds = 0
    self.jumps_used = self.jumps_used + 1
    self.history_epoch = self.history_epoch + 1
    match self.accel {
      None => ()
      Some(cache) => {
        let valid_cps : Array[FrozenCheckpoint[W]] = []
        for i = 0; i < cache.checkpoints.length(); i = i + 1 {
          let cp = cache.checkpoints[i]
          if checkpoint_matches_prefix(cp, kept, target_min) {
            valid_cps.push(cp)
          }
        }
        cache.checkpoints = valid_cps
        cache.actions_since_checkpoint = 0
      }
    }
    commit_frontier_after_step(self, cand_world, cand_fired, target_time, false)
    let report : StepReport[A, M] = {
      direction: Backward,
      from_time,
      to_time: target_time,
      triggered_events: [],
      invalidated_event_ids: invalidated,
      pruned_actions: pruned,
      added_memories: [],
      action_summary: None,
      jump_consumed: true,
    }
    self.last_report = Some(report)
    Ok(report)
  }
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
    active_actions: clone_array(self.active_actions),
    memories: clone_array(self.memories),
    jumps_used: self.jumps_used,
  }
}

///|
/// Restore a session cleanly from a SaveData envelope.
/// Validates format_version, story_id, rules_version, quota/policy binding, bounds,
/// and re-validates every historical action against its contemporaneous world state.
/// On failure, returns Err without corrupting any existing session.
pub fn[W, A : Eq, E, M, O] TimelineEngine::load(
  rules : StoryRules[W, A, E, M, O],
  data : SaveData[A, M],
) -> Result[TimelineEngine[W, A, E, M, O], EngineError] {
  match validate_story_rules(rules) {
    Err(e) => return Err(e)
    Ok(_) => ()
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
  let kept = clone_array(data.active_actions)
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
  let (rebuilt_world, rebuilt_fired, _) = match
    replay_and_validate_to(rules, kept, data.current_time) {
    Err(e) => return Err(e)
    Ok(res) => res
  }
  Ok({
    rules,
    current_time: data.current_time,
    carry_seconds: data.carry_seconds,
    world: rebuilt_world,
    next_seq: data.next_seq,
    active_actions: kept,
    fired_event_ids: rebuilt_fired,
    memories: clone_array(data.memories),
    jumps_used: data.jumps_used,
    last_report: None,
    history_epoch: 0,
    accel: None,
  })
}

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
  EventIdConflict(String)
  InvalidStaticEvent(String)
  RecurrenceBudgetExceeded(String)
}

///|
/// Human-readable English diagnostic message for an `EngineError`.
pub fn EngineError::to_message(self : EngineError) -> String {
  match self {
    InvalidDate(s) => "Invalid date: " + s
    NegativeDuration => "Duration must not be negative"
    SameDayRejected => "Jumping to the same calendar day is rejected by policy"
    BeforeOrigin => "Target time is earlier than story origin"
    AfterMaxDate => "Target exceeds the configured timeline end"
    NoJumpsRemaining => "No timeline jumps remaining"
    ArrivalBlocked(r) => "Arrival blocked: " + r
    ActionRejected(r) => "Action rejected: " + r
    SaveVersionMismatch(r) => "Save version mismatch: " + r
    SaveStoryMismatch(r) => "Save story mismatch: " + r
    CorruptedSave(r) => "Corrupted save: " + r
    EventIdConflict(r) => "Event ID conflict: " + r
    InvalidStaticEvent(r) => "Invalid static event: " + r
    RecurrenceBudgetExceeded(r) => "Recurrence budget exceeded: " + r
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
/// - `initial_world`: must construct a fresh, independent world instance on every call
///   (allocate new nested mutable containers such as `Array`/`Map`/`Ref` each time rather
///   than returning a shared template). Unaccelerated reads and rewinds replay from
///   `initial_world()`, so returning a shared mutable object will alias across views/sessions.
/// - `scheduled_events`: must be deterministic, read-only on `W` (no in-place mutation),
///   emit unique `id`s per distinct event occurrence, and have finitely many reachable dynamic
///   events in any finite time window (pass `max_events_per_minute=Some(n)` to
///   `start`/`try_start`/`load` for a compositional per-minute runtime event cap).
///   With dynamic_revision, equal adjacent keys must imply an identical event list
///   (including payloads). Otherwise omit the option for full re-query.
///   Events with `at <= origin` or invalid timestamps are never triggered, and once an `id`
///   fires on the active timeline it will not fire again unless invalidated by a backward jump.
/// - `prepare_action`: must be deterministic, read-only on `W`, and idempotent on
///   `committed_payload` (re-running on `committed_payload` at the same `(world, time)` must
///   yield the same payload AND duration).
/// - `collect_live_memories`, `observe_world`, `can_arrive`: must be read-only on `W` (when acceleration is
///   enabled, `prepare_action`, `collect_live_memories`, `observe_world`, `can_arrive`, and
///   `estimate_world_size` additionally receive isolated deep clones via `clone_world_deep`).
/// - By default, action (`A`), event (`E`), and memory (`M`) payloads should be immutable value types.
///   If your domain embeds mutable containers (`Array`, `Map`, `Ref`) inside `A`, `E`, or `M`, supply
///   `clone_action=Some(...)`, `clone_event=Some(...)`, and/or `clone_memory=Some(...)` to
///   `start` / `try_start` / `load` for complete deep-clone isolation across all engine boundaries.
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
/// Runtime-only acceleration options enabling Incremental Frontier + Bounded Checkpoints.
/// Purely an execution-speed optimization: never serialized into `SaveData` and guaranteed
/// to match uncached full replay provided `clone_world_deep` isolates all mutable state in `W`.
/// `estimate_world_size` should be pure/read-only (the engine also isolates it on a throwaway
/// deep clone and treats negative return values conservatively as `1L`).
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
/// Note: `history_epoch` is session-scoped starting at `0`; host layers using `actions_since`
/// must reset their cached `(known_epoch, after_seq)` cursor whenever creating or loading a new session.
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
/// Read-only cache hits (`view()`, `world_snapshot()`) record diagnostic `frontier_hits`
/// without mutating timeline, world, history, or memory state; successful `observe()` records
/// `frontier_hits` (and may append Layer-2 memories), whereas ALL failed transactions (`act`,
/// `advance_minutes`, `advance_seconds`, `jump_to_date`, `jump_to_time`, `observe`) leave every
/// counter unchanged. Neither `preview_jump_to_date` nor `preview_jump_to_time` counts as a hit.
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
priv enum CacheStepKind {
  NoCache
  HitFrontier
  HitCheckpoint
  RanFullReplay
}

///|
priv struct FrozenCheckpoint[W] {
  prefix_len : Int32
  last_action_seq : Int32
  settled_through_min : Int64
  watermark_min : Int64
  world : W
  // Events form an immutable prefix of the active timeline until this checkpoint is evicted.
  fired_count : Int32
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
  mut fired_set : Map[String, Int32]
}

///|
/// Copy-free fired-event lookup/delta tracker used during transactional dry-runs.
/// When `overlay == true`, `base_set` is treated as immutable (borrowing `FrontierState.fired_set`
/// in O(1)) and trial firings are recorded strictly in `delta_set` + `added_ids`; on rollback the
/// tracker is discarded with zero mutation, and on commit only `added_ids` (O(K)) are merged.
/// When `overlay == false`, `base_set` and `added_ids` are owned by the replay and mutated directly.
priv struct FiredTracker {
  // Stable zero-based positions let a checkpoint borrow just its own prefix.
  base_set : Map[String, Int32]
  prefix_len : Int32
  delta_set : Map[String, Bool]
  added_ids : Array[String]
  overlay : Bool
}

///|
priv struct AccelCache[W] {
  options : AccelerationOptions[W]
  frontier : FrontierState[W]
  mut checkpoints : Array[FrozenCheckpoint[W]]
  mut actions_since_checkpoint : Int32
  mut checkpoint_work_limit : Int32?
  // Number of actions + fired events at the last checkpoint attempt.
  mut checkpoint_work_base : Int64
  mut frontier_hits : Int32
  mut checkpoint_hits : Int32
  mut full_replays : Int32
}

///|
/// Read-only metadata snapshot describing the immutable rule configuration of a session.
#derive(Eq, Debug)
pub(all) struct RulesMeta {
  story_id : String
  rules_version : String
  origin : GameTime
  max_date : CalendarDate
  max_jumps : Int32?
  policy : EnginePolicy
}

///|
/// Session-owned schedule metadata. Cursors belong to individual scans.
priv struct ScheduleIndex[W, E] {
  entries : Array[ScheduledEvent[E]]
  entry_minutes : Array[Int64]
  id_set : Map[String, Bool]
  recurring : Array[RecurringRule[E]]
  recurring_ids : Map[String, Bool]
  dynamic_revision : ((W) -> Int64)?
}

///|
/// Generic deterministic timeline causality engine.
/// Declared as an abstract struct (`struct TimelineEngine`) so all internal state fields
/// are completely private at compile time; inspect state via `clock_status()`, `rules_meta()`,
/// `world_snapshot()`, `memories_snapshot()`, `recent_actions()`, `actions_since()`, `view()`,
/// `last_step_report()`, `static_event_count()`, and `acceleration_stats()`.
struct TimelineEngine[W, A, E, M, O] {
  rules : StoryRules[W, A, E, M, O]
  static_index : ScheduleIndex[W, E]
  clone_action : ((A) -> A)?
  clone_event : ((E) -> E)?
  clone_memory : ((M) -> M)?
  memory_key : ((M) -> String)?
  max_events_per_minute : Int32?
  minute_jumps : Bool
  max_time : GameTime?
  mut current_time : GameTime
  mut carry_seconds : Int32
  mut world : W
  mut world_watermark_min : Int64
  mut world_trusted_for_frontier : Bool
  mut next_seq : Int32
  // Fork only marks owned containers shared. A writer detaches each
  // history independently, after validation and before mutating it.
  mut shared_actions : Bool
  mut shared_fired : Bool
  mut shared_memories : Bool
  mut active_actions : Array[ActionRecord[A]]
  mut fired_event_ids : Array[String]
  mut memories : Array[M]
  mut memory_buckets : Map[String, @list.List[Int32]]?
  mut jumps_used : Int32
  mut last_report : StepReport[A, M]?
  mut history_epoch : Int32
  mut accel : AccelCache[W]?
}

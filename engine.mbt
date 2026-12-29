///|
/// Start a brand-new timeline session at `rules.origin`, optionally binding an immutable
/// `static_events` table and optional `memory_key` for bucket-indexed live memory deduplication.
/// `memory_key` must be deterministic, stable, and side-effect-free, satisfying
/// `m1 == m2 => memory_key(m1) == memory_key(m2)`; if `M` embeds mutable containers, pair it
/// with a true deep-copy `clone_memory` preserving `Eq` and `memory_key`. Expected `O(1)` per
/// lookup under well-distributed keys, worst-case `O(B)` per bucket scan (`B` = bucket length;
/// `O(M^2)` cumulative under full key collision); omitting `memory_key` keeps the legacy linear
/// scan. Re-pass `memory_key` when calling `TimelineEngine::load` to restore indexed dedup.
/// Opt in to exact jumps with `minute_jumps=true`. `max_time=Some(t)` sets an inclusive
/// end instant on max_date. Bind both to your rules_version and pass them again on load.
/// Assumes valid `StoryRules` and valid `static_events`; prefer `TimelineEngine::try_start`
/// when bounds, quotas, or static events come from external input.
/// Pass recurring_rules to schedule by calendar without expanding future events.
/// With dynamic_revision=Some(key), the engine can reuse a sorted dynamic list
/// within one scan while key(world) stays equal. The key MUST change whenever
/// any event ID, time, or payload changes. Default: re-query after each change.
pub fn[W, A, E, M, O] TimelineEngine::start(
  rules : StoryRules[W, A, E, M, O],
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
) -> TimelineEngine[W, A, E, M, O] {
  match
    TimelineEngine::try_start(
      rules,
      static_events~,
      recurring_rules~,
      dynamic_revision~,
      clone_action~,
      clone_event~,
      clone_memory~,
      memory_key~,
      max_events_per_minute~,
      minute_jumps~,
      max_time~,
    ) {
    Ok(eng) => eng
    Err(e) => abort(e.to_message())
  }
}

///|
/// Same recurrence, dynamic revision, minute-jump and end-time options as `start`.
/// Checked constructor validating `rules.origin`, `rules.max_date`, `origin <= max_date`,
/// non-negative `rules.max_jumps`, and any optional `static_events` before starting a session.
/// Pass optional `clone_action` / `clone_event` / `clone_memory` hooks if your domain embeds
/// mutable containers inside `A`, `E`, or `M`, optional `memory_key` for bucket-indexed live
/// memory deduplication (deterministic, stable, pure; `m1 == m2 => memory_key(m1) == memory_key(m2)`;
/// `clone_memory` must preserve `Eq` and key output; expected `O(1)` under good key distribution,
/// worst-case `O(B)` per bucket scan / `O(M^2)` cumulative under full collision; omit for legacy
/// linear scan; re-pass on `load()` to preserve indexing), and optional `max_events_per_minute`
/// to enforce a compositional per-game-minute runtime event cap (guaranteed identical across
/// Frontier, Checkpoint replay, uncached replay, and `load()`).
pub fn[W, A, E, M, O] TimelineEngine::try_start(
  rules : StoryRules[W, A, E, M, O],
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
  let init_world = (rules.initial_world)()
  match
    check_dynamic_event_conflicts(
      static_index,
      (rules.scheduled_events)(init_world),
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let memory_buckets : Map[String, Array[M]]? = match memory_key {
    Some(_) => Some(Map([]))
    None => None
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
    current_time: rules.origin,
    carry_seconds: 0,
    world: init_world,
    world_watermark_min: rules.origin.to_epoch_minutes() + 1L,
    world_trusted_for_frontier: true,
    next_seq: 1,
    active_actions: [],
    fired_event_ids: [],
    memories: [],
    memory_buckets,
    jumps_used: 0,
    last_report: None,
    history_epoch: 0,
    accel: None,
  })
}

///|
fn[A, M] clone_step_report_with(
  rep : StepReport[A, M],
  clone_action : ((A) -> A)?,
  clone_memory : ((M) -> M)?,
) -> StepReport[A, M] {
  {
    direction: rep.direction,
    from_time: rep.from_time,
    to_time: rep.to_time,
    triggered_events: clone_array(rep.triggered_events),
    invalidated_event_ids: clone_strings(rep.invalidated_event_ids),
    pruned_actions: clone_action_records(clone_action, rep.pruned_actions),
    added_memories: clone_memories_with(clone_memory, rep.added_memories),
    action_summary: rep.action_summary,
    jump_consumed: rep.jump_consumed,
  }
}

///|
/// O(1) read-only metadata snapshot describing the immutable rule configuration of this session.
pub fn[W, A, E, M, O] TimelineEngine::rules_meta(
  self : TimelineEngine[W, A, E, M, O],
) -> RulesMeta {
  {
    story_id: self.rules.story_id,
    rules_version: self.rules.rules_version,
    origin: self.rules.origin,
    max_date: self.rules.max_date,
    max_jumps: self.rules.max_jumps,
    policy: self.rules.policy,
  }
}

///|
/// Isolated snapshot of persistent Layer-2 memories without cloning world or action history.
pub fn[W, A, E, M, O] TimelineEngine::memories_snapshot(
  self : TimelineEngine[W, A, E, M, O],
) -> Array[M] {
  clone_memories_with(self.clone_memory, self.memories)
}

///|
/// Number of lazy rules bound to this engine, independent of their horizons.
/// static_event_count() continues to count only materialized static entries.
pub fn[W, A, E, M, O] TimelineEngine::recurring_rule_count(
  self : TimelineEngine[W, A, E, M, O],
) -> Int32 {
  self.static_index.recurring.length()
}

///|
/// O(1) count of immutable static events bound to this session's `StaticEventIndex`.
pub fn[W, A, E, M, O] TimelineEngine::static_event_count(
  self : TimelineEngine[W, A, E, M, O],
) -> Int32 {
  self.static_index.entries.length()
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
/// When acceleration is enabled, performs a single `clone_world_deep` from the live Frontier in O(1)
/// with respect to fired-event history size. When unaccelerated, replays from `rules.initial_world()`
/// (which must return a fresh independent instance on every call).
pub fn[W, A, E, M, O] TimelineEngine::world_snapshot(
  self : TimelineEngine[W, A, E, M, O],
) -> W {
  snapshot_world_only(self)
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
    out.push(clone_action_record(self.clone_action, self.active_actions[i]))
  }
  out
}

///|
/// Epoch-aware incremental action sync for UI/host layers.
/// Returns `Appended(epoch, delta)` when `known_epoch` matches the current timeline revision
/// and `after_seq` is still on the active timeline; returns `FullResync(epoch, full_list)`
/// whenever a backward jump invalidated previous actions or `after_seq` is unknown.
/// Important: `history_epoch` is session-scoped starting at `0`, so hosts MUST reset their
/// cached `(known_epoch, after_seq)` cursor whenever replacing a session via `start` or `load`.
pub fn[W, A, E, M, O] TimelineEngine::actions_since(
  self : TimelineEngine[W, A, E, M, O],
  known_epoch : Int32,
  after_seq : Int32,
) -> ActionDelta[A] {
  if known_epoch != self.history_epoch || after_seq < 0 {
    return FullResync(
      self.history_epoch,
      clone_action_records(self.clone_action, self.active_actions),
    )
  }
  if after_seq == 0 {
    return Appended(
      self.history_epoch,
      clone_action_records(self.clone_action, self.active_actions),
    )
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
    return FullResync(
      self.history_epoch,
      clone_action_records(self.clone_action, self.active_actions),
    )
  }
  let delta : Array[ActionRecord[A]] = []
  for i = found_idx + 1; i < n; i = i + 1 {
    delta.push(clone_action_record(self.clone_action, self.active_actions[i]))
  }
  Appended(self.history_epoch, delta)
}

///|
/// Read-only view of the session. Guaranteed not to advance time or mutate timeline, world,
/// history, or memory state (when acceleration is enabled, serving from Frontier records a
/// diagnostic `frontier_hits` cache-read increment).
/// Returns a fresh isolated world snapshot (from `clone_world_deep` when accelerated, or full
/// replay from `rules.initial_world()` otherwise — `initial_world` must return fresh mutable
/// containers on every call so views and sessions never alias shared templates).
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
    active_actions: clone_action_records(self.clone_action, self.active_actions),
    fired_event_ids: isolated_fired,
    memories: clone_memories_with(self.clone_memory, self.memories),
    jumps_used: self.jumps_used,
    max_jumps: self.rules.max_jumps,
  }
}

///|
/// Return an isolated copy of the most recent `StepReport` emitted by `act`,
/// `advance_minutes`, `advance_seconds` (whole minutes), `jump_to_date`, or `jump_to_time`.
/// Previews, failures and sub-minute seconds accumulation preserve the previous report.
pub fn[W, A, E, M, O] TimelineEngine::last_step_report(
  self : TimelineEngine[W, A, E, M, O],
) -> StepReport[A, M]? {
  match self.last_report {
    None => None
    Some(r) =>
      Some(clone_step_report_with(r, self.clone_action, self.clone_memory))
  }
}

///|
/// Perform a read-only observation of the current world (e.g. reading messages or inspecting a result).
/// Never mutates world state, never advances clock, never records an action in history.
/// On success, appends any new unique Layer-2 memories and records cache telemetry;
/// on failure (`Err(ActionRejected(_))`), leaves memories and `acceleration_stats()` unchanged.
pub fn[W, A, E, M : Eq, O] TimelineEngine::observe(
  self : TimelineEngine[W, A, E, M, O],
  observation : O,
) -> Result[ObservationReport[M], EngineError] {
  let (isolated_world, cache_kind) = snapshot_world_only_deferred(self)
  match
    (self.rules.observe_world)(isolated_world, self.current_time, observation) {
    Err(reason) => Err(ActionRejected(reason))
    Ok(outcome) => {
      record_cache_step(self, cache_kind)
      let added_memories = append_unique_with(
        self.memories,
        outcome.memories,
        self.clone_memory,
        self.memory_key,
        self.memory_buckets,
      )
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
  carry~ : Int32,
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
    self.last_report = Some(
      clone_step_report_with(report, self.clone_action, self.clone_memory),
    )
    return Ok(report)
  }
  let to_time = match from_time.try_add_minutes(minutes) {
    None => return Err(AfterMaxDate)
    Some(t) => t
  }
  if exceeds_end(to_time, self.rules.max_date, self.max_time, carry~) {
    return Err(AfterMaxDate)
  }
  forward_to(self, to_time, jump=false, preview=false)
}

///|
/// Advances and forward jumps evaluate the same isolated suffix. The latter
/// additionally validate arrival and discard fractional seconds on commit.
fn[W, A, E, M, O] forward_to(
  self : TimelineEngine[W, A, E, M, O],
  to_time : GameTime,
  jump~ : Bool,
  preview~ : Bool,
) -> Result[StepReport[A, M], EngineError] {
  let from_time = self.current_time
  let (shadow_world, tracker, start_wm, cache_kind) = match
    scratch_current_for_mutation(self) {
    Err(e) => return Err(e)
    Ok(res) => res
  }
  let logs : Array[TriggeredEventLog] = []
  let scan = EventScan::live(self, tracker, logs)
  let next_world = match
    scan.settle(
      self.rules,
      self.static_index,
      self.clone_event,
      shadow_world,
      start_wm,
      to_time.to_epoch_minutes(),
    ) {
    Err(e) => return Err(e)
    Ok(nw) => nw
  }
  if jump {
    if (self.rules.can_arrive)(
        clone_for_readonly_callback(self, next_world),
        to_time,
      )
      is Err(reason) {
      return Err(ArrivalBlocked(reason))
    }
  }
  let report : StepReport[A, M] = {
    direction: Forward,
    from_time,
    to_time,
    triggered_events: logs,
    invalidated_event_ids: [],
    pruned_actions: [],
    added_memories: [],
    action_summary: None,
    jump_consumed: jump,
  }
  if preview {
    return Ok(report)
  }
  if jump {
    self.carry_seconds = 0
    self.jumps_used = self.jumps_used + 1
  }
  record_cache_step(self, cache_kind)
  commit_step_world_and_frontier(self, next_world, tracker, to_time, false)
  self.last_report = Some(
    clone_step_report_with(report, self.clone_action, self.clone_memory),
  )
  Ok(report)
}

///|
/// Advance in-game time by an explicit number of whole minutes (e.g. waiting or minigame time).
/// Executes any scheduled events in (current_time, target_time] in deterministic order.
pub fn[W, A, E, M, O] TimelineEngine::advance_minutes(
  self : TimelineEngine[W, A, E, M, O],
  minutes : Int32,
) -> Result[StepReport[A, M], EngineError] {
  advance_minutes_i64(self, minutes.to_int64(), carry=self.carry_seconds)
}

///|
/// Advance time by elapsed real-time seconds (e.g. during embedded minigames),
/// accumulating sub-minute remainders across calls without double-charging on exit.
/// Uses 64-bit arithmetic to prevent Int32 addition wraparound.
/// Note: when accumulated seconds do not cross a whole game minute (`whole_minutes == 0`),
/// this returns `Ok(StepReport { direction: NoChange, ... })` while preserving the previous
/// meaningful `last_step_report()`. UIs displaying newly triggered events should consume
/// the returned `StepReport` directly.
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
  if whole_minutes == 0L {
    // Sub-minute carry accumulation does not cross a game-minute boundary and
    // preserves the previous meaningful `last_step_report()`.
    if exceeds_end(
        self.current_time,
        self.rules.max_date,
        self.max_time,
        carry=rem_secs,
      ) {
      return Err(AfterMaxDate)
    }
    self.carry_seconds = rem_secs
    return Ok({
      direction: NoChange,
      from_time: self.current_time,
      to_time: self.current_time,
      triggered_events: [],
      invalidated_event_ids: [],
      pruned_actions: [],
      added_memories: [],
      action_summary: None,
      jump_consumed: false,
    })
  }
  match advance_minutes_i64(self, whole_minutes, carry=rem_secs) {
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
pub fn[W, A : Eq, E, M : Eq, O] TimelineEngine::act(
  self : TimelineEngine[W, A, E, M, O],
  action : A,
) -> Result[StepReport[A, M], EngineError] {
  if self.next_seq >= max_i32 {
    return Err(ActionRejected("action sequence counter reached maximum limit"))
  }
  let from_time = self.current_time
  let (shadow_world, tracker, _, cache_kind) = match
    scratch_current_for_mutation(self) {
    Err(e) => return Err(e)
    Ok(res) => res
  }
  let prepared = match
    (self.rules.prepare_action)(
      clone_for_readonly_callback(self, shadow_world),
      from_time,
      clone_val(self.clone_action, action),
    ) {
    Err(reason) => return Err(ActionRejected(reason))
    Ok(p) => p
  }
  if prepared.duration_minutes < 0 {
    return Err(NegativeDuration)
  }
  // Enforce full start-time idempotency (BOTH committed_payload AND duration_minutes)
  // whenever prepare_action normalizes input so live `act() -> save() -> load()` is 100% symmetric.
  if prepared.committed_payload != action {
    match
      (self.rules.prepare_action)(
        clone_for_readonly_callback(self, shadow_world),
        from_time,
        clone_val(self.clone_action, prepared.committed_payload),
      ) {
      Err(reason) => return Err(ActionRejected(reason))
      Ok(p_canon) =>
        if p_canon.committed_payload != prepared.committed_payload ||
          p_canon.duration_minutes != prepared.duration_minutes {
          return Err(
            ActionRejected(
              "prepare_action is not idempotent on committed_payload (payload or duration changed)",
            ),
          )
        }
    }
  }
  let completed_at = match
    from_time.try_add_minutes(prepared.duration_minutes.to_int64()) {
    None => return Err(AfterMaxDate)
    Some(t) => t
  }
  if exceeds_end(
      completed_at,
      self.rules.max_date,
      self.max_time,
      carry=self.carry_seconds,
    ) {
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
    payload: clone_val(self.clone_action, prepared.committed_payload),
    after_minute_events,
  }
  let mut w = shadow_world
  let logs : Array[TriggeredEventLog] = []
  let scan = EventScan::live(self, tracker, logs)
  let from_min = from_time.to_epoch_minutes()
  let comp_min = completed_at.to_epoch_minutes()
  // Split (from_min, comp_min] exactly where the action takes effect. In
  // ActionsFirst mode its completion minute belongs to the second window.
  let apply_at_end = self.rules.policy.action_completion == ApplyAtCompletion
  let before_action = if !apply_at_end {
    from_min
  } else if after_minute_events {
    comp_min
  } else {
    comp_min - 1L
  }
  if before_action > from_min {
    w = match
      scan.settle(
        self.rules,
        self.static_index,
        self.clone_event,
        w,
        from_min + 1L,
        before_action,
      ) {
      Err(e) => return Err(e)
      Ok(nw) => nw
    }
  }
  if apply_at_end && comp_min > from_min {
    // Recheck completion-time preconditions after the first window, even
    // when a one-minute ActionsFirst step had an empty first window.
    match
      (self.rules.prepare_action)(
        clone_for_readonly_callback(self, w),
        completed_at,
        clone_val(self.clone_action, record.payload),
      ) {
      Err(reason) => return Err(ActionRejected(reason))
      Ok(p_end) =>
        if p_end.committed_payload != record.payload {
          return Err(
            ActionRejected(
              "completion-time prepare_action returned non-canonical committed_payload",
            ),
          )
        }
    }
  }
  let act_out = (self.rules.apply_action)(
    w,
    clone_action_record(self.clone_action, record),
  )
  w = act_out.world
  let action_summary = act_out.summary
  if comp_min > before_action {
    w = match
      scan.settle(
        self.rules,
        self.static_index,
        self.clone_event,
        w,
        before_action + 1L,
        comp_min,
      ) {
      Err(e) => return Err(e)
      Ok(nw) => nw
    }
  } else {
    // A post-action scan already checks these IDs at its last iteration.
    // Check explicitly only when there was no such window.
    match
      check_dynamic_event_conflicts(
        self.static_index,
        (self.rules.scheduled_events)(w),
      ) {
      Err(e) => return Err(e)
      Ok(_) => ()
    }
  }
  // Collect new persistent memories ONLY during live execution (never during replay),
  // passing an isolated world copy when accelerated so read-only callbacks cannot taint Frontier.
  let candidate_memories = (self.rules.collect_live_memories)(
    clone_for_readonly_callback(self, w),
    clone_action_record(self.clone_action, record),
  )
  let added_memories = append_unique_with(
    self.memories,
    candidate_memories,
    self.clone_memory,
    self.memory_key,
    self.memory_buckets,
  )
  // Commit atomically (including deferred cache telemetry).
  record_cache_step(self, cache_kind)
  self.next_seq = self.next_seq + 1
  self.active_actions.push(record)
  commit_step_world_and_frontier(self, w, tracker, completed_at, true)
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
  self.last_report = Some(
    clone_step_report_with(report, self.clone_action, self.clone_memory),
  )
  Ok(report)
}

///|
/// Isolated IDs in firing order. No world replay or cache access.
pub fn[W, A, E, M, O] TimelineEngine::fired_events_snapshot(
  self : TimelineEngine[W, A, E, M, O],
) -> Array[String] {
  clone_strings(self.fired_event_ids)
}

///|
/// Start a brand-new timeline session at `rules.origin`, optionally binding an immutable
/// `static_events` table and optional `memory_key` for bucket-indexed live memory deduplication.
/// `memory_key` must be deterministic, stable, and side-effect-free, satisfying
/// `m1 == m2 => memory_key(m1) == memory_key(m2)`; if `M` embeds mutable containers, pair it
/// with a true deep-copy `clone_memory` preserving `Eq` and `memory_key`. Expected `O(1)` per
/// lookup under well-distributed keys, worst-case `O(B)` per bucket scan (`B` = bucket length;
/// `O(M^2)` cumulative under full key collision); omitting `memory_key` keeps the legacy linear
/// scan. Re-pass `memory_key` when calling `TimelineEngine::load` to restore indexed dedup.
/// Assumes valid `StoryRules` and valid `static_events`; prefer `TimelineEngine::try_start`
/// when bounds, quotas, or static events come from external input.
pub fn[W, A, E, M, O] TimelineEngine::start(
  rules : StoryRules[W, A, E, M, O],
  static_events~ : Array[ScheduledEvent[E]] = [],
  clone_action~ : ((A) -> A)? = None,
  clone_event~ : ((E) -> E)? = None,
  clone_memory~ : ((M) -> M)? = None,
  memory_key~ : ((M) -> String)? = None,
  max_events_per_minute~ : Int32? = None,
) -> TimelineEngine[W, A, E, M, O] {
  match validate_story_rules(rules) {
    Ok(_) => ()
    Err(e) => abort(e.to_message())
  }
  match validate_max_events_per_minute(max_events_per_minute) {
    Ok(_) => ()
    Err(e) => abort(e.to_message())
  }
  let static_index = match
    build_static_event_index(
      rules.origin,
      rules.max_date,
      static_events,
      clone_event~,
    ) {
    Ok(idx) => idx
    Err(e) => abort(e.to_message())
  }
  let init_world = (rules.initial_world)()
  match
    check_dynamic_event_conflicts(
      static_index,
      (rules.scheduled_events)(init_world),
    ) {
    Ok(_) => ()
    Err(e) => abort(e.to_message())
  }
  let memory_buckets : Map[String, Array[M]]? = match memory_key {
    Some(_) => Some(Map([]))
    None => None
  }
  {
    rules,
    static_index,
    clone_action,
    clone_event,
    clone_memory,
    memory_key,
    max_events_per_minute,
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
  }
}

///|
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
  clone_action~ : ((A) -> A)? = None,
  clone_event~ : ((E) -> E)? = None,
  clone_memory~ : ((M) -> M)? = None,
  memory_key~ : ((M) -> String)? = None,
  max_events_per_minute~ : Int32? = None,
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
    build_static_event_index(
      rules.origin,
      rules.max_date,
      static_events,
      clone_event~,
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
/// `advance_minutes`, `advance_seconds`, or `jump_to_date`.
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
  if to_time.date() > self.rules.max_date {
    return Err(AfterMaxDate)
  }
  let (shadow_world, tracker, start_wm, cache_kind) = match
    scratch_current_for_mutation(self) {
    Err(e) => return Err(e)
    Ok(res) => res
  }
  let logs : Array[TriggeredEventLog] = []
  let cur_ev_min : Ref[Int64] = Ref(0L)
  let has_cur_ev_min : Ref[Bool] = Ref(false)
  let cur_min_events : Ref[Int32] = Ref(0)
  let next_world = match
    run_forward_window_in_place(
      self.rules,
      self.static_index,
      self.clone_event,
      self.max_events_per_minute,
      cur_ev_min,
      has_cur_ev_min,
      cur_min_events,
      shadow_world,
      tracker,
      logs,
      start_wm,
      to_time.to_epoch_minutes(),
    ) {
    Err(e) => return Err(e)
    Ok(nw) => nw
  }
  record_cache_step(self, cache_kind)
  commit_step_world_and_frontier(self, next_world, tracker, to_time, false)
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
  advance_minutes_i64(self, minutes.to_int64())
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
  match self.current_time.try_add_minutes(whole_minutes) {
    None => return Err(AfterMaxDate)
    Some(target) =>
      if target.date() > self.rules.max_date {
        return Err(AfterMaxDate)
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
    payload: clone_val(self.clone_action, prepared.committed_payload),
    after_minute_events,
  }
  let mut w = shadow_world
  let logs : Array[TriggeredEventLog] = []
  let cur_ev_min : Ref[Int64] = Ref(0L)
  let has_cur_ev_min : Ref[Bool] = Ref(false)
  let cur_min_events : Ref[Int32] = Ref(0)
  let mut action_summary = ""
  let from_min = from_time.to_epoch_minutes()
  let comp_min = completed_at.to_epoch_minutes()
  match self.rules.policy.action_completion {
    ApplyAtStart => {
      let act_out = (self.rules.apply_action)(
        w,
        clone_action_record(self.clone_action, record),
      )
      w = act_out.world
      action_summary = act_out.summary
      if comp_min > from_min {
        w = match
          run_forward_window_in_place(
            self.rules,
            self.static_index,
            self.clone_event,
            self.max_events_per_minute,
            cur_ev_min,
            has_cur_ev_min,
            cur_min_events,
            w,
            tracker,
            logs,
            from_min + 1L,
            comp_min,
          ) {
          Err(e) => return Err(e)
          Ok(nw) => nw
        }
      }
    }
    ApplyAtCompletion =>
      match self.rules.policy.same_minute_order {
        AutoEventsFirst => {
          if comp_min > from_min {
            w = match
              run_forward_window_in_place(
                self.rules,
                self.static_index,
                self.clone_event,
                self.max_events_per_minute,
                cur_ev_min,
                has_cur_ev_min,
                cur_min_events,
                w,
                tracker,
                logs,
                from_min + 1L,
                comp_min,
              ) {
              Err(e) => return Err(e)
              Ok(nw) => nw
            }
            // Re-validate preconditions and canonical payload idempotency at completion time
            // so live `act()` and `load()` enforce identical rules.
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
          action_summary = act_out.summary
        }
        ActionsFirst => {
          if comp_min > from_min {
            let before_end_min = comp_min - 1L
            if before_end_min > from_min {
              w = match
                run_forward_window_in_place(
                  self.rules,
                  self.static_index,
                  self.clone_event,
                  self.max_events_per_minute,
                  cur_ev_min,
                  has_cur_ev_min,
                  cur_min_events,
                  w,
                  tracker,
                  logs,
                  from_min + 1L,
                  before_end_min,
                ) {
                Err(e) => return Err(e)
                Ok(nw) => nw
              }
            }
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
          action_summary = act_out.summary
          if comp_min > from_min {
            w = match
              run_forward_window_in_place(
                self.rules,
                self.static_index,
                self.clone_event,
                self.max_events_per_minute,
                cur_ev_min,
                has_cur_ev_min,
                cur_min_events,
                w,
                tracker,
                logs,
                comp_min,
                comp_min,
              ) {
              Err(e) => return Err(e)
              Ok(nw) => nw
            }
          }
        }
      }
  }
  // Verify the final candidate world introduces no duplicate dynamic IDs or static/dynamic
  // collisions BEFORE committing (guarantees 100% parity between Frontier and replay).
  match
    check_dynamic_event_conflicts(
      self.static_index,
      (self.rules.scheduled_events)(w),
    ) {
    Err(e) => return Err(e)
    Ok(_) => ()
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
        self.last_report = Some(
          clone_step_report_with(report, self.clone_action, self.clone_memory),
        )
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
    self.last_report = Some(
      clone_step_report_with(report, self.clone_action, self.clone_memory),
    )
    return Ok(report)
  }
  if self.jumps_used >= max_i32 || self.history_epoch >= max_i32 {
    return Err(NoJumpsRemaining)
  }
  match self.rules.max_jumps {
    Some(limit) => if self.jumps_used >= limit { return Err(NoJumpsRemaining) }
    None => ()
  }
  // Dry-run candidate world on an isolated copy (from Frontier/Checkpoint when accelerated,
  // or full replay otherwise). Never mutates self, telemetry, or checkpoints before `can_arrive` passes.
  if target_time > from_time {
    let (cand_world, cand_tracker, logs, cache_kind) = match self.accel {
      Some(cache) =>
        if frontier_matches_current(self, cache) {
          let start_w = (cache.options.clone_world_deep)(cache.frontier.world)
          let tracker = FiredTracker::overlay(cache.frontier.fired_set)
          let delta_logs : Array[TriggeredEventLog] = []
          let cur_ev_min : Ref[Int64] = Ref(0L)
          let has_cur_ev_min : Ref[Bool] = Ref(false)
          let cur_min_events : Ref[Int32] = Ref(0)
          let next_w = match
            run_forward_window_in_place(
              self.rules,
              self.static_index,
              self.clone_event,
              self.max_events_per_minute,
              cur_ev_min,
              has_cur_ev_min,
              cur_min_events,
              start_w,
              tracker,
              delta_logs,
              cache.frontier.watermark_min,
              target_time.to_epoch_minutes(),
            ) {
            Err(e) => return Err(e)
            Ok(nw) => nw
          }
          (next_w, tracker, delta_logs, HitFrontier)
        } else {
          let (cw, cf, cfs, all_logs, _) = match
            replay_world_to_internal(
              self.rules,
              self.static_index,
              self.clone_action,
              self.clone_event,
              self.max_events_per_minute,
              self.active_actions,
              target_time,
            ) {
            Err(e) => return Err(e)
            Ok(res) => res
          }
          let prev_fired_set = fired_map_from_array(self.fired_event_ids)
          let delta_logs : Array[TriggeredEventLog] = []
          for i = 0; i < all_logs.length(); i = i + 1 {
            let ev = all_logs[i]
            if !prev_fired_set.contains(ev.id) {
              delta_logs.push(ev)
            }
          }
          (cw, FiredTracker::owned(cf, cfs), delta_logs, RanFullReplay)
        }
      None => {
        let (cw, cf, cfs, all_logs, _) = match
          replay_world_to_internal(
            self.rules,
            self.static_index,
            self.clone_action,
            self.clone_event,
            self.max_events_per_minute,
            self.active_actions,
            target_time,
          ) {
          Err(e) => return Err(e)
          Ok(res) => res
        }
        let prev_fired_set = fired_map_from_array(self.fired_event_ids)
        let delta_logs : Array[TriggeredEventLog] = []
        for i = 0; i < all_logs.length(); i = i + 1 {
          let ev = all_logs[i]
          if !prev_fired_set.contains(ev.id) {
            delta_logs.push(ev)
          }
        }
        (cw, FiredTracker::owned(cf, cfs), delta_logs, NoCache)
      }
    }
    match
      (self.rules.can_arrive)(
        clone_for_readonly_callback(self, cand_world),
        target_time,
      ) {
      Err(reason) => return Err(ArrivalBlocked(reason))
      Ok(_) => ()
    }
    // Commit atomically (carry_seconds strictly resets to 0 per v0.1.0 semantics).
    record_cache_step(self, cache_kind)
    self.carry_seconds = 0
    self.jumps_used = self.jumps_used + 1
    commit_step_world_and_frontier(
      self, cand_world, cand_tracker, target_time, false,
    )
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
    self.last_report = Some(
      clone_step_report_with(report, self.clone_action, self.clone_memory),
    )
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
    let (cand_world, cand_fired, cand_fired_set, cache_kind) = match
      self.accel {
      Some(cache) =>
        match find_best_checkpoint(cache.checkpoints, kept, target_min) {
          Some(cp) => {
            let start_w = (cache.options.clone_world_deep)(cp.world)
            match
              replay_world_from_state(
                self.rules,
                self.static_index,
                self.clone_action,
                self.clone_event,
                self.max_events_per_minute,
                start_w,
                cp.fired_event_ids,
                cp.watermark_min,
                kept,
                cp.prefix_len,
                target_time,
              ) {
              Err(e) => return Err(e)
              Ok((cw, cf, cfs, _, _)) => (cw, cf, cfs, HitCheckpoint)
            }
          }
          None =>
            match
              replay_world_to_internal(
                self.rules,
                self.static_index,
                self.clone_action,
                self.clone_event,
                self.max_events_per_minute,
                kept,
                target_time,
              ) {
              Err(e) => return Err(e)
              Ok((cw, cf, cfs, _, _)) => (cw, cf, cfs, RanFullReplay)
            }
        }
      None =>
        match
          replay_world_to_internal(
            self.rules,
            self.static_index,
            self.clone_action,
            self.clone_event,
            self.max_events_per_minute,
            kept,
            target_time,
          ) {
          Err(e) => return Err(e)
          Ok((cw, cf, cfs, _, _)) => (cw, cf, cfs, NoCache)
        }
    }
    match
      (self.rules.can_arrive)(
        clone_for_readonly_callback(self, cand_world),
        target_time,
      ) {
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
    // - deferred cache telemetry incremented ONLY on commit
    // - memories preserved intact, jumps_used increments once, carry_seconds resets to 0
    // - history_epoch increments so actions_since callers know to resync
    // - invalidated checkpoints pruned ONLY NOW (never before transaction commits)
    record_cache_step(self, cache_kind)
    self.active_actions = kept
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
    commit_step_world_and_frontier(
      self,
      cand_world,
      FiredTracker::owned(cand_fired, cand_fired_set),
      target_time,
      false,
    )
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
    self.last_report = Some(
      clone_step_report_with(report, self.clone_action, self.clone_memory),
    )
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

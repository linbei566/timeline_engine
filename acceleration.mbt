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
      // Run estimator on a throwaway deep clone so even a stateful/mutating callback
      // can NEVER corrupt the frozen Checkpoint world stored in cache.
      let probe_world = (options.clone_world_deep)(world)
      let u = f(probe_world)
      // Fail-closed: treat invalid negative estimates conservatively as 1 unit
      // so `memory_budget=Some(0L)` never fails open.
      if u < 0L {
        1L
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
/// Work grows monotonically on an active branch, even across event-only steps.
/// Widen both counts before adding them: either can approach the Int32 limit.
fn[W] checkpoint_position(
  cp : FrozenCheckpoint[W],
  include_events : Bool,
) -> Int64 {
  if include_events {
    cp.prefix_len.to_int64() + cp.fired_count.to_int64()
  } else {
    cp.prefix_len.to_int64()
  }
}

///|
/// Turning off the work limit changes future cadence only. Older snapshots
/// can still share an action prefix with the origin or the preceding one.
/// Pure fixed-interval histories always have strictly increasing prefixes.
fn[W] has_event_only_span(cps : Array[FrozenCheckpoint[W]]) -> Bool {
  let mut previous = 0
  for cp in cps {
    if cp.prefix_len == previous {
      return true
    }
    previous = cp.prefix_len
  }
  false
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
      let include_events = cache.checkpoint_work_limit is Some(_) ||
        has_event_only_span(cache.checkpoints)
      let mut drop_idx = 0
      let mut best_span = checkpoint_position(
        cache.checkpoints[1],
        include_events,
      )
      for i = 1; i < older_end; i = i + 1 {
        let span = checkpoint_position(cache.checkpoints[i + 1], include_events) -
          checkpoint_position(cache.checkpoints[i - 1], include_events)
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
fn[W] frontier_work(f : FrontierState[W]) -> Int64 {
  f.prefix_len.to_int64() + f.fired_event_ids.length().to_int64()
}

///|
fn[W] checkpoint_work_due(cache : AccelCache[W]) -> Bool {
  match cache.checkpoint_work_limit {
    None => false
    Some(limit) =>
      frontier_work(cache.frontier) - cache.checkpoint_work_base >=
      limit.to_int64()
  }
}

///|
/// Freeze one settled boundary. Reset even on a budget miss, so an oversized
/// world won't cause an estimate or clone on every subsequent idle step.
fn[W] freeze_frontier(cache : AccelCache[W]) -> Unit {
  let f = cache.frontier
  let options = cache.options
  cache.actions_since_checkpoint = 0
  cache.checkpoint_work_base = frontier_work(f)
  let estimated_units = estimate_units_for(options, f.world)
  if options.memory_budget is Some(budget) &&
    estimated_units > max_i64(budget, 0L) {
    // Reject before either count or budget eviction can displace older ones.
    return
  }
  cache.checkpoints.push({
    prefix_len: f.prefix_len,
    last_action_seq: f.last_action_seq,
    settled_through_min: f.settled_through_min,
    watermark_min: f.watermark_min,
    world: (options.clone_world_deep)(f.world),
    fired_count: f.fired_event_ids.length(),
    estimated_units,
  })
  evict_checkpoints_if_needed(cache)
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
fn[W, A, E, M, O] record_cache_step(
  self : TimelineEngine[W, A, E, M, O],
  kind : CacheStepKind,
) -> Unit {
  match self.accel {
    None => ()
    Some(cache) =>
      match kind {
        NoCache => ()
        HitFrontier => cache.frontier_hits = cache.frontier_hits + 1
        HitCheckpoint => cache.checkpoint_hits = cache.checkpoint_hits + 1
        RanFullReplay => cache.full_replays = cache.full_replays + 1
      }
  }
}

///|
fn[W, A, E, M, O] clone_for_readonly_callback(
  self : TimelineEngine[W, A, E, M, O],
  w : W,
) -> W {
  match self.accel {
    Some(cache) => (cache.options.clone_world_deep)(w)
    None => w
  }
}

///|
/// Pure world-only snapshot helper (never clones `fired_event_ids`) with deferred cache telemetry.
/// Callers such as `observe()` commit the returned `CacheStepKind` via `record_cache_step` ONLY
/// upon success so failed observations never drift `acceleration_stats()`.
fn[W, A, E, M, O] snapshot_world_only_deferred(
  self : TimelineEngine[W, A, E, M, O],
) -> (W, CacheStepKind) {
  match self.accel {
    Some(cache) =>
      if frontier_matches_current(self, cache) {
        ((cache.options.clone_world_deep)(cache.frontier.world), HitFrontier)
      } else {
        match
          replay_world_to_internal(
            self.rules,
            self.static_index,
            self.clone_action,
            self.clone_event,
            self.max_events_per_minute,
            self.active_actions,
            self.current_time,
          ) {
          Ok((w, _, _, _)) => (w, RanFullReplay)
          Err(_) =>
            ((cache.options.clone_world_deep)(self.world), RanFullReplay)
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
          self.active_actions,
          self.current_time,
        ) {
        Ok((w, _, _, _)) => (w, NoCache)
        Err(_) => {
          self.world_trusted_for_frontier = false
          (self.world, NoCache)
        }
      }
  }
}

///|
fn[W, A, E, M, O] snapshot_world_only(
  self : TimelineEngine[W, A, E, M, O],
) -> W {
  let (w, kind) = snapshot_world_only_deferred(self)
  record_cache_step(self, kind)
  w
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
        match
          replay_world_to_internal(
            self.rules,
            self.static_index,
            self.clone_action,
            self.clone_event,
            self.max_events_per_minute,
            self.active_actions,
            self.current_time,
          ) {
          Ok((w, fired, _, _)) => (w, fired)
          Err(_) =>
            (
              (cache.options.clone_world_deep)(self.world),
              clone_strings(self.fired_event_ids),
            )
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
          self.active_actions,
          self.current_time,
        ) {
        Ok((w, fired, _, _)) => (w, fired)
        Err(_) => {
          self.world_trusted_for_frontier = false
          (self.world, clone_strings(self.fired_event_ids))
        }
      }
  }
}

///|
/// Prepare an isolated shadow world and O(1) copy-free `FiredTracker` for a mutating
/// transaction WITHOUT mutating acceleration telemetry counters or `fired_event_ids`
/// before commit. Callers commit the returned `CacheStepKind` and `FiredTracker` ONLY
/// when the transaction succeeds.
fn[W, A, E, M, O] scratch_current_for_mutation(
  self : TimelineEngine[W, A, E, M, O],
) -> Result[(W, FiredTracker, Int64, CacheStepKind), EngineError] {
  if self.accel is Some(cache) && frontier_matches_current(self, cache) {
    return Ok(
      (
        (cache.options.clone_world_deep)(cache.frontier.world),
        FiredTracker::overlay(
          cache.frontier.fired_set,
          cache.frontier.fired_event_ids.length(),
        ),
        cache.frontier.watermark_min,
        HitFrontier,
      ),
    )
  }
  match
    replay_world_to_internal(
      self.rules,
      self.static_index,
      self.clone_action,
      self.clone_event,
      self.max_events_per_minute,
      self.active_actions,
      self.current_time,
    ) {
    Err(e) => Err(e)
    Ok((w, fired, fired_set, fin_wm)) =>
      Ok(
        (
          w,
          FiredTracker::owned(fired, fired_set),
          fin_wm,
          if self.accel is Some(_) {
            RanFullReplay
          } else {
            NoCache
          },
        ),
      )
  }
}

///|
/// Commit a verified transaction's world and fired-event tracker into both `self` and
/// `cache.frontier`. When `tracker.overlay == true`, only the O(K) newly fired IDs are
/// appended during forward play. A verified checkpoint rewind updates the
/// positional index using whichever side of the cut is smaller.
fn[W, A, E, M, O] commit_step_world_and_frontier(
  self : TimelineEngine[W, A, E, M, O],
  committed_world : W,
  tracker : FiredTracker,
  settled_time : GameTime,
  action_added : Bool,
) -> Unit {
  let settled_min = settled_time.to_epoch_minutes()
  let next_wm = settled_min + 1L
  self.world = committed_world
  self.current_time = settled_time
  self.world_watermark_min = next_wm
  self.world_trusted_for_frontier = true
  match self.accel {
    None => {
      self.fired_event_ids = tracker.added_ids
      self.shared_fired = false
    }
    Some(cache) => {
      let prefix_len = self.active_actions.length()
      let last_seq = last_seq_of(self.active_actions)
      if tracker.overlay &&
        tracker.prefix_len < cache.frontier.fired_event_ids.length() {
        // Rewind already verified the entire retained prefix. Rebuild from
        // it on deep cuts to avoid deleting most of a once-large hash table.
        let count = tracker.prefix_len + tracker.added_ids.length()
        let ids = cache.frontier.fired_event_ids
        if count == ids.length() {
          // Replaying from an earlier checkpoint landed on the same event
          // prefix. Even a shared index can stay untouched.
        } else if self.shared_fired || count < ids.length() - count {
          self.shared_fired = false
          let kept = ids[:count].to_owned()
          cache.frontier.fired_set = fired_map_from_array(kept)
          cache.frontier.fired_event_ids = kept
        } else {
          for i = count; i < ids.length(); i = i + 1 {
            cache.frontier.fired_set.remove(ids[i])
          }
          ids.truncate(count)
        }
        self.fired_event_ids = cache.frontier.fired_event_ids
      } else if tracker.overlay {
        if self.shared_fired && !tracker.added_ids.is_empty() {
          cache.frontier.fired_event_ids = detach_for_append(
            cache.frontier.fired_event_ids,
            tracker.added_ids.length(),
          )
          cache.frontier.fired_set = cache.frontier.fired_set.copy()
          self.shared_fired = false
        }
        for i = 0; i < tracker.added_ids.length(); i = i + 1 {
          let id = tracker.added_ids[i]
          cache.frontier.fired_event_ids.push(id)
          cache.frontier.fired_set[id] = cache.frontier.fired_event_ids.length() -
            1
        }
        self.fired_event_ids = cache.frontier.fired_event_ids
      } else {
        self.shared_fired = false
        cache.frontier.fired_event_ids = tracker.added_ids
        cache.frontier.fired_set = tracker.base_set
        self.fired_event_ids = tracker.added_ids
      }
      cache.frontier.valid = true
      cache.frontier.prefix_len = prefix_len
      cache.frontier.last_action_seq = last_seq
      cache.frontier.settled_through_min = settled_min
      cache.frontier.watermark_min = next_wm
      cache.frontier.world = committed_world
      if action_added {
        cache.actions_since_checkpoint = cache.actions_since_checkpoint + 1
      }
      let interval = cache.options.checkpoint_interval
      if cache.options.max_checkpoints > 0 &&
        (
          (
            action_added &&
            interval > 0 &&
            cache.actions_since_checkpoint >= interval
          ) ||
          checkpoint_work_due(cache)
        ) {
        freeze_frontier(cache)
      }
    }
  }
}

///|
fn[W, A] checkpoint_matches_prefix(
  cp : FrozenCheckpoint[W],
  kept : ArrayView[ActionRecord[A]],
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
  kept : ArrayView[ActionRecord[A]],
  target_min : Int64,
) -> FrozenCheckpoint[W]? {
  // Creation only appends, eviction preserves order and rewind drops a suffix.
  // The newest compatible checkpoint therefore has the longest action prefix.
  for i = cps.length() - 1; i >= 0; i = i - 1 {
    let cp = cps[i]
    if checkpoint_matches_prefix(cp, kept, target_min) {
      return Some(cp)
    }
  }
  None
}

///|
/// Enable runtime-only Incremental Frontier + Bounded Checkpoints using a caller-supplied
/// deep-clone function.
/// Because all `TimelineEngine` fields are private in v0.3.0, a trusted post-start/post-load
/// or post-commit exclusive world is adopted directly via `clone_world_deep` (Direction E2),
/// eliminating the redundant full replay that v0.2 performed after `load()`.
pub fn[W, A, E, M, O] TimelineEngine::enable_acceleration(
  self : TimelineEngine[W, A, E, M, O],
  options : AccelerationOptions[W],
) -> Unit {
  let settled_min = self.current_time.to_epoch_minutes()
  self.shared_fired = false
  let (clean_world, clean_fired, clean_fired_set, next_wm, frontier_ok) = if self.world_trusted_for_frontier {
    let adopted_world = (options.clone_world_deep)(self.world)
    let adopted_fired = clone_strings(self.fired_event_ids)
    self.world = adopted_world
    self.fired_event_ids = adopted_fired
    (
      adopted_world,
      adopted_fired,
      fired_map_from_array(adopted_fired),
      max_i64(self.world_watermark_min, settled_min + 1L),
      true,
    )
  } else {
    match
      replay_world_to_internal(
        self.rules,
        self.static_index,
        self.clone_action,
        self.clone_event,
        self.max_events_per_minute,
        self.active_actions,
        self.current_time,
      ) {
      Ok((rw, rf, rfs, fin_wm)) => {
        self.world = rw
        self.fired_event_ids = rf
        let wm = max_i64(fin_wm, settled_min + 1L)
        self.world_watermark_min = wm
        self.world_trusted_for_frontier = true
        (rw, rf, rfs, wm, true)
      }
      Err(_) => {
        // Never mark an untrusted fallback world as a valid Frontier or Checkpoint
        // when deterministic replay failed.
        let fallback_world = (options.clone_world_deep)(self.world)
        let fallback_fired = clone_strings(self.fired_event_ids)
        (
          fallback_world,
          fallback_fired,
          fired_map_from_array(fallback_fired),
          max_i64(self.world_watermark_min, settled_min + 1L),
          false,
        )
      }
    }
  }
  let cache = new_accel_cache(
    self, options, clean_world, clean_fired, clean_fired_set, next_wm, frontier_ok,
  )
  // Explicit activation can seed a trusted post-load checkpoint. A fork
  // only needs its private frontier until new work reaches the threshold.
  if frontier_ok &&
    cache.frontier.prefix_len > 0 &&
    options.checkpoint_interval > 0 &&
    options.max_checkpoints > 0 {
    freeze_frontier(cache)
  }
  self.accel = Some(cache)
}

///|
/// Adopt a prepared frontier without probing or freezing it.
fn[W, A, E, M, O] new_accel_cache(
  self : TimelineEngine[W, A, E, M, O],
  options : AccelerationOptions[W],
  clean_world : W,
  clean_fired : Array[String],
  clean_fired_set : Map[String, Int32],
  next_wm : Int64,
  frontier_ok : Bool,
) -> AccelCache[W] {
  let settled_min = self.current_time.to_epoch_minutes()
  let prefix_len = self.active_actions.length()
  let last_seq = last_seq_of(self.active_actions)
  let frontier : FrontierState[W] = {
    valid: frontier_ok,
    prefix_len,
    last_action_seq: last_seq,
    settled_through_min: settled_min,
    watermark_min: next_wm,
    world: clean_world,
    fired_event_ids: clean_fired,
    fired_set: clean_fired_set,
  }
  {
    options,
    frontier,
    checkpoints: [],
    actions_since_checkpoint: 0,
    checkpoint_work_limit: None,
    checkpoint_work_base: 0L,
    frontier_hits: 0,
    checkpoint_hits: 0,
    full_replays: 0,
  }
}

///|
/// Opt into checkpoints every `limit` committed actions plus fired events.
/// A positive limit supplements checkpoint_interval, including when that
/// interval is zero. Only settled boundaries are eligible, at most once per
/// successful step. An already-due loaded frontier can be frozen immediately.
/// None or a nonpositive limit restores action-only cadence without clearing
/// existing checkpoints. Call after enable_acceleration. No effect otherwise.
pub fn[W, A, E, M, O] TimelineEngine::set_checkpoint_work_limit(
  self : TimelineEngine[W, A, E, M, O],
  limit : Int32?,
) -> Unit {
  if self.accel is Some(cache) {
    cache.checkpoint_work_limit = if limit is Some(n) && n > 0 {
      Some(n)
    } else {
      None
    }
    if cache.options.max_checkpoints > 0 &&
      checkpoint_work_due(cache) &&
      frontier_matches_current(self, cache) {
      freeze_frontier(cache)
    }
  }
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
      cache.checkpoint_work_base = frontier_work(cache.frontier)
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

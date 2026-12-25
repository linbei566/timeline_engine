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
          Ok((w, fired, _, _, _)) => (w, fired)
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
        Ok((w, fired, _, _, _)) => (w, fired)
        Err(_) => {
          self.world_trusted_for_frontier = false
          (self.world, clone_strings(self.fired_event_ids))
        }
      }
  }
}

///|
/// Prepare an isolated shadow world for a mutating transaction WITHOUT mutating
/// acceleration telemetry counters before commit. Callers commit the returned
/// `CacheStepKind` via `record_cache_step` ONLY when the transaction succeeds.
fn[W, A, E, M, O] scratch_current_for_mutation(
  self : TimelineEngine[W, A, E, M, O],
) -> Result[
  (W, Array[String], Map[String, Bool], Int64, CacheStepKind),
  EngineError,
] {
  let default_wm = self.current_time.to_epoch_minutes() + 1L
  match self.accel {
    Some(cache) =>
      if frontier_matches_current(self, cache) {
        let fired = clone_strings(cache.frontier.fired_event_ids)
        Ok(
          (
            (cache.options.clone_world_deep)(cache.frontier.world),
            fired,
            fired_map_from_array(cache.frontier.fired_event_ids),
            cache.frontier.watermark_min,
            HitFrontier,
          ),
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
          Err(e) => Err(e)
          Ok((w, fired, fired_set, _, fin_wm)) =>
            Ok(
              (w, fired, fired_set, max_i64(fin_wm, default_wm), RanFullReplay),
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
        Err(e) => Err(e)
        Ok((w, fired, fired_set, _, fin_wm)) =>
          Ok((w, fired, fired_set, max_i64(fin_wm, default_wm), NoCache))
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
/// deep-clone function.
/// Because all `TimelineEngine` fields are private in v0.3.0, a trusted post-start/post-load
/// or post-commit exclusive world is adopted directly via `clone_world_deep` (Direction E2),
/// eliminating the redundant full replay that v0.2 performed after `load()`.
pub fn[W, A, E, M, O] TimelineEngine::enable_acceleration(
  self : TimelineEngine[W, A, E, M, O],
  options : AccelerationOptions[W],
) -> Unit {
  let settled_min = self.current_time.to_epoch_minutes()
  let (clean_world, clean_fired, next_wm, frontier_ok) = if self.world_trusted_for_frontier {
    let adopted_world = (options.clone_world_deep)(self.world)
    self.world = adopted_world
    (
      adopted_world,
      clone_strings(self.fired_event_ids),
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
      Ok((rw, rf, _, _, fin_wm)) => {
        self.world = rw
        self.fired_event_ids = clone_strings(rf)
        let wm = max_i64(fin_wm, settled_min + 1L)
        self.world_watermark_min = wm
        self.world_trusted_for_frontier = true
        (rw, rf, wm, true)
      }
      Err(_) => {
        // Never mark an untrusted fallback world as a valid Frontier or Checkpoint
        // when deterministic replay failed.
        let fallback_world = (options.clone_world_deep)(self.world)
        (
          fallback_world,
          clone_strings(self.fired_event_ids),
          max_i64(self.world_watermark_min, settled_min + 1L),
          false,
        )
      }
    }
  }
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
  if frontier_ok &&
    prefix_len > 0 &&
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

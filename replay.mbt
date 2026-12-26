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
fn fired_map_from_array(arr : Array[String]) -> Map[String, Bool] {
  let m : Map[String, Bool] = Map([])
  for i = 0; i < arr.length(); i = i + 1 {
    m[arr[i]] = true
  }
  m
}

///|
fn FiredTracker::overlay(base_set : Map[String, Bool]) -> FiredTracker {
  { base_set, delta_set: Map([]), added_ids: [], overlay: true, }
}

///|
fn FiredTracker::owned(
  base_ids : Array[String],
  base_set : Map[String, Bool],
) -> FiredTracker {
  { base_set, delta_set: Map([]), added_ids: base_ids, overlay: false, }
}

///|
fn FiredTracker::contains(self : FiredTracker, id : String) -> Bool {
  self.base_set.contains(id) || (self.overlay && self.delta_set.contains(id))
}

///|
fn FiredTracker::record(self : FiredTracker, id : String) -> Unit {
  if self.overlay {
    self.delta_set[id] = true
    self.added_ids.push(id)
  } else {
    self.base_set[id] = true
    self.added_ids.push(id)
  }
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
fn[T] clone_val(cloner : ((T) -> T)?, v : T) -> T {
  match cloner {
    None => v
    Some(f) => f(v)
  }
}

///|
fn[A] clone_action_record(
  cloner : ((A) -> A)?,
  rec : ActionRecord[A],
) -> ActionRecord[A] {
  match cloner {
    None => rec
    Some(f) => { ..rec, payload: f(rec.payload), }
  }
}

///|
fn[A] clone_action_records(
  cloner : ((A) -> A)?,
  arr : Array[ActionRecord[A]],
) -> Array[ActionRecord[A]] {
  let out : Array[ActionRecord[A]] = []
  for i = 0; i < arr.length(); i = i + 1 {
    out.push(clone_action_record(cloner, arr[i]))
  }
  out
}

///|
fn[M] clone_memories_with(cloner : ((M) -> M)?, arr : Array[M]) -> Array[M] {
  let out : Array[M] = []
  for i = 0; i < arr.length(); i = i + 1 {
    out.push(clone_val(cloner, arr[i]))
  }
  out
}

///|
fn[E] clone_scheduled_event(
  cloner : ((E) -> E)?,
  ev : ScheduledEvent[E],
) -> ScheduledEvent[E] {
  match cloner {
    None => ev
    Some(f) => { ..ev, payload: f(ev.payload), }
  }
}

///|
fn[T : Eq] append_unique_with(
  dst : Array[T],
  items : Array[T],
  cloner : ((T) -> T)?,
  memory_key : ((T) -> String)?,
  memory_buckets : Map[String, Array[T]]?,
) -> Array[T] {
  let added : Array[T] = []
  match (memory_key, memory_buckets) {
    (Some(kf), Some(buckets)) =>
      for i = 0; i < items.length(); i = i + 1 {
        let item = items[i]
        let key = kf(item)
        let mut exists = false
        match buckets.get(key) {
          None => ()
          Some(bucket) =>
            for j = 0; j < bucket.length(); j = j + 1 {
              if bucket[j] == item {
                exists = true
                break
              }
            }
        }
        if !exists {
          // Store and return independent clones so mutating returned `added_memories`
          // never aliases `self.memories` or `self.memory_buckets` when `clone_memory` is supplied.
          let stored = clone_val(cloner, item)
          dst.push(stored)
          match buckets.get(key) {
            None => buckets[key] = [stored]
            Some(bucket) => bucket.push(stored)
          }
          added.push(clone_val(cloner, item))
        }
      }
    _ =>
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
          // Store and return independent clones so mutating returned `added_memories`
          // never aliases `self.memories` when `clone_memory` is supplied.
          dst.push(clone_val(cloner, item))
          added.push(clone_val(cloner, item))
        }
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
/// Unified 2-way event selector merging the immutable `StaticEventIndex` (`O(log E + K)`)
/// with freshly queried dynamic events from `rules.scheduled_events(world)`.
/// Rejects any dynamic event whose ID collides with the static index instead of silently
/// letting either source shadow the other.
fn[E] pick_next_event_unified(
  static_index : StaticEventIndex[E],
  static_cursor : Ref[Int32],
  dynamic_events : Array[ScheduledEvent[E]],
  origin_min : Int64,
  min_inclusive : Int64,
  max_inclusive : Int64,
  fired : FiredTracker,
) -> Result[ScheduledEvent[E]?, EngineError] {
  let has_static = !static_index.entries.is_empty()
  // Always detect static/dynamic collisions AND duplicate dynamic IDs across all emitted
  // dynamic events first (zero-allocation fast path when dynamic_events.length() <= 2).
  let n_dyn = dynamic_events.length()
  let dyn_seen : Map[String, Bool]? = if n_dyn > 2 {
    Some(Map([]))
  } else {
    None
  }
  let mut best_dyn : ScheduledEvent[E]? = None
  let mut best_dyn_min = 0L
  let window_open = max_inclusive >= min_inclusive
  for i = 0; i < n_dyn; i = i + 1 {
    let ev = dynamic_events[i]
    if has_static && static_index.id_set.contains(ev.id) {
      return Err(
        EventIdConflict(
          "dynamic event id '" + ev.id + "' collides with static event index",
        ),
      )
    }
    match dyn_seen {
      Some(seen) => {
        if seen.contains(ev.id) {
          return Err(EventIdConflict("duplicate dynamic event id: " + ev.id))
        }
        seen[ev.id] = true
      }
      None =>
        if n_dyn == 2 && i == 1 && dynamic_events[0].id == ev.id {
          return Err(EventIdConflict("duplicate dynamic event id: " + ev.id))
        }
    }
    if !window_open || fired.contains(ev.id) || !ev.at.is_valid() {
      continue
    }
    let ev_min = ev.at.to_epoch_minutes()
    if ev_min > origin_min && ev_min >= min_inclusive && ev_min <= max_inclusive {
      match best_dyn {
        None => {
          best_dyn = Some(ev)
          best_dyn_min = ev_min
        }
        Some(cur_best) =>
          if ev_min < best_dyn_min ||
            (ev_min == best_dyn_min && ev.id < cur_best.id) {
            best_dyn = Some(ev)
            best_dyn_min = ev_min
          }
      }
    }
  }
  if !window_open {
    return Ok(None)
  }
  let best_static = peek_next_static_event(
    static_index, static_cursor, min_inclusive, max_inclusive, fired,
  )
  match (best_static, best_dyn) {
    (None, None) => Ok(None)
    (Some(s), None) => Ok(Some(s))
    (None, Some(d)) => Ok(Some(d))
    (Some(s), Some(d)) => {
      let s_min = s.at.to_epoch_minutes()
      if s_min < best_dyn_min || (s_min == best_dyn_min && s.id < d.id) {
        Ok(Some(s))
      } else {
        Ok(Some(d))
      }
    }
  }
}

///|
fn validate_max_events_per_minute(limit : Int32?) -> Result[Unit, EngineError] {
  match limit {
    Some(n) =>
      if n < 0 {
        Err(
          RecurrenceBudgetExceeded(
            "max_events_per_minute budget must not be negative",
          ),
        )
      } else {
        Ok(())
      }
    None => Ok(())
  }
}

///|
/// Enforce a compositional per-game-minute runtime event cap so accelerated Frontier,
/// Checkpoint replay, uncached full replay, and `load()` always agree identically.
fn check_and_bump_minute_events(
  limit : Int32?,
  cur_min : Ref[Int64],
  has_cur_min : Ref[Bool],
  cur_count : Ref[Int32],
  ev_min : Int64,
) -> Result[Unit, EngineError] {
  match limit {
    None => Ok(())
    Some(cap) => {
      if !has_cur_min.val || cur_min.val != ev_min {
        has_cur_min.val = true
        cur_min.val = ev_min
        cur_count.val = 0
      }
      if cur_count.val >= cap {
        Err(
          RecurrenceBudgetExceeded(
            "runtime event execution exceeded max_events_per_minute budget (" +
            cap.to_string() +
            ")",
          ),
        )
      } else {
        cur_count.val = cur_count.val + 1
        Ok(())
      }
    }
  }
}

///|
/// Monotonic forward simulation over `[min_inclusive, max_inclusive]` (Int64 epoch minutes),
/// mutating caller-owned shadow `fired` tracker and `logs` buffers in place.
/// Re-queries dynamic events after EVERY applied event (never batching static + dynamic into
/// a stale queue) so an earlier event can cancel or introduce later same-minute dynamic events.
fn[W, A, E, M, O] run_forward_window_in_place(
  rules : StoryRules[W, A, E, M, O],
  static_index : StaticEventIndex[E],
  clone_event : ((E) -> E)?,
  max_events_per_minute : Int32?,
  cur_ev_min : Ref[Int64],
  has_cur_ev_min : Ref[Bool],
  cur_min_events : Ref[Int32],
  start_world : W,
  fired : FiredTracker,
  logs : Array[TriggeredEventLog],
  min_inclusive : Int64,
  max_inclusive : Int64,
) -> Result[W, EngineError] {
  let mut w = start_world
  if max_inclusive < min_inclusive {
    return Ok(w)
  }
  let origin_min = rules.origin.to_epoch_minutes()
  let mut watermark = min_inclusive
  let static_cursor : Ref[Int32] = Ref(0)
  while true {
    let candidates = (rules.scheduled_events)(w)
    match
      pick_next_event_unified(
        static_index, static_cursor, candidates, origin_min, watermark, max_inclusive,
        fired,
      ) {
      Err(e) => return Err(e)
      Ok(None) => break
      Ok(Some(ev)) => {
        let ev_min = ev.at.to_epoch_minutes()
        match
          check_and_bump_minute_events(
            max_events_per_minute, cur_ev_min, has_cur_ev_min, cur_min_events, ev_min,
          ) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        let outcome = (rules.apply_event)(
          w,
          clone_scheduled_event(clone_event, ev),
        )
        w = outcome.world
        fired.record(ev.id)
        logs.push({ id: ev.id, at: ev.at, summary: outcome.summary, })
        watermark = max_i64(watermark, ev_min)
      }
    }
  }
  Ok(w)
}

///|
/// Deterministic replay from an arbitrary verified prefix state `(start_world, start_fired, start_watermark, start_idx)`
/// up to `target_time`. Returns `(world, fired_ids, fired_set, logs, final_watermark)`.
/// Both full replay from `origin` (`start_idx = 0`) and checkpoint-resumed replay share this exact loop
/// and reconstruct static-index positioning purely from `watermark` + `fired_set`.
fn[W, A, E, M, O] replay_world_from_state(
  rules : StoryRules[W, A, E, M, O],
  static_index : StaticEventIndex[E],
  clone_action : ((A) -> A)?,
  clone_event : ((E) -> E)?,
  max_events_per_minute : Int32?,
  start_world : W,
  start_fired : Array[String],
  start_watermark : Int64,
  kept_actions : Array[ActionRecord[A]],
  start_idx : Int32,
  target_time : GameTime,
) -> Result[
  (W, Array[String], Map[String, Bool], Array[TriggeredEventLog], Int64),
  EngineError,
] {
  let mut w = start_world
  let tracker = FiredTracker::owned(
    clone_strings(start_fired),
    fired_map_from_array(start_fired),
  )
  let logs : Array[TriggeredEventLog] = []
  let origin_min = rules.origin.to_epoch_minutes()
  let target_min = target_time.to_epoch_minutes()
  let mut watermark = start_watermark
  let mut idx = start_idx
  let total_actions = kept_actions.length()
  let static_cursor : Ref[Int32] = Ref(0)
  let cur_ev_min : Ref[Int64] = Ref(0L)
  let has_cur_ev_min : Ref[Bool] = Ref(false)
  let cur_min_events : Ref[Int32] = Ref(0)
  while true {
    let next_ev = match
      pick_next_event_unified(
        static_index,
        static_cursor,
        (rules.scheduled_events)(w),
        origin_min,
        watermark,
        target_min,
        tracker,
      ) {
      Err(e) => return Err(e)
      Ok(ev_opt) => ev_opt
    }
    let has_act = idx < total_actions
    match (next_ev, has_act) {
      (None, false) => break
      (Some(ev), false) => {
        let ev_min = ev.at.to_epoch_minutes()
        match
          check_and_bump_minute_events(
            max_events_per_minute, cur_ev_min, has_cur_ev_min, cur_min_events, ev_min,
          ) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        let outcome = (rules.apply_event)(
          w,
          clone_scheduled_event(clone_event, ev),
        )
        w = outcome.world
        tracker.record(ev.id)
        logs.push({ id: ev.id, at: ev.at, summary: outcome.summary, })
        watermark = max_i64(watermark, ev_min)
      }
      (None, true) => {
        let rec = kept_actions[idx]
        let act_min = rec
          .effective_time(rules.policy.action_completion)
          .to_epoch_minutes()
        let outcome = (rules.apply_action)(
          w,
          clone_action_record(clone_action, rec),
        )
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
          match
            check_and_bump_minute_events(
              max_events_per_minute, cur_ev_min, has_cur_ev_min, cur_min_events,
              ev_min,
            ) {
            Err(e) => return Err(e)
            Ok(_) => ()
          }
          let outcome = (rules.apply_event)(
            w,
            clone_scheduled_event(clone_event, ev),
          )
          w = outcome.world
          tracker.record(ev.id)
          logs.push({ id: ev.id, at: ev.at, summary: outcome.summary, })
          watermark = max_i64(watermark, ev_min)
        } else {
          let outcome = (rules.apply_action)(
            w,
            clone_action_record(clone_action, rec),
          )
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
  Ok((w, tracker.added_ids, tracker.base_set, logs, watermark))
}

///|
/// Pure deterministic full replay from `rules.origin` up to `target_time`,
/// sharing the exact same monotonic Int64 epoch-minute watermark semantics as live execution
/// and honoring each record's `after_minute_events` boundary even at 9999-12-31 23:59.
fn[W, A, E, M, O] replay_world_to_internal(
  rules : StoryRules[W, A, E, M, O],
  static_index : StaticEventIndex[E],
  clone_action : ((A) -> A)?,
  clone_event : ((E) -> E)?,
  max_events_per_minute : Int32?,
  kept_actions : Array[ActionRecord[A]],
  target_time : GameTime,
) -> Result[
  (W, Array[String], Map[String, Bool], Array[TriggeredEventLog], Int64),
  EngineError,
] {
  replay_world_from_state(
    rules,
    static_index,
    clone_action,
    clone_event,
    max_events_per_minute,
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
/// (never reading future memories), returning final watermark for direct Frontier handoff (E2).
fn[W, A : Eq, E, M, O] replay_and_validate_to(
  rules : StoryRules[W, A, E, M, O],
  static_index : StaticEventIndex[E],
  clone_action : ((A) -> A)?,
  clone_event : ((E) -> E)?,
  max_events_per_minute : Int32?,
  kept_actions : Array[ActionRecord[A]],
  target_time : GameTime,
) -> Result[(W, Array[String], Array[TriggeredEventLog], Int64), EngineError] {
  let mut w = (rules.initial_world)()
  match
    check_dynamic_event_conflicts(static_index, (rules.scheduled_events)(w)) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let tracker = FiredTracker::owned([], Map([]))
  let logs : Array[TriggeredEventLog] = []
  let origin_min = rules.origin.to_epoch_minutes()
  let target_min = target_time.to_epoch_minutes()
  let mut watermark = origin_min + 1L
  let cur_ev_min : Ref[Int64] = Ref(0L)
  let has_cur_ev_min : Ref[Bool] = Ref(false)
  let cur_min_events : Ref[Int32] = Ref(0)
  for i = 0; i < kept_actions.length(); i = i + 1 {
    let rec = kept_actions[i]
    let started_min = rec.started_at.to_epoch_minutes()
    let completed_min = rec.completed_at.to_epoch_minutes()
    // Settle all events up to rec.started_at before checking start preconditions.
    w = match
      run_forward_window_in_place(
        rules, static_index, clone_event, max_events_per_minute, cur_ev_min, has_cur_ev_min,
        cur_min_events, w, tracker, logs, watermark, started_min,
      ) {
      Err(e) => return Err(e)
      Ok(nw) => nw
    }
    if started_min >= watermark {
      watermark = max_i64(watermark, started_min + 1L)
    }
    let prepared = match
      (rules.prepare_action)(
        w,
        rec.started_at,
        clone_val(clone_action, rec.payload),
      ) {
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
        let act_out = (rules.apply_action)(
          w,
          clone_action_record(clone_action, rec),
        )
        w = act_out.world
        match
          check_dynamic_event_conflicts(
            static_index,
            (rules.scheduled_events)(w),
          ) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        watermark = max_i64(watermark, started_min + 1L)
      }
      ApplyAtCompletion => {
        if completed_min > started_min {
          let pre_end_min = if rec.after_minute_events {
            completed_min
          } else {
            completed_min - 1L
          }
          w = match
            run_forward_window_in_place(
              rules, static_index, clone_event, max_events_per_minute, cur_ev_min,
              has_cur_ev_min, cur_min_events, w, tracker, logs, watermark, pre_end_min,
            ) {
            Err(e) => return Err(e)
            Ok(nw) => nw
          }
          if pre_end_min >= watermark {
            watermark = max_i64(watermark, pre_end_min + 1L)
          }
          match
            (rules.prepare_action)(
              w,
              rec.completed_at,
              clone_val(clone_action, rec.payload),
            ) {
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
        let act_out = (rules.apply_action)(
          w,
          clone_action_record(clone_action, rec),
        )
        w = act_out.world
        match
          check_dynamic_event_conflicts(
            static_index,
            (rules.scheduled_events)(w),
          ) {
          Err(e) => return Err(e)
          Ok(_) => ()
        }
        if rec.after_minute_events {
          watermark = max_i64(watermark, completed_min + 1L)
        } else {
          watermark = max_i64(watermark, completed_min)
        }
      }
    }
  }
  w = match
    run_forward_window_in_place(
      rules, static_index, clone_event, max_events_per_minute, cur_ev_min, has_cur_ev_min,
      cur_min_events, w, tracker, logs, watermark, target_min,
    ) {
    Err(e) => return Err(e)
    Ok(nw) => nw
  }
  Ok((w, tracker.added_ids, logs, max_i64(watermark, target_min + 1L)))
}

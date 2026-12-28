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
fn fired_map_from_array(arr : Array[String]) -> Map[String, Int32] {
  let m : Map[String, Int32] = Map([])
  for i = 0; i < arr.length(); i = i + 1 {
    m[arr[i]] = i
  }
  m
}

///|
/// A checkpoint borrows just the first `prefix_len` IDs from the current frontier.
/// The map can also contain future IDs. Replaying one must never update that map.
fn FiredTracker::overlay(
  base_set : Map[String, Int32],
  prefix_len : Int32,
) -> FiredTracker {
  { base_set, prefix_len, delta_set: Map([]), added_ids: [], overlay: true, }
}

///|
fn FiredTracker::owned(
  base_ids : Array[String],
  base_set : Map[String, Int32],
) -> FiredTracker {
  {
    base_set,
    prefix_len: 0,
    delta_set: Map([]),
    added_ids: base_ids,
    overlay: false,
  }
}

///|
fn FiredTracker::contains(self : FiredTracker, id : String) -> Bool {
  if !self.overlay || self.prefix_len == self.base_set.length() {
    return self.base_set.contains(id) ||
      (self.overlay && self.delta_set.contains(id))
  }
  match self.base_set.get(id) {
    Some(i) if i < self.prefix_len => true
    _ => self.delta_set.contains(id)
  }
}

///|
fn FiredTracker::record(self : FiredTracker, id : String) -> Unit {
  if self.overlay {
    self.delta_set[id] = true
  } else {
    self.base_set[id] = self.added_ids.length()
  }
  self.added_ids.push(id)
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
) -> Result[(ScheduledEvent[E], Int64)?, EngineError] {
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
  match best_static {
    None =>
      match best_dyn {
        None => Ok(None)
        Some(d) => Ok(Some((d, best_dyn_min)))
      }
    Some(s) => {
      let s_min = static_index.entry_minutes[static_cursor.val]
      if best_dyn is Some(d) &&
        (best_dyn_min < s_min || (best_dyn_min == s_min && d.id < s.id)) {
        return Ok(Some((d, best_dyn_min)))
      }
      // This cursor lives only for this transaction. Advance it when returning
      // a static event so the next lookup need not check that ID again.
      static_cursor.val = static_cursor.val + 1
      Ok(Some((s, s_min)))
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
/// Share one static index cursor and event budget across all windows in a
/// transaction. Only live steps materialize diagnostic logs.
priv struct EventScan {
  origin_min : Int64
  static_cursor : Ref[Int32]
  max_events_per_minute : Int32?
  mut cur_ev_min : Int64
  mut cur_min_events : Int32
  fired : FiredTracker
  logs : Array[TriggeredEventLog]?
}

///|
fn EventScan::new(
  origin_min : Int64,
  max_events_per_minute : Int32?,
  fired : FiredTracker,
  logs~ : Array[TriggeredEventLog]? = None,
) -> EventScan {
  {
    origin_min,
    static_cursor: Ref(0),
    max_events_per_minute,
    cur_ev_min: 0L,
    cur_min_events: 0,
    fired,
    logs,
  }
}

///|
fn[W, A, E, M, O] EventScan::live(
  engine : TimelineEngine[W, A, E, M, O],
  fired : FiredTracker,
  logs : Array[TriggeredEventLog],
) -> EventScan {
  EventScan::new(
    engine.rules.origin.to_epoch_minutes(),
    engine.max_events_per_minute,
    fired,
    logs=Some(logs),
  )
}

///|
/// Carry the per-minute cap across an action boundary, including the Unix epoch.
fn EventScan::check_budget(
  self : EventScan,
  ev_min : Int64,
) -> Result[Unit, EngineError] {
  if self.max_events_per_minute is Some(cap) {
    if self.cur_ev_min != ev_min {
      self.cur_ev_min = ev_min
      self.cur_min_events = 0
    }
    if self.cur_min_events >= cap {
      return Err(
        RecurrenceBudgetExceeded(
          "runtime event execution exceeded max_events_per_minute budget (" +
          cap.to_string() +
          ")",
        ),
      )
    }
    self.cur_min_events = self.cur_min_events + 1
  }
  Ok(())
}

///|
/// Settle an inclusive window, rechecking dynamic events after each world change.
/// Even a closed window validates IDs, so a zero-minute action cannot hide a
/// collision by immediately cancelling it with another action.
fn[W, A, E, M, O] EventScan::settle(
  self : EventScan,
  rules : StoryRules[W, A, E, M, O],
  static_index : StaticEventIndex[E],
  clone_event : ((E) -> E)?,
  start_world : W,
  min_inclusive : Int64,
  max_inclusive : Int64,
) -> Result[W, EngineError] {
  let mut w = start_world
  let mut watermark = min_inclusive
  while true {
    match
      pick_next_event_unified(
        static_index,
        self.static_cursor,
        (rules.scheduled_events)(w),
        self.origin_min,
        watermark,
        max_inclusive,
        self.fired,
      ) {
      Err(e) => return Err(e)
      Ok(None) => break
      Ok(Some((ev, ev_min))) => {
        if self.check_budget(ev_min) is Err(e) {
          return Err(e)
        }
        let outcome = (rules.apply_event)(
          w,
          clone_scheduled_event(clone_event, ev),
        )
        w = outcome.world
        self.fired.record(ev.id)
        if self.logs is Some(logs) {
          logs.push({ id: ev.id, at: ev.at, summary: outcome.summary, })
        }
        watermark = ev_min
      }
    }
  }
  Ok(w)
}

///|
/// Replay an ordered prefix, optionally starting at a checkpoint. Settle events
/// through the action minute when `after_minute_events` is true, otherwise leave
/// that minute open for the next window. Each action boundary is converted once.
fn[W, A, E, M, O] replay_world_from_state(
  rules : StoryRules[W, A, E, M, O],
  static_index : StaticEventIndex[E],
  clone_action : ((A) -> A)?,
  clone_event : ((E) -> E)?,
  max_events_per_minute : Int32?,
  start_world : W,
  start_fired : FiredTracker,
  start_watermark : Int64,
  kept_actions : ArrayView[ActionRecord[A]],
  start_idx : Int32,
  target_time : GameTime,
) -> Result[(W, Int64), EngineError] {
  let scan = EventScan::new(
    rules.origin.to_epoch_minutes(),
    max_events_per_minute,
    start_fired,
  )
  let mut w = start_world
  let mut watermark = start_watermark
  for idx = start_idx; idx < kept_actions.length(); idx = idx + 1 {
    let rec = kept_actions[idx]
    let act_min = rec
      .effective_time(rules.policy.action_completion)
      .to_epoch_minutes()
    let next_floor = if rec.after_minute_events {
      act_min + 1L
    } else {
      act_min
    }
    w = match
      scan.settle(
        rules,
        static_index,
        clone_event,
        w,
        watermark,
        next_floor - 1L,
      ) {
      Err(e) => return Err(e)
      Ok(nw) => nw
    }
    w = (rules.apply_action)(w, clone_action_record(clone_action, rec)).world
    watermark = max_i64(watermark, next_floor)
  }
  let target_min = target_time.to_epoch_minutes()
  match
    scan.settle(rules, static_index, clone_event, w, watermark, target_min) {
    Err(e) => Err(e)
    Ok(nw) => Ok((nw, max_i64(watermark, target_min + 1L)))
  }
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
) -> Result[(W, Array[String], Map[String, Int32], Int64), EngineError] {
  let tracker = FiredTracker::owned([], Map([]))
  match
    replay_world_from_state(
      rules,
      static_index,
      clone_action,
      clone_event,
      max_events_per_minute,
      (rules.initial_world)(),
      tracker,
      rules.origin.to_epoch_minutes() + 1L,
      kept_actions[:],
      0,
      target_time,
    ) {
    Err(e) => Err(e)
    Ok((w, wm)) => Ok((w, tracker.added_ids, tracker.base_set, wm))
  }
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
) -> Result[(W, Array[String], Int64), EngineError] {
  let mut w = (rules.initial_world)()
  let origin_min = rules.origin.to_epoch_minutes()
  let target_min = target_time.to_epoch_minutes()
  let mut watermark = origin_min + 1L
  let scan = EventScan::new(
    origin_min,
    max_events_per_minute,
    FiredTracker::owned([], Map([])),
  )
  for i = 0; i < kept_actions.length(); i = i + 1 {
    let rec = kept_actions[i]
    let started_min = rec.started_at.to_epoch_minutes()
    let completed_min = rec.completed_at.to_epoch_minutes()
    // Settle all events up to rec.started_at before checking start preconditions.
    w = match
      scan.settle(rules, static_index, clone_event, w, watermark, started_min) {
      Err(e) => return Err(e)
      Ok(nw) => nw
    }
    watermark = max_i64(watermark, started_min + 1L)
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
    if rules.policy.action_completion == ApplyAtCompletion &&
      completed_min > started_min {
      let next_floor = if rec.after_minute_events {
        completed_min + 1L
      } else {
        completed_min
      }
      if next_floor > watermark {
        w = match
          scan.settle(
            rules,
            static_index,
            clone_event,
            w,
            watermark,
            next_floor - 1L,
          ) {
          Err(e) => return Err(e)
          Ok(nw) => nw
        }
        watermark = next_floor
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
    // The next settle call (including the final one) always checks dynamic IDs,
    // even for adjacent zero-duration actions.
    w = (rules.apply_action)(w, clone_action_record(clone_action, rec)).world
  }
  match
    scan.settle(rules, static_index, clone_event, w, watermark, target_min) {
    Err(e) => Err(e)
    Ok(nw) =>
      Ok((nw, scan.fired.added_ids, max_i64(watermark, target_min + 1L)))
  }
}

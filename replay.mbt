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

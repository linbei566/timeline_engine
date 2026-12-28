///|
/// Immutable sorted index for static scheduled events (`v0.3.0`, Direction B).
/// Bound once at session `start` / `try_start` / `load`; never mutated at runtime
/// and never serialized into `SaveData`.

///|
fn[E] empty_static_index() -> StaticEventIndex[E] {
  { entries: [], entry_minutes: [], id_set: Map([]), }
}

///|
/// A minute cutoff can narrow the final day only. Keep one validator for
/// constructors, loading and standalone schedule validation, even for [].
fn validate_max_time(
  origin : GameTime,
  max_date : CalendarDate,
  max_time : GameTime?,
) -> Result[Unit, EngineError] {
  if max_time is Some(limit) {
    if !limit.is_valid() || limit.date() != max_date || limit < origin {
      return Err(
        CorruptedSave("max_time must be on max_date and at or after origin"),
      )
    }
  }
  Ok(())
}

///|
fn exceeds_end(
  time : GameTime,
  max_date : CalendarDate,
  max_time : GameTime?,
  carry~ : Int32 = 0,
) -> Bool {
  match max_time {
    Some(limit) => time > limit || (time == limit && carry > 0)
    None => time.date() > max_date
  }
}

///|
fn[E] build_static_event_index(
  origin : GameTime,
  max_date : CalendarDate,
  events : Array[ScheduledEvent[E]],
  clone_event~ : ((E) -> E)? = None,
  max_time~ : GameTime? = None,
) -> Result[StaticEventIndex[E], EngineError] {
  if !origin.is_valid() {
    return Err(CorruptedSave("story rules origin is not a valid calendar time"))
  }
  if !max_date.is_valid() {
    return Err(
      CorruptedSave("story rules max_date is not a valid calendar date"),
    )
  }
  if origin.date() > max_date {
    return Err(CorruptedSave("story rules origin date exceeds max_date"))
  }
  if validate_max_time(origin, max_date, max_time) is Err(e) {
    return Err(e)
  }
  if events.is_empty() {
    return Ok(empty_static_index())
  }
  let id_set : Map[String, Bool] = Map([])
  let cloned : Array[ScheduledEvent[E]] = []
  for i = 0; i < events.length(); i = i + 1 {
    let ev = events[i]
    if !ev.at.is_valid() {
      return Err(
        InvalidStaticEvent(
          "static event '" + ev.id + "' has an invalid calendar timestamp",
        ),
      )
    }
    if ev.at <= origin {
      return Err(
        InvalidStaticEvent(
          "static event '" +
          ev.id +
          "' timestamp must be strictly after story origin",
        ),
      )
    }
    if exceeds_end(ev.at, max_date, max_time) {
      return Err(
        InvalidStaticEvent("static event '" + ev.id + "' exceeds timeline end"),
      )
    }
    if id_set.contains(ev.id) {
      return Err(EventIdConflict("duplicate static event id: " + ev.id))
    }
    id_set[ev.id] = true
    cloned.push(clone_scheduled_event(clone_event, ev))
  }
  cloned.sort_by(fn(a, b) {
    let cmp = Compare::compare(a.at, b.at)
    if cmp == 0 {
      Compare::compare(a.id, b.id)
    } else {
      cmp
    }
  })
  let entry_minutes : Array[Int64] = []
  for i = 0; i < cloned.length(); i = i + 1 {
    entry_minutes.push(cloned[i].at.to_epoch_minutes())
  }
  Ok({ entries: cloned, entry_minutes, id_set, })
}

///|
/// Validate a static event table against `(origin, max_date)` without constructing an engine.
/// Rejects invalid timestamps, `at <= origin`, events after the inclusive
/// end (optionally `max_time` on `max_date`), and duplicate IDs.
pub fn[E] validate_static_events(
  origin : GameTime,
  max_date : CalendarDate,
  events : Array[ScheduledEvent[E]],
  max_time~ : GameTime? = None,
) -> Result[Unit, EngineError] {
  match build_static_event_index(origin, max_date, events, max_time~) {
    Err(e) => Err(e)
    Ok(_) => Ok(())
  }
}

///|
/// Standalone rule & event-source validator checking `StoryRules`, `static_events`,
/// and initial-world dynamic events for duplicate IDs or static/dynamic ID collisions.
pub fn[W, A, E, M, O] validate_rules_and_events(
  rules : StoryRules[W, A, E, M, O],
  static_events~ : Array[ScheduledEvent[E]] = [],
  max_time~ : GameTime? = None,
) -> Result[Unit, EngineError] {
  match validate_story_rules(rules) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let idx = match
    build_static_event_index(
      rules.origin,
      rules.max_date,
      static_events,
      max_time~,
    ) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let init_dyn = (rules.scheduled_events)((rules.initial_world)())
  check_dynamic_event_conflicts(idx, init_dyn)
}

///|
/// Verify that dynamic events emitted for a candidate world have no duplicate IDs and
/// do not collide with the immutable `StaticEventIndex`.
/// Uses a zero-allocation fast path when `dynamic_events.length() <= 2`.
fn[E] check_dynamic_event_conflicts(
  static_index : StaticEventIndex[E],
  dynamic_events : Array[ScheduledEvent[E]],
) -> Result[Unit, EngineError] {
  let has_static = !static_index.entries.is_empty()
  let n = dynamic_events.length()
  if n == 0 {
    return Ok(())
  }
  if n == 1 {
    let ev = dynamic_events[0]
    if has_static && static_index.id_set.contains(ev.id) {
      return Err(
        EventIdConflict(
          "dynamic event id '" + ev.id + "' collides with static event index",
        ),
      )
    }
    return Ok(())
  }
  if n == 2 {
    let e0 = dynamic_events[0]
    let e1 = dynamic_events[1]
    if has_static && static_index.id_set.contains(e0.id) {
      return Err(
        EventIdConflict(
          "dynamic event id '" + e0.id + "' collides with static event index",
        ),
      )
    }
    if has_static && static_index.id_set.contains(e1.id) {
      return Err(
        EventIdConflict(
          "dynamic event id '" + e1.id + "' collides with static event index",
        ),
      )
    }
    if e0.id == e1.id {
      return Err(EventIdConflict("duplicate dynamic event id: " + e1.id))
    }
    return Ok(())
  }
  let seen : Map[String, Bool] = Map([])
  for i = 0; i < n; i = i + 1 {
    let ev = dynamic_events[i]
    if has_static && static_index.id_set.contains(ev.id) {
      return Err(
        EventIdConflict(
          "dynamic event id '" + ev.id + "' collides with static event index",
        ),
      )
    }
    if seen.contains(ev.id) {
      return Err(EventIdConflict("duplicate dynamic event id: " + ev.id))
    }
    seen[ev.id] = true
  }
  Ok(())
}

///|
/// Binary search in sorted `arr[start..arr.length())` returning the smallest index `i`
/// with `arr[i] >= target`, or `arr.length()` if all remaining entries are smaller.
fn lower_bound_i64(arr : Array[Int64], start : Int32, target : Int64) -> Int32 {
  let mut lo = if start < 0 { 0 } else { start }
  let mut hi = arr.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if arr[mid] < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Peek the earliest unfired static event in `[min_inclusive, max_inclusive]`,
/// advancing the ephemeral local `cursor_ref` monotonically in O(log E + K).
fn[E] peek_next_static_event(
  index : StaticEventIndex[E],
  cursor_ref : Ref[Int32],
  min_inclusive : Int64,
  max_inclusive : Int64,
  fired : FiredTracker,
) -> ScheduledEvent[E]? {
  let len = index.entry_minutes.length()
  if len == 0 || max_inclusive < min_inclusive {
    return None
  }
  if cursor_ref.val < 0 {
    cursor_ref.val = 0
  }
  if cursor_ref.val < len && index.entry_minutes[cursor_ref.val] < min_inclusive {
    cursor_ref.val = lower_bound_i64(
      index.entry_minutes,
      cursor_ref.val,
      min_inclusive,
    )
  }
  while cursor_ref.val < len {
    let i = cursor_ref.val
    let ev_min = index.entry_minutes[i]
    if ev_min > max_inclusive {
      return None
    }
    let ev = index.entries[i]
    if fired.contains(ev.id) {
      cursor_ref.val = i + 1
      continue
    }
    return Some(ev)
  }
  None
}

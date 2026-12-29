///|
/// Immutable sorted index for static scheduled events (`v0.3.0`, Direction B).
/// Bound once at session `start` / `try_start` / `load`; never mutated at runtime
/// and never serialized into `SaveData`.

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
fn[W, E] build_schedule_index(
  origin : GameTime,
  max_date : CalendarDate,
  events : Array[ScheduledEvent[E]],
  clone_event~ : ((E) -> E)? = None,
  recurring_rules~ : Array[RecurringRule[E]] = [],
  dynamic_revision~ : ((W) -> Int64)? = None,
  max_time~ : GameTime? = None,
) -> Result[ScheduleIndex[W, E], EngineError] {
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
  let recurring_ids : Map[String, Bool] = Map([])
  let recurring = []
  for rule in recurring_rules {
    if validate_recurring_rule(rule, 0) is Err(e) {
      return Err(e)
    }
    if recurring_ids.contains(rule.rule_id) {
      return Err(
        EventIdConflict("duplicate recurring rule id: " + rule.rule_id),
      )
    }
    recurring_ids[rule.rule_id] = true
    recurring.push(freeze_recurring_rule(rule))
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
    if reserved_occurrence_id(recurring_ids, ev.id) {
      return Err(
        EventIdConflict("static event conflicts with recurring rule: " + ev.id),
      )
    }
    if id_set.contains(ev.id) {
      return Err(EventIdConflict("duplicate static event id: " + ev.id))
    }
    id_set[ev.id] = true
    cloned.push(clone_scheduled_event(clone_event, ev))
  }
  cloned.sort_by(compare_events)
  let entry_minutes : Array[Int64] = []
  for i = 0; i < cloned.length(); i = i + 1 {
    entry_minutes.push(cloned[i].at.to_epoch_minutes())
  }
  Ok({
    entries: cloned,
    entry_minutes,
    id_set,
    recurring,
    recurring_ids,
    dynamic_revision,
  })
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
  let index : Result[ScheduleIndex[Unit, E], EngineError] = build_schedule_index(
    origin,
    max_date,
    events,
    max_time~,
  )
  match index {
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
  recurring_rules~ : Array[RecurringRule[E]] = [],
  max_time~ : GameTime? = None,
) -> Result[Unit, EngineError] {
  match validate_story_rules(rules) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let idx : ScheduleIndex[W, E] = match
    build_schedule_index(
      rules.origin,
      rules.max_date,
      static_events,
      recurring_rules~,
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
/// do not collide with the bound schedule index.
/// Up to two dynamic candidates need no temporary ID map.
fn[W, E] check_dynamic_event_conflicts(
  static_index : ScheduleIndex[W, E],
  dynamic_events : Array[ScheduledEvent[E]],
) -> Result[Unit, EngineError] {
  let seen : Map[String, Bool]? = if dynamic_events.length() > 2 {
    Some(Map([]))
  } else {
    None
  }
  for i = 0; i < dynamic_events.length(); i = i + 1 {
    if validate_dynamic_id(static_index, dynamic_events, i, seen) is Err(e) {
      return Err(e)
    }
  }
  Ok(())
}

///|
/// Check every emitted ID, including those outside this time window. Dynamic
/// events may disappear and return; recurring rules own their entire namespace.
fn[W, E] validate_dynamic_id(
  index : ScheduleIndex[W, E],
  events : Array[ScheduledEvent[E]],
  i : Int32,
  seen : Map[String, Bool]?,
) -> Result[Unit, EngineError] {
  let id = events[i].id
  if !index.entries.is_empty() && index.id_set.contains(id) {
    return Err(
      EventIdConflict(
        "dynamic event id '" + id + "' collides with static event index",
      ),
    )
  }
  if reserved_occurrence_id(index.recurring_ids, id) {
    return Err(
      EventIdConflict("dynamic event conflicts with recurring rule: " + id),
    )
  }
  match seen {
    Some(set) => {
      if set.contains(id) {
        return Err(EventIdConflict("duplicate dynamic event id: " + id))
      }
      set[id] = true
    }
    None =>
      if i == 1 && events[0].id == id {
        return Err(EventIdConflict("duplicate dynamic event id: " + id))
      }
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
fn[W, E] peek_next_static_event(
  index : ScheduleIndex[W, E],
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

///|
fn[E] compare_events(a : ScheduledEvent[E], b : ScheduledEvent[E]) -> Int32 {
  let cmp = Compare::compare(a.at, b.at)
  if cmp == 0 {
    Compare::compare(a.id, b.id)
  } else {
    cmp
  }
}

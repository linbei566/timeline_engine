///|
/// A fixed-width date suffix makes the namespace unambiguous even for rule
/// names containing @ or non-ASCII characters. Check it without expansion.
fn reserved_occurrence_id(ids : Map[String, Bool], id : String) -> Bool {
  let split = id.length() - 17
  if ids.is_empty() || split <= 0 || id[split] != '@' {
    return false
  }
  ids.contains(id[:split].to_owned()) &&
  GameTime::parse(id[split + 1:].to_owned()) is Some(_)
}

///|
/// One pending occurrence per rule. Keep payloads out of the queue so even a
/// rejected minute budget never calls the skipped occurrence's factory.
#derive(Eq)
priv struct Occurrence {
  rule : Int32
  minute : Int64
  id : String
  at : GameTime
}

///|
/// MoonBit's priority queue is a max-heap. Reverse chronological order and
/// the full occurrence ID comparison (including the standard length tie).
impl Compare for Occurrence with fn compare(a, b) {
  if a.minute != b.minute {
    Compare::compare(b.minute, a.minute)
  } else {
    Compare::compare(b.id, a.id)
  }
}

///|
fn[E] enqueue_next(
  queue : @pq.PriorityQueue[Occurrence],
  rules : Array[RecurringRule[E]],
  i : Int32,
  lower : Int64,
) -> Unit {
  let r = rules[i]
  if next_occurrence_minute(r, lower) is Some(minute) {
    let at = from_epoch_minutes_unchecked(minute)
    queue.push({ rule: i, minute, id: r.rule_id + "@" + at.format(), at, })
  }
}

///|
/// A scan may span many adjacent windows. Seek only at the first nonempty
/// window, and advance only the rule whose head was consumed.
fn[E] EventScan::pending(
  self : EventScan[E],
  rules : Array[RecurringRule[E]],
  lower : Int64,
) -> @pq.PriorityQueue[Occurrence] {
  let q = match self.recurring {
    Some(q) => q
    None => {
      let q : @pq.PriorityQueue[Occurrence] = @pq.PriorityQueue([])
      for i = 0; i < rules.length(); i = i + 1 {
        enqueue_next(q, rules, i, lower)
      }
      self.recurring = Some(q)
      q
    }
  }
  while q.peek() is Some(h) && (h.minute < lower || self.fired.contains(h.id)) {
    ignore(q.pop())
    enqueue_next(q, rules, h.rule, max_i64(lower, h.minute + 1L))
  }
  q
}

///|
/// A revision is local to one transaction. Never trust a cursor from another
/// world, a failed preview, a checkpoint, or a save file.
priv struct DynamicCursor[E] {
  revision : Int64
  events : Array[ScheduledEvent[E]]
  mut offset : Int32
}

///|
fn[E] DynamicCursor::peek(
  self : DynamicCursor[E],
  lower : Int64,
  upper : Int64,
) -> (ScheduledEvent[E], Int64)? {
  while self.offset < self.events.length() {
    let e = self.events[self.offset]
    let minute = e.at.to_epoch_minutes()
    if minute > upper {
      return None
    }
    if minute >= lower {
      return Some((e, minute))
    }
    self.offset = self.offset + 1
  }
  None
}

///|
/// With no revision function the dynamic source is re-queried and checked
/// after every transition. Only an explicit host invariant permits indexing.
fn[W, A, E, M, O] EventScan::next_dynamic(
  self : EventScan[E],
  rules : StoryRules[W, A, E, M, O],
  index : ScheduleIndex[W, E],
  clone_event : ((E) -> E)?,
  world : W,
  lower : Int64,
  upper : Int64,
) -> Result[(ScheduledEvent[E], Int64)?, EngineError] {
  if index.dynamic_revision is Some(revision) {
    let key = revision(world)
    if self.dynamic is Some(cursor) && cursor.revision == key {
      if upper < lower {
        return Ok(None)
      }
      return Ok(cursor.peek(lower, upper))
    }
    let emitted = (rules.scheduled_events)(world)
    if check_dynamic_event_conflicts(index, emitted) is Err(e) {
      return Err(e)
    }
    // A closed window can precede more action windows in the same replay.
    // Only past the final target can we retain just the validated revision.
    if upper < lower && lower > self.target.to_epoch_minutes() {
      self.dynamic = Some({ revision: key, events: [], offset: 0, })
      return Ok(None)
    }
    // Keep later windows of this scan, but never sort or clone past its
    // target. Capture eligible payloads before callbacks can mutate an old
    // world and replace it with a new one carrying an equal schedule.
    let events = []
    for e in emitted {
      if e.at <= self.target &&
        e.at > rules.origin &&
        e.at.is_valid() &&
        e.at.to_epoch_minutes() >= lower &&
        !self.fired.contains(e.id) {
        events.push(clone_scheduled_event(clone_event, e))
      }
    }
    events.sort_by(compare_events)
    let cursor : DynamicCursor[E] = { revision: key, events, offset: 0, }
    self.dynamic = Some(cursor)
    return Ok(cursor.peek(lower, upper))
  }
  let emitted = (rules.scheduled_events)(world)
  if emitted.is_empty() {
    return Ok(None)
  }
  if upper < lower {
    if check_dynamic_event_conflicts(index, emitted) is Err(e) {
      return Err(e)
    }
    return Ok(None)
  }
  let seen : Map[String, Bool]? = if emitted.length() > 2 {
    Some(Map([]))
  } else {
    None
  }
  // Compare civil times directly. Only the winner needs an epoch conversion.
  let from_time = from_epoch_minutes_unchecked(lower)
  let until = from_epoch_minutes_unchecked(upper)
  let mut best : ScheduledEvent[E]? = None
  for i = 0; i < emitted.length(); i = i + 1 {
    if validate_dynamic_id(index, emitted, i, seen) is Err(e) {
      return Err(e)
    }
    let ev = emitted[i]
    if ev.at < from_time ||
      ev.at > until ||
      (best is Some(other) && compare_events(ev, other) >= 0) ||
      !ev.at.is_valid() ||
      self.fired.contains(ev.id) {
      continue
    }
    best = Some(ev)
  }
  match best {
    Some(ev) => Ok(Some((ev, ev.at.to_epoch_minutes())))
    None => Ok(None)
  }
}

///|
fn earlier_event(a : Int64, a_id : String, b : Int64, b_id : String) -> Bool {
  a < b || (a == b && a_id < b_id)
}

///|
/// Merge by (minute, id). A static or recurring candidate that loses a tie
/// stays pending while the winner changes the world and possibly the revision.
/// The returned payload belongs to the caller, ready for apply_event.
fn[W, A, E, M, O] EventScan::next_event(
  self : EventScan[E],
  rules : StoryRules[W, A, E, M, O],
  index : ScheduleIndex[W, E],
  clone_event : ((E) -> E)?,
  world : W,
  lower : Int64,
  upper : Int64,
) -> Result[(ScheduledEvent[E], Int64)?, EngineError] {
  let mut best = match
    self.next_dynamic(rules, index, clone_event, world, lower, upper) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  if upper < lower {
    return Ok(None)
  }
  let mut from_static = false
  if peek_next_static_event(index, self.static_cursor, lower, upper, self.fired)
    is Some(ev) {
    let t = index.entry_minutes[self.static_cursor.val]
    if precedes(t, ev.id, best) {
      best = Some((ev, t))
      from_static = true
    }
  }
  if !index.recurring.is_empty() {
    let queue = self.pending(index.recurring, lower)
    if queue.peek() is Some(h) &&
      h.minute <= upper &&
      precedes(h.minute, h.id, best) {
      if self.check_budget(h.minute) is Err(e) {
        return Err(e)
      }
      ignore(queue.pop())
      enqueue_next(queue, index.recurring, h.rule, h.minute + 1L)
      let payload = clone_val(
        clone_event,
        (index.recurring[h.rule].payload)(h.at),
      )
      return Ok(Some(({ id: h.id, at: h.at, payload, }, h.minute)))
    }
  }
  if best is Some((ev, minute)) {
    if self.check_budget(minute) is Err(e) {
      return Err(e)
    }
    if from_static {
      self.static_cursor.val = self.static_cursor.val + 1
    } else if self.dynamic is Some(cursor) {
      // IDs are unique across sources. Consume this private copy once,
      // leaving all other entries isolated from mutations in apply_event.
      cursor.offset = cursor.offset + 1
      return Ok(best)
    }
    return Ok(Some((clone_scheduled_event(clone_event, ev), minute)))
  }
  Ok(None)
}

///|
fn[E] precedes(
  t : Int64,
  id : String,
  best : (ScheduledEvent[E], Int64)?,
) -> Bool {
  match best {
    None => true
    Some((ev, m)) => earlier_event(t, id, m, ev.id)
  }
}

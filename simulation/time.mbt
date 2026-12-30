///|
/// ByDepth groups one operation per layer, including rewinds. ByTime groups
/// actual arrivals down to the second. Time cannot move backwards in ByTime.
#derive(Eq, Debug, ToJson, FromJson)
pub(all) enum Order {
  ByDepth
  ByTime
}

///|
/// A successful move in transit. IDs and keys are assigned only on arrival:
/// a later departure can still beat a slow move already in the queue.
priv struct Arrival[T, W, A, E, M, O] {
  at : Int64
  serial : Int32
  parent : Int32
  step : @engine.PlanStep[T]
  branch : @engine.TimelineEngine[W, A, E, M, O]
}

///|
impl[T, W, A, E, M, O] Eq for Arrival[T, W, A, E, M, O] with fn equal(a, b) {
  a.at == b.at && a.serial == b.serial
}

///|
/// A max-heap with reversed keys settles earlier arrivals first. Attempts
/// are unique within a simulation and preserve option order on ties.
impl[T, W, A, E, M, O] Compare for Arrival[T, W, A, E, M, O] with fn compare(
  a,
  b,
) {
  if a.at == b.at {
    Compare::compare(b.serial, a.serial)
  } else {
    Compare::compare(b.at, a.at)
  }
}

///|
fn timestamp(clock : @engine.ClockStatus) -> Int64 {
  clock.current_time.to_epoch_minutes() * 60L + clock.carry_seconds.to_int64()
}

///|
/// Successful moves awaiting their timestamp. They have already spent
/// their step budget, but do not yet have node IDs.
pub fn[V, T, W, A, E, M, O] Traversal::in_flight(
  self : Traversal[V, T, W, A, E, M, O],
) -> Int32 {
  self.arrivals.length()
}

///|
fn[V, T, W, A, E, M, O] Traversal::schedule(
  self : Traversal[V, T, W, A, E, M, O],
  branch : @engine.TimelineEngine[W, A, E, M, O],
  parent : Int32,
  step : @engine.PlanStep[T],
) -> Unit {
  let at = timestamp(branch.clock_status())
  if at < timestamp(self.nodes[parent].clock) {
    self.rejected += 1
    self.last_rejection = Some(
      ArrivalBlocked("ByTime requires nondecreasing time"),
    )
    return
  }
  self.arrivals.push({ at, serial: self.attempted, parent, step, branch, })
}

///|
/// Zero-duration moves can create another batch at the same timestamp on
/// the next step. There is no recursive closure over zero-duration cycles.
fn[V, T, W, A, E, M, O] Traversal::settle(
  self : Traversal[V, T, W, A, E, M, O],
  output : Array[Node[V, T]]?,
) -> Unit {
  guard self.arrivals.peek() is Some(first) else { return }
  while self.arrivals.peek() is Some(next) && next.at == first.at {
    ignore(self.arrivals.pop())
    self.admit(next.branch, Some(next.parent), Some(next.step), output)
  }
}

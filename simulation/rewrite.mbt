///|
/// Replay steps from the supplied source with try_informed. changed contains
/// the differing slots in ascending, zero-based order. Its length is the cost.
#derive(Eq, Debug)
pub struct RewritePlan[A, O] {
  steps : Array[@engine.PlanStep[Move[A, O]]]
  changed : Array[Int32]
}

///|
/// With complete=true, best is optimal or no allowed solution exists.
/// Otherwise the step limit interrupted the proof. The best witness found
/// so far, if any, is still replayable.
#derive(Eq, Debug)
pub struct RewriteSearch[A, O] {
  best : RewritePlan[A, O]?
  complete : Bool
  attempted : Int32
  rejected : Int32
  last_rejection : @engine.EngineError?
}

///|
priv struct RewriteFrame[W, A, E, M, O] {
  branch : @engine.TimelineEngine[W, A, E, M, O]
  clock : @engine.ClockStatus
  slot : Int32
  edits : Int32
  moves : Array[@engine.PlanStep[Move[A, O]]]
  mut cursor : Int32
}

///|
/// Find a minimum set of replacements in a fixed-length transcript.
/// At each unprotected slot the original move is tried first, followed by
/// the host's alternatives in order (omitting copies of the original).
/// Slots are zero-based. Out-of-range protected indices are ignored.
/// The goal is tested only after the entire transcript, including an empty
/// one. Equal costs prefer a later first change, then first discovery.
///
/// Supply a session at the start of the transcript, e.g. a rewind retaining
/// a later observation. The search forks it and never merges histories.
/// Use deterministic callbacks and equality that distinguishes different
/// operations. For mutable payloads supply deep copies here and the usual
/// clone hooks on the engine. Every attempted move costs one step, even on
/// rejection. A negative budget acts like zero. Engine faults propagate.
pub fn[W, A : Eq, E, M : Eq, O : Eq] minimum_rewrite(
  source : @engine.TimelineEngine[W, A, E, M, O],
  baseline : Array[@engine.PlanStep[Move[A, O]]],
  alternatives : (Int32, @engine.ClockStatus, Knowledge[W, M]) -> Array[
    @engine.PlanStep[Move[A, O]],
  ],
  goal : (@engine.ClockStatus, Knowledge[W, M]) -> Bool,
  max_steps~ : Int32,
  protected_slots~ : Array[Int32] = [],
  clones~ : CloneHooks[W, A, M, O] = CloneHooks::new(),
  clone_action~ : ((A) -> A)? = clones.action,
  clone_observation~ : ((O) -> O)? = clones.observation,
) -> Result[RewriteSearch[A, O], @engine.EngineError] {
  let root = match source.fork() {
    Ok(branch) => branch
    Err(error) => return Err(error)
  }
  let copy = fn(step : @engine.PlanStep[Move[A, O]]) {
    clone_move(step, clone_action, clone_observation)
  }
  let original = baseline.map(copy)
  let locked = Array::make(original.length(), false)
  for i in protected_slots {
    if i >= 0 && i < locked.length() {
      locked[i] = true
    }
  }
  // Keep only substitutions on the current path. Materialize one complete
  // transcript at the end, even when the incumbent improves many times.
  let edits : Array[(Int32, @engine.PlanStep[Move[A, O]])] = []
  let mut best = None
  let mut attempted = 0
  let mut rejected = 0
  let mut last_rejection = None
  let mut complete = true
  let stack : Array[RewriteFrame[W, A, E, M, O]] = []
  let mut next = Some((root, root.clock_status(), 0))
  while true {
    if next is Some((branch, clock, slot)) {
      next = None
      if slot == original.length() {
        if goal(clock, knowledge(branch)) {
          best = Some(edits.copy())
        }
      } else {
        if attempted >= max_steps {
          complete = false
          break
        }
        let moves = [original[slot]]
        if !locked[slot] &&
          !(best is Some(found) && edits.length() + 1 >= found.length()) {
          for step in alternatives(slot, clock, knowledge(branch)) {
            if step != original[slot] {
              moves.push(copy(step))
              // At most one extra move is needed to detect truncation.
              if moves.length() > max_steps - attempted {
                break
              }
            }
          }
        }
        stack.push({
          branch,
          clock,
          slot,
          edits: edits.length(),
          moves,
          cursor: 0,
        })
      }
    }
    guard stack.last() is Some(frame) else { break }
    let replacement = frame.cursor > 0
    // DFS visits longer unchanged prefixes first. No future tie can
    // improve on the incumbent, and edits already made cannot be undone.
    // All remaining siblings here are replacements, so prune them at once.
    if replacement && best is Some(found) && frame.edits + 1 >= found.length() {
      ignore(stack.pop())
      continue
    }
    if attempted >= max_steps {
      complete = false
      break
    }
    edits.truncate(frame.edits)
    let step = frame.moves[frame.cursor]
    frame.cursor += 1
    let child = if frame.cursor == frame.moves.length() {
      // No sibling needs this engine again. A forced suffix uses no forks.
      ignore(stack.pop())
      frame.branch
    } else {
      match frame.branch.fork() {
        Ok(b) => b
        Err(error) => return Err(error)
      }
    }
    attempted += 1
    match apply_informed(child, copy(step)) {
      Err(error) => {
        if !is_rejection(error) {
          return Err(error)
        }
        rejected += 1
        last_rejection = Some(error)
      }
      Ok(_) => {
        if replacement {
          edits.push((frame.slot, step))
        }
        // Intermediate forks reset history_epoch. Report a single replay
        // from the source, counting only rewinds on this path.
        let c = child.clock_status()
        let rewind = if c.current_time < frame.clock.current_time {
          1
        } else {
          0
        }
        let clock = { ..c, history_epoch: frame.clock.history_epoch + rewind, }
        next = Some((child, clock, frame.slot + 1))
      }
    }
  }
  let plan = best.map(fn(changes) {
    let changed = Array(capacity=changes.length())
    for change in changes {
      let (i, step) = change
      original[i] = step
      changed.push(i)
    }
    RewritePlan::{ steps: original, changed, }
  })
  Ok({ best: plan, complete, attempted, rejected, last_rejection, })
}

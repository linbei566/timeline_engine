///|
/// A proposed live operation. The host decides which moves to explore.
#derive(Eq, Debug)
pub(all) enum PlanStep[A] {
  Act(A)
  WaitMinutes(Int32)
  WaitSeconds(Int32)
  JumpToTime(GameTime)
  JumpToDate(CalendarDate)
}

///|
/// The host evaluates each successful state, including the initial one.
/// Return Choices([]) for a terminal state that does not meet the goal.
#derive(Eq, Debug)
pub(all) enum PlanDecision[A] {
  Reached
  Choices(Array[PlanStep[A]])
}

///|
/// Exhausted applies only to moves supplied by the host. StepLimit and
/// DepthLimit mean the search is incomplete and cannot exclude a solution.
#derive(Eq, Debug)
pub(all) enum PlanStatus {
  Found
  Exhausted
  DepthLimit
  StepLimit
}

///|
/// On Found, steps is a replayable witness (possibly empty). Other statuses
/// have no witness. Every attempted edge, including a rejection, costs one step.
#derive(Eq, Debug)
pub struct PlanSearch[A] {
  status : PlanStatus
  steps : Array[PlanStep[A]]
  attempted : Int32
  rejected : Int32
  last_rejection : EngineError?
}

///|
fn[W, A : Eq, E, M : Eq, O] run_plan_step(
  branch : TimelineEngine[W, A, E, M, O],
  step : PlanStep[A],
) -> Result[StepReport[A, M], EngineError] {
  match step {
    Act(a) => branch.act(a)
    WaitMinutes(n) => branch.advance_minutes(n)
    WaitSeconds(n) => branch.advance_seconds(n)
    JumpToTime(at) => branch.jump_to_time(at)
    JumpToDate(date) => branch.jump_to_date(date)
  }
}

///|
/// Try a sequence on an isolated branch. Every operation follows the live
/// rules, including deadlines, carry, memory collection and jump quota.
/// Failure discards the whole branch. The source remains untouched.
pub fn[W, A : Eq, E, M : Eq, O] TimelineEngine::try_plan(
  self : TimelineEngine[W, A, E, M, O],
  steps : Array[PlanStep[A]],
) -> Result[TimelineEngine[W, A, E, M, O], EngineError] {
  let branch = match self.fork() {
    Err(e) => return Err(e)
    Ok(b) => b
  }
  for step in steps {
    if run_plan_step(branch, step) is Err(e) {
      return Err(e)
    }
  }
  Ok(branch)
}

///|
priv struct PlanFrame[W, A, E, M, O] {
  branch : TimelineEngine[W, A, E, M, O]
  choices : Array[PlanStep[A]]
  depth : Int32
  mut cursor : Int32
}

///|
/// Explore host-supplied moves depth first, in order. A deterministic,
/// side-effect-free decide callback gets a private world and clock for each
/// state. Keep returned arrays and their payloads immutable until the
/// entire search returns, including across later decisions. A step is one
/// attempted operation, not one event or minute. Negative limits mean zero.
/// The root starts a new history_epoch at zero, just like try_plan.
/// Later decisions see that path's own rewind count, never a sibling's.
/// The first witness need not be shortest. No states are implicitly merged.
/// Engine failures (e.g. conflicting IDs or event cap) propagate as errors.
pub fn[W, A : Eq, E, M : Eq, O] TimelineEngine::search_plan(
  self : TimelineEngine[W, A, E, M, O],
  decide : (ClockStatus, W) -> PlanDecision[A],
  max_depth~ : Int32,
  max_steps~ : Int32,
) -> Result[PlanSearch[A], EngineError] {
  let root = match self.fork() {
    Err(e) => return Err(e)
    Ok(b) => b
  }
  let frames : Array[PlanFrame[W, A, E, M, O]] = []
  let path : Array[PlanStep[A]] = []
  let mut attempted = 0
  let mut rejected = 0
  let mut last_rejection = None
  let mut cut = false
  let mut next = Some(root)
  while true {
    if next is Some(branch) {
      // A callback cannot write through to the branch. Avoid snapshot
      // fallback on replay errors: a failed reconstruction is not a dead end.
      let world = match scratch_current_for_mutation(branch) {
        Ok((w, _, _, _)) => w
        Err(e) => return Err(e)
      }
      match decide(branch.clock_status(), world) {
        Reached => {
          if self.clone_action is Some(clone) {
            for i = 0; i < path.length(); i = i + 1 {
              if path[i] is Act(a) {
                path[i] = Act(clone(a))
              }
            }
          }
          return Ok({
            status: Found,
            steps: path,
            attempted,
            rejected,
            last_rejection,
          })
        }
        Choices(choices) =>
          if !choices.is_empty() {
            if path.length() >= max_depth {
              cut = true
            } else {
              frames.push({ branch, choices, depth: path.length(), cursor: 0, })
            }
          }
      }
    }
    guard frames.last() is Some(frame) else {
      // A pruned choice is still unexplored after the last frame is popped.
      // Give the step limit the same priority as when a sibling remains.
      return Ok({
        status: if !cut {
          Exhausted
        } else if attempted >= max_steps {
          StepLimit
        } else {
          DepthLimit
        },
        steps: [],
        attempted,
        rejected,
        last_rejection,
      })
    }
    if attempted >= max_steps {
      return Ok({
        status: StepLimit,
        steps: [],
        attempted,
        rejected,
        last_rejection,
      })
    }
    path.truncate(frame.depth)
    let step = frame.choices[frame.cursor]
    frame.cursor += 1
    // Reuse the branch for its last outgoing edge. A unary chain needs
    // neither one fork per step nor a recursive call stack.
    let child = if frame.cursor == frame.choices.length() {
      ignore(frames.pop())
      frame.branch
    } else {
      match frame.branch.fork() {
        Err(e) => return Err(e)
        Ok(b) => {
          // A search path represents a single fork, just like try_plan.
          b.history_epoch = frame.branch.history_epoch
          b
        }
      }
    }
    attempted += 1
    match run_plan_step(child, step) {
      Ok(_) => {
        path.push(step)
        next = Some(child)
      }
      Err(e) =>
        match e {
          ActionRejected(_)
          | ArrivalBlocked(_)
          | SameDayRejected
          | BeforeOrigin
          | AfterMaxDate
          | NoJumpsRemaining
          | NegativeDuration => {
            last_rejection = Some(e)
            rejected += 1
            next = None
          }
          _ => return Err(e)
        }
    }
  }
  abort("unreachable")
}

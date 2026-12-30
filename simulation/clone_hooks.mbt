///|
/// Reuse one payload-copy policy across exploration, restore and replay.
/// These functions belong to the host and are never written to a checkpoint.
/// The engine itself still needs its normal clone hooks at start and load.
pub struct CloneHooks[W, A, M, O] {
  world : ((W) -> W)?
  action : ((A) -> A)?
  memory : ((M) -> M)?
  observation : ((O) -> O)?
}

///|
/// Supply a deep copy for each mutable type. Immutable types can be omitted.
/// A per-call clone_* argument overrides just that field, including explicit None.
pub fn[W, A, M, O] CloneHooks::new(
  world? : (W) -> W,
  action? : (A) -> A,
  memory? : (M) -> M,
  observation? : (O) -> O,
) -> CloneHooks[W, A, M, O] {
  { world, action, memory, observation, }
}

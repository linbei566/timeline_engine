///|
/// Minimal headless CLI demo proving the MoonBit library runs independently of any browser.
fn main {
  let eng = @tc.start_capsule_session()
  println("=== MoonBit Timeline Engine CLI Demo ===")
  println("Start: " + eng.view().current_time.format())
  let _ = eng.act(SleepDays(1))
  let _ = eng.act(AskDeskMateFavorite)
  println("After asking: " + eng.view().current_time.format())
  let _ = eng.jump_to_ymd(2012, 7, 27)
  println(
    "After rewind: " +
    eng.view().current_time.format() +
    " | chat_count=" +
    eng.view().world.chat_log.length().to_string() +
    " | memories=" +
    eng.view().memories.length().to_string() +
    " | jumps=" +
    eng.view().jumps_used.to_string(),
  )
  let _ = eng.act(SleepDays(1))
  let _ = eng.act(WriteAnswer("苹果"))
  let _ = eng.act(SealCapsule)
  let _ = eng.act(MakeColaBet)
  let _ = eng.jump_to_ymd(2026, 7, 28)
  match eng.observe(OpenCapsule) {
    Ok(obs) =>
      println(
        "Future #1 (" + eng.view().current_time.format() + "): " + obs.summary,
      )
    Err(_) => println("Future #1 failed")
  }
  let _ = eng.jump_to_ymd(2012, 7, 27)
  let _ = eng.act(SleepDays(1))
  let _ = eng.act(WriteAnswer("梨"))
  let _ = eng.act(SealCapsule)
  let _ = eng.act(MakeColaBet)
  let _ = eng.jump_to_ymd(2026, 7, 28)
  match eng.observe(OpenCapsule) {
    Ok(obs) =>
      println(
        "Future #2 (" +
        eng.view().current_time.format() +
        ", jumps=" +
        eng.view().jumps_used.to_string() +
        ", memories=" +
        eng.view().memories.length().to_string() +
        "): " +
        obs.summary,
      )
    Err(_) => println("Future #2 failed")
  }
}

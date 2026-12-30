///|
/// CLI and the single-page walkthrough use exactly the same search.
fn main {
  let result = @bet.solve(false, false)
  let before = result.before
  let after = result.after.unwrap()
  let changed = result.changed
  println(
    "2012｜同桌林小雨说，猜中她最爱吃什么，就请我喝冰可乐。",
  )
  println(
    "2026｜拆开她的时间胶囊，原来\{@classroom.secret_label(DeskMateFruit)}。",
  )
  println("回到 2012｜教室里一切照旧，只有我记得答案。")
  println(
    "原结局｜我写了「\{before.player_capsule_text}」，输掉一瓶冰可乐。",
  )
  println(
    "最小改写｜只改第 \{changed[0] + 1} 步，写下「\{after.player_capsule_text}」。",
  )
  println(
    "隐藏结局｜十四年后，林小雨递来一瓶冰可乐。「你当年怎么猜中的？」",
  )
}

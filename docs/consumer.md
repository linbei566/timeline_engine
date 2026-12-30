# 从外部项目验证 v0.6.0

角色先读一张数字卡，再尝试打开故事里的保险箱。第一次选错数字，怎样让他在保留读卡经历的条件下改写结局？下面两个测试只使用公开接口，可以放在自己的空白 MoonBit 项目里执行。

1. 运行 `moon add linbei566/timeline_engine@0.6.0`。使用本地 ZIP 时改用 [moon.work](guide.md#用本地-zip-接入)。
2. 将下面的导入写入空测试包的 `moon.pkg`，将第二段保存为同目录的 `vault_test.mbt`。
3. 在这个包里执行 `moon test vault_test.mbt --target js --release --deny-warn`。把目标改成 `wasm-gc` 或 `wasm` 可复核其他后端。预期每组通过 2 项。

第一项在读卡后保存并恢复推演，验证修改返回的数组不影响后续决策。成功与失败都有路径，未提供其他选择，因此完整搜索可排除第三种结局。第二项锁住读卡步骤，只改后面的选择，再实测把两步都锁住后无解。

```moonbit
import {
  "linbei566/timeline_engine" @engine,
  "linbei566/timeline_engine/simulation" @sim,
  "linbei566/timeline_engine/simulation_json" @codec,
} for "test"
```

```moonbit
///|
type Digits = Array[Int32]

///|
type View = @sim.Knowledge[Digits, Digits]

///|
type Choice = @sim.Move[Digits, Digits]

///|
/// The vault stores the card digit and the last attempted digit (zero if untouched).
fn vault_rules() -> @engine.StoryRules[Digits, Digits, Unit, Digits, Digits] {
  let origin = @engine.GameTime::parse("2026-01-01 08:00").unwrap()
  {
    story_id: "vault",
    rules_version: "1",
    origin,
    max_date: origin.date(),
    max_jumps: None,
    policy: @engine.EnginePolicy::default(),
    initial_world: () => [7, 0],
    scheduled_events: _ => [],
    apply_event: (w, _) => { world: w, summary: "", },
    prepare_action: (_, _, digit) => {
      Ok({ duration_minutes: 1, committed_payload: digit, })
    },
    apply_action: (w, r) => {
      world: [w[0], r.payload[0]],
      summary: "enter digit",
    },
    collect_live_memories: (_, _) => [],
    observe_world: (w, _, card) => {
      Ok({ fact_id: "card", summary: "read card", memories: [[w[card[0]]]], })
    },
    can_arrive: (_, _) => Ok(()),
  }
}

///|
fn vault_hooks() -> @sim.CloneHooks[Digits, Digits, Digits, Digits] {
  let copy = fn(xs : Digits) { xs.copy() }
  @sim.CloneHooks::new(world=copy, action=copy, memory=copy, observation=copy)
}

///|
fn vault_decide(_ : @engine.ClockStatus, view : View) -> @sim.Decision[Choice] {
  if view.world[1] != 0 {
    Terminal(if view.world[0] == view.world[1] { "open" } else { "denied" })
  } else if view.memories.is_empty() {
    Options([Act(Observe([0]))])
  } else {
    Options([Act(Do([1])), Act(Do(view.memories[0]))])
  }
}

///|
test "resume after reading the card and verify both endings" {
  let rules = vault_rules()
  let hooks = vault_hooks()
  let source = @engine.TimelineEngine::start(
    rules,
    clone_action=hooks.action,
    clone_memory=hooks.memory,
  )
  let live = @sim.start_informed(
    source,
    vault_decide,
    max_depth=3,
    max_steps=8,
    clones=hooks,
  ).unwrap()
  ignore(live.step().unwrap())
  let saved = live.checkpoint("vault-v1").unwrap()
  assert_eq(saved.status, Running)
  assert_eq(saved.frontier[0].save.memories, [[7]])
  let json = @codec.encode(saved).unwrap()
  let decoded : @sim.Progress[View, Choice, Digits, Digits] = @codec.decode(
    json,
  ).unwrap()
  assert_eq(decoded, saved)
  let resumed = @sim.resume_informed(
    decoded,
    data => {
      @engine.TimelineEngine::load(
        rules,
        data,
        clone_action=hooks.action,
        clone_memory=hooks.memory,
      )
    },
    vault_decide,
    profile="vault-v1",
    clones=hooks,
  ).unwrap()
  let snapshot = resumed.node(1).unwrap().world
  snapshot.world[0] = 9
  snapshot.memories[0][0] = 8
  assert_eq(resumed.node(1).unwrap().world.memories, [[7]])
  assert_eq(resumed.run().unwrap(), live.run().unwrap())
  let report = resumed
    .verify(["denied", "open", "bypass"], certified=true, checks=[
      Invariant("card read before entry", n => {
        n.world.world[1] == 0 || n.world.memories == [[7]]
      }),
    ])
    .unwrap()
  assert_true(report.complete && report.certified)
  assert_eq(report.summary.status, Exhausted)
  assert_eq(report.violations, [])
  assert_eq(report.undeclared, [])
  assert_eq(report.dead_ends, [])
  assert_eq(report.endings.map(e => e.status), [
    Reachable(2),
    Reachable(3),
    Unreachable,
  ])
  assert_eq(resumed.path(3), Some([Act(Observe([0])), Act(Do([7]))]))
  assert_eq(resumed.path(3), live.path(3))
  assert_eq(source.memory_count(), 0)
}

///|
test "keep the card read and replace only the failed guess" {
  let hooks = vault_hooks()
  let source = @engine.TimelineEngine::start(
    vault_rules(),
    clone_action=hooks.action,
    clone_memory=hooks.memory,
  )
  let original : Array[@engine.PlanStep[Choice]] = [
    Act(Observe([0])),
    Act(Do([1])),
  ]
  let solve = fn(locked : Array[Int32]) {
    @sim.minimum_rewrite(
      source,
      original,
      (i, _, k) => if i == 1 { [Act(Do(k.memories[0]))] } else { [] },
      (_, k) => k.world[1] == k.world[0],
      max_steps=8,
      protected_slots=locked,
      clones=hooks,
    ).unwrap()
  }
  let blocked = solve([0, 1])
  assert_true(blocked.complete && blocked.best is None)
  let solved = solve([0])
  assert_true(solved.complete)
  let plan = solved.best.unwrap()
  assert_eq(plan.changed, [1])
  assert_eq(plan.steps, [Act(Observe([0])), Act(Do([7]))])
  let trial = @sim.try_informed(source, plan.steps, clones=hooks).unwrap()
  assert_eq(trial.world_snapshot(), [7, 7])
  assert_eq(trial.memories_snapshot(), [[7]])
  assert_eq(original[1], Act(Do([1])))
  assert_eq(source.world_snapshot(), [7, 0])
  assert_eq(source.memory_count(), 0)
}
```

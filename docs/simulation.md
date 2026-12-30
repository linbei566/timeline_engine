# 逐层推演多条时间线

[`simulation`](../simulation/simulation.mbt) 从当前会话分出一条独立时间线。默认按步数推进。每次调用 `step()`，同一深度的所有分支各尝试一次宿主给出的每个选项，返回新一层的节点。保留推演对象就能暂停，下一次调用从当前进度继续。**一层对应一次操作**，不同操作可以花费不同的游戏时间，也可以回拨。

**一步坐船要 60 分钟，五步走路才用 25 分钟。** 当前源码还支持按抵达时刻推进、自定义目标排名和按需回放。[运行过河示例，比较到达时间和剩余体力](routes.md)。这些扩展尚未包含在 v0.5.1 中。

## 比较开阀和等待

在仓库内新建一个测试包，或在已依赖 `linbei566/timeline_engine@0.5.0` 的应用中添加以下测试。用 `moon.pkg` 引入推演包和温室示例。

```moonbit
import {
  "linbei566/timeline_engine/simulation" @sim,
  "linbei566/timeline_engine/examples/greenhouse" @gh,
} for "test"
```

把下面这段放入 `valve_test.mbt`。两条路径都经过五分钟，只有第一条开了阀。原会话仍停在起点。

```moonbit
///|
test "two ways to spend five minutes" {
  let source = @gh.start_greenhouse_session()
  let wave = @sim.start(
    source,
    fn(clock, world) {
      if clock.current_time == clock.origin {
        @sim.Options([Act(OpenValve), WaitMinutes(5)])
      } else {
        @sim.Terminal(if world.valve_open { "开" } else { "关" })
      }
    },
    max_depth=1,
    max_steps=2,
    clone_world=Some(@gh.clone_greenhouse_world),
  ).unwrap()
  let layer = wave.step().unwrap()
  assert_eq(layer.map(n => n.status), [Terminal("开"), Terminal("关")])
  assert_eq(wave.summary().status, Exhausted)
  let route = wave.path(layer[0].id).unwrap()
  assert_true(source.try_plan(route).unwrap().world_snapshot().valve_open)
  assert_eq(source.clock_status().current_time, source.clock_status().origin)
}
```

## 查看结果

- `start` 立即检查深度为 0 的根节点。分支继承时钟、秒数余量、记忆和已用跳转次数。新会话的历史修订号从 0 开始，沿路径累计成功回拨次数。宿主回调应保持确定且无外部副作用。
- `frontier_ids()` 返回待展开节点，`terminal_ids()` 返回已发现的结局。可以给成功、失败和死路分别命名。`Options([])` 等价于 `Terminal("dead-end")`。发现结局后，其他分支仍可继续。
- `node(id)` 按编号读取世界、时钟、父编号、进入该节点的操作和当前状态。`path(id)` 沿父编号还原操作序列。默认每个节点保存一份世界快照。使用 `PathsOnly` 或 `Every(k)` 时，查看旧节点可能需要重新执行部分操作。若世界或动作含可变对象，除了引擎的拷贝配置，还应向 `start` 传入对应的 `clone_world` 或 `clone_action` 深拷贝函数。
- `summary()` 以常数时间返回计数和状态。`max_depth` 限制单条路径的操作数，`max_steps` 限制所有路径累计尝试次数，包含被拒绝和合并的尝试。被拒绝的操作不生成节点，可查看 `rejected` 和 `last_rejection`。预算用完可能只返回半层。两种上限同时截断选择时，与 `search_plan` 一致，优先报告 `StepLimit`。最后一步正好完成全部探索仍返回 `Exhausted`。`DepthLimit`、`StepLimit` 表示仍有选项未探索，`Exhausted` 表示给定范围内已完成。引擎错误会返回 `Err` 并进入 `Failed`。

## 何时合并路径

[温室](../web_bridge/lab_search.mbt)需要比较 31 个开阀时刻，即使结果相同也要保留每条路径，因此省略 `state_key`。详见[逐分钟对照](planning.md)。

[迷宫](../examples/maze/movement.mbt)用 `state_key=Some(fn(clock, world) { ... })` 生成字符串键，区分位置、是否持有钥匙和最终进入出口的方向。每步耗时相同，闸门关闭后不会重开，所以保留最早到达的分支就足以寻找最短路线。

键在整次推演中生效，包括根节点和结局。默认按父节点和选项顺序保留第一个同键节点。其他同键节点标为 `Merged(代表编号)`，保留自己的路径，不再展开或评分。

按时间推进时，同键分支如果晚到却用了更少的步数，引擎仍然会保留它，并用它代表后续同键比较。比如最多走五步，步行到岸已用完五步，坐船到岸还能继续走四步。如果时刻、体力、记忆或剩余额度会改变后续结果或排名，应把相关差异纳入键。无法确认合并安全时，省略该参数。

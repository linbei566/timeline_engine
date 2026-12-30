# 自动检查结局、死路和错过的时间窗口

[末班船示例](../cmd/story_check/main.mbt)里，船在 08:05 开。直接走大路要七分钟。先去看路牌，读地图，再走近路，反而能在 08:04 上船。运行下面的命令，第一行 JSON 是检查报告。

```sh
moon run cmd/story_check --target js --release
```

| 声明的结局 | 结果 | 首条证据 |
|---|---|---|
| `aboard` | 可达 | 节点 3，08:04 走近路赶上船 |
| `missed` | 可达 | 节点 4，08:07 走大路错过船 |
| `cancelled` | 在这套故事规则下不可达 | 所有选项都已检查，没有取消航班的结局 |

读过地图仍走大路会在 08:08 到达。因此报告里只有一条 `missed` 结局记录，时间窗口检查却有两次命中，`count == 2`。检查还确认，所有走近路的角色都记得地图上的信息。

## 在已有推演上检查

[普通推演](simulation.md)和[带记忆的推演](informed.md)都提供 `verify`。可以在任意一次 `step()` 后检查，或等 `run()` 完成。检查不会推进推演。下面沿用示例里的 `sim` 和 `late`。

```moonbit
let report = sim.verify(
  ["aboard", "missed", "cancelled"],
  certified=true,
  checks=[
    Invariant("shortcut requires a map", n =>
      n.step != Some(Act(Do(Shortcut))) || n.world.memories.contains("path")),
    MissedWindow("08:05", n => n.world.world == Pier && late(n.clock)),
  ],
).unwrap()
println(Json(report).stringify())
```

- `Invariant(name, holds)` 在条件为假时报告问题。睡眠、等待、跳转等操作完成后的中间状态也会被检查。
- `MissedWindow(name, missed)` 在条件为真时报告问题。宿主决定截止时刻是否包含在窗口内、在哪个地点检查、需要哪些前置事实。检查只看已经到达的节点。一次操作跨过的中间事件若会影响判定，需要规则把事实保存在世界或记忆里。
- 每个检查覆盖根节点、中间节点、终点、合并节点和被截断的节点。每个失败的检查在 `violations` 中占一项，保存名称、首个命中编号 `id`、命中节点数 `count` 和窗口标记 `missed_window`。检查器应保持确定。可变数据需要按照推演入口的约定提供深拷贝。
- `sim.path(id).unwrap()` 返回实际到达该节点的操作序列。普通路径用 `source.try_plan(steps)` 验证，带记忆的路径用 `@sim.try_informed(source, steps)` 验证。报告只存节点编号，导出 JSON 无需序列化世界或动作。需要日后复现时，另存起点和路径，或保留对应的推演。

## 什么时候可以判定不可达

`endings` 按声明顺序排列，重复标签只保留第一次。`undeclared` 按首次出现的顺序列出意料之外的结局。

| `status` | 含义 |
|---|---|
| `Reachable(id)` | 已经有可重放的路径，即使其他分支还没完成 |
| `Unknown` | 暂时没有证据。可能还在搜索、触及上限、发生错误，或宿主没有确认覆盖范围 |
| `Unreachable` | 在宿主明确确认的范围内已穷尽搜索，仍未出现这个标签 |

**默认 `certified=false`。** 只有当宿主确认所给选项覆盖全部相关行为，并且合并的状态对结局、检查条件和后续合法操作都等价，才能传入 `certified=true`。例如只保留最早抵达者可能适合寻找最快路线，却会丢失误船的证据。使用 `ByTime` 时还要确认需要检查的路径不依赖回拨。

`complete` 仅在已确认范围且 `summary.status == Exhausted` 时为真。它表示覆盖完整，仍可能存在违规或死路。`cuts` 给出被截断的节点。`failure` 记录推演本身的错误。如果紧凑历史在检查期间重放失败，`verify` 会直接返回 `Err`。省略 `checks` 时只读图和元数据，无需重放世界。

## 区分死路和闭环

- `dead_ends` 包含标签为 `"dead-end"` 的终点以及所有选项都被拒绝的节点。`Options([])` 会生成这个标签。`rejected_only` 单列后者，它们没有终点标签。在途操作算作有效出路。按时间推演失败时可能丢弃在途操作，此时报告会保守地省略拒绝推断。
- `closed_loops` 只在 `complete` 时检查。实现将合并边接回代表节点，用非递归的强连通分量算法找出有环且没有成功出口的区域。自环也算，有退出选项的循环不会列入。没有状态合并时图是树，靠深度限制停止的重复路径只能标为截断。
- 每个闭环的 `members` 列出代表节点，`id` 指向一条合并边。用 `sim.path(sim.node(id).unwrap().parent.unwrap())` 到达这条边的起点，再依次追加 `cycle` 中每个编号所对应的 `sim.node(edge).unwrap().step.unwrap()`，即可重放一圈。回到的是按宿主合并规则等价的状态。

[查看实现](../simulation/verification.mbt) · [查看全部 512 种三节点图、长环和中断测试](../simulation/verification_test.mbt)

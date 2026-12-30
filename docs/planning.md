# 同一个正午，为什么一棵花活了，另一棵枯了？

温室的开阀动作需要 5 分钟。第二天正午检查湿度，第三天正午结算存活。两条分支都有相同的两个事件 ID，光看 ID 无法解释结果。先用 `search_plan` 试走，再用 `try_plan` 复现成功路径和晚一分钟的路径，最后用 `first_event_difference` 找到两次检查的不同结果。

## 用浏览器复现

[在线试玩](https://linbei566.github.io/timeline_engine/lab.html) · [温室实机截图](lab-preview.png) · [Wasm-GC 离线版](https://github.com/linbei566/timeline_engine/releases/download/v0.6.0/maze-demo-wasm.html) · [JS 离线版](https://github.com/linbei566/timeline_engine/releases/download/v0.6.0/maze-demo.html)

如果使用本地源码，运行以下命令。

```sh
node scripts/build-web.mjs --release
node scripts/check-lab.mjs
node scripts/serve-web.mjs
```

打开 [温室实验室](http://127.0.0.1:4173/lab.html)，展开「推演最晚开阀时间」。切换同分钟顺序只更新实验结果，页面上方的 A、B 始终保留原规则和各自的历史。

### 查看所有开阀时刻

彩条从 11:30 到 12:00，每格代表一个开始时刻。绿色实心格表示存活，橙色斜纹格表示枯萎。初始选中最晚能存活的一格。移动鼠标、触碰或拖动彩条，可以查看该分钟开始开阀的完成时间和次日湿度。键盘聚焦后用方向键逐分钟移动，Home 和 End 直接跳到两端。

| 同分钟顺序 | 存活 | 枯萎 | 最晚能存活的开始时间 |
|---|---:|---:|---|
| 先检查湿度 | 25 | 6 | 11:54 |
| 先完成开阀 | 26 | 5 | 11:55 |

温室和[流光迷宫](http://127.0.0.1:4173/maze.html)使用同一个 [`simulation` 包](../simulation/simulation.mbt)。温室的 [`lab_enumerate`](../web_bridge/lab_search.mbt) 在独立会话中调用 `@sim.start`，再调用三次 `step()`，每次广度优先推进一层。第一层分别等待到 31 个开始时刻，第二层执行开阀，第三层等到 4 月 3 日正午结算。31 条路径共尝试 93 步。这里省略 `state_key`，以便保留所有到达相同结果的不同路径。

桥接层检查遍历状态为 `Exhausted`，再用 `terminal_ids()`、`node(id)` 和 `path(id)` 还原每个起点的路径与结局。返回值中的 `start`、`completed`、`latest` 是从 4 月 1 日 08:00 起算的分钟偏移。前端按路径的真实结果着色，并核对最晚成功时刻与下面的单独搜索一致。

### 只寻找最晚开阀时间

| 同分钟顺序 | 最晚开始 | 完成 | 尝试时刻数 | 操作数 |
|---|---|---|---:|---:|
| 先检查湿度 | 11:54 | 11:59 | 7 | 21 |
| 先完成开阀 | 11:55 | 12:00 | 6 | 18 |

在每一种规则里，把最晚可行的开阀时刻再推迟 1 分钟。两条路径首次出现不同事件摘要的时间都是 4 月 2 日 12:00。准时的湿度从 30 变成 70，晚一分钟的降到 5。第二天两边各加 20，得到 90 和 25。事件 ID、时刻相同，检查时的阀门状态不同。

[可运行实现](../web_bridge/lab_search.mbt)从 12:00 倒着列到 11:30。每条路径依次等待、开阀、等到次日正午。所有比首个成功时刻更晚的候选都已经跑过，无需假设成功条件随时间单调变化。顺序来自宿主，引擎没有硬编码开阀时间。

## 在自己的世界中搜索

以下片段接续[接入指南中的花园规则](guide.md#花园规则)。在 `garden_test.mbt` 中创建 `eng` 后、第一次跳转前插入。

```moonbit nocheck
let search = eng.search_plan(
  fn(clock, world) {
    if world.bloomed {
      Reached
    } else if clock.current_time >= check_at {
      Choices([])
    } else {
      let left = check_at.to_epoch_minutes() - clock.current_time.to_epoch_minutes()
      if world.watered {
        Choices([WaitMinutes(left.to_int())])
      } else {
        Choices([WaitMinutes(left.to_int()), Act(Water)])
      }
    }
  },
  max_depth=3,
  max_steps=12,
).unwrap()
if search.status == Found {
  let trial = eng.try_plan(search.steps).unwrap()
  let difference = eng.first_event_difference(trial).unwrap()
  ignore(difference)
}
```

- 每次调用都会从 `fork()` 得到的独立会话开始。已用次数、剩余秒数和记忆会继承。
- `history_epoch` 是当前会话的历史修订号。即使源会话已经回拨，`search_plan` 的初始回调和 `try_plan` 的新分支都从 0 开始。推演内部沿每条路径累计成功回拨次数，探索备选走法时不重置。源会话的存档、上次报告、历史修订号和加速统计不变。试走会调用宿主的真实回调，回调应当纯净，避免在里面写数据库、播放音效或发消息。
- 回调拿到当前时钟和独立世界快照。返回 `Reached` 表示达标，`Choices([])` 表示走到死路。其余情形给出有序选择，支持 `Act(a)`、`WaitMinutes(n)`、`WaitSeconds(n)`、`JumpToDate(d)`、`JumpToTime(t)`。精确跳转仍需启用 `minute_jumps`。整个搜索结束之前，宿主应保持已返回的数组和行动载荷不变。
- 引擎按顺序深度优先探索，末个候选可直接复用当前分支。显式栈避免长路径耗尽调用栈。搜索不会合并表面相同的世界，历史、记忆、跳转额度可能不同。多分支路径会保留祖先会话和候选表，频繁写长历史时仍有复制成本。
- `max_depth` 限制单条路径上的操作数。`max_steps` 限制所有尝试的总操作数，包括被拒绝的操作。负值按零处理，初始状态也会检查目标。单步可能触发多个事件，若需控制事件量，请同时约束推进跨度和 `max_events_per_minute`。
- `attempted` 包含被拒绝的尝试。`rejected` 和 `last_rejection` 记录被拒数及最后原因。所有 `ActionRejected`、`ArrivalBlocked`、`SameDayRejected`、`BeforeOrigin`、`AfterMaxDate`、`NoJumpsRemaining`、`NegativeDuration` 均按该候选走不通处理。事件冲突、事件预算超限等其他错误直接返回 `Err`。单独调用 `try_plan` 时，任一步失败都会返回原始错误并丢弃新分支。

| 状态 | 能得出的结论 |
|---|---|
| `Found` | 找到首条成功路径。初始状态就达标时，`steps` 为空。搜索顺序决定结果，不保证最短 |
| `Exhausted` | 宿主提供的可达候选均已检查，范围以外的走法仍未知 |
| `DepthLimit` | 至少有一条路径达到深度上限，尚有选择未经检查 |
| `StepLimit` | 总尝试次数用尽时还有待尝试的选择。若两种限制同时发生，报告这一项 |

例如，初始节点仍有可选操作，`max_depth=0` 且 `max_steps=0` 时会得到 `StepLimit`。两个上限都为 1 时，若第一步成功后仍有选择，同样返回 `StepLimit`，无论根节点是否另有候选。最后一步刚好达标仍返回 `Found`，所有路径都到达真正的终点且没有被截断的选择则返回 `Exhausted`。

## 如何解释事件差异

`trace_events()` 从起点重放当前保留的行动，按触发顺序返回 ID、时间和摘要。已撤销的事件不会出现。普通读档、回拨与快照依旧无需保留完整诊断日志。

`first_event_difference(other)` 先检查分支兼容性，再完整重放两条历史，返回第一个不同位置，索引从 0 开始。一侧提前结束时，对应值为 `None`。两边事件记录相同返回 `Ok(None)`。若要比较行动、记忆计数或最终世界，仍可使用 `diff`。完整日志占用的空间与两条活动历史的事件总数成正比。

摘要由业务规则提供，未写入摘要的变化可能无法通过日志发现。第一处可见差异是调查的起点。温室还额外固定了其他条件，只调整开阀时刻，并在同一规则下重新试走，才把变化和操作联系起来。

[搜索与回溯测试](../planning_test.mbt) · [跨分支隔离](../fork_parity_test.mbt) · [网页验证](../scripts/check-lab.mjs)

## 推演成本

```sh
moon run cmd/bench_pages --target js --release
```

[推演基准](../cmd/bench_pages/search.mbt)先在有 16,384 个整数的世界中完成 32 次行动，再搜索四层，每层有四个选择，每步改动一个格子。遍历完 4 + 16 + 64 + 256 = 340 条边后，应返回 `Exhausted`。每次决策都核对格子之和与行动数，结束后检查源会话。只计搜索本身，轮换五种配置的先后顺序，预热 2 轮，取其后 7 轮的中位数。

Windows x64、Node 24.16.0、MoonBit 1.0.0-rc3+59b6157b9，JS Release 本机实测。表中统计 `clone_world_deep` 调用次数。完整重放通过 `initial_world` 重建世界，克隆次数为零仍会分配内存。

| 世界存储 | 加速和检查点间隔 | 340 步耗时 | 克隆调用 |
|---|---|---:|---:|
| 平铺 | 未启用加速 | 143.448 ms | 0 |
| 平铺 | 加速，间隔 0 | 366.634 ms | 1,957 |
| 平铺 | 加速，默认间隔 32 | 368.210 ms | 1,957 |
| 分页 | 加速，间隔 0 | 3.026 ms | 1,957 |
| 分页 | 加速，默认间隔 32 | 3.860 ms | 1,957 |

在这组短历史中，重复复制整张平铺数组的成本超过重放便宜行动的成本。使用[分页数组](paged-world.md)后，写入才会分离受影响的数据页。对于频繁修改全表、历史很长或行动本身很昂贵的规则，应分别测量。相同基准在修复前的开发版上，默认间隔要调用 2,213 次世界克隆。现在根分支和 255 个备选分支创建时都跳过了未使用的初始检查点，减少 256 次克隆。

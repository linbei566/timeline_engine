# 步数最少的路线，会最早到吗？

08:00 出发，坐船一步就到，耗时 60 分钟。步行要走五段，每段 5 分钟，消耗 1 点体力。出发时有 10 点体力。想赶上 08:30 的车就走路，想保留体力就坐船。

| 路线 | 步数 | 到达 | 剩余体力 |
|---|---:|---:|---:|
| 坐船 | 1 | 09:00 | 10 |
| 步行 | 5 | 08:25 | 5 |

在当前源码根目录运行[过河示例](../cmd/routes/main.mbt)。本页的时间排序、结局评分和可选历史策略需要 v0.5.2 或更新版本。

```sh
moon run cmd/routes --target js --release
```

```console
ByDepth  Boat x1 at 09:00 -> Walk x5 at 08:25
ByTime   Walk x5 at 08:25 -> Boat x1 at 09:00
Earliest  Walk 25 min, Boat 60 min
Most HP   Boat 10 HP, Walk 5 HP
1024 legs, replay verified. Retained worlds  Full=1025  PathsOnly=1  Every(8)=128
```

## 先决定何时看到一个分支

- 默认 `order=ByDepth` 按操作次数逐层展开，可以回拨。第一层就能看到坐船抵达的结局。
- `order=ByTime` 按引擎执行后的实际时刻推进，精确到秒。第一次 `step()` 只看到 08:05 的行人。船还在途中，`in_flight()` 返回 1。等到 09:00 才给船分配节点编号、检查合并条件、判断结局并评分。

[时间队列](../simulation/time.mbt)按到达时间和尝试顺序排序。一次 `step()` 先尝试当前待展开节点的所有选项，再返回队列中最早时刻的一批结果。零耗时操作可以在下一批继续停留于同一秒。时间倒退会破坏这个顺序，实际落点早于出发时刻的操作按 `ArrivalBlocked` 计一次拒绝。需要比较回到过去后的分支时用 `ByDepth`。

两种顺序都受 `max_depth` 和 `max_steps` 约束。尝试时就扣除一步预算。预算耗尽后，队列中已经成功的操作仍会陆续抵达。只要 `summary().status == Running` 就继续推进，或调用 `run()` 跑到结束。后者省去为调用方生成每批节点的开销。待展开编号由 `frontier_ids()` 返回，`summary().live` 还包括在途数量。

## 再决定哪条路线更好

[评分器](../simulation/ranking.mbt)只为已抵达且没有被合并的终点打分，包括起点即结局的情况。最先看到的结果可以在稍后被替换。

| 配置或结果 | 含义 |
|---|---|
| `Goal(score)` | 达成目标，优先于所有备选 |
| `Fallback(score)` | 没有达成目标时，可按距离、剩余体力等比较的备选 |
| `Ignore` | 这个结局不参与排名 |
| `Minimize` / `Maximize` | 同类中选分数最低或最高的。分数相同时先比步数，再比节点编号，均取较小者 |
| `best()` / `ranked()` | 当前第一名或前 K 名。没配置评分、没有候选或 `limit <= 0` 时返回 `None` 或空数组 |

**先看 `complete`，再看 `goal`。** 只有 `Exhausted` 的结果才标记为完整。搜索仍在进行、预算截断或引擎报错时，即便找到了可行方案，也只能说它是目前最佳。最优范围取决于宿主给出的选择与合并规则。若要按体力比较两条路径，不能仅凭终点位置把它们合并。想比较所有路线可以省略 `state_key`。

下面用内置温室复现同一个选择问题。立即开阀需要 5 分钟，先等 10 分钟再开阀需要 15 分钟。只等 1 分钟就放弃的分支虽然最早结束，却没有完成任务。把导入和测试分别保存为 `moon.pkg` 和 `valve_rank_test.mbt`。

```moonbit
import {
  "linbei566/timeline_engine/simulation" @sim,
  "linbei566/timeline_engine/examples/greenhouse" @gh,
} for "test"
```

```moonbit
///|
test "fastest successful opening" {
  let game = @gh.start_greenhouse_session()
  let start = game.clock_status().current_time.to_epoch_minutes()
  let wave = @sim.start(
    game,
    fn(clock, world) {
      if world.valve_open {
        Terminal("已开阀")
      } else {
        match clock.current_time.to_epoch_minutes() - start {
          0L => Options([WaitMinutes(10), WaitMinutes(1), Act(OpenValve)])
          10L => Options([Act(OpenValve)])
          _ => Terminal("放弃")
        }
      }
    },
    max_depth=2,
    max_steps=4,
    order=ByTime,
    history=PathsOnly,
    clone_world=Some(@gh.clone_greenhouse_world),
    ranking=Some({
      objective: Minimize,
      limit: 3,
      score: fn(node) {
        let cost = node.clock.current_time.to_epoch_minutes() - start
        if node.world.valve_open { Goal(cost) } else { Fallback(cost) }
      },
    }),
  ).unwrap()
  ignore(wave.step().unwrap())
  let early = wave.best().unwrap()
  assert_false(early.complete)
  assert_false(early.goal)
  assert_eq(wave.run().unwrap().status, Exhausted)
  let best = wave.best().unwrap()
  assert_true(best.complete && best.goal)
  assert_eq(wave.ranked().map(p => p.score), [5L, 15L, 1L])
  assert_eq(best.steps, [Act(OpenValve)])
  let replay = game.try_plan(best.steps).unwrap()
  assert_eq(replay.world_snapshot(), wave.node(best.id).unwrap().world)
  assert_false(game.world_snapshot().valve_open)
}
```

## 最后决定保留多少历史

[历史策略](../simulation/history.mbt)控制已访问节点的世界如何保留。三种策略都记录父节点、操作、时钟和状态。`path(id)` 只沿父节点还原路径，不需要读取世界。排名另用一个最多容纳 K 条记录的堆，每次更新至多花费 O(log K)，读取排名时才还原路径。

| 策略 | 1,024 次连续操作后保留的快照或回放起点 | 查看第 1,023 步需要重新执行的操作数 |
|---|---:|---:|
| `Full`（默认） | 1,025 | 0 |
| `PathsOnly` | 1 | 1,023 |
| `Every(8)` | 128 | 7 |

`Every(k)` 在根和深度为 k 的倍数、实际开始展开的节点保留独立会话。终点无需单独保存。从最近的会话回放至多 k 步，k 不为正时等同于 `PathsOnly`。回放仍要执行游戏规则，包括事件与回拨。规则应保持确定，读取历史不会再次调用选择、合并或评分函数。`try_node(id)` 可区分无此节点的 `Ok(None)` 和回放失败的 `Err(error)`，`node(id)` 在这两种情况下均返回 `None`。

`retained_worlds()` 只统计历史快照与回放起点。当前待展开和在途分支另占空间。每个回放起点还保留行动记录和记忆，单一路径长为 d 时，等间隔保存的行动前缀合计可能达到 O(d²/k) 个引用。小世界、长历史或频繁读取时先试 `Full`。世界很大、只取最优路径时先试 `PathsOnly`。偶尔回看中间节点再考虑 `Every(k)`。

[查看历史内存实测](VERIFICATION.md#推演历史的内存实测) · [返回推演 API](simulation.md) · [独立枚举 256 条路线](../simulation/route_oracle_test.mbt) · [历史策略测试](../simulation/history_test.mbt)

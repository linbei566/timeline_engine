# 最少改几步，才能赢下赌约？

[时间胶囊示例](../cmd/capsule/main.mbt)里，角色读过同桌的公开胶囊，带着记忆回到 2012 年，却把答案写成了「西瓜」。锁定往返、观察、封存、打赌和重逢六步，只允许修改答案。把第四步换成「芒果干」，十四年后请喝冰可乐的人就变成了同桌。

在仓库根目录运行 `moon run cmd/capsule --target js --release`。[共享求解函数](../internal/capsule/story.mbt)从[带记忆的推演](informed.md)取出输掉赌约的完整路径 `baseline`，再用同一个起点 `source` 搜索。下面沿用示例中的 `clones`，让搜索和回放共用同一份拷贝设置。

```moonbit
let search = @sim.minimum_rewrite(
  source,
  baseline,
  fn(_, clock, k) {
    match decide(clock, k) {
      Options(steps) => steps
      Terminal(_) => []
    }
  },
  (_, k) => k.world.cola_debt == DeskMateOwesPlayer,
  protected_slots=[0, 1, 2, 4, 5, 6],
  max_steps=16,
  clones~,
).unwrap()
guard search.complete && search.best is Some(plan) else {
  abort("尚未证明有最优方案")
}
let replay = @sim.try_informed(source, plan.steps, clones~).unwrap()
```

`plan.changed == [3]`。**位置从 0 开始计数**，按升序排列。对照 `baseline[3]` 和 `plan.steps[3]` 就能看到具体改动。重放执行整条路径，包括未修改的操作和回拨，原会话保持不变。

## 指定能改什么

- 保存原操作序列 `Array[PlanStep[Move[A,O]]]` 和对应起点。活跃行动记录会遗漏等待、观察和已撤销的操作。如果角色已经知道答案，可以把回拨后的会话作为 `source`，只传入从该时刻开始的那段操作。搜索继承当时的记忆、秒数余量和剩余跳转次数。
- 每个位置先试原操作。宿主用 `alternatives(位置, 时钟, 知识快照)` 按当前世界和记忆给出可替换的操作。与原操作相等的候选会跳过。受 `protected_slots` 保护的位置只执行原操作，重复或越界的编号忽略。固定操作仍会受先前改动影响，可能失败。
- 长度固定，只计算替换的位置数，不插入或删除操作。整条路径执行完才判断目标，空路径直接判断起点。原路径达标就返回零处改动。要找另一种结局，应让目标条件排除原结局。
- 规则和回调应保持确定，操作的 `Eq` 要能区分不同输入。可变数据按引擎约定配置深拷贝。搜索和回放都可以复用 [`CloneHooks`](informed.md#启动和恢复共用一份拷贝设置)。

## 判断结果是否最优

| `complete` | `best` | 可得结论 |
|---|---|---|
| `true` | `Some(plan)` | 在给定位置和候选范围内改动最少 |
| `true` | `None` | 给定范围内无解 |
| `false` | `Some(plan)` | 已有可重放的方案，可能还有更优解 |
| `false` | `None` | 预算耗尽，尚未找到方案 |

[搜索实现](../simulation/rewrite.mbt)用显式栈做深度优先搜索。先保留原操作，保证改动数相同时优先保留更长的原始前缀，再按候选顺序取最先找到的方案。前缀按操作个数比较，与经过的游戏时间无关。已改动的位置数不会减少，因此达到当前最佳成本的其他分支可以直接剪掉。搜索不合并历史，最坏情况下路径数量随可修改位置数指数增长。

`max_steps` 限制所有分支累计尝试的操作次数，负值按零处理。原操作和被拒绝的操作都计入 `attempted`。普通拒绝只淘汰当前选项，可查看 `rejected` 和 `last_rejection`。事件编号冲突等引擎故障直接返回 `Err`。最后一步刚好完成证明时，`complete` 仍为 `true`。

[查看独立枚举、预算截断和回拨重放测试](../simulation/rewrite_test.mbt)

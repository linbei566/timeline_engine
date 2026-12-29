# 周期日程、动态事件与分支对比

## 先让同一棵植物经历两种结果

在仓库根目录运行以下命令，打开 [时间线实验室](http://127.0.0.1:4173/lab.html)。

```sh
node scripts/build-web.mjs --release
node scripts/check-lab.mjs
node scripts/serve-web.mjs
```

1. 初始 A 在 11:55 开阀，B 在 11:54 开阀。操作需 5 分钟，同分钟先处理自动事件。前者错过正午检查，次日湿度为 25，后者为 90。
2. 选 A，预览 4 月 2 日 11:54。检查将撤销的行动和事件，确认前，B 和 A 均应保持原状。
3. 确认跳转，开阀，再确认前跳到最终结算。A 和 B 均应存活。即使世界结果相同，重做的行动也可能拥有不同序号。
4. 用 A 覆盖 B，确认后两份历史一致。随后只在一条分支上回拨，检查另一条分支保持不变。
5. 一万次行动测试在新建的整数世界里执行，验证回拨 100 分钟后留下 9,900 次行动且命中检查点。浏览器仅显示本机单次耗时。正式基准单独运行。

[演示桥接](../web_bridge/lab.mbt)使用 [greenhouse](../examples/greenhouse/greenhouse.mbt) 的世界规则，第二天检查由限定日期的周期规则提供，第三天结算为固定事件。[页面](../web/lab.js)负责选择分支、展示和计时。刷新重建示例，两条分支都不写游戏存档。

## 选什么事件源

| 需求 | 接入方式 | 调度成本与约束 |
|---|---|---|
| 已知的固定事件 | `static_events` | 建表排序，窗口内按序推进 |
| 每天、每 N 天、每周、每月 | `recurring_rules` | 直接定位到窗口下界，每条规则至多一个待触发项 |
| 会因世界状态改变的事件 | `StoryRules.scheduled_events` | 默认每次重新查询并检查整张候选表 |
| 大量候选在若干次状态变更之间保持稳定 | 额外传入 `dynamic_revision=Some(key)` | 同一轮扫描内，连续相同版本共用一次排序结果 |

### 惰性周期

传给 `start`、`try_start`、`load` 的参数都是可选的。也可以用 `validate_rules_and_events` 在启动前校验规则。示例沿用 README 的花园规则。

```moonbit nocheck
let noon : @timeline_engine.RecurringRule[GardenEvent] = {
  rule_id: "garden.noon",
  pattern: Daily,
  start_date: rules.origin.date(),
  end_date: rules.max_date,
  hour: 12,
  minute: 0,
  payload: fn(_) { NoonCheck },
}
let game = @timeline_engine.TimelineEngine::start(
  rules, recurring_rules=[noon], minute_jumps=true,
)
let alternative = game.fork().unwrap()
ignore(alternative.act(Water).unwrap())
let delta = game.diff(alternative).unwrap()
assert_eq(delta.right_actions.length(), 1)
```

- 实际窗口为规则日期范围与 `(origin, max_time]` 的交集。省略 `max_time` 时截止到最后一天结束。规则允许跨越会话边界。规则名必须非空且唯一，所有形如 `规则名@YYYY-MM-DD HH:MM` 且时间合法的 ID 均保留给该规则，即使那天跳过也不能用于其他事件。含 @ 的规则名按固定长度的时间后缀识别。
- [日期定位](../recurrence_seek.mbt)按起始日校准隔日相位，周规则冻结去重后最多检查七天。月末按原始日号计算，夹到二月底后下个月仍可回到 31 日。绑定时复制规则表和星期集合。
- [调度器](../schedule.mbt)在一次扫描的首个非空窗口定位每条规则，用标准库优先队列按分钟、完整 ID 取最早项目，和静态、动态候选逐条比较。单分钟预算检查通过后才运行选中规则的载荷工厂。下一条可取消事件始终依据更新后的世界决定。
- 对 R 条规则，额外待处理空间为 O(R)。每次新扫描需定位 R 条规则，之后每次消耗一项更新一次堆，均摊 O(log(R+1))。该成本之外还要计入世界更新、其他事件源、保留的触发历史与本步报告。跨越一百年的跳转仍须结算经过的每次事件。需要限制单次输出时由宿主限制跳转窗口，或用原来的 `generate_recurring_events` 显式指定展开上限。
- `static_event_count()` 只数已绑定的静态条目，`recurring_rule_count()` 数规则，`fired_events_snapshot()` 读取当前时间线上已触发的全部 ID。

### 动态日程版本键

例如世界有 `schedule_version : Int64`，可以传 `dynamic_revision=Some(fn(w) { w.schedule_version })`。每次新增、取消、改期或修改载荷时必须更新这个版本号。键和事件工厂都要纯净、确定，不得依赖外部可变状态。

相邻版本相等即承诺事件表的 ID、时间和载荷不变。引擎仍会跳过已执行 ID，保留尚未入窗的候选。版本改变时重新检查全部 ID，复制有效候选并排序。排序和游标仅在当前事务内复用，预览、读档、分支和下一次操作均独立。无法保证版本契约时请省略该选项。每步都改期的场景使用默认扫描通常更合适。

### 分支独立性与存档

[分支实现](../branch.mbt)的 `fork()` 继承当前世界、行动、时间、剩余秒数、记忆和已用次数。新会话的历史修订号、上次报告和加速统计从头开始。分支间只共享只读调度配置和纯回调。含可变容器的载荷要提供对应的深拷贝钩子。

`a.diff(b)` 在兼容的规则下返回隔离的世界与分钟时间、记忆数量、完整行动记录的最长共同前缀长度、各自的不同后缀和仅在一边出现的事件 ID。集合差按 ID 判断，沿各自触发顺序输出。两边都有相同 ID 但结果不同时，请查世界字段。数值相同的行动序号并不能证明记录相同。对比需要遍历历史并生成快照，建议按需调用。

v2 存档结构保持不变，每条分支独立保存。宿主应为日程和规则变更更新 `rules_version`，读档时重新绑定相同规则。回放游标、堆和缓存不入档。分支命名、持久化与是否允许切换由宿主管理。

## 可复现的测量

```sh
moon run cmd/bench_schedule --target js --release
```

[基准源码](../cmd/bench_schedule/main.mbt)在同一进程交替执行两种模式，各预热 2 轮，取 7 轮中位数。Windows x64，Node 24.16.0，MoonBit 1.0.0-rc3+59b6157b9。以下是一次运行，时间只适用于此负载。

| 工作负载 | 原路径 | 新路径 | 确定性计数 |
|---|---:|---:|---|
| 2000–2099 每天正午，启动并进入第一周 | 25.425 ms | 0.069 ms | 载荷构造 36,525 → 7 |
| 2,048 个逆序候选，第 1,024 次触发后替换最后一项 | 658.204 ms | 1.713 ms | 跳转内日程查询 2,049 → 2 |

第一项包含展开和建表，第二项只计跳转。每次检查最终世界、调用计数和事件数量，第二项另验每一条事件 ID 与时刻。可查阅[日历定位对照](../recurrence_seek_wbtest.mbt)、[三路调度与冲突回滚](../lazy_parity_test.mbt)、[分支隔离](../branch_test.mbt)和[网页验证](../scripts/check-lab.mjs)。

# MoonBit 黑客松 · 申报与验收

[返回首页](../README.md) · [安装与使用](guide.md) · [完整测试与复现命令](VERIFICATION.md) · [版本记录](../CHANGELOG.md)

## 先看两个例子

- 在[流光迷宫](https://linbei566.github.io/timeline_engine/maze.html)选择「大型」和「限时闸门」，保留种子 `2130`。把关闸时间从 119 分钟改成 118 分钟，原本能过的第一条路线也会被挡住。见[分支与事件的对应关系](maze.md)。
- 在[温室](https://linbei566.github.io/timeline_engine/lab.html)展开「推演最晚开阀时间」，切换正午的结算顺序，观察 11:55 开始的行动如何改变结果。见[逐分钟对照](planning.md)。

## 验收入口

| 项目 | 证据 |
|---|---|
| MoonBit 实现与工具链 | [根包](../moon.pkg)、[推演子包](../simulation/moon.pkg)和[固定编译器版本的工作流](https://github.com/linbei566/timeline_engine/blob/main/.github/workflows/stable_check.yml) |
| 公开源码与开发记录 | [提交历史](https://github.com/linbei566/timeline_engine/commits/main/) · [变更记录](../CHANGELOG.md) |
| 核心行为 | [实现对照](#申报目标与实际交付) · [设计及边界](DESIGN.md) |
| 安装、使用和复现 | [README](../README.md) · [从 ZIP 接入](guide.md#用本地-zip-接入) · [自定义规则](guide.md#花园规则) |
| 自动检查、构建和测试 | [GitHub Actions](https://github.com/linbei566/timeline_engine/actions/workflows/stable_check.yml) · [源码包回归](../scripts/check-archive.mjs) |
| 可运行示例 | [三项原始场景](#三个申报场景的验收结果) · [班级沙盒](https://linbei566.github.io/timeline_engine/) · [班级截图](demo-preview.png) · [迷宫](maze.md) |
| 核心路径覆盖 | [完整验证记录](VERIFICATION.md) · [复测输出](evidence/release-guards-v050.log) |
| 包发布 | [Mooncakes](https://mooncakes.io/docs/linbei566/timeline_engine) · [v0.5.1](https://github.com/linbei566/timeline_engine/releases/tag/v0.5.1) |
| 许可证 | [Apache-2.0](../LICENSE) · [模块声明](../moon.mod) |

### 申报目标与实际交付

本项目申报 MoonBit 工具库方向。三个申报场景共用同一套时间线引擎，剧情、经营规则和结算条件都在示例模块中定义。

| 申报目标 | 可验证的行为 | 实现与测试 |
| --- | --- | --- |
| 游戏公历与时钟 | 校验闰年和非法日期，跳转日期时保留时分，分段推进时累计不足一分钟的秒数。 | [公历](../calendar.mbt) · [时钟测试](../engine_test.mbt) |
| 行动记录与事件调度 | 跨日推进只结算经过的事件，策略决定同分钟行动与事件的先后顺序。 | [调度与重放](../replay.mbt) · [顺序测试](../engine_test.mbt) |
| 回溯与三层数据隔离 | 回溯时截断失效行动并重算世界，角色保留本次人生的记忆。网页端单独保存跨档攻略，读档不会覆盖它。 | [引擎](../engine.mbt) · [攻略存储](../web/guide_store.js) · [跨档测试](../scripts/check-bridge.mjs) |
| 操作失败时原子回滚 | 改日期或执行耗时行动时先试算。若规则拒绝操作，时钟、世界和跳转次数保持不变。 | [事务实现](../engine.mbt) · [回滚测试](../engine_test.mbt) |
| 存档读写与历史复核 | 读档时核对版本、跳转配额和策略，重放行动并检查历史约束。校验只覆盖部分可证明不可达的状态。 | [读档校验](../save_load.mbt) · [边界测试](../v030_test.mbt) |
| 网页接入、自动化验证与发包 | 三个演示共用一份 MoonBit 实现，可切换 [Wasm-GC 和 JavaScript](web-backends.md)。CI 在多个后端运行测试，开发者可从 mooncakes.io 安装核心库。 | [JS 桥接](../web_bridge/bridge.mbt) · [CI](https://github.com/linbei566/timeline_engine/blob/main/.github/workflows/stable_check.yml) · [安装包](https://mooncakes.io/docs/linbei566/timeline_engine) |

### 三个申报场景的验收结果

| 场景与回归测试 | 第一次结算 | 回到过去改变选择后 |
| --- | --- | --- |
| [时间胶囊](../examples/time_capsule/time_capsule_test.mbt) | 角色问出答案后回溯。聊天记录消失，角色仍记得答案。封存“苹果”并打赌，2026 年同桌欠主角一瓶可乐。 | 改为封存“梨”，再到同一天，主角反欠同桌一瓶可乐。 |
| [温室浇水](../examples/greenhouse/greenhouse_test.mbt) | 第 1 天未开阀，跳到第 3 天，植物枯萎。 | 回到第 1 天开阀，再跳到第 3 天，植物存活。 |
| [小卖部账本](../examples/shop_ledger/shop_ledger_test.mbt) | 提价后未补货，第 10 天扣租后现金余额为 **−50**。 | 回到第 3 天调价并补货，同一结算期末现金余额为 **320**。 |

**v0.5.2 候选** · [过河示例](routes.md)展示相同步数预算下的不同路线与评分目标。[网页对照](web-backends.md)检查每一步状态、跨后端读档和不支持 Wasm-GC 时的启动行为。

**v0.5.1** · [通用 JSON 存档](save-json.md)在时间胶囊和班级沙盒中共用 v2 读写逻辑。温室演示如何用自动派生的行动与记忆类型存档。

**v0.5.0** · [温室推演](planning.md)自动寻找最晚的开阀时间，定位首次出现不同结果的事件。还可用[分页快照](paged-world.md)、[分支复制](scheduling.md#分支复制的实际成本)和[按工作量保存检查点](adaptive-checkpoints.md)降低试走和回拨开销。存档仍为 v2。

**v0.4.0** · [分钟跳转与只读预览](../jump.mbt)支持在同一天内回拨。温室案例展示了开阀相差一分钟如何改变结局。[长历史基准](rewind-benchmark.md)给出 12,000 条行动与 12,000 个事件下的实测和复现命令。

**申报范围外的扩展**包括[增量推进与回溯检查点](../acceleration.mbt)、[静态事件索引](../static_events.mbt)、[周期事件生成](../recurrence.mbt)和[记忆分桶去重](../replay.mbt)。第四个示例[班级沙盒](../examples/class_sandbox/class_sandbox_test.mbt)演示了玩家如何通过聊天改变未来事件。可按[复现步骤](VERIFICATION.md#一键本地复现命令)运行测试和网页演示。

---

### 第五个示例如何验证复用

[迷宫](../examples/maze/movement.mbt)和[温室](../web_bridge/lab_search.mbt)都调用 `@sim.start` 和 `step()`。迷宫按位置和持钥状态合并重复探索，到达出口时还区分进入方向。温室要逐项对比开阀时刻，因此保留每个候选。何时合并由示例决定，根包无需知道钥匙、阀门或植物的含义。

在 [18 组迷宫测试](../scripts/check-maze.mjs)中，独立的 JavaScript 广度优先搜索从通道数据重新计算最早抵达时间，逐层核对 MoonBit 输出。实测检查 72,273 个节点并回放 78 条路径。[温室测试](../scripts/check-lab.mjs)另核对两种顺序下的 62 个结果。[复现方法与边界](VERIFICATION.md#多分支推演验证)

### 审计发现与修复

| 独立复核 | 发现的问题 | 修复及回归证据 |
|---|---|---|
| Gemini | 超预算快照清空旧缓存，分支创建时重复拷贝，日程版本不变仍重复查询 | [先核预算、按需冻结、复用日程](VERIFICATION.md#检查点与分支修复)。同组测试由 9/14 提升到 14/14 |
| DeepSeek | ZIP 解压后自检失败，工作区可能复制旧文件，搜索双预算的返回值不一致 | [实包回归与搜索边界修复](VERIFICATION.md#候选包与搜索修复)。搜索由 5/7 提升到 7/7，解压后按接入指南配置并重新打包通过 |
| DeepSeek · v0.5.2 | 错版模块即使缺少零参数接口也能通过初始化，带参包装函数丢失参数个数 | [启动检查与双端回归](VERIFICATION.md#网页与交付修复)覆盖导出缺失、多余、参数个数错误及错误输入前后的状态 |
| Gemini · v0.5.2 | 本地清单包含测试提示词，双端失败时仍显示 JS 切换链接，班级沙盒出现单字折行 | [发布文件与页面回归](VERIFICATION.md#网页与交付修复)逐个核对交付文件，并测试重试路径和四种窗口大小 |

## Verified Usage Scenarios

All five examples live under `examples/` and share the same timeline core.

1. **High-Freedom 2012 Class Time Capsule Micro-Sandbox** (`examples/class_sandbox` — **Live Browser Demo**)
   - **Who uses it**: Narrative / time-loop / open-sandbox designers demonstrating emergent causality with zero quest rails.
   - **Inputs**: 5 contacts (`高二(3)班群`, `班长`, `死党`, `同桌`, `班主任`) × 5 orthogonal desktop verbs (chat, forward ANY message to ANY room including self-echo, window-nudge/poke, deploy Layer 2 future secrets, write multi-secret《2026 预言书》capsules + cola bet + free calendar jumping via `ClampToOrigin`), backed by 20 `v0.3.0` static/recurring events + 4 genuinely cancellable dynamic events.
   - **Verified results**: Forwarding a friend's private confession to the homeroom teacher genuinely cancels his 2026 dynamic confession event (absent from `fired_event_ids`); poking the teacher 3× schedules a dynamic homework raid that vanishes on rewind; stacking future secrets triggers a 2026 class uproar and naturally updates the zero-popup yellow desktop sticky note; `CalendarDate::weekday()` drives live weekday display (`2012-07-28 星期六` ↔ `2026-07-28 星期二`).

2. **Classic Time Capsule Choice Rewriting** (`examples/time_capsule`)
   - **Inputs**: Calendar jumps (2012 ↔ 2026), timed dialogue actions, read-only `observe(OpenCapsule)`, `0.1.0 -> 0.2.0` save migration, and frozen `v0.2.2` backward-compatibility save loading.
   - **Verified results**: Full backward compatibility with `v0.2.2` `format_version = 2` saves (`full_replays = 0` via E2); causality isolation guarantees memory alone never alters the world without concrete actions.

3. **Life Simulation / Multi-Day Scheduled Settlement** (`examples/greenhouse`)
   - **Inputs**: Valve toggling, waiting hours, and `v0.3.0` `static_events` multi-day moisture/settlement ticks.
   - **Verified results**: Skipping to Day 3 wilts the plant; rewinding to Day 1 and opening the valve saves it while remembering both timelines.

4. **Management Game / Deterministic Replay & Cashflow Auditing** (`examples/shop_ledger`)
   - **Inputs**: Restocking, dynamic pricing, and `v0.3.0` `generate_recurring_events(Daily)` + `static_events` (10 daily sales + 2 rent dates = 12 static events).
   - **Verified results**: Over-pricing triggers Day-10 bankruptcy; rewinding to Day 3 recovers cashflow deterministically with bit-identical ledger replay.

5. **Branching Maze** ([walkthrough](maze.md))
   - Each wave advances all live branches by one move. Merging preserves inventory and the direction of the final approach. Arrival records show the earliest outcome per retained state.
   - On the 65 × 39 map with seed 2130, the two approaches arrive at minutes 118 and 144. Moving the gate closure from minute 119 to 118 changes the first outcome from success to timeout.

## 相关 MoonBit 工具

本项目面向游戏内的时钟、行动历史和跨回溯记忆。对比其他库时，可以按所需能力选择。

| 任务 | 相关项目 |
|---|---|
| 日历、时区和时间解析 | `moonbitstack/moondate` |
| 事件溯源、视图与事件转换 | `moonrockz/eventing` |
| 持久化工作流与状态图 | `moonbitstack/moonstate` |
| 游戏实体、渲染与物理模拟 | `moonbitstack/moongame` |
| 游戏时间推进、回拨重放与分支推演 | `linbei566/timeline_engine` |

## 分工与致谢

- **Project Direction, Game Mechanics & Final Sign-Off**: `@linbei566`
- **[Codex](https://github.com/codex)** — 核心架构与性能优化、分钟跳转、周期调度、分支对比、温室调试页与回归验证
- **Gemini（Antigravity）** — 引擎核心与示例实现、高自由度微沙盒、网页桥接、前端持久化、自动化测试与基准工程
- **DeepSeek（Deepseek Harness）** — 独立参考模型黑盒模糊测试（10,240 组 / 53.2 万次随机操作）、极限历法边界挖掘与破坏性黑盒审计

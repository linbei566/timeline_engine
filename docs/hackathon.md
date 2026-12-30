# MoonBit 黑客松 · 申报与验收

[返回首页](../README.md) · [安装与使用](guide.md) · [完整测试与复现命令](VERIFICATION.md) · [版本记录](../CHANGELOG.md)

## 一分钟验收

**[▶ 十四年后，谁请可乐？](https://linbei566.github.io/timeline_engine/acceptance.html)**　[下载单文件离线版](https://github.com/linbei566/timeline_engine/releases/download/v0.6.0/acceptance.html)后双击打开。也可以[本地构建](guide.md#从源码重建网页)，或在源码根目录运行下面的命令。

```sh
moon run cmd/capsule --target js --release
```

| 操作 | 观察结果 | 验证的能力 |
| --- | --- | --- |
| 先选「西瓜」，去 2026 年读胶囊 | 得知同桌最爱吃芒果干 | 观察产生角色记忆 |
| 带着记忆回到 2012 年 | 教室与出发时相同，时钟回到 7 月 28 日 14:00，仍记得芒果干 | 世界回拨与记忆保留 |
| 保持默认设置，搜索最少改动 | 只替换七步中的第 4 步，重放后改由同桌请客 | 固定其他六步的等长改写与结局验证 |

**再试两种选择。** 在结果页点「修改限制」，锁住第 4 步再搜索，原答案不能改变，结果应为无解。点「换个答案再试」，选「芒果干」走完同样的流程，结果应为零步改动。下方测试会核对这三种情况。

```sh
moon test cmd/capsule --target js --release --deny-warn
```

[网页和命令行共用的 MoonBit 规则](../internal/capsule/story.mbt) · [断言](../cmd/capsule/main_wbtest.mbt) · [搜索边界](rewrite.md) · [两轮 AI 复核与可复跑用例](ai-validation.md)

### 验证原申报的三个场景

从 [Mooncakes](https://mooncakes.io/docs/linbei566/timeline_engine) 安装 v0.6.0 后，可按 [README 的温室测试](../README.md#install--quick-start) 验证接入。若已有 [v0.6.0 源码](https://github.com/linbei566/timeline_engine/releases/tag/v0.6.0)，可直接运行以下命令。

```sh
moon run cmd/main --target js
moon test examples/time_capsule examples/greenhouse examples/shop_ledger --target js --release
```

第一条是经典时间胶囊，回拨后应看到 `chat_count=0`、`memories=1`，先后写「苹果」和「梨」会翻转赌约。第二条覆盖原申报的三个场景，共 30 项。经典时间胶囊和上面的班级沙盒采用不同故事规则。

## 九项验收对照

| 月度要求 | 可核对的交付物 |
|---|---|
| 1. MoonBit 为主要实现语言，moonc ≥ 1.0.0-rc3 | [根包](../moon.pkg)与[推演子包](../simulation/moon.pkg)使用 MoonBit。工作流固定 `1.0.0-rc3+59b6157b9`，本地用 `moon version --all` 核对 |
| 2. 公开仓库与清晰记录 | [主干提交历史](https://github.com/linbei566/timeline_engine/commits/main/) · [变更记录](../CHANGELOG.md) |
| 3. 源码结构与申报功能 | [申报目标与实现](#申报目标与实际交付) · [设计与边界](DESIGN.md) |
| 4. README、安装、使用与复现 | [README](../README.md) · [独立项目接入](guide.md#用本地-zip-接入) · [自定义规则](guide.md#花园规则) |
| 5. 持续集成覆盖检查、构建、测试 | [工作流](https://github.com/linbei566/timeline_engine/blob/main/.github/workflows/stable_check.yml) · [按提交查看最新结果](https://github.com/linbei566/timeline_engine/actions/workflows/stable_check.yml) · [历史基线](VERIFICATION.md#发布版与仓库快照) |
| 6. 能运行的示例 | [命令行示例](../cmd/main/main.mbt) · [三个申报场景](#三个申报场景的验收结果) · [流光迷宫](https://linbei566.github.io/timeline_engine/maze.html) |
| 7. 核心功能测试 | [复现命令](VERIFICATION.md#一键本地复现命令) · [v0.6.0 实测记录](evidence/v060-checks.log) · [源码独立对照](ai-validation.md) |
| 8. 发布到 Mooncakes | [包与 API](https://mooncakes.io/docs/linbei566/timeline_engine) · [v0.6.0 发布文件](https://github.com/linbei566/timeline_engine/releases/tag/v0.6.0) |
| 9. 开源协议与来源 | [Apache-2.0](../LICENSE) · [模块声明](../moon.mod) · [分工与致谢](#分工与致谢) |

### 再试两个边界

- [流光迷宫](https://linbei566.github.io/timeline_engine/maze.html)选「大型」「限时闸门」和种子 `2130`，保留自动关闸时间 119，点「跑完」。出口记录中的第一条路线在第 118 分钟通过。输入 `118`，点「应用设置」再点「跑完」，同一条路线变为超时。[规则说明](maze.md)
- 在[温室](https://linbei566.github.io/timeline_engine/lab.html)展开「推演最晚开阀时间」，切换正午结算顺序，观察 11:55 开始的同一行动能否救活植物。[逐分钟对照](planning.md)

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

**v0.6.0** · [带记忆推演](informed.md)和[最小改写](rewrite.md)解释冰可乐赌约如何翻转。[剧情验证](verification-report.md)区分已找到、未知和可证明不可达的结局。[进度存档](progress.md)支持跨进程保存与恢复。

**v0.5.2** · [过河示例](routes.md)展示相同步数预算下的不同路线与评分目标。[网页对照](web-backends.md)检查每一步状态、跨后端读档和不支持 Wasm-GC 时的启动行为。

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

- 项目作者负责玩法设计、功能取舍、验收场景和最终复核。
- Codex 与 Gemini 参与引擎、示例、网页、测试和文档开发。DeepSeek 与 Gemini 分别进行独立算法对照和外部游戏接入测试。[复现方式与验证范围](ai-validation.md)
- 时间线核心、班级沙盒与迷宫使用项目自定义的规则和示例。运行时依赖 MoonBit 标准库，浏览器测试使用 Playwright。相关生态项目用于说明功能边界。

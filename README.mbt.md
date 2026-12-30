# timeline_engine

用 MoonBit 编写的游戏时间线引擎，无第三方依赖。跳到未来时，它会结算沿途发生的事件。回到过去时，它会撤销之后的行动，重新计算世界状态，同时保留角色的记忆。

**[▶ 一分钟验收 · 十四年后，谁请可乐？](https://linbei566.github.io/timeline_engine/acceptance.html)** · [下载离线版](https://github.com/linbei566/timeline_engine/releases/download/v0.6.0/acceptance.html) · [复现步骤](docs/hackathon.md#一分钟验收) · [九项验收对照](docs/hackathon.md#九项验收对照) · [AI 测试与复现](docs/ai-validation.md)

从这份源码的根目录运行 `moon run cmd/capsule --target js --release`。角色去 2026 年读同桌的时间胶囊，再回到 2012 年。教室和时钟都恢复了，角色还记得答案。七步里只改第 4 步，冰可乐就从你请变成了同桌请。

**v0.6.0** · [从 Mooncakes 安装](#install--quick-start) · [从源码 ZIP 接入](docs/guide.md#用本地-zip-接入) · [更新记录](CHANGELOG.md)

[流光迷宫](https://linbei566.github.io/timeline_engine/maze.html) · [温室实验室](https://linbei566.github.io/timeline_engine/lab.html) · [班级时间胶囊](https://linbei566.github.io/timeline_engine/) · [离线版 Wasm-GC](https://github.com/linbei566/timeline_engine/releases/download/v0.6.0/maze-demo-wasm.html) · [离线版 JS](https://github.com/linbei566/timeline_engine/releases/download/v0.6.0/maze-demo.html)

[安装与使用](#install--quick-start) · [Wasm-GC 与 JS 对照](docs/web-backends.md) · [测试与性能](#测试与性能) · [Developer guide](docs/guide.md)

## 流光迷宫 · 多分支推演

**每个岔路口代表一次选择，每条岔路代表一个剧情分支。**

玩家可以直接去码头，也可以先绕路送一封信。如果选了另一条路，还赶得上最后一班船吗？开发者可以让引擎从同一个游戏状态出发，把两种选择都试一遍。

迷宫把这段推演画了出来。每个光点代表一条正在推演的时间线，身后的光轨记录它走过的路。每走一格，这条时间线上的时钟前进一分钟。

![流光迷宫实机演示。光点在岔路分开，第一条路线赶在关闸前通过，另一条超时](docs/maze-wave.gif)

**试着改变结局。** 选「大型」和「限时闸门」，保留种子 `2130`。点「跑完」，查看出口记录。自动关闸时间为 119 分钟，第一条路线在第 118 分钟通过。输入 `118`，点「应用设置」再点「跑完」。由于同一分钟先关闸，这条路线也会超时。

[用代码重现第一个岔路口](docs/maze.md#从一次选择到两条时间线) · [画面与代码对照](docs/maze.md#画面与代码对照) · [逐层推演 API](docs/simulation.md) · [坐船和步行，谁先到？（按时间推演与排名）](docs/routes.md)

**推演与改写** · [带着记忆回到过去](docs/informed.md) · [最少改几步能改变结局？](docs/rewrite.md)

[自动检查结局和死路](docs/verification-report.md) · [保存推演再继续](docs/progress.md) · 运行 `node scripts/check-progress.mjs`，让两个进程接力推演末班船。

## Install & Quick Start

在 [MoonBit](https://www.moonbitlang.com/download/) 项目中安装 [Mooncakes 上的 v0.6.0](https://mooncakes.io/docs/linbei566/timeline_engine)。如果已用本地 ZIP 配置 `moon.work`，可跳过这一步。

```sh
moon add linbei566/timeline_engine@0.6.0
```

用内置温室试一次回溯。把这行导入加到测试包的 `moon.pkg`。

```text
import { "linbei566/timeline_engine/examples/greenhouse" @gh } for "test"
```

将代码保存为同目录的 `demo_test.mbt`，运行 `moon test demo_test.mbt --target js`。

```moonbit nocheck
///|
test "回到过去开阀，植物存活，角色依然记得它曾经枯萎" {
  let game = @gh.start_greenhouse_session()
  ignore(game.advance_minutes(52 * 60).unwrap()) // 4 月 1 日早上 8 点 → 4 月 3 日正午
  assert_eq(game.world_snapshot().plant, Wilted)
  ignore(game.observe(InspectPlant).unwrap())

  ignore(game.jump_to_ymd(2026, 4, 1).unwrap())
  ignore(game.act(OpenValve).unwrap())
  ignore(game.jump_to_ymd(2026, 4, 3).unwrap())
  assert_eq(game.world_snapshot().plant, Thriving)
  assert_eq(game.memories_snapshot(), [SawPlantOutcome(Wilted)])
}
```

接入自己的游戏时，导入 `"linbei566/timeline_engine"`，用 `StoryRules` 定义行动、事件和记忆。需要同时探索多个选项时，再导入 `"linbei566/timeline_engine/simulation"`。

[v0.6.0 外部项目示例](docs/consumer.md) · [JSON 存读档](docs/save-json.md) · [从零编写游戏规则](docs/guide.md#花园规则) · [本地 ZIP 接入](docs/guide.md#用本地-zip-接入) · [构建网页](docs/guide.md#从源码重建网页)

## 测试与性能

[当前源码的回归用例](docs/ai-validation.md)可用 `node scripts/check-review.mjs` 复跑，独立核对 64,990 次改写搜索和 4,096 张有限图。

v0.6.0 覆盖 **223 项** MoonBit 测试、**262,144 步**差分验证、[48 个网页接口的双端对照](docs/web-backends.md)和[新旧版双向读档测试](docs/save-json.md#兼容性验证)。

**[详细测试数据与复现命令](docs/VERIFICATION.md)** · [性能基准](docs/VERIFICATION.md#性能基准索引) · [审计发现与修复](docs/VERIFICATION.md#检查点与分支修复) · [CI 记录](https://github.com/linbei566/timeline_engine/actions/workflows/stable_check.yml)

## 更多文档

- [日历、事件调度与独立分支](docs/scheduling.md) · [行动搜索与事件追踪](docs/planning.md)
- [架构与数据隔离](docs/DESIGN.md) · [分页快照](docs/paged-world.md) · [自适应检查点](docs/adaptive-checkpoints.md)
- [申报目标与五个示例](docs/hackathon.md) · [分工与致谢](docs/hackathon.md#分工与致谢) · [更新日志](CHANGELOG.md) · [Apache-2.0](LICENSE)

<details>
<summary>计划把日历、调度和快照拆成独立的包。什么时候完成？</summary>

**下次一定。**

`GameTime::parse("下次")` → `None`

</details>

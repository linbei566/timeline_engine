# AI 独立测试与回归记录

**找到一条能赢的路线，能否证明改动最少？** 第一轮测试中，有 433 次在预算耗尽时已经找到了可行方案。完整枚举表明，其中 6 次还有改动更少的方案。引擎在这 6 次都返回了 `complete=false`，提醒调用方只能把方案当作暂定结果。

## 测试版本与范围

| 阶段 | 内置测试 | 测试对象 |
|---|---:|---|
| [v0.5.2 候选 2](evidence/v052-checks.log) | 178/178 | 按抵达时间推演、结局排名与紧凑历史 |
| 冻结预览 R1 | 192/192 | 加入带记忆的推演和等长路径改写 |
| 冻结预览 R2 | 213/213 | 加入剧情检查、暂停和恢复 |
| 复核后源码 | 218/218 | 在 R2 上增加 4 项拷贝与构造测试、1 项 JSON 字段测试 |
| 当前验收源码 | 219/219 | 再加入[锁定错误答案与零改动](../cmd/capsule/main_wbtest.mbt)的对照 |

表内数字按单种构建统计，覆盖 JS、Wasm 和 Wasm GC 的 Debug 与 Release。R1、R2 是分别冻结的源码副本，保留了原模块版本号。**只安装 Mooncakes v0.5.2 无法运行下面的预览功能。** 外部测试的搜索次数、图数和恢复次数单独统计，双端运行也只计一次。

## 两轮如何交叉检查

两轮都先核对源码包的 SHA-256，再在独立副本中测试。DeepSeek 通过公开接口编写对照程序，Gemini 在独立的 `moon.work` 工程中接入游戏规则。两轮在所列输入和规则下均未复现引擎结果错误。两套对照程序的 JS 与 Wasm GC 输出逐字节一致。将 R1 对照程序移到 R2 副本再跑，输出也与 R1 一致。

### R1 · 能否用更少的改动改变结局

- [改写对照](../internal/review/r1/rewrite_audit.mbt)用种子 1 至 16,384 生成基线，逐个枚举候选并用 `try_informed` 重放。排除没有完整可执行路径的 3,386 个种子后，按五种目标做了 64,990 次搜索。最少改动数、改动位置和同分时选中的整条路径都与枚举一致。另对 470 个预算边界做了 6,758 次探测，得到开头的结果。
- Gemini 用「雾站末班车」的 5 组线索、2 种加速设置和 9 档预算做了 90 组改写对照。两组测试还分别验证了合并分支时忽略记忆内容的后果。在[负对照](../internal/review/r1/scenario_audit.mbt)中，两条路线的角色各记得两条不同线索。按内容区分时，终点评分有 20 和 10 两种。只比较记忆条数时，20 分的路线消失了。

### R2 · 能否重放闭环，暂停后能否接着走

- [闭环对照](../internal/review/r2/graph_audit.mbt)用种子 1 至 4,096 各生成一张 4 至 10 个顶点的有向图，用邻接矩阵独立计算可达关系。报告中的 413 个有环且没有出口的强连通分量全部吻合，逐条执行报告给出的操作也都能回到环的起点。另有[仓库单测](../simulation/verification_test.mbt)穷举三顶点图的全部 512 种边集。
- [恢复对照](../internal/review/r2/restore_audit.mbt)用种子 1 至 48，组合两种推演顺序和五种历史策略。在 480 次运行的 1,980 个暂停位置恢复，逐一对照未中断执行的路径、在途分支、排名及下一批节点。[另测的 53 份结构异常进度](../internal/review/r2/corruption_audit.mbt)均被拒绝。恢复时不会重新计算旧评分，进度文件仍须来自可信存储。
- Gemini 用「双人夜班渡口」测试默认和自定义编解码，分别让 JS 和 Wasm GC 互换读写角色。4 组跨进程结果都与一次跑完相同，旧节点没有重复决策，旧终点没有重复评分。

## 从发现到回归

**v0.5.0 发布前的两项修复。** Codex 在修改前后运行同组测试，确认问题可以复现，再核对[修正后的运行记录](evidence/release-guards-v050.log)。

| 独立复核发现 | 回归判定 | 同组用例通过数 |
|---|---|---:|
| Gemini 发现总预算为 4 时，估值 5 的新快照会清空两份旧快照 | [先拒绝超限候选](VERIFICATION.md#检查点与分支修复)，两份旧快照仍可命中 | 9/14 → 14/14 |
| DeepSeek 发现步数和深度同时耗尽时，返回值取决于是否还有兄弟分支 | [仍有未探索选项时返回 `StepLimit`](VERIFICATION.md#候选包与搜索修复)，最后一步达标仍返回 `Found` | 5/7 → 7/7 |

**R1、R2 后的改进**针对容易漏掉的接入条件。Gemini 在恢复时省略世界拷贝函数，第一条检查改过的数组被第二条读到。现在启动和恢复可复用一份 [`CloneHooks`](informed.md#启动和恢复共用一份拷贝设置)。[回归测试](../simulation/clone_hooks_test.mbt)故意修改第一份快照，验证传入拷贝设置后，第二条检查与原节点仍看到原值。外部解码器也可直接用 `Knowledge::new` 构造视图。[JSON 测试](../simulation_json/progress_test.mbt)验证顶层可选字段无值时必须省略，显式写入 `null` 会被拒绝。

## 从仓库根目录复跑

安装 MoonBit 工具链和 Node.js 后，在仓库根目录执行。

```sh
node scripts/check-review.mjs
node scripts/check-progress.mjs
moon test simulation simulation_json --target js --release --deny-warn
moon test adaptive_checkpoint_test.mbt dynamic_windows_test.mbt --target js --release --deny-warn
moon test planning_test.mbt --target js --release --deny-warn
```

第一条用当前源码复跑[两轮独立对照](../scripts/check-review.mjs)，逐行比较 JS、Wasm GC 和冻结记录。查看 `REWRITE_FUZZ_OK` 中的 `suboptimal_incumbents=6` 即可核对开头的结果。第二条用仓库自带的[末班船](progress.md)做双向跨进程验证，预期得到 6 个节点、5 次尝试和 2 次误船。最后两条复查早期两组修复后的行为。Gemini 的两个外部剧情仅保留上述历史结果。

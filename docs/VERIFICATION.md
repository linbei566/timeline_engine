# 测试数据与复现方法

[返回首页](../README.md) · [复现命令](#一键本地复现命令) · [性能基准](#性能基准索引) · [审计记录](evidence/audit-trace.md) · [问题与修复](#检查点与分支修复)

## 发布版与仓库快照

| 复核对象 | 复核方式与结果 |
| --- | --- |
| [v0.6.0 正式版](evidence/v060-checks.log) | 在源码根目录运行下列复现命令。除了全库测试，[外部消费方用例](consumer.md)还在独立项目中验证读卡记忆、推演保存和恢复、结局检查及最少改写。对应源码见 [v0.6.0](https://github.com/linbei566/timeline_engine/tree/v0.6.0)。 |
| 已发布 v0.5.2 | 在空缓存的独立项目中执行 `moon add linbei566/timeline_engine@0.5.2`，运行 [README](../README.md#install--quick-start) 温室示例，JS 与 Wasm GC 各 1/1 通过。下载的 Mooncakes ZIP 与发布清单 SHA-256 一致，见下方。 |
| 主干基线 [`78a1e06`](https://github.com/linbei566/timeline_engine/commit/78a1e06c3d7de8e7b962539cf35f1c6eeb14cebd) | [Windows 和 Ubuntu 自动检查](https://github.com/linbei566/timeline_engine/actions/runs/52748537971)与 [macOS 手动检查](https://github.com/linbei566/timeline_engine/actions/runs/52748541686)成功。干净源码副本上 JS Release 共 178/178 通过，三个原申报场景共 30/30 通过。 |
| v0.6.0-rc.2 验收源码 | 本地 JS、Wasm、Wasm GC 的 Debug 和 Release 各 223/223 通过。Native 本地完成静态检查。自动化流程见[当前工作流](https://github.com/linbei566/timeline_engine/blob/main/.github/workflows/stable_check.yml)，线上结果请按对应的提交号核对。 |
| 独立复核 | [两轮 AI 验收与回归](ai-validation.md)区分历史快照和当前可复跑的程序。可用 `node scripts/check-review.mjs` 做双端对照。 |

v0.5.2 源码 ZIP 的 SHA-256 为 `708a06ead5c62063fefbf2c786b3e646e3595eb778641853ce8d205d5e08410b`。旧标签中的归档自检在排序摘要时可能误报，在 Windows 含非 ASCII 字符的临时目录下也可能解压失败。主干基线修复了 [自检脚本](../scripts/check-archive.mjs)。上述三平台记录对应修复后的提交。复查旧版游戏功能可直接运行 `moon run cmd/main --target js` 和示例测试，归档自检请使用修复后的仓库源码。

## v0.6.0 正式版与候选版复测

[正式版](evidence/v060-checks.log)沿用 RC2 的引擎实现和存档格式。[盲测与修复记录](ai-validation.md#候选版盲测与开发方复核)列出具体观察和复跑入口。RC2 的新增断言覆盖检查点合法边界、损坏进度的首次拒绝及嵌套存档大小提示。浏览器检查还会在两个空白标签页中控制第一次攻略写入的时机，在另一页清空后核对刷新和新写入结果。此步骤使用临时浏览器上下文。

```sh
moon test simulation simulation_json --target js --release --deny-warn
node scripts/build-web.mjs --release
node scripts/check-bridge.mjs
node scripts/export-maze.mjs
node scripts/check-browser.mjs
```

浏览器测试需要 Playwright Core 与本机浏览器。安装和选择浏览器的方法见[脚本开头](../scripts/check-browser.mjs)。只运行前四条命令时无需安装浏览器测试工具。

## v0.5.2 网页后端对照

[v0.5.2 第二个候选包的复测记录](evidence/v052-checks.log)覆盖 JS、Wasm 与 Wasm-GC 的 Debug 和 Release 六组构建，各 178/178 通过。JS 与 Wasm-GC 每种构建模式对照 3,767 次调用。Windows 上的 Chrome 与 Edge 各通过 31 个浏览器场景。v0.5.2 与 v0.5.0、v0.5.1 的两个示例存档均能双向读取和续玩。本机缺少 C 编译器，Native 仅做全目标静态检查。

[复现说明与基准](web-backends.md)给出浏览器后端选择、下载体积与本地运行耗时。[双端对照脚本](../scripts/check-wasm.mjs)直接创建 Wasm-GC 实例和独立 JS 会话。两端分别执行全部 48 个接口，核对时间胶囊和班级沙盒跨端读档后的操作、Unicode、秒余量及错误响应。迷宫的每层节点同时接受独立搜索结果核对，温室按两种同分钟顺序验证 62 个结局。

[浏览器测试](../scripts/check-browser.mjs)包括三个页面各五种启动场景、十二组额外故障和参数测试、两份离线演示、四种窗口尺寸下的排版核对，以及从 JS 存档到 Wasm-GC 再回 JS 的续玩。所有检查在临时浏览器上下文完成。当前源码在推送到 `main` 和收到拉取请求时自动运行 Ubuntu、Windows 和 macOS 三平台检查，浏览器测试仅在 Ubuntu 运行。

### 网页与交付修复

对照初版候选 `a2f448f`，复现问题后保留以下回归检查。

| 触发条件 | 修复与证据 |
|---|---|
| 同长度改名 `sb_view` 后模块仍可实例化，旧页面会显示已启动却卡在加载中 | [统一接口清单](../web/bridge-contract.js)在后端可用前检查 48 个接口。[双端测试](../scripts/check-wasm.mjs)还构造了多余导出、错误参数个数的合法模块，三者均须拒绝。 |
| 30 个带参函数在包装后都报告 0 个参数 | [按参数个数创建包装函数](../web/wasm-bridge.js)，核对 MoonBit 声明与两端函数签名。536 次非法入参逐项比对错误内容，并检查会话和加速统计未变。 |
| 旧版加载器在选择 JS 前就需要顶层 `await` | [入口](../web/runtime.js)先异步选择后端，再导入对应页面。Node 24 的模块语法检查确认候选初版含顶层 `await`，修复后的网页和两个离线入口均不含。未在旧浏览器上实测。 |
| 静态服务器返回 `application/wasm; charset=utf-8`，流式编译拒绝有效模块 | 只有内容类型完全匹配时才用流式编译，其余按字节编译。在 Node 和浏览器中验证带参数的类型以及常规二进制类型。 |
| 参数拼错时无提示，或 JS 已失败仍给出同一链接 | 无效参数警告并自动选择。强制模式可以切换后端，双端失败只提供重试。[浏览器回归](../scripts/check-browser.mjs)点击切换和重载后实际推进时钟。 |
| 桌面聊天计数末字换行，手机快捷日期拆成多行 | 计数整组显示，日期按钮按可用宽度换行。用文字区域矩形核对四种窗口下的实际行数和整页宽度。 |
| 初版工作目录的校验清单包含内部测试提示词，单独分发源码和演示时缺文件 | [归档验证](../scripts/check-archive.mjs)只为从干净源码包重建的两份单文件和源码 ZIP 生成校验值，读取目录中的实际文件并逐字节核对哈希。运行时加 `--stage` 可保留这套文件。 |

## v0.5.2 多分支推演

在 v0.5.1 基础上新增 17 项测试。[运行过河示例](routes.md)可以看到同一组路线按步数和游戏时间推进时的区别。用 `moon test simulation --target js --release` 单测推演包，用 `node scripts/check-archive.mjs` 在临时目录解压、对照示例输出，并从独立应用编译文档中的温室测试。

| 容易出错的地方 | 如何验证 |
|---|---|
| 一步坐船比五步走路慢，先出发的船可能先占用终点的合并键 | [到达顺序](../simulation/time_order_test.mbt)只在实际抵达时合并。用三张带环的图逐轮计算最短耗时作对照，再检查步数预算、跨午夜、同秒到达和零耗时操作 |
| 最早到达的分支用尽步数，晚到的仍能继续 | 较晚但步数更少的同键分支继续展开。先前的截断会使全局结果保持未完成，已付出预算的在途分支仍能抵达 |
| 把暂时领先的备选当成最终成功 | [排名测试](../simulation/ranking_test.mbt)覆盖目标与备选、正负极值、并列、截断和错误。[独立枚举](../simulation/route_oracle_test.mbt)用 8 个站点的 256 种选择对照两种顺序与三种历史策略，逐一检查终点并复核前 32 条路径 |
| 回看旧节点时读到已被改写的起点，或意外重跑整条路径 | [历史测试](../simulation/history_test.mbt)在开始推演后改变原会话，按成功行动次数核对重放长度。[回拨和可变载荷测试](../simulation/simulation_test.mbt)在不同历史策略下比较世界、时钟与路径 |

### 推演历史的内存实测

运行 `moon run cmd/bench_history --target js --release`。[基准程序](../cmd/bench_history/main.mbt)从已启用加速、关闭自动检查点的会话开始，连续 1,024 步，每步修改平铺数组中的一格。每组预热两次，轮换顺序实测三次，取中位数。每次测量后都从第 1,023 步还原世界，核对时钟与每个格子的值。

| 数组大小 | 全存 `Full` | 只留路径 `PathsOnly` | 间隔保存 `Every(32)` |
|---|---:|---:|---:|
| 8,192 格 | 64.412 MiB | 0.366 MiB | 2.628 MiB |
| 4 格 | 0.382 MiB | 0.301 MiB | 0.635 MiB |

[原始记录](evidence/routes-memory.log)来自 Windows x64、Node.js 24.16.0、JS Release。保留原会话和推演对象，比较创建推演前与跑完后两次垃圾回收后的 `heapUsed + arrayBuffers` 差值。数据反映这组规则下的保留量，峰值占用、回放时间和其他后端需另测。小世界里，保存独立会话所需的历史前缀会超过省下的快照空间，因此保留 `Full` 为默认值。

## v0.5.1 JSON 存档

在基础库的 152 项测试上新增 9 项。[通用编解码](../save_json/roundtrip_test.mbt)覆盖 16 种时间策略与 3 种跳转额度组合、跨闰日、可变载荷和自定义格式。[边界检查](../save_json/validation_test.mbt)覆盖版本、非法计数、容量、嵌套、重复键和回调错误。另有[温室读档后回拨](../examples/greenhouse/greenhouse_test.mbt)与[时间胶囊导出校验](../examples/time_capsule/time_capsule_test.mbt)。

[双向读档验证](save-json.md#兼容性验证)用同一套动作生成两个示例的 v0.5.0 和 v0.5.1 存档，并验证交叉加载和后续行动。[打包检查](../scripts/check-archive.mjs)在独立消费者项目中编译本页链接的存读档示例。原有 v0.5.0 测试记录保留在下方。

## v0.5.0 测试摘要

| 检查项 | 测试范围 | 结果与证据 |
|---|---|---|
| 跨平台测试 | JS、Wasm、Wasm-GC、Native | 各后端 152/152 通过。[Windows、Ubuntu](https://github.com/linbei566/timeline_engine/actions/runs/52643735825) 运行 Debug 和 Release，[macOS](https://github.com/linbei566/timeline_engine/actions/runs/52644438533/job/162954628571) 运行 Release |
| 公历穷举 | 0001 年至 9999 年的 3,652,059 天 | [日期往返、闰年、每月天数和星期独立对照](../cmd/verify/main.mbt)全部通过 |
| 时间线差分 | 16 种策略，4,096 个场景，262,144 步 | [验证程序](../cmd/verify/main.mbt)未发现差异。另做 8,192 次读档后启用加速的检查 |
| 跨版本回放 | 分别对照 v0.2.2 和 v0.4.0，每组 768 个场景、49,152 步 | [逐字节比较](../scripts/verify-cross-version.mjs)两组均一致 |
| 网页与推演 | 40 项桥接检查，18 组迷宫，62 个温室结果 | [实测日志](evidence/simulation.log)记录了 Debug 和 Release 的检查结果，包括 72,273 个迷宫节点和 78 次路径回放 |
| 源码包接入 | 独立解压、加入 `moon.work`、从旧产物目录重新构建 | [打包检查](../scripts/check-package.mjs)与[解压回归](../scripts/check-archive.mjs)在独立目录执行 |

152 是一套测试的数量。同一套测试在多个平台和构建模式下重复运行，表中没有把它们相加。日期、差分步数和网页对照另行统计。

## 性能基准索引

不同测试采用不同的世界大小、初始历史和操作分布。下列链接给出每组输入、对照方法和结果。历史版本的体积与耗时见文末第 3 节，也可以查看[原始日志索引](evidence/audit-trace.md)。

| 关注点 | 实测与边界 |
|---|---|
| 创建分支的成本 | [4,096 条行动下的纯复制和首次写入](scheduling.md#分支复制的实际成本)，对照默认检查点间隔与关闭检查点两种配置 |
| 网页运行与体积 | [JS 与 Wasm-GC 对照](web-backends.md)，包含适配层、初始化和两组实际推演 |
| 推演历史占用 | [全存、仅路径和每 32 步保存一次](#推演历史的内存实测)，包含小世界上间隔保存更费内存的反例 |
| 大世界的内存复制 | [512 × 512 地图](paged-world.md#复现实测)，对照局部写入与全图覆盖 |
| 反事实推演 | [340 步搜索](planning.md#推演成本)，包含短历史平铺数组开启加速后变慢的反例 |
| 事件调度 | [周期日程和版本键](scheduling.md#可复现的测量)与[短窗口复制次数](dynamic-windows.md#可复现实测)，包括频繁改期的开销 |
| 长历史回拨 | [深浅回拨](rewind-benchmark.md)和[按事件工作量保存检查点](adaptive-checkpoints.md#可复现的回拨对照)，对照相同目标时刻的重放量 |

## 多分支推演验证

[流光迷宫实机动图](maze-wave.gif)展示了一次限时推演。要复现它，使用种子 2130、65 × 39 地图和自动关闸时间。要验证实现，可直接在 v0.5.0 源码根目录运行以下命令。

```sh
moon test simulation examples/maze --target js --release
node scripts/build-web.mjs --release
node scripts/check-maze.mjs
node scripts/check-lab.mjs
```

[本地运行输出](evidence/simulation.log)包含 11 项专项测试及两次网页接口对照。v0.5.0 共 152 项测试，含基础库的 141 项、[推演模块](../simulation/simulation_test.mbt)的 6 项与[迷宫规则](../examples/maze/maze_wbtest.mbt)的 5 项。JS、Wasm、Wasm-GC 的 Debug 和 Release 六组分别通过。本地 Native 仅做类型检查，实际运行结果见上方跨平台 CI。

| 要验证的行为 | 操作与预期结果 |
|---|---|
| 一条分支到达不应停止其余分支 | 第 118 分钟西侧抵达，仍有 1 个活跃分支。第 119 分钟关闸，第 144 分钟北侧抵达并超时 |
| 同分钟规则会改变结果 | 关闸时间从 119 调到 118，两条路线均超时。调到 145，两条均通过 |
| 不同的背包状态需要分开处理 | 切换到钥匙模式，两次无钥匙抵达分别为第 118、144 分钟。拿到钥匙后分别在第 158、204 分钟通过 |
| 只改变规则，不改推演器 | 在温室比较 11:30 到 12:00 的 31 个开阀时刻。先检查湿度有 25 个时刻能存活，先开阀有 26 个。差异出现在 11:55 |

[迷宫对照脚本](../scripts/check-maze.mjs)读取地图的通道位图，独立计算各状态最早可达的步数，再检查引擎逐层返回的父节点、合并目标、出口判定和路径。18 组配置共检查 72,273 个节点，回放 78 条路径。节点数包含起点与已合并的节点。出口记录按持钥状态和最终进入方向保留最早到达的路线，因此不能用它统计全部可能走法。

[温室对照脚本](../scripts/check-lab.mjs)按开阀耗时和结算优先级计算期望值，逐一核对两种规则的 62 个结果，同时核对最晚开阀时间与既有搜索接口是否一致。两份脚本都已纳入 v0.5.0 的 CI 配置。

合入 v0.5.0 时，[推演限制测试](../simulation/simulation_test.mbt)复现了两个接口的返回值差异。当深度和步数同时用尽且还有选择时，逐层推演原先报告 `DepthLimit`。现在与 `search_plan` 一样优先报告 `StepLimit`。如果最后一步已经走完所有路径，仍返回 `Exhausted`。

## v0.5.0 整包本地验证

- 2026-12-30，Windows x64。JS、Wasm、Wasm-GC 各自的 Debug 和 Release 均通过 152 项。全目标 `moon check --target all --deny-warn` 通过。本机未发现所需的 C 编译器，未运行 Native 测试。
- [分支隔离](../fork_parity_test.mbt)在两套策略下各执行 150 步，每步将六个会话和独立读档对照。[推演测试](../planning_test.mbt)覆盖回溯搜索、预算边界、同 ID 事件分歧、拒绝和失败回滚。
- `cmd/verify` 校验 3,652,059 个日期、262,144 步差分与 8,192 次读档加速。分别以 `v0.2.2` 和 `v0.4.0` 为基线，运行 `node scripts/verify-cross-version.mjs --baseline <tag> --target wasm-gc`，各 49,152 步的输出逐字节一致。
- 两种 JS 构建模式都通过 40 项桥接探针、[温室检查](../scripts/check-lab.mjs)和[迷宫对照](../scripts/check-maze.mjs)。Edge 159 在 1280 × 900 和 375 × 812 下用鼠标坐标点击两种同分钟顺序，核对命中目标和 11:54、11:55 两个结果，并验证预览、回拨、复制分支和一万次行动。
- [打包检查](../scripts/check-package.mjs)在生成浏览器文件后运行，核对两份 README、接入与验收文档、版本、引擎源码和网页构建脚本，要求包内不含 `web/gen/`。另在本地解压生成的 0.5.0 源码包，通过 `moon.work` 在独立项目验证 README 和推演用例，以及派生 `Eq`、`Debug` 的分页世界。三个后端各通过 2 项 Release 测试。解压后从源码重新构建网页，桥接和温室测试均通过。
- 基准和适用范围见[分支复制](scheduling.md#分支复制的实际成本)、[分页世界](paged-world.md)、[动态事件](dynamic-windows.md)和[检查点](adaptive-checkpoints.md)。计时仅作本机对照，回调次数与世界结果由测试校验。

[检查点与分支修复](#检查点与分支修复) · [候选包与搜索修复](#候选包与搜索修复) · [本地复测输出](evidence/release-guards-v050.log)

[源码包回归](../scripts/check-archive.mjs)会重新生成 ZIP 并解压到独立临时目录。它直接从包内文档提取示例，运行首页的温室回溯、接入指南中的自定义花园和推演模块的逐层探索。先在没有根目录 `.moonignore` 的源码包中构建网页和自检，再将这个目录和带版本依赖的消费项目加入同一个 `moon.work`。分别测试全新 Debug 构建和旧位置留有过期文件的 Release 构建，逐字节比较网页实际使用的文件与编译器报告的产物。两个搜索限制同时触发时的优先级由[搜索测试](../planning_test.mbt)单独覆盖。

## v0.4.0 本地验证

- JS、Wasm、Wasm-GC 的 Debug 和 Release 各跑过 105 项测试。Native 通过 `moon check --target all --deny-warn`，本轮 Windows 本地环境缺少 MSVC，未执行 Native 测试。
- [按日历定位](../recurrence_seek_wbtest.mbt)、[混合调度](../lazy_parity_test.mbt)、[分支隔离](../branch_test.mbt)和[实验室 JS 探针](../scripts/check-lab.mjs)覆盖本轮改动。另在 Edge 以 1280×900 和 375×812 视口验证两条分支、回拨、开阀、覆盖副本和独立一万步场景。见[复现步骤](scheduling.md)。
- [分钟边界](../minute_jump_test.mbt)覆盖截止秒、配额、回拨裁剪、可变报告和存档校验。[分支对照](../minute_parity_test.mbt)用两种同分钟顺序 × 两种行动生效策略，每组 160 步，对照加速与全量回放，并逐步重新读档。[温室测试](../examples/greenhouse/greenhouse_test.mbt)演示相差一分钟的两种结局。
- 3,652,059 天公历校验、4,096 场景的 262,144 步差分、8,192 次读档加速检查通过。对照 `v0.2.2` 的 49,152 步输出一致。Web 桥接 Debug 和 Release 各通过 40 项探针。
- 用 `node scripts/bench-rewind.mjs` 复跑[保留长历史前缀的基准](rewind-benchmark.md)。新增 12,000 和 24,000 条历史只保留 144 条的深回拨对照，以及[深浅回拨后重新触发与读档测试](../deep_rewind_test.mbt)。下方历史版本表保留各次提交时测得的数字。

## 1. 可重复自动化验证闭环（Verification Harness）

以下是完整验证流水线。各次本地实测的后端范围单独记录。

```mermaid
flowchart TD
  A["1. 静态门禁<br/>moon check --deny-warn"] --> B["2. 格式化与接口纯净度<br/>moon fmt & moon info<br/>git status --porcelain --untracked-files=all"]
  B --> C["3. 全后端单元测试<br/>Native / JS / Wasm / Wasm-GC<br/>Debug & Release 双配置"]
  C --> D["4. CLI 端到端冒烟<br/>moon run cmd/main --target js"]
  D --> E["5. Web 桥接与存储对抗探针（40/40）<br/>build-web.mjs (--debug & --release)<br/>check-bridge.mjs 双模式实跑"]
  E --> F["6. 发包清单校验 & 性能基准<br/>moon package --list<br/>moon run cmd/bench --target js --release<br/>node scripts/bench.mjs"]
```

### 一键本地复现命令

在项目根目录执行。网页双端验证使用 MoonBit CLI 与 Node.js 24。完整的 `--target all` 测试需要本机 C 编译器。使用当前源码 ZIP 时可先执行第一组命令。若使用 v0.5.2 的历史发布包，见[版本区别](#发布版与仓库快照)。跨版本对照需要带对应标签的 Git 仓库。解压检查在 Windows 使用 `tar.exe`，其他平台使用 `unzip`。

```bash
moon check --target all --deny-warn
moon test --target js --release
moon test --target wasm-gc --release
moon test --target wasm --release
node scripts/build-web.mjs --release
node scripts/check-wasm.mjs
node scripts/check-package.mjs
node scripts/check-privacy.mjs
node scripts/check-archive.mjs
```

以下命令覆盖全后端、版本对照和独立基准。

```bash
moon check --deny-warn
moon fmt && moon info
moon test --target all
moon test --target all --release
moon run cmd/main --target js
moon run cmd/verify --target wasm-gc --release
node scripts/verify-cross-version.mjs --baseline v0.2.2 --target wasm-gc
node scripts/verify-cross-version.mjs --baseline v0.4.0 --target wasm-gc
node scripts/check-save-compat.mjs
node scripts/check-save-compat.mjs v0.5.1
node scripts/check-save-compat.mjs v0.5.2
node scripts/build-web.mjs --debug && node scripts/check-wasm.mjs
node scripts/build-web.mjs --release && node scripts/check-wasm.mjs
node scripts/bench-web.mjs
node scripts/export-maze.mjs
node scripts/check-package.mjs
node scripts/check-archive.mjs
moon run cmd/bench_schedule --target js --release
moon run cmd/bench_pages --target js --release
node scripts/bench-rewind.mjs
node scripts/bench-rewind.mjs --workload fork --baseline v0.4.0
moon run cmd/bench --target js --release
node scripts/bench.mjs
moon package --list
```

### 仓内可重跑验真 Harness 与原始证据日志（`docs/evidence/`）

为避免“口述测试数据”，所有大规模压测、跨版本冻结对拍、基准原始输出与提交级审计索引均已随仓沉淀并可一键复跑：

- **仓内全量验真程序（[`cmd/verify/`](../cmd/verify/main.mbt)）**：执行 `moon run cmd/verify --target wasm-gc --release`（或 `--target js --release`），现场重跑 **0001–9999 全部 3,652,059 天公历独立 Sakamoto 星期算法对拍** + **4,096 场景 / 262,144 步 16 策略随机事件源迁移差分 + 8,192 次 E2 免重放校验** + **周期与单分钟预算同构核验**；原始输出见 [`docs/evidence/verify-harness.log`](evidence/verify-harness.log)。
- **冻结 `v0.2.2` 跨版本对拍脚本（[`scripts/verify-cross-version.mjs`](../scripts/verify-cross-version.mjs)）**：执行 `node scripts/verify-cross-version.mjs --baseline v0.2.2 --target wasm-gc`，自动用 `git archive v0.2.2` 导出冻结的 `a54ed04` 版本与当前工作树跑 **768 场景 / 49,152 步** 16 策略逐比特 SHA-256 对拍；原始输出见 [`docs/evidence/cross-version-v022.log`](evidence/cross-version-v022.log)。
- **性能基准原始日志**：[`docs/evidence/benchmarks.log`](evidence/benchmarks.log)（完整记录 `cmd/bench` 与 `scripts/bench.mjs` 未删减输出及工具链版本）。
- **逐轮 Commit 锚定审计追踪表**：[`docs/evidence/audit-trace.md`](evidence/audit-trace.md)（将每一轮审计发现精确绑定到 GitHub Commit SHA、回归单测与 Probe 编号，并收录 `v0.3.0` 发包后的独立洁净室验证记录）。

### 远端 CI 实测记录

- 工作流配置：[`.github/workflows/stable_check.yml`](https://github.com/linbei566/timeline_engine/blob/main/.github/workflows/stable_check.yml)（已固定官方 MoonBit 工具链版本 **`1.0.0-rc3+59b6157b9`** 并做版本强断言，且随每次 CI 直接执行 `cmd/verify` 与 `scripts/verify-cross-version.mjs`）。
- 推送到 `main` 和拉取请求自动在 `ubuntu-latest`、`windows-latest` 和 `macos-latest` 上运行检查（覆盖 `native`、`js`、`wasm`、`wasm-gc` 的 debug/release 测试、未跟踪 `.mbti` 漂移检查、CLI、`cmd/verify` 全量历法与 4,096 场景差分、`v0.2.2` 和 `v0.4.0` 跨版本 SHA-256 对拍、debug/release 双模式 40 项桥接探针、温室实验和发包清单检查；`v0.2.2` 对应 CI [Run #51685091106](https://github.com/linbei566/timeline_engine/actions/runs/51685091106) 三平台全绿，`v0.3.0` 对应 PR #1 CI [Run #51782966171](https://github.com/linbei566/timeline_engine/actions/runs/51782966171) 与三平台固定工具链全绿 [Run #51813168581](https://github.com/linbei566/timeline_engine/actions/runs/51813168581)，`v0.3.1` 对应双平台全绿 [Run #51940424045](https://github.com/linbei566/timeline_engine/actions/runs/51940424045)）。
- `v0.1.0`～`v0.3.1` 均已实测发布至 [`mooncakes.io`](https://mooncakes.io/docs/linbei566/timeline_engine)（含 GitHub Releases），并在全新空白工程通过 `moon add linbei566/timeline_engine@0.3.1` 完成洁净室验装。
- 三个平台独立运行，任一平台失败都会影响总结果。上面的历史记录按当时的工作流标注。

---

## 2. 多轮独立 AI 红队审计与实际防错效果

前 15 轮记录截至 v0.3.2 的审计。后续按发生顺序记录性能复核、独立审计和回归验证。带提交号的项目可定位到 Git 历史，其余条目链接到当前源码、回归测试和本地复测输出。

| 轮次 | 复核来源与范围 | 问题或验证目标 | 修复位置与依据 | 防回归检查 |
|---|---|---|---|---|
| **第 1 轮** | 独立只读复核（基线 `4a737c6`，新增 13 项边界攻击用例，初始 12 项击穿） | 1. `ActionsFirst` 同分钟先事件后零耗时动作，读档后重排成先动作后事件<br>2. 动态产生的过去事件在读档时倒灌触发<br>3. `13:50` 封存/打赌跨越 `14:00` 公开，公开后被回锁或悬空未结算<br>4. 1 次穿越档在无限宿主读入后静默变无限<br>5. 绕过构造函数传 `{2020,2,30}`、小卖部进货 `65536*65536` 溢出免费进货、控制字符破坏 JSON | `63c53d0`<br>`40b5131`<br>`0e9ac38`<br>`3d0cbb6` | `engine_test.mbt` + `time_capsule_test.mbt` + `shop_ledger_test.mbt` + `check-bridge.mjs` Probe #1–#5、#8（最终复核 **13/13 全部闭环**） |
| **第 2 轮** | 四子代理只读安全审计（基线 `0e160dd`，确认 8 个 P1 + 14 个 P2） | 1. 伪造存档 `after_minute_events=false` 绕过 `14:00` 公开截止<br>2. 存档偷改 `action_completion` 策略并丢弃宿主 `death_at` / `max_date`<br>3. 1 次额度宿主读无限 A 档被撤销成无限<br>4. `ApplyAtStart` 合法回跳动作中段后再行动，自己 `load()` 拒载<br>5. `prepare_action` 在活 `self.world` 上预检，被拒动作污染后续门控<br>6. 商店高定价 `1e9` 营收 `Int32` 回绕变负余额仍“经营健康”<br>7. `advance_seconds` / `SleepDays` / `WaitHours` / `next_seq` 32 位溢出<br>8. Windows `serve-web.mjs` `GET /..\web_bridge\moon.pkg` 目录穿越<br>9. 攻略 `::` 文本拼接碰撞、坏攻略卡死 UI、CI 漏检未跟踪 `.mbti` | `adf4c2e`<br>`ea0e9e3`<br>`b27a3d5`<br>`163827a` | 单元测试扩至 41 条 + `check-bridge.mjs` 扩至 11 项（debug & release 双验）+ CI `git status --porcelain --untracked-files=all` |
| **第 3 轮** | 二次只读对抗复验（基线 `163827a`，确认 3 个 P1 + 8 个 P2） | 1. `max_jumps_ref` 用 `0` 同时表示“无限”和 `Some(0)`，两步导入击穿 `host=1`<br>2. `localStorage` 升级 v2 无 v1 迁移，旧 A/B 档与攻略失联<br>3. `ApplyAtStart` 读档未检 `completed_at.date() <= rules.max_date`<br>4. MoonBit JS `Int32.to_int()` 编译成 `v+0`，`tc_reset(1.5)` 与 `tc_sleep_days(1.5)` 漏检、`advance(1.5)` 抛 `BigInt` 异常<br>5. `memories` 注入真实 `U+DC00` 码元致导出 Panic；记忆去重 O(n²) 在 16k 条时耗时 2.54s<br>6. 攻略 64 层深度静默截断、`host_config` 可选默认、收窄规则未升 `rules_version` | `16e18e0`<br>`c0abb5b`<br>`09fd53e` | 单元测试扩至 44 条 + `guard_js.mbt` 真运行时类型守卫 + `guide_store.js` + `check-bridge.mjs` 扩至 17 项（11/11 全部闭环） |
| **第 4 轮** | 三次只读复验（基线 `09fd53e`，0 P0 / 0 P1，捕获最后 3 个收尾 P2） | 1. v1 攻略迁移把 `label` 当 `stepKey`，与新 `action_key` 不一致导致重复分支；超 10,000 节点静默删旧备份<br>2. `WriteAnswer` 与导出未执行 2MB/4096 上限，live 可写出自己读不回的存档<br>3. 每次刷新新建随机 tab 日志 key 且不回收导致 `localStorage` 增长 | `449e06d` | 单元测试扩至 **45/45** + `check-bridge.mjs` 扩至 **20/20**（Probe #18–#20 全覆盖） |
| **第 5 轮** | 外部独立消费者工程 + 16 策略全组合 960 步模糊测试与极限历法边界探针 | 1. `9999-12-31 23:59` 动作动态生成同分钟事件时，旧 `GameTime` 水位触顶钳位导致 `view()` / `load()` 倒灌触发<br>2. `save_codec` 显式 `Int32` 边界保护与前端重置占位符/`btnDevWrongVer` 导出空值防御 | `7a7ccb9` | 内部水位升级为无钳位 `Int64` epoch 分钟，单元测试扩至 **47/47**（含 16 策略随机一致模糊测试与 `9999-12-31 23:59` 回归） |
| **第 6 轮（v0.1.0 三方联合审计 + 终审）** | 独立黑盒 10,240 组随机差分测试（532,466 次操作）+ 白盒深度审计 + 独立外部终审 | 1. 同分钟密集事件 `O(E³)` 线性查重导致 `E=1000` 耗时 `6,458 ms`<br>2. **P1**：导入合法 4096 记忆或近 2MB 存档后，单次合法 `act`/`observe` 可永久打崩 `tc_export_save()`<br>3. **P1**：多标签页攻略在锁外提前删除 `tabKey` 及复制标签页共享 `sessionStorage` 撞车同一 `tabId`<br>4. `load()` 漏验规范化 `committed_payload`、缺少 `try_start`、`bridge` 多余一次 `view()` 重放、`guide_store` 宽分支 `O(K²)` 与 `truncated` 标记被覆盖、空胶囊哨兵碰撞 | `cf10a5c`<br>`e1028c5`<br>`88683b1`<br>`dd16504` | 单元测试扩至 **50/50** + `check-bridge.mjs` 扩至 **27/27**；核心库 `0.1.0` 发布至 `mooncakes.io` 并通过空项目 `moon add` 验装、`10,240` 组差分 0 失败，`E=1000` 降至 **107 ms（60× 提速）** |
| **第 7 轮（v0.2.0–v0.2.2 三方架构 RFC + 跨版本黄金裁判 + 双独立终审）** | 多视角架构评审收敛方案 B（活前沿 + 冻结 Checkpoint）+ 方向 E（轻量只读 API）+ DeepSeek（Deepseek Harness）独立黑盒 30,720 组随机差分复审 + ChatGPT（Codex）独立基准与源码终审（100/100）+ v0.2.2 五文件无损拆分审计 | 预先堵死四大架构陷阱并在独立复审中清零最后 2 个 `memory_budget` P2 边界：<br>1. `ApplyAtStart` 中段回溯与未提交失败事务保护<br>2. `actions_since` 引入 `history_epoch` + `FullResync`<br>3. 无 `estimate_world_size` 时 `memory_budget` 兜底按每张 1 单位生效<br>4. `Int64.MAX` 估算求和改用防溢出比较与饱和加法，杜绝负总和绕过预算 | `b55240b`<br>`1e79e1c`<br>`29411c8`<br>`185a777`<br>`a54ed04` | 单元测试扩至 **55/55**（含 4 引擎 16 策略**随机销毁缓存**与预算溢出回归）+ 桥接探针当时 28 项（`v0.2.2` 扩至 29 项）+ 独立冻结 `v0.1.0 (dd16504)` 10,240 组全量对拍一致 + 加速开启下 **10,240 组（266,264 步）0 失败**；独立复测 10,000 步核心加速 **271.33×–272.84×**；Colab 陌生云电脑四后端（含 `native`）验装全绿 |
| **第 8 轮（v0.3.0 封装收紧 + 静态事件索引 + 周期模块 + 首轮黑盒审计）** | 冻结 `v0.2.2` (`a54ed04`) 真实源码黄金裁判对拍 + DeepSeek（Deepseek Harness）267 项 `sb_*` 参数破坏性攻击 + 真实浏览器 11 项 E2E | 捕获并闭环：<br>1. **P2**：原始存档字符串含孤立低代理项（`\uDE00` / `\uDE00\uD83D`）时 `@json.parse` panic 穿出 JS 边界——已在 `decode_sandbox_save_json`、`decode_save_json`（覆盖 `tc_import_save` / `tc_migrate_slot_save`）与 `sb_write_capsule` / `sb_forward` 前置 `is_well_formed_utf16`<br>2. **P3**：`sb_err_response` 不再调用 `view()`，前端遥测异常显式降级为“遥测不可用” | `f70615e`<br>`1a24c7e` | 单元测试扩至 68/68 + 桥接探针 35/35 + 冻结 `v0.2.2` 跨版本 SHA-256 一致（`15F4A92F...33A5`） |
| **第 9 轮（v0.3.0 零先入为主双路大考：黑盒极限压测 + 独立白盒逐行终审）** | DeepSeek（Deepseek Harness）4,096 场景（262,144 步）随机事件源迁移 + 0001～9999 全量 **3,652,059 天**公历对拍 + 41 桥接 11,417 次轰炸 + 真实 Edge XSS 检查；Gemini（Antigravity）独立会话 6 维度只读白盒逐行终审（基线 `1a24c7e`） | 双路联手捕获 3 个真 P1 + 3 个 P2 + 5 个 P3 并全部一次性根治：<br>1. **P1-1**：`start` / `try_start` / `act()` 提交前补齐最终世界静动态 ID 冲突预检，彻底消除加速 vs 非加速因果分叉；`snapshot_current_world` 兜底绝不漏出裸 `self.world` 给 E2 接管<br>2. **P1-2**：新增 `load_sandbox_preserving_save_config` 锚定宿主 `max_jumps` 与 `ClampToOrigin` 策略，单次解析并封堵配额/策略劫持<br>3. **P1-3**：私有化裸 `encode_sandbox_save_json`，统一 `try_encode_sandbox_save_json` 与按需 2,000,000 字符 / 4096 条回滚守卫，杜绝导出不可自读死档<br>4. **P2/P3 全清**：`StepReport` 落库克隆隔离、`sb_use_memory`/`sb_write_capsule` 校验 Layer 2 已习得情报、旧 `tc_*` 错参不再虚增 `frontier_hits`、前端独立 `v3` 攻略键与内联 `favicon` 及读档/改额度清局部草稿、`sb_actions_since` 参数名对齐 `after_seq`、`validate_static_events` 空表也校 `origin <= max_date` | `03236e3`<br>`743b86c` | 单元测试扩至 **69/69**（Colab Ubuntu GCC 13.3 + Debian 12 GCC 12.2 四后端含 `native` debug/release 276/276 全绿）+ 桥接探针扩至 **38/38**；4,096 场景 26 万步 & 365 万天全公历 & 4,096 步沙盒随机双引擎全 0 失败 |
| **第 10 轮（PR #1 多环境联合盲区审计：盲区红队 + Linux 云端沙盒 + Colab Native）** | 独立盲区审计（PR #1 基线 `743b86c`：120 例近 2MB 非规范 JSON、12 标签并发、4,320 步核心交叉 fuzz、5×5 业务矩阵）+ Linux Debian 12 / Node 18.20 LTS / GCC 12.2 第三方 PR 审查 | 捕获 3 个真 P1 + 6 个 P2 + 4 个 P3 并一次性闭环：<br>1. **P1-1**：`replay_and_validate_to` 补齐初始世界与每次 `apply_action` 后的静动态 ID 冲突检查，封死 `load()` 在起点与 `after_minute_events` 末动作短路的 E2 加速分叉；`start` 对齐 `validate_story_rules`<br>2. **P1-2**：`sb_import_save` 对齐 `sb_stricter_opt(host, active)`，彻底封堵“先导 0 额度档、再导无限档”的两步配额放宽<br>3. **P1-3**：前端补回 `storage` 跨标签事件监听 + `guide_store` 清理世代号，杜绝跨标签清空后攻略复活<br>4. **P2/P3 全清**：新增 `web/package.json` (`"type":"module"`) 修复 Node 18 LTS 开箱 ESM 报错；攻略树改迭代栈 + `try/catch` 消除 4,050 深链爆栈；超 10,000 节点截断保留未合并写前日志并前端显式预警；2012 截止/2026 公开后举报不再倒改 `bf_confession_cancelled`；封存后套话同样拒绝无风险打赌；回溯/封存/读档彻底同步输入框、复选框与未来对照表；`sanitize_utf16` 规范合成 Unicode 标量值 | `d46de4b` | 单元测试扩至 **71/71**（Ubuntu + Windows CI 四后端含 `native` 全绿）+ 桥接探针扩至 **40/40**（含两步零额度防放宽 #39、截断日志保全与防复活 #40） |
| **第 11 轮（纯核心 8 文件极限红队攻击）** | DeepSeek（Deepseek Harness）独立只读核心红队（在 `743b86c` 上新增 32 个攻击测试，覆盖 0001→9999 四策略、5006 同分钟静态 + 2560 混合 shortlex 压测、12 组极端加速与 24 组 E2 震荡、50+ 伪造存档、白盒非法日历注入） | 确认 0 P0，10 类极限压力全未击穿；针对 P1-3（已在 `d46de4b` 提前堵死）之外额外挖出的 2 P1 + 2 P2 + 2 P3 全部零破坏根治：<br>1. **P1-1**：`start`/`try_start`/`load` 新增可选 `clone_action` / `clone_event` / `clone_memory` 深拷钩子（默认 `None` 零开销、100% 向后兼容），全边界深隔离含 `Array/Map/Ref` 的可变 `A/E/M`，并同步接入 `class_sandbox`<br>2. **P1-2**：`estimate_units_for` 改在临时深拷贝上调用 `estimate_world_size`，彻底杜绝带副作用的估算器污染冻结 Checkpoint<br>3. **P2-1**：`act()` 完成时刻二次 `prepare_action` 同步校验 `committed_payload == record.payload`，与 `load()` 100% 同口径<br>4. **P2-2**：`pick_next_event_unified` 与 `check_dynamic_event_conflicts` 运行期显式拦截同批重复动态事件 ID（`<=2` 零分配快路径）<br>5. **P3-1 / P3-2**：负数 `estimate_world_size` 保守按 `1L` fail-closed（封死 `budget=0` 放行）；`Weekly([])` 与反向窗口统一 `Err(InvalidStaticEvent)` | `471bfe4` | 单元测试扩至 **74/74**（Ubuntu + Windows CI 四后端含 `native` 全绿）+ 桥接探针 **40/40** 双模式全绿 |
| **第 12 轮（多模型纯静态形式化白盒复审 + 最终收口实测）** | ChatGPT（Codex）纯静态形式化推演 + Gemini 客户端二次盲区核验 + DeepSeek（Deepseek Harness）`2a83f00` 终审全量复跑（14/14 核心对抗 4 配置全绿 + 9/9 沙盒/持久层全绿 + 真实 Edge 4,600 层展开压测） | 核心 8 文件在 14 项极限对抗下实现 **0 P0 / 0 P1 / 0 P2 / 0 P3 满分清零**；连同白盒复审与终审实测一次性收口全部边界：<br>1. **核心 11 项（3 P1 + 6 P2 + 2 P3）**：`act()` 起点规范化 payload 与 `duration_minutes` 双幂等复验；`load()` 补齐 `ApplyAtStart` 最小回溯下界 `min_rewinds <= jumps_used`、`jumps_used == 0` 连续 `seq`/`next_seq` 与 `M: Eq` / 可选桶化 O(n) `memory_key` 记忆去重；失败写事务零遥测变更；5 类非高频只读 `W` 回调加速态深拷贝隔离且重放失败不置有效前沿；可组合 `max_events_per_minute` 单分钟预算护栏（加速/非加速/`load()` 三路严格等价）；`advance_seconds` 未满 1 分钟保留 `last_step_report()`；补齐 `history_epoch >= max_i32` 守卫<br>2. **前端与微沙盒最终收口（1 P1 + 1 P2 + 1 P3）**：`renderGuideTree()` 改为 O(1) 嵌套深度的扁平 `<ul class="guide-flat-list">` + 限幅缩进与深度徽标，彻底消除 Chromium Blink C++ 布局 4,600 层递归 `STATUS_STACK_OVERFLOW`（真 Edge 5,000 层展开实测 0 崩溃/0 报错）；`class_sandbox` 4 处截止判定收紧为 `w.capsule_status == Expired \|\| rec.completed_at >= deadline_seal_at`，封堵 `23:59` 同分钟 `DeadlineSeal` 后仍取消表白；全仓跟踪文件清零残留代称 | `27e1a1c`<br>`2a83f00`<br>`c88b06b`<br>`3262cc7` | 单元测试 **76/76**（4 配置全绿，0 警告）+ 桥接探针 **40/40**（含 `23:59` 同分钟截止回归）+ 14/14 独立核心对抗全绿 + 真 Edge 5,000 层攻略面板可见展开实测 0 崩溃/0 异常 |
| **第 13 轮（v0.3.1 发布后三路独立盲审 + 顶配核心深审收口）** | 发布后三路独立盲审（Gemini 洁净室定向红队 + Gemini Linux 四后端盲审 + ChatGPT（Codex）`9dcec38` 核心深度审查与 172.5 MB 加强版跨版本对拍），均确认 **0 P0 / 0 P1** | 一次性根治 3 类高价值 P2 + 2 类 P3（100% 保持公开 API 与 `format_version=2` 兼容）：<br>1. **P2-1（消除 5,000 已触发事件下的 `O(N×E)` 退化）**：`world_snapshot()` / `observe()` 拆出纯世界快照路径，不再复制/丢弃 `fired_event_ids`；活前沿常驻 `fired_set` 并引入无拷贝 `FiredTracker` 增量试算层（失败直接丢弃、提交仅合并 `O(K)` 新增事件）——5,000 已触发事件下 1,000× `world_snapshot()` **`39.89 ms → 0.073 ms`（~546×）**、200× `act()` **`78.33 ms → 0.293 ms`（~267×）**，扩展至 50,000 已触发事件仍平直 `O(1)`<br>2. **P2-2（读档严格数学下界）**：统计全部两两不相交的行动序号缺口段并与 `ApplyAtStart` 时间重叠做逻辑或（杜绝双计误杀）；补齐 `max_date` 末日 `ApplyAtStart` 不可达中途态校验（精确放行单日 `ClampToOrigin` 且 `started_at == origin` 合法正例）以及单日不可跳故事 `jumps_used > 0` 拒绝<br>3. **P2-3 / P3 收口**：`observe()` 失败返回 `Err` 保持 `acceleration_stats()` 全字段零漂移；补清 `StoryRules.initial_world` 独立工厂、`view()`、`advance_seconds()` 亚分钟保留上次报告与 `AccelerationStats` 契约注释 | `83bdbf9` | 单元测试扩至 **79/79**（0 警告，`pkg.generated.mbti` 零破坏性差异）+ 桥接探针 **40/40** + 专项 5 考题（171,003 次合法档往返 0 误杀、50k 事件 `O(1)`、10k 步 485 ms 长流程 0 偏差）+ 双平台固定版本 CI [Run #51940424045](https://github.com/linbei566/timeline_engine/actions/runs/51940424045) 全绿 |
| **第 14 轮（v0.3.2 直播记忆桶化去重与末日/锁时分读档收紧）** | ChatGPT（Codex）对 `v0.3.1`（`83bdbf9`）独立复核（0 P0 / 0 P1，确认 2 条伪造存档下界 P2 与 1 条万级记忆 `O(n²)` 查重优化） | 一次性根治（100% 向后兼容 `format_version=2`）：<br>1. **直播记忆可选桶化去重**：`TimelineEngine::start` / `try_start` 新增可选 `memory_key?`（与 `load()` 完全对称），引擎常驻 `memory_buckets`（与 Layer-2 同寿命、回溯不清空、读档单遍重建、保留插入顺序与哈希碰撞 `Eq` 精确兜底），同步接入 `time_capsule` 与 `class_sandbox`——良好键分布下 10,000 条独立记忆累计 `Eq` 比较次数由 **`49,995,000 → 0`**（重复查重 **`1`** 次）<br>2. **末日保留动作后序号缺口拦截**：按 `effective_time.date() == rules.max_date` 统一拦截 `ApplyAtStart` 与 `ApplyAtCompletion` 下不可达的内部/尾部缺口（精确保留单日 `ClampToOrigin` 且 `prev_eff == origin` 的合法对照）<br>3. **锁时分 2 次回溯下界**：首版覆盖 2 日边界（同边界序号缺口取 `max` 绝不双计） | `e8e17a4` | `v030_test.mbt`（扩至 **81/81**，0 警告）+ 114,002 次全 16 策略合法档往返 0 误杀 + 桥接探针 **40/40** + `cmd/verify` & `v0.2.2` 跨版本 SHA-256 一致 |
| **第 15 轮（v0.3.2 四方联合黑白盒发布终审与证据链收口）** | 四组独立只读黑白盒联合终审（基线 `e8e17a4`，四方均确认 **0 P0 / 0 P1**，含跨版本 `v0.3.1` 逐字段差分、有界 BFS 状态空间枚举、3 种子 × 10,000 步长流程与 50,000 记忆压测） | 聚焦收口唯一核心边界与文档/证据一致性（严格冻结加速架构与存档协议）：<br>1. **多日 `ApplyAtStart` 2 次回溯下界推广**：三组测试分别通过 3/4/5 日故事独立复现 `last_day - 1` 过窄问题，现推广为 `prev_end_day == last_day && prev_start_day < last_day && target_day == prev_start_day && target_tod < prev_end_tod && !can_clamp_retain`（独立反证确认为精确必要条件，同时验证“提前等待 1 跳到达次日”合法正例 0 误杀）<br>2. **复杂度与契约透明化**：在 `engine.mbt`/`save_load.mbt`/`README.md`/`docs/DESIGN.md` 明确 `memory_key` 期望 `O(1)` vs 桶最坏 `O(B)` / 全碰撞 `O(M²)` 及稳定纯函数与 `load()` 重传契约；分列关闭/开启检查点 `O((W+E)/I)` 均摊复制成本；明确存档校验为必要条件筛查而非完整可达性证明<br>3. **发布卫生与真冻结证据链**：新增 `CHANGELOG.md` 与 `.moonignore`（排除 `AGENTS.md`）；在干净冻结提交 `6cbba19` 上重跑当时的三份基准与验证日志 | `6cbba19`<br>（证据同步随后续提交落盘） | `v030_test.mbt` 扩至 **82/82**（含 3/4/5 日边界、等待 1 跳正例、0001/9999 极限日、同边界/多边界与全 16 策略适用性）+ `pkg.generated.mbti` 零变化 + 桥接探针 **40/40** + `6cbba19` 原始证据全绿 |
| **第 16 轮 · v0.4.0** | 大幅回拨性能复核，基线 `82e56a5` | 24,000 条事件只留 144 条，仍逐个删除 23,856 个索引项。 | [`1e1732d`](https://github.com/linbei566/timeline_engine/commit/1e1732d852841f92f0b9c42dbf5f5b1812aad7f2) 按较短一侧更新索引。 | [深浅回拨](../deep_rewind_test.mbt)验证再次触发和读档。[同目标基准](rewind-benchmark.md)中，单次深回拨中位数由 13.338 ms 降至 1.250 ms。 |
| **第 17 轮 · v0.5.0 初审** | Gemini 独立审计开发版，Codex 复现 | 超预算快照挤掉旧缓存，分支预先深拷贝世界，版本不变时多查日程。 | [检查点与分支修复](#检查点与分支修复) | 同组 14 项测试由 **9 项通过增至 14 项通过**。[复测输出](evidence/release-guards-v050.log) |
| **第 18 轮 · v0.5.0 终审** | DeepSeek 独立审计首份候选 ZIP，Codex 复现 | 解压后自检失败，工作区可能复制过期网页文件，双预算返回值取决于是否还有兄弟分支。 | [候选包与搜索修复](#候选包与搜索修复) | [真实 ZIP 回归](../scripts/check-archive.mjs)通过。搜索专项由 **5/7 增至 7/7**。 |
| **第 19 轮 · 迷宫与温室** | 逐层推演交叉验证，单独统计 | 检查相同位置不同持钥状态是否误合并、首次抵达是否提前停止、关闸同分钟是否误放行。 | [独立对照](#多分支推演验证)通过。另统一了两个接口的双预算优先级。 | [18 组地图、78 次路径回放及 62 个温室结果](evidence/simulation.log)均通过。 |

### 检查点与分支修复

**第 17 轮**用修复后的同一组 JS Release 测试分别运行初审源码和修复版。旧代码通过 9/14，失败的 5 个用例中有 4 个涉及检查点、1 个涉及动态日程。修正后通过 14/14。下表同时记录独立审计提出的接口和验证改进。

| 触发条件与原表现 | 改动 | 回归依据 |
|---|---|---|
| **固定间隔超预算**。预算 4，已有两份各占 2 的检查点。再提交一份估值为 5 的候选，已有快照从 2 份降至 0 份。 | [冻结逻辑](../acceleration.mbt)对两种保存模式都先比较单份估值和总预算。超限直接跳过，不触发淘汰。 | [预算回归](../adaptive_checkpoint_test.mbt)断言仍有 2 份、占 4 单位，随后回到两个时刻都命中。 |
| **创建分支重复拷贝**。有历史时，默认配置会在分支创建时立即冻结一次，带估算器时还要额外拷贝。 | [分支初始化](../branch.mbt)只接管隔离后的世界，两个间隔从分支起点重新计数。读档后显式启用加速仍可建立首个检查点。 | 有效加速前沿下，每次创建分支从 2 或 3 次世界克隆降至 **1 次**，估算 0 次。[340 步推演](planning.md#推演成本)在默认配置下从 2,213 次降至 1,957 次。 |
| **关闭自适应后误淘汰**。第 30、35、40、60 个事件各有快照，行动数都为零。切回固定间隔再写入，最远的第 30 个事件快照先被淘汰。 | [淘汰算法](../acceleration.mbt)识别没有新增行动的区间，将事件数纳入间距，优先移除更密集的第 35 个事件快照。 | [切换策略测试](../adaptive_checkpoint_test.mbt)依次回到第 35 和第 30 分钟，命中从 1 次增至 2 次，重放事件由 30 次降至 5 次。 |
| **行动完成后重复查询**。启用加速、同分钟先结算事件且日程版本不变时，一次 `act(1)` 调用两次日程回调。 | [行动结算](../engine.mbt)复用[同一次扫描](../schedule.mbt)。版本改变或尚未验证时仍检查全部 ID，包括窗口外的冲突。 | [动态窗口测试](../dynamic_windows_test.mbt)断言稳定版本只查询 1 次，同时验证改期、冲突回滚和零时长行动。 |
| **分页世界难以比较和调试**。含分页数组的外部世界不能直接派生 `Eq`、`Debug`。 | [分页数组](../paged_array.mbt)补充按值比较、调试输出、快照迭代和数组导出。共享页可跳过逐项比较。 | [外部接口测试](../paged_array_test.mbt)覆盖不同页尺寸、部分尾页、迭代时写入与可变元素隔离。前提见[使用说明](paged-world.md)。 |

另有两项容易误读的行为。其一，`search_plan` 从新分支开始，根节点的 `history_epoch` 为 0，路径内部才累计回拨次数。[测试](../planning_test.mbt)明确了这个约定。其二，关闭检查点或只测标量世界会低估克隆成本。[分支基准](scheduling.md#分支复制的实际成本)同时测间隔 0、默认间隔 32 和首次写入。[推演基准](planning.md#推演成本)保留了短历史、大型平铺世界启用加速后更慢的对照。

初审还发现构建产物进入源码包。项目在根目录的 `.moonignore` 中排除 `web/gen/`，并统一版本、两份 README、变更记录和验证程序横幅。[打包检查](../scripts/check-package.mjs)验证版本和文件清单。下一轮用实际 ZIP 测试后，发现仅有仓库根目录的排除规则仍然不够。

### 候选包与搜索修复

**第 18 轮**将同一组检查分别用于首份候选和修正后的源码。两份候选均标记为 v0.5.0。首份 ZIP 的 SHA-256 前 12 位为 `05bf4e24ab60`。在原仓库内自检通过的版本，解压后仍可能失败。

| 编号与复现方式 | 原因和修复 | 修复后的判定 |
|---|---|---|
| **P1-1 · 解压后自检**。解压首份 ZIP，构建网页，再执行 `node scripts/check-package.mjs`，出现 `Unexpected package file: web/gen/web_bridge.js`。 | 原 ZIP 本身未夹带这个文件。它也没有根目录的 `.moonignore`，所以再次打包会包含刚生成的 JS。[构建脚本](../scripts/build-web.mjs)在生成目录中补建缺失的忽略规则，保留用户已有配置。 | [解压重建测试](../scripts/check-archive.mjs)从真实 ZIP 构建网页并重新打包。文件清单仍排除 `web/gen/`，桥接与温室检查通过。 |
| **P2-1 · 两种预算同时用尽**。仍有候选时，将深度和步数都设为 0 或都设为 1。没有兄弟分支时返回 `DepthLimit`，有兄弟分支时可能返回 `StepLimit`。 | [搜索循环](../planning.mbt)在最后一个栈帧弹出后也检查被截断的选择。若仍有未探索选项且步数耗尽，统一返回 `StepLimit`。 | [搜索边界测试](../planning_test.mbt)旧代码 5/7，修复后 7/7。最后一步达标仍是 `Found`，全部选项确实走完仍是 `Exhausted`。 |
| **P2-2 · 工作区网页构建**。将源码作为 `moon.work` 成员。新目录找不到产物，留有旧文件时还可能错误复制旧版。 | [构建脚本](../scripts/build-web.mjs)读取本次构建返回的 JSON，按完整包名和 JS 后端匹配唯一产物，使用编译器报告的绝对路径。 | [工作区回归](../scripts/check-archive.mjs)先验证全新 Debug 构建，再向旧位置写入会抛错的文件。Release 输出须与当次编译产物逐字节相同。 |
| **P3-1 · 本地依赖声明**。工作区已列出两个成员，应用仍无法导入库。 | [接入说明](guide.md#用本地-zip-接入)补上消费方 `moon.mod` 的版本依赖，并区分工作区成员、模块依赖和包导入。 | [源码包测试](../scripts/check-archive.mjs)从包内接入指南提取配置与测试，创建独立项目，同时编译运行首页、花园和推演示例。 |

独立终审报告另记录了 112,640 步多分支差分、约 4,420 次搜索结果对照和 5,120 次合法存档往返。这些是外部审计工作量，不计入本仓库的单元测试总数。当前可复跑的检查和结果见[专项复测日志](evidence/release-guards-v050.log)。

---

## 3. 可复现性能基准与体积数据

### 测试环境

- **CPU**：Intel Core i7-14700HX（Windows 11 x64）
- **MoonBit 工具链**：`moon 0.1.20261218` / `moonc v1.0.0-rc3+59b6157b9`
- **Node.js**：`v24.16.0`
- **复现命令**：`node scripts/build-web.mjs --release && node scripts/bench.mjs`

### 3.1 多后端发布产物体积（零外部依赖，`v0.3.2` 提交 `6cbba19` 实测）

| 构建目标 | 产物路径 | Release 体积 | 说明 |
|---|---|---:|---|
| `wasm-gc --release` | `_build/wasm-gc/release/build/cmd/main/main.wasm` | **47.8 KiB** (`48,926 B`) | 完整引擎（含 v0.2 加速层 + v0.3 静态索引/周期模块/单分钟预算 + v0.3.1 无拷贝 `FiredTracker` 增量前沿 + v0.3.2 可选桶化 `memory_key`）+ CLI |
| `wasm --release` | `_build/wasm/release/build/cmd/main/main.wasm` | **65.7 KiB** (`67,275 B`) | 线性内存 Wasm 完整引擎 + CLI |
| `js --release` | `_build/js/release/build/cmd/main/main.js` | **291.2 KiB** (`298,219 B`) | JS CLI 完整演示 |
| `js --release` (Dual ESM Bridge) | `web/gen/web_bridge.js` | **1,378.0 KiB** (`1,411,089 B`) | 同时打包旧版 `time_capsule` (`tc_*`) 与新版高自由度 `class_sandbox` (`sb_*`) 双场景、完整宿主锚定 JSON 编解码与回滚守卫 |

### 3.2 `v0.3.2`（`6cbba19`）核心基准实测对比（与 [`docs/evidence/benchmarks.log`](evidence/benchmarks.log) 完全一致）

> **口径说明**：下表 A/B/C 直接摘自干净冻结提交 `6cbba19` 上实跑生成的 [`docs/evidence/benchmarks.log`](evidence/benchmarks.log)（Windows 11 平衡电源模式，JS Release，Node `v24.16.0`）；历史 `v0.3.0`（性能模式）实测基线数据另在表中显式标注版本以供对照，不同电源策略与负载下绝对毫秒会有波动，应重点看数量级加速比与复杂度形态。

#### A. 高密度静态事件索引对比（`6cbba19` 实测，3 轮交替中位数 `Dynamic O(E²)` vs `StaticEventIndex O(log E + K)`，均开启 Frontier 加速）

| 固定事件数 `E` | 指标 | 动态源线性扫描 | 静态事件索引 | 实测提速 / 建表耗时 |
|---:|---|---:|---:|---|
| **1,000 条** | 单次跨日全扫（全触发）<br>100 步增量 `act()` 推进 | `471.99 ms`<br>`541.13 ms` | **`2.42 ms`**<br>**`2.70 ms`** | **195.22×**<br>**200.78×**（索引构建 `0.87 ms`；`v0.3.0` 历史基线 `60.95→0.59 ms` / `69.80→5.07 ms`） |
| **5,000 条** | 单次跨日全扫（全触发）<br>100 步增量 `act()` 推进 | `12,808.24 ms`<br>`12,870.36 ms` | **`6.11 ms`**<br>**`9.30 ms`** | **2,096.14×**<br>**1,384.09×**（索引构建 `3.48 ms`；`v0.3.0` 历史基线 `1,544.90→1.98 ms` / `1,620.24→26.91 ms`） |

#### B. 长历史行动扩展压测（`6cbba19` 实测，3 轮交替中位数 `U-A / A-U / U-A`）

| 规模 `N` | 指标 | 未加速（全量重放） | 开启 Frontier + Checkpoints | 实测提速 / 命中 |
|---:|---|---:|---:|---|
| **500 步** | 连续 `N` 次 `act()` 中位数<br>100 次 `world_snapshot()` (`O(W)`)<br>100 次完整 `view()` (`O(W+N+E+M)`) | `19.48 ms`<br>`5.65 ms`<br>`7.88 ms` | **`3.82 ms`**<br>**`0.03 ms`**<br>**`0.88 ms`** | **5.10×**<br>**196.02×**<br>**8.91×**（`full_replays=0`） |
| **2,000 步** | 连续 `N` 次 `act()` 中位数<br>100 次 `world_snapshot()` (`O(W)`)<br>100 次完整 `view()` (`O(W+N+E+M)`) | `288.14 ms`<br>`21.01 ms`<br>`27.02 ms` | **`12.81 ms`**<br>**`0.02 ms`**<br>**`4.40 ms`** | **22.49×**<br>**1,077.45×**<br>**6.14×**（`full_replays=0`） |
| **10,000 步** | 连续 `N` 次 `act()` 中位数<br>100 次 `world_snapshot()` (`O(W)`)<br>100 次完整 `view()` (`O(W+N+E+M)`)<br>回溯 90% + 50% + 25% 合计 | `5,780.94 ms`<br>`105.18 ms`<br>`155.23 ms`<br>`3.42 ms` | **`30.38 ms`**<br>**`0.03 ms`**<br>**`35.09 ms`**<br>**`1.50 ms`** | **190.30×**<br>**3,328.37×**<br>**4.42×**<br>`cps=5, f_hits=10201, cp_hits=3, full=0`（`v0.3.0` 历史性能模式基线 `1,731.06→7.78 ms`） |

#### C. 检查点关闭 vs 开启（`O(E/I)` 均摊复制）与 `memory_key` 分布实测对照

| 专项维度 | 配置 / 分布 | 实测结果（JS Release） | 复杂度与边界解读 |
|---|---|---|---|
| **已触发事件扩展：关闭检查点** | `max_checkpoints = 0`（仅活前沿），`E = 5,000 → 50,000` | `5,000` 事件（`v0.3.1` 历史基线）：1,000× `world_snapshot()` `39.89 → 0.073 ms`（~546×），200× `act(0)` `78.33 → 0.293 ms`（~267×）；<br>`50,000` 事件（`e8e17a4` 独立实测）：200× `act(0)` **`1.97 ms`**，1,000× `world_snapshot()` **`0.22–0.28 ms`** | 活前沿步进与 `world_snapshot()` 仅付 `O(W)`，与已触发事件数 `E` 完全解耦 |
| **已触发事件扩展：开启检查点（v0.3.2 历史数据）** | 默认 `checkpoint_interval = 32, max_checkpoints = 32`，`E = 5,000 → 20,000 → 50,000` | 200× `act(0)`（含 6 次检查点落点，`e8e17a4` 独立实测）：`2.59 ms → 14.27 ms → 18.76 ms`；`world_snapshot()` 仍平直 `0.22–0.28 ms` | 每 `I` 步落点需复制 `O(W)` 世界与 `O(E)` 已触发事件列表（均摊 `O((W + E) / I)`，驻留 `O(C · E)`） |
| **记忆桶化去重：`memory_key`** | `N = 10,000` / `50,000`（`e8e17a4` 独立多轮中位数） | `10,000` 条：唯一键 **`17.99 ms`**（`Eq=0`，`load()` **`2.80 ms`**） vs 64 桶碰撞 **`40.68 ms`**（`Eq=776,256`） vs 全碰撞 `955.33 ms`（`Eq=49,995,000`） vs 未开键 `980.62 ms`；<br>`50,000` 条：唯一键 **`66.37 ms`**（`load()` **`18.98 ms`**，净增堆 `+13.05 MB`）、高频重复 **`17.16 ms`**；全碰撞与未开键在 `8 s` 上限截断于 ~2.9 万条 | 良好键分布期望 `O(1)`，桶内最坏 `O(B)`，全碰撞退化为 `O(M²)`（未比旧路径更慢）；`load()` 需重传 `memory_key` 才能维持索引 |

#### D. 真实 `time_capsule` 网页桥接、跨版本黄金裁判与全套探针（`6cbba19` 实测）

| 基准项 | 测试规模 | 实测结果 | 工程解读 |
|---|---|---|---|
| **公历 O(1) 跳跃与日期校验** | 50,000 次跨年跳跃 | **`35.6 ms`**（**1,404,609 ops/s**，`0.71 µs/op`；`v0.3.0` 历史性能模式 `13.7 ms`） | 跨 14 年与跨 1 天同为常数时间 |
| **完整 14 年双时间线因果闭环** | 200 轮 × 16 步引擎操作（含 2 次回溯、2 次跳 2026 年公开与观测） | **p50 = `2.145 ms`**（mean `2.284 ms`，p95 `3.895 ms`；`v0.3.0` 历史性能模式 `0.521 ms`） | 远低于 60fps 16.6 ms 单帧预算 |
| **同分钟密集定时事件（`v0.1.0` 历史基线）** | `E = 100` / `500` / `1,000` | `E=1000`：`6,458 ms` → **`107 ms`**（`view` `6,437 ms` → **`102 ms`**） | `Map[String, Bool]` 查重提速 **60×** |
| **真实 `time_capsule` 动作历史扩展（每步全量 JSON 视图 + 膨胀 `chat_log`）** | 10 / 50 / 200 / 500 步 | `6cbba19` 实测：`2.016` / `20.047` / `320.787` / **`1,978.508 ms`**（validated load p50 `51.376 ms`，`68.3 KiB`）；<br>`v0.2.0` 历史 3 轮交替 A/B 中位数：500 步总耗时 `3,833 ms → 1,779 ms`（约 2.15×） | 桥接层每步全量序列化聊天与行动 JSON 占大头，因此核心提供 `clock_status` / `world_snapshot` / `actions_since` 轻量读取接口 |
| **O(n) 记忆去重与 JSON 解码** | 100 / 500 / 2,000 / 4,000 条 | `6cbba19` 实测 p50：`1.503` / `4.867` / `17.791` / **`32.630 ms`**（4,000 条 `175.0 KiB`；`v0.3.0` 历史性能模式 `8.90 ms`） | 线性扩展，与 `benchmarks.log` 逐项一致 |
| **仓内全量验真与跨版本冻结对拍** | `cmd/verify`（3,652,059 天公历 + 4,096 场景 / 262,144 步）+ `v0.2.2 (a54ed04)` vs `6cbba19`（768 场景 / 49,152 步） | 全部 **0 失败**；`v0.2.2` vs `6cbba19` `wasm-gc` & `js` SHA-256 **逐字节一致**（`a2eaf56c...f5db7`） | 静态索引、加速层与 `memory_key` 均不改变因果语义 |
| **全套 40 项桥接与存储探针** | `node scripts/check-bridge.mjs`（debug & release 双构建） | **40/40 PASS**（双模式全绿） | 覆盖 29 项旧版回归 + 11 项 `v0.3.x` 专项（转发取消动态事件、抖动触发/回溯撤回、预言书+赌约叠加、E2 零重放读档、FFI/UTF-16 守卫、宿主限额/策略防劫持、近 2MB 体积回滚对称性、Layer 2 已习得情报校验、两步零额度防放宽、截断日志保全与跨标签防复活） |

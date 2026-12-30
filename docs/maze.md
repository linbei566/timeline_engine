# 流光迷宫

迷宫把剧情分支变成了看得见的路。游戏决定有哪些选择、每次行动耗时多久、何时关闸。[推演模块](simulation.md)负责从同一状态试走不同选择，保留每条路线的来历。

## 参数顺序

创建地图时先传尺寸，再传种子。`@maze.generate(1, 2130, Timed, deadline=119)` 与网页调用 `maze_reset(1, 2130, 2, 119)` 指向同一张大型限时地图。

| 参数 | MoonBit 库 | 网页桥接 |
|---|---|---|
| 第 1 个 · 尺寸 | 0 为 41 × 25，1 为 65 × 39，2 为 101 × 61 | 同左 |
| 第 2 个 · 种子 | 1 到 999999 | 同左 |
| 第 3 个 · 模式 | `Plain`、`Key`、`Timed` | 依次用 0、1、2 表示 |
| 第 4 个 · 关闸分钟 | 可选命名参数 `deadline`，默认 0 | 必填位置参数，自动选择时传 0 |

关闸分钟的范围为 0 到 30000，只有限时模式使用它。自动关闸比最早可达时刻晚一分钟。库函数返回可选地图，参数无效时返回 `None`。桥接返回 JSON 文本，参数无效时 `ok` 为 `false`，当前迷宫不变。

## 从一次选择到两条时间线

打开[在线迷宫](https://linbei566.github.io/timeline_engine/maze.html)或下载[Wasm-GC 离线版](https://github.com/linbei566/timeline_engine/releases/download/v0.5.2/maze-demo-wasm.html) · [JS 离线版](https://github.com/linbei566/timeline_engine/releases/download/v0.5.2/maze-demo.html)。选「大型」和「限时闸门」，保留种子 `2130`，点「重置」再点「单步」。入口的一个光点变成两个，时钟从第 0 分钟走到第 1 分钟。

在仓库中新建一个测试包，或使用已依赖 `linbei566/timeline_engine@0.5.0` 的项目。把下面这段放进 `moon.pkg`。

```moonbit
import {
  "linbei566/timeline_engine/examples/maze" @maze,
} for "test"
```

把下面的测试存为同目录的 `fork_test.mbt`，在该目录运行 `moon test fork_test.mbt --target js`。格子从左上角的 0 开始逐行编号，地图每行有 65 格，所以右边是 1，下面是 65。

```moonbit
///|
test "one choice, two timelines" {
  let board = @maze.generate(1, 2130, Timed).unwrap()
  let wave = board.simulate()
  let first = wave.step().unwrap()
  assert_eq(first.map(n => n.parent), [Some(0), Some(0)])
  assert_eq(first.map(n => n.world.cell), [1, 65])
  for node in first {
    let clock = node.clock
    assert_eq(clock.current_time.to_epoch_minutes() - clock.origin.to_epoch_minutes(), 1L)
    let moves = wave.path(node.id).unwrap()
    let replay = board.engine().try_plan(moves).unwrap()
    assert_eq(replay.world_snapshot(), node.world)
  }
}
```

两条分支从同一个父节点出发，各走了一分钟。测试还会用 `path()` 取出各自的行动，在新会话里按原顺序执行，核对重放得到的世界状态是否与原节点一致。

## 画面与代码对照

| 画面里发生的事 | 对应的代码 |
|---|---|
| 一个光点在岔路口分成几个 | [迷宫规则](../examples/maze/movement.mbt)列出可走的方向。每调用一次 [`step()`](../simulation/simulation.mbt)，引擎就从每条活跃分支的当前位置分别尝试下一步。 |
| 在「钥匙迷局」里，绕回同一格还能继续走 | [状态合并规则](../examples/maze/movement.mbt)同时看位置和钥匙。拿到钥匙的分支可以折返开门，另一条分支的背包不会跟着改变。 |
| 两条路线到了同一个出口，只有一条通过 | [时间线引擎](../engine.mbt)按行动耗时推进时钟，途中结算关闸事件。到达和关闸恰好在同一分钟时，这个示例先关闸。 |
| 点击出口记录，整条路线亮起 | [MoonBit 接口](../web_bridge/maze.mbt)返回每一步的位置和上一步的编号。[网页](../web/maze.js)沿编号往回找，把这段行动历史连成光轨。 |

从「玩法说明」切到[温室](https://linbei566.github.io/timeline_engine/lab.html)，同一个推演器会尝试 31 个开阀时刻。这里每条分支代表一种浇水时间，详见[逐分钟对照](planning.md#查看所有开阀时刻)。

## 试一张地图

保持种子 **2130**，选择 **大型**。种子和尺寸相同时，三个模式共用相同的通道。起点在左上，出口在右下。每一步耗时一分钟，允许从西侧或北侧走进同一个出口。

| 模式 | 可复现的结果 |
| --- | --- |
| 自由探索 | 第 118 分钟先从西侧抵达。其他分支持续探索，直到第 144 分钟从北侧抵达 |
| 钥匙迷局 | 原先的两条路径都被锁挡住。先绕到钥匙所在的死路再折返，第 158、204 分钟分别通过 |
| 限时闸门 | 自动在第 119 分钟关闸。改成 118 时两边都来不及，改成 145 时两边都能过。清空时间输入框再应用可恢复自动设定 |

若想观察更多同时移动的分支，选 **巨型** 与 **钥匙迷局**。这张图有 101 × 61 = 6,161 个格子，同一格可以保留有钥匙和无钥匙的两段历史。种子 2130 下，第 288 分钟最后一条成功路线抵达，直到第 301 分钟整张地图才探索完。点击历史曲线回看第 125 分钟左右的光轨，点格子查看通路。每个位置可以有不同的历史，双箭头在它们之间切换。点击抵达记录可单看对应的路线。常亮模式保留探索过的光路颜色，关闭后活跃路线会更突出。

- 空格播放或暂停，左右箭头逐步移动，R 回到起点，L 切换光轨，F 切换全屏。
- 滚轮或双指缩放，拖动平移，按 0 复位视图。点击活跃的光点后，遇到岔路会沿第一个仍在探索的后继继续追踪。点击「全部光路」取消追踪。
- 拖动曲线查看已生成的历史。回看后继续，会先播放已有的层，再接着推演。切换规则、换图和重置都会开启新会话。
- 种子范围 1 到 999999。关闸时间可设为第 1 到 30000 分钟。自动值为几何最短步数加一，若两条路线同速则都能通过。
- 系统偏好减少动态效果时，页面初始暂停。点击播放即可开始。帮助面板提供温室入口。

[查看第 125 分钟的巨型地图](maze-preview.png) · [观看限时闸门实机回放](maze-wave.gif) · [逐项验证与运行记录](VERIFICATION.md#多分支推演验证)

## 实现和边界

[地图](../examples/maze/grid.mbt)从活动格集合中混合选择新格和随机格，生成弯曲的树形通道后补入环路。生成器先保证不经出口也能遍历整张地图，再接上两个终点入口。钥匙放在需要绕路的叶子上。地图生成的距离计算只用于放置道具和设置初始限时。

[行动规则](../examples/maze/movement.mbt)检查目标格和墙壁，移动耗时一分钟。关闸是固定时间事件，同分钟按自动事件优先处理。行动和自动事件都在 MoonBit 中执行。每次调用 `maze_step()` 展开一层并返回新增节点及统计。Canvas 通过父节点编号还原路径，动画在相邻两层之间插值。这里的“同时”指同一轮推进所有活跃分支，计算采用确定性的分层遍历。

合并规则保留每个位置和持钥状态下的最早到达。出口再区分最后的进入方向。单步同价、没有等待收益且闸门只关不再开，使这种合并适合寻找各方向的最短路径。出口记录不代表所有可能的绕路走法。合并状态数统计被折叠的重复节点，覆盖率以实际访问过的不同格子数为准。不同规则可能改变合并条件。温室没有设置合并键，保留了每个开阀时刻的结果。

## 复现

在项目根目录执行以下命令。需要 MoonBit CLI 和 Node.js 24。最后一条命令会生成 `_build/maze-demo.html`（JS）与 `_build/maze-demo-wasm.html`（Wasm-GC）。双击任一文件即可离线运行。[两个版本的区别与复现方法](web-backends.md)。

```sh
moon test simulation examples/maze --target js --release
node scripts/build-web.mjs --release
node scripts/check-wasm.mjs
node scripts/export-maze.mjs
```

[独立对照](../scripts/check-maze.mjs)从通道方向位图重新搜索，检查最早到达、逐层次序、合并指向、回放、闸门边界和参数校验。18 个用例覆盖 72,273 个节点和 78 次路径回放。温室比较两种同分钟顺序下各 31 个开阀时刻。v0.5.0 在 JS、Wasm、Wasm-GC 上各有 152 项测试，Debug 和 Release 均已通过。Native 只做了全目标静态检查。

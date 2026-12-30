# 网页推演 · Wasm-GC 与 JavaScript

[一分钟验收](hackathon.md#一分钟验收)的网页单独加载由 MoonBit 编译的 `capsule.js`，与[命令行示例](../cmd/capsule/main.mbt)使用同一套推演。下文所述的 48 个双端接口仅用于班级沙盒、温室与迷宫。

迷宫、温室、班级沙盒共用 [MoonBit 桥接包](../web_bridge/moon.pkg)。页面负责交互和绘图，MoonBit 计算行动、事件和时间线。以同一张迷宫为例，切换后端应得到相同的岔路、合并位置与出口时间。

## 两个容易混淆的入口

- `maze_reset(size, seed, mode, deadline)` 先传尺寸，再传种子。示例 `maze_reset(1, 2130, 2, 0)` 生成大型限时地图，自动设定关闸分钟。返回值需要按 JSON 解析。详见[迷宫参数表](maze.md#参数顺序)。
- `smoke_jump_date(cur_y, cur_m, cur_d, cur_h, cur_min, target_y, target_m, target_d)` 先传当前的年月日时分，再传目标年月日。它只做日期试算，返回**纯文本**，无需 JSON 解析。成功格式为 `OK:YYYY-MM-DD HH:MM`，失败格式为 `ERR:<原因>`。例如输入 `(2026, 4, 1, 8, 0, 2026, 4, 3)` 返回 `OK:2026-04-03 08:00`。

## 运行与切换

在源码根目录用 MoonBit CLI 和 Node.js 24 运行以下命令。

```sh
node scripts/build-web.mjs --release
node scripts/serve-web.mjs
```

| 示例 | 自动选择 | 指定 Wasm-GC | 指定 JS | 确认当前后端 |
|---|---|---|---|---|
| 迷宫 | [开始](http://127.0.0.1:4173/maze.html) | [Wasm-GC](http://127.0.0.1:4173/maze.html?backend=wasm-gc) | [JS](http://127.0.0.1:4173/maze.html?backend=js) | 左上角标题下方 |
| 温室 | [开始](http://127.0.0.1:4173/lab.html) | [Wasm-GC](http://127.0.0.1:4173/lab.html?backend=wasm-gc) | [JS](http://127.0.0.1:4173/lab.html?backend=js) | 页脚 |
| 班级沙盒 | [开始](http://127.0.0.1:4173/) | [Wasm-GC](http://127.0.0.1:4173/?backend=wasm-gc) | [JS](http://127.0.0.1:4173/?backend=js) | 展开开发者视图 |

[加载器](../web/runtime.js)默认先尝试 Wasm-GC。建议使用新版 Chrome 或 Edge。网页入口使用 ES 模块和动态导入，不要求顶层 `await`。Wasm 版另外要求浏览器支持 Wasm-GC、JS 字符串内建函数和字符串常量导入。初始化失败时自动加载 JS，已启动的会话不会中途切换。指定后端时只加载所选版本。参数拼错时会在控制台警告并按自动模式启动。加载失败可点「重新加载」，明确指定的后端不可用时还可试另一版。自动模式已尝试两版时仅提供重试。可通过 `document.documentElement.dataset.backend` 确认实际选择。切换页面前保存需要保留的进度。

要离线运行，构建后执行 `node scripts/export-maze.mjs`。直接打开 `_build/maze-demo-wasm.html` 或 `_build/maze-demo.html`（JS）。两份文件各自只内嵌一个后端，均可从迷宫的玩法说明进入温室。Wasm-GC 离线版不兼容时直接打开 JS 文件。

## 为什么需要一层适配

- [构建脚本](../scripts/build-web.mjs)按包名和目标读取本次编译的产物路径，在单独项目和 `moon.work` 中都将两份文件放入 `web/gen/`。线上托管应配置 `.wasm` 的 MIME 类型为 `application/wasm`，以便流式编译。其他类型会先读取字节再编译。
- [接口清单](../web/bridge-contract.js)同时约束 JS 和 Wasm-GC。加载时检查全部 48 个导出名称、函数类型和参数个数，包括 18 个零参数函数。测试时用 MoonBit 生成的接口文件核对各参数类型。
- [Wasm-GC 适配器](../web/wasm-bridge.js)在 WebAssembly 转换参数之前检查整数、字符串与布尔值。例如小数种子应拒绝，避免截断后重置已暂停的迷宫。JS 字符串直接通过内建函数传递，保留 UTF-16 码元。请通过适配器调用接口。需要多个独立会话时，可先用 `const module = await compileWasmBridge(bytes)` 编译一次，再多次调用 `await createWasmBridge(module)`。每个实例单独持有会话状态。
- [双端测试](../scripts/check-wasm.mjs)直接实例化 Wasm 模块，逐次对照 JS 结果。测试会交换两个后端导出的时间胶囊和班级沙盒存档，再读入、继续操作，并检查中文、表情、组合字符和秒余量。另有独立迷宫搜索和温室规则对照，避免两个后端同时算错却通过。

## 体积与性能

在 Windows x64、Node.js 24.16.0、moonc 1.0.0-rc3+59b6157b9 上运行 Release 构建。下表来自[本机原始记录](evidence/web-backends.log)。

| 指标 | JS | Wasm-GC 含适配器 |
|---|---:|---:|
| 后端与接口清单原始字节 | 2,288,615 | 395,454 |
| 各文件分别 gzip -9 后合计字节 | 194,723 | 151,830 |
| 本地初始化 | 26.34 ms | 21.08 ms |
| 101 × 61 钥匙迷宫完整推演 | 49.00 ms | 25.72 ms |
| 温室 100 组求解与枚举 | 31.75 ms | 14.52 ms |
| 50,000 次短日期跳转 | 8.70 ms | 10.21 ms |

两列均计入 1,914 字节的接口清单，均省略共用的页面加载器、绘图和样式。Wasm 模块 388,534 字节，适配器 5,006 字节。gzip 后合计缩小约 22%。在线传输量还取决于服务器压缩与缓存。

连续运行[测量脚本](../scripts/bench-web.mjs)三次，表内列出三次中位数的中位数。每次初始化用 5 个新进程，计入文件读取、加载、接口检查与实例化，排除进程启动。各工作负载交替执行两种后端，预热 2 轮后测 7 轮。核对结果在计时外完成。

- 迷宫固定种子 2130，完整展开 14,247 个节点。温室交替使用两种同分钟顺序。两者计入 JSON 解析，均未计入网络和页面绘制耗时。
- 短调用只做日期跳转并取字符串。三轮中两轮 JS 更快。单次工作很小时，跨后端传参和返回字符串的成本可能超过计算收益，选择后端前应实测自己的工作负载。

```sh
node scripts/build-web.mjs --release
node scripts/check-wasm.mjs
node scripts/bench-web.mjs
node scripts/export-maze.mjs
```

## 浏览器回归

上面四步只需 MoonBit 和 Node.js。以下可选检查将 Playwright 安装到临时构建目录。CI 在 Ubuntu 上使用 Chrome，Windows 本地默认使用 Edge。每次测试都使用新的浏览器上下文，不读取个人浏览器资料。

```sh
npm install --prefix _build/browser-tool --no-save --no-package-lock --ignore-scripts playwright-core@1.58.2
node scripts/check-browser.mjs
```

若使用现有 Chrome，可设置环境变量 `PLAYWRIGHT_CHANNEL=chrome`。在没有浏览器的 Linux 环境中可先运行 `node _build/browser-tool/node_modules/playwright-core/cli.js install --with-deps --only-shell chromium`，再使用默认的 Chromium 测试。

[浏览器检查](../scripts/check-browser.mjs)对三个网页分别测试指定 JS、指定 Wasm-GC、自动选择、阻断 Wasm 后自动回退与指定 Wasm 后明确报错。还会模拟构建版本错配、文件损坏、响应类型异常、后端拼写错误和双端同时失败，并实际点击重载或切换。另在断网状态下打开两份单文件并切换至温室。迷宫核对第 118 和 144 分钟的不同结果，温室核对 31 个时刻中存活数由 25 变为 26，沙盒在四种视口下检查消息数与日期按钮，并在同源的 JS 和 Wasm-GC 页面之间交替写入、读取两个存档槽位。

[返回首页](../README.md) · [更完整的复现命令](VERIFICATION.md#一键本地复现命令)

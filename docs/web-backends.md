# 网页推演 · Wasm-GC 与 JavaScript

迷宫、温室、班级沙盒共用 [MoonBit 桥接包](../web_bridge/moon.pkg)。页面负责交互和绘图，MoonBit 计算行动、事件和时间线。以同一张迷宫为例，切换后端应得到相同的岔路、合并位置与出口时间。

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

[加载器](../web/runtime.js)默认先尝试 Wasm-GC。浏览器需要支持 Wasm-GC、JS 字符串内建函数和字符串常量导入。初始化失败时自动加载 JS，已启动的会话不会中途切换。指定后端时只加载所选版本，Wasm-GC 无法启动时页面显示转到 JS 的链接。可通过 `document.documentElement.dataset.backend` 确认实际选择。切换页面前保存需要保留的进度。

要离线运行，构建后执行 `node scripts/export-maze.mjs`。直接打开 `_build/maze-demo-wasm.html` 或 `_build/maze-demo.html`（JS）。两份文件各自只内嵌一个后端，均可从迷宫的玩法说明进入温室。Wasm-GC 离线版不兼容时直接打开 JS 文件。

## 为什么需要一层适配

- [构建脚本](../scripts/build-web.mjs)按包名和目标读取本次编译的产物路径，在单独项目和 `moon.work` 中都将两份文件放入 `web/gen/`。线上托管应配置 `.wasm` 的 MIME 类型为 `application/wasm`，以便流式编译。其他类型会先读取字节再编译。
- [Wasm-GC 适配器](../web/wasm-bridge.js)在 WebAssembly 转换参数之前检查整数、字符串与布尔值。例如小数种子应拒绝，避免截断后重置已暂停的迷宫。JS 字符串直接通过内建函数传递，保留 UTF-16 码元。请通过适配器调用接口。
- [双端测试](../scripts/check-wasm.mjs)直接实例化 Wasm 模块，逐次对照 JS 结果。测试会交换两个后端导出的时间胶囊和班级沙盒存档，再读入、继续操作，并检查中文、表情、组合字符和秒余量。另有独立迷宫搜索和温室规则对照，避免两个后端同时算错却通过。

## 体积与性能

在 Windows x64、Node.js 24.16.0、moonc 1.0.0-rc3+59b6157b9 上运行 Release 构建。下表来自[本机原始记录](evidence/web-backends.log)。

| 指标 | JS | Wasm-GC 含适配器 |
|---|---:|---:|
| 后端原始字节 | 2,286,701 | 393,216 |
| 各文件分别 gzip -9 后合计字节 | 193,920 | 150,856 |
| 本地初始化 | 74.72 ms | 55.59 ms |
| 101 × 61 钥匙迷宫完整推演 | 49.04 ms | 25.55 ms |
| 温室 100 组求解与枚举 | 30.33 ms | 14.13 ms |

体积只算每个后端独有的代码，共用的加载器、界面与样式均不计入。Wasm 模块 388,534 字节，适配器 4,682 字节。gzip 合计缩小约 22%。在线浏览器实际传输量取决于服务器压缩与缓存。

[测量脚本](../scripts/bench-web.mjs)分别启动 5 个新进程测加载中位数，包含本地读取、模块加载和初始化，排除进程启动。两组推演使用预热后的同一批实例，交替运行，预热 2 轮后取 7 轮中位数。计时包含 JSON 解析，核对结果在计时外完成。迷宫种子为 2130，完整展开 14,247 个节点。温室交替使用两种同分钟顺序。这里没有测网络或浏览器绘制耗时。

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

[浏览器检查](../scripts/check-browser.mjs)对三个网页分别测试指定 JS、指定 Wasm-GC、自动选择、阻断 Wasm 后自动回退与指定 Wasm 后明确报错。另在断网状态下打开两份单文件并切换至温室。迷宫核对第 118 和 144 分钟的不同结果，温室核对 31 个时刻中存活数由 25 变为 26，沙盒核对推进十分钟后的时钟。

[返回首页](../README.md) · [更完整的复现命令](VERIFICATION.md#一键本地复现命令)

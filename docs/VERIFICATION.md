# 工程验证闭环、多轮 AI 红队防错实录与性能基准（Verification & Benchmarks）

本文档完整记录 `linbei566/timeline_engine` 的自动化验证 Harness、真实执行的多轮独立 AI 红队审计与防回归实录，以及可一键复现的跨维度性能基准数据。

---

## 1. 可重复自动化验证闭环（Verification Harness）

每次代码改动均须通过同一套可重复验证流水线（本地与 GitHub Actions 完全一致）：

```mermaid
flowchart TD
  A["1. 静态门禁<br/>moon check --deny-warn"] --> B["2. 格式化与接口纯净度<br/>moon fmt & moon info<br/>git status --porcelain --untracked-files=all"]
  B --> C["3. 全后端单元测试（47/47）<br/>Native / JS / Wasm / Wasm-GC<br/>Debug & Release 双配置"]
  C --> D["4. CLI 端到端冒烟<br/>moon run cmd/main --target js"]
  D --> E["5. Web 桥接与存储对抗探针（20/20）<br/>build-web.mjs (--debug & --release)<br/>check-bridge.mjs 双模式实跑"]
  E --> F["6. 发包清单校验 & 性能基准<br/>moon package --list<br/>node scripts/bench.mjs"]
```

### 一键本地复现命令

```bash
moon check --deny-warn
moon fmt && moon info
moon test --target all
moon test --target all --release
moon run cmd/main --target js
node scripts/build-web.mjs --debug && node scripts/check-bridge.mjs
node scripts/build-web.mjs --release && node scripts/check-bridge.mjs
node scripts/bench.mjs
moon package --list
```

### 远端 CI 实测记录

- 工作流配置：[`.github/workflows/stable_check.yml`](../.github/workflows/stable_check.yml)
- 必需门禁平台：`ubuntu-latest` + `windows-latest`（每次 push/PR 自动覆盖 `native`、`js`、`wasm`、`wasm-gc` 的 debug/release 测试、未跟踪 `.mbti` 漂移检查、CLI 以及 debug/release 双模式 20 项桥接探针）。
- 最新全绿运行记录：[GitHub Actions Run #51638170295](https://github.com/linbei566/timeline_engine/actions/runs/51638170295)（提交 `449e06d`：`ubuntu-latest` 48s 通过，`windows-latest` 1m32s 通过）。
- **明确未自动化项**：`macos-latest` 因免费 runner 队列频繁超时被设为 `workflow_dispatch` 手动触发，未随每次 push 自动执行；`mooncakes.io` 实际远端上传发布待正式发布阶段完成。

---

## 2. 多轮独立 AI 红队审计与实际防错效果

本项目没有停留在“AI 生成即提交”，而是建立了 **“开发 → 外部独立 AI 克隆只读副本红队攻击 → 可执行复现探针 → 根治修复 → 固化为永久回归门禁”** 的闭环，累计经历 **4 轮独立只读红队审计**（跨不同模型/审查视角），共发现并永久封堵 **25+ 真实缺陷**：

| 轮次 | 审计来源与目标基线 | 发现的典型真实缺陷（摘录） | 根治提交 | 固化后的永久防回归检查 |
|---|---|---|---|---|
| **第 1 轮** | 独立只读复核（基线 `4a737c6`，新增 13 项边界攻击用例，初始 12 项击穿） | 1. `ActionsFirst` 同分钟先事件后零耗时动作，读档后重排成先动作后事件<br>2. 动态产生的过去事件在读档时倒灌触发<br>3. `13:50` 封存/打赌跨越 `14:00` 公开，公开后被回锁或悬空未结算<br>4. 1 次穿越档在无限宿主读入后静默变无限<br>5. 绕过构造函数传 `{2020,2,30}`、小卖部进货 `65536*65536` 溢出免费进货、控制字符破坏 JSON | `63c53d0`<br>`40b5131`<br>`0e9ac38`<br>`3d0cbb6` | `engine_test.mbt` + `time_capsule_test.mbt` + `shop_ledger_test.mbt` + `check-bridge.mjs` Probe #1–#5、#8（最终复核 **13/13 全部闭环**） |
| **第 2 轮** | 四子代理只读安全审计（基线 `0e160dd`，确认 8 个 P1 + 14 个 P2） | 1. 伪造存档 `after_minute_events=false` 绕过 `14:00` 公开截止<br>2. 存档偷改 `action_completion` 策略并丢弃宿主 `death_at` / `max_date`<br>3. 1 次额度宿主读无限 A 档被撤销成无限<br>4. `ApplyAtStart` 合法回跳动作中段后再行动，自己 `load()` 拒载<br>5. `prepare_action` 在活 `self.world` 上预检，被拒动作污染后续门控<br>6. 商店高定价 `1e9` 营收 `Int32` 回绕变负余额仍“经营健康”<br>7. `advance_seconds` / `SleepDays` / `WaitHours` / `next_seq` 32 位溢出<br>8. Windows `serve-web.mjs` `GET /..\web_bridge\moon.pkg` 目录穿越<br>9. 攻略 `::` 文本拼接碰撞、坏攻略卡死 UI、CI 漏检未跟踪 `.mbti` | `adf4c2e`<br>`ea0e9e3`<br>`b27a3d5`<br>`163827a` | 单元测试扩至 41 条 + `check-bridge.mjs` 扩至 11 项（debug & release 双验）+ CI `git status --porcelain --untracked-files=all` |
| **第 3 轮** | 二次只读对抗复验（基线 `163827a`，确认 3 个 P1 + 8 个 P2） | 1. `max_jumps_ref` 用 `0` 同时表示“无限”和 `Some(0)`，两步导入击穿 `host=1`<br>2. `localStorage` 升级 v2 无 v1 迁移，旧 A/B 档与攻略失联<br>3. `ApplyAtStart` 读档未检 `completed_at.date() <= rules.max_date`<br>4. MoonBit JS `Int32.to_int()` 编译成 `v+0`，`tc_reset(1.5)` 与 `tc_sleep_days(1.5)` 漏检、`advance(1.5)` 抛 `BigInt` 异常<br>5. `memories` 注入真实 `U+DC00` 码元致导出 Panic；记忆去重 O(n²) 在 16k 条时耗时 2.54s<br>6. 攻略 64 层深度静默截断、`host_config` 可选默认、收窄规则未升 `rules_version` | `16e18e0`<br>`c0abb5b`<br>`09fd53e` | 单元测试扩至 44 条 + `guard_js.mbt` 真运行时类型守卫 + `guide_store.js` + `check-bridge.mjs` 扩至 17 项（11/11 全部闭环） |
| **第 4 轮** | 三次只读复验（基线 `09fd53e`，0 P0 / 0 P1，捕获最后 3 个收尾 P2） | 1. v1 攻略迁移把 `label` 当 `stepKey`，与新 `action_key` 不一致导致重复分支；超 10,000 节点静默删旧备份<br>2. `WriteAnswer` 与导出未执行 2MB/4096 上限，live 可写出自己读不回的存档<br>3. 每次刷新新建随机 tab 日志 key 且不回收导致 `localStorage` 增长 | `449e06d` | 单元测试扩至 **45/45** + `check-bridge.mjs` 扩至 **20/20**（Probe #18–#20 全覆盖） |
| **第 5 轮** | 外部独立消费者工程 + 16 策略全组合 960 步模糊测试与极限历法边界探针 | 1. `9999-12-31 23:59` 动作动态生成同分钟事件时，旧 `GameTime` 水位触顶钳位导致 `view()` / `load()` 倒灌触发<br>2. `save_codec` 显式 `Int32` 边界保护与前端重置占位符/`btnDevWrongVer` 导出空值防御 | 最新提交 | 内部水位升级为无钳位 `Int64` epoch 分钟，单元测试扩至 **47/47**（含 16 策略随机一致模糊测试与 `9999-12-31 23:59` 回归） |

**闭环实效总结**：每一类被 AI 红队揭露的真实缺陷，都没有停留在“口头修复”，而是全部转化为自动化单元测试或 `check-bridge.mjs` 探针进入 CI 门禁，确保后续任何改动都不会让已修漏洞复发。

---

## 3. 可复现性能基准与体积数据

### 测试环境

- **CPU**：Intel Core i7-14700HX（Windows 11 x64）
- **MoonBit 工具链**：`moon 0.1.20261218` / `moonc v1.0.0-rc3+59b6157b9`
- **Node.js**：`v24.16.0`
- **复现命令**：`node scripts/build-web.mjs --release && node scripts/bench.mjs`

### 3.1 多后端发布产物体积（零外部依赖）

| 构建目标 | 产物路径 | Release 体积 | 说明 |
|---|---|---:|---|
| `wasm-gc --release` | `_build/wasm-gc/release/build/cmd/main/main.wasm` | **25.4 KiB** (`25,373 B`) | 完整引擎 + 时间胶囊 CLI |
| `wasm --release` | `_build/wasm/release/build/cmd/main/main.wasm` | **38.3 KiB** (`38,316 B`) | 线性内存 Wasm 完整引擎 + CLI |
| `js --release` | `_build/js/release/build/cmd/main/main.js` | **140.0 KiB** (`143,331 B`) | JS CLI 完整演示 |
| `js --release` (ESM Bridge) | `web/gen/web_bridge.js` | **586.7 KiB** (`600,781 B`) | 含完整 JSON 存档编解码、版本迁移器与 Web 桥接导出 |

### 3.2 核心延迟与吞吐实测（JS Release 包）

| 基准项 | 测试规模 | 实测结果 | 工程解读 |
|---|---|---|---|
| **公历 O(1) 跳跃与日期校验** | 50,000 次跨年跳跃 | **36.1 ms**（**1,383,363 ops/s**，**0.72 µs/op**） | 跨 14 年与跨 1 天同为常数时间 |
| **完整 14 年双时间线因果闭环** | 200 轮 × 16 步引擎操作（含 2 次回溯、2 次跳 2026 年公开与观测） | **p50 = 1.698 ms**，mean = 1.912 ms，p95 = 3.384 ms | 完整跑完两条 14 年分支耗时不到 60fps 单帧（16.6 ms）的 1/9 |
| **动作历史规模扩展（全量重放）** | 10 步<br>50 步<br>200 步<br>500 步 | 单步均值 `0.249 ms`，校验读档 p50 `2.196 ms`（1.9 KiB）<br>单步均值 `0.906 ms`，校验读档 p50 `2.860 ms`（7.3 KiB）<br>单步均值 `4.391 ms`，校验读档 p50 `12.840 ms`（27.6 KiB）<br>单步均值 `18.900 ms`，校验读档 p50 `42.840 ms`（68.3 KiB） | 200 步以内单步 < 5 ms，流畅支撑叙事与短中期模拟；500 步起呈现预期 O(n²) 拐点，已纳入 v0.2 Checkpoint 增量快照路线 |
| **O(n) 记忆去重与存档解码** | 100 条（4.5 KiB）<br>500 条（21.7 KiB）<br>2,000 条（87.2 KiB）<br>4,000 条（175.0 KiB） | p50 = **0.865 ms**（p95 = 2.936 ms）<br>p50 = **3.513 ms**（p95 = 6.145 ms）<br>p50 = **14.741 ms**（p95 = 18.677 ms）<br>p50 = **24.081 ms**（p95 = 33.032 ms） | 严格线性扩展（~6 µs/条）；对比 `c0abb5b` 修复前 O(n²) 线性扫描（16k 条约 2.54s）彻底消除主线程卡顿 |
| **Layer 3 攻略迭代写入与超限守护** | 200 层深路径写入<br>10,001 节点旧档超限保护检测 | **5.169 ms**（201 节点无截断）<br>**53.976 ms**（O(1) 计数，安全保护旧档不删除） | 无递归爆栈与深度 64 截断，万级异常数据也能瞬间安全拒收 |
| **全套 20 项桥接与存储探针** | `node scripts/check-bridge.mjs`（含 2,000 记忆与 10,001 节点用例） | **~496 ms** 全部 20/20 PASS | 适合高频本地开发与每次 CI 双模式执行 |

# 工程验证闭环、多轮 AI 红队防错实录与性能基准（Verification & Benchmarks）

本文档完整记录 `linbei566/timeline_engine` 的自动化验证 Harness、真实执行的多轮独立 AI 红队审计与防回归实录，以及可一键复现的跨维度性能基准数据。

---

## 1. 可重复自动化验证闭环（Verification Harness）

每次代码改动均须通过同一套可重复验证流水线（本地与 GitHub Actions 完全一致）：

```mermaid
flowchart TD
  A["1. 静态门禁<br/>moon check --deny-warn"] --> B["2. 格式化与接口纯净度<br/>moon fmt & moon info<br/>git status --porcelain --untracked-files=all"]
  B --> C["3. 全后端单元测试（50/50）<br/>Native / JS / Wasm / Wasm-GC<br/>Debug & Release 双配置"]
  C --> D["4. CLI 端到端冒烟<br/>moon run cmd/main --target js"]
  D --> E["5. Web 桥接与存储对抗探针（27/27）<br/>build-web.mjs (--debug & --release)<br/>check-bridge.mjs 双模式实跑"]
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
- 必需门禁平台：`ubuntu-latest` + `windows-latest`（每次 push/PR 自动覆盖 `native`、`js`、`wasm`、`wasm-gc` 的 debug/release 测试、未跟踪 `.mbti` 漂移检查、CLI 以及 debug/release 双模式 27 项桥接探针）。
- 最新全绿运行记录：见本仓库 [GitHub Actions 工作流页](https://github.com/linbei566/timeline_engine/actions/workflows/stable_check.yml)（本轮发布前收尾提交推送后自动全量复跑）。
- **明确未自动化项**：`macos-latest` 因免费 runner 队列频繁超时被设为 `workflow_dispatch` 手动触发，未随每次 push 自动执行；`mooncakes.io` 实际远端上传发布待正式发布阶段完成。

---

## 2. 多轮独立 AI 红队审计与实际防错效果

本项目没有停留在“AI 生成即提交”，而是建立了 **“开发 → 外部独立 AI 克隆只读副本红队攻击 → 可执行复现探针 → 根治修复 → 固化为永久回归门禁”** 的闭环，累计经历 **6 轮独立只读红队审计 / 三方联合审计**（跨不同模型与黑盒/白盒视角），共发现并永久封堵 **30+ 真实缺陷**：

| 轮次 | 审计来源与目标基线 | 发现的典型真实缺陷（摘录） | 根治提交 | 固化后的永久防回归检查 |
|---|---|---|---|---|
| **第 1 轮** | 独立只读复核（基线 `4a737c6`，新增 13 项边界攻击用例，初始 12 项击穿） | 1. `ActionsFirst` 同分钟先事件后零耗时动作，读档后重排成先动作后事件<br>2. 动态产生的过去事件在读档时倒灌触发<br>3. `13:50` 封存/打赌跨越 `14:00` 公开，公开后被回锁或悬空未结算<br>4. 1 次穿越档在无限宿主读入后静默变无限<br>5. 绕过构造函数传 `{2020,2,30}`、小卖部进货 `65536*65536` 溢出免费进货、控制字符破坏 JSON | `63c53d0`<br>`40b5131`<br>`0e9ac38`<br>`3d0cbb6` | `engine_test.mbt` + `time_capsule_test.mbt` + `shop_ledger_test.mbt` + `check-bridge.mjs` Probe #1–#5、#8（最终复核 **13/13 全部闭环**） |
| **第 2 轮** | 四子代理只读安全审计（基线 `0e160dd`，确认 8 个 P1 + 14 个 P2） | 1. 伪造存档 `after_minute_events=false` 绕过 `14:00` 公开截止<br>2. 存档偷改 `action_completion` 策略并丢弃宿主 `death_at` / `max_date`<br>3. 1 次额度宿主读无限 A 档被撤销成无限<br>4. `ApplyAtStart` 合法回跳动作中段后再行动，自己 `load()` 拒载<br>5. `prepare_action` 在活 `self.world` 上预检，被拒动作污染后续门控<br>6. 商店高定价 `1e9` 营收 `Int32` 回绕变负余额仍“经营健康”<br>7. `advance_seconds` / `SleepDays` / `WaitHours` / `next_seq` 32 位溢出<br>8. Windows `serve-web.mjs` `GET /..\web_bridge\moon.pkg` 目录穿越<br>9. 攻略 `::` 文本拼接碰撞、坏攻略卡死 UI、CI 漏检未跟踪 `.mbti` | `adf4c2e`<br>`ea0e9e3`<br>`b27a3d5`<br>`163827a` | 单元测试扩至 41 条 + `check-bridge.mjs` 扩至 11 项（debug & release 双验）+ CI `git status --porcelain --untracked-files=all` |
| **第 3 轮** | 二次只读对抗复验（基线 `163827a`，确认 3 个 P1 + 8 个 P2） | 1. `max_jumps_ref` 用 `0` 同时表示“无限”和 `Some(0)`，两步导入击穿 `host=1`<br>2. `localStorage` 升级 v2 无 v1 迁移，旧 A/B 档与攻略失联<br>3. `ApplyAtStart` 读档未检 `completed_at.date() <= rules.max_date`<br>4. MoonBit JS `Int32.to_int()` 编译成 `v+0`，`tc_reset(1.5)` 与 `tc_sleep_days(1.5)` 漏检、`advance(1.5)` 抛 `BigInt` 异常<br>5. `memories` 注入真实 `U+DC00` 码元致导出 Panic；记忆去重 O(n²) 在 16k 条时耗时 2.54s<br>6. 攻略 64 层深度静默截断、`host_config` 可选默认、收窄规则未升 `rules_version` | `16e18e0`<br>`c0abb5b`<br>`09fd53e` | 单元测试扩至 44 条 + `guard_js.mbt` 真运行时类型守卫 + `guide_store.js` + `check-bridge.mjs` 扩至 17 项（11/11 全部闭环） |
| **第 4 轮** | 三次只读复验（基线 `09fd53e`，0 P0 / 0 P1，捕获最后 3 个收尾 P2） | 1. v1 攻略迁移把 `label` 当 `stepKey`，与新 `action_key` 不一致导致重复分支；超 10,000 节点静默删旧备份<br>2. `WriteAnswer` 与导出未执行 2MB/4096 上限，live 可写出自己读不回的存档<br>3. 每次刷新新建随机 tab 日志 key 且不回收导致 `localStorage` 增长 | `449e06d` | 单元测试扩至 **45/45** + `check-bridge.mjs` 扩至 **20/20**（Probe #18–#20 全覆盖） |
| **第 5 轮** | 外部独立消费者工程 + 16 策略全组合 960 步模糊测试与极限历法边界探针 | 1. `9999-12-31 23:59` 动作动态生成同分钟事件时，旧 `GameTime` 水位触顶钳位导致 `view()` / `load()` 倒灌触发<br>2. `save_codec` 显式 `Int32` 边界保护与前端重置占位符/`btnDevWrongVer` 导出空值防御 | `7a7ccb9` | 内部水位升级为无钳位 `Int64` epoch 分钟，单元测试扩至 **47/47**（含 16 策略随机一致模糊测试与 `9999-12-31 23:59` 回归） |
| **第 6 轮（发布前三方联合审计 + 终审）** | 独立黑盒 10,240 组随机差分测试（532,466 次操作）+ 白盒深度审计 + 独立外部终审 | 1. 同分钟密集事件 `O(E³)` 线性查重导致 `E=1000` 耗时 `6,458 ms`<br>2. **P1**：导入合法 4096 记忆或近 2MB 存档后，单次合法 `act`/`observe` 可永久打崩 `tc_export_save()`<br>3. **P1**：多标签页攻略在锁外提前删除 `tabKey` 及复制标签页共享 `sessionStorage` 撞车同一 `tabId`<br>4. `load()` 漏验规范化 `committed_payload`、缺少 `try_start`、`bridge` 多余一次 `view()` 重放、`guide_store` 宽分支 `O(K²)` 与 `truncated` 标记被覆盖、空胶囊哨兵碰撞 | `cf10a5c`<br>`e1028c5`<br>`88683b1`<br>最新提交 | 单元测试扩至 **50/50** + `check-bridge.mjs` 扩至 **27/27**（含 4096 记忆 / 近 2MB 回滚、多标签交错竞态、共享 `sessionStorage` 复制页提前关闭、宽分支 2500 节点）；核心库 `0.1.0` 冻结并通过 **10,240 组（532,466 次操作）差分测试 0 失败**，`E=1000` 降至 **107 ms（60× 提速）** |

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
| `wasm-gc --release` | `_build/wasm-gc/release/build/cmd/main/main.wasm` | **26.2 KiB** (`26,853 B`) | 完整引擎 + 时间胶囊 CLI |
| `wasm --release` | `_build/wasm/release/build/cmd/main/main.wasm` | **38.2 KiB** (`39,084 B`) | 线性内存 Wasm 完整引擎 + CLI |
| `js --release` | `_build/js/release/build/cmd/main/main.js` | **146.4 KiB** (`149,870 B`) | JS CLI 完整演示 |
| `js --release` (ESM Bridge) | `web/gen/web_bridge.js` | **598.6 KiB** (`612,962 B`) | 含完整 JSON 存档编解码、事务容量保护、版本迁移器与 Web 桥接导出 |

### 3.2 核心延迟、密集事件优化前后对比与随机差分压测（JS Release）

| 基准项 | 测试规模 | 实测结果 | 工程解读 |
|---|---|---|---|
| **公历 O(1) 跳跃与日期校验** | 50,000 次跨年跳跃 | **28.0 ms**（**1,787,265 ops/s**，**0.56 µs/op**） | 跨 14 年与跨 1 天同为常数时间 |
| **完整 14 年双时间线因果闭环** | 200 轮 × 16 步引擎操作（含 2 次回溯、2 次跳 2026 年公开与观测） | **p50 = 1.804 ms**，mean = 1.863 ms，p95 = 2.676 ms | 完整跑完两条 14 年分支耗时不到 60fps 单帧（16.6 ms）的 1/9 |
| **同分钟密集定时事件（优化前后对比）** | `E = 100`<br>`E = 500`<br>`E = 1,000` | `advance`：`42 ms` → **8 ms**（5.2×）｜`view`：`34 ms` → **4 ms**（8.5×）<br>`advance`：`798 ms` → **28 ms**（28.5×）｜`view`：`801 ms` → **23 ms**（34.8×）<br>`advance`：`6,458 ms` → **107 ms**（**60.4×**）｜`view`：`6,437 ms` → **102 ms**（**63.1×**） | 消灭 `contains_string` 的 `O(E³)` 查重，改用 `Map[String, Bool]` + 原地 shadow 缓冲 |
| **动作历史规模扩展（桥接全量重放）** | 10 步<br>50 步<br>200 步<br>500 步 | 单步均值 `0.269 ms`，校验读档 p50 `1.529 ms`（1.9 KiB）<br>单步均值 `0.676 ms`，校验读档 p50 `3.182 ms`（7.3 KiB）<br>单步均值 `3.554 ms`，校验读档 p50 `13.408 ms`（27.6 KiB）<br>单步均值 `14.396 ms`，校验读档 p50 `47.004 ms`（68.3 KiB） | 去掉桥接冗余 `view()` 后 500 步单步耗时从 `18.9 ms` 降至 `14.4 ms`；长历史增量快照已纳入 v0.2 路线 |
| **O(n) 记忆去重与存档解码** | 100 条（4.5 KiB）<br>500 条（21.7 KiB）<br>2,000 条（87.2 KiB）<br>4,000 条（175.0 KiB） | p50 = **1.153 ms**（p95 = 1.867 ms）<br>p50 = **3.735 ms**（p95 = 4.611 ms）<br>p50 = **12.569 ms**（p95 = 13.715 ms）<br>p50 = **25.915 ms**（p95 = 33.972 ms） | 严格线性扩展（~6.5 µs/条）；对比早期 O(n²) 扫描（16k 条 2.54s）彻底消除卡顿 |
| **Layer 3 攻略迭代写入与宽分支索引** | 200 层深路径写入<br>10,001 节点旧档超限保护<br>2,500 同级宽分支清洗+合并 | **9.135 ms**（201 节点无截断）<br>**78.046 ms**（安全保护旧档不删除）<br>**< 300 ms**（`check-bridge.mjs` Probe #26 门禁实测） | 无递归爆栈与深度 64 截断，宽分支由 `O(K²)` 降至 `O(K)` 且不泄漏内部索引 |
| **独立参考模型随机差分压测（提交 `88683b1`）** | 固定种子 `20261225`，**10,240 组**随机序列（**532,466 次**配对操作，覆盖全部 **16 种 `EnginePolicy`**） | **10,240 / 10,240 全部通过（0 失败）**（含 74,397 次合法动作、53,388 次推进、10,507 次穿越、21,478 次存档、4,050 次读档、10,718 次观测） | 验证确定性、存档等价、失败零污染、分段推进等价与跨策略因果一致性 |
| **全套 27 项桥接与存储探针** | `node scripts/check-bridge.mjs`（debug & release 双构建） | **27/27 PASS**（双模式全绿） | 覆盖 P1 容量对称回滚、P1 多标签交错与复制页竞态、v1 迁移、目录穿越与类型守卫 |

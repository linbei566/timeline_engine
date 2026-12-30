# 架构设计、核心攻关与边界取舍（Design & Trade-offs）

本文档面向评测者与二次开发者，说明 `linbei566/timeline_engine` 的 MoonBit 原生抽象设计、时间线因果一致性攻关思路、以及明确划定的工程边界。

---

## 1. 问题背景：为什么时间穿越与跨日模拟容易“写崩”？

在做时间穿越叙事游戏、跨多天生活模拟或经营复盘工具时，传统的“原地修改全局状态 + 定时器”架构往往会在中后期集中爆发四类顽疾：

1. **回溯残留污染**：回到过去修改前提后，未来已经触发的聊天、任务、状态旗标没有被彻底清空或按新前提重算，导致世界状态自相矛盾。
2. **线上执行与读档重放分叉**：同分钟内定时事件与玩家行动的先后顺序、或动作执行途中动态新增的事件，在 live 推进与 `load()` 重放时结果不一致。
3. **跨截止点动作覆盖已结算结局**：例如一个耗时 10 分钟的动作在 `13:50` 开始，跨越 `14:00` 结算事件，若只在起点校验前提，完成时会把已经结算的结果覆盖回旧状态。
4. **不同寿命的数据混在一起**：当前时间线的世界状态（应随回溯重算）、主角跨越回溯保留的记忆（应随存档走但不随回溯清空）、以及玩家跨存档亲历路线图（不应随读档丢失），一旦混在同一棵状态树里就会互相踩踏。

`timeline_engine` 采用 **零依赖纯函数规则驱动 + 确定性事件溯源重放（Deterministic Event-Sourced Replay）**，把这四类问题在引擎底层一次性解决。

---

## 2. 核心架构：零业务硬编码与三层数据隔离

### 2.1 泛型规则契约 `StoryRules[W, A, E, M, O]`

根包由 [calendar.mbt](../calendar.mbt) 与以下核心模块（[types.mbt](../types.mbt)、[static_events.mbt](../static_events.mbt)、[recurrence.mbt](../recurrence.mbt)、[replay.mbt](../replay.mbt)、[acceleration.mbt](../acceleration.mbt)、[engine.mbt](../engine.mbt)、[jump.mbt](../jump.mbt)、[save_load.mbt](../save_load.mbt)、[schedule.mbt](../schedule.mbt)、[recurrence_seek.mbt](../recurrence_seek.mbt)、[branch.mbt](../branch.mbt)、[planning.mbt](../planning.mbt)、[paged_array.mbt](../paged_array.mbt)）组成，**不包含任何具体游戏剧情或领域状态**。任何业务只需实现 5 个泛型类型参数与规则回调：

- `W`（World）：当前时间线世界状态（可由 `origin` 起点 + 有效行动列表完全确定性重建）
- `A`（Action）：玩家行动载荷（作为不可变值冻结进 `ActionRecord[A]`）
- `E`（Event）：定时事件载荷
- `M`（Memory）：主角跨回溯持久记忆
- `O`（Observation）：只读观测查询（如打开胶囊、读聊天、审计账本，绝不推进时间）

```mermaid
flowchart LR
  subgraph Core["Core Library (Zero Domain Hardcoding)"]
    Cal["calendar.mbt<br/>O(1) Gregorian Clock"]
    Eng["engine.mbt<br/>TimelineEngine & Replay"]
    Cal --> Eng
  end

  subgraph Rules["Pluggable StoryRules[W, A, E, M, O]"]
    S1["examples/class_sandbox<br/>2012 班级高自由度微沙盒"]
    S2["examples/time_capsule<br/>时间穿越叙事 + JSON 存档"]
    S3["examples/greenhouse<br/>跨日生活模拟"]
    S4["examples/shop_ledger<br/>经营现金流复盘"]
  end

  subgraph Hosts["Multi-Target Hosts"]
    CLI["cmd/main<br/>Native / JS / Wasm CLI"]
    Bridge["web_bridge + web/<br/>Wasm-GC / JS ESM + Layer 3 Guide"]
  end

  Core --> S1
  Core --> S2
  Core --> S3
  Core --> S4
  S2 --> CLI
  S1 --> Bridge
  S2 --> Bridge
```

**复用证明**：在提交 [`02dd97b`](https://github.com/linbei566/timeline_engine/commit/02dd97b) 接入温室浇水与小卖部账本两个全新领域时，核心源码 `engine.mbt` / `calendar.mbt` **零行修改**。

### 2.2 三层数据寿命严格分离

| 层级 | 含义 | 所在位置 | 回溯时 | 读档时 | 能否影响因果重算 |
|---|---|---|---|---|---|
| **Layer 1：当前世界** | 由 `origin` + `active_actions` 重放出的世界状态与已触发事件 | `TimelineEngine` 核心 | 按目标时刻截断并从起点重算 | 从存档行动完整校验重放 | 是（仅依赖自身与行动记录） |
| **Layer 2：角色记忆与穿越计次** | 主角亲历后记住的情报 `memories`、已用次数 `jumps_used` | `TimelineEngine` + `SaveData` | **保留不清空** | 随存档完整恢复 | **禁止**（`apply_action` 签名不接收 `memories`） |
| **Layer 3：跨档玩家攻略** | 宿主记录的亲历分支树（仅展示已走过路径） | 宿主层（如 `web/guide_store.js`） | **保留不清空** | **保留不被覆盖** | **禁止**（核心库完全不感知 Layer 3） |

---

## 3. 关键技术与取舍

### 3.1 O(1) 公历算法与 Checked 日历边界（`calendar.mbt`）

- 采用 Howard Hinnant 公历与 epoch days 双向 O(1) 换算算法，跳 14 年与跳 1 天算力完全等价（实测 **365 万次/秒**，`0.27 µs/op`），绝不逐分钟空跑循环。
- 严格校检公历闰年（2000/2024 闰年合法，2100/2026 非闰年 `02-29` 拒绝）及 `0001-01-01 .. 9999-12-31` 全范围。
- 针对旧版公开 `pub(all)` struct 字段可被绕过构造函数直接字面量构造（如 `{ year: 2020, month: 2, day: 30 }`）的问题，`v0.3.0` 将 `CalendarDate` 与 `GameTime` 升级为 MoonBit 只读 `pub struct`（允许外部直接读字段与模式匹配，但在编译期禁止外部手写非法字面量与修改），补齐 `GameTime::try_add_days` 与 O(1) `CalendarDate::weekday()` / `GameTime::weekday()`，并彻底移除 6 个旧未校验方法；包内入口与读档仍保留 `is_valid()` 纵深防御（见 `calendar_wbtest.mbt`）。
- 亚分钟时间推进采用 `Int64` 累计 `carry_seconds` 并统一进位，彻底避免大秒数输入触发 `Int32` 回绕误报 `NegativeDuration`。

### 3.2 单调事件水位与 `after_minute_events` 派生不变量（`engine.mbt`）

这是时间线引擎最隐蔽的因果一致难题之一：

- **问题 A（同分钟顺序漂移）**：在 `ActionsFirst` 策略下，若玩家先 `advance_minutes` 到 `10:10`（此时 `10:10` 的事件 A 已经触发），再在 `10:10` 执行一个 0 分钟动作 B，玩家真实经历是 `A -> B`；如果读档重放只按策略机械把动作排在事件前，就会变成 `B -> A`。
- **问题 B（动态过去事件倒灌）**：若动作在 `10:10` 改变了世界并导致 `scheduled_events(world)` 返回了一条 `10:05` 的新事件，重放若不维护单调推进水位（watermark），会导致 `10:05` 的过去事件凭空触发。
- **问题 C（存档伪造标志绕过截止点）**：如果 `load()` 盲信存档里保存的 `after_minute_events` 布尔值，恶意修改为 `false` 就能在 `AutoEventsFirst` 下把 `13:50 -> 14:00` 动作塞到 `14:00` 公开事件之前执行。

**根治方案**：
1. 引入严格单调递增的 **无钳位 `Int64` epoch 分钟水位**（彻底消除 `9999-12-31 23:59` 触顶钳位），并使用 `Map[String, Int32]` 记录已触发 ID 的位置以便查重与原地 shadow 缓冲消除密集事件 `O(E³)` 瓶颈（实测 `E=1000` 从 `6,458 ms` 降至 `107 ms`，提速 60×）；
2. 抽取统一的确定性派生函数 `expected_after_minute_events(policy, started_at, completed_at)`，live 写入与 `load()` 校验必须完全一致，彻底消灭伪造空间；
3. `load()` 校验 `StoryRules` 合法性（并对外提供 `TimelineEngine::try_start`）、在所有策略下统一校验 `completed_at.date() <= rules.max_date`，并借助 `A : Eq` 要求 `prepare_action` 返回的 `committed_payload == rec.payload`，阻止非规范载荷混入存档。

### 3.3 事务性试算、Shadow World 隔离与两阶段动作复验

```mermaid
sequenceDiagram
  participant Caller as 调用方
  participant Engine as TimelineEngine
  participant Shadow as Shadow World (隔离副本)

  Caller->>Engine: act(action) / jump_to_date(date)
  Engine->>Shadow: 从活前沿深拷贝、最近快照恢复或从 origin 重建干净副本（绝不触碰活 world）
  Shadow->>Shadow: 1. 起点 prepare_action 前置校验
  Shadow->>Shadow: 2. 推进至完成时刻并结算中途定时事件
  Shadow->>Shadow: 3. 完成时刻二次 prepare_action 复验（防止跨截止点覆盖）
  alt 任意阶段失败 / can_arrive 拒绝
    Shadow-->>Engine: 丢弃副本
    Engine-->>Caller: Err(...)（活 world / 行动 / 记忆 / 计次 0 改动）
  else 全部通过
    Engine->>Engine: 原子替换 self.world、current_time、active_actions
    Engine-->>Caller: Ok(StepReport)
  end
```

### 3.4 可信宿主锚定与三端对称的存档防线（`save_codec.mbt` & `web_bridge`）

- **绝不让不可信存档自选规则**：`load_capsule_preserving_save_config(raw, host_config~)` 将 `host_config` 设为**编译期必填参数**，策略 `policy`、`death_at`、`enable_evening_messages`、`max_date` 一律锚定宿主可信配置；穿越额度按宿主与存档**两者取更严格**执行，且在桥接层用 `Ref[Int32?]` 把 `Some(0)`（零次额度）与 `None`（无限额度）彻底分离，杜绝哨兵碰撞穿透。
- **规则收窄必升版本 + 显式迁移**：示例业务收窄输入上限时同步升 `rules_version` 到 `"0.2.0"`，直读 `"0.1.0"` 明确报 `SaveVersionMismatch`，另提供只读显式迁移器 `migrate_capsule_save_0_1_to_0_2`。
- **三端上限对称与事务容量保护**：`max_answer_chars = 200`、`max_saved_actions = 4096`、`max_saved_memories = 4096`、`max_save_json_chars = 2,000,000` 在 live 入口、`try_encode_save_json` 与 `decode_save_json`（含 `memories` 字段长度校验）三端一致执行；桥接层使用 O(1) `active_action_count()` / `memory_count()` 消除多余的 `view()` 重放，并在逼近任意上限时自动为活操作做事务回滚守护，确保**任何返回 `ok: true` 的调用都不会使 `tc_export_save()` 失效**。记忆去重使用碰撞无关的规范键 `Map[String, Bool]` 达到线性 O(n)。
- **UTF-16 完整防线**：校验 `WriteAnswer`、两类 `memories` 及元数据中的孤立代理项（如 `U+DC00`），编码层再叠加 `sanitize_utf16` 兜底，保证任何输入都不触发 JSON 序列化 Panic。

### 3.5 条件编译 JS FFI 边界守卫与前端持久化工程

- MoonBit 编译到 JS 时，外部 JS 调用者仍可能向 `Int32` / `String` 导出函数传入 `1.5`、`null`、`"3"`、`true`、`Infinity`、`NaN`（导致静默强转或 `BigInt` 抛 `RangeError`）。
- 本项目利用 `web_bridge/moon.pkg` 的 `targets` 条件编译：JS 后端链接 [guard_js.mbt](../web_bridge/guard_js.mbt) 执行真实 `typeof v === 'number' && Number.isInteger(v)` 守卫，Native / Wasm / Wasm-GC 后端链接零开销静态桩 [guard_nonjs.mbt](../web_bridge/guard_nonjs.mbt)。浏览器加载 Wasm-GC 时，[适配器](../web/wasm-bridge.js)在参数进入 WebAssembly 前检查类型，避免小数截断和布尔值被隐式转换。两个后端共用一套[接口对照测试](../scripts/check-wasm.mjs)。
- 前端 Layer 3 攻略抽离为纯 ESM 模块 [guide_store.js](../web/guide_store.js)：显式栈迭代遍历（取消深度 64 静默截断，支持万级节点保护与完整 `truncated` 状态回传）、不可枚举 `_childIndex` / `_legacyIndex` 哈希表消除宽分支 `O(K²)`、`Object.hasOwn` 阻断原型污染、`v1 -> v2` 规范 `stepKey` 原地升级与超限旧备份保护；在支持 `navigator.locks` 时严格于互斥锁内合并并回收分页日志（0 残留），在无锁环境下于竞态窗口内保留新鲜分页日志并按上限有界清理，做到多标签交错写入零丢分支。

### 3.6 可选活前沿（Incremental Frontier）+ 冻结双层 Checkpoint 与轻量读取（v0.2.0）

针对长流程叙事与跨多周模拟（500～10,000+ 步动作）中全量重放的 `O(n²)` 拐点，`v0.2.0` 引入**运行时可选、零破坏、不改存档格式**的增量加速层：

- **四份世界物理隔离（零污染铁律）**：`FrozenCheckpoint.world`（冻结永不写入）≠ `Frontier.world`（引擎独占）≠ 事务试算 `scratch`（失败直接丢弃）≠ `view()` / `world_snapshot()` / `observe()` 外部副本；通过 `AccelerationOptions::new(clone_world_deep, ...)` 显式由调用方提供深拷贝契约，未启用时自动走纯全量重放。
- **四元组前缀与时间身份校验**：每张冻结锚点绑定 `(prefix_len, last_action_seq, settled_through_min, watermark_min : Int64)`，严格只在完整操作提交后打点。回溯时必须 `can_arrive` 通过后才提交并清理失效快照（未提交事务绝不提前删缓存），且彻底杜绝 `ApplyAtStart` 长动作中段回溯误用未来快照。
- **双层淘汰 + 可选内存预算**：支持 `max_checkpoints` 近密远疏自动抽稀，以及可选 `estimate_world_size` + `memory_budget` 按估算体积淘汰。
- **复杂度拆分（前沿推进 vs 检查点落点 vs 全量读取）**：
  - 活前沿正常推进（非落点步或 `max_checkpoints = 0`）仅付出单次/常数倍世界深拷贝 `O(W)` 与本步新增事件开销，不复制历史行动 `N` 或已触发事件全集 `E`（`FiredTracker` 增量试算层按 `O(K)` 合并）。
  - 每隔 `I` 次行动（`checkpoint_interval`，默认 32）深拷贝一次世界 `O(W)`。每份检查点只多存一个 `fired_count`，前沿保存唯一一份有序事件 ID 和位置索引。事件历史及其检查点元数据合计 `O(E + C)`，另计冻结世界、估算与淘汰成本。
- **方向 E 轻量只读 API**：与完整 `view()`（固有输出成本 `O(W + N + E + M)`）明确区分——提供 `clock_status()` / `*_count()`（`O(1)`，零拷贝零重放）、`world_snapshot()`（加速态 `O(W)`，与 `N/E/M` 解耦）、`recent_actions(limit)`（`O(min(N, limit))`），以及带 `history_epoch` 修订号的 `actions_since(known_epoch, after_seq)`（`O(Δ)`，回溯失效时自动返回 `FullResync`）。

### 3.7 封装收紧、静态事件索引二路归并、周期辅助与 E2 免重复重放（v0.3.0）

针对高事件密度长篇游戏（数千固定日程叠加可取消动态事件）以及外部直接读写引擎内部字段绕过隔离的隐患，`v0.3.0` 落地四项架构升级并坚守 `SaveData format_version = 2` 不变：

- **编译期封装收紧（方向 A）**：`TimelineEngine` 转为完全不透明类型（外部零可见字段，彻底封堵绕过 `view()` 篡改内部容器的后门），补充只读 `memories_snapshot()`、`rules_meta()`、`static_event_count()`；`CalendarDate` / `GameTime` 转为只读 `pub struct`，移除 6 个旧未校验方法。
- **静态事件索引与三条因果铁律（方向 B，`static_events.mbt` + `replay.mbt`）**：
  - `start` / `try_start` / `load` 接收可选 `static_events` 参数，初始化时严格校验（拒绝非法时间、`at <= origin`、`at.date() > max_date` 及内部重复 ID），深拷贝脱离调用方数组并按 `(epoch_min, id)` 一次排序构建不可变 `StaticEventIndex[E]`（建表 `O(E log E)`，窗口定位 `O(log E + K)`）。
  - **铁律一（禁止分批预排）**：默认每执行完一条事件后立即重新调用 `rules.scheduled_events(world)` 并与静态索引当前最早未触发项按 `(epoch_min, id)` 二路归并，确保同分钟静态事件可以取消或催生动态事件。（注：同分钟平局比较 `a.id < b.id` 沿用 MoonBit 标准 `String::compare` 短字典序 shortlex——先比长度再比 UTF-16 码元，静态表排序与动态挑选 100% 一致并与 `v0.2.2` 行为完全兼容；若需纯字母序，建议同组事件使用定长前缀 ID。）
  - **铁律二（禁止静动态 ID 碰撞）**：`start` / `try_start` 初始化、`act()` 提交前以及事件窗口推进的任意时刻，只要动态源出现与静态索引同名 ID 即立即返回 `Err(EventIdConflict(_))` 并原子回滚，确保加速前沿与未加速重放 100% 等价且绝不泄漏未克隆私有引用。
  - **铁律三（游标不入档 & 空操作 ≠ 取消）**：静态索引游标仅作内存临时加速，绝不写入 `SaveData`；可被玩家阻止的事件继续由动态源驱动，被取消后绝不在 `fired_event_ids` 留幽灵记录。
- **独立纯周期生成模块（方向 C，`recurrence.mbt`）**：提供 `Daily`（复用 `EveryNDays(1)`）、相位锚定的 `EveryNDays(n)`、`Weekly(days)` 及无漂移 `Monthly(day, Skip | ClampToMonthEnd)`（1 月 31 日跨 2 月后 3 月精准回归 31 日），内置显式 `max_events` 预算上限防爆（超限报 `RecurrenceBudgetExceeded`，绝不静默截断）。
- **借封装收紧消除读档重复重放（方向 E2）**：`load()` 严格校验重放后的 `self.world` 由引擎独占且状态可信，`enable_acceleration()` 直接深拷贝接管该世界建立活前沿，彻底省去第二趟从 `origin` 开始的全量重放。

---

<a id="minute-jumps"></a>

### 3.8 同日回拨、预览与事件前缀复用

以[温室案例](../examples/greenhouse/greenhouse_test.mbt)为例，开阀耗时 5 分钟，正午先结算事件。11:55 开始会错过浇水，次日植物枯萎。调用 `preview_jump_to_time` 预览回到 11:54 会撤销哪次操作、哪些事件。实际回拨后，在 11:54 开阀，次日植物存活，角色同时保留两次观察结果。

| 接口 | 时间和状态语义 |
|---|---|
| `jump_to_date` / `preview_jump_to_date` | 保留当前时分，按原有 `same_day_jump` 决定同日为无操作或拒绝。 |
| `jump_to_time` / `preview_jump_to_time` | 由宿主显式传 `minute_jumps=true` 开启，否则返回 `ArrivalBlocked`。允许同日改变时分，目标早于起点时服从 `before_origin`。实际移动一次计费一次并清零秒余量，落点等于当前分钟则保留余量且不扣次数。 |
| 预览 | 与提交共用事务和 `can_arrive` 校验，返回的 `jump_consumed` 表示若提交是否扣次数。预览不会覆盖上次报告、修改缓存统计或推进历史版本。真正提交时重新试算。回调仍会执行，宿主应在提交成功后处理外部副作用。 |
| `max_time=Some(t)` | 可选的最后一天截止时刻，包含该分钟的第 0 秒。配置时要求落在 `max_date` 且不早于起点。读档、静态事件、按秒或分钟推进、行动完成、两类跳转都检查同一边界。跳转清零秒余量，等待和行动保留余量。省略上限则保持旧版整日语义。 |

**存档契约**　继续使用 v2 格式。宿主在 `start`、`try_start`、`load` 传入相同的时间选项，并在变更配置时更新 `rules_version`，跟静态日程一样。仅按日期跳转时，保留原有末日与锁时分回拨下界。允许精确跳转后，末日内也能回到一条 `ApplyAtStart` 行动的中途。序号缺口、时间重叠在同一处合并计一次，在不同处累加。若行动已经在最后一个可达分钟生效，后面就不可能再有被裁掉的行动。

**为什么能共享事件历史**　已提交行动的生效时刻单调不减。[跳转实现](../jump.mbt)用二分查找保留最后一个生效时刻不晚于目标的行动，同分钟的行动一起保留。被裁掉的所有行动都在目标之后才生效。对确定性规则，目标之前及当分钟已结算的事件必然与原事件流前缀一致。只有在行动前缀匹配且检查点的已结算时刻不晚于目标时才能使用它，避免提前看到耗时行动后半段的事件。

活前沿记录每个 ID 的零基序号。检查点重放只认位置小于 `fired_count` 的旧事件，新触发的 ID 临时写入独立增量表。默认每个事件后重新查询动态源。引擎逐条核对重放区间的 ID，成功提交时才截断历史并清理检查点。命中检查点后，保留 P 条、撤销 D 条，若索引与其他分支共享且长度变化，按保留前缀重建。独占索引时，若 P < D 则从保留前缀重建位置索引，否则原地删除后缀。独占时索引更新的期望成本为 `O(min(P, D))`，返回失效 ID 仍需 `O(D)`。后续分支可以在另一个时间重新触发同一个 ID。

**成本**　定位行动边界为 `O(log N)`，找检查点最坏扫描 `C` 个。其余成本来自世界克隆、检查点到目标的重放、被撤销的行动和事件，以及输出报告。未命中检查点时从起点重放。历史重建省去逐事件诊断日志分配，实时前进只报告本步新增事件。详见[两轮基准](rewind-benchmark.md)和[分支一致性验证](../minute_parity_test.mbt)。

### 3.9 惰性日程与独立分支

[调度与分支设计](scheduling.md)说明三路事件合并、动态日程版本键、惰性周期定位，以及如何比较两段具有相同序号的分支历史。可运行[温室实验室](../web/lab.html)或在命令行执行 `moon run cmd/bench_schedule --target js --release`。

### 3.10 推演和快照

[有界推演](planning.md)把选择顺序交给宿主。搜索路径和 `try_plan` 共用正常操作，保留同分钟顺序、跳转额度、秒数和记忆规则。对比事件时才从头生成摘要。普通场景按需采用[分页数组](paged-world.md)、[按工作量保存的检查点](adaptive-checkpoints.md)和[按事务范围建立的动态事件索引](dynamic-windows.md)。运行时的共享标记、调度游标和检查点都不写进存档。

## 4. 明确的设计边界与演进路线（不夸大承诺）

| 主题 | 当前明确契约 | 后续演进方向（Roadmap） |
|---|---|---|
| **存档安全边界与校验范围** | 纯客户端存档校验提供**结构检查、版本检查、规则一致性、确定性重放与部分历史可达性必要条件筛查**（如 `jumps_used == 0` 连续序号、不相交缺口/重叠下界、末日保留动作与多日 `ApplyAtStart` 锁时分 2 次回溯下界），**不宣称证明任意手工篡改存档的完整历史可达性**，亦不替代服务端反作弊 | 联网/竞技场景在服务端做权威计次、结算与签名票据 |
| **泛型载荷、深拷贝与 `memory_key` 契约** | `TimelineEngine` 内部全封闭；默认约定 `A`/`E`/`M` 为不可变值类型，含可变容器时必须通过可选 `clone_action`/`clone_event`/`clone_memory` 实现全边界深隔离，且 `clone_memory` 须保持 `Eq` 与 `memory_key` 输出一致；只读回调不得原地篡改 `W`。<br>启用可选 `memory_key`（`start`/`try_start`/`load`）时，调用方须保证键函数**确定、稳定、无副作用**且满足 `m1 == m2 => memory_key(m1) == memory_key(m2)`；良好键分布下单次去重期望 `O(1)`，桶内扫描最坏 `O(B)`（`B` 为桶长），全碰撞时累计插入退化至 `O(M²)`；未提供 `memory_key` 保持旧版线性查找；`load()` 须重新传入 `memory_key` 才能恢复索引加速 | 未来若语言层出现通用深拷 trait 可进一步简化接入 |
| **长历史、检查点与高事件密度复杂度** | 独占历史时，加速态活前沿非落点步推进与 `world_snapshot()` 为 `O(W)`（不随 `N`、`E` 增长），`clock_status()` 为 `O(1)`，`view()` 固有输出成本为 `O(W + N + E + M)`；每 `I` 步快照复制 `O(W)`，检查点各自仅存一个事件计数；固定日程接入 `static_events` 后窗口查找由 `O(E²)` 降至 `O(log E + K)`；`load()` 后开加速零二次重放（E2）；`history_epoch` 为会话内修订号（`start`/`load` 归零，宿主切换会话需重置游标） | 业务层超长聊天记录可配合分块数组降低 `O(W)` 深拷贝成本 |
| **事件调度表达力与终止性** | 固定事件用 `static_events`，周期事件用 `recurring_rules`，可取消事件用 `scheduled_events(world)`，三路逐事件合并并约定有限窗口内可达动态事件有限；同时支持可选 `max_events_per_minute` 可组合单分钟事件预算护栏（加速/非加速/`load()` 完全等价）防无限事件链；提供 `CalendarDate::weekday()` 与独立规则自检 `validate_rules_and_events` | [JSON 存档](save-json.md)由子包提供，分支持久化策略留给宿主 |
| **静态演示服务器** | [serve-web.mjs](../scripts/serve-web.mjs) 使用 `path.relative` + `realpathSync` 阻断目录穿越，仅定位本地开发演示 | 生产部署直接托管静态文件到任意标准 Web/CDN 服务 |

---

## Project Layout

```text
.
├── calendar.mbt                   # Read-only Gregorian CalendarDate / GameTime, O(1) epoch math, Weekday & try_* APIs
├── types.mbt                      # Opaque TimelineEngine, RulesMeta, EnginePolicy, StoryRules, SaveData, AccelerationOptions
├── static_events.mbt              # Immutable sorted StaticEventIndex[E], O(log E + K) binary search & rule validators
├── recurrence.mbt                 # Pure standalone RecurringRule helper (Daily/EveryNDays/Weekly/Monthly + budget guard)
├── replay.mbt                     # Shared event scan, monotonic minute watermark & load validator
├── schedule.mbt                   # Static, recurring & dynamic merge plus per-scan revision index
├── recurrence_seek.mbt            # Calendar seek without materializing skipped occurrences
├── branch.mbt                     # Copy-on-write history, typed TimelineDiff and event traces
├── save_json/                     # Optional v2 save codec with derived and custom payloads
├── internal/save_wire/            # Shared wire layout and string handling for existing formats
├── simulation/                    # Bounded searches, observations, rewrites and story verification
├── simulation_json/               # Optional v1 checkpoint codec for paused searches
├── planning.mbt                   # Bounded search and isolated plan execution
├── paged_array.mbt                # Optional copy-on-write storage for large worlds
├── acceleration.mbt               # Opt-in Incremental Frontier (E2 zero-double-replay), bounded checkpoints & eviction
├── engine.mbt                     # Constructors, lightweight reads (clock_status/world_snapshot/memories_snapshot/rules_meta) & ops
├── jump.mbt                       # Transactional date and minute jumps, previews and prefix rewind
├── save_load.mbt                  # Versioned SaveData (format_version = 2) export & validated restoration
├── calendar_wbtest.mbt            # Package-internal whitebox calendar defense-in-depth tests
├── minute_jump_test.mbt           # Cutoff, carry, previews and save validation
├── minute_parity_test.mbt         # Branch reuse and generated accelerated vs. full replay traces
├── replay_wbtest.mbt              # Event prefix ownership and isolation
├── engine_test.mbt                # Core domain-agnostic black-box & red-team regression tests
├── v030_test.mbt                  # v0.3.0 encapsulation, E2, static index, recurrence & 1,000-event 16-policy migration tests
├── CHANGELOG.md                   # User-facing release history & upgrade notes (v0.1.0 .. v0.6.0)
├── docs/
│   ├── guide.md                   # Local installation, custom rules, API examples and migration
│   ├── hackathon.md               # Deliverables, acceptance evidence and credits
│   ├── DESIGN.md                  # Architecture, causality invariants and trade-offs
│   ├── VERIFICATION.md            # Verification harness, multi-round AI red-team log, and benchmark tables
│   ├── evidence/                  # Raw captured harness/benchmark logs & commit-anchored audit-trace.md
│   └── demo-preview.png           # Interactive browser micro-sandbox screenshot
├── examples/
│   ├── class_sandbox/             # Scenario 1: High-Freedom 2012 Class Time Capsule Micro-Sandbox (Web Demo engine)
│   ├── time_capsule/              # Scenario 2: Classic Time Capsule + JSON codec + 0.1->0.2 migrator + frozen v0.2.2 test
│   ├── greenhouse/                # Scenario 3: Greenhouse Watering (static_events) + tests
│   ├── shop_ledger/               # Scenario 4: Management Cashflow Replay (generate_recurring_events + static_events) + tests
│   └── maze/                      # Scenario 5: Seeded maze, key inventory and timed gate (v0.5.0)
├── cmd/
│   ├── main/                      # Headless CLI demo (runs without browser)
│   ├── verify/                    # Reproducible exhaustive 3.65M-date calendar + 4,096-scenario/262k-step differential harness
│   ├── routes/                    # Arrival times, scoring objectives and sparse replay
│   ├── capsule/                   # Replay and rewrite the classroom bet
│   ├── story_check/               # Verify a story and continue across processes
│   ├── bench_history/             # Retained memory in large and small worlds
│   ├── bench_fork/                # Clone and first-write benchmark for long histories
│   ├── bench_pages/               # Flat vs paged grids and a 340-step search with 32 prior actions
│   ├── bench_schedule/            # 100-year calendar and a changing 2,048-event schedule
│   ├── bench_rewind/              # Short and deep rewind benchmarks
│   └── bench/                     # Reproducible 3-round interleaved history (500/2k/10k) + event-density (1k/5k) benchmarks
├── web_bridge/                    # MoonBit foreign_library for JS ESM and Wasm-GC (tc_* + sb_* + maze_* + lab_*)
├── web/                           # High-Freedom 2012 Class Sandbox HTML/CSS/JS UI + ESM package.json + Layer 3 guide_store.js
├── scripts/
│   ├── build-web.mjs              # Compiles JS and Wasm-GC from the same package and syncs both to web/gen/
│   ├── check-wasm.mjs             # Differential check across both browser backends
│   ├── check-browser.mjs          # Isolated browser checks including fallback and offline mode
│   ├── bench-web.mjs              # Raw + gzip size, initialization time and two workloads
│   ├── export-maze.mjs            # Build the offline maze and greenhouse HTML
│   ├── check-maze.mjs             # Compare maze waves with an independent BFS
│   ├── check-lab.mjs              # Validate the greenhouse outcomes and branch isolation
│   ├── check-archive.mjs          # Check ZIP and workspace builds, optionally stage public assets and checksums
│   ├── check-save-compat.mjs      # Byte and replay comparison against v0.5.0
│   ├── check-package.mjs          # Check version, source files and generated bundle exclusion after a web build
│   ├── check-bridge.mjs           # 40 automated adversarial probes (29 legacy tc_* + 11 v0.3 class_sandbox & guide probes)
│   ├── verify-cross-version.mjs   # Frozen v0.2.2 / v0.4.0 vs working tree 768-scenario / 49,152-step SHA-256 differential verifier
│   ├── bench-rewind.mjs           # Same workload on a local baseline commit and the working tree
│   ├── bench.mjs                  # Reproducible latency & scaling benchmark suite
│   └── serve-web.mjs              # Path-traversal-hardened local HTTP server for web/
└── .github/workflows/
    ├── stable_check.yml           # Tests, replay comparisons, browser and package checks
    └── pages.yml                  # Verify and publish the three browser demos
```

# timeline_engine (MoonBit)

**[▶ 在线试玩流光迷宫](https://linbei566.github.io/timeline_engine/maze.html)** · [温室实验室](https://linbei566.github.io/timeline_engine/lab.html) · [班级时间胶囊](https://linbei566.github.io/timeline_engine/) · [安装与接入](#install--quick-start)

A zero-dependency, deterministic **game-clock and timeline causality replay engine** written in [MoonBit](https://www.moonbitlang.com/), targeting JavaScript (ESM), WebAssembly (`wasm` / `wasm-gc`), and native backends.

It is designed for time-travel narrative games, multi-day life simulations, and management games that need **calendar-date and opt-in minute jumps, deterministic backward truncation & replay, high-density static + dynamic event scheduling, isolated data lifetimes, and browser-ready JS interop**.

> **Deep-Dive Docs**: [Architecture, Core Techniques & Trade-offs (`docs/DESIGN.md`)](docs/DESIGN.md) · [Verification Harness, Multi-Round AI Red-Team Log & Benchmarks (`docs/VERIFICATION.md`)](docs/VERIFICATION.md)

**MoonBit 黑客松** · [三个申报场景与两个扩展示例](#hackathon-deliverables) · [推演接口](docs/simulation.md) · [验证方法与结果](docs/VERIFICATION.md#多分支推演验证) · [审计发现与修复](#审计发现与修复)

## 流光迷宫 · 多分支推演

**每个岔路口代表一次选择，每条岔路代表一个剧情分支。**

玩家可以直接去码头，也可以先绕路送一封信。**如果选了另一条路，还赶得上最后一班船吗？** 开发者可以用 `timeline_engine` 从同一个游戏状态出发，把两种选择都试一遍。

迷宫把这段推演画了出来。看左上角，入口的光点一分为二，一个向右，一个向下。**每个光点代表一条正在推演的时间线，身后的光轨就是它的行动历史。** 每走一格，分支上的时钟前进一分钟。

**[▶ 直接在浏览器里玩](https://linbei566.github.io/timeline_engine/maze.html)** · [下载离线版（HTML）](https://github.com/linbei566/timeline_engine/releases/download/v0.5.0/maze-demo.html) · [查看推演代码](simulation/simulation.mbt) · [用代码重现第一步](docs/maze.md#从一次选择到两条时间线)

![限时闸门实机回放。光点从同一个入口分头探索，西侧路线赶在关闸前通过，北侧路线超时](docs/maze-wave.gif)

图中的闸门和开船一样，都是定时事件。第 **118** 分钟，第一个光点通过出口。第 **119** 分钟，闸门关闭。另一条时间线继续推进，到第 **144** 分钟才抵达，已经晚了。

### 画面背后，引擎做了什么？

| 画面里发生的事 | 对应的代码 |
|---|---|
| 一个光点在岔路口分成几个 | [迷宫规则](examples/maze/movement.mbt)列出能走的方向。每调用一次 [`step()`](simulation/simulation.mbt)，引擎就从每条活跃分支的当前位置，分别试走下一步。 |
| 在「钥匙迷局」里，绕回同一格还能继续走 | [状态合并规则](examples/maze/movement.mbt)同时看位置和钥匙。拿到钥匙的分支可以折返开门，另一条分支的背包不会跟着改变。 |
| 两条路线到了同一个出口，只有一条通过 | [时间线引擎](engine.mbt)按行动耗时推进时钟，途中结算关闸事件。到达和关闸恰好在同一分钟时，这个示例先关闸。 |
| 点击出口记录，整条路线亮起 | [MoonBit 接口](web_bridge/maze.mbt)返回每一步的位置和上一步的编号。[网页](web/maze.js)沿编号往回找，把这段行动历史连成光轨。 |

**自己改一次结局。** 保留种子 `2130`，选「大型」和「限时闸门」。把关闸时间从自动值 `119` 改成 `118`，点击「应用设置」，再点「跑完」。地图和走法都没变，原来能通过的那条路线也超时了。

从「玩法说明」切到[温室](https://linbei566.github.io/timeline_engine/lab.html)，同一个推演器会尝试 31 个开阀时刻。这里每条分支代表一种浇水时间。换了游戏规则，推演代码照样能用。

### 本地试玩

也可以从源码构建。安装 MoonBit CLI 和 Node.js 18+ 后，在解压后的根目录运行以下两条命令。

```sh
node scripts/build-web.mjs --release
node scripts/export-maze.mjs
```

双击生成的 `_build/maze-demo.html` 即可离线体验迷宫和温室。也可执行 `node scripts/serve-web.mjs`，在浏览器打开[迷宫](http://127.0.0.1:4173/maze.html)或[温室](http://127.0.0.1:4173/lab.html)。

[操作说明](docs/maze.md) · [地图与游戏规则](examples/maze/movement.mbt) · [独立搜索对照](scripts/check-maze.mjs) · [验证输出](docs/evidence/simulation.log)

### 温室时间线实验室

[在线体验温室实验室](https://linbei566.github.io/timeline_engine/lab.html) · [查看开阀推演代码](web_bridge/lab_search.mbt)

同一棵植物，分支 A 在 11:55 开始浇水，分支 B 提早 1 分钟。点选一条分支，拖动时钟，预览会撤销哪些行动，再试着改变结果。展开「推演最晚开阀时间」，切换同一分钟的结算顺序，观察引擎如何找到可行路径和第一处事件差异。实验在独立会话运行，不会改写 A、B。

```sh
node scripts/build-web.mjs --release
node scripts/serve-web.mjs
# http://127.0.0.1:4173/lab.html
```

The source package excludes `web/gen/`. Run the build command above before serving the demos.

<details>
<summary>查看温室实机截图和 31 个开阀时刻</summary>

![温室逐分钟开阀对照。先结算湿度时，25 个时刻能存活，6 个时刻会枯萎](docs/lab-preview.png)

</details>

[推演与事件追踪](docs/planning.md) · [分支写时复制](docs/scheduling.md#分支复制的实际成本) · [分页世界](docs/paged-world.md) · [按工作量保存检查点](docs/adaptive-checkpoints.md) · [动态事件](docs/dynamic-windows.md)

[周期调度与分支接口](docs/scheduling.md) · [MoonBit 演示代码](web_bridge/lab.mbt) · [原班级沙盒预览](docs/demo-preview.png)

---

## Install & Quick Start

### 用本地 ZIP 接入

本地开发可以直接使用解压包。把源码解压到 `engine/`，确保 `engine/moon.mod` 存在。将应用放在同级的 `consumer/` 目录。以下示例中的 `moon.work` 放在两个目录的共同上级。

```text
project/
├── moon.work
├── engine/
│   └── moon.mod
└── consumer/
    ├── moon.mod
    ├── moon.pkg
    └── smoke_test.mbt
```

工作区的 `moon.work` 列出两个成员。

```text
members = ["engine", "consumer"]
```

应用的 `consumer/moon.mod` 仍要声明依赖及版本。已有项目保留自己的模块名，把依赖添加到现有的 `import` 列表即可。

```text
name = "example/consumer"
import { "linbei566/timeline_engine@0.5.0", }
```

在 `consumer/moon.pkg` 导入包。这个例子仅在测试中使用它，业务代码也需要时去掉末尾的 `for "test"`。

```text
import { "linbei566/timeline_engine" @engine, } for "test"
```

将下面的测试存为 `consumer/smoke_test.mbt`，进入 `consumer/` 执行 `moon test smoke_test.mbt --target js`。

```moonbit nocheck
///|
test "local package" {
  assert_eq(@engine.PagedArray::makei(2, i => i).to_array(), [0, 1])
}
```

### 从源码重建网页

在 `engine/` 中运行以下命令。独立解压和作为 `moon.work` 成员时使用相同的命令。

```sh
node scripts/build-web.mjs --release
node scripts/check-lab.mjs
node scripts/check-maze.mjs
node scripts/export-maze.mjs
node scripts/check-package.mjs
```

构建脚本从本次编译的产物清单定位网页桥接文件。在生成目录中创建缺失的 `web/gen/.moonignore`，避免再次打包时夹带网页产物。已有的自定义忽略规则会原样保留。

### Registry installation

Run the examples directly from a source checkout. To install the library, check [available Mooncakes versions](https://mooncakes.io/docs/linbei566/timeline_engine) and select the release you need. For v0.5.0 use the following command once the version is available.

```bash
moon add linbei566/timeline_engine@0.5.0
```

Import `"linbei566/timeline_engine"` in your `moon.pkg` and plug any pure domain state into `StoryRules` (with optional `v0.3.0` immutable `static_events` and `v0.2.0` opt-in Frontier + Checkpoint acceleration):

```moonbit nocheck
///|
struct GardenWorld {
  watered : Bool
  bloomed : Bool
}

///|
#derive(Eq)
enum GardenAction {
  Water
}

///|
enum GardenEvent {
  NoonCheck
}

///|
#derive(Eq)
enum GardenMemory {
  SawBloom(Bool)
}

///|
enum GardenObs {
  Inspect
}

///|
test "quick start: rewind and rewrite causality" {
  let origin = @timeline_engine.GameTime::new(2026, 7, 1, 9, 0).unwrap()
  let check_at = @timeline_engine.GameTime::new(2026, 7, 3, 12, 0).unwrap()
  assert_eq(origin.weekday(), @timeline_engine.Weekday::Wed)

  let static_schedule : Array[@timeline_engine.ScheduledEvent[GardenEvent]] = [
    { id: "noon_check", at: check_at, payload: NoonCheck, },
  ]
  let rules : @timeline_engine.StoryRules[
    GardenWorld,
    GardenAction,
    GardenEvent,
    GardenMemory,
    GardenObs,
  ] = {
    story_id: "demo.garden",
    rules_version: "1.0.0",
    origin,
    max_date: @timeline_engine.CalendarDate::new(2026, 12, 31).unwrap(),
    max_jumps: None,
    policy: @timeline_engine.EnginePolicy::default(),
    initial_world: fn() { { watered: false, bloomed: false, } },
    scheduled_events: fn(_) { [] },
    apply_event: fn(w, _ev) {
      { world: { ..w, bloomed: w.watered, }, summary: "Noon bloom check", }
    },
    prepare_action: fn(_w, _at, act) {
      Ok({ duration_minutes: 10, committed_payload: act, })
    },
    apply_action: fn(w, _rec) {
      { world: { ..w, watered: true, }, summary: "Watered garden", }
    },
    collect_live_memories: fn(_w, _rec) { [] },
    observe_world: fn(w, _at, _obs) {
      Ok({
        summary: if w.bloomed {
          "Bloomed"
        } else {
          "Dry"
        },
        fact_id: "bloom:" + w.bloomed.to_string(),
        memories: [SawBloom(w.bloomed)],
      })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }

  guard @timeline_engine.TimelineEngine::try_start(
      rules,
      static_events=static_schedule,
    )
    is Ok(eng) else {
    fail("invalid rules or static events")
  }
  // Optional Incremental Frontier + Bounded Checkpoints acceleration
  eng.enable_acceleration(
    @timeline_engine.AccelerationOptions::new(fn(w) {
      { watered: w.watered, bloomed: w.bloomed, }
    }),
  )

  // 1. Jump to Day 4 without watering -> dry; protagonist remembers SawBloom(false)
  guard eng.jump_to_ymd(2026, 7, 4) is Ok(_) else { fail("jump failed") }
  guard eng.observe(Inspect) is Ok(_) else { fail("observe failed") }
  assert_eq(eng.world_snapshot().bloomed, false)

  // 2. Rewind to Day 1, water, jump forward -> bloomed! Both memories preserved.
  guard eng.jump_to_ymd(2026, 7, 1) is Ok(_) else { fail("rewind failed") }
  guard eng.act(Water) is Ok(_) else { fail("act failed") }
  guard eng.jump_to_ymd(2026, 7, 4) is Ok(_) else { fail("jump2 failed") }
  guard eng.observe(Inspect) is Ok(_) else { fail("observe2 failed") }
  assert_eq(eng.world_snapshot().bloomed, true)
  assert_eq(eng.clock_status().memory_count, 2)
}
```

---

## Explore multiple timelines (v0.5.0)

Import `"linbei566/timeline_engine/simulation" @sim` in your `moon.pkg` for stepwise breadth-first exploration. The base package works independently. Each call to `step()` advances one layer of choices, so you can pause between layers, inspect outcomes, and reconstruct a path. One layer represents one operation. Its duration depends on the host rules.

- [Simulation API and example](docs/simulation.md) · [Maze rules](examples/maze/movement.mbt) · [Greenhouse comparison](web_bridge/lab_search.mbt)
- Use a state key only when merging equal keys preserves the question you want to answer. The maze keeps the first arrival per state. The greenhouse retains every start time.

## Counterfactual plans and event traces (v0.5.0)

- `search_plan(decide, max_steps=..., max_depth=...)` explores choices in host order. A found plan can be replayed with `try_plan(steps)` on an isolated branch. A budget cutoff and an exhausted candidate tree have separate results.
- `trace_events()` reconstructs events on demand. `first_event_difference(other)` finds the first difference in ID, time or summary, even if both branches fired exactly the same IDs. [Greenhouse implementation](web_bridge/lab_search.mbt)
- Forks share immutable histories until a write. `PagedArray[T]` supports large worlds with local edits. `set_checkpoint_work_limit(Some(64))` counts both actions and events after enabling acceleration. Existing save format and default checkpoint cadence still apply.

## Lazy schedules and independent branches (v0.4.0)

Pass `recurring_rules=[rule]` at start and load to seek directly to the first eligible occurrence. Use `dynamic_revision=Some(key)` only when equal keys guarantee an unchanged dynamic schedule, including payloads. Leaving the key out keeps the default re-query after every transition.

`game.fork()` returns a separate session with the same clock, history, memories and spent quota. `game.diff(branch)` compares typed worlds, the common action prefix, differing action suffixes and event IDs without spending a jump. See the [contracts, measurements and tests](docs/scheduling.md).

## Minute jumps and previews (v0.4.0)

The greenhouse checks soil moisture at noon. Opening the valve takes five minutes.
With events first, starting at **11:55** misses the check. Rewind and start at
**11:54** to see the plant survive. Try the [executable example](examples/greenhouse/greenhouse_test.mbt)
with `moon test examples/greenhouse/greenhouse_test.mbt --target js`.

```moonbit nocheck
///|
/// Call with the quick-start garden rules and schedule.
fn preview_example(
  rules : @timeline_engine.StoryRules[
    GardenWorld,
    GardenAction,
    GardenEvent,
    GardenMemory,
    GardenObs,
  ],
  static_schedule : Array[@timeline_engine.ScheduledEvent[GardenEvent]],
) -> Unit raise {
  let end_time = @timeline_engine.GameTime::parse("2026-12-31 22:00").unwrap()
  let game = @timeline_engine.TimelineEngine::start(
    rules,
    static_events=static_schedule,
    minute_jumps=true,
    max_time=Some(end_time),
  )
  let target = @timeline_engine.GameTime::parse("2026-07-01 11:54").unwrap()
  let preview = game.preview_jump_to_time(target).unwrap()
  assert_eq(game.clock_status().current_time, rules.origin)
  assert_true(game.jump_to_time(target).unwrap() == preview)
}
```

- `jump_to_date` and `preview_jump_to_date` keep HH:MM and respect the same-day policy. Exact-time calls require `minute_jumps=true`, allow same-day moves and treat the current minute as a no-op.
- A preview returns the prospective `StepReport`, including whether a jump would be spent. It leaves the clock, quota, last report, history, memories, checkpoints and counters untouched. Rule callbacks still run and must be deterministic and free of external side effects.
- `max_time=Some(t)` is an inclusive cutoff at `HH:MM:00` on the final day. It applies to jumps, waiting, action completion, static schedule validation and loading. Omit it for the original full-day limit.
- Keep `SaveData` v2. Like schedules, these two options are host configuration. Pass the same values to `load` and change the story's `rules_version` when changing them. Existing date-only sessions keep the original validation rules.

[Implementation notes](docs/DESIGN.md#minute-jumps) · [Reproduce the long-history benchmark](docs/rewind-benchmark.md)

## Core Design: Three Data Lifetimes

| Layer | Examples | Rewind to an Earlier Date | Load an Older Save |
| --- | --- | --- | --- |
| **Layer 1: Current World** | Chat logs, items, plant moisture, cash ledger, sealed notes | Rebuilt deterministically from origin + retained actions (`effective_time <= target`) | Restored from save |
| **Layer 2: Run Memory & Quota** | Character memories, companion memories, jump count | Preserved intact; never mutated during backward replay | Restored to saved snapshot |
| **Layer 3: Cross-Save Guide** | Witnessed branches & parent-child paths | Managed by host outside engine; accumulates forever | Never overwritten by loading old saves; engine rules never read it |

### Key Guarantees
- **Pure Core, Zero Domain Hardcoding**: Root package (`calendar.mbt`, `types.mbt`, `static_events.mbt`, `recurrence.mbt`, `replay.mbt`, `acceleration.mbt`, `engine.mbt`, `jump.mbt`, `save_load.mbt`, `schedule.mbt`, `recurrence_seek.mbt`, `branch.mbt`, `planning.mbt`, `paged_array.mbt`) knows only time, actions, scheduled events, memories, observations, and pluggable policies. Swapping story modules requires **0 changes** to core source.
- **Compile-Time Encapsulation & O(1) Gregorian Calendar (`v0.3.0`)**: `TimelineEngine` is a fully opaque type (no external field mutation backdoors; read state via `clock_status()`, `world_snapshot()`, `memories_snapshot()`, `rules_meta()`, `recent_actions()`, `actions_since()`, `view()`). `CalendarDate` and `GameTime` are read-only `pub struct`s (field reads & pattern matching allowed; external construction must go through validated `new` / `parse` / `try_*` APIs). Includes O(1) `CalendarDate::weekday()` / `GameTime::weekday()` (`Mon..Sun`), `GameTime::try_add_days()`, and optional `clone_action` / `clone_event` / `clone_memory` hooks on `start` / `try_start` / `load` for full deep-clone isolation whenever `A`/`E`/`M` embed mutable containers.
- **High-Density Static Event Index & 2-Way Dynamic Merge (`v0.3.0`)**: Pass immutable fixed schedules via `static_events=` to `start` / `try_start` / `load` (`O(E log E)` build, `O(log E + K)` window lookup via sorted array + binary search) while keeping genuinely cancellable / world-dependent events in `rules.scheduled_events(world)`. Enforces three causal iron laws: (1) **never batch** static + dynamic events (by default the dynamic source is re-queried after every single applied event; same-minute tie-breaking uses MoonBit's `String::compare` shortlex order consistently across static and dynamic sources for full `v0.2.2` compatibility), (2) **reject any static/dynamic ID collision** (`Err(EventIdConflict(_))`) atomically at `start`/`try_start`, `act()` commit, and event stepping, and (3) **never persist cursors in `SaveData`** (ephemeral cursors always reconstruct from `Int64` epoch-minute watermark + `fired_set`).
- **Pure Standalone Recurrence Helper (`v0.3.0`, `recurrence.mbt`)**: Declaratively expand `Daily`, `EveryNDays(n)` (phase-anchored), `Weekly(days)`, and non-drifting `Monthly(day, Skip | ClampToMonthEnd)` (e.g., Jan 31 → Feb 28/29 → Mar 31) into deterministic `ScheduledEvent[E]` lists with explicit `max_events` budget protection (`Err(RecurrenceBudgetExceeded(_))`, never silent truncation).
- **Opt-In Incremental Frontier + Bounded Checkpoints (`v0.2.0` + `v0.3.0` E2 + `v0.3.1` `FiredTracker`)**: Call `enable_acceleration(AccelerationOptions::new(clone_world_deep, ...))` for runtime-only Incremental Frontier advancement + near-dense/far-sparse frozen checkpoints. Distinguish steady-state Frontier steps (`O(W)` world deep-copy, copy-free `O(K)` event delta merge, independent of `N` and `E`), periodic Checkpoint creation at interval `I` (extra `O(W)` world copy + one `O(1)` event prefix count, amortized snapshot copying `O((W + 1) / I)`), full `view()` (`O(W + N + E + M)`), and lightweight reads (`clock_status()` `O(1)`, `world_snapshot()` `O(W)`, `recent_actions(L)` `O(min(N, L))`, `actions_since()` `O(Δ)`). Since `v0.3.0` (Direction E2), enabling acceleration immediately after `TimelineEngine::load()` adopts the engine's trusted loaded world directly with **0 redundant full replay**.
- **Optional Bucket-Indexed Memory Deduplication (`v0.3.2`, `memory_key`)**: Pass optional `memory_key=Some(kf)` to `start` / `try_start` / `load` to index Layer-2 memories alongside the authoritative `memories` list. Caller contract: `kf` must be **deterministic, stable, and side-effect-free**, satisfying `m1 == m2 => kf(m1) == kf(m2)`; when `M` embeds mutable containers, pair with a deep-copy `clone_memory` preserving both `Eq` and `kf`. Under well-distributed keys, live dedup is **expected `O(1)`** per lookup (and `load()` verification expected `O(M)`); worst-case bucket scan is **`O(B)`** (`B` = bucket length), degrading to **`O(M²)`** cumulative comparisons under full key collision. Omitting `memory_key` keeps the legacy linear scan; callers must **re-pass `memory_key` to `load()`** to restore indexed live deduplication.
- **Versioned Save Envelopes (`SaveData`, `format_version = 2` Unchanged)**: Full backward compatibility with `v0.2.x` and `v0.3.x` saves. Provides **structural validation, version/story/quota/policy binding, deterministic historical replay, and sound necessary-condition screening** (e.g., canonical `committed_payload`, `after_minute_events` consistency, disjoint sequence-gap / `ApplyAtStart` overlap / `max_date` / multi-day locked-HH:MM lower bounds), without claiming a complete historical reachability proof for arbitrary tampered saves.

---

## Migrating from `v0.2.x` to `v0.3.0`

`SaveData` keeps **`format_version = 2` unchanged** — existing `v0.2.x` save JSONs load cleanly in `v0.3.0`. API-level encapsulation changes:

| `v0.2.x` Usage | `v0.3.0` Replacement | Notes |
| --- | --- | --- |
| Direct field access on `TimelineEngine` (e.g. `eng.current_time`, `eng.memories`, `eng.rules`) | `eng.clock_status()`, `eng.world_snapshot()`, `eng.memories_snapshot()`, `eng.rules_meta()`, `eng.view()` | `TimelineEngine` is now opaque to prevent external mutation bypassing Frontier/Checkpoint isolation |
| Direct struct literal `{ year, month, day }` for `CalendarDate` / `GameTime` | `CalendarDate::new(y, m, d)` / `GameTime::new(y, m, d, h, min)` / `parse(...)` | `CalendarDate` and `GameTime` are now read-only `pub struct`s (reading fields & pattern matching still work) |
| `CalendarDate::from_epoch_days(d)` | `CalendarDate::try_from_epoch_days(d)` | Removed `#deprecated` unchecked helper |
| `CalendarDate::add_days(d)` | `CalendarDate::try_add_days(d)` | Removed `#deprecated` unchecked helper |
| `GameTime::with_date(date)` | `GameTime::try_with_date(date)` | Removed `#deprecated` unchecked helper |
| `GameTime::from_epoch_minutes(m)` | `GameTime::try_from_epoch_minutes(m)` | Removed `#deprecated` unchecked helper |
| `GameTime::add_minutes(m)` | `GameTime::try_add_minutes(m)` | Removed `#deprecated` unchecked helper |
| `GameTime::add_days(d)` | `GameTime::try_add_days(d)` | Added checked `GameTime::try_add_days`; removed `#deprecated` unchecked helper |
| New `EngineError` exhaustive matches | Handle `EventIdConflict(String)`, `InvalidStaticEvent(String)`, `RecurrenceBudgetExceeded(String)` | Added for `v0.3.0` static index & recurrence validation |

---

## Comparison with Existing `mooncakes.io` Packages

- **`moonrockz/eventing`**: Backend event-sourcing primitives (deciders/views/upcasters), without a discrete game calendar clock, date-rewinding truncation replay, or multi-lifetime memory isolation.
- **`moonbitstack/moonstate`**: Durable workflow/agent state graphs (checkpoints/interrupts/resume), not chronological event-interval simulation or timeline rewind.
- **`moonbitstack/moondate`**: Wall-clock timestamp parsing (RFC 3339, cron, time zones), without game-time simulation or sub-minute carry accumulators.
- **`moonbitstack/moongame`**: ECS rendering/physics game engine, not a narrative/simulation temporal causality runtime.

`timeline_engine` fills the gap for a **standalone, deterministic temporal causality & rewind core** that compiles cleanly to browser ESM and Wasm.

---

## Hackathon Deliverables

### 审计发现与修复

| 独立复核 | 发现的问题 | 修复及回归证据 |
|---|---|---|
| Gemini | 超预算快照清空旧缓存，分支创建时重复拷贝，日程版本不变仍重复查询 | [先核预算、按需冻结、复用日程](docs/VERIFICATION.md#检查点与分支修复)。同组测试由 9/14 提升到 14/14 |
| DeepSeek | ZIP 解压后自检失败，工作区可能复制旧文件，搜索双预算的返回值不一致 | [实包回归与搜索边界修复](docs/VERIFICATION.md#候选包与搜索修复)。搜索由 5/7 提升到 7/7，解压后按 README 接入并重新打包通过 |

[运行输出](docs/evidence/release-guards-v050.log) · [历次复核与提交索引](docs/evidence/audit-trace.md)

### 申报目标与实际交付

本项目申报 MoonBit 工具库方向。三个申报场景共用同一套时间线引擎，剧情、经营规则和结算条件都在示例模块中定义。

| 申报目标 | 可验证的行为 | 实现与测试 |
| --- | --- | --- |
| 游戏公历与时钟 | 校验闰年和非法日期，跳转日期时保留时分，分段推进时累计不足一分钟的秒数。 | [公历](calendar.mbt) · [时钟测试](engine_test.mbt) |
| 行动记录与事件调度 | 跨日推进只结算经过的事件，策略决定同分钟行动与事件的先后顺序。 | [调度与重放](replay.mbt) · [顺序测试](engine_test.mbt) |
| 回溯与三层数据隔离 | 回溯时截断失效行动并重算世界，角色保留本次人生的记忆。网页端单独保存跨档攻略，读档不会覆盖它。 | [引擎](engine.mbt) · [攻略存储](web/guide_store.js) · [跨档测试](scripts/check-bridge.mjs) |
| 操作失败时原子回滚 | 改日期或执行耗时行动时先试算。若规则拒绝操作，时钟、世界和跳转次数保持不变。 | [事务实现](engine.mbt) · [回滚测试](engine_test.mbt) |
| 存档读写与历史复核 | 读档时核对版本、跳转配额和策略，重放行动并检查历史约束。校验只覆盖部分可证明不可达的状态。 | [读档校验](save_load.mbt) · [边界测试](v030_test.mbt) |
| 网页接入、自动化验证与发包 | 网页通过 JS ESM 调用 MoonBit。CI 在多个后端运行测试，开发者可从 mooncakes.io 安装核心库。 | [JS 桥接](web_bridge/bridge.mbt) · [CI](https://github.com/linbei566/timeline_engine/blob/main/.github/workflows/stable_check.yml) · [安装包](https://mooncakes.io/docs/linbei566/timeline_engine) |

### 三个申报场景的验收结果

| 场景与回归测试 | 第一次结算 | 回到过去改变选择后 |
| --- | --- | --- |
| [时间胶囊](examples/time_capsule/time_capsule_test.mbt) | 角色问出答案后回溯。聊天记录消失，角色仍记得答案。封存“苹果”并打赌，2026 年同桌欠主角一瓶可乐。 | 改为封存“梨”，再到同一天，主角反欠同桌一瓶可乐。 |
| [温室浇水](examples/greenhouse/greenhouse_test.mbt) | 第 1 天未开阀，跳到第 3 天，植物枯萎。 | 回到第 1 天开阀，再跳到第 3 天，植物存活。 |
| [小卖部账本](examples/shop_ledger/shop_ledger_test.mbt) | 提价后未补货，第 10 天扣租后现金余额为 **−50**。 | 回到第 3 天调价并补货，同一结算期末现金余额为 **320**。 |

**v0.5.0** · [温室推演](docs/planning.md)自动寻找最晚的开阀时间，定位首次出现不同结果的事件。还可用[分页快照](docs/paged-world.md)、[分支复制](docs/scheduling.md#分支复制的实际成本)和[按工作量保存检查点](docs/adaptive-checkpoints.md)降低试走和回拨开销。存档仍为 v2。

**v0.4.0** · [分钟跳转与只读预览](jump.mbt)支持在同一天内回拨。温室案例展示了开阀相差一分钟如何改变结局。[长历史基准](docs/rewind-benchmark.md)给出 12,000 条行动与 12,000 个事件下的实测和复现命令。

**申报范围外的扩展**包括[增量推进与回溯检查点](acceleration.mbt)、[静态事件索引](static_events.mbt)、[周期事件生成](recurrence.mbt)和[记忆分桶去重](replay.mbt)。第四个示例[班级沙盒](examples/class_sandbox/class_sandbox_test.mbt)演示了玩家如何通过聊天改变未来事件。可按[复现步骤](#reproducible-commands)运行测试和网页演示。

---

### 第五个示例如何验证复用

[迷宫](examples/maze/movement.mbt)和[温室](web_bridge/lab_search.mbt)都调用 `@sim.start` 和 `step()`。迷宫按位置和持钥状态合并重复探索，到达出口时还区分进入方向。温室要逐项对比开阀时刻，因此保留每个候选。何时合并由示例决定，根包无需知道钥匙、阀门或植物的含义。

在 [18 组迷宫测试](scripts/check-maze.mjs)中，独立的 JavaScript 广度优先搜索从通道数据重新计算最早抵达时间，逐层核对 MoonBit 输出。实测检查 72,273 个节点并回放 78 条路径。[温室测试](scripts/check-lab.mjs)另核对两种顺序下的 62 个结果。[复现方法与边界](docs/VERIFICATION.md#多分支推演验证)

## Verified Usage Scenarios

All five examples live under `examples/` and share the same timeline core.

1. **High-Freedom 2012 Class Time Capsule Micro-Sandbox** (`examples/class_sandbox` — **Live Browser Demo**)
   - **Who uses it**: Narrative / time-loop / open-sandbox designers demonstrating emergent causality with zero quest rails.
   - **Inputs**: 5 contacts (`高二(3)班群`, `班长`, `死党`, `同桌`, `班主任`) × 5 orthogonal desktop verbs (chat, forward ANY message to ANY room including self-echo, window-nudge/poke, deploy Layer 2 future secrets, write multi-secret《2026 预言书》capsules + cola bet + free calendar jumping via `ClampToOrigin`), backed by 20 `v0.3.0` static/recurring events + 4 genuinely cancellable dynamic events.
   - **Verified results**: Forwarding a friend's private confession to the homeroom teacher genuinely cancels his 2026 dynamic confession event (absent from `fired_event_ids`); poking the teacher 3× schedules a dynamic homework raid that vanishes on rewind; stacking future secrets triggers a 2026 class uproar and naturally updates the zero-popup yellow desktop sticky note; `CalendarDate::weekday()` drives live weekday display (`2012-07-28 星期六` ↔ `2026-07-28 星期二`).

2. **Classic Time Capsule Choice Rewriting** (`examples/time_capsule`)
   - **Inputs**: Calendar jumps (2012 ↔ 2026), timed dialogue actions, read-only `observe(OpenCapsule)`, `0.1.0 -> 0.2.0` save migration, and frozen `v0.2.2` backward-compatibility save loading.
   - **Verified results**: Full backward compatibility with `v0.2.2` `format_version = 2` saves (`full_replays = 0` via E2); causality isolation guarantees memory alone never alters the world without concrete actions.

3. **Life Simulation / Multi-Day Scheduled Settlement** (`examples/greenhouse`)
   - **Inputs**: Valve toggling, waiting hours, and `v0.3.0` `static_events` multi-day moisture/settlement ticks.
   - **Verified results**: Skipping to Day 3 wilts the plant; rewinding to Day 1 and opening the valve saves it while remembering both timelines.

4. **Management Game / Deterministic Replay & Cashflow Auditing** (`examples/shop_ledger`)
   - **Inputs**: Restocking, dynamic pricing, and `v0.3.0` `generate_recurring_events(Daily)` + `static_events` (10 daily sales + 2 rent dates = 12 static events).
   - **Verified results**: Over-pricing triggers Day-10 bankruptcy; rewinding to Day 3 recovers cashflow deterministically with bit-identical ledger replay.

5. **Branching Maze** ([walkthrough](docs/maze.md))
   - Each wave advances all live branches by one move. Merging preserves inventory and the direction of the final approach. Arrival records show the earliest outcome per retained state.
   - On the 65 × 39 map with seed 2130, the two approaches arrive at minutes 118 and 144. Moving the gate closure from minute 119 to 118 changes the first outcome from success to timeout.

---

## Verification & Performance Snapshot

Full reproducible methodology, commit-anchored audit trace, raw logs, and detailed benchmark tables live in [`docs/VERIFICATION.md`](docs/VERIFICATION.md) and [`docs/evidence/audit-trace.md`](docs/evidence/audit-trace.md).

- **v0.5.0** — 152/152 tests passed in both Debug and Release on JS, Wasm and Wasm-GC. This includes 141 base tests, six simulation tests and five maze tests. [Replay the maze and greenhouse checks](docs/VERIFICATION.md#多分支推演验证).
- **Native** passed type checking only on this machine. The [verification notes](docs/VERIFICATION.md) cover the calendar oracle, replay comparisons against v0.2.2 and v0.4.0, browser checks and packaging.
- **Default branch cost** — With a valid accelerated frontier, each new branch clones its world once. It starts without a checkpoint and measures new work from the split. [First-write measurements](docs/scheduling.md#分支复制的实际成本) include immediate writes as well as read-only forks.
- **Search costs** — A short history and a large flat world can favor full replay over accelerated cloning. The [search benchmark](docs/planning.md#推演成本) includes both cases and the paged alternative.

- **Historical v0.3.2 multi-target test suite**: **82/82** passing across `js`, `wasm`, and `wasm-gc` (and `native` verified in pinned-toolchain Linux/Windows/macOS CI & clean Debian/Ubuntu GCC environments) under `moon check --deny-warn` with 0 warnings — including Direction A whitebox calendar guards, optional deep-clone `A/E/M` isolation, optional bucket-indexed `memory_key` deduplication (expected `O(1)` under good key distribution, exact `Eq` collision fallback) across `start`/`try_start`/`load`/`act`/`observe`, uniform read-only `W` callback isolation & deferred failed-transaction telemetry (including failed `observe()`), mutating-estimator checkpoint isolation & fail-closed negative budget guards, Direction E2 zero-double-replay counter proofs, Direction B no-batching, runtime duplicate/collision rollback & optional `max_events_per_minute` termination guards, start/completion canonical payload & duration idempotency, disjoint sequence-gap / `ApplyAtStart` / multi-day locked-HH:MM (2/3/4/5-day + waiting 1-jump controls) / `max_date` / single-day necessary-condition screening & duplicate-memory save checks, `StepReport` array isolation, `FiredTracker` copy-free Frontier delta overlay, Direction C weekday & fail-fast recurrence tests, frozen `v0.2.2` save compatibility, raw unpaired UTF-16 surrogate decode & scalar synthesis guards, host-anchored sandbox load, and the **1,000-event 4-split 16-policy Random Event-Source Migration Differential Test** with random cache destruction.
- **In-Repo Reproducible Exhaustive & Cross-Version Harnesses (with Raw Logs & CI Execution)**:
  - **All 3,652,059 Gregorian dates** (`0001-01-01` .. `9999-12-31`) + **4,096** random event-source migration scenarios (**262,144** steps + **8,192** E2 load checks across 16 policies × 64 seeds × 4 splits): **0 failures**, bit-identical FNV-1a checksums across `wasm-gc` and `js` — re-run via `moon run cmd/verify --target wasm-gc --release` ([raw log](docs/evidence/verify-harness.log)).
  - **768** cross-version scenarios (**49,152** steps) diffing frozen **`v0.2.2` (`a54ed04`)** directly against current `HEAD` + `StaticEventIndex`: **bit-for-bit identical SHA-256 transcripts** — re-run via `node scripts/verify-cross-version.mjs --baseline v0.2.2 --target wasm-gc` ([raw log](docs/evidence/cross-version-v022.log)).
  - **Raw benchmark & commit-anchored audit evidence**: [`docs/evidence/benchmarks.log`](docs/evidence/benchmarks.log) and [`docs/evidence/audit-trace.md`](docs/evidence/audit-trace.md).
- **Dual-Profile Adversarial Harness + Live Browser E2E**: **40/40** probes passing in both `--debug` and `--release` JS bundles (29 legacy `tc_*` + multi-tab guide + traversal probes + 11 new `v0.3.0` `sb_*` / `guide_store` probes covering host quota/policy anchoring, two-step zero-quota lock, near-2MB rollback symmetry, learned Layer-2 secret checks, 10,000-node truncation log preservation, and cross-tab clear anti-resurrection), plus live browser E2E & Edge XSS verification with **0 console errors** and **0 failed network requests**.
- **Measured Performance Snapshot (JS Release, Node v24.16 / i7-14700HX; full `v0.3.2` Commit `6cbba19` output in [`docs/evidence/benchmarks.log`](docs/evidence/benchmarks.log))**:
  - **High-Density Static Event Index (`v0.3.2` `6cbba19` log, Dynamic `O(E²)` vs `StaticEventIndex O(log E + K)`)**:
    - `E = 1,000`: full sweep `471.99 ms → 2.42 ms` (**195.2×**), 100× stepped acts `541.13 ms → 2.70 ms` (**200.8×**), index build `0.87 ms` (`v0.3.0` historical performance-mode baseline: `60.95 → 0.59 ms` / `69.80 → 5.07 ms`).
    - `E = 5,000`: full sweep `12,808.24 ms → 6.11 ms` (**2,096.1×**), 100× stepped acts `12,870.36 ms → 9.30 ms` (**1,384.1×**), index build `3.48 ms` (`v0.3.0` historical performance-mode baseline: `1,544.90 → 1.98 ms` / `1,620.24 → 26.91 ms`).
  - **Fired-Event Scaling — Checkpoints OFF vs Checkpoints ON (`v0.3.1`–`v0.3.2` World-Only Snapshot + Copy-Free `FiredTracker` Delta Overlay)**:
    - **Checkpoints OFF (`max_checkpoints = 0`, Frontier-only)**: steady-state reads and `act(0)` stay `O(W)` (independent of `E` up to `50,000` already-fired events — `v0.3.1` `5,000`-event baseline `1,000× world_snapshot()` `39.89 ms → 0.073 ms` **~546×**, `200× act(0)` `78.33 ms → 0.293 ms` **~267×**; `v0.3.2` `50,000`-event independent probe `200× act(0)` `1.97 ms`, `1,000× world_snapshot()` `0.22–0.28 ms`).
    - **Historical v0.3.2 results, before prefix sharing** ([new measurements](docs/rewind-benchmark.md)). **Checkpoints ON (default `checkpoint_interval = 32, max_checkpoints = 32`)**: `world_snapshot()` stays `O(W)` (flat across `E = 0..50,000`), while every `I`-th `act()` creates a frozen checkpoint copying `O(W)` world + `O(E)` `fired_event_ids` (amortized `O((W + E) / I)`, `200× act(0)` grows linearly from `2.59 ms` at `E = 5,000` to `18.76 ms` at `E = 50,000` across 6 checkpoint snapshots).
  - **Bucketed `memory_key` Scaling (`v0.3.2`, Expected `O(1)` vs Collision Worst-Case `O(B)` / `O(M²)`)**:
    - With well-distributed unique keys (`memory_key = Some(...)` on `start`/`try_start`/`load`): `10,000` distinct Layer-2 memories drop cumulative `Eq` checks from **`49,995,000` → `0`** (`17.99 ms` vs `980.62 ms` unkeyed, **54.5×**; `load()` `2.80 ms` vs `973.44 ms`, **347.9×**); `50,000` distinct memories finish in **`66.37 ms`** (`load()` **`18.98 ms`**). Under deliberate full collision (all keys identical), worst-case degrades to legacy linear `O(B)` / `O(M²)` (`955.33 ms` at `10,000`, matching unkeyed `980.62 ms`).
  - **Long-History Scaling (`v0.2.0` Frontier + Checkpoints, `v0.3.2` `6cbba19` log)**:
    - `N = 500` acts: `19.48 ms → 3.82 ms` (**5.1×**); `N = 2,000`: `288.14 ms → 12.81 ms` (**22.5×**); `N = 10,000`: `5,780.94 ms → 30.38 ms` (**190.3×**), `100× world_snapshot()` `105.18 ms → 0.03 ms` (`O(W)`), `100× view()` `155.23 ms → 35.09 ms` (`O(W + N + E + M)`), 90%/50%/25% rewinds hit checkpoints with **`full_replays = 0`** (`v0.3.0` historical performance-mode baseline: `1,731.06 → 7.78 ms`).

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
├── simulation/                    # Independent, bounded breadth-first exploration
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
├── CHANGELOG.md                   # User-facing release history & upgrade notes (v0.1.0 .. v0.5.0)
├── docs/
│   ├── DESIGN.md                  # Architecture, causality invariants, static-index iron laws, and explicit trade-offs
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
│   ├── bench_fork/                # Clone and first-write benchmark for long histories
│   ├── bench_pages/               # Flat vs paged grids and a 340-step search with 32 prior actions
│   ├── bench_schedule/            # 100-year calendar and a changing 2,048-event schedule
│   ├── bench_rewind/              # Short and deep rewind benchmarks
│   └── bench/                     # Reproducible 3-round interleaved history (500/2k/10k) + event-density (1k/5k) benchmarks
├── web_bridge/                    # MoonBit foreign_library ESM bridge (tc_* + sb_* + maze_* + lab_*) + target-conditional JS type guards
├── web/                           # High-Freedom 2012 Class Sandbox HTML/CSS/JS UI + ESM package.json + Layer 3 guide_store.js
├── scripts/
│   ├── build-web.mjs              # Compiles MoonBit -> JS (--debug / --release) and syncs to web/gen/
│   ├── export-maze.mjs            # Build the offline maze and greenhouse HTML
│   ├── check-maze.mjs             # Compare maze waves with an independent BFS
│   ├── check-lab.mjs              # Validate the greenhouse outcomes and branch isolation
│   ├── check-archive.mjs          # Rebuild a clean ZIP standalone and in a workspace
│   ├── check-package.mjs          # Check version, source files and generated bundle exclusion after a web build
│   ├── check-bridge.mjs           # 40 automated adversarial probes (29 legacy tc_* + 11 v0.3 class_sandbox & guide probes)
│   ├── verify-cross-version.mjs   # Frozen v0.2.2 / v0.4.0 vs working tree 768-scenario / 49,152-step SHA-256 differential verifier
│   ├── bench-rewind.mjs           # Same workload on a local baseline commit and the working tree
│   ├── bench.mjs                  # Reproducible latency & scaling benchmark suite
│   └── serve-web.mjs              # Path-traversal-hardened local HTTP server for web/
└── .github/workflows/
    └── stable_check.yml           # Pinned-toolchain CI (1.0.0-rc3+59b6157b9): tests, cmd/verify, replay comparisons, bridge & package checks
```

---

## Reproducible Commands

Run these commands from the module directory. The cross-version and fork comparisons require a Git checkout with the corresponding tags. For a standalone ZIP, use the local commands above or omit the Git-based comparisons. The optional archive test also requires `tar.exe` on Windows or `unzip` on macOS and Linux.

Requires [MoonBit CLI](https://www.moonbitlang.com/download/) and Node.js 18+.

```bash
# 1. Check formatting, public interfaces, and strict zero-warning compilation
moon fmt
moon info
moon check --deny-warn

# 2. Run all unit tests (core, simulation and five example scenarios)
moon test --target js --release
moon test --target wasm-gc --release
moon test --target wasm
# On machines with a C compiler (gcc/clang), also run:
# moon test --target all --release

# 3. Run the headless CLI demo, exhaustive 3.65M-date + 4,096-scenario verifier, and frozen v0.2.2 cross-version oracle
moon run cmd/main --target js
moon run cmd/verify --target wasm-gc --release
node scripts/verify-cross-version.mjs --baseline v0.2.2 --target wasm-gc
node scripts/verify-cross-version.mjs --baseline v0.4.0 --target wasm-gc

# 4. Build MoonBit -> JS ESM bundle (debug & release), run 40 adversarial probes, and run benchmarks
node scripts/build-web.mjs --debug && node scripts/check-bridge.mjs && node scripts/check-lab.mjs
node scripts/check-maze.mjs
node scripts/build-web.mjs --release && node scripts/check-bridge.mjs && node scripts/check-lab.mjs
node scripts/check-maze.mjs
node scripts/export-maze.mjs
moon run cmd/bench --target js --release
node scripts/bench.mjs
moon run cmd/bench_schedule --target js --release
moon run cmd/bench_pages --target js --release
node scripts/bench-rewind.mjs --workload fork --baseline v0.4.0

# 5. Verify mooncakes.io package manifest and launch the interactive browser micro-sandbox
node scripts/check-package.mjs
node scripts/check-archive.mjs
node scripts/serve-web.mjs
# Open http://127.0.0.1:4173/ in your browser
```

---

## Scope, Limitations & Roadmap

- **Client-side save contract**: Validation guarantees structural, version, rule consistency, deterministic replay, and sound necessary-condition screening for chronological/rewind bounds (not a complete proof of full historical reachability for arbitrary tampered saves); competitive online anti-cheat requires server-authoritative counters and signatures.
- **CI runner coverage**: `ubuntu-latest` and `windows-latest` run automatically on every push/PR; `macos-latest` is kept as manual `workflow_dispatch` to avoid free-tier queue cancellations.
- **Remaining work**: A generic JSON codec toolkit beyond the existing story-specific codecs. Branch storage, labels and merge policy stay with the host.
- **长期计划 · 模块化重构**　保留现有引擎接口，逐步把日历、事件调度和状态快照拆成可独立使用的 MoonBit 包。

<details>
<summary>预计什么时候完成？</summary>

**下次一定。**

`GameTime::parse("下次")` → `None`

</details>

---

## Credits & Multi-AI Engineering Collaboration

- **Project Direction, Game Mechanics & Final Sign-Off**: `@linbei566`
- **[Codex](https://github.com/codex)** — 核心架构与性能优化、分钟跳转、周期调度、分支对比、温室调试页与回归验证
- **Gemini（Antigravity）** — 引擎核心与示例实现、高自由度微沙盒、网页桥接、前端持久化、自动化测试与基准工程
- **DeepSeek（Deepseek Harness）** — 独立参考模型黑盒模糊测试（10,240 组 / 53.2 万次随机操作）、极限历法边界挖掘与破坏性黑盒审计

---

## License

Licensed under the [Apache License 2.0](LICENSE) (OSI-approved).

# 接入指南 · Developer guide

[首页](../README.md) · [本地 ZIP](#用本地-zip-接入) · [自定义花园规则](#花园规则) · [分钟跳转](#minute-jumps-and-previews-v040) · [接口迁移](#migrating-from-v02x-to-v030)

## Install from Mooncakes

`timeline_engine` is a zero-dependency MoonBit library for deterministic game clocks, scheduled events and timeline replay. It targets JavaScript, Wasm, Wasm-GC and Native.

Run `moon add linbei566/timeline_engine@0.6.0` in your MoonBit module. Import the root package for timeline operations. The optional [`simulation` package](simulation.md) explores multiple choices one layer at a time. For a runnable example using the included greenhouse rules, follow the [quick start](../README.md#install--quick-start).

## 本地源码

本节使用 [v0.6.0 源码包](https://github.com/linbei566/timeline_engine/releases/download/v0.6.0/linbei566-timeline_engine-0.6.0.zip)。使用其他版本时，把依赖版本改成与解压后的 `engine/moon.mod` 一致。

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
import { "linbei566/timeline_engine@0.6.0", }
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

使用 Node.js 24，在 `engine/` 中运行以下命令。独立解压和作为 `moon.work` 成员时使用相同的命令。

```sh
node scripts/build-web.mjs --release
node scripts/check-wasm.mjs
node scripts/export-maze.mjs
node scripts/check-package.mjs
```

构建脚本从本次编译的产物清单定位网页桥接文件。在生成目录中创建缺失的 `web/gen/.moonignore`，避免再次打包时夹带网页产物。已有的自定义忽略规则会原样保留。

在当前仓库根目录运行 `node scripts/build-web.mjs --release` 后，可直接打开 `_build/acceptance.html` 离线体验一分钟验收。它使用独立的 MoonBit JS 模块。也可以执行 `node scripts/serve-web.mjs`，打开[一分钟验收](http://127.0.0.1:4173/acceptance.html)、[迷宫](http://127.0.0.1:4173/maze.html)、[温室](http://127.0.0.1:4173/lab.html)或[班级时间胶囊](http://127.0.0.1:4173/)。后面三个页面优先使用 Wasm-GC，初始化失败后使用 JavaScript。离线版由 `export-maze.mjs` 生成，两份单文件各自包含迷宫与温室。详见[指定后端与性能对照](web-backends.md)。

### 本地准备发布文件

运行 `node scripts/check-archive.mjs --stage`，通过解压重建、文档示例和工作区复测后，终端会打印新目录的位置。当前源码会生成源码 ZIP、三份离线 HTML（含 `acceptance.html`）和 `SHA256SUMS.txt`。清单校验这四个文件。原始报告和提示词不在交付目录内。此命令不会上传或发布。

在 Release 构建和离线导出后执行 `node scripts/check-privacy.mjs`，检查包清单、网页、离线页面和嵌入模块。归档自检还会对解压后的文件逐项检查，Pages 部署会检查待上传目录。脚本只报告文件、行号和问题类别。发布前还应人工检查截图、文字和提交署名。脚本无法判断所有自由文本中的身份信息，也不扫描远端历史。

## 花园规则

The example below starts from an empty garden. Jump past the bloom check, rewind to water the garden, then compare the two outcomes. The world changes, but the character remembers both observations.

In a separate test package, place this import in `moon.pkg`. Save the next block as `garden_test.mbt` and run `moon test garden_test.mbt --target js`.

```text
import { "linbei566/timeline_engine" @timeline_engine, } for "test"
```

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

  // 1. The dry garden is remembered after the jump.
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

[搜索与追踪](planning.md#在自己的世界中搜索)和[惰性日程](scheduling.md#惰性周期)沿用这个示例的规则。

## Explore multiple timelines (v0.5.0)

Import `"linbei566/timeline_engine/simulation" @sim` in your `moon.pkg` for stepwise breadth-first exploration. The base package works independently. Each call to `step()` advances one layer of choices, so you can pause between layers, inspect outcomes, and reconstruct a path. One layer represents one operation. Its duration depends on the host rules.

- [Simulation API and example](simulation.md) · [Maze rules](../examples/maze/movement.mbt) · [Greenhouse comparison](../web_bridge/lab_search.mbt)
- Use a state key only when merging equal keys preserves the question you want to answer. The maze keeps the first arrival per state. The greenhouse retains every start time.

Version 0.5.2 also supports arrival-time order, top-k terminal scores and optional replay from sparse snapshots. Run `moon run cmd/routes --target js --release` from the repository root for a [worked example](routes.md).

Version 0.6.0 adds [observations and persistent memories](informed.md), [minimum rewrites](rewrite.md), [story verification](verification-report.md) and [checkpoint restoration](progress.md). Run `moon run cmd/capsule --target js --release` for a complete story, or `node scripts/check-progress.mjs` for a two-process example.

## JSON saves (v0.5.1)

Import `"linbei566/timeline_engine/save_json" @saves` in your package. With `ToJson` and `FromJson` on both action and memory types, call `@saves.encode(engine.save())` and `@saves.decode(raw)`. Pass the decoded value to `TimelineEngine::load` with the trusted rules and schedules. Existing payload formats can use `encode_with` and `decode_with` instead. See the [tested example and limits](save-json.md).

## Counterfactual plans and event traces (v0.5.0)

- `search_plan(decide, max_steps=..., max_depth=...)` explores choices in host order. A found plan can be replayed with `try_plan(steps)` on an isolated branch. A budget cutoff and an exhausted candidate tree have separate results.
- `trace_events()` reconstructs events on demand. `first_event_difference(other)` finds the first difference in ID, time or summary, even if both branches fired exactly the same IDs. [Greenhouse implementation](../web_bridge/lab_search.mbt)
- Forks share immutable histories until a write. `PagedArray[T]` supports large worlds with local edits. `set_checkpoint_work_limit(Some(64))` counts both actions and events after enabling acceleration. Existing save format and default checkpoint cadence still apply.

## Lazy schedules and independent branches (v0.4.0)

Pass `recurring_rules=[rule]` at start and load to seek directly to the first eligible occurrence. Use `dynamic_revision=Some(key)` only when equal keys guarantee an unchanged dynamic schedule, including payloads. Leaving the key out keeps the default re-query after every transition.

`game.fork()` returns a separate session with the same clock, history, memories and spent quota. `game.diff(branch)` compares typed worlds, the common action prefix, differing action suffixes and event IDs without spending a jump. See the [contracts, measurements and tests](scheduling.md).

## Minute jumps and previews (v0.4.0)

To exercise the optional preview, append the helper below to `garden_test.mbt`. Add `preview_example(rules, static_schedule)` inside the garden test before its first jump.

The greenhouse checks soil moisture at noon. Opening the valve takes five minutes.
With events first, starting at **11:55** misses the check. Rewind and start at
**11:54** to see the plant survive. Try the [executable example](../examples/greenhouse/greenhouse_test.mbt)
with `moon test examples/greenhouse/greenhouse_test.mbt --target js`.

```moonbit nocheck
///|
/// Call this helper from the garden test with the same rules and schedule.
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

[Implementation notes](DESIGN.md#minute-jumps) · [Reproduce the long-history benchmark](rewind-benchmark.md)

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

## Scope and limitations

- **Client-side save contract**: Validation guarantees structural, version, rule consistency, deterministic replay, and sound necessary-condition screening for chronological/rewind bounds (not a complete proof of full historical reachability for arbitrary tampered saves); competitive online anti-cheat requires server-authoritative counters and signatures.
- Pushes to `main` and pull requests run CI on `ubuntu-latest`, `windows-latest` and `macos-latest` automatically. Ubuntu also runs the independent review suites and browser checks.
- Use [save_json](save-json.md) to encode and decode v2 saves. Your application chooses where to store a branch and how to label or merge it.

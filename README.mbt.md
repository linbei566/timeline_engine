# timeline_engine (MoonBit)

A zero-dependency, deterministic **game-clock and timeline causality replay engine** written in [MoonBit](https://www.moonbitlang.com/), targeting JavaScript (ESM), WebAssembly (`wasm` / `wasm-gc`), and native backends.

It is designed for time-travel narrative games, multi-day life simulations, and management games that need **calendar-date and opt-in minute jumps, deterministic backward truncation & replay, high-density static + dynamic event scheduling, isolated data lifetimes, and browser-ready JS interop**.

> **Deep-Dive Docs**: [Architecture, Core Techniques & Trade-offs (`docs/DESIGN.md`)](docs/DESIGN.md) · [Verification Harness, Multi-Round AI Red-Team Log & Benchmarks (`docs/VERIFICATION.md`)](docs/VERIFICATION.md)

**MoonBit 黑客松** · [申报目标、交付对照与三个场景的验收结果](#hackathon-deliverables)

### 温室时间线实验室 · 源码版

同一棵植物，分支 A 在 11:55 开始浇水，分支 B 提早 1 分钟。点选一条分支，拖动时钟，预览会撤销哪些行动，再试着改变结果。页面直接调用 MoonBit 引擎，可对照两条独立历史，也能在本机实测一万次行动。

```sh
node scripts/build-web.mjs --release
node scripts/serve-web.mjs
# http://127.0.0.1:4173/lab.html
```

![Greenhouse timeline debugger showing a one-minute fork](docs/lab-preview.png)

[周期调度与分支接口](docs/scheduling.md) · [MoonBit 演示代码](web_bridge/lab.mbt) · [原班级沙盒预览](docs/demo-preview.png)

---

## Install & Quick Start

Add the package from [`mooncakes.io`](https://mooncakes.io/docs/linbei566/timeline_engine):

```bash
moon add linbei566/timeline_engine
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

## Lazy schedules and independent branches (unreleased)

Pass `recurring_rules=[rule]` at start and load to seek directly to the first eligible occurrence. Use `dynamic_revision=Some(key)` only when equal keys guarantee an unchanged dynamic schedule, including payloads. Leaving the key out keeps the default re-query after every transition.

`game.fork()` returns a separate session with the same clock, history, memories and spent quota. `game.diff(branch)` compares typed worlds, the common action prefix, differing action suffixes and event IDs without spending a jump. See the [contracts, measurements and tests](docs/scheduling.md).

## Minute jumps and previews (unreleased)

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
- **Pure Core, Zero Domain Hardcoding**: Root package (`calendar.mbt`, `types.mbt`, `static_events.mbt`, `recurrence.mbt`, `replay.mbt`, `acceleration.mbt`, `engine.mbt`, `jump.mbt`, `save_load.mbt`, `schedule.mbt`, `recurrence_seek.mbt`, `branch.mbt`) knows only time, actions, scheduled events, memories, observations, and pluggable policies. Swapping story modules requires **0 changes** to core source.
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

### 申报目标与实际交付

本项目申报 MoonBit 工具库方向。三个申报场景共用同一套时间线引擎，剧情、经营规则和结算条件都在示例模块中定义。

| 申报目标 | 可验证的行为 | 实现与测试 |
| --- | --- | --- |
| 游戏公历与时钟 | 校验闰年和非法日期，跳转日期时保留时分，分段推进时累计不足一分钟的秒数。 | [公历](calendar.mbt) · [时钟测试](engine_test.mbt) |
| 行动记录与事件调度 | 跨日推进只结算经过的事件，策略决定同分钟行动与事件的先后顺序。 | [调度与重放](replay.mbt) · [顺序测试](engine_test.mbt) |
| 回溯与三层数据隔离 | 回溯时截断失效行动并重算世界，角色保留本次人生的记忆。网页端单独保存跨档攻略，读档不会覆盖它。 | [引擎](engine.mbt) · [攻略存储](web/guide_store.js) · [跨档测试](scripts/check-bridge.mjs) |
| 操作失败时原子回滚 | 改日期或执行耗时行动时先试算。若规则拒绝操作，时钟、世界和跳转次数保持不变。 | [事务实现](engine.mbt) · [回滚测试](engine_test.mbt) |
| 存档读写与历史复核 | 读档时核对版本、跳转配额和策略，重放行动并检查历史约束。校验只覆盖部分可证明不可达的状态。 | [读档校验](save_load.mbt) · [边界测试](v030_test.mbt) |
| 网页接入、自动化验证与发包 | 网页通过 JS ESM 调用 MoonBit。CI 在多个后端运行测试，开发者可从 mooncakes.io 安装核心库。 | [JS 桥接](web_bridge/bridge.mbt) · [CI](.github/workflows/stable_check.yml) · [安装包](https://mooncakes.io/docs/linbei566/timeline_engine) |

### 三个申报场景的验收结果

| 场景与回归测试 | 第一次结算 | 回到过去改变选择后 |
| --- | --- | --- |
| [时间胶囊](examples/time_capsule/time_capsule_test.mbt) | 角色问出答案后回溯。聊天记录消失，角色仍记得答案。封存“苹果”并打赌，2026 年同桌欠主角一瓶可乐。 | 改为封存“梨”，再到同一天，主角反欠同桌一瓶可乐。 |
| [温室浇水](examples/greenhouse/greenhouse_test.mbt) | 第 1 天未开阀，跳到第 3 天，植物枯萎。 | 回到第 1 天开阀，再跳到第 3 天，植物存活。 |
| [小卖部账本](examples/shop_ledger/shop_ledger_test.mbt) | 提价后未补货，第 10 天扣租后现金余额为 **−50**。 | 回到第 3 天调价并补货，同一结算期末现金余额为 **320**。 |

**本轮新增** · [分钟跳转与只读预览](jump.mbt)支持在同一天内回拨。温室案例展示了开阀相差一分钟如何改变结局。[长历史基准](docs/rewind-benchmark.md)给出 12,000 条行动与 12,000 个事件下的实测和复现命令。

**申报范围外的扩展**包括[增量推进与回溯检查点](acceleration.mbt)、[静态事件索引](static_events.mbt)、[周期事件生成](recurrence.mbt)和[记忆分桶去重](replay.mbt)。第四个示例[班级沙盒](examples/class_sandbox/class_sandbox_test.mbt)演示了玩家如何通过聊天改变未来事件。可按[复现步骤](#reproducible-commands)运行测试和网页演示。

---

## Verified Usage Scenarios (All 4 Implemented & Tested)

All four example modules live under `examples/` and plug into the exact same unmodified core library:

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

---

## Verification & Performance Snapshot

Full reproducible methodology, commit-anchored audit trace, raw logs, and detailed benchmark tables live in [`docs/VERIFICATION.md`](docs/VERIFICATION.md) and [`docs/evidence/audit-trace.md`](docs/evidence/audit-trace.md).

- **Released v0.3.2 multi-target test suite**: **82/82** passing across `js`, `wasm`, and `wasm-gc` (and `native` verified in pinned-toolchain Linux/Windows/macOS CI & clean Debian/Ubuntu GCC environments) under `moon check --deny-warn` with 0 warnings — including Direction A whitebox calendar guards, optional deep-clone `A/E/M` isolation, optional bucket-indexed `memory_key` deduplication (expected `O(1)` under good key distribution, exact `Eq` collision fallback) across `start`/`try_start`/`load`/`act`/`observe`, uniform read-only `W` callback isolation & deferred failed-transaction telemetry (including failed `observe()`), mutating-estimator checkpoint isolation & fail-closed negative budget guards, Direction E2 zero-double-replay counter proofs, Direction B no-batching, runtime duplicate/collision rollback & optional `max_events_per_minute` termination guards, start/completion canonical payload & duration idempotency, disjoint sequence-gap / `ApplyAtStart` / multi-day locked-HH:MM (2/3/4/5-day + waiting 1-jump controls) / `max_date` / single-day necessary-condition screening & duplicate-memory save checks, `StepReport` array isolation, `FiredTracker` copy-free Frontier delta overlay, Direction C weekday & fail-fast recurrence tests, frozen `v0.2.2` save compatibility, raw unpaired UTF-16 surrogate decode & scalar synthesis guards, host-anchored sandbox load, and the **1,000-event 4-split 16-policy Random Event-Source Migration Differential Test** with random cache destruction.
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
├── branch.mbt                     # Isolated session fork and typed TimelineDiff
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
├── CHANGELOG.md                   # User-facing release history & upgrade notes (v0.1.0 .. v0.3.2)
├── docs/
│   ├── DESIGN.md                  # Architecture, causality invariants, static-index iron laws, and explicit trade-offs
│   ├── VERIFICATION.md            # Verification harness, multi-round AI red-team log, and benchmark tables
│   ├── evidence/                  # Raw captured harness/benchmark logs & commit-anchored audit-trace.md
│   └── demo-preview.png           # Interactive browser micro-sandbox screenshot
├── examples/
│   ├── class_sandbox/             # Scenario 1: High-Freedom 2012 Class Time Capsule Micro-Sandbox (Web Demo engine)
│   ├── time_capsule/              # Scenario 2: Classic Time Capsule + JSON codec + 0.1->0.2 migrator + frozen v0.2.2 test
│   ├── greenhouse/                # Scenario 3: Greenhouse Watering (static_events) + tests
│   └── shop_ledger/               # Scenario 4: Management Cashflow Replay (generate_recurring_events + static_events) + tests
├── cmd/
│   ├── main/                      # Headless CLI demo (runs without browser)
│   ├── verify/                    # Reproducible exhaustive 3.65M-date calendar + 4,096-scenario/262k-step differential harness
│   ├── bench_schedule/            # 100-year calendar and a changing 2,048-event schedule
│   ├── bench_rewind/              # Long-prefix rewind and forward benchmark
│   └── bench/                     # Reproducible 3-round interleaved history (500/2k/10k) + event-density (1k/5k) benchmarks
├── web_bridge/                    # MoonBit foreign_library ESM bridge (tc_* + sb_*) + target-conditional JS type guards
├── web/                           # High-Freedom 2012 Class Sandbox HTML/CSS/JS UI + ESM package.json + Layer 3 guide_store.js
├── scripts/
│   ├── build-web.mjs              # Compiles MoonBit -> JS (--debug / --release) and syncs to web/gen/
│   ├── check-bridge.mjs           # 40 automated adversarial probes (29 legacy tc_* + 11 v0.3 class_sandbox & guide probes)
│   ├── verify-cross-version.mjs   # Frozen git tag v0.2.2 vs HEAD 768-scenario / 49,152-step SHA-256 differential verifier
│   ├── bench-rewind.mjs           # Same workload on a local baseline commit and the working tree
│   ├── bench.mjs                  # Reproducible latency & scaling benchmark suite
│   └── serve-web.mjs              # Path-traversal-hardened local HTTP server for web/
└── .github/workflows/
    └── stable_check.yml           # Pinned-toolchain CI (1.0.0-rc3+59b6157b9): tests, cmd/verify, v0.2.2 diff & bridge probes
```

---

## Reproducible Commands

Requires [MoonBit CLI](https://www.moonbitlang.com/download/) and Node.js 18+.

```bash
# 1. Check formatting, public interfaces, and strict zero-warning compilation
moon fmt
moon info
moon check --deny-warn

# 2. Run all unit tests (core + all 4 example scenarios = 82/82)
moon test --target js --release
moon test --target wasm-gc --release
moon test --target wasm
# On machines with a C compiler (gcc/clang), also run:
# moon test --target all --release

# 3. Run the headless CLI demo, exhaustive 3.65M-date + 4,096-scenario verifier, and frozen v0.2.2 cross-version oracle
moon run cmd/main --target js
moon run cmd/verify --target wasm-gc --release
node scripts/verify-cross-version.mjs --baseline v0.2.2 --target wasm-gc

# 4. Build MoonBit -> JS ESM bundle (debug & release), run 40 adversarial probes, and run benchmarks
node scripts/build-web.mjs --debug && node scripts/check-bridge.mjs && node scripts/check-lab.mjs
node scripts/build-web.mjs --release && node scripts/check-bridge.mjs && node scripts/check-lab.mjs
moon run cmd/bench --target js --release
node scripts/bench.mjs
moon run cmd/bench_schedule --target js --release

# 5. Verify mooncakes.io package manifest and launch the interactive browser micro-sandbox
moon package --list
node scripts/serve-web.mjs
# Open http://127.0.0.1:4173/ in your browser
```

---

## Scope, Limitations & Roadmap

- **Client-side save contract**: Validation guarantees structural, version, rule consistency, deterministic replay, and sound necessary-condition screening for chronological/rewind bounds (not a complete proof of full historical reachability for arbitrary tampered saves); competitive online anti-cheat requires server-authoritative counters and signatures.
- **CI runner coverage**: `ubuntu-latest` and `windows-latest` run automatically on every push/PR; `macos-latest` is kept as manual `workflow_dispatch` to avoid free-tier queue cancellations.
- **Remaining work**: A generic JSON codec toolkit beyond the existing story-specific codecs. Branch storage, labels and merge policy stay with the host.

---

## Credits & Multi-AI Engineering Collaboration

- **Project Direction, Game Mechanics & Final Sign-Off**: `@linbei566`
- **[Codex](https://github.com/codex)** — 核心架构与性能优化、分钟跳转、周期调度、分支对比、温室调试页与回归验证
- **Gemini（Antigravity）** — 引擎核心与示例实现、高自由度微沙盒、网页桥接、前端持久化、自动化测试与基准工程
- **DeepSeek（Deepseek Harness）** — 独立参考模型黑盒模糊测试（10,240 组 / 53.2 万次随机操作）、极限历法边界挖掘与破坏性黑盒审计

---

## License

Licensed under the [Apache License 2.0](LICENSE) (OSI-approved).

# timeline_engine (MoonBit)

A zero-dependency, deterministic **game-clock and timeline causality replay engine** written in [MoonBit](https://www.moonbitlang.com/), targeting JavaScript (ESM), WebAssembly (`wasm` / `wasm-gc`), and native backends.

It is designed for time-travel narrative games, multi-day life simulations, and management games that need **calendar-date jumping, deterministic backward truncation & replay, isolated data lifetimes, and browser-ready JS interop**.

> **Deep-Dive Docs**: [Architecture, Core Techniques & Trade-offs (`docs/DESIGN.md`)](docs/DESIGN.md) · [Verification Harness, Multi-Round AI Red-Team Log & Benchmarks (`docs/VERIFICATION.md`)](docs/VERIFICATION.md)

![Interactive Web Demo Preview](docs/demo-preview.png)

---

## Install & Quick Start

Add the package from [`mooncakes.io`](https://mooncakes.io/docs/linbei566/timeline_engine):

```bash
moon add linbei566/timeline_engine
```

Import `"linbei566/timeline_engine"` in your `moon.pkg` and plug any pure domain state into `StoryRules`:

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
    scheduled_events: fn(_) {
      [{ id: "noon_check", at: check_at, payload: NoonCheck, }]
    },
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

  guard @timeline_engine.TimelineEngine::try_start(rules) is Ok(eng) else {
    fail("invalid rules")
  }
  // Optional v0.2.0 Incremental Frontier + Bounded Checkpoints acceleration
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

## Core Design: Three Data Lifetimes

| Layer | Examples | Rewind to an Earlier Date | Load an Older Save |
| --- | --- | --- | --- |
| **Layer 1: Current World** | Chat logs, items, plant moisture, cash ledger, sealed notes | Rebuilt deterministically from origin + retained actions (`effective_time <= target`) | Restored from save |
| **Layer 2: Run Memory & Quota** | Character memories, companion memories, jump count | Preserved intact; never mutated during backward replay | Restored to saved snapshot |
| **Layer 3: Cross-Save Guide** | Witnessed branches & parent-child paths | Managed by host outside engine; accumulates forever | Never overwritten by loading old saves; engine rules never read it |

### Key Guarantees
- **Pure Core, Zero Domain Hardcoding**: Root package (`calendar.mbt`, `types.mbt`, `replay.mbt`, `acceleration.mbt`, `engine.mbt`, `save_load.mbt`) knows only time, actions, scheduled events, memories, observations, and pluggable policies. Swapping story modules requires **0 changes** to core source.
- **O(1) Gregorian Calendar Math**: Strict leap-year and invalid-date validation (`2024-02-29` ok, `2026-02-29` / `2020-02-30` rejected via `CalendarDate::new`, `GameTime::new`, `is_valid`, and checked `try_*` arithmetic; legacy unchecked helpers are deprecated), calendar-date jump preserving `HH:MM`, explicit minute advancement, and sub-minute `carry_seconds` accumulation for real-time embedded minigames. (Note: calendar arithmetic is O(1); timeline replay cost scales with retained actions and scheduled events traversed.)
- **Event vs. Observation Separation**: Forward advancement and full replay share the same unclamped `Int64` epoch-minute monotonic event watermark with O(1) hash-set fired tracking, preserving same-minute observed order (`after_minute_events`) and preventing dynamically added past events from firing retroactively (even at `9999-12-31 23:59`). Read-only `observe()` lets a player witness outcomes without advancing time or polluting action history.
- **Opt-In Incremental Frontier + Bounded Checkpoints (`v0.2.0`)**: Call `enable_acceleration(AccelerationOptions::new(clone_world_deep, ...))` to activate runtime-only Incremental Frontier advancement (0 historical action re-execution on forward `act`, `advance_minutes`, `jump_to_date`, `view`, `world_snapshot`, `observe`) plus bounded near-dense/far-sparse frozen checkpoints (with optional `estimate_world_size` + `memory_budget` eviction). Strict four-way world ownership (`Checkpoint` ≠ `Frontier` ≠ `scratch` ≠ `view`) guarantees zero mutable-reference leakage, uncommitted failed jumps never prune cached checkpoints, `SaveData` stays lightweight (`format_version = 2`), and `disable_acceleration()` reverts seamlessly to pure uncached full replay.
- **Lightweight Epoch-Aware Reads (`v0.2.0`)**: Alongside full `view()`, use O(1) `clock_status()`, `world_snapshot()`, `recent_actions(limit)`, and rewind-aware `actions_since(known_epoch, after_seq)` (`Appended` vs `FullResync`) to avoid copying full action/event/memory history on high-frequency UI updates.
- **Strict Causality & Isolation Contract**: Replay invokes `apply_action(world, record)` using canonical payloads frozen inside `ActionRecord`, with **no access to Layer 2 memories**, no duplicate jump deductions, and no side effects. `view()`, `world_snapshot()`, `observe()`, `act()`, `advance_minutes()`, and transactional `jump_to_date()` operate on isolated world copies so in-place callback mutations or external edits to returned world views cannot corrupt engine state. Rule callbacks (`scheduled_events`, `observe_world`, `can_arrive`, `collect_live_memories`) must be read-only on `W`, emit unique event `id`s per distinct occurrence, and use immutable value types for `A` and `M`. Use `TimelineEngine::try_start(rules)` to validate external bounds/quotas upfront, and `active_action_count()` / `memory_count()` for O(1) metadata reads.
- **Transactional Jumps & Completion Re-Validation**: `jump_to_date()` dry-runs bounds, quota, world simulation, and story arrival checks (`can_arrive`) before committing; timed actions re-validate preconditions at completion time after intervening events settle so actions overlapping deadlines cannot overwrite settled outcomes.
- **Pluggable Edge Policies (`EnginePolicy`)**: Same-minute ordering (`AutoEventsFirst` / `ActionsFirst`), same-day jump (`NoOp` / `Reject`), before-origin handling (`Unreachable` / `ClampToOrigin`), and action timing (`ApplyAtCompletion` / `ApplyAtStart`).
- **Versioned Save Envelopes (`SaveData`, `format_version = 2`)**: Anchors validation to trusted host rules (binding `max_jumps` and `policy`, rejecting forged `after_minute_events` flags, verifying canonical `committed_payload == rec.payload`, validating `format_version`, `story_id`, `rules_version`, `next_seq >= 1`, calendar validity, and re-validating every replayed historical action against its contemporaneous world state). `EngineError::to_message()` provides consistent human-readable diagnostics. Older `format_version = 1` saves are explicitly rejected with `SaveVersionMismatch`. Note: pure client-side save validation enforces **structural and causal self-consistency** (preventing corruption and impossible states), not server-authoritative anti-cheat.

---

## Comparison with Existing `mooncakes.io` Packages

Before designing this library, existing ecosystem packages on [mooncakes.io](https://mooncakes.io/) were surveyed:

- **`moonrockz/eventing`** (and storage adapters): Pure functional backend event-sourcing primitives (deciders/views/upcasters), without a discrete game calendar clock, date-rewinding truncation replay, or multi-lifetime memory isolation.
- **`moonbitstack/moonstate`**: Durable workflow/agent state graphs (checkpoints/interrupts/resume), not chronological event-interval simulation or timeline rewind.
- **`moonbitstack/moondate`**: Wall-clock timestamp parsing (RFC 3339, cron, time zones), without game-time simulation or sub-minute carry accumulators.
- **`moonbitstack/moongame`**: ECS rendering/physics game engine, not a narrative/simulation temporal causality runtime.

`timeline_engine` fills the gap for a **standalone, deterministic temporal causality & rewind core** that compiles cleanly to browser ESM and Wasm.

---

## Verified Usage Scenarios (All Implemented & Tested)

All three example modules live under `examples/` and plug into the exact same unmodified core library:

1. **Interactive Fiction / Time-Travel Choice Rewriting** (`examples/time_capsule`)
   - **Who uses it**: Narrative or adventure game developers building time-loop / date-jump puzzles.
   - **Inputs**: Calendar jumps (2012 ↔ 2026), timed dialogue actions (asking favorite food, writing/sealing a capsule, placing a bet), read-only `observe(OpenCapsule)`, and JSON A/B saves.
   - **Verified results**: Rewinding erases world chat/capsule state while keeping character memory; changing the sealed answer flips the 2026 outcome; causality isolation guarantees memory alone never alters the world without concrete actions; asking before sealing rejects same-timeline cheating while sealing before asking permits betting; A/B JSON saves round-trip cleanly and reject corrupted/mismatched saves safely.

2. **Life Simulation / Multi-Day Scheduled Settlement** (`examples/greenhouse`)
   - **Who uses it**: Farming, pet-care, or daily-life simulation games with multi-day automated ticks.
   - **Inputs**: Opening/closing an irrigation valve, waiting hours, jumping across multi-day scheduled moisture/settlement events (including landing on the exact settlement minute `12:00`).
   - **Verified results**: Skipping straight to Day 3 without watering wilts the plant; rewinding to Day 1, opening the valve, and jumping back to Day 3 yields a thriving plant while preserving the protagonist's memory of both outcomes—with **zero modifications** to core.

3. **Management Game / Deterministic Replay & Cashflow Auditing** (`examples/shop_ledger`)
   - **Who uses it**: Economy / tycoon game developers and players debugging multi-day balance sheets or replaying strategies.
   - **Inputs**: Daily inventory restocking, price changes, automated daily sales demand and Day-5 / Day-10 rent deductions.
   - **Verified results**: Over-pricing and skipping restock triggers Day-10 bankruptcy; rewinding to Day 3 to adjust price and restock recovers cashflow deterministically; repeating identical actions produces bit-identical ledger output—with **zero modifications** to core.

---

## Verification & Performance Snapshot

Full reproducible methodology, 6-round AI red-team / 3-way joint audit logs (30+ real issues found and locked into permanent regressions), and detailed `v0.1.0` vs `v0.2.0` benchmark tables live in [`docs/VERIFICATION.md`](docs/VERIFICATION.md).

- **Multi-Target Test Suite**: **55/55** passing across `native`, `js`, `wasm`, and `wasm-gc` (both debug & release) under `moon check --deny-warn` with 0 warnings, including an all-16-`EnginePolicy` 4-engine parity + **random cache destruction** fuzzer, memory-budget overflow & fallback-unit guards, and a 1,000-event dense settlement test.
- **Independent Oracles & Fuzzing**:
  - **10,240** fixed-seed random sequences (**532,466** paired operations across all 16 `EnginePolicy` combinations) against an independent reference scheduler with acceleration enabled: **0 failures**.
  - **300/300** bit-identical cross-version parity against the frozen **`v0.1.0` (`dd16504`)** release bundle (`frontier_hits=601`, `full_replays=0`).
- **Dual-Profile Adversarial Harness**: **29/29** bridge, acceleration hit/toggle/rewind resync, transactional save-bounds rollback, storage migration, multi-tab concurrency (including cloned `sessionStorage` duplicated tabs), wide-branch O(1) index, and static-server probes passing on both `--debug` and `--release` JS bundles.
- **Measured `v0.1.0` → `v0.2.0` Speedups (Interleaved 3-Round Medians, Node v24.16 / i7-14700HX, JS Release)**:
  - **Reproducible Compact Core (`moon run cmd/bench --target js --release`)**:
    - `N = 500` acts: `4.37 ms` → **`1.18 ms`** (**3.7×**); 100× `world_snapshot()`: `1.24 ms` → **`0.01 ms`** (**85.7×**).
    - `N = 2,000` acts: `53.46 ms` → **`4.52 ms`** (**11.8×**); 100× `world_snapshot()`: `4.60 ms` → **`0.01 ms`** (**511×**).
    - `N = 10,000` acts: `1,208.68 ms` → **`6.80 ms`** (**177.7×**, `0.0007 ms/act`); 100× `world_snapshot()`: `23.29 ms` → **`0.01 ms`** (**2,708×**); 90%/50%/25% rewinds hit checkpoints with **`full_replays = 0`**.
  - **Real `time_capsule` Bridge (`node scripts/bench.mjs`)**: Full 14-year dual-timeline causality loop reaches **`0.52 ms`** p50; 500-step full-JSON bridge improves ~**2.15×** under same-load interleaved A/B runs (dominated by per-step full JSON serialization of 1,000 chat messages + 500 actions, motivating the new `clock_status` / `world_snapshot` / `actions_since` APIs).
  - **1,000 dense same-minute scheduled events**: `6,458 ms` → **`107 ms`** advance / **`102 ms`** view (**60× faster**).
  - **O(1) Gregorian calendar jump + validation**: **3.65M ops/s** (`0.27 µs/op`); **4,000-memory JSON decode**: **8.90 ms** p50.

---

## Project Layout

```text
.
├── calendar.mbt                   # Core Gregorian CalendarDate / GameTime (O(1) epoch math + try_* checked APIs)
├── types.mbt                      # Core public types, EnginePolicy, StoryRules, SaveData, AccelerationOptions
├── replay.mbt                     # Deterministic event-window scheduling, monotonic watermark replay & load validator
├── acceleration.mbt               # Opt-in Incremental Frontier, bounded frozen checkpoints & overflow-free eviction
├── engine.mbt                     # TimelineEngine constructors, lightweight reads & live transitions (act/advance/jump)
├── save_load.mbt                  # Versioned SaveData export & validated session restoration
├── engine_test.mbt                # Core domain-agnostic black-box & red-team regression tests
├── docs/
│   ├── DESIGN.md                  # Architecture, causality invariants, FFI guards, and explicit trade-offs
│   ├── VERIFICATION.md            # Verification harness, 6-round AI red-team log, and benchmark tables
│   └── demo-preview.png           # Interactive browser demo screenshot
├── examples/
│   ├── time_capsule/              # Scenario 1: Time Capsule + JSON save codec + 0.1->0.2 migrator + tests
│   ├── greenhouse/                # Scenario 2: Greenhouse Watering + tests
│   └── shop_ledger/               # Scenario 3: Management Cashflow Replay (64-bit ledger) + tests
├── cmd/
│   ├── main/                      # Headless CLI demo (runs without browser)
│   └── bench/                     # Reproducible 3-round interleaved core scaling benchmark (500/2k/10k)
├── web_bridge/                    # MoonBit foreign_library ESM bridge + target-conditional JS type guards
├── web/                           # Vanilla HTML/CSS/JS demo + modular Layer 3 guide/migration store (guide_store.js)
├── scripts/
│   ├── build-web.mjs              # Compiles MoonBit -> JS (--debug / --release) and syncs to web/gen/
│   ├── check-bridge.mjs           # 29 automated adversarial probes (bridge, acceleration toggle/hits, rollback, migration, concurrency, traversal)
│   ├── bench.mjs                  # Reproducible latency & scaling benchmark suite
│   └── serve-web.mjs              # Path-traversal-hardened local HTTP server for web/
└── .github/workflows/
    └── stable_check.yml           # CI: --deny-warn, untracked .mbti gate, all-target tests, debug & release bridge checks
```

---

## Reproducible Commands

Requires [MoonBit CLI](https://www.moonbitlang.com/download/) and Node.js 18+.

```bash
# 1. Check formatting, public interfaces, and strict zero-warning compilation
moon fmt
moon info
moon check --deny-warn

# 2. Run all unit tests (core + all 3 example scenarios)
moon test --target js --release
moon test --target wasm-gc --release
moon test --target wasm
# On machines with a C compiler (gcc/clang), also run:
# moon test --target all --release

# 3. Run the headless CLI demonstration
moon run cmd/main --target js

# 4. Build MoonBit -> JS ESM bundle (debug & release), run 29 adversarial probes, and run both benchmarks
node scripts/build-web.mjs --debug && node scripts/check-bridge.mjs
node scripts/build-web.mjs --release && node scripts/check-bridge.mjs
moon run cmd/bench --target js --release
node scripts/bench.mjs

# 5. Verify mooncakes.io package manifest and launch the interactive browser demo
moon package --list
node scripts/serve-web.mjs
# Open http://127.0.0.1:4173/ in your browser
```

---

## Scope, Limitations & Roadmap

- **Client-side save contract**: Validation guarantees structural, policy, and causal self-consistency for single-player / local games; competitive online anti-cheat requires server-authoritative counters and signatures.
- **CI runner coverage**: `ubuntu-latest` and `windows-latest` run automatically on every push/PR; `macos-latest` is kept as manual `workflow_dispatch` to avoid free-tier queue cancellations.
- **Planned for v0.3+**: Opt-in static/dynamic event source split for ultra-dense static schedules, built-in `RecurringRule` periodic event generator, and core-level timeline causality diff helper.

---

## Credits & Multi-AI Engineering Collaboration

- **Project Direction, Game Mechanics & Final Sign-Off**: `@linbei566`
- **阿吉（Codex）** — 核心架构设计、技术评审、独立审计与性能优化方案
- **哈基米（Gemini / Antigravity）** — 引擎核心与示例实现、网页桥接、前端持久化、自动化测试与基准工程
- **肥鱼（Codex / DeepSeek）** — 独立参考模型黑盒模糊测试（10,240 组 / 53.2 万次随机操作）、极限历法边界挖掘与架构评审

---

## License

Licensed under the [Apache License 2.0](LICENSE) (OSI-approved).

# timeline_engine (MoonBit)

A zero-dependency, deterministic **game-clock and timeline causality replay engine** written in [MoonBit](https://www.moonbitlang.com/), targeting JavaScript (ESM), WebAssembly (`wasm` / `wasm-gc`), and native backends.

It is designed for time-travel narrative games, multi-day life simulations, and management games that need **calendar-date jumping, deterministic backward truncation & replay, isolated data lifetimes, and browser-ready JS interop**.

> **Deep-Dive Docs**: [Architecture, Core Techniques & Trade-offs (`docs/DESIGN.md`)](docs/DESIGN.md) · [Verification Harness, Multi-Round AI Red-Team Log & Benchmarks (`docs/VERIFICATION.md`)](docs/VERIFICATION.md)

![Interactive Web Demo Preview](docs/demo-preview.png)

---

## Core Design: Three Data Lifetimes

| Layer | Examples | Rewind to an Earlier Date | Load an Older Save |
| --- | --- | --- | --- |
| **Layer 1: Current World** | Chat logs, items, plant moisture, cash ledger, sealed notes | Rebuilt deterministically from origin + retained actions (`effective_time <= target`) | Restored from save |
| **Layer 2: Run Memory & Quota** | Character memories, companion memories, jump count | Preserved intact; never mutated during backward replay | Restored to saved snapshot |
| **Layer 3: Cross-Save Guide** | Witnessed branches & parent-child paths | Managed by host outside engine; accumulates forever | Never overwritten by loading old saves; engine rules never read it |

### Key Guarantees
- **Pure Core, Zero Domain Hardcoding**: Root package (`calendar.mbt`, `engine.mbt`) knows only time, actions, scheduled events, memories, observations, and pluggable policies. Swapping story modules requires **0 changes** to core source.
- **O(1) Gregorian Calendar Math**: Strict leap-year and invalid-date validation (`2024-02-29` ok, `2026-02-29` / `2020-02-30` rejected via `CalendarDate::new`, `GameTime::new`, `is_valid`, and checked `try_*` arithmetic; legacy unchecked helpers are deprecated), calendar-date jump preserving `HH:MM`, explicit minute advancement, and sub-minute `carry_seconds` accumulation for real-time embedded minigames. (Note: calendar arithmetic is O(1); timeline replay cost scales with retained actions and scheduled events traversed.)
- **Event vs. Observation Separation**: Forward advancement and full replay share the same unclamped `Int64` epoch-minute monotonic event watermark with O(1) hash-set fired tracking, preserving same-minute observed order (`after_minute_events`) and preventing dynamically added past events from firing retroactively (even at `9999-12-31 23:59`). Read-only `observe()` lets a player witness outcomes without advancing time or polluting action history.
- **Strict Causality & Isolation Contract**: Replay invokes `apply_action(world, record)` using canonical payloads frozen inside `ActionRecord`, with **no access to Layer 2 memories**, no duplicate jump deductions, and no side effects. `view()`, `observe()`, `act()`, `advance_minutes()`, and transactional `jump_to_date()` operate on freshly rebuilt world copies so in-place callback mutations or external edits to returned world views cannot corrupt engine state. Rule callbacks (`scheduled_events`, `observe_world`, `can_arrive`, `collect_live_memories`) must be read-only on `W`, emit unique event `id`s per distinct occurrence, and use immutable value types for `A` and `M`. Use `TimelineEngine::try_start(rules)` to validate external bounds/quotas upfront, and `active_action_count()` / `memory_count()` for O(1) metadata reads without replaying the world.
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

Full reproducible methodology, 6-round AI red-team / 3-way joint audit logs (30+ real issues found and locked into permanent regressions), and detailed benchmark tables live in [`docs/VERIFICATION.md`](docs/VERIFICATION.md).

- **Multi-Target Test Suite**: **50/50** passing across `native`, `js`, `wasm`, and `wasm-gc` (both debug & release) under `moon check --deny-warn` with 0 warnings, including an all-16-`EnginePolicy`-combination randomized parity fuzzer and a 1,000-event dense settlement test.
- **Independent Reference Fuzzing**: Verified across **10,240** fixed-seed random sequences (**532,466** paired operations across all 16 `EnginePolicy` combinations) with **0 failures**.
- **Dual-Profile Adversarial Harness**: **27/27** bridge, transactional save-bounds rollback, storage migration, multi-tab concurrency (including cloned `sessionStorage` duplicated tabs), wide-branch O(1) index, and static-server probes passing on both `--debug` and `--release` JS bundles.
- **Compact Zero-Dependency Footprint**: `wasm-gc --release` CLI is **26.2 KiB** (`26,853 B`), `wasm --release` is **38.2 KiB**, and the full browser ESM bridge with JSON save codec + transactional bounds guard + migrator is **598.6 KiB**.
- **Measured Throughput (`node scripts/bench.mjs` & dense-event suite, Node v24.16 / i7-14700HX)**:
  - O(1) Gregorian calendar jump + validation: **1,787,265 ops/s** (`0.56 µs/op`)
  - Full 14-year dual-timeline causality loop (16 ops, 2 rewinds, 2 jumps to 2026): **1.80 ms** p50
  - 1,000 dense same-minute scheduled events: **107 ms** advance / **102 ms** view (60× faster after O(1) `fired_set` optimization)
  - O(n) memory deduplication & JSON save import (4,000 unique memories, 175 KiB): **25.9 ms** p50
  - Full-replay action scaling: `<= 200` actions stays `< 4 ms/act`; `500` actions reaches `14.4 ms/act` (motivating immutable Checkpoint caching in v0.2).

---

## Project Layout

```text
.
├── calendar.mbt                   # Core Gregorian CalendarDate / GameTime (O(1) epoch math + try_* checked APIs)
├── engine.mbt                     # Core generic TimelineEngine, EnginePolicy, SaveData, deterministic replay
├── engine_test.mbt                # Core domain-agnostic black-box & red-team regression tests
├── docs/
│   ├── DESIGN.md                  # Architecture, causality invariants, FFI guards, and explicit trade-offs
│   ├── VERIFICATION.md            # Verification harness, 6-round AI red-team log, and benchmark tables
│   └── demo-preview.png           # Interactive browser demo screenshot
├── examples/
│   ├── time_capsule/              # Scenario 1: Time Capsule + JSON save codec + 0.1->0.2 migrator + tests
│   ├── greenhouse/                # Scenario 2: Greenhouse Watering + tests
│   └── shop_ledger/               # Scenario 3: Management Cashflow Replay (64-bit ledger) + tests
├── cmd/main/                      # Headless CLI demo (runs without browser)
├── web_bridge/                    # MoonBit foreign_library ESM bridge + target-conditional JS type guards
├── web/                           # Vanilla HTML/CSS/JS demo + modular Layer 3 guide/migration store (guide_store.js)
├── scripts/
│   ├── build-web.mjs              # Compiles MoonBit -> JS (--debug / --release) and syncs to web/gen/
│   ├── check-bridge.mjs           # 27 automated adversarial probes (bridge, rollback, migration, concurrency, traversal)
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

# 4. Build MoonBit -> JS ESM bundle (debug & release), run 27 adversarial probes, and benchmark
node scripts/build-web.mjs --debug && node scripts/check-bridge.mjs
node scripts/build-web.mjs --release && node scripts/check-bridge.mjs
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
- **Planned for v0.2**: Immutable periodic Checkpoint caching for O(1) incremental forward replay on 1,000+ action timelines, built-in `RecurringRule` periodic event generator, and core-level timeline causality diff helper.

---

## License

Licensed under the [Apache License 2.0](LICENSE) (OSI-approved).

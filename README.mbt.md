# timeline_engine (MoonBit)

A zero-dependency, deterministic **game-clock and timeline causality replay engine** written in [MoonBit](https://www.moonbitlang.com/), targeting JavaScript (ESM), WebAssembly (`wasm` / `wasm-gc`), and native backends.

It is designed for time-travel narrative games, multi-day life simulations, and management games that need **calendar-date jumping, deterministic backward truncation & replay, isolated data lifetimes, and browser-ready JS interop**.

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
- **Event vs. Observation Separation**: Forward advancement and full replay share the same monotonic event watermark semantics, preserving same-minute observed order (`after_minute_events`) and preventing dynamically added past events from firing retroactively. Read-only `observe()` lets a player witness outcomes without advancing time or polluting action history.
- **Strict Causality & Isolation Contract**: Replay invokes `apply_action(world, record)` using inputs frozen inside `ActionRecord`, with **no access to Layer 2 memories**, no duplicate jump deductions, and no side effects. `view()`, `observe()`, `act()`, `advance_minutes()`, and transactional `jump_to_date()` operate on freshly rebuilt world copies so in-place callback mutations or external edits to returned world views cannot corrupt engine state. Generic `Action` (`A`) and `Memory` (`M`) payloads are expected to be immutable value types (as in all built-in examples); engine clones top-level containers across API boundaries.
- **Transactional Jumps & Completion Re-Validation**: `jump_to_date()` dry-runs bounds, quota, world simulation, and story arrival checks (`can_arrive`) before committing; timed actions re-validate preconditions at completion time after intervening events settle so actions overlapping deadlines cannot overwrite settled outcomes.
- **Pluggable Edge Policies (`EnginePolicy`)**: Same-minute ordering (`AutoEventsFirst` / `ActionsFirst`), same-day jump (`NoOp` / `Reject`), before-origin handling (`Unreachable` / `ClampToOrigin`), and action timing (`ApplyAtCompletion` / `ApplyAtStart`).
- **Versioned Save Envelopes (`SaveData`, `format_version = 2`)**: Anchors validation to trusted host rules (binding `max_jumps` and `policy`, rejecting forged `after_minute_events` flags, validating `format_version`, `story_id`, `rules_version`, `next_seq >= 1`, calendar validity, and re-validating every replayed historical action against its contemporaneous world state). Older `format_version = 1` saves are explicitly rejected with `SaveVersionMismatch`. Note: pure client-side save validation enforces **structural and causal self-consistency** (preventing corruption and impossible states), not server-authoritative anti-cheat.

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

## Project Layout

```text
.
├── calendar.mbt                   # Core Gregorian CalendarDate / GameTime (O(1) epoch math)
├── engine.mbt                     # Core generic TimelineEngine, EnginePolicy, SaveData
├── engine_test.mbt                # Core domain-agnostic black-box tests
├── examples/
│   ├── time_capsule/              # Scenario 1: Time Capsule + JSON save codec + tests
│   ├── greenhouse/                # Scenario 2: Greenhouse Watering + tests
│   └── shop_ledger/               # Scenario 3: Management Cashflow Replay + tests
├── cmd/main/                      # Headless CLI demo (runs without browser)
├── web_bridge/                    # MoonBit foreign_library exporting JS ESM bindings
├── web/                           # Vanilla HTML/CSS/JS interactive demo (zero causality logic in JS)
├── scripts/
│   ├── build-web.mjs              # Compiles MoonBit -> JS and syncs to web/gen/
│   └── serve-web.mjs              # Zero-dependency local HTTP server for web/
└── .github/workflows/
    └── stable_check.yml           # CI: check (--deny-warn), fmt, multi-target test, JS build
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
moon test --target js -v
moon test --target wasm-gc
moon test --target wasm
# On machines with a C compiler (gcc/clang), also run:
# moon test --target all --release

# 3. Run the headless CLI demonstration
moon run cmd/main --target js

# 4. Build MoonBit -> JS ESM bundle, run bridge assertions, and launch the interactive browser demo
node scripts/build-web.mjs
node scripts/check-bridge.mjs
node scripts/serve-web.mjs
# Open http://127.0.0.1:4173/ in your browser
```

---

## License

Licensed under the [Apache License 2.0](LICENSE) (OSI-approved).

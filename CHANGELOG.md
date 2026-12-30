# Changelog

All notable changes to `linbei566/timeline_engine` are documented in this file.
`SaveData` keeps **`format_version = 2`** from `v0.2.0` through `v0.6.0`.

---

## [0.6.0] - 2026-12-31

- [Play the time capsule](https://linbei566.github.io/timeline_engine/acceptance.html) to see a character remember a fact after rewinding. [Informed searches](docs/informed.md) can use that fact to find the [fewest edits](docs/rewrite.md) to a fixed-length story while keeping selected steps unchanged.
- [Verify story outcomes](docs/verification-report.md) with replayable paths, dead ends, missed windows and closed loops. Incomplete searches report missing endings as unknown. A proof of absence requires exhaustive exploration and explicit host certification.
- [Pause a search and continue in another process](docs/progress.md), including moves in transit and previously ranked results. The optional `simulation_json` package handles trusted v1 search checkpoints. Game saves remain v2.
- Existing `start`, `Simulation` and `try_plan` calls remain supported. Provide the same host rules and copy policies on restore. Mutable payloads can share a `CloneHooks` configuration.
- Includes the six RC2 fixes below. [Validation](docs/VERIFICATION.md) covers the installed-package example, cross-backend comparisons and reproducible independent checks.

---

## [0.6.0-rc.2] - 2026-12-31 (local release candidate)

- Clearing a guide in another tab now cancels a queued first write, including when the primary record does not yet exist. A legacy guide containing JSON `null` now triggers a warning and survives cleanup.
- Restore rejects inconsistent pending branch counters and missing replay anchors on partially explored paths. Checkpoints produced by normal use keep the same format.
- A simulation JSON character limit now reports a size error even when the budget runs out between two embedded saves.
- Documented the argument order of the [maze APIs](docs/maze.md#参数顺序) and the [plain-text date helper](docs/web-backends.md#两个容易混淆的入口). No public signature changes.

---

## [0.6.0-rc.1] - 2026-12-30 (local release candidate)

- [Explore choices based on remembered facts](docs/informed.md) and [find the fewest replacements](docs/rewrite.md) in a fixed-length story. Lock choices that must stay unchanged.
- [Check endings and closed loops](docs/verification-report.md), inspect witnesses and distinguish incomplete searches from a verified absence.
- [Save and resume a search](docs/progress.md) with pending moves and rankings. The optional `simulation_json` package stores version 1 search checkpoints independently of version 2 game saves. Provide the same rules, profile and clone hooks when restoring trusted checkpoints.
- Existing `start`, `Simulation` and `try_plan` callers can keep their current code. Reuse `CloneHooks` for mutable data and construct custom views with `Knowledge::new`.
- Run the [interactive walkthrough](docs/hackathon.md) or [independent checks](docs/ai-validation.md) from source. CI runs on Linux, Windows and macOS for pushes to main and pull requests.

---

## [0.5.2] - 2026-12-30

- Check the complete web API before displaying a loaded backend. Keep JS function arity on Wasm-GC, allow multiple sessions to share one compiled module, and retry or switch on initialization errors without requiring top-level await.
- Keep chat counts and quick dates readable on narrow screens. Verify public checksums against only the ZIP and both offline pages with `node scripts/check-archive.mjs --stage`.
- Explore by arrival time with second-level ordering, or keep the default breadth-first layers and allow rewinds. [Rank terminal outcomes](docs/routes.md) and reconstruct the best paths. Compact history modes can replay on demand.
- The [three browser demos](docs/web-backends.md) compile from the same MoonBit sources to Wasm-GC and JS. Automatic mode tries Wasm-GC first. Explicit backend selection makes comparison reproducible. The offline maze and greenhouse ship as separate single-file builds for each target.
- Added [JS/Wasm-GC comparisons](scripts/check-wasm.mjs), [headless browser checks](scripts/check-browser.mjs) and [local size and performance measurements](scripts/bench-web.mjs). Both targets are verified from the source archive and a moon.work workspace.
- No change to the root API or v2 save format. When calling the Wasm-GC demo from JS, use the [typed adapter](web/wasm-bridge.js) to validate values before WebAssembly conversion.

---

## [0.5.1] - 2026-12-30

- Added the optional [`save_json` package](docs/save-json.md) for `SaveData[A, M]`. Use derived JSON traits or supply custom payload functions. No new root-package dependency.
- The greenhouse now demonstrates a complete JSON round trip. Time Capsule and Class Sandbox share envelope handling while retaining their existing payload tags and key order.
- Retained save format v2. Readers reject duplicate object keys, malformed counters and over-deep payloads. Always load with the intended story rules and schedule after decoding.
- Added a [two-way compatibility check](scripts/check-save-compat.mjs) against v0.5.0, including resumed gameplay. The condensed README and archive checks now cover the published quick start and JSON example.

## [0.5.0] - 2026-12-30

### Added
- Import [`linbei566/timeline_engine/simulation`](docs/simulation.md) to explore one layer of timeline branches at a time. Inspect outcomes, reconstruct witnesses and optionally merge equivalent states using a host-defined key.
- The [maze](docs/maze.md) and [greenhouse](docs/planning.md) use the same simulation package. The maze supports seeded maps up to 101 × 61, inventory and timed gates. The greenhouse compares all 31 starting minutes under two event orders.
- After building the release bridge, run `node scripts/export-maze.mjs` to generate a self-contained `_build/maze-demo.html` for both demos.
- Search and replay bounded plans with distinct outcomes for a witness, exhausted choices and incomplete searches. Trace the first event whose ID, time or summary differs. The [greenhouse lab](docs/planning.md) checks both same-minute orders.
- Added [PagedArray](docs/paged-world.md) for local edits to large worlds and an optional [checkpoint work limit](docs/adaptive-checkpoints.md) that counts events as well as actions.

### Performance
- Forks share immutable action and memory histories and a trusted fired-event index until first write. Immutable bucket positions avoid recomputing existing memory keys. See [fork measurements](docs/scheduling.md#分支复制的实际成本).
- [Dynamic scheduling](docs/dynamic-windows.md) bounds revision-indexed payload copies by the final transaction time, preserving full ID checks and multi-window replay.
- New forks start from a fresh frontier and count work from the split. They no longer estimate or freeze an immediate checkpoint. Explicitly enabling acceleration after load still seeds eligible checkpoints.
- All modes skip individual snapshots that exceed the entire budget. Event-only intervals still influence eviction after switching back to fixed cadence.
- A completed action reuses an unchanged dynamic revision for its final conflict check.

### Developer experience
- Paged worlds support equality, debug output, iteration and array export. The fork benchmark covers both the default interval and disabled checkpoints.
- The source package excludes generated browser output. Run `node scripts/build-web.mjs --release` before launching the demos. CI checks the package after this build and compares replay against both v0.2.2 and v0.4.0.
- Save format and existing public signatures remain unchanged. A new search starts at history epoch zero, as with a normal fork.

### Release checks
- The web build copies the JS artifact reported for this module, including in a parent workspace. Rebuilding an extracted source ZIP now preserves the exclusion of generated browser files from subsequent packages.
- Both `search_plan` and `simulation` report `StepLimit` when both limits leave choices unexplored, including at the end of a layer or after the last stack frame is removed. Reaching a goal or exhausting all choices on the last step keeps its original result.
- Added a local `moon.work` installation example and an automated archive round trip covering the simulation package, both demos and offline export.

## [0.4.0] - 2026-12-29

### Added
- Added opt-in `jump_to_time`, read-only previews for both jump modes and an optional inclusive final instant. Pass `minute_jumps` and `max_time` consistently at session creation and load. Existing date-only rules and the v2 save layout remain the default.
- Schedule recurring rules on demand and optionally index the current dynamic list by a host-provided revision. Existing callers retain the eager generator and default dynamic re-query semantics.
- Fork an independent session, compare typed states and histories, and inspect fired event IDs without touching cache telemetry. No serialized format changes.
- Added the standalone greenhouse debugger at `/lab.html`, [scheduler measurements](docs/scheduling.md) and JS regression checks for both build profiles.
- Added a one-minute greenhouse outcome example, generated branch/reload parity tests and a [local A/B benchmark](docs/rewind-benchmark.md).

### Performance
- Replaced per-checkpoint event-list copies with prefix counts and an indexed frontier. Rewinds binary-search action history, replay a borrowed prefix view and trim discarded suffixes only after arrival validation.
- Deep rewinds rebuild the fired-event index when fewer IDs survive than are discarded. Small rewinds keep incremental removal. The [benchmark](docs/rewind-benchmark.md) covers both paths with identical-target controls.
- Unified event windows across live actions, forward jumps, replay and load. Historical reconstruction skips diagnostic logs. Static schedule sorting compares calendar fields directly.

### Upgrade notes
- Existing date-only callers retain their defaults. Supply the same schedule and time options on load, and update your story's `rules_version` when changing gameplay rules.
- Opt into `dynamic_revision` only if unchanged keys guarantee identical dynamic events, including their payloads. See [scheduling and branch contracts](docs/scheduling.md).

## [0.3.2] - 2026-12-27

### Added
- **Optional bucket-indexed live memory deduplication (`memory_key`)**:
  - Added backward-compatible optional parameter `memory_key? : ((M) -> String)? = None` to `TimelineEngine::start` and `TimelineEngine::try_start` (symmetric with `TimelineEngine::load`).
  - Maintains a persistent `memory_buckets` index across live `act()` / `observe()` calls and backward jumps, and rebuilds it in a single pass during `load()` (including the 0- and 1-memory edge cases).
  - Wired into `examples/time_capsule` (`memory_dedup_key`) and `examples/class_sandbox` (`sb_memory_dedup_key`).
- **Release & package hygiene**: Added `CHANGELOG.md` and `.moonignore` (excluding internal agent guide `AGENTS.md` from `mooncakes.io` packages while keeping public docs and reproducible evidence).

### Changed & Tightened
- **Save validation necessary-condition screening (`save_load.mbt`)**:
  - Rejects unreachable internal/trailing action sequence gaps after a retained action whose `effective_time.date() == rules.max_date` across both `ApplyAtStart` and `ApplyAtCompletion` (preserving the legal single-day `ClampToOrigin` exception when `prev_eff == rules.origin` and `origin.date() > 0001-01-01`).
  - Generalized the `ApplyAtStart` locked-HH:MM 2-rewind lower bound across arbitrary multi-day stories (`prev_end_day == max_date`, `prev_start_day == target_day < max_date`, `target_tod < prev_end_tod`, and `!can_clamp_retain`), taking `max(gap_need, overlap_need)` at the same boundary without double-counting and preserving 1-jump waiting paths to later days.
- **Complexity & contract documentation**:
  - Clarified `memory_key` caller contract (deterministic, stable, side-effect-free, `m1 == m2 => memory_key(m1) == memory_key(m2)`, deep-copy `clone_memory` preserving `Eq` & key for mutable `M`, expected `O(1)` vs worst-case `O(B)` / `O(M²)`, and re-passing `memory_key` to `load()`).
  - Explicitly separated Frontier-only (`max_checkpoints = 0`) vs Checkpoint-enabled (`O((W + E) / I)` amortized snapshot copy), `O(W)` world deep-copy, and full `view()` vs lightweight reads across `README.md`, `docs/DESIGN.md`, and `docs/VERIFICATION.md`.
  - Clarified that `load()` performs structural, version, rule-consistency, deterministic replay, and sound necessary-condition screening rather than a complete historical reachability proof.

### Compatibility
- **Save format**: `format_version = 2` unchanged; full forward/backward compatibility for valid saves across `v0.2.x`–`v0.3.2`.
- **Public API**: Purely additive optional named parameter `memory_key?` on `start` and `try_start`; existing `v0.3.0`/`v0.3.1` callers compile with zero changes.

---

## [0.3.1] - 2026-12-26

### Performance
- Eliminated `O(N × E)` fired-event copying on accelerated Frontier steps and lightweight reads via world-only `snapshot_world_only`, persistent `FrontierState.fired_set`, and copy-free `FiredTracker` delta overlays (`5,000`-event `1,000× world_snapshot()` ~546× faster; `200× act(0)` ~267× faster with checkpoints disabled).

### Fixed
- Tightened `load()` necessary-condition checks for disjoint sequence gaps (OR-merged with `ApplyAtStart` overlap on the same boundary), `max_date` `ApplyAtStart` mid-execution states (preserving single-day `ClampToOrigin` origin actions), and single-day unjumpable `jumps_used > 0`.
- Ensured failed `observe()` calls leave `acceleration_stats()` completely unchanged.
- Clarified `StoryRules.initial_world`, `view()`, `advance_seconds()`, and `AccelerationStats` docstrings.

---

## [0.3.0] - 2026-12-25

### Added
- **High-density static event index (`static_events.mbt`)**: Optional immutable `static_events` parameter (`O(E log E)` build, `O(log E + K)` lookup) with unified 2-way dynamic merge enforcing no-batching, static/dynamic ID conflict rejection (`Err(EventIdConflict)`), and zero persisted cursors.
- **Standalone recurrence generator (`recurrence.mbt`)**: `Daily`, phase-anchored `EveryNDays`, `Weekly`, and non-drifting `Monthly(day, Skip | ClampToMonthEnd)` with explicit `max_events` budget guard (`Err(RecurrenceBudgetExceeded)`).
- **Direction E2 zero-double-replay**: `load() -> enable_acceleration()` adopts the verified loaded world directly with `full_replays == 0`.
- **Compile-time encapsulation & deep-isolation hooks**: Opaque `TimelineEngine`, read-only `pub struct` `CalendarDate` / `GameTime`, O(1) `weekday()`, `GameTime::try_add_days()`, optional `clone_action` / `clone_event` / `clone_memory` hooks, and compositional `max_events_per_minute` event budget guard.
- **New example & interactive browser micro-sandbox**: `examples/class_sandbox` + flattened O(1)-DOM-depth Layer 3 guide tree (`web/guide_store.js`) + 40 dual-profile adversarial bridge probes (`scripts/check-bridge.mjs`).
- **In-repo reproducible verification harnesses**: `cmd/verify/` (3,652,059 dates + 4,096 scenarios / 262,144 steps) and `scripts/verify-cross-version.mjs` (frozen `v0.2.2` 768-scenario / 49,152-step SHA-256 diff), plus pinned-toolchain CI (`1.0.0-rc3+59b6157b9`).

### Breaking Changes (from `v0.2.x`)
- `TimelineEngine` fields are now private (use `clock_status()`, `world_snapshot()`, `memories_snapshot()`, `rules_meta()`, `view()`).
- `CalendarDate` / `GameTime` require checked constructors (`new`, `parse`, `try_*`); removed 6 previously `#deprecated` unchecked helpers.
- Added `EventIdConflict`, `InvalidStaticEvent`, and `RecurrenceBudgetExceeded` variants to `EngineError`.
- `SaveData` kept `format_version = 2` unchanged.

---

## [0.2.2] - 2026-12-24
- Lossless 5-file modular core split (`types.mbt`, `replay.mbt`, `acceleration.mbt`, `engine.mbt`, `save_load.mbt`) with zero behavioral or API changes.
- Added web demo acceleration toggle and live telemetry UI.

## [0.2.0] - 2026-12-24
- Added opt-in Incremental Frontier + near-dense/far-sparse bounded Checkpoints (`enable_acceleration`, `AccelerationOptions`, `memory_budget`) and lightweight read APIs (`clock_status`, `world_snapshot`, `recent_actions`, `actions_since` with `history_epoch`).
- Added `cmd/bench` interleaved scaling harness.

## [0.1.0] - 2026-12-23
- Initial public release on `mooncakes.io`: zero-dependency O(1) Gregorian clock, deterministic event-sourced replay with `Int64` epoch-minute monotonic watermarks, 3-layer lifetime isolation, `SaveData` (`format_version = 2`), `time_capsule` / `greenhouse` / `shop_ledger` examples, and JS ESM bridge with Layer 3 multi-tab `guide_store.js`.

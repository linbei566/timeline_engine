# Changelog

All notable changes to `linbei566/timeline_engine` are documented in this file.
`SaveData` keeps **`format_version = 2`** from `v0.2.0` through `v0.4.0`.

---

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

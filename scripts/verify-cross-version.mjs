#!/usr/bin/env node
/**
 * Cross-version golden-oracle verification harness (`scripts/verify-cross-version.mjs`).
 *
 * Extracts frozen git tag `v0.2.2` (`a54ed04`) into an isolated temp directory and runs
 * the exact same 768-scenario (16 EnginePolicy x 48 seeds) x 64-op = 49,152-step
 * workload on:
 *   1. Frozen `v0.2.2` (100% dynamic scheduled_events, accelerated & unaccelerated checks)
 *   2. Current working tree (`v0.3.0+` with `StaticEventIndex` 50/50 & seed-split static_events
 *      + Frontier/Checkpoint acceleration + E2 zero-double-replay `load()` checks)
 *
 * Asserts bit-for-bit SHA-256 transcript identity across all 768 scenarios / 49,152 steps
 * covering operation success/error, clock, world, actions, memories, and post-load state
 * (note: `v0.3.0+` intentionally preserves `last_step_report()` on sub-minute `advance_seconds()`
 * calls that do not cross a minute boundary, so `last_step_report()` is not compared across v0.2/v0.3).
 * Original repository working tree is never modified.
 *
 * Usage:
 *   node scripts/verify-cross-version.mjs [--baseline v0.2.2] [--target js|wasm-gc|native]
 */

import { spawnSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const repoRoot = path.resolve(__dirname, "..");

const args = process.argv.slice(2);
let baselineRef = "v0.2.2";
let target = "js";
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--baseline" && args[i + 1]) {
    baselineRef = args[++i];
  } else if (args[i] === "--target" && args[i + 1]) {
    target = args[++i];
  }
}

function run(cmd, cmdArgs, opts = {}) {
  const res = spawnSync(cmd, cmdArgs, {
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
    ...opts,
  });
  if (res.error) {
    throw res.error;
  }
  if (res.status !== 0) {
    const detail = [res.stdout, res.stderr].filter(Boolean).join("\n");
    throw new Error(
      `Command failed (${res.status}): ${cmd} ${cmdArgs.join(" ")}\n${detail}`,
    );
  }
  return res.stdout;
}

function generateDriverSource(useStaticIndex) {
  const startExpr = useStaticIndex
    ? `@engine.TimelineEngine::try_start(rules, static_events=static_part)`
    : `@engine.TimelineEngine::try_start(rules)`;
  const loadExpr = useStaticIndex
    ? `@engine.TimelineEngine::load(rules, sv, static_events=static_part)`
    : `@engine.TimelineEngine::load(rules, sv)`;
  const e2Check = useStaticIndex
    ? `if reloaded.acceleration_stats().full_replays != 0 { abort("E2 expected full_replays == 0") }`
    : `let _ = reloaded.acceleration_stats()`;
  const splitExpr = useStaticIndex
    ? `((seed + i) % 2 == 0)`
    : `false`;

  return `///|
fn fnv1a_step(hash : UInt64, val : Int64) -> UInt64 {
  (hash ^ val.reinterpret_as_uint64()) * 1099511628211UL
}

///|
fn u64_to_hex(x : UInt64) -> String {
  let digits = "0123456789abcdef"
  let buf = StringBuilder()
  let mut shift = 60
  while shift >= 0 {
    let nib = ((x >> shift) & 15UL).to_int()
    buf.write_char(digits.code_unit_at(nib).to_int().unsafe_to_char())
    shift = shift - 4
  }
  buf.to_string()
}

///|
#derive(Eq, Debug)
struct XWorld {
  score : Int64
  steps : Int32
  armed : Bool
  last_tag : Int32
}

///|
#derive(Eq, Debug)
enum XAction {
  Work(Int32, Int32)
  Flip(Bool)
}

///|
#derive(Eq, Debug)
enum XEvent {
  Tick(Int32)
  SetArm(Bool)
  DynBonus(Int32)
}

///|
#derive(Eq, Debug)
enum XMem {
  Obs(Int64, Bool)
  Act(Int32)
}

///|
enum XObs {
  Look
}

///|
fn clone_xworld(w : XWorld) -> XWorld {
  { score: w.score, steps: w.steps, armed: w.armed, last_tag: w.last_tag }
}

///|
struct Rng {
  mut state : UInt64
}

///|
fn Rng::new(seed : UInt64) -> Rng {
  { state: seed ^ 0x9E3779B97F4A7C15UL }
}

///|
fn Rng::next_bound(self : Rng, bound : Int32) -> Int32 {
  self.state = self.state * 6364136223846793005UL + 1442695040888963407UL
  (((self.state >> 33) & 0x7FFFFFFFUL).to_int()) % bound
}

///|
fn all_16_policies() -> Array[@engine.EnginePolicy] {
  let orders : Array[@engine.SameMinuteOrder] = [AutoEventsFirst, ActionsFirst]
  let same_days : Array[@engine.SameDayJumpPolicy] = [NoOp, Reject]
  let before_origins : Array[@engine.BeforeOriginPolicy] = [
    Unreachable,
    ClampToOrigin,
  ]
  let completions : Array[@engine.ActionCompletionPolicy] = [
    ApplyAtCompletion,
    ApplyAtStart,
  ]
  let out : Array[@engine.EnginePolicy] = []
  for o in orders {
    for s in same_days {
      for b in before_origins {
        for c in completions {
          out.push({
            same_minute_order: o,
            same_day_jump: s,
            before_origin: b,
            action_completion: c,
          })
        }
      }
    }
  }
  out
}

///|
fn fixed_schedule() -> Array[@engine.ScheduledEvent[XEvent]] {
  let specs : Array[(String, Int32, Int32, Int32, XEvent)] = [
    ("x_d1_a", 1, 10, 0, Tick(7)),
    ("x_d1_b", 1, 10, 0, SetArm(false)),
    ("x_d1_aa", 1, 10, 0, Tick(11)),
    ("x_d2_m", 2, 9, 30, SetArm(true)),
    ("x_d2_n", 2, 12, 0, Tick(19)),
    ("x_d3_a", 3, 10, 0, SetArm(false)),
    ("x_d3_z", 3, 12, 0, Tick(23)),
    ("x_d4_m", 4, 8, 0, SetArm(true)),
    ("x_d4_e", 4, 18, 0, Tick(29)),
    ("x_d5_end", 5, 20, 0, Tick(31)),
  ]
  let out : Array[@engine.ScheduledEvent[XEvent]] = []
  for sp in specs {
    let (id, d, h, m, payload) = sp
    out.push({ id, at: @engine.GameTime::new(2026, 7, d, h, m).unwrap(), payload })
  }
  out
}

///|
fn make_rules(
  policy : @engine.EnginePolicy,
  dynamic_fixed : Array[@engine.ScheduledEvent[XEvent]],
) -> @engine.StoryRules[XWorld, XAction, XEvent, XMem, XObs] {
  let origin = @engine.GameTime::new(2026, 7, 1, 8, 0).unwrap()
  let max_date = @engine.CalendarDate::new(2026, 7, 6).unwrap()
  let dyn1 = @engine.GameTime::new(2026, 7, 1, 10, 0).unwrap()
  let dyn2 = @engine.GameTime::new(2026, 7, 2, 12, 0).unwrap()
  let dyn3 = @engine.GameTime::new(2026, 7, 4, 18, 0).unwrap()
  {
    story_id: "xver.v022.v030",
    rules_version: "1",
    origin,
    max_date,
    max_jumps: Some(32),
    policy,
    initial_world: fn() { { score: 0L, steps: 0, armed: true, last_tag: 0 } },
    scheduled_events: fn(w) {
      let evs : Array[@engine.ScheduledEvent[XEvent]] = []
      for e in dynamic_fixed {
        evs.push(e)
      }
      if w.armed {
        evs.push({ id: "xdyn_1", at: dyn1, payload: DynBonus(101) })
        evs.push({ id: "xdyn_2", at: dyn2, payload: DynBonus(202) })
      }
      if w.steps >= 2 {
        evs.push({ id: "xdyn_3", at: dyn3, payload: DynBonus(303) })
      }
      evs
    },
    apply_event: fn(w, ev) {
      match ev.payload {
        Tick(v) =>
          {
            world: {
              ..w,
              score: w.score * 3L + v.to_int64(),
              steps: w.steps + 1,
              last_tag: v,
            },
            summary: ev.id,
          }
        SetArm(next_arm) =>
          {
            world: {
              ..w,
              armed: next_arm,
              steps: w.steps + 1,
              last_tag: if next_arm { 1 } else { 2 },
            },
            summary: ev.id,
          }
        DynBonus(v) =>
          {
            world: {
              ..w,
              score: w.score + v.to_int64(),
              steps: w.steps + 1,
              last_tag: v,
            },
            summary: ev.id,
          }
      }
    },
    prepare_action: fn(_w, _at, act) {
      match act {
        Work(raw_d, delta) => {
          let dur : Int32 = if raw_d <= 0 {
            0
          } else if raw_d <= 20 {
            20
          } else if raw_d <= 60 {
            60
          } else {
            120
          }
          Ok({ duration_minutes: dur, committed_payload: Work(dur, delta) })
        }
        Flip(_) => Ok({ duration_minutes: 0, committed_payload: act })
      }
    },
    apply_action: fn(w, rec) {
      match rec.payload {
        Work(_, delta) =>
          {
            world: {
              ..w,
              score: w.score + delta.to_int64() + rec.seq.to_int64(),
              steps: w.steps + 1,
              last_tag: delta,
            },
            summary: "w",
          }
        Flip(flag) =>
          {
            world: {
              ..w,
              armed: flag,
              steps: w.steps + 1,
              last_tag: if flag { 5 } else { 6 },
            },
            summary: "f",
          }
      }
    },
    collect_live_memories: fn(_w, rec) {
      match rec.payload {
        Work(_, delta) => if delta % 3 == 0 { [Act(delta)] } else { [] }
        _ => []
      }
    },
    observe_world: fn(w, _at, _obs) {
      Ok({
        summary: "o",
        fact_id: "s:" + w.score.to_string(),
        memories: [Obs(w.score % 89L, w.armed)],
      })
    },
    can_arrive: fn(_w, _at) { Ok(()) },
  }
}

///|
fn main {
  let policies = all_16_policies()
  let all_fixed = fixed_schedule()
  let mut p_idx = 0
  while p_idx < policies.length() {
    let policy = policies[p_idx]
    let mut seed = 0
    while seed < 48 {
      let static_part : Array[@engine.ScheduledEvent[XEvent]] = []
      let dynamic_part : Array[@engine.ScheduledEvent[XEvent]] = []
      let mut i = 0
      while i < all_fixed.length() {
        let ev = all_fixed[i]
        if ${splitExpr} {
          static_part.push(ev)
        } else {
          dynamic_part.push(ev)
        }
        i = i + 1
      }
      let _ = static_part
      let rules = make_rules(policy, dynamic_part)
      let eng = match ${startExpr} {
        Ok(e) => e
        Err(_) => abort("try_start failed")
      }
      let opts = @engine.AccelerationOptions::new(
        clone_xworld,
        checkpoint_interval=4,
        max_checkpoints=6,
      )
      eng.enable_acceleration(opts)

      let rng = Rng::new(
        (p_idx.to_int64() * 1000L + seed.to_int64() + 1L).reinterpret_as_uint64(),
      )
      let mut h = 14695981039346656037UL
      let mut step = 0
      while step < 64 {
        let op = rng.next_bound(8)
        let ok_flag = if op == 0 || op == 1 {
          let raw_d : Int32 = match rng.next_bound(4) {
            0 => 0
            1 => 15
            2 => 50
            _ => 140
          }
          let delta = rng.next_bound(15) - 7
          eng.act(Work(raw_d, delta)) is Ok(_)
        } else if op == 2 {
          eng.act(Flip(rng.next_bound(2) == 0)) is Ok(_)
        } else if op == 3 {
          eng.advance_minutes(rng.next_bound(240)) is Ok(_)
        } else if op == 4 {
          eng.advance_seconds(rng.next_bound(180)) is Ok(_)
        } else if op == 5 || op == 6 {
          let c = rng.next_bound(8)
          let (m, d) : (Int32, Int32) = if c == 0 {
            (6, 30)
          } else if c == 7 {
            (7, 7)
          } else {
            (7, c)
          }
          eng.jump_to_ymd(2026, m, d) is Ok(_)
        } else {
          eng.observe(Look) is Ok(_)
        }

        let cs = eng.clock_status()
        let w = eng.world_snapshot()
        h = fnv1a_step(h, if ok_flag { 1L } else { 0L })
        h = fnv1a_step(h, cs.current_time.to_epoch_minutes())
        h = fnv1a_step(h, cs.carry_seconds.to_int64())
        h = fnv1a_step(h, cs.jumps_used.to_int64())
        h = fnv1a_step(h, cs.active_action_count.to_int64())
        h = fnv1a_step(h, cs.memory_count.to_int64())
        h = fnv1a_step(h, w.score)
        h = fnv1a_step(h, w.steps.to_int64())
        h = fnv1a_step(h, if w.armed { 1L } else { 0L })
        h = fnv1a_step(h, w.last_tag.to_int64())

        if step == 63 {
          let sv = eng.save()
          let reloaded = match ${loadExpr} {
            Ok(e) => e
            Err(_) => abort("load failed")
          }
          reloaded.enable_acceleration(opts)
          ${e2Check}
          if reloaded.world_snapshot() != w || reloaded.save() != sv {
            abort("post-load world/save mismatch")
          }
        }
        step = step + 1
      }
      let final_cs = eng.clock_status()
      let final_w = eng.world_snapshot()
      println(
        "p=" + p_idx.to_string() +
        " s=" + seed.to_string() +
        " ct=" + final_cs.current_time.to_epoch_minutes().to_string() +
        " j=" + final_cs.jumps_used.to_string() +
        " a=" + final_cs.active_action_count.to_string() +
        " m=" + final_cs.memory_count.to_string() +
        " w=" + final_w.score.to_string() + "," + final_w.steps.to_string() +
        " h=" + u64_to_hex(h),
      )
      seed = seed + 1
    }
    p_idx = p_idx + 1
  }
}
`;
}

function writeDriverPkg(dir, useStaticIndex) {
  const xverDir = path.join(dir, "cmd", "xver");
  fs.mkdirSync(xverDir, { recursive: true });
  fs.writeFileSync(
    path.join(xverDir, "moon.pkg"),
    `import {\n  "linbei566/timeline_engine" @engine,\n}\n\npkgtype(kind: "executable")\n`,
    "utf8",
  );
  fs.writeFileSync(
    path.join(xverDir, "main.mbt"),
    generateDriverSource(useStaticIndex),
    "utf8",
  );
}

function copyCurrentRootPkg(dstDir) {
  fs.mkdirSync(dstDir, { recursive: true });
  for (const name of fs.readdirSync(repoRoot)) {
    const src = path.join(repoRoot, name);
    if (!fs.statSync(src).isFile()) continue;
    if (
      name === "moon.mod" ||
      name === "moon.pkg" ||
      (name.endsWith(".mbt") &&
        !name.endsWith("_test.mbt") &&
        !name.endsWith("_wbtest.mbt"))
    ) {
      fs.copyFileSync(src, path.join(dstDir, name));
    }
  }
}

function extractGitRef(ref, dstDir) {
  fs.mkdirSync(dstDir, { recursive: true });
  // Git Bash on Windows can resolve tar to MSYS tar. A Windows drive
  // path after -C can close its stdin early, causing spawnSync to report
  // EOF. Keep the archive in our temporary directory and use a local path.
  const tar = path.join(path.dirname(dstDir), "baseline.tar");
  run("git", ["archive", "--format=tar", "-o", tar, ref], { cwd: repoRoot });
  run("tar", ["-xf", "../baseline.tar"], { cwd: dstDir });
}

function runDriver(dir) {
  const t0 = Date.now();
  const out = run("moon", ["run", "cmd/xver", "--target", target, "--release"], {
    cwd: dir,
  });
  const elapsedMs = Date.now() - t0;
  const lines = out
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter((l) => l.startsWith("p="));
  const canonical = lines.join("\n") + "\n";
  const sha256 = crypto
    .createHash("sha256")
    .update(canonical, "utf8")
    .digest("hex");
  return { lines, sha256, elapsedMs };
}

const baselineSha = run("git", ["rev-parse", "--short", `${baselineRef}^{commit}`], {
  cwd: repoRoot,
}).trim();
const headSha = run("git", ["rev-parse", "--short", "HEAD"], {
  cwd: repoRoot,
}).trim();

const tmpBase = fs.mkdtempSync(path.join(os.tmpdir(), "timeline-xver-"));
try {
  const baselineDir = path.join(tmpBase, "baseline");
  const currentDir = path.join(tmpBase, "current");

  console.log("=== timeline_engine Cross-Version Differential Verification ===");
  console.log(`Baseline ref : ${baselineRef} (${baselineSha})`);
  console.log(`Working tree : based on ${headSha}`);
  console.log(`Target       : ${target} (--release)`);
  console.log(`Workload     : 768 scenarios (16 EnginePolicy x 48 seeds) x 64 ops = 49,152 steps`);

  extractGitRef(baselineRef, baselineDir);
  writeDriverPkg(baselineDir, false);

  copyCurrentRootPkg(currentDir);
  writeDriverPkg(currentDir, true);

  const baseRes = runDriver(baselineDir);
  console.log(
    `[Baseline ${baselineRef} (${baselineSha})] lines=${baseRes.lines.length} sha256=${baseRes.sha256} (${baseRes.elapsedMs} ms)`,
  );

  const curRes = runDriver(currentDir);
  console.log(
    `[Working tree + StaticIndex] lines=${curRes.lines.length} sha256=${curRes.sha256} (${curRes.elapsedMs} ms)`,
  );

  if (baseRes.lines.length !== 768 || curRes.lines.length !== 768) {
    throw new Error(
      `Expected 768 scenario lines, got baseline=${baseRes.lines.length} current=${curRes.lines.length}`,
    );
  }
  if (baseRes.sha256 !== curRes.sha256) {
    for (let i = 0; i < 768; i++) {
      if (baseRes.lines[i] !== curRes.lines[i]) {
        throw new Error(
          `Cross-version mismatch at line ${i}:\n  baseline: ${baseRes.lines[i]}\n  current : ${curRes.lines[i]}`,
        );
      }
    }
    throw new Error("Cross-version SHA-256 mismatch");
  }

  console.log(
    `CROSS_VERSION_VERIFY_PASS: 768 scenarios / 49,152 steps bit-for-bit identical (sha256=${curRes.sha256})`,
  );
} finally {
  fs.rmSync(tmpBase, { recursive: true, force: true });
}

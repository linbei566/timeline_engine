#!/usr/bin/env node
// Run the same JS release workload on an archived revision and the local core.
// Both builds use private temporary directories. No checkout or fetch is needed.
import { execFileSync } from "node:child_process";
import { copyFileSync, mkdirSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { parseArgs } from "node:util";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../", import.meta.url));
const { values } = parseArgs({
  options: {
    baseline: { type: "string", default: "e394d44ad1eae839e58d7deddb4afde6b6d8e925" },
  },
});
// Even a partial clone must never reach out to its promisor remote.
const localGit = {
  cwd: root,
  env: { ...process.env, GIT_NO_LAZY_FETCH: "1", GIT_ALLOW_PROTOCOL: "" },
  stdio: ["ignore", "pipe", "pipe"],
  maxBuffer: 64 * 1024 * 1024,
};
let sha, tar;
try {
  sha = execFileSync(
    "git",
    ["rev-parse", "--verify", "--end-of-options", values.baseline + "^{commit}"],
    localGit,
  ).toString().trim();
  tar = execFileSync(
    "git",
    ["archive", "--format=tar", sha, "--", "moon.mod", "moon.pkg", ":(top,glob)*.mbt"],
    localGit,
  );
} catch {
  console.error("Cannot read local Git baseline %s. No remote fetch attempted.", values.baseline);
  console.error("Use --baseline <local-revision> or run only the current source:");
  console.error("  moon run cmd/bench_rewind --target js --release");
  process.exit(1);
}
const temp = mkdtempSync(join(tmpdir(), "timeline-rewind-"));
try {
  const base = join(temp, "baseline");
  const current = join(temp, "current");
  mkdirSync(base);
  mkdirSync(current);
  execFileSync("tar", ["-xf", "-", "-C", base], { input: tar });

  for (const file of readdirSync(root)) {
    if (file === "moon.mod" || file === "moon.pkg" || file.endsWith(".mbt")) {
      copyFileSync(join(root, file), join(current, file));
    }
  }
  console.log("Node", process.version, process.platform, process.arch);
  execFileSync("moon", ["version", "--all"], { cwd: temp, stdio: "inherit" });
  for (const [label, dir] of [["Baseline " + sha, base], ["Working tree", current]]) {
    const pkg = "cmd/bench_rewind";
    mkdirSync(join(dir, pkg), { recursive: true });
    for (const file of ["moon.pkg", "main.mbt"]) {
      copyFileSync(join(root, pkg, file), join(dir, pkg, file));
    }
    console.log(label);
    execFileSync("moon", ["run", pkg, "--target", "js", "--release"], {
      cwd: dir,
      stdio: "inherit",
    });
  }
} finally {
  rmSync(temp, { recursive: true, force: true });
}

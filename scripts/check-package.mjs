// Check a real local package after the web build, including on Windows.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { existsSync, readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
const read = name => readFileSync(new URL(name, root), 'utf8');
const version = read('moon.mod').match(/^version\s*=\s*"([^"]+)"/m)?.[1];
assert.ok(version, 'Missing module version');
const readme = read('README.md');
assert.equal(readme, read('README.mbt.md'), 'README copies differ');
if (version.includes('-')) {
  // The candidate is consumed through moon.work until the registry release.
  assert.ok(readme.includes(`v${version}`), 'Update README candidate version');
  assert.ok(read('docs/guide.md').includes(`"linbei566/timeline_engine@${version}"`), 'Update local ZIP instructions');
  assert.ok(readme.includes('moon add linbei566/timeline_engine@0.5.2'), 'Keep the published install instructions');
} else {
  assert.ok(readme.includes(`moon add linbei566/timeline_engine@${version}`), 'Update README installation instructions');
}
assert.ok(read('CHANGELOG.md').includes(`## [${version}]`), 'Missing changelog entry');
assert.ok(read('cmd/verify/main.mbt').includes(`timeline_engine v${version} `), 'Update verify banner');
for (const ext of ['js', 'wasm']) {
  assert.ok(existsSync(new URL('web/gen/web_bridge.' + ext, root)), 'Run node scripts/build-web.mjs --release first');
}

assert.ok(existsSync(new URL('web/gen/capsule.js', root)), 'Build the walkthrough first');
const result = spawnSync('moon', ['package', '--list'], {
  cwd: fileURLToPath(root), encoding: 'utf8', windowsHide: true,
});
if (result.error) throw result.error;
const output = result.stdout + '\n' + result.stderr;
assert.equal(result.status, 0, output);
const paths = new Set(output.split(/\r?\n/).map(s => s.trim().replaceAll('\\', '/').replace(/^\.\//, '')));
for (const name of [
  'moon.mod', 'moon.pkg', 'LICENSE', 'README.mbt.md', 'branch.mbt', 'planning.mbt',
  'paged_array.mbt', 'web_bridge/lab_search.mbt', 'scripts/build-web.mjs', 'scripts/check-archive.mjs', 'web/lab.html',
  'save_json/moon.pkg', 'save_json/codec.mbt', 'save_json/read.mbt', 'save_json/pkg.generated.mbti',
  'internal/save_wire/moon.pkg', 'internal/save_wire/envelope.mbt', 'internal/save_wire/text.mbt',
  'docs/save-json.md', 'scripts/check-save-compat.mjs',
  'simulation/time.mbt', 'simulation/ranking.mbt', 'simulation/history.mbt',
  'simulation/clone_hooks.mbt', 'simulation/informed.mbt', 'simulation/rewrite.mbt', 'docs/informed.md', 'docs/rewrite.md',
  'simulation/progress.mbt', 'simulation/restore.mbt', 'simulation/verification.mbt',
  'simulation_json/moon.pkg', 'simulation_json/encode.mbt', 'simulation_json/decode.mbt',
  'simulation_json/wire.mbt', 'simulation_json/pkg.generated.mbti', 'internal/save_wire/tree.mbt',
  'cmd/story_check/main.mbt', 'cmd/story_check/moon.pkg', 'scripts/check-progress.mjs',
  'docs/verification-report.md', 'docs/progress.md', 'docs/consumer.md', 'docs/evidence/v060-checks.log',
  'cmd/capsule/main.mbt', 'cmd/capsule/moon.pkg', 'internal/capsule/story.mbt', 'internal/capsule/moon.pkg',
  'web/acceptance.html', 'web/acceptance.css', 'web/acceptance.js', 'scripts/check-privacy.mjs',
  'docs/ai-validation.md', 'scripts/check-review.mjs', 'internal/review/README.md',
  'internal/review/r1/main.mbt', 'internal/review/r2/main.mbt',
  'docs/routes.md', 'cmd/routes/main.mbt', 'cmd/routes/moon.pkg',
  'cmd/bench_history/main.mbt', 'cmd/bench_history/moon.pkg', 'docs/evidence/routes-memory.log',
  'web/runtime.js', 'web/bridge-contract.js', 'web/wasm-bridge.js', 'web/index.html', 'web/app.js', 'web/lab.js', 'web/package.json',
  'scripts/check-wasm.mjs', 'scripts/check-browser.mjs', 'scripts/bench-web.mjs', 'scripts/serve-web.mjs',
  'scripts/check-bridge.mjs', 'scripts/check-lab.mjs', 'docs/web-backends.md', 'docs/evidence/web-backends.log',
  'docs/evidence/v052-checks.log',
  'simulation/simulation.mbt', 'examples/maze/grid.mbt', 'examples/maze/movement.mbt',
  'web_bridge/maze.mbt', 'scripts/check-maze.mjs', 'scripts/export-maze.mjs',
  'web/maze.html', 'web/maze.css', 'web/maze.js', 'simulation/moon.pkg', 'examples/maze/moon.pkg',
  'docs/guide.md', 'docs/hackathon.md', 'docs/VERIFICATION.md', 'docs/DESIGN.md',
  'docs/maze.md', 'docs/simulation.md', 'docs/maze-wave.gif', 'docs/maze-preview.png',
  'docs/evidence/simulation.log', 'docs/evidence/release-guards-v050.log',
]) assert.ok(paths.has(name), 'Missing file in package: ' + name);
for (const path of paths) {
  assert.doesNotMatch(path, /^(web\/gen\/|_build\/|\.moonignore$|AGENTS\.md$)/, 'Unexpected package file: ' + path);
}
console.log(`PASS package v${version}: matching metadata, sources included, generated browser bundle excluded`);

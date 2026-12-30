// Release smoke test. Always exercise a ZIP made from this checkout, never a
// developer's installed module. With --stage, keep a clean local set of
// the verified public assets in a new directory under _build/.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const version = readFileSync(join(root, 'moon.mod'), 'utf8').match(/^version\s*=\s*"([^"]+)"/m)?.[1];
assert.ok(version, 'Missing version');
const temp = mkdtempSync(join(tmpdir(), 'timeline 验收 zip '));
const engine = join(temp, 'engine');
const app = join(temp, 'consumer');
const run = (cwd, cmd, ...args) => execFileSync(cmd, args, {
  cwd, stdio: ['ignore', 'pipe', 'pipe'], encoding: 'utf8', windowsHide: true,
});
const script = (name, ...args) => run(engine, process.execPath, 'scripts/' + name + '.mjs', ...args);
const builds = [
  { backend: 'js', file: 'web_bridge.js', offline: 'maze-demo.html' },
  { backend: 'wasm-gc', file: 'web_bridge.wasm', offline: 'maze-demo-wasm.html' },
];

// Use an explicit allowlist of distributable assets. Never enumerate an existing
// output directory to make a manifest: it may also contain local QA notes.
function stage(archive) {
  const parent = process.argv.includes('--stage') ? join(root, '_build') : temp;
  mkdirSync(parent, { recursive: true });
  const dir = mkdtempSync(join(parent, 'release-' + version + '-'));
  const pages = [...builds.map(b => join(engine, '_build', b.offline)), join(engine, '_build', 'acceptance.html')];
  const assets = [archive, ...pages];
  script('check-privacy', '--only', ...pages);
  const digest = file => createHash('sha256').update(readFileSync(file)).digest('hex');
  const lines = assets.map(file => {
    const name = basename(file);
    copyFileSync(file, join(dir, name));
    return digest(file) + '  ' + name;
  });
  const manifest = join(dir, 'SHA256SUMS.txt');
  writeFileSync(manifest, lines.join('\n') + '\n');
  const files = readdirSync(dir).filter(name => name !== basename(manifest));
  assert.equal(files.length, assets.length);
  // Compare whole records on both sides. Digest order is unrelated to filename order.
  const expected = files.map(name => digest(join(dir, name)) + '  ' + name);
  const actual = readFileSync(manifest, 'utf8').trimEnd().split(/\r?\n/);
  assert.deepEqual(actual.sort(), expected.sort());
  console.log('PASS manifest: one source ZIP and three standalone HTML files');
  if (process.argv.includes('--stage')) console.log('Staged: ' + dir);
}

try {
  run(root, 'moon', 'package', '--target-dir', join(temp, 'dist'));
  const archive = join(temp, 'dist', 'publish', `linbei566-timeline_engine-${version}.zip`);
  mkdirSync(engine);
  // Windows tar can replace non-ASCII characters in argv with '?'. Keep
  // the Unicode working directory and pass only the relative ZIP path.
  const zipPath = relative(engine, archive);
  if (process.platform === 'win32') {
    // The tar bundled with Git Bash only supports tar archives, not ZIP.
    const bsdtar = join(process.env.SystemRoot, 'System32', 'tar.exe');
    run(engine, bsdtar, '-xf', zipPath);
  } else {
    run(engine, 'unzip', '-q', zipPath);
  }
  assert.ok(!existsSync(join(engine, 'web', 'gen')), 'Generated output leaked into the ZIP');
  // Scan the exact archive contents before generating any output in this tree.
  run(root, process.execPath, 'scripts/check-privacy.mjs', '--only', engine);
  script('build-web', '--release');
  const demo = readFileSync(join(engine, '_build', 'acceptance.html'), 'utf8');
  assert.ok(demo.includes(readFileSync(join(engine, 'web/gen/capsule.js')).toString('base64')));
  assert.ok(!demo.includes("import('./gen/"), 'Offline walkthrough needs a separate module');
  script('check-privacy', '--only', 'web');
  console.log('PASS privacy: extracted source and browser assets');
  script('check-package');
  const routes = run(engine, 'moon', 'run', 'cmd/routes', '--target', 'js', '--release');
  const routeDoc = readFileSync(join(engine, 'docs/routes.md'), 'utf8').replaceAll('\r\n', '\n');
  const sample = routeDoc.match(/\x60{3}console\n([^]*?)\x60{3}/)?.[1];
  assert.equal(routes.replaceAll('\r\n', '\n').trim(), sample?.trim(), 'Route example differs from documentation');
  script('check-wasm');
  script('export-maze');
  script('check-progress');
  console.log('PASS checkpoint in both directions: JS and Wasm-GC');
  for (const { file, offline } of builds) {
    const html = readFileSync(join(engine, '_build', offline), 'utf8');
    assert.ok(html.includes('page-maze') && html.includes('page-lab'));
    for (const target of builds) {
      const base64 = readFileSync(join(engine, 'web', 'gen', target.file)).toString('base64');
      assert.equal(html.includes(base64), target.file === file, 'Missing or extra backend in ' + offline);
    }
  }
  console.log('PASS extracted ZIP: JS and Wasm-GC, repackage, demos and all three offline files');

  mkdirSync(app);
  // Compile the instructions distributed in the ZIP. Extract examples from
  // their documents so code in the quick start cannot drift from the tests.
  const blocks = (file, stopBefore) => {
    const source = readFileSync(join(engine, file), 'utf8').replaceAll('\r\n', '\n');
    const md = stopBefore ? source.split(stopBefore)[0] : source;
    const fences = /\x60{3}(?:text|moonbit(?: nocheck)?)\n([^]*?)\x60{3}/g;
    return Array.from(md.matchAll(fences), m => m[1]);
  };
  const guide = blocks('docs/guide.md', '## Explore multiple timelines');
  assert.equal(guide.length, 7, 'Expected the ZIP setup and garden examples');
  const [, work, mod, pkg, test, gardenPkg, garden] = guide;
  assert.ok(mod.includes(`linbei566/timeline_engine@${version}`), 'ZIP example version differs');
  writeFileSync(join(temp, 'moon.work'), work);
  writeFileSync(join(app, 'moon.mod'), mod);
  writeFileSync(join(app, 'moon.pkg'), pkg);
  writeFileSync(join(app, 'smoke_test.mbt'), test);
  run(app, 'moon', 'test', 'smoke_test.mbt', '--target', 'js', '--deny-warn');

  function testExample(dir, name, snippets, targets = ['js']) {
    assert.equal(snippets.length, 2, 'Expected imports and test for ' + dir);
    const example = join(app, dir);
    mkdirSync(example);
    writeFileSync(join(example, 'moon.pkg'), snippets[0]);
    writeFileSync(join(example, name), snippets[1]);
    for (const target of targets) {
      run(example, 'moon', 'test', name, '--target', target, '--release', '--deny-warn');
    }
  }
  testExample('consumer_vault', 'vault_test.mbt', blocks('docs/consumer.md'), ['js', 'wasm-gc', 'wasm']);
  console.log('PASS v0.6 consumer: informed search, checkpoint, story report and rewrite on three targets');
  testExample('quickstart', 'demo_test.mbt', blocks('README.md'));
  testExample('garden', 'garden_test.mbt', [gardenPkg, garden]);
  testExample('simulation_demo', 'valve_test.mbt', blocks('docs/simulation.md'));
  testExample('route_demo', 'valve_rank_test.mbt', blocks('docs/routes.md'));
  testExample('informed_demo', 'memory_test.mbt', blocks('docs/informed.md'));
  testExample('json_save', 'save_test.mbt', blocks('docs/save-json.md', '## 自定义格式'));
  console.log('PASS moon.work: README, garden, simulation, ranked routes, informed replay and JSON save examples');

  // Put deliberately stale bundles where an incorrect workspace copy would look.
  const bundles = [
    ...builds.map(b => ({ ...b, pkg: 'web_bridge' })),
    { backend: 'js', file: 'capsule.js', pkg: 'internal/capsule' },
  ];
  for (const { backend, file, pkg } of bundles) {
    const stale = join(engine, '_build', backend, 'release', 'build', pkg);
    mkdirSync(stale, { recursive: true });
    writeFileSync(join(stale, file), 'stale standalone bundle');
  }
  for (const profile of ['debug', 'release']) {
    script('build-web', '--' + profile);
    for (const { backend, file, pkg } of bundles) {
      const deployed = join(engine, 'web', 'gen', file);
      const lines = run(engine, 'moon', 'build', pkg, '--target', backend,
        '--output-json', ...(profile === 'release' ? ['--release'] : []));
      const artifact = lines.trim().split(/\r?\n/).map(line => JSON.parse(line)).find(
        a => a.$message_type === 'artifact' && a.package === 'linbei566/timeline_engine/' + pkg
          && a.target_backend === backend);
      assert.ok(artifact, 'No matching ' + backend + ' artifact');
      assert.ok(readFileSync(artifact.path).equals(readFileSync(deployed)), 'Wrong workspace bundle: ' + file);
      assert.equal(existsSync(deployed + '.map'), profile === 'debug' && existsSync(artifact.path + '.map'));
    }
    script('check-wasm');
  }
  script('check-package');
  console.log('PASS moon.work: local import, fresh debug and stale release regression');
  stage(archive);
} catch (error) {
  if (error.stderr) console.error(error.stderr.slice(-2500));
  throw error;
} finally {
  rmSync(temp, { recursive: true, force: true });
}

// Release smoke test. Always exercise a ZIP made from this checkout, never a
// developer's installed module. Only the generated temporary tree is changed.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const version = readFileSync(join(root, 'moon.mod'), 'utf8').match(/^version\s*=\s*"([^"]+)"/m)?.[1];
assert.ok(version, 'Missing version');
const temp = mkdtempSync(join(tmpdir(), 'timeline zip '));
const engine = join(temp, 'engine');
const app = join(temp, 'consumer');
const run = (cwd, cmd, ...args) => execFileSync(cmd, args, {
  cwd, stdio: ['ignore', 'pipe', 'pipe'], encoding: 'utf8', windowsHide: true,
});
const script = (name, ...args) => run(engine, process.execPath, 'scripts/' + name + '.mjs', ...args);
const deployed = join(engine, 'web', 'gen', 'web_bridge.js');

try {
  run(root, 'moon', 'package', '--target-dir', join(temp, 'dist'));
  const archive = join(temp, 'dist', 'publish', `linbei566-timeline_engine-${version}.zip`);
  mkdirSync(engine);
  if (process.platform === 'win32') run(engine, 'tar.exe', '-xf', archive);
  else run(engine, 'unzip', '-q', archive);
  assert.ok(!existsSync(join(engine, 'web', 'gen')), 'Generated output leaked into the ZIP');
  script('build-web', '--release');
  script('check-package');
  const routes = run(engine, 'moon', 'run', 'cmd/routes', '--target', 'js', '--release');
  const routeDoc = readFileSync(join(engine, 'docs/routes.md'), 'utf8').replaceAll('\r\n', '\n');
  const sample = routeDoc.match(/\x60{3}console\n([^]*?)\x60{3}/)?.[1];
  assert.equal(routes.replaceAll('\r\n', '\n').trim(), sample?.trim(), 'Route example differs from documentation');
  script('check-lab');
  script('check-bridge');
  script('check-maze');
  script('export-maze');
  const offline = readFileSync(join(engine, '_build', 'maze-demo.html'), 'utf8');
  assert.ok(offline.includes('page-maze') && offline.includes('page-lab'));
  assert.ok(offline.includes(readFileSync(deployed).toString('base64')), 'Stale inline bridge');
  console.log('PASS extracted ZIP: standalone build, repackage, maze, greenhouse and offline export');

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

  function testExample(dir, name, snippets) {
    assert.equal(snippets.length, 2, 'Expected imports and test for ' + dir);
    const example = join(app, dir);
    mkdirSync(example);
    writeFileSync(join(example, 'moon.pkg'), snippets[0]);
    writeFileSync(join(example, name), snippets[1]);
    run(example, 'moon', 'test', name, '--target', 'js', '--release', '--deny-warn');
  }
  testExample('quickstart', 'demo_test.mbt', blocks('README.md'));
  testExample('garden', 'garden_test.mbt', [gardenPkg, garden]);
  testExample('simulation_demo', 'valve_test.mbt', blocks('docs/simulation.md'));
  testExample('route_demo', 'valve_rank_test.mbt', blocks('docs/routes.md'));
  testExample('json_save', 'save_test.mbt', blocks('docs/save-json.md', '## 自定义格式'));
  console.log('PASS moon.work: README, garden, simulation, ranked routes and JSON save examples');

  // The workspace has no debug output yet. An old standalone release bundle
  // must also be ignored even when it exists in the old default location.
  const stale = join(engine, '_build', 'js', 'release', 'build', 'web_bridge');
  mkdirSync(stale, {recursive:true});
  writeFileSync(join(stale, 'web_bridge.js'), 'throw new Error("stale standalone bundle");\n');
  for (const profile of ['debug', 'release']) {
    script('build-web', '--' + profile);
    const lines = run(engine, 'moon', 'build', 'web_bridge', '--target', 'js',
      '--output-json', ...(profile === 'release' ? ['--release'] : []));
    const artifact = lines.trim().split(/\r?\n/).map(line => JSON.parse(line)).find(
      a => a.$message_type === 'artifact' && a.package === 'linbei566/timeline_engine/web_bridge');
    assert.ok(artifact, 'No matching JS artifact');
    assert.ok(readFileSync(artifact.path).equals(readFileSync(deployed)), 'Wrong workspace bundle');
    assert.equal(existsSync(deployed + '.map'), profile === 'debug' && existsSync(artifact.path + '.map'));
    script('check-lab');
    script('check-bridge');
    script('check-maze');
  }
  script('check-package');
  console.log('PASS moon.work: local import, fresh debug and stale release regression');
} catch (error) {
  if (error.stderr) console.error(error.stderr.slice(-2500));
  throw error;
} finally {
  rmSync(temp, { recursive: true, force: true });
}

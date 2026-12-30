// Pass a small example between real processes, in both backend directions.
// The environment variable carries this 3 KB fixture only. Applications
// should pass large checkpoints through their own file / storage layer.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const cwd = fileURLToPath(new URL('../', import.meta.url));
const base = join(cwd, '_build');
mkdirSync(base, {recursive: true});
const dir = mkdtempSync(join(base, 'story-check-'));
const run = (target, command, data = '') => execFileSync('moon', [
  'run', 'cmd/story_check', '--target', target, '--release', '--', command,
], {
  cwd, encoding: 'utf8', windowsHide: true,
  env: {...process.env, TIMELINE_DEMO_PROGRESS: data},
}).trim().split(/\r?\n/);
const save = (name, text) => writeFileSync(join(dir, name), text + '\n');
const [expected, tree] = run('js', 'uninterrupted');
for (const [writer, reader] of [['js', 'wasm-gc'], ['wasm-gc', 'js']]) {
  const [text] = run(writer, 'pause');
  const pending = JSON.parse(text);
  assert.equal(pending.status, 'Running');
  assert.equal(pending.arrivals.length, 1);
  assert.equal(pending.frontier.length, 1);
  assert.equal(pending.attempted, 3);
  const file = 'pause-' + writer + '.json';
  save(file, text);
  const progress = readFileSync(join(dir, file), 'utf8');
  const [report, actual] = run(reader, 'restore', progress);
  assert.deepEqual(JSON.parse(actual), JSON.parse(tree));
  assert.deepEqual(JSON.parse(report), JSON.parse(expected));
  const result = JSON.parse(report);
  assert.equal(result.summary.attempted, 5);
  assert.equal(result.complete, true);
  assert.deepEqual(result.endings.map(e => [e.label, e.status, e.id]), [
    ['aboard', 'reachable', 3], ['missed', 'reachable', 4], ['cancelled', 'unreachable', null],
  ]);
  assert.deepEqual(result.violations, [{name:'08:05', id:4, count:2, missed_window:true}]);
  console.log('PASS ' + writer + ' → ' + reader + ': full tree, crossing arrival, story report');
}
save('report.json', expected);
save('tree.json', tree);
console.log('Saved ' + dir);

// Run with node scripts/check-review.mjs from a checkout or extracted source archive.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));

// Pin the coverage as well as checking parity. Both backends could skip the same cases.
const r1 = [
  'REWRITE_EDGES_OK empty_paths=6 budget_cases=2',
  'SCENARIO_OK runs=32 node_replays=448',
  'BYTIME_OK runs=5 node_replays=50',
  'HOST_CONTRACT_NEGATIVE_CONTROL_OK count-only key loses the [20,21] branch',
  'REWRITE_FUZZ_OK seeds=16384 generated_cases=16384 goal_searches=64990 unreachable_cases=3386' +
    ' valid_full_leaves=85189 plain_attempted_edges=225862 rejected_attempts=42563' +
    ' original_rejected_attempts=9573 solved=51992 no_solution=12998 zero_edit=26052' +
    ' nonzero_edit=25940 max_min_edits=5 boundary_cases=470 budget_probes=6758' +
    ' partial_incumbents=433 suboptimal_incumbents=6 first_complete_budget_range=1..186' +
    ' root_menu_hist_0_1_2_3=3252,3242,3256,3248',
  'SIM_FUZZ_OK seeds=32 runs=1024 nodes_recounted=3936 terminal_recounted=1184 keyed_merged_seen=80',
  'BUDGET_HISTORY_FUZZ_OK seeds=24 compact_runs=1536 nodes_checked=3884 exhausted_baselines=228',
];

const r2 = [
  'GRAPH_MATRIX_OK seeds=4096 n_range=4..10 self_loop_cases=3387 multi_cases=3867' +
    ' rejected_cases=3861 merged_total=36359 closed_total=413 non_self_closed_cases=14' +
    ' cross_branch_merge_witnesses=13',
  'GRAPH_SAMPLE seed=7 loop_id=3 members=[1] cycle=[3]',
  'WEIGHTED_PAUSE_OK seeds=48 runs=480 pause_positions=1980 cumulative_nodes=7630' +
    ' cumulative_terminals=1640 cumulative_merged=2030 rank_calls_with_ties=285',
  'LATE_SHALLOW_OK runs=5 pause_restores=35 final_nodes=7 terminals=2 tied_score=7 final_rank_ids=6,4',
  'SIMULTANEOUS_OLD_NEW_OK histories=4 pause_restores=12 first=[1] tied_batch=[2,3] old_serial=2',
  'RAISE_CUT_OK legal_raise=max_depth_2_to_5,max_steps_4_to_20 successful_resumes=4 locked_attempts=2',
  'INFORMED_REWIND_PAUSE_OK runs=10 pause_restores=60 nodes_each=12 terminals=2 merged=1 rewinds=2 histories=5 objectives=2',
  'VERIFY_STATES_OK running=2 budgets=step,depth failure=1 time_window=late@5>3 counts=3nodes,2terminals',
  'CORRUPTION_OK rejected_variants=53 fixtures=mid,done,two_arrivals',
];

function run(suite, target) {
  const result = spawnSync('moon', [
    'run', 'internal/review/' + suite, '--target', target, '--release',
    '--deny-warn', '--frozen', '--target-dir', build,
  ], { cwd: root, windowsHide: true, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'] });
  if (result.error) throw result.error;
  assert.equal(result.status, 0, `${suite} ${target} failed\n${result.stdout}`);
  assert.ok(result.stdout.trim(), `${suite} ${target} produced no output`);
  return result.stdout.replace(/\r?\n$/, '').split(/\r?\n/);
}

function check(suite, expected) {
  const js = run(suite, 'js');
  const wasm = run(suite, 'wasm-gc');
  assert.deepEqual(wasm, js, `${suite} output differs between wasm-gc and js`);
  assert.deepEqual(js, expected, `${suite} output differs from the fixed review cases`);
  console.log(`PASS ${suite.toUpperCase()} JS and Wasm GC Release (${js.length} identical lines)`);
  console.log(js.join('\n'));
}

const build = mkdtempSync(join(tmpdir(), 'timeline-review-'));
try {
  check('r1', r1);
  check('r2', r2);
} finally {
  rmSync(build, { recursive: true, force: true });
}

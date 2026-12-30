import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const isRelease = process.argv.includes('--release');
const profile = isRelease ? 'release' : 'debug';
const manifest = readFileSync(resolve(root, 'moon.mod'), 'utf8');
const moduleName = manifest.match(/^\s*name\s*=\s*"([^"]+)"/m)?.[1];
if (!moduleName) throw new Error('Missing module name in moon.mod');
const bridge = `${moduleName}/web_bridge`;
const args = ['build', 'web_bridge', '--target', 'js', '--output-json'];
if (isRelease) args.push('--release');

console.log(`[build-web] Running (${profile}): moon ${args.join(' ')}`);
const build = spawnSync('moon', args, {
  cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'], windowsHide: true,
});
if (build.error) throw build.error;

// A parent moon.work can redirect the build directory or add a module prefix.
// Only artifacts from this invocation identify the current bundle.
const paths = [];
for (const line of build.stdout.split(/\r?\n/)) {
  if (!line.trim()) continue;
  const msg = JSON.parse(line);
  if (msg.$message_type === 'diagnostic') {
    console.error(`${msg.path}:${msg.loc} ${msg.message}\n${msg.context ?? ''}`);
  } else if (msg.$message_type === 'artifact' && msg.package === bridge && msg.target_backend === 'js') {
    paths.push(msg.path);
  }
}
if (build.status !== 0) throw new Error(`MoonBit build failed for ${bridge}`);
const [srcJs] = paths;
if (paths.length !== 1 || typeof srcJs !== 'string' || !isAbsolute(srcJs) || basename(srcJs) !== 'web_bridge.js') {
  throw new Error(`Expected one JavaScript artifact for ${bridge}, got ${JSON.stringify(paths)}`);
}

const outDir = resolve(root, 'web/gen');
mkdirSync(outDir, { recursive: true });
// Published source archives omit the root .moonignore. Keep regenerated files
// out of subsequent packages without replacing a local user's custom rules.
const ignore = resolve(outDir, '.moonignore');
if (!existsSync(ignore)) writeFileSync(ignore, '*\n', { flag: 'wx' });
const dstJs = resolve(outDir, 'web_bridge.js');
copyFileSync(srcJs, dstJs);

const srcMap = `${srcJs}.map`;
const dstMap = `${dstJs}.map`;
if (!isRelease && existsSync(srcMap)) {
  copyFileSync(srcMap, dstMap);
} else {
  rmSync(dstMap, { force: true });
}

console.log(`[build-web] Synced ${profile} MoonBit JS bundle -> ${dstJs}`);

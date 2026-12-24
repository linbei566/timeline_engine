import { execSync } from 'node:child_process';
import { copyFileSync, mkdirSync, existsSync, rmSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const isRelease = process.argv.includes('--release');
const profile = isRelease ? 'release' : 'debug';
const buildCmd = isRelease ? 'moon build --target js --release' : 'moon build --target js';

console.log(`[build-web] Running (${profile}): ${buildCmd}`);
execSync(buildCmd, { cwd: root, stdio: 'inherit' });

const srcDir = resolve(root, `_build/js/${profile}/build/web_bridge`);
const srcJs = resolve(srcDir, 'web_bridge.js');
if (!existsSync(srcJs)) {
  throw new Error(`Compiled MoonBit JS artifact not found: ${srcJs}`);
}

const outDir = resolve(root, 'web/gen');
mkdirSync(outDir, { recursive: true });
const dstJs = resolve(outDir, 'web_bridge.js');
copyFileSync(srcJs, dstJs);

const srcMap = resolve(srcDir, 'web_bridge.js.map');
const dstMap = resolve(outDir, 'web_bridge.js.map');
if (existsSync(srcMap)) {
  copyFileSync(srcMap, dstMap);
} else if (existsSync(dstMap)) {
  rmSync(dstMap, { force: true });
}

console.log(`[build-web] Synced ${profile} MoonBit JS bundle -> ${dstJs}`);

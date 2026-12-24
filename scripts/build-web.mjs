import { execSync } from 'node:child_process';
import { copyFileSync, mkdirSync, existsSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
console.log('[build-web] Running: moon build --target js');
execSync('moon build --target js', { cwd: root, stdio: 'inherit' });

const srcJs = resolve(root, '_build/js/debug/build/web_bridge/web_bridge.js');
if (!existsSync(srcJs)) {
  throw new Error(`Compiled MoonBit JS artifact not found: ${srcJs}`);
}

const outDir = resolve(root, 'web/gen');
mkdirSync(outDir, { recursive: true });
const dstJs = resolve(outDir, 'web_bridge.js');
copyFileSync(srcJs, dstJs);
console.log(`[build-web] Synced MoonBit JS bundle -> ${dstJs}`);

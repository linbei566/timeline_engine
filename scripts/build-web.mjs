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
// Resolve all targets before copying files. A parent moon.work
// can redirect the build directory and add a module-specific prefix.
function build(backend, extension, pkg = 'web_bridge') {
  const bridge = moduleName + '/' + pkg;
  const args = ['build', pkg, '--target', backend, '--output-json'];
  if (isRelease) args.push('--release');
  console.log(`[build-web] Running (${profile}): moon ${args.join(' ')}`);
  const result = spawnSync('moon', args, {
    cwd: root, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit'], windowsHide: true,
  });
  if (result.error) throw result.error;
  const paths = [];
  for (const line of result.stdout.split(/\r?\n/)) {
    if (!line.trim()) continue;
    const msg = JSON.parse(line);
    if (msg.$message_type === 'diagnostic') {
      console.error(`${msg.path}:${msg.loc} ${msg.message}\n${msg.context ?? ''}`);
    } else if (msg.$message_type === 'artifact' && msg.package === bridge && msg.target_backend === backend) {
      paths.push(msg.path);
    }
  }
  if (result.status !== 0) throw new Error(`MoonBit build failed for ${bridge} (${backend})`);
  const [src] = paths;
  if (paths.length !== 1 || typeof src !== 'string' || !isAbsolute(src) ||
      basename(src) !== basename(pkg) + '.' + extension || !existsSync(src)) {
    throw new Error(`Expected one ${backend} artifact for ${bridge}, got ${JSON.stringify(paths)}`);
  }
  return src;
}

const artifacts = [build('js', 'js'), build('wasm-gc', 'wasm'), build('js', 'js', 'internal/capsule')];
const outDir = resolve(root, 'web/gen');
mkdirSync(outDir, { recursive: true });
// Published source archives omit the root .moonignore. Keep regenerated files
// out of subsequent packages without replacing a local user's custom rules.
const ignore = resolve(outDir, '.moonignore');
if (!existsSync(ignore)) writeFileSync(ignore, '*\n', { flag: 'wx' });
for (const src of artifacts) {
  const dst = resolve(outDir, basename(src));
  copyFileSync(src, dst);
  if (!isRelease && existsSync(src + '.map')) {
    copyFileSync(src + '.map', dst + '.map');
  } else {
    rmSync(dst + '.map', { force: true });
  }
  console.log(`[build-web] Synced ${profile} -> ${dst}`);
}

// The release walkthrough is also a single file, usable with the network off.
if (isRelease) {
  const read = name => readFileSync(resolve(root, 'web', name), 'utf8');
  const engine = readFileSync(resolve(outDir, 'capsule.js')).toString('base64');
  const js = read('acceptance.js').replace("'./gen/capsule.js'", "'data:text/javascript;base64," + engine + "'");
  const html = read('acceptance.html')
    .replace('<link rel="stylesheet" href="acceptance.css">', () => '<style>' + read('acceptance.css') + '</style>')
    .replace('<script type="module" src="acceptance.js"></script>', () => '<script type="module">' + js + '</script>');
  if (!html.includes(engine) || /(?:src|href)="acceptance\./.test(html)) throw new Error('Incomplete offline walkthrough');
  mkdirSync(resolve(root, '_build'), { recursive: true });
  writeFileSync(resolve(root, '_build/acceptance.html'), html);
}

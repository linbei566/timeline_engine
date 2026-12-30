// node scripts/check-privacy.mjs [additional files or directories ...]
// node scripts/check-privacy.mjs --only <extracted source directory or asset> ...
// Read artifacts as data. Never print matched values, absolute paths or tool logs.
import { spawnSync } from 'node:child_process';
import { existsSync, lstatSync, mkdtempSync, readFileSync, readdirSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const files = new Set();
let findings = 0;

const rules = [
  // MoonBit uses ..@package.member for record updates.
  ['email', /(?<![\w.+-])[\w+-][\w.+-]{0,63}@[\w.-]{1,190}\.[a-z]{2,}\b/i],
  ['phone', /(?<![\w.])(?:\+?86[- ]?)?1[3-9]\d{9}(?![\w.])/],
  ['local path', /\b[a-z]:[\\/]|[\\/](?:users|home|root|volumes|private[\\/]var|tmp|mnt[\\/][a-z]|\.codex|\.ssh)[\\/]|\bfile:[\\/]{2}/i],
  ['private key', /-----BEGIN (?:[\w-]+ )*PRIVATE KEY-----/],
  ['access token', /\b(?:gh[pousr]_[\w]{24,}|github_pat_[\w]{30,}|sk-[\w-]{24,}|AKIA[A-Z0-9]{16})\b/],
  ['credential', /(?:\b|_)(?:api[_-]?key|access[_-]?token|password|client[_-]?secret|auth[_-]?token)["']?\s*[:=]\s*["']?(?!process\.env)[\w./+=-]{8,}|\bBearer\s+[\w./+=-]{16,}/i],
  ['URL credentials', /\bhttps?:[/]{2}[^/\s:@]+:[^/\s@]+@/i],
  ['session identifier', /\b[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}\b|\b(?:session|thread|rollout|conversation)[_-]?id["']?\s*[:=]\s*["']?[\w-]{8,}/i],
  ['private transcript', /<(?:environment_context|user_instructions|system_prompt|oai-mem-citation|turn_aborted)>|<\|im_start\|>|\b(?:chatgpt\.com\/c|chat\.openai\.com\/c)\/|^(?:system prompt|user prompt|用户提示词|系统提示词)\s*[:：]/im],
];
const privateFile = /(?:^|\/)(?:\.git|\.codex|\.claude|\.ssh|\.env(?:\..*)?|\.npmrc|AGENTS\.md|(?:DSH|Gemini)[-_]R\d+(?:[-_]report)?\.(?:txt|md|log)|(?:DSH|Gemini)[-_]R\d+[-_]tests|(?:review|prompt|transcript|session|rollout)[\w.-]*\.(?:md|txt|log|jsonl?)|.*(?:提示词|聊天记录|已粘贴的文本|codex-clipboard).*)$/i;

function flag(name, category, line) {
  findings++;
  const label = /^[\w./-]+$/.test(name) && !privateFile.test(name) && !rules.some(([, re]) => re.test(name)) ? name : '[redacted filename]';
  console.error('FAIL privacy: ' + label + (line ? ':' + line : '') + ' (' + category + ')');
}

// Inspect optional metadata, skipping the compressed pixels in the project's previews.
function checkImage(name, data) {
  if (data.toString('ascii', 1, 4) === 'PNG') {
    for (let i = 8; i + 12 <= data.length; i += data.readUInt32BE(i) + 12) {
      const type = data.toString('ascii', i + 4, i + 8);
      if (/^(?:tEXt|iTXt|zTXt|eXIf)$/.test(type)) flag(name, 'PNG metadata');
      if (type === 'IEND') return true;
    }
  } else if (data.toString('ascii', 0, 3) === 'GIF') {
    const palette = flags => flags & 128 ? 3 * (2 << (flags & 7)) : 0;
    let i = 13 + palette(data[10]);
    while (i < data.length) {
      const tag = data[i++];
      if (tag === 0x3b) return true;
      if (tag === 0x2c) i += 10 + palette(data[i + 8]); // descriptor, palette, LZW size
      else if (tag === 0x21) {
        const kind = data[i++];
        if (kind !== 0xf9 && !(kind === 0xff && data.toString('ascii', i + 1, i + 12) === 'NETSCAPE2.0')) {
          flag(name, 'GIF metadata');
        }
      } else break;
      while (data[i]) i += data[i] + 1;
      i++;
    }
  } else return false;
  flag(name, 'unrecognized image layout');
  return true;
}

function scan(name, data, depth = 0) {
  if (checkImage(name, data)) return;
  if (data.toString('hex', 0, 4) === '504b0304') return flag(name, 'extract ZIP before checking');
  // Both the JS adapter and its own dependency are data URLs. Wasm uses atob().
  const plain = data.toString('utf8').replace(/(?:;base64,|\batob\(\s*['"])([a-z0-9+/]+={0,2})/gi, (_, encoded) => {
    if (depth >= 4) flag(name, 'nested encoding limit');
    else scan(name, Buffer.from(encoded, 'base64'), depth + 1);
    return ' ';
  });
  // Normalize UTF-16 ASCII strings in Wasm and escaped JS, JSON and URL paths.
  const text = plain.replaceAll('\0', '').replace(/\\(?:u00|x)([\da-f]{2})|%([\da-f]{2})|\\([\\/])/gi,
    (_, hex, url, slash) => slash ?? String.fromCharCode(parseInt(hex ?? url, 16)));
  for (const [category, pattern] of rules) {
    const index = text.search(pattern);
    if (index !== -1) flag(name, depth ? 'embedded ' + category : category, text.slice(0, index).split('\n').length);
  }
}

function visit(path, name) {
  if (files.has(path)) return;
  if (privateFile.test(name) || rules.some(([, re]) => re.test(name))) return flag(name, 'private filename');
  const stat = lstatSync(path);
  if (stat.isDirectory()) {
    for (const entry of readdirSync(path)) visit(join(path, entry), name ? name + '/' + entry : entry);
  } else if (stat.isFile()) {
    files.add(path);
    scan(name, readFileSync(path));
  } else flag(name, 'non-regular file');
}

function packageFiles() {
  // --list writes a ZIP, so keep it separate from any existing release candidate.
  const dir = mkdtempSync(join(tmpdir(), 'timeline-list-'));
  try {
    const result = spawnSync('moon', ['package', '--list', '--target-dir', dir],
      { cwd: root, encoding: 'utf8', windowsHide: true });
    if (result.status !== 0) throw new Error();
    const names = (result.stdout + '\n' + result.stderr).split(/\r?\n/)
      .map(line => line.replaceAll('\\', '/').replace(/^\.\//, ''))
      .filter(name => name && !isAbsolute(name) && !name.split('/').includes('..') && existsSync(join(root, name)));
    if (!names.includes('moon.mod') || !names.includes('LICENSE')) throw new Error();
    return names;
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

try {
  const args = process.argv.slice(2);
  if (args[0] === '--only') args.shift();
  else {
    for (const name of packageFiles()) visit(join(root, name), name);
    visit(join(root, 'web'), 'web');
    for (const name of ['_build/maze-demo.html', '_build/maze-demo-wasm.html', '_build/acceptance.html']) {
      if (existsSync(join(root, name))) visit(join(root, name), name);
    }
  }
  for (const [i, path] of args.entries()) {
    const target = resolve(path);
    visit(target, lstatSync(target).isDirectory() ? 'input-' + (i + 1) : basename(target));
  }
  if (!files.size && !findings) throw new Error();
  if (findings) process.exitCode = 1;
  else console.log('PASS privacy: ' + files.size + ' files checked');
} catch {
  console.error('FAIL privacy: could not list the package or read all requested files');
  process.exitCode = 1;
}

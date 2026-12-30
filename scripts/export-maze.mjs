// One portable, network-independent HTML with a single copy of the ESM
// bridge. Build the release bridge before bundling. Hash changes switch demos.
import assert from 'node:assert/strict';
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const target = resolve(root, '_build', 'maze-demo.html');
const read = (name) => readFileSync(resolve(root, 'web', name), 'utf8');
const imports = new Set();

function demo(name) {
  const html = read(name + '.html');
  const title = html.match(/<title>(.+?)<\/title>/)[1];
  const body = html
    .match(/<body>([\s\S]*?)<script type="module"/)[1]
    .replace('href="./lab.html"', 'href="#lab"')
    .replace('href="./maze.html"', 'href="#maze"')
    .replace('<a href="./">班级时间胶囊 ↗</a>', '');
  const source = read(name + '.js');
  const imp = source.match(/^import \{([^}]+)\} from '\.\/gen\/web_bridge\.js';/);
  assert.ok(imp, 'Missing ESM import for ' + name);
  for (const key of imp[1].split(',')) imports.add(key.trim());
  const code = source.slice(imp[0].length);
  assert.doesNotMatch(body, /(?:src|href)="\.\//);
  assert.doesNotMatch(code, /<\/script|^import\s/im);
  return {
    title,
    code,
    template:
      '<template id="page-' + name + '"><style>' + read(name + '.css') + '</style>' + body + '</template>',
  };
}
const maze = demo('maze');
const lab = demo('lab');
const bridge = Buffer.from(read('gen/web_bridge.js')).toString('base64');
const html = `<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${maze.title}</title><link rel="icon" href="data:,"></head><body>
${maze.template}
${lab.template}
<script type="module">
import { ${[...imports].join(', ')} } from 'data:text/javascript;base64,${bridge}';
const isLab = location.hash === '#lab';
const page = document.getElementById(isLab ? 'page-lab' : 'page-maze');
document.body.append(page.content);
window.addEventListener('hashchange', () => location.reload());
if (isLab) {
  document.title = ${JSON.stringify(lab.title)};
  ${lab.code}
} else {
  ${maze.code}
}
</script></body></html>`;
mkdirSync(dirname(target), { recursive: true });
writeFileSync(target, html);
console.log(target);

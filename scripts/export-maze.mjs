// Standalone demos. Each file carries exactly one backend. Selecting the
// greenhouse with #lab works without network access or a local HTTP server.
import assert from 'node:assert/strict';
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const read = name => readFileSync(resolve(root, 'web', name), 'utf8');
const encoded = name => readFileSync(resolve(root, 'web', name)).toString('base64');

function demo(name) {
  const html = read(name + '.html');
  const title = html.match(/<title>(.+?)<\/title>/)[1];
  const body = html
    .match(/<body>([\s\S]*?)<script type="module"/)[1]
    .replace('href="./lab.html"', 'href="#lab"')
    .replace('href="./maze.html"', 'href="#maze"')
    .replace('<a href="./">班级时间胶囊 ↗</a>', '');
  const source = read(name + '.js');
  const header = "import bridge from './runtime.js';";
  assert.ok(source.startsWith(header), 'Missing runtime import for ' + name);
  const code = source.slice(header.length);
  assert.doesNotMatch(body, /(?:src|href)="\.\//);
  assert.doesNotMatch(code, /<\/script|^import\s/im);
  return {
    title, code,
    template:
      '<template id="page-' + name + '"><style>' + read(name + '.css') + '</style>' + body + '</template>',
  };
}
const maze = demo('maze');
const lab = demo('lab');
mkdirSync(resolve(root, '_build'), { recursive: true });

function emit(filename, backend, init) {
  const target = resolve(root, '_build', filename);
  const html = `<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>${maze.title}</title><link rel="icon" href="data:,"></head><body>
${maze.template}
${lab.template}
<script type="module">
${init}
function show(bridge) {
  const isLab = location.hash === '#lab';
  const page = document.getElementById(isLab ? 'page-lab' : 'page-maze');
  document.body.append(page.content);
  document.documentElement.dataset.backend = '${backend}';
  document.querySelector('[data-runtime]').textContent = '${backend === 'js' ? 'JavaScript' : 'Wasm-GC'}';
  window.addEventListener('hashchange', () => location.reload());
  if (isLab) {
    document.title = ${JSON.stringify(lab.title)};
    ${lab.code}
  } else {
    ${maze.code}
  }
}
</script></body></html>`;
  writeFileSync(target, html);
  console.log(target);
}

emit('maze-demo.html', 'js',
  `import * as bridge from 'data:text/javascript;base64,${encoded('gen/web_bridge.js')}';
show(bridge);`);

// Resolve the adapter's one static dependency within this standalone file.
const spec = "from './bridge-contract.js'";
const adapter = read('wasm-bridge.js');
assert.ok(adapter.includes(spec), 'Missing bridge contract import');
const inline = adapter.replace(spec, `from 'data:text/javascript;base64,${encoded('bridge-contract.js')}'`);
emit('maze-demo-wasm.html', 'wasm-gc', `
import { createWasmBridge } from 'data:text/javascript;base64,${Buffer.from(inline).toString('base64')}';
const bytes = Uint8Array.from(atob('${encoded('gen/web_bridge.wasm')}'), c => c.charCodeAt(0));
createWasmBridge(bytes).then(show, error => {
  const message = document.createElement('p');
  message.id = 'backend-error';
  message.textContent = '此浏览器无法运行 Wasm-GC 离线版，请打开 JavaScript 版 maze-demo.html。';
  document.body.replaceChildren(message);
  console.error(error);
});`);

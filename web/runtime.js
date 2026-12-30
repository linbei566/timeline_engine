// Start the selected page only after its engine is ready. Each page
// imports this live binding, so the JS fallback needs no top-level await.
let bridge;
export { bridge as default };

const requested = new URL(location.href).searchParams.get('backend');
const forced = requested === 'js' || requested === 'wasm-gc';
if (requested && !forced) console.warn('未知的 backend 参数，已切换到自动模式。');

async function load() {
  if (requested !== 'js') {
    try {
      const { createWasmBridge } = await import('./wasm-bridge.js');
      const source = await fetch(new URL('./gen/web_bridge.wasm', import.meta.url));
      return ['wasm-gc', await createWasmBridge(source)];
    } catch (error) {
      if (forced) throw error;
      console.warn('Wasm-GC 初始化失败，改用 JavaScript。', error);
    }
  }
  const [{ assertBridge }, js] = await Promise.all([
    import('./bridge-contract.js'), import('./gen/web_bridge.js'),
  ]);
  assertBridge(js);
  return ['js', js];
}

function reportFailure(error) {
  const panel = document.createElement('main');
  panel.id = 'backend-error';
  panel.setAttribute('role', 'alert');
  panel.style.cssText = 'display:block;max-width:42rem;padding:2rem;margin:auto;font:16px/1.7 system-ui';
  const engine = requested === 'js' ? 'JavaScript' : 'Wasm-GC';
  panel.textContent = forced && !bridge
    ? '无法载入 ' + engine + '。请检查浏览器支持和构建文件。'
    : '页面载入失败。请检查网络连接或重新构建网页。';
  const retry = document.createElement('button');
  retry.type = 'button';
  retry.textContent = '重新加载';
  retry.onclick = () => location.reload();
  panel.append(' ', retry);
  // If automatic selection already tried both builds, there is no
  // untried alternative. Repeating the JS URL would be misleading.
  if (forced && !bridge) {
    const other = document.createElement('a');
    const url = new URL(location.href);
    url.searchParams.set('backend', requested === 'js' ? 'wasm-gc' : 'js');
    other.href = url.href;
    other.style.color = 'inherit';
    other.textContent = requested === 'js' ? '载入 Wasm-GC 版' : '载入 JavaScript 版';
    panel.append(' ', other);
  }
  document.body.replaceChildren(panel);
  console.error('Timeline Engine', error);
}

// Never switch backends after opening a session. In particular a UI error
// must not reinitialize the simulation or discard in-memory progress.
async function start() {
  const [backend, api] = await load();
  bridge = api;
  for (const label of document.querySelectorAll('[data-runtime]')) {
    label.textContent = backend === 'wasm-gc' ? 'Wasm-GC' : 'JavaScript';
  }
  if (forced) {
    for (const link of document.querySelectorAll('a[href^="./"]')) {
      const url = new URL(link.href);
      url.searchParams.set('backend', backend);
      link.href = url.href;
    }
  }
  const page = document.querySelector('script[data-demo]').dataset.demo;
  switch (page) {
    case 'maze': await import('./maze.js'); break;
    case 'lab': await import('./lab.js'); break;
    case 'app': await import('./app.js'); break;
    default: throw new Error('Unknown demo: ' + page);
  }
  document.documentElement.dataset.backend = backend;
}

start().catch(reportFailure);

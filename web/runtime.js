// Choose once, before opening any sessions. A failure after that point
// must never silently switch engines or discard a player's state.
const requested = new URL(location.href).searchParams.get('backend');
const forced = requested === 'js' || requested === 'wasm-gc';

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
  return ['js', await import('./gen/web_bridge.js')];
}

function reportFailure(error) {
  const panel = document.createElement('main');
  panel.id = 'backend-error';
  panel.setAttribute('role', 'alert');
  panel.style.cssText = 'display:block;max-width:42rem;padding:2rem;margin:auto;font:16px/1.7 system-ui';
  panel.textContent = requested === 'wasm-gc'
    ? '无法载入 Wasm-GC。请检查浏览器支持和构建文件。'
    : '引擎载入失败。请检查网络连接或重新构建网页。';
  const retry = document.createElement('a');
  const url = new URL(location.href);
  url.searchParams.set('backend', 'js');
  retry.href = url.href;
  retry.style.color = 'inherit';
  retry.textContent = '载入 JavaScript 版';
  panel.append(' ', retry);
  document.body.replaceChildren(panel);
  throw error;
}

const [backend, bridge] = await load().catch(reportFailure);
document.documentElement.dataset.backend = backend;
for (const label of document.querySelectorAll('[data-runtime]')) {
  label.textContent = backend === 'wasm-gc' ? 'Wasm-GC' : 'JavaScript';
}
// Keep explicit comparisons on the same target when following demo links.
if (forced) {
  for (const link of document.querySelectorAll('a[href^="./"]')) {
    const url = new URL(link.href);
    url.searchParams.set('backend', backend);
    link.href = url.href;
  }
}
export default bridge;

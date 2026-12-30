// Optional, after building the web bridge and exporting both offline demos:
// npm install --prefix _build/browser-tool --no-save --no-package-lock playwright-core@1.58.2
// node _build/browser-tool/node_modules/playwright-core/cli.js install --with-deps --only-shell chromium
// node scripts/check-browser.mjs
// Alternatively use an installed browser via PLAYWRIGHT_CHANNEL=chrome or msedge.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createRequire } from 'node:module';
import { createWebServer } from './serve-web.mjs';

const require = createRequire(new URL('../_build/browser-tool/package.json', import.meta.url));
const { chromium } = require('playwright-core');

async function maze(page) {
  await page.locator('#play:enabled').waitFor();
  assert.equal(await page.inputValue('#seed'), '2130');
  assert.match(await page.textContent('#dimensions'), /65 × 39/);
  await page.click('[data-mode="2"]');
  assert.equal(await page.getAttribute('#deadline', 'placeholder'), '自动 · 119');
  await page.click('#finish');
  await page.locator('#status[data-code="done"]').waitFor();
  assert.deepEqual(await page.locator('#arrivals .dist').allTextContents(), ['118 步', '144 步']);
  assert.deepEqual(await page.locator('#arrivals .badge').allTextContents(), ['最短', '超时']);
  assert.equal(await page.textContent('#coverage'), '100%');
}

async function lab(page) {
  await page.click('#solver summary');
  await page.locator('#openingRange').waitFor();
  assert.equal(await page.locator('#minuteStrip > span').count(), 31);
  assert.equal(await page.textContent('#survived'), '存活 25');
  await page.click('#actionsFirst');
  assert.equal(await page.textContent('#survived'), '存活 26');
}

async function sandbox(page) {
  await page.locator('#game-clock').filter({ hasText: '2012-07-28 14:00' }).waitFor();
  await page.click('#btn-pass-10m');
  assert.equal(await page.textContent('#game-clock'), '2012-07-28 14:10');
}

const server = createWebServer();
const channel = process.env.PLAYWRIGHT_CHANNEL || (process.platform === 'win32' ? 'msedge' : undefined);
const browser = await chromium.launch({ headless: true, channel });
console.log('Headless', channel || 'chromium', browser.version());

// A fresh, nonpersistent context for every navigation keeps saves and caches isolated.
async function check(url, backend, exercise, blockWasm = false) {
  const offline = url.protocol === 'file:';
  const page = await browser.newPage({ reducedMotion: 'reduce', serviceWorkers: 'block' });
  page.setDefaultTimeout(15000);
  const requests = [];
  const errors = [];
  let wasmType;
  page.on('response', response => {
    if (new URL(response.url()).pathname.endsWith('/gen/web_bridge.wasm')) {
      wasmType = response.headers()['content-type'];
    }
  });
  page.on('pageerror', error => errors.push(error.message));
  try {
    if (offline) await page.context().setOffline(true);
    await page.route('**/*', route => {
      const target = new URL(route.request().url());
      const asset = target.pathname.match(/\/gen\/web_bridge\.(js|wasm)$/)?.[1];
      if (asset) requests.push(asset);
      if (target.origin !== url.origin || (blockWasm && asset === 'wasm')) return route.abort();
      return route.continue();
    });
    await page.goto(url.href);
    if (backend === 'error') {
      const message = page.locator('#backend-error');
      await message.waitFor();
      assert.match(await message.innerText(), /wasm/i);
      const retry = new URL(url);
      retry.searchParams.set('backend', 'js');
      assert.equal(await message.locator('a').getAttribute('href'), retry.href);
      assert.equal(await page.getAttribute('html', 'data-backend'), null);
    } else {
      await page.locator('html[data-backend]').waitFor({ state: 'attached' });
      assert.equal(await page.getAttribute('html', 'data-backend'), backend);
      if (!offline && backend === 'wasm-gc') assert.equal(wasmType, 'application/wasm');
      await exercise(page);
      if (offline) {
        assert.equal(await page.getAttribute('#labLink', 'href'), '#lab');
        await page.click('#help');
        await page.click('#labLink');
        await page.locator('#solver').waitFor();
        assert.equal(await page.getAttribute('html', 'data-backend'), backend);
        await lab(page);
      }
      assert.deepEqual(errors, []);
    }
    const expected = backend === 'js' ? (blockWasm ? ['wasm', 'js'] : ['js']) : ['wasm'];
    assert.deepEqual(requests, offline ? [] : expected);
    console.log('PASS', url.pathname.split('/').at(-1) + url.search, backend, requests.join(' → ') || 'offline');
  } catch (error) {
    console.error('FAIL', url.href, { blockWasm, requests, errors });
    throw error;
  } finally {
    await page.close();
  }
}

try {
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const origin = 'http://127.0.0.1:' + server.address().port;
  for (const [file, exercise] of [['maze.html', maze], ['lab.html', lab], ['index.html', sandbox]]) {
    const auto = new URL(file, origin);
    const forced = new URL(file + '?backend=wasm-gc', origin);
    await check(forced, 'wasm-gc', exercise);
    await check(new URL(file + '?backend=js', origin), 'js', exercise);
    await check(auto, 'wasm-gc', exercise);
    await check(auto, 'js', exercise, true);
    await check(forced, 'error', exercise, true);
  }
  await check(new URL('../_build/maze-demo.html', import.meta.url), 'js', maze);
  await check(new URL('../_build/maze-demo-wasm.html', import.meta.url), 'wasm-gc', maze);
} finally {
  server.close();
  await browser.close();
}

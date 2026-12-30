// Optional, after building the web bridge and exporting the offline demos:
// npm install --prefix _build/browser-tool --no-save --no-package-lock playwright-core@1.58.2
// node _build/browser-tool/node_modules/playwright-core/cli.js install --with-deps --only-shell chromium
// node scripts/check-browser.mjs
// Alternatively use an installed browser via PLAYWRIGHT_CHANNEL=chrome or msedge.
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { readFileSync } from 'node:fs';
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

// Keep exactly this one browser context across navigation. Other tests
// start with empty slots, so a stale local save cannot make this pass.
async function crossBackendSaves(origin) {
  const page = await browser.newPage({ serviceWorkers: 'block' });
  page.setDefaultTimeout(15000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  const open = async name => {
    await page.goto(origin + '/?backend=' + name);
    await page.locator('html[data-backend]').waitFor({ state: 'attached' });
    assert.equal(await page.getAttribute('html', 'data-backend'), name);
    assert.equal(await page.textContent('#game-clock'), '2012-07-28 14:00');
  };
  try {
    await open('js');
    await page.click('#btn-pass-10m');
    await page.click('#btn-save-b');
    await open('wasm-gc');
    await page.click('#btn-load-b');
    assert.equal(await page.textContent('#game-clock'), '2012-07-28 14:10');
    await page.click('#btn-pass-30m');
    await page.click('#btn-save-a');
    await open('js');
    await page.click('#btn-load-a');
    assert.equal(await page.textContent('#game-clock'), '2012-07-28 14:40');
    await page.click('#btn-load-b');
    assert.equal(await page.textContent('#game-clock'), '2012-07-28 14:10');
    assert.deepEqual(errors, []);
    console.log('PASS sandbox save slots: JS → Wasm-GC → JS, both slots independent');
  } finally {
    await page.close();
  }
}

async function clearQueuedGuide(origin, backend, seeded) {
  const context = await browser.newContext({ serviceWorkers: 'block' });
  context.setDefaultTimeout(10000);
  const errors = [];
  const primary = 'mbt_sandbox_player_guide_v3';
  const lock = 'mbt_sandbox_guide_v3_lock';
  const branches = '#guide-tree li:not([data-depth="0"])';
  try {
    const [writer, peer] = await Promise.all([context.newPage(), context.newPage()]);
    for (const page of [writer, peer]) {
      page.on('pageerror', e => errors.push(e.message));
      await page.goto(origin + '/?backend=' + backend);
      await page.locator('html[data-backend="' + backend + '"] #guide-tree li').first().waitFor({ state: 'attached' });
    }
    const snapshot = () => writer.evaluate(key => ({
      primary: localStorage.getItem(key) !== null,
      logs: Object.keys(localStorage).filter(k => k.startsWith('mbt_sandbox_guide_tab_v3:')).length,
    }), primary);
    await peer.click('#btn-toggle-dev');
    await writer.click('[data-room="desk_mate"]');
    if (seeded) {
      await writer.click('#btn-talk-hi');
      await writer.waitForFunction(key => localStorage.getItem(key) !== null, primary);
    }

    // Hold the real lock until the writer sees the clear, then queue a barrier behind its pending write.
    const release = await peer.evaluateHandle(name => new Promise((ready, reject) => {
      navigator.locks.request(name, () => new Promise(unlock => ready(unlock))).catch(reject);
    }), lock);
    await writer.click('#btn-talk-probe');
    await writer.waitForFunction(async name => (await navigator.locks.query()).pending.some(p => p.name === name), lock);
    assert.deepEqual(await snapshot(), { primary: seeded, logs: 1 });
    assert.equal(await writer.locator(branches).count(), seeded ? 2 : 1);
    await peer.click('#btn-dev-clear-storage');
    await writer.locator(branches).first().waitFor({ state: 'detached' });
    await release.evaluate(unlock => unlock());
    const drain = () => writer.evaluate(name => navigator.locks.request(name, () => {}), lock);
    await drain();
    assert.deepEqual(await snapshot(), { primary: false, logs: 0 });
    await peer.reload();
    await peer.locator('#guide-tree li').first().waitFor({ state: 'attached' });
    assert.equal(await peer.locator(branches).count(), 0);

    // Start a distinct path in the original tab, without carrying over the active game's actions.
    await writer.click('#btn-reset');
    await writer.click('#btn-poke');
    await drain();
    assert.deepEqual(await snapshot(), { primary: true, logs: 0 });
    await peer.locator(branches).first().waitFor({ state: 'attached' });
    assert.equal(await peer.locator(branches).count(), 1);
    assert.match(await peer.locator(branches).textContent(), /抖动窗口/);
    assert.deepEqual(errors, []);
    console.log('PASS sandbox cross-tab guide clear', backend, seeded ? 'existing primary' : 'first write');
  } finally {
    await context.close();
  }
}

async function sandboxLayout(page) {
  await sandbox(page);
  for (const [width, height] of [[1280, 800], [1366, 768], [375, 812], [1920, 1080]]) {
    await page.setViewportSize({ width, height });
    const layout = await page.evaluate(async () => {
      await document.fonts.ready;
      // Measure the actual text. Controls can move between rows, but a date
      // or the last character of a message count should never split off.
      function lines(element) {
        const range = document.createRange();
        range.selectNodeContents(element);
        const rects = [...range.getClientRects()].filter(r => r.width > 0);
        const rows = [];
        for (const rect of rects) {
          const y = rect.top + rect.height / 2;
          if (!rows.some(row => Math.abs(row - y) < 4)) rows.push(y);
        }
        return rows.length;
      }
      const count = document.querySelector('#chat-count');
      const labels = count.childElementCount ? [...count.children] : [count];
      return {
        count: Math.max(...labels.map(lines)),
        dates: [...document.querySelectorAll('[data-quick-date]')].map(lines),
        overflow: document.documentElement.scrollWidth > document.documentElement.clientWidth,
      };
    });
    assert.deepEqual(layout, { count: 1, dates: [1, 1, 1, 1, 1], overflow: false }, width + '×' + height);
  }
}

const mimeTests = {
  'wrong-mime': 'application/octet-stream',
  'wasm-charset': 'application/wasm; charset=utf-8',
};

// Patch only the responses for this context. The Wasm export name is a
// length-prefixed string followed by the function kind byte. Keeping its
// length unchanged leaves a valid module with a missing zero-argument API.
function intercept(route, asset, fault) {
  if (fault === 'both-404' || fault === asset + '-404') {
    return route.fulfill({ status: 404, body: 'Missing bridge' });
  }
  if (asset === 'wasm' && fault === 'abort') return route.abort();
  if (asset === 'wasm' && fault === 'malformed') {
    return route.fulfill({ contentType: 'application/wasm', body: 'bad binary' });
  }
  if (asset === 'wasm' && mimeTests[fault]) {
    const body = readFileSync(new URL('../web/gen/web_bridge.wasm', import.meta.url));
    return route.fulfill({ contentType: mimeTests[fault], body });
  }
  if (fault === 'missing-' + asset) {
    const body = readFileSync(new URL('../web/gen/web_bridge.' + asset, import.meta.url));
    const offset = body.indexOf('sb_view');
    assert.ok(offset > 0);
    if (asset === 'wasm') assert.deepEqual([body[offset - 1], body[offset + 7]], [7, 0]);
    body.write('sb_xiew', offset);
    return route.fulfill({ body, contentType: asset === 'wasm' ? 'application/wasm' : 'text/javascript' });
  }
  return route.continue();
}

async function errorPanel(page, url) {
  const panel = page.locator('#backend-error');
  await panel.waitFor();
  assert.match(await panel.innerText(), /无法载入|载入失败/);
  assert.equal(await page.getAttribute('html', 'data-backend'), null);
  const reload = panel.locator('button[type="button"]');
  assert.equal(await reload.innerText(), '重新加载');
  const selected = url.searchParams.get('backend');
  const alternate = panel.locator('a');
  assert.equal(await alternate.count(), selected ? 1 : 0);
  if (selected) {
    if (selected === 'wasm-gc') assert.match(await panel.innerText(), /wasm/i);
    const other = new URL(url);
    other.searchParams.set('backend', selected === 'js' ? 'wasm-gc' : 'js');
    assert.equal(await alternate.getAttribute('href'), other.href);
  }
  return { reload, alternate };
}

// The walkthrough uses its own compiled classroom story. Exercise the
// deployed layout and the fully offline one without ever contacting a third party.
async function walkthrough(url, width) {
  const offline = url.protocol === 'file:';
  const page = await browser.newPage({
    viewport: { width, height: 800 }, offline, serviceWorkers: 'block',
  });
  const errors = [];
  page.setDefaultTimeout(10000);
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', route => {
    const target = new URL(route.request().url());
    if (['data:', 'file:'].includes(target.protocol) || (!offline && target.origin === url.origin)) {
      return route.continue();
    }
    errors.push('Unexpected external request');
    return route.abort();
  });
  const advance = async () => {
    await page.click('#next');
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth));
  };
  try {
    await page.goto(url.href);
    await page.locator('#next:enabled').waitFor();
    const origin = await page.innerText('#clock');
    assert.equal(origin, '2012-07-28 14:00');
    await advance();
    assert.match(await page.innerText('#title'), /芒果干/);
    assert.equal(await page.innerText('#clock'), '2026-07-29 14:00');
    await advance();
    assert.equal(await page.innerText('#clock'), origin);
    assert.match(await page.innerText('#memory'), /芒果干/);
    await advance();
    assert.match(await page.innerText('#title'), /只改第 4 步/);
    assert.match(await page.innerText('#result'), /我请客.*同桌请客/);
    await page.click('#back');
    await page.check('#lock');
    await advance();
    assert.match(await page.innerText('#proof'), /无解/);
    await advance();
    await page.check('[value="mango"]');
    await advance();
    await advance();
    await advance();
    assert.match(await page.innerText('#proof'), /^0 处改动/);
    await page.click('#reset');
    assert.ok(await page.isChecked('[value="melon"]'));
    assert.equal(await page.innerText('#clock'), origin);
    assert.deepEqual(errors, []);
    console.log('PASS acceptance: rewind, one edit, locked, zero edits, reset', width, offline ? 'offline' : 'web');
  } finally {
    await page.close();
  }
}

const server = createWebServer();
const channel = process.env.PLAYWRIGHT_CHANNEL || (process.platform === 'win32' ? 'msedge' : undefined);
const browser = await chromium.launch({ headless: true, channel });
console.log('Headless', channel || 'chromium', browser.version());

// A fresh, nonpersistent context for every navigation keeps saves and caches isolated.
async function check(url, backend, exercise, fault = '') {
  const offline = url.protocol === 'file:';
  const requested = url.searchParams.get('backend');
  const page = await browser.newPage({ reducedMotion: 'reduce', serviceWorkers: 'block' });
  page.setDefaultTimeout(15000);
  const requests = [];
  const errors = [];
  const warnings = [];
  let restored = false;
  let wasmType;
  page.on('console', msg => {
    if (msg.type() === 'warning') warnings.push(msg.text());
  });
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
      if (target.origin !== url.origin) return route.abort();
      const asset = target.pathname.match(/\/gen\/web_bridge\.(js|wasm)$/)?.[1];
      if (!asset) return route.continue();
      requests.push(asset);
      return intercept(route, asset, restored ? '' : fault);
    });
    await page.goto(url.href);
    const expected = [];
    if (!offline && requested !== 'js') expected.push('wasm');
    if (!offline && (backend === 'js' || requested === 'js' || fault === 'both-404')) expected.push('js');
    if (backend === 'error') {
      const { reload, alternate } = await errorPanel(page, url);
      assert.deepEqual(requests, expected);
      // Retry after restoring a missing asset, or leave it broken and
      // follow the alternate backend link. Both must produce a working UI.
      if (fault !== 'abort') {
        restored = fault === 'both-404' || fault === 'missing-wasm';
        const next = restored || requested === 'js' ? 'wasm-gc' : 'js';
        await (restored ? reload : alternate).click();
        await exercise(page);
        assert.equal(new URL(page.url()).searchParams.get('backend'), restored ? requested : next);
        assert.equal(await page.getAttribute('html', 'data-backend'), next);
        expected.push(next === 'js' ? 'js' : 'wasm');
      }
    } else {
      await page.locator('html[data-backend]').waitFor({ state: 'attached' });
      assert.equal(await page.getAttribute('html', 'data-backend'), backend);
      if (!offline && backend === 'wasm-gc') {
        assert.equal(wasmType, mimeTests[fault] || 'application/wasm');
      }
      if (requested === 'wasm') assert.ok(warnings.some(text => /backend.*自动/.test(text)), warnings.join('\n'));
      await exercise(page);
      if (offline) {
        assert.equal(await page.getAttribute('#labLink', 'href'), '#lab');
        await page.click('#help');
        await page.click('#labLink');
        await page.locator('#solver').waitFor();
        assert.equal(await page.getAttribute('html', 'data-backend'), backend);
        await lab(page);
      }
    }
    assert.deepEqual(errors, []);
    assert.deepEqual(requests, expected);
    console.log('PASS', url.pathname.split('/').at(-1) + url.search, fault || exercise.name, backend, requests.join(' → ') || 'offline');
  } catch (error) {
    console.error('FAIL', url.href, { fault, requests, errors });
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
    await check(auto, 'js', exercise, 'abort');
    await check(forced, 'error', exercise, 'abort');
  }
  const sandboxURL = query => new URL('index.html' + (query ? '?backend=' + query : ''), origin);
  for (const fault of ['missing-wasm', 'wasm-404', 'malformed']) {
    await check(sandboxURL(), 'js', sandbox, fault);
  }
  await check(sandboxURL('wasm-gc'), 'error', sandbox, 'missing-wasm');
  await check(sandboxURL('wasm-gc'), 'error', sandbox, 'malformed');
  for (const fault of Object.keys(mimeTests)) {
    await check(sandboxURL('wasm-gc'), 'wasm-gc', sandbox, fault);
  }
  await check(sandboxURL('wasm'), 'wasm-gc', sandbox);
  await check(sandboxURL('wasm'), 'js', sandbox, 'wasm-404');
  await check(sandboxURL('js'), 'error', sandbox, 'js-404');
  await check(sandboxURL('js'), 'error', sandbox, 'missing-js');
  await check(sandboxURL(), 'error', sandbox, 'both-404');
  await check(new URL('../_build/maze-demo.html', import.meta.url), 'js', maze);
  await check(new URL('../_build/maze-demo-wasm.html', import.meta.url), 'wasm-gc', maze);
  await check(sandboxURL(), 'wasm-gc', sandboxLayout);
  await crossBackendSaves(origin);
  for (const backend of ['js', 'wasm-gc']) {
    await clearQueuedGuide(origin, backend, true);
    await clearQueuedGuide(origin, backend, false);
  }
  await walkthrough(new URL('acceptance.html', origin), 1280);
  await walkthrough(new URL('../_build/acceptance.html', import.meta.url), 375);
} finally {
  server.close();
  await browser.close();
}

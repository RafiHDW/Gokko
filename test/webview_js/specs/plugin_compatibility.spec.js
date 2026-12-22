// Glaze-R coverage around the plugin compatibility ports (hydall/Glaze #907,
// #909, #910, #917, #922): what must hold beside the cases upstream tests —
// isolation between plugins, reloads, the real chat page's insets, and panels
// laid out on widths that are not whole pixels.
import { fileURLToPath } from 'node:url';
import { test, expect } from '@playwright/test';

const HARNESS = '/test/webview_js/harness/plugins.html';
const APP = fileURLToPath(new globalThis.URL('../harness/plugin_app.js', import.meta.url));

function plugin(id, extra) {
  return {
    pluginId: id, compat: null, main: null, panels: [], config: {}, i18n: null,
    vars: { chat: {}, global: {} }, storage: {}, methods: ['ui.toast'],
    events: ['send', 'generation', 'chat', 'message'], messageActions: [],
    ...extra,
  };
}

const chatPanel = (id, html) => ({ id, placement: 'chat', src: `ui/${id}.html`, html });

async function load(page, list, extra = {}) {
  await page.evaluate(async ({ list, extra }) => {
    const read = async (p) => (await fetch('/assets/chat_webview/plugins/' + p)).text();
    const sdk = await read('plugin_sdk.js');
    const tavo = await read('compat/tavo_compat.js');
    window.pluginApp.setup({ sdk, compat: { tavo }, plugins: list, ...extra });
  }, { list, extra });
}

async function setup(page, list, extra) {
  const errors = [];
  page.on('pageerror', (e) => errors.push(String(e)));
  await page.goto(HARNESS);
  await load(page, list, extra);
  return errors;
}

const calls = (page, method) => page.evaluate((m) =>
  window.__calls.filter((c) => c.request.method === m).map((c) => c.request), method);
const toasts = async (page, id) => (await calls(page, 'ui.toast'))
  .filter((r) => !id || r.pluginId === id).map((r) => r.params[0]);
const clearCalls = (page) => page.evaluate(() => { window.__calls.length = 0; });
const inner = (page, id) => page.frameLocator(`iframe[data-glaze-plugin="${id}"]`).frameLocator('iframe');

/* ---------- Files in CSS ---------- */

test.describe('plugin files in CSS', () => {
  const PNG = 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';

  test('a missing or refused file leaves its rule alone and its neighbours loaded', async ({ page }) => {
    const errors = [];
    page.on('pageerror', (e) => errors.push(String(e)));
    await page.goto(HARNESS);
    await page.evaluate(() => {
      const answer = window.pluginApp.answer;
      window.pluginApp.answer = async (request) => {
        const res = await answer(request);
        const path = request.method === 'files.dataUrl' && request.params[0];
        if (path === 'files/global/gone.png') return { ok: true, result: null };
        if (path === 'files/chat/refused.png') return { ok: false, error: { code: 'permission_denied', message: 'no' } };
        return res;
      };
    });
    await load(page, [plugin('p', {
      methods: ['ui.toast', 'files.dataUrl'],
      panels: [chatPanel('a', `
        <style id="sheet">
          .x { background-image: url(files/global/gone.png), url("files/chat/refused.png"), url('files/global/here.png'); }
        </style>
        <div id="inline" style="position:fixed;width:4px;height:4px;background:url(files/global/gone.png)"></div>`)],
    })]);
    const sheet = inner(page, 'p').locator('#sheet');
    await expect.poll(() => sheet.evaluate((el) => el.textContent)).toContain(PNG);
    const css = await sheet.evaluate((el) => el.textContent);
    expect(css).toContain('url(files/global/gone.png)');
    expect(css).toContain('url("files/chat/refused.png")');
    expect(css).not.toContain('here.png');
    expect(await inner(page, 'p').locator('#inline').evaluate((el) => el.getAttribute('style')))
      .toContain('url(files/global/gone.png)');
    // Rewriting the rule must not set the watcher off again.
    await page.waitForTimeout(300);
    expect((await calls(page, 'files.dataUrl')).map((r) => r.params[0]).sort())
      .toEqual(['files/chat/refused.png', 'files/global/gone.png', 'files/global/here.png']);
    expect(errors).toEqual([]);
  });

  test('embedded, absolute and package urls are not asked for', async ({ page }) => {
    const rule = `.x{background:url(${PNG}),url(https://example.invalid/files/global/a.png),url(../img/b.png),url(files/other/c.png),url(files/global/../d.png)}`;
    await setup(page, [plugin('p', {
      methods: ['ui.toast', 'files.dataUrl'],
      panels: [chatPanel('a', `<style id="sheet">${rule}</style>`)],
    })]);
    const sheet = inner(page, 'p').locator('#sheet');
    await expect.poll(() => sheet.evaluate((el) => el.textContent)).toBe(rule);
    await page.waitForTimeout(300);
    expect(await sheet.evaluate((el) => el.textContent)).toBe(rule);
    expect(await calls(page, 'files.dataUrl')).toEqual([]);
  });

  test('without the files permission CSS paths are never read', async ({ page }) => {
    const errors = await setup(page, [plugin('p', {
      panels: [chatPanel('a', '<style id="sheet">.x{background:url(files/global/a.png)}</style><script>glaze.ui.toast(typeof glaze.files)</script>')],
    })]);
    await expect.poll(() => toasts(page)).toEqual(['undefined']);
    expect(await inner(page, 'p').locator('#sheet').evaluate((el) => el.textContent)).toContain('url(files/global/a.png)');
    expect(await calls(page, 'files.dataUrl')).toEqual([]);
    expect(errors).toEqual([]);
  });

  test('each plugin asks for the same path under its own name', async ({ page }) => {
    const styled = (id) => plugin(id, {
      methods: ['ui.toast', 'files.dataUrl'],
      panels: [chatPanel('a', '<style>.x{background:url(files/global/me.png)}</style>')],
    });
    await setup(page, [styled('p'), styled('q')]);
    await expect.poll(async () => (await calls(page, 'files.dataUrl')).map((r) => r.pluginId).sort()).toEqual(['p', 'q']);
    const sandboxes = await page.locator('iframe[data-glaze-plugin]').evaluateAll((els) => els.map((e) => e.getAttribute('sandbox')));
    expect(sandboxes).toEqual(['allow-scripts', 'allow-scripts']);
    await expect(page.frameLocator('iframe[data-glaze-plugin="p"]').locator('iframe')).toHaveAttribute('sandbox', 'allow-scripts');
  });
});

/* ---------- Plugin events ---------- */

// Main script and two chat panels in one page, plus a message panel in a frame
// of its own: every place a Tavo plugin can listen from.
function sharedPlugin(id) {
  const listen = (where) => `<script>tavo.plugin.on('bus', (d) => tavo.utils.toast('${where}:' + JSON.stringify(d)));</script>`;
  return plugin(id, {
    compat: 'tavo',
    onePage: true,
    main: `tavo.plugin.onSidebarAction('go', () => { const d = { n: 1 }; tavo.plugin.emit('bus', d); d.n = 2; });`,
    panels: [
      chatPanel('a', listen('a')),
      chatPanel('b', listen('b')),
      { id: 'm', placement: 'message', slot: 'end', src: 'ui/m.html', html: listen('m') },
    ],
  });
}

const go = (page, id) => page.evaluate((id) => window.glazePlugins.runAction(id, 'action:tools:go'), id);

async function addMessage(page) {
  await page.evaluate(() => {
    const row = document.createElement('div');
    row.className = 'message-section char';
    row.dataset.messageId = 'm1';
    row.innerHTML = '<div class="msg-content-stack"><div class="msg-transition-wrapper"></div></div>';
    document.getElementById('chat-container').appendChild(row);
    window.glazePlugins.setMessages([{ id: 'm1' }], false, 'c1');
  });
}

test.describe('plugin events', () => {
  const ONCE = ['a:{"n":1}', 'b:{"n":1}', 'm:{"n":1}'];

  test('a shared-page emit reaches every listener once, as it was when sent', async ({ page }) => {
    const errors = await setup(page, [sharedPlugin('t'), sharedPlugin('other')]);
    await addMessage(page);
    await expect.poll(() => page.locator('iframe[data-glaze-plugin="t"]').count()).toBe(2);
    expect(await go(page, 't')).toEqual({ ok: true });
    await expect.poll(async () => (await toasts(page, 't')).sort()).toEqual(ONCE);
    await page.waitForTimeout(300);
    expect((await toasts(page, 't')).sort()).toEqual(ONCE);
    expect(await toasts(page, 'other')).toEqual([]);
    expect(errors).toEqual([]);
  });

  test('reloading, disabling and enabling again leaves one listener each', async ({ page }) => {
    await setup(page, [sharedPlugin('t')]);
    expect(await go(page, 't')).toEqual({ ok: true });
    await expect.poll(async () => (await toasts(page)).sort()).toEqual(ONCE.slice(0, 2));

    // A plugin that never stops emitting is reloaded: nothing of the old run
    // reaches the new one.
    await load(page, [{
      ...sharedPlugin('t'),
      main: `setInterval(() => tavo.plugin.emit('bus', { n: 'old' }), 5);`,
    }]);
    await expect.poll(async () => (await toasts(page)).filter((t) => t.includes('old')).length).toBeGreaterThan(3);
    await load(page, [sharedPlugin('t')]);
    await clearCalls(page);
    await page.waitForTimeout(300);
    expect(await toasts(page)).toEqual([]);

    // Disabled: another plugin goes on, this one does not answer.
    await load(page, [sharedPlugin('other')]);
    await clearCalls(page);
    expect(await go(page, 't')).toEqual({ ok: false, reason: 'runtime-not-ready' });
    expect(await page.locator('iframe[data-glaze-plugin="t"]').count()).toBe(0);

    for (let i = 0; i < 3; i++) await load(page, [sharedPlugin('t')]);
    await clearCalls(page);
    expect(await go(page, 't')).toEqual({ ok: true });
    await expect.poll(async () => (await toasts(page)).sort()).toEqual(ONCE.slice(0, 2));
    await page.waitForTimeout(300);
    expect(await toasts(page)).toHaveLength(2);
  });

  test('in the plugin layer the emit also leaves for the other page, once', async ({ page }) => {
    await setup(page, [sharedPlugin('t')], { layer: 'panels' });
    expect(await go(page, 't')).toEqual({ ok: true });
    await expect.poll(async () => (await toasts(page)).sort()).toEqual(ONCE.slice(0, 2));
    await page.waitForTimeout(200);
    const relayed = await page.evaluate(() => window.__calls.filter((c) => c.name === 'pluginEmit').map((c) => c.request));
    expect(relayed).toEqual([{ pluginId: 't', event: 'bus', detail: { n: 1 } }]);
  });

  test('a removed handler stops hearing; main and panel in frames of their own do not echo', async ({ page }) => {
    await setup(page, [
      plugin('p', {
        main: `
          glaze.plugin.on('ping', () => glaze.ui.toast('echo'));
          glaze.plugin.on('chat:opened', () => glaze.plugin.emit('ping', 1));`,
        panels: [chatPanel('a', `<script>glaze.plugin.on('ping', (d) => glaze.ui.toast('panel:' + d));</script>`)],
      }),
      plugin('t', {
        compat: 'tavo',
        onePage: true,
        main: `tavo.plugin.onSidebarAction('go', () => { tavo.plugin.emit('bus'); window.off(); });`,
        panels: [chatPanel('a', `<script>
          window.off = tavo.plugin.on('bus', () => tavo.utils.toast('removed'));
          tavo.plugin.on('bus', () => tavo.utils.toast('kept'));
        </script>`)],
      }),
    ]);
    await page.evaluate(() => window.glazePlugins.dispatchEvent('chat:opened', { chatId: 'c1' }));
    expect(await go(page, 't')).toEqual({ ok: true });
    await expect.poll(() => toasts(page, 'p')).toEqual(['panel:1']);
    await expect.poll(() => toasts(page, 't')).toEqual(['kept']);
    await page.waitForTimeout(300);
    expect(await toasts(page)).toHaveLength(2);
  });

  test('Tavo: own events keep any payload, app events keep their Tavo shape', async ({ page }) => {
    const errors = await setup(page, [plugin('t', {
      compat: 'tavo',
      onePage: true,
      main: `
        const say = (name) => (d) => tavo.utils.toast(name + '=' + JSON.stringify(d));
        // 'generation:*' and 'send:*' names the app never sends are the plugin's own.
        for (const n of ['none', 'zero', 'empty', 'no', 'list', 'typed', 'generation:mine', 'send:beforehand']) tavo.plugin.on(n, say(n));
        tavo.plugin.on('chat:changed', (e) => tavo.utils.toast('app=' + e.type + ',' + e.chatId + ',' + e.source));
        tavo.plugin.on('input:beforeSend', (e) => { e.text = e.type + ':' + e.text; });
        tavo.plugin.onSidebarAction('go', () => {
          tavo.plugin.emit('none');
          tavo.plugin.emit('zero', 0);
          tavo.plugin.emit('empty', '');
          tavo.plugin.emit('no', false);
          tavo.plugin.emit('list', [1, [2]]);
          tavo.plugin.emit('typed', { type: 'send:before', source: 'plugin', message: { x: 1 } });
          tavo.plugin.emit('generation:mine');
          tavo.plugin.emit('send:beforehand', 'x');
        });`,
      panels: [chatPanel('a', '<i></i>')],
    })]);
    expect(await go(page, 't')).toEqual({ ok: true });
    await expect.poll(() => toasts(page)).toEqual([
      'none=null', 'zero=0', 'empty=""', 'no=false', 'list=[1,[2]]',
      'typed={"type":"send:before","source":"plugin","message":{"x":1}}',
      'generation:mine=null', 'send:beforehand="x"',
    ]);
    await page.evaluate(() => window.glazePlugins.dispatchEvent('chat:updated', { chatId: 'c1', source: 'plugin' }));
    await expect.poll(async () => (await toasts(page)).at(-1)).toBe('app=chat:updated,c1,tavojs');
    expect(await page.evaluate(() => window.glazePlugins.intercept('send:before', { text: 'hi' }).then((r) => r.text)))
      .toBe('input:beforeSend:hi');
    expect(errors).toEqual([]);
  });
});

/* ---------- Insets and viewport ---------- */

// A full-screen sheet, a floating window restored under the status bar, and
// one dropped on the gesture strip. Insets 40 / 20, so the band is 48..(h-28).
// On a screen whose width in CSS px is fractional innerWidth / innerHeight are
// rounded and disagree with the layout by up to a pixel. Chromium snaps frames
// to whole pixels, so [off] stands in for that difference.
const boxPanel = (off = 0) => `
  <script>
    for (const [name, size] of [['innerWidth', 'clientWidth'], ['innerHeight', 'clientHeight']]) {
      Object.defineProperty(window, name, { configurable: true, get: () => document.documentElement[size] + (${off}) });
    }
  </script>
  <div id="full" style="position:fixed;inset:0"></div>
  <div id="high" style="position:fixed;left:20px;top:4px;width:120px;height:60px"></div>
  <div id="low" style="position:fixed;left:20px;bottom:2px;width:120px;height:60px"></div>`;
const INSETS = { topSafe: 40, topBar: 40, bottomInput: 80, bottomSafe: 20 };

const boxes = (page) => inner(page, 'p').locator('html').evaluate(() => {
  const rect = (id) => document.getElementById(id).getBoundingClientRect();
  const full = document.getElementById('full');
  return {
    width: rect('full').width,
    full: full.style.cssText,
    high: Math.round(rect('high').top),
    low: Math.round(innerHeight - rect('low').bottom),
  };
});

for (const [name, viewport, scale] of [
  ['narrow phone', { width: 320, height: 568 }, 2],
  ['1080 px phone at 2.625', { width: 412, height: 915 }, 2.625],
  ['desktop at 125%', { width: 1537, height: 864 }, 1.25],
  ['wide desktop', { width: 2560, height: 1440 }, 1],
]) {
  test(`panels keep their place on a ${name}`, async ({ browser }) => {
    const context = await browser.newContext({ viewport, deviceScaleFactor: scale, baseURL: 'http://127.0.0.1:4176' });
    const page = await context.newPage();
    try {
      await page.goto(HARNESS);
      // plugin_layer.html has no chat to measure: its insets are only sent.
      await page.evaluate(() => document.getElementById('chat-container').removeAttribute('id'));
      const list = [plugin('p', { panels: [chatPanel('a', boxPanel())] })];
      await load(page, list, { layer: 'panels' });
      await page.evaluate((i) => window.glazePlugins.setInsets(i), INSETS);
      for (const off of [0.57, -0.43]) {
        await load(page, [plugin('p', { panels: [chatPanel('a', boxPanel(off))] })], { layer: 'panels' });
        await page.waitForTimeout(700);
        const seen = await boxes(page);
        expect(seen).toMatchObject({ width: viewport.width, full: 'position: fixed; inset: 0px;', high: 48 });
        expect(Math.abs(seen.low - 28)).toBeLessThanOrEqual(1);
      }
      // Closed and opened again, resized while open.
      for (let i = 0; i < 2; i++) {
        await load(page, [], { layer: 'panels' });
        expect(await page.locator('iframe[data-glaze-plugin]').count()).toBe(0);
        await load(page, list, { layer: 'panels' });
      }
      expect(await page.locator('iframe[data-glaze-plugin]').count()).toBe(1);
      await page.setViewportSize({ width: viewport.width - 40, height: viewport.height });
      await page.waitForTimeout(1000);
      expect(await boxes(page)).toEqual({ width: viewport.width - 40, full: 'position: fixed; inset: 0px;', high: 48, low: 28 });
    } finally {
      await context.close();
    }
  });
}

// The real chat page: the app's layout message goes through the page's chrome,
// which writes --sat / --sab, and the host has to pick them up from there.
test('the chat page hands panels the insets of the app\'s own layout', async ({ page }) => {
  await page.addInitScript({ path: APP });
  await page.goto('/assets/chat_webview/index.html');
  await page.waitForFunction(() => !!window.__glazeChrome && !!window.glazePlugins);
  const key = (await page.evaluate(() => window.__glazeChrome.handshake())).split(':')[0];
  const layout = (l) => page.evaluate(([key, l]) => window.__glazeChrome.apply(key, JSON.stringify({ layout: l })), [key, l]);
  const last = () => page.evaluate(() => window.__calls.filter((c) => c.name === 'pluginInsets').at(-1)?.request);
  const base = { inset: 0, viewportH: 720, gutter: 0, fades: false, drawer: { show: false, height: 300, progress: 0 } };
  await load(page, [plugin('p', { panels: [chatPanel('a', boxPanel())] })], { layer: 'chat' });
  expect(await last()).toMatchObject({ topSafe: 0, topBar: 0, bottomSafe: 0 });

  await layout({ ...base, safeTop: 47, safeBottom: 34 });
  await expect.poll(last).toMatchObject({ topSafe: 47, topBar: 47, bottomSafe: 34 });
  // Keyboard up, then a drawer: neither is the status bar or the gesture strip.
  await layout({ ...base, safeTop: 47, safeBottom: 34, inset: 320, softKeyboard: true });
  await layout({ ...base, safeTop: 47, safeBottom: 34, inset: 300, drawer: { show: true, height: 300, progress: 1 } });
  await page.waitForTimeout(200);
  expect(await last()).toMatchObject({ topSafe: 47, topBar: 47, bottomSafe: 34 });
  // Rotated: the status bar is gone.
  await layout({ ...base, safeTop: 0, safeBottom: 21 });
  await expect.poll(last).toMatchObject({ topSafe: 0, topBar: 0, bottomSafe: 21 });
});

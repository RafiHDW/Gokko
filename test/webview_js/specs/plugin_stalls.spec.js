// A plugin that hangs, restarts or saves a file again: what the chat and the
// other plugins see of it.
import { test, expect } from '@playwright/test';

const URL = '/test/webview_js/harness/plugins.html';

function plugin(id, extra) {
  return {
    pluginId: id, compat: null, main: null, panels: [], config: {}, i18n: null,
    vars: { chat: {}, global: {} }, storage: {},
    methods: ['ui.toast', 'files.dataUrl', 'files.save', 'files.remove'],
    events: ['send', 'generation', 'chat', 'message'], messageActions: [],
    ...extra,
  };
}

async function setup(page, plugins, extra = {}, before = null) {
  await page.goto(URL);
  if (before) await page.evaluate(before);
  await page.evaluate(async ({ plugins, extra }) => {
    const sdk = await (await fetch('/assets/chat_webview/plugins/plugin_sdk.js')).text();
    window.pluginApp.setup({ sdk, plugins, ...extra });
  }, { plugins, extra });
}

const toasts = (page) => page.evaluate(() =>
  window.__calls.filter((c) => c.request.method === 'ui.toast').map((c) => c.request.params[0]));
const lookups = (page) => page.evaluate(() =>
  window.__calls.filter((c) => c.request.method === 'files.dataUrl').map((c) => c.request.params[0]));
const ready = (page, type) => expect.poll(() =>
  page.evaluate((t) => window.glazePlugins.hasSubscribers(t), type)).toBe(true);

/** The hook's answer and how long it took. */
const send = (page, text, limits) => page.evaluate(async ({ text, limits }) => {
  const from = performance.now();
  const result = await window.glazePlugins.intercept('send:before', { text }, null, limits);
  return { ...result, ms: performance.now() - from };
}, { text, limits });

test('a frame that goes away while answering does not hold up the message', async ({ page }) => {
  await setup(page, [plugin('gone', {
    // Leaves its document, which takes the frame down, and never answers.
    main: `glaze.plugin.on('send:before', () => {
      setTimeout(() => { location.href = 'http://127.0.0.1:4176/nowhere'; }, 100);
      return new Promise(() => {});
    });`,
  })]);
  await ready(page, 'send:before');
  const result = await send(page, 'hello');
  expect(result).toMatchObject({ text: 'hello', cancelled: false });
  // The SDK in the frame would have answered after five seconds, the page
  // after thirty.
  expect(result.ms).toBeLessThan(4000);
});

test('a plugin that is too slow is left out, named, and changes nothing', async ({ page }) => {
  await setup(page, [
    plugin('first', { main: `glaze.plugin.on('send:before', (e) => { e.text += ' [first]'; });` }),
    plugin('stuck', { main: `glaze.plugin.on('send:before', (e) => { e.text = 'eaten'; return new Promise(() => {}); });` }),
    plugin('last', { main: `glaze.plugin.on('send:before', (e) => { e.text += ' [last]'; });` }),
  ]);
  await expect.poll(async () => (await send(page, 'x', { each: 400, total: 2000 })).text).toBe('x [first] [last]');
  const result = await send(page, 'my text', { each: 400, total: 2000 });
  expect(result).toMatchObject({ text: 'my text [first] [last]', cancelled: false, slow: ['stuck'] });
  expect(result.ms).toBeLessThan(2000);
});

test('all plugins together stay within one limit', async ({ page }) => {
  const stuck = { main: `glaze.plugin.on('send:before', () => new Promise(() => {}));` };
  await setup(page, ['a', 'b', 'c', 'd'].map((id) => plugin(id, stuck)));
  await ready(page, 'send:before');
  await page.waitForTimeout(500);
  const result = await send(page, 'typed', { each: 400, total: 600 });
  expect(result.text).toBe('typed');
  expect(result.ms).toBeLessThan(1500);
});

test('a handler the SDK gave up on is reported too', async ({ page }) => {
  await setup(page, [plugin('stuck', {
    main: `glaze.plugin.on('send:before', () => new Promise(() => {}));`,
  })]);
  await ready(page, 'send:before');
  expect(await send(page, 'typed', { each: 8000, total: 8000 })).toMatchObject({ text: 'typed', slow: ['stuck'] });
});

const counter = (id, extra) => plugin(id, {
  main: `let n = 0;
    glaze.plugin.on('send:before', (e) => { e.text += ' ${id}' + glaze.plugin.settings.get('mark') + (++n); });`,
  config: { mark: '-' },
  ...extra,
});

test('starting one plugin again leaves the others running, in order', async ({ page }) => {
  await setup(page, [counter('a'), counter('b')]);
  await expect.poll(async () => (await send(page, '')).text).toMatch(/ a-\d+ b-\d+/);
  const before = (await send(page, '')).text;
  const kept = await page.locator('iframe[data-glaze-plugin="b"]').elementHandle();
  await page.evaluate((p) => window.pluginApp.addPlugins([p]), counter('a', { config: { mark: '+' } }));
  await expect.poll(async () => (await send(page, '')).text).toMatch(/^ a\+\d+ b-\d+$/);
  // The same frame, which kept counting.
  expect(await kept.evaluate((el) => el.isConnected)).toBe(true);
  const count = (text) => +/b-(\d+)/.exec(text)[1];
  expect(count((await send(page, '')).text)).toBeGreaterThan(count(before));
  await page.evaluate(() => window.glazePlugins.removePlugins(['a']));
  await expect(page.locator('iframe[data-glaze-plugin="a"]')).toHaveCount(0);
  expect((await send(page, '')).text).toMatch(/^ b-\d+$/);
});

test('a message panel started again keeps its place', async ({ page }) => {
  const withPanel = (id) => plugin(id, {
    panels: [{ id: 'p', placement: 'message', src: 'p.html', order: 0, html: `<b>${id}</b>` }],
  });
  await setup(page, [withPanel('a'), withPanel('b')]);
  await page.evaluate(() => {
    document.getElementById('chat-container').insertAdjacentHTML('beforeend',
      '<div class="message-section char" data-message-id="m1"><div class="msg-content-stack">' +
      '<div class="msg-transition-wrapper">hi</div></div></div>');
    window.glazePlugins.setMessages([{ id: 'm1', role: 'character' }], false, 'c');
  });
  const order = () => page.locator('.glaze-plugin-slot iframe').evaluateAll((all) =>
    all.map((el) => el.dataset.glazePlugin));
  await expect.poll(order).toEqual(['a', 'b']);
  const b = await page.locator('iframe[data-glaze-plugin="b"]').elementHandle();
  await page.evaluate((p) => window.pluginApp.addPlugins([p]), withPanel('a'));
  await expect.poll(order).toEqual(['a', 'b']);
  expect(await b.evaluate((el) => el.isConnected)).toBe(true);
});

test('a runtime that was replaced cannot take the new one down', async ({ page }) => {
  await setup(page, [counter('a')], { owner: 'new' });
  await expect.poll(async () => (await send(page, '')).text).toMatch(/ a-\d+/);
  await page.evaluate(() => window.glazePlugins.teardown('old'));
  await expect(page.locator('iframe[data-glaze-plugin="a"]')).toHaveCount(1);
  await page.evaluate(() => window.glazePlugins.teardown('new'));
  await expect(page.locator('iframe[data-glaze-plugin="a"]')).toHaveCount(0);
});

const SHOW = `const show = () => { const i = new Image(); i.setAttribute('src', 'files/global/a.png'); document.body.append(i); return i; };`;

test('a file saved or deleted again is looked up again', async ({ page }) => {
  await setup(page, [plugin('p', {
    main: `${SHOW}
      const settle = () => new Promise((r) => setTimeout(r, 150));
      (async () => {
        show(); show(); await settle();
        await glaze.files.save('a.png', 'data:image/png;base64,AAAA', { scope: 'global' });
        show(); await settle();
        await glaze.files.remove('a.png', { scope: 'global' });
        show(); await settle();
        glaze.ui.toast('done');
      })();`,
  })]);
  await page.evaluate(() => {
    const answer = window.pluginApp.answer;
    window.pluginApp.answer = async (r) => r.method === 'files.save'
      ? { ok: true, result: 'files/global/a.png' } : answer(r);
  });
  await expect.poll(() => toasts(page)).toEqual(['done']);
  expect(await lookups(page)).toHaveLength(3);
});

test('a file that was missing is found once it is there', async ({ page }) => {
  await setup(page, [plugin('p', {
    main: `${SHOW}
      show();
      setTimeout(() => { const i = show(); setTimeout(() => glaze.ui.toast(i.src.slice(0, 5)), 200); }, 1400);`,
  })], {}, () => {
    const answer = window.pluginApp.answer;
    let asked = 0;
    window.pluginApp.answer = async (r) => r.method === 'files.dataUrl' && !asked++
      ? { ok: true, result: null } : answer(r);
  });
  await expect.poll(() => toasts(page)).toEqual(['data:']);
});

test('the app tells a plugin\'s frames which files changed', async ({ page }) => {
  const main = `${SHOW} show(); glaze.plugin.on('again', show); setTimeout(() => glaze.ui.toast('up'), 200);`;
  await setup(page, [plugin('p', { main }), plugin('q', { main })]);
  await expect.poll(() => toasts(page)).toEqual(['up', 'up']);
  await page.evaluate(() => {
    window.glazePlugins.filesChanged('p', ['files/global/']);
    ['p', 'q'].forEach((id) => window.glazePlugins.relayEmit(id, 'again', null));
  });
  await expect.poll(() => page.evaluate(() =>
    window.__calls.filter((c) => c.request.method === 'files.dataUrl').map((c) => c.request.pluginId).sort()))
    .toEqual(['p', 'p', 'q']);
});

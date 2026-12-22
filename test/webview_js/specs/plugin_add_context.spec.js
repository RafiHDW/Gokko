// `event.addContext` in `generation:prepare` (Tavo's API): a message of its
// own after the chat history for one request. Kept apart from plugins.spec.js
// so other host changes appending tests there do not collide with these.
import { test, expect } from '@playwright/test';

const URL = '/test/webview_js/harness/plugins.html';

async function setup(page, plugins) {
  await page.goto(URL);
  await page.evaluate(async ({ list }) => {
    const load = async (p) => (await fetch('/assets/chat_webview/plugins/' + p)).text();
    const sdk = await load('plugin_sdk.js');
    const tavo = await load('compat/tavo_compat.js');
    window.pluginApp.setup({ sdk, compat: { tavo }, plugins: list });
  }, { list: plugins });
}

function plugin(id, extra) {
  return {
    pluginId: id,
    compat: null,
    main: null,
    panels: [],
    config: {},
    i18n: null,
    vars: { chat: {}, global: {} },
    storage: {},
    methods: ['ui.toast'],
    events: ['send', 'generation', 'chat', 'message'],
    messageActions: [],
    ...extra,
  };
}

async function prepare(page) {
  await expect.poll(() => page.evaluate(() => window.glazePlugins.hasSubscribers('generation:prepare'))).toBe(true);
  await page.waitForTimeout(300);
  return page.evaluate(() => window.glazePlugins.intercept('generation:prepare', { text: 'hi' }));
}

// Tavo lets `generation:prepare` add a message of its own after the chat
// history (`event.addContext`). PUSYA WARDROBE puts its note there in Tavo and
// falls back to gluing it onto the player's message where that is missing.
test('generation:prepare can add a context after the chat history', async ({ page }) => {
  await setup(page, [
    plugin('w', {
      compat: 'tavo',
      main: `
        tavo.plugin.on('generation:prepare', (e) => {
          e.addContext({ text: '[WARDROBE] note', role: 'system', position: { type: 'afterChatHistory' } });
        });
      `,
    }),
    plugin('x', {
      compat: 'tavo',
      main: `
        tavo.plugin.on('generation:prepare', (e) => {
          // A position Glaze cannot place throws, so the plugin's own
          // fallback (editing the text) still runs.
          try { e.addContext({ text: 'deep', position: { type: 'atDepth', depth: 3 } }); }
          catch (err) { e.text += ' [x]'; }
        });
      `,
    }),
    plugin('y', {
      compat: 'tavo',
      main: `
        tavo.plugin.on('generation:prepare', (e) => {
          e.addContext({ text: 'lost' });
          throw new Error('boom');
        });
      `,
    }),
  ]);
  const result = await prepare(page);
  expect(result.text).toBe('hi [x]');
  // A handler that throws keeps nothing it added.
  expect(result.contexts).toEqual([{ pluginId: 'w', text: '[WARDROBE] note', role: 'system' }]);
});

test('addContext caps the count and refuses inherited names as roles', async ({ page }) => {
  await setup(page, [
    plugin('w', {
      compat: 'tavo',
      main: `
        tavo.plugin.on('generation:prepare', (e) => {
          try { e.addContext({ text: 'odd', role: 'constructor' }); }
          catch (err) { e.text += ' [role]'; }
          let refused = 0;
          for (let i = 0; i < 12; i++) {
            try { e.addContext({ text: 'n' + i }); } catch (err) { refused++; }
          }
          e.text += ' [' + refused + ']';
        });
      `,
    }),
  ]);
  const result = await prepare(page);
  expect(result.text).toBe('hi [role] [4]');
  expect(result.contexts).toHaveLength(8);
});

test('isolate handler limits, failed callbacks and subsequent requests', async ({ page }) => {
  await setup(page, [
    plugin('denied', { compat: 'tavo', events: ['send'], main: `
      tavo.plugin.on('generation:prepare', e => e.addContext({ text: 'forbidden' }));
    ` }),
    plugin('a', { compat: 'tavo', main: `
      let previous, first = true;
      tavo.plugin.on('generation:prepare', async e => {
        previous = e;
        e.addContext({ text: 'lost' });
        throw new Error('rollback');
      });
      tavo.plugin.on('generation:prepare', e => {
        if (!first) return;
        previous.addContext({ text: 'late' });
        for (let i = 0; i < 8; i++) e.addContext({ text: 'note' + i, role: 'user' });
      });
      tavo.plugin.on('generation:prepare', e => {
        if (!first) return;
        first = false;
        for (const bad of [null, {}, {text:' '}, {text:42}, {text:'x',role:['system']},
          {text:'x',role:null}, {text:'x',position:'beforeChatHistory'}]) {
          try { e.addContext(bad); } catch (_) { e.text += '!'; }
        }
        e.addContext({ text:'x'.repeat(20001), role:'assistant', position:'afterChatHistory' });
      });
    ` }),
  ]);
  const result = await prepare(page);
  expect(result.text).toBe('hi!!!!!!!');
  expect(result.contexts).toHaveLength(9);
  expect(result.contexts.every(c => c.pluginId === 'a')).toBe(true);
  expect(result.contexts[8]).toMatchObject({ text:'x'.repeat(20000), role:'assistant' });
  expect(await prepare(page)).toEqual({ text:'hi', cancelled:false });
});

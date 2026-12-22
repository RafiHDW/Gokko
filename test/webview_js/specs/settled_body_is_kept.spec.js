// An update that changes only a badge must leave the message body alone
// (docs/audits/bugs-plugins.md, finding 2). Rewriting it closed the sections
// the reader had opened and ran a card's scripts a second time.
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';
const CARD = '<details><summary>Stats</summary>HP 10</details>\n\nPlain text.';

async function boot(page, message, { scripts = false } = {}) {
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate(([m, s]) => {
    window.bridge.setAllowMessageScripts(s);
    window.__base = { id: 'a1', role: 'assistant', timestamp: 1767225600000, isError: false, ...m };
    window.__root = (within = '.msg-body') =>
      document.querySelector(`[data-message-id="a1"] ${within} .message-content`)
        .shadowRoot.querySelector('.glaze-message');
    window.__update = async (changes) => {
      window.bridge.updateMessage(JSON.stringify({ ...window.__base, ...changes }));
      await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done)));
    };
    window.bridge.setMessages(JSON.stringify([window.__base]));
  }, [message, scripts]);
}

test('a badge update keeps an opened section open', async ({ page }) => {
  await boot(page, { text: CARD });
  const state = await page.evaluate(async () => {
    window.__root().querySelector('details').open = true;
    await window.__update({ memoryStatus: 'MEM', genTime: '3.2s', tokens: 120, gameTime: 'Day 2' });
    return {
      open: window.__root().querySelector('details').open,
      badge: document.querySelector('.msg-memory-badge')?.textContent,
      clock: document.querySelector('.msg-game-time')?.textContent,
    };
  });
  expect(state.open).toBe(true);
  expect(state.badge).toBe('MEM');
  expect(state.clock).toContain('Day 2');
});

test('a section opened in the reasoning panel or in an error stays open', async ({ page }) => {
  await boot(page, { text: 'Hello.', reasoning: CARD });
  expect(await page.evaluate(async () => {
    const root = () => window.__root('.msg-reasoning-inner');
    root().querySelector('details').open = true;
    await window.__update({ tokens: 120 });
    return root().querySelector('details').open;
  })).toBe(true);

  await boot(page, { text: CARD, isError: true });
  expect(await page.evaluate(async () => {
    window.__root().querySelector('details').open = true;
    await window.__update({ memoryStatus: 'MEM' });
    return window.__root().querySelector('details').open;
  })).toBe(true);
});

test('a badge update does not run a card script again', async ({ page }) => {
  await boot(page, {
    text: '<div class="n">0</div><script>window.__runs = (window.__runs || 0) + 1;</script>',
  }, { scripts: true });
  const runs = await page.evaluate(async () => {
    const before = window.__runs;
    await window.__update({ memoryStatus: 'MEM' });
    return [before, window.__runs];
  });
  expect(runs[0]).toBeGreaterThan(0);
  expect(runs[1]).toBe(runs[0]);
});

test('a badge update keeps a section opened in a translation', async ({ page }) => {
  await boot(page, { text: 'Original.' });
  const open = await page.evaluate(async (card) => {
    window.bridge.batterySaver = true;
    window.bridge.setTranslation(JSON.stringify({ id: 'a1', original: 'Original.', text: card }));
    window.__root().querySelector('details').open = true;
    await window.__update({ memoryStatus: 'MEM' });
    return window.__root().querySelector('details').open;
  }, CARD);
  expect(open).toBe(true);
});

test('text, reasoning and settings that did change are still written', async ({ page }) => {
  await boot(page, { text: CARD, reasoning: 'First thought.' });
  const seen = await page.evaluate(async () => {
    await window.__update({ text: 'New text.', reasoning: 'Second thought.' });
    const text = window.__root().textContent;
    const reasoning = window.__root('.msg-reasoning-inner').textContent;
    await window.__update({ text: 'New text.', reasoning: null });
    const gone = !document.querySelector('.msg-reasoning');
    window.bridge.setSearch('New', 0);
    window.bridge.setSearch('', -1);
    await window.__update({ text: 'New text.', tokens: 5 });
    return { text, reasoning, gone, marks: window.__root().querySelectorAll('.search-highlight-text').length };
  });
  expect(seen.text).toContain('New text.');
  expect(seen.reasoning).toContain('Second thought.');
  expect(seen.gone).toBe(true);
  expect(seen.marks).toBe(0);
});

test('a stylesheet error held back during a reply is reported when it ends', async ({ page }) => {
  await boot(page, { text: 'Start.' });
  const reports = await page.evaluate(async () => {
    const text = '<style>@page { margin: 0 }</style><p>Card</p>';
    const plain = window.__root().children.length;
    window.bridge.isGenerating = true;
    await window.__update({ text });
    const during = window.__root().children.length;
    window.bridge.isGenerating = false;
    await window.__update({ text, tokens: 5 });
    return { plain, during, after: window.__root().children.length };
  });
  expect(reports.after).toBe(reports.during + 1);
});

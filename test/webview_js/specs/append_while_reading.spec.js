// A reply that arrives while the reader is up in the chat must not mount every
// row between them and the end (docs/audits/bugs-plugins.md, finding 1).
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';

async function boot(page, count) {
  await page.setViewportSize({ width: 400, height: 700 });
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate((n) => {
    window.__msg = (i, extra = {}) => ({
      id: 'm' + i,
      role: i % 2 ? 'user' : 'assistant',
      text: `Message ${i}. ` + 'lorem ipsum dolor sit amet '.repeat(3),
      timestamp: 1767225600000,
      isUser: i % 2 === 1,
      ...extra,
    });
    window.bridge.setMessages(JSON.stringify(Array.from({ length: n }, (_, i) => window.__msg(i))));
  }, count);
  await page.waitForTimeout(500);
}

const mounted = (page) =>
  page.evaluate(() => document.querySelectorAll('#chat-container .message-section').length);

const scrollTo = async (page, top) => {
  await page.evaluate((y) => { window.bridge.virtualList.container.scrollTop = y; }, top);
  await page.waitForTimeout(400);
};

/** Mounted rows at the append itself, before any observer trims the window. */
const appendAndCount = (page, from, count) =>
  page.evaluate(([f, n]) => {
    const rows = Array.from({ length: n }, (_, k) => window.__msg(f + k));
    window.bridge.appendMessages(JSON.stringify(rows));
    return document.querySelectorAll('#chat-container .message-section').length;
  }, [from, count]);

test('an append leaves the window alone while the reader is far up', async ({ page }) => {
  await boot(page, 400);
  await scrollTo(page, 2000);
  const before = await mounted(page);
  const during = await appendAndCount(page, 400, 1);
  expect(during).toBeLessThanOrEqual(before + 1);

  // The new row is there for a reader who comes down to it.
  await page.evaluate(() => window.bridge.scrollToBottom());
  await page.waitForTimeout(400);
  await expect(page.locator('.message-section[data-message-id="m400"]')).toBeInViewport();
});

test('a row appended just below the reader is mounted when they reach it', async ({ page }) => {
  await boot(page, 6);
  await page.evaluate(() => {
    const long = window.__msg(6, { text: 'A long reply. '.repeat(900) });
    window.bridge.appendMessage(JSON.stringify(long));
  });
  await page.waitForTimeout(300);
  await scrollTo(page, 1500);
  await appendAndCount(page, 7, 1);
  await page.waitForTimeout(200);
  await expect(page.locator('.message-section[data-message-id="m7"]')).toBeAttached();
});

// Each day's line sits above the first message of that day, however the pages
// of older messages were cut (docs/audits/bugs-plugins.md, finding 9).
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';
const at = (day) => new Date(2025, 11, day, 12).getTime();
const msg = (id, day) => ({ id, role: 'assistant', text: id, timestamp: at(day), messageIndex: 0 });

/** The whole list in order: message ids, and `|day` for a date line. */
const order = (page) =>
  page.evaluate(() => window.bridge.virtualList.items.map((it) =>
    it.el.dataset.messageId || '|' + it.el.dataset.dateSeparator.slice(-2)));

async function open(page, messages) {
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate((m) => window.bridge.setMessages(m), JSON.stringify(messages));
}
const prepend = async (page, messages) => {
  await page.evaluate((m) => window.bridge.prependMessages(m), JSON.stringify(messages));
  // The old first line of a day that went on goes once the page has settled.
  await page.waitForTimeout(600);
};

test('a day split over two pages keeps one line, at its first message', async ({ page }) => {
  await open(page, [msg('e', 31), msg('f', 31)]);
  await prepend(page, [msg('c', 30), msg('d', 31)]);
  expect(await order(page)).toEqual(['|30', 'c', '|31', 'd', 'e', 'f']);
  await prepend(page, [msg('a', 29), msg('b', 30)]);
  expect(await order(page)).toEqual(['|29', 'a', '|30', 'b', 'c', '|31', 'd', 'e', 'f']);

  // What is on screen is in the same order.
  const shown = await page.evaluate(() =>
    [...document.querySelectorAll('#chat-container > :not(.vl-spacer)')]
      .map((el) => el.dataset.messageId || '|' + el.dataset.dateSeparator.slice(-2)));
  expect(shown).toEqual(await order(page));
});

test('dropping the repeated line does not move the reader', async ({ page }) => {
  const long = (id) => ({ ...msg(id, 31), text: 'A long message. '.repeat(120) });
  await open(page, ['k', 'l', 'm', 'n'].map(long));
  await page.waitForTimeout(400);
  await page.evaluate(() => { window.bridge.virtualList.container.scrollTop = 0; });
  await page.waitForTimeout(300);
  const topOfK = () => page.evaluate(() =>
    document.querySelector('.message-section[data-message-id="k"]').getBoundingClientRect().top);
  const before = await topOfK();
  await prepend(page, ['g', 'h', 'i', 'j'].map(long));
  expect(await order(page)).toEqual(['|31', 'g', 'h', 'i', 'j', 'k', 'l', 'm', 'n']);
  expect(Math.abs(await topOfK() - before)).toBeLessThan(4);
});

test('a page that ends on another day leaves the next line alone', async ({ page }) => {
  await open(page, [msg('c', 31)]);
  await prepend(page, [msg('a', 30), msg('b', 30)]);
  expect(await order(page)).toEqual(['|30', 'a', 'b', '|31', 'c']);
});

test('a message after an older page gets no second line for its day', async ({ page }) => {
  await open(page, [msg('b', 31)]);
  await prepend(page, [msg('a', 30)]);
  await page.evaluate((m) => window.bridge.appendMessage(m), JSON.stringify(msg('c', 31)));
  expect(await order(page)).toEqual(['|30', 'a', '|31', 'b', 'c']);
});

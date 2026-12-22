// A reply that a failure cut off keeps its text and carries `replyIssue`, the
// line Flutter wrote about it. The notice sits between the body and the footer
// and follows the variation on screen.
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';

const message = (extra = {}) =>
  JSON.stringify({
    id: 'a1',
    role: 'assistant',
    text: 'She opened her mouth to',
    timestamp: 1767225600000,
    isUser: false,
    isAssistant: true,
    isSystem: false,
    displayName: 'Alice',
    isError: false,
    isHidden: false,
    isGenerating: false,
    isPostGenRunning: false,
    swipeIndex: 0,
    swipeTotal: 1,
    ...extra,
  });

const order = (page) =>
  page.evaluate(() =>
    [...document.querySelector('[data-message-id="a1"] .msg-content-stack').children].map(
      (child) => child.classList[0],
    ),
  );

test('the notice shows its line as text and follows the variation', async ({ page }) => {
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  const line = 'Reply cut off: <img src=x> overloaded';
  await page.evaluate((m) => window.bridge.setMessages(`[${m}]`), message({ replyIssue: line }));

  const notice = page.locator('[data-message-id="a1"] .msg-reply-issue');
  await expect(notice).toHaveText(line);
  await expect(notice.locator('svg')).toHaveCount(1);
  await expect(notice.locator('img')).toHaveCount(0);
  expect((await order(page)).slice(-2)).toEqual(['msg-reply-issue', 'msg-footer']);

  // Updating the same variation does not stack a second notice.
  await page.evaluate((m) => window.bridge.updateMessage(m), message({ replyIssue: 'Other' }));
  await expect(notice).toHaveText('Other');
  await expect(notice).toHaveCount(1);
  expect((await order(page)).slice(-2)).toEqual(['msg-reply-issue', 'msg-footer']);

  await page.evaluate((m) => window.bridge.updateMessage(m), message());
  await expect(notice).toHaveCount(0);
});

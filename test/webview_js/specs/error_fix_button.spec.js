// A failed reply carries `errorFix`, the label of the one thing that would fix
// it. The error window draws a button for it and tells Flutter when pressed.
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';

async function boot(page) {
  const failures = [];
  page.on('pageerror', (error) => failures.push(String(error)));
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate(() => {
    window.__M = (id, text, extra = {}) =>
      JSON.stringify({
        id,
        role: 'assistant',
        text,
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
  });
  page.__failures = failures;
  return page;
}

const button = (page) => page.locator('[data-message-id="a1"].message-section .error-fix-btn');

test('a failed reply offers its fix and reports the press', async ({ page }) => {
  await boot(page);
  await page.evaluate(() => {
    window.__calls = [];
    window.bridge._sendToFlutter = (name, args) => window.__calls.push([name, args]);
    window.bridge.setMessages(
      `[${window.__M('a1', 'HTTP 401', { isError: true, errorFix: 'Edit connection' })}]`,
    );
  });
  await expect(button(page)).toHaveText('Edit connection');
  await button(page).click();
  expect(await page.evaluate(() => window.__calls.filter(([n]) => n === 'onErrorFixClick'))).toEqual([
    ['onErrorFixClick', ['a1']],
  ]);
  expect(page.__failures).toEqual([]);
});

test('the button follows the message as it fails and recovers', async ({ page }) => {
  await boot(page);
  await page.evaluate(() => window.bridge.setMessages(`[${window.__M('a1', 'Hello')}]`));
  await expect(button(page)).toHaveCount(0);
  await page.evaluate(() =>
    window.bridge.updateMessage(
      window.__M('a1', 'HTTP 503', { isError: true, errorFix: 'Change model' }),
    ),
  );
  await expect(button(page)).toHaveText('Change model');
  await page.evaluate(() =>
    window.bridge.updateMessage(window.__M('a1', 'Failed', { isError: true })),
  );
  await expect(button(page)).toHaveCount(0);
  await page.evaluate(() => window.bridge.updateMessage(window.__M('a1', 'Hello again')));
  await expect(page.locator('.error-window')).toHaveCount(0);
  expect(page.__failures).toEqual([]);
});

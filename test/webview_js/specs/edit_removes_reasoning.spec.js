// Deleting a message's whole thinking block in the editor.
//
// Flutter leaves `reasoning` out of a message that has none. The page took that
// for "unchanged" and kept the old thinking on the section, which the end of
// the edit drew again and the next edit opened with — saving that put the
// deleted thinking back into the chat.
import { test, expect } from '@playwright/test';

const message = (reasoning) => ({
  id: 'c1', role: 'assistant', text: 'the reply',
  ...(reasoning ? { reasoning } : {}),
  timestamp: 1767225600000, isUser: false, isAssistant: true,
  isSystem: false, isError: false, isHidden: false, isTyping: false,
  isGenerating: false, isPostGenRunning: false,
});

/** What the thinking panel shows and what the editor opens with. */
async function editTo(page, reasoning, updateFirst) {
  await page.goto('/assets/chat_webview/index.html');
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate((m) => window.bridge.setMessages(JSON.stringify([m])),
    message('a thought, looping looping'));
  await page.waitForSelector('[data-message-id="c1"] .msg-reasoning');
  return page.evaluate(({ m, updateFirst }) => {
    const { bridge } = window;
    const update = () => {
      bridge.updateMessage(JSON.stringify(m));
      bridge.flush();
    };
    bridge.startEdit('c1');
    if (updateFirst) update();
    bridge.stopEdit('c1');
    if (!updateFirst) update();

    const section = document.querySelector('[data-message-id="c1"]');
    const host = section.querySelector('.msg-reasoning-inner .message-content');
    const shown =
      host?.shadowRoot.querySelector('.glaze-message').textContent ?? null;
    bridge.startEdit('c1');
    return { shown, editor: section.querySelector('.edit-textarea').value };
  }, { m: message(reasoning), updateFirst });
}

// Flutter's update and the end of the edit can land in either order.
for (const updateFirst of [true, false]) {
  const order = updateFirst ? 'before' : 'after';

  test(`deleted thinking stays deleted, saved ${order} the editor closes`, async ({ page }) => {
    expect(await editTo(page, null, updateFirst))
      .toEqual({ shown: null, editor: 'the reply' });
  });

  test(`shortened thinking is shown, saved ${order} the editor closes`, async ({ page }) => {
    expect(await editTo(page, 'a thought', updateFirst)).toEqual({
      shown: 'a thought',
      editor: '<think>\na thought\n</think>\nthe reply',
    });
  });
}

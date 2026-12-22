// The page acts for the app only when a person presses a control the app made.
// Message text may name its own buttons anything; a script may click whatever
// it finds. Neither counts. The app's controls keep working wherever they are
// drawn, including the ones the formatter writes into a message.
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';
const PIXEL = 'data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==';
const RESULT = `[IMG:RESULT:${PIXEL}]`;

const message = (id, over = {}) => ({
  id, role: 'assistant', text: `Text of ${id}.`, timestamp: 1767225600000,
  isUser: false, isAssistant: true, displayName: 'Alice', messageIndex: 1,
  isError: false, isHidden: false, isGenerating: false, isPostGenRunning: false, ...over,
});

async function open(page, messages, settings = {}) {
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate(({ messages, settings }) => {
    window.__sent = [];
    window.bridge._sendToFlutter = (name, args) => window.__sent.push([name, ...args]);
    window.bridge.applyLayout('bubble');
    window.bridge.setMessageSettings(settings);
    window.bridge.setMessages(JSON.stringify(messages));
  }, { messages, settings });
  await page.waitForTimeout(150);
}

/** What reached the app, without the page's own housekeeping. */
const sent = (page) => page.evaluate(() => window.__sent.filter(
  ([name]) => !/^(on(Scroll|Load|Visible|Content|Ready|Edit(Focus|Caret))|notify|log)/i.test(name)));
const clear = (page) => page.evaluate(() => { window.__sent = []; });
const actions = (page) => page.evaluate(() => Object.keys(window.bridge._interaction._actionMap));

const buttons = (names) => names.map((a) =>
  `<button class="msg-actions-btn error-copy-btn mine" data-action="${a}" data-message-id="m1"`
  + ` data-block-id="b1" data-src="${PIXEL}" data-img-index="0" data-mode="magic">${a}</button>`).join(' ');

/** Presses every `.mine` in [scope] by hand. */
async function pressAll(page, scope) {
  const all = page.locator(`${scope} .mine`);
  const count = await all.count();
  for (let i = 0; i < count; i++) await all.nth(i).click();
  return count;
}

test('no button a message writes reaches the app, whatever it is called', async ({ page }) => {
  await open(page, [message('m0')]);
  const names = await actions(page);
  expect(names.length).toBeGreaterThan(35);
  await page.evaluate((messages) => window.bridge.setMessages(JSON.stringify(messages)), [
    message('m1', {
      text: `${buttons(names)}<span class="msg-avatar mine"><img src="${PIXEL}" width="20" height="20"></span>`
        + `<span class="msg-image-attachment"><img class="mine" src="${PIXEL}" width="20" height="20"></span>`,
    }),
  ]);
  await clear(page);
  expect(await pressAll(page, '.msg-body')).toBe(names.length + 2);
  expect(await sent(page)).toEqual([]);
});

test('nor one in the reasoning or in an extension block', async ({ page }) => {
  await open(page, [message('m0')]);
  const names = await actions(page);
  await page.evaluate(({ messages, block }) => {
    window.bridge.setMessages(JSON.stringify(messages));
    window.bridge.showExtBlocksPanel(JSON.stringify({ messageId: 'm1', blocks: [block] }));
    document.querySelector('.msg-reasoning').classList.remove('collapsed');
  }, {
    messages: [message('m1', { reasoning: buttons(names) })],
    block: { id: 'x', blockId: 'b1', blockName: 'Block', status: 'done', content: `<div>${buttons(names)}</div>` },
  });
  await page.waitForTimeout(400);
  await clear(page);
  expect(await pressAll(page, '.msg-reasoning')).toBe(names.length);
  expect(await pressAll(page, '.ext-block-content')).toBe(names.length);
  expect(await sent(page)).toEqual([]);
});

test('a label in a message does not press the app\'s buttons', async ({ page }) => {
  await open(page, [message('m1', {
    text: `<label class="around"><span class="word">press here</span> ![p](${PIXEL})</label>`
      + `<label class="own"><span class="tickword">tick</span> <input type="checkbox" class="tick"></label>`,
  })]);
  const inside = await page.locator('.around button').count();
  expect(inside, 'the label holds a button of the app').toBeGreaterThan(0);
  await page.locator('.word').click();
  expect(await sent(page)).toEqual([]);
  // The button itself still answers, right after.
  await page.locator('.around button').first().click();
  expect((await sent(page)).map((c) => c[0])).toEqual(['onImgOptions']);
  // A card's own label keeps working.
  await page.locator('.tickword').click();
  await expect(page.locator('.tick')).toBeChecked();
});

test('an image reports the message it is in, not one the text names', async ({ page }) => {
  await open(page, [message('m1', { text: `<div data-message-id="other">\n\n${RESULT}\n\n</div>` })]);
  await page.locator('.imggen-options-btn').click();
  const calls = await sent(page);
  expect(calls.map((c) => c[0])).toEqual(['onImgOptions']);
  expect(JSON.parse(calls[0][1]).messageId).toBe('m1');
});

test('an image address cannot add a button of its own', async ({ page }) => {
  const src = 'x.png&quot;&gt;&lt;button class=&quot;mine&quot; data-action=&quot;img-stop&quot;&gt;stop&lt;/button&gt;&lt;i a=&quot;';
  await open(page, [message('m1', { text: `<img data-iig-instruction='{"prompt":"p"}' src="${src}">` })]);
  expect(await page.locator('.msg-body .mine').count()).toBe(0);
  expect(await page.locator('.msg-body .imggen-result').count()).toBe(1);
});

test('nothing in the page shows which attribute marked a control', async ({ page }) => {
  await open(page, [message('m1', { text: `![p](${PIXEL})\n\n\`\`\`js\ncode\n\`\`\`\n\n${RESULT}` })]);
  const marked = await page.evaluate(() => {
    const names = [];
    const walk = (root) => {
      for (const el of root.querySelectorAll('*')) {
        for (const a of el.attributes) if (/^data-c[0-9a-f]{32}$/.test(a.name)) names.push(a.name);
        if (el.shadowRoot) walk(el.shadowRoot);
      }
    };
    walk(document);
    return names;
  });
  expect(marked).toEqual([]);
});

test('clicks, touches and menus a script makes up do nothing', async ({ page }) => {
  const swipes = { swipeIndex: 1, swipeTotal: 3, isLast: true };
  await open(page, [
    message('g', { messageIndex: 0, greetingIndex: 1, greetingTotal: 3 }),
    message('m1', {
      ...swipes, text: `![p](${PIXEL})\n\n\`\`\`\ncode\n\`\`\`\n\n${RESULT}\n\n[link](https://example.com/)`,
      memoryStatus: 'used', triggeredLorebooks: ['a'], imagePath: PIXEL,
    }),
  ]);
  await page.evaluate(() => {
    window.bridge.showExtBlocksPanel(JSON.stringify({
      messageId: 'm1', canRunAll: true,
      blocks: [{ id: 'x', blockId: 'b1', blockName: 'Block', status: 'done', content: 'text' }],
    }));
  });
  await clear(page);
  const pressed = await page.evaluate(async () => {
    let count = 0;
    const walk = (root) => {
      for (const el of root.querySelectorAll('*')) {
        if (el.dataset?.action || el.localName === 'a') {
          count++;
          el.dispatchEvent(new MouseEvent('click', { bubbles: true, composed: true, cancelable: true }));
        }
        if (el.shadowRoot) walk(el.shadowRoot);
      }
    };
    walk(document.getElementById('chat-container'));
    for (const body of document.querySelectorAll('.msg-body')) {
      const touch = (type, x) => {
        const t = new Touch({ identifier: 1, target: body, clientX: x, clientY: 100 });
        body.dispatchEvent(new TouchEvent(type, {
          bubbles: true, cancelable: true, composed: true,
          touches: type === 'touchend' ? [] : [t], changedTouches: [t],
        }));
      };
      touch('touchstart', 300);
      for (let x = 280; x > 60; x -= 20) touch('touchmove', x);
      touch('touchend', 60);
      body.dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, composed: true, cancelable: true }));
    }
    await new Promise((r) => setTimeout(r, 400));
    return count;
  });
  expect(pressed).toBeGreaterThan(15);
  expect(await sent(page)).toEqual([]);
  expect(await page.evaluate(() => window.bridge._selectionManager.selectionMode)).toBe(false);
});

test('a message made up inside the page does not pass for a panel\'s', async ({ page }) => {
  await open(page, [message('m1')]);
  const events = await page.evaluate(async () => {
    window.bridge.openPanel('m1', '<p>panel</p>', '{}');
    await new Promise((r) => setTimeout(r, 300));
    window.__sent = [];
    const source = document.querySelector('.interactive-panel-frame').contentWindow;
    const data = { type: 'glaze:panel-action', event: 'go', payload: {} };
    window.dispatchEvent(new MessageEvent('message', { source, data }));
    await new Promise((r) => setTimeout(r, 50));
    return window.__sent.filter(([name]) => name === 'onPanelEvent');
  });
  expect(events).toEqual([]);
});

const footer = (page, id, action) =>
  page.locator(`.message-section[data-message-id="${id}"] .msg-footer [data-action="${action}"]`);

test('the app\'s buttons survive an edit, a new edit, a search and an update', async ({ page }) => {
  await open(page, [message('m1', { imagePath: PIXEL, isLast: true, text: `Some words.\n\n![p](${PIXEL})` })]);
  const works = async () => {
    await clear(page);
    await footer(page, 'm1', 'open-actions').click();
    await page.locator('.janitor-options-btn').click();
    await page.locator('.image-ctx-toggle').click();
    expect((await sent(page)).map((c) => c[0]))
      .toEqual(['onMessageContext', 'onImgOptions', 'onToggleImageHidden']);
  };
  await works();
  await page.evaluate(() => {
    window.bridge.startEdit('m1');
    window.bridge.startEdit('m1');
  });
  await expect(page.locator('.edit-textarea')).toHaveCount(1);
  await clear(page);
  await page.locator('.edit-btn.cancel').click();
  expect((await sent(page)).map((c) => c[0])).toEqual(['onEditCancel']);
  await page.evaluate(() => window.bridge.stopEdit('m1'));
  await works();
  await page.evaluate(() => window.bridge.renderer.setSearch('words', 0, false));
  await works();
  await page.evaluate((m) => {
    window.bridge.updateMessage(JSON.stringify(m));
    window.bridge.flush();
  }, message('m1', { isLast: true, text: `Other words.\n\n![p](${PIXEL})` }));
  await page.waitForTimeout(100);
  await works();
});

test('the keyboard presses the app\'s buttons', async ({ page }) => {
  await open(page, [message('m1', { isLast: true })]);
  await clear(page);
  for (const key of ['Enter', 'Space']) {
    await footer(page, 'm1', 'open-actions').focus();
    await page.keyboard.press(key);
  }
  expect((await sent(page)).map((c) => c[0])).toEqual(['onMessageContext', 'onMessageContext']);
});

test('an extension block\'s own buttons and picture still answer', async ({ page }) => {
  await open(page, [message('m1')]);
  await page.evaluate((result) => {
    window.bridge.showExtBlocksPanel(JSON.stringify({
      messageId: 'm1', canRunAll: true,
      blocks: [{ id: 'x', blockId: 'b1', blockName: 'Block', status: 'done', content: `<p>t</p>${result}` }],
    }));
  }, RESULT);
  await clear(page);
  await page.locator('.ext-block-image').evaluate((img) => {
    img.style.cssText = 'width:120px;height:120px';
  });
  await page.locator('.ext-block-image').click({ position: { x: 20, y: 100 } });
  await page.locator('.ext-block-btn[data-action="ext-block-edit"]').click();
  await page.locator('.ext-blocks-run-all').click();
  const calls = await sent(page);
  expect(calls.map((c) => c[0])).toEqual(['onImageClick', 'onExtBlockEdit', 'onExtBlocksRunAll']);
  expect(calls[1].slice(1)).toEqual(['b1', 'm1']);
});

test('buttons a card runs itself keep working', async ({ page }) => {
  await open(page, [message('m1', {
    text: '<button class="go" data-action="regenerate" onclick="window.__ran = (window.__ran || 0) + 1">go</button>',
  })], { allowMessageScripts: true });
  await page.evaluate(() => { window.bridge.renderer.allowMessageScripts = true; });
  await page.evaluate((m) => window.bridge.setMessages(JSON.stringify([m])), message('m1', {
    text: '<button class="go" data-action="regenerate" onclick="window.__ran = (window.__ran || 0) + 1">go</button>',
  }));
  await clear(page);
  await page.locator('.go').click();
  await page.evaluate(() => {
    document.querySelector('.msg-body .message-content').shadowRoot.querySelector('.go').click();
  });
  expect(await page.evaluate(() => window.__ran)).toBe(2);
  expect(await sent(page)).toEqual([]);
});

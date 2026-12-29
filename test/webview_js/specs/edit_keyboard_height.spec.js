// An edited message's textarea keeps the full height of its message while the
// soft keyboard is up, and the chat scrolls to keep the caret in the part the
// keyboard and the composer leave visible — but never faster than a limited
// speed while the caret is being dragged.
//
// A dragged caret is wherever the finger is. Scrolled back into view on every
// move, it lands on the next line under the same finger and is scrolled again:
// measured on an Android emulator, a finger resting 1cm past the composer's
// edge threw the chat 30 lines away in under half a second.
import { test, expect } from '@playwright/test';

const COMPOSER = 130;
const KEYBOARD = 300;

async function openChatAndEdit(page) {
  await page.goto('/assets/chat_webview/index.html');
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate((composer) => {
    const long = Array.from({ length: 120 }, (_, i) => `line ${i} of the reply`).join('\n');
    const msgs = [];
    for (let i = 0; i < 6; i++) {
      msgs.push({
        id: `m${i}`, role: 'assistant', text: i === 5 ? long : `short ${i}`,
        timestamp: 1767225600000, isUser: false, isAssistant: true,
        isSystem: false, isError: false, isHidden: false, isTyping: false,
        isGenerating: false, isPostGenRunning: false,
      });
    }
    window.bridge.setMessages(JSON.stringify(msgs));
    window.bridge.setBottomPadding(composer, 0);
  }, COMPOSER);
  await page.waitForTimeout(300);
  await page.evaluate(() => window.bridge.startEdit('m5'));
  await page.waitForTimeout(200);
}

async function raiseKeyboard(page) {
  await page.evaluate((inset) => {
    window.bridge.setBottomPadding(inset, 0);
    const key = window.__glazeChrome.handshake().split(':')[0];
    window.__glazeChrome.apply(key, JSON.stringify({
      layout: { softKeyboard: true, inset },
      header: { show: false }, composer: { show: false }, drawer: { show: false },
    }));
  }, COMPOSER + KEYBOARD);
  await page.waitForTimeout(100);
}

function measure(page) {
  return page.evaluate(() => {
    const c = document.getElementById('chat-container');
    const ta = document.querySelector('[data-message-id="m5"] .edit-textarea');
    return {
      height: ta.getBoundingClientRect().height,
      scrollable: ta.scrollHeight > ta.clientHeight + 1,
      visible: c.clientHeight - (parseFloat(c.style.paddingBottom) || 0),
    };
  });
}

// Moves the caret without the browser's own reveal (setSelectionRange does not
// scroll), then reports where the caret's line landed against the visible part.
function moveCaretTo(page, line) {
  return page.evaluate(async (line) => {
    const c = document.getElementById('chat-container');
    const ta = document.querySelector('[data-message-id="m5"] .edit-textarea');
    if (document.activeElement !== ta) ta.focus({ preventScroll: true });
    const offset = ta.value.split('\n').slice(0, line).join('\n').length + (line ? 1 : 0);
    ta.setSelectionRange(offset, offset);
    // The chat follows at a limited speed: wait until it has arrived.
    for (let last = null, still = 0; still < 5;) {
      await new Promise((r) => setTimeout(r, 50));
      still = c.scrollTop === last ? still + 1 : 0;
      last = c.scrollTop;
    }
    const style = getComputedStyle(ta);
    const lineHeight = parseFloat(style.lineHeight);
    const box = ta.getBoundingClientRect();
    const caretTop = box.top + parseFloat(style.borderTopWidth)
      + parseFloat(style.paddingTop) + line * lineHeight;
    return {
      caretTop,
      visibleTop: c.getBoundingClientRect().top + (parseFloat(c.style.paddingTop) || 0),
      scrollTop: c.scrollTop,
      caretBottom: caretTop + lineHeight,
      visibleBottom: c.getBoundingClientRect().top + c.clientHeight
        - (parseFloat(c.style.paddingBottom) || 0),
      docTop: document.scrollingElement.scrollTop,
    };
  }, line);
}

test('the edited textarea grows to its content while no keyboard is up', async ({ page }) => {
  await openChatAndEdit(page);
  const m = await measure(page);
  expect(m.height).toBeGreaterThan(m.visible);
});

test('with the keyboard up the edited textarea keeps its full height', async ({ page }) => {
  await openChatAndEdit(page);
  const before = await measure(page);
  await raiseKeyboard(page);
  const m = await measure(page);
  expect(m.height).toBe(before.height);
  expect(m.scrollable).toBe(false);
});

test('with the keyboard up a caret moved out of view is brought back', async ({ page }) => {
  await openChatAndEdit(page);
  await raiseKeyboard(page);
  await moveCaretTo(page, 115);
  const visible = await page.evaluate(() => {
    const c = document.getElementById('chat-container');
    return c.clientHeight - parseFloat(c.style.paddingBottom);
  });
  const inView = (r) => {
    expect(r.caretBottom).toBeLessThanOrEqual(r.visibleBottom + 1);
    expect(r.caretBottom).toBeGreaterThan(r.visibleBottom - visible);
    expect(r.docTop).toBe(0);
  };
  // Line by line in either direction, the way arrow keys or the space-bar
  // swipe move it.
  for (const line of [116, 117, 118, 119, 118, 117]) inView(await moveCaretTo(page, line));
});

// Holds a finger at [y] for [ms]: like a handle drag, every frame puts the
// caret on the line that is under that point now.
function holdCaretAt(page, y, ms) {
  return page.evaluate(async ({ y, ms }) => {
    const c = document.getElementById('chat-container');
    const ta = document.querySelector('[data-message-id="m5"] .edit-textarea');
    ta.focus({ preventScroll: true });
    const style = getComputedStyle(ta);
    const lines = ta.value.split('\n');
    const before = c.scrollTop;
    const t0 = performance.now();
    for (let i = 0; performance.now() - t0 < ms; i++) {
      const textTop = ta.getBoundingClientRect().top
        + parseFloat(style.borderTopWidth) + parseFloat(style.paddingTop);
      const line = Math.max(0, Math.min(lines.length - 1,
        Math.floor((y - textTop) / parseFloat(style.lineHeight))));
      // The finger trembles sideways by a character.
      const offset = lines.slice(0, line).join('\n').length + (line ? 1 : 0) + (i % 2);
      ta.setSelectionRange(offset, offset);
      await new Promise((r) => requestAnimationFrame(r));
    }
    return { moved: c.scrollTop - before, elapsed: performance.now() - t0 };
  }, { y, ms });
}

async function editMidMessage(page) {
  await openChatAndEdit(page);
  await raiseKeyboard(page);
  await page.waitForTimeout(800);
  return page.evaluate(() => {
    const c = document.getElementById('chat-container');
    c.scrollTop = c.scrollHeight / 3;
    return c.clientHeight - parseFloat(c.style.paddingBottom);
  });
}

test('a caret held just past the edge scrolls the chat slowly', async ({ page }) => {
  const visibleBottom = await editMidMessage(page);
  const r = await holdCaretAt(page, visibleBottom + 10, 1000);
  expect(r.moved).toBeGreaterThan(0);
  expect(r.moved).toBeLessThan(250);
});

test('a caret dragged far past the edge has a speed limit', async ({ page }) => {
  const visibleBottom = await editMidMessage(page);
  const r = await holdCaretAt(page, visibleBottom + 250, 1000);
  expect(r.moved).toBeGreaterThan(100);
  expect(r.moved).toBeLessThan((r.elapsed / 1000) * 500 + 100);
});

test('the browser is given no covered edge to reveal the caret past', async ({ page }) => {
  const padding = () => page.evaluate(() =>
    getComputedStyle(document.getElementById('chat-container')).scrollPaddingBottom);
  await openChatAndEdit(page);
  expect(await padding()).not.toBe('0px');
  await raiseKeyboard(page);
  expect(await padding()).toBe('0px');
  await page.evaluate(() => window.bridge.setEditKeyboardVisible(false));
  expect(await padding()).not.toBe('0px');
});

test('a caret the rising keyboard covers is brought back into view', async ({ page }) => {
  await openChatAndEdit(page);
  await moveCaretTo(page, 119);
  await page.evaluate(() => {
    const c = document.getElementById('chat-container');
    c.scrollTop = c.scrollHeight;
  });
  await raiseKeyboard(page);
  await page.waitForTimeout(700);
  const r = await page.evaluate(() => {
    const c = document.getElementById('chat-container');
    const ta = document.querySelector('[data-message-id="m5"] .edit-textarea');
    return {
      caretBottom: ta.getBoundingClientRect().bottom - 8,
      visibleBottom: c.clientHeight - parseFloat(c.style.paddingBottom),
    };
  });
  expect(r.caretBottom).toBeLessThanOrEqual(r.visibleBottom + 1);
});

test('typing brings an off-screen caret back at once', async ({ page }) => {
  await editMidMessage(page);
  const r = await page.evaluate(async () => {
    const c = document.getElementById('chat-container');
    const ta = document.querySelector('[data-message-id="m5"] .edit-textarea');
    ta.focus({ preventScroll: true });
    ta.setSelectionRange(0, 0);
    await new Promise((res) => setTimeout(res, 50));
    c.scrollTop = c.scrollHeight;
    ta.setRangeText('x', 0, 0, 'end');
    ta.dispatchEvent(new InputEvent('input', { bubbles: true }));
    for (let i = 0; i < 4; i++) await new Promise((res) => requestAnimationFrame(res));
    const style = getComputedStyle(ta);
    return ta.getBoundingClientRect().top + parseFloat(style.borderTopWidth)
      + parseFloat(style.paddingTop);
  });
  expect(r, 'the first line, not the box around it').toBeGreaterThanOrEqual(-1);
});

test('selecting everything leaves the chat where it is', async ({ page }) => {
  await editMidMessage(page);
  const moved = await page.evaluate(async () => {
    const c = document.getElementById('chat-container');
    const ta = document.querySelector('[data-message-id="m5"] .edit-textarea');
    ta.setSelectionRange(1000, 1004);
    await new Promise((r) => setTimeout(r, 50));
    const before = c.scrollTop;
    ta.setSelectionRange(0, ta.value.length);
    await new Promise((r) => setTimeout(r, 300));
    return c.scrollTop - before;
  });
  expect(moved).toBe(0);
});
test('without the keyboard the chat is left to the browser', async ({ page }) => {
  await openChatAndEdit(page);
  const before = await page.evaluate(() => document.getElementById('chat-container').scrollTop);
  await moveCaretTo(page, 0);
  await moveCaretTo(page, 119);
  const after = await page.evaluate(() => document.getElementById('chat-container').scrollTop);
  expect(after).toBe(before);
});

test('native header stays clear on upward moves and visible lines stay still', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await openChatAndEdit(page);
  await page.evaluate(() => window.bridge.setTopPadding(84));
  await raiseKeyboard(page);
  await moveCaretTo(page, 119);
  const up = await moveCaretTo(page, 40);
  expect(up.caretTop).toBeGreaterThanOrEqual(up.visibleTop - 1);
  expect(up.caretBottom).toBeLessThanOrEqual(up.visibleBottom + 1);
  expect(up.docTop).toBe(0);
  expect((await moveCaretTo(page, 41)).scrollTop).toBe(up.scrollTop);
  const start = await moveCaretTo(page, 0);
  expect(start.caretTop).toBeGreaterThanOrEqual(start.visibleTop - 1);
  expect(start.docTop).toBe(0);
});

test('cancel discards the draft and save forwards the complete replacement', async ({ page }) => {
  await openChatAndEdit(page);
  await raiseKeyboard(page);
  const original = await page.evaluate(() => {
    window.__sent = [];
    window.bridge._sendToFlutter = (name, args) => window.__sent.push([name, args]);
    const editor = document.querySelector('.edit-textarea');
    const text = editor.value;
    editor.value = 'discard this';
    return text;
  });
  await page.locator('.edit-btn.cancel').click();
  const restored = await page.evaluate((original) => {
    window.bridge.stopEdit('m5');
    window.bridge.startEdit('m5');
    const editor = document.querySelector('.edit-textarea');
    const same = editor.value === original;
    editor.value += '\n  saved  ';
    return same;
  }, original);
  await page.locator('.edit-btn.save').click();
  const events = {
    original,
    restored,
    sent: await page.evaluate(() => window.__sent.filter(([name]) => /onEdit(Save|Cancel)/.test(name))),
  };
  expect(events.restored).toBe(true);
  expect(events.sent).toEqual([
    ['onEditCancel', ['m5']],
    ['onEditSave', ['m5', events.original + '\n  saved  ']],
  ]);
});

const scrollTop = (page) =>
  page.evaluate(() => document.getElementById('chat-container').scrollTop);

const touch = (page) => page.evaluate(() => {
  document.querySelector('[data-message-id="m5"] .edit-textarea').dispatchEvent(
    new PointerEvent('pointerdown', { bubbles: true, pointerType: 'touch' }));
});

test('the rising keyboard does not go to a caret that was off screen', async ({ page }) => {
  await openChatAndEdit(page);
  // A fresh editor: the caret is at the end, the reader is at the start.
  await page.evaluate(() => { document.getElementById('chat-container').scrollTop = 0; });
  await page.waitForTimeout(100);
  const before = await scrollTop(page);
  await raiseKeyboard(page);
  await page.waitForTimeout(900);
  expect(await scrollTop(page)).toBe(before);
});

test('under a finger the caret is kept from the browser without a keyboard too', async ({ page }) => {
  await openChatAndEdit(page);
  const padding = () => page.evaluate(() =>
    getComputedStyle(document.getElementById('chat-container')).scrollPaddingBottom);
  expect(await padding()).not.toBe('0px');
  await touch(page);
  expect(await padding()).toBe('0px');

  const visibleBottom = await page.evaluate(() => {
    const c = document.getElementById('chat-container');
    c.scrollTop = c.scrollHeight / 3;
    return c.clientHeight - parseFloat(c.style.paddingBottom);
  });
  const r = await holdCaretAt(page, visibleBottom + 10, 1000);
  expect(r.moved).toBeGreaterThan(0);
  expect(r.moved).toBeLessThan(250);
});

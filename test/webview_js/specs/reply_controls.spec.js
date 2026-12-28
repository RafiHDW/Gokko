// The row under the newest reply: `‹ 1/1 ›`, Regenerate, Edit and the menu.
// One tap must start one reply, only on the newest reply, never on a greeting,
// never while something is running — and nothing written inside a message may
// set it off.
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';
const PHONE = { viewport: { width: 360, height: 720 }, isMobile: true, hasTouch: true };

const message = (id, role, over = {}) => ({
  id, role, text: `Text of ${id}. `.repeat(8), timestamp: 1767225600000,
  isUser: role === 'user', isAssistant: role !== 'user', displayName: role === 'user' ? 'You' : 'Alice',
  isError: false, isHidden: false, isGenerating: false, isPostGenRunning: false, ...over,
});
const greeting = (over) => message('g', 'assistant', { messageIndex: 0, swipeIndex: 0, swipeTotal: 1, ...over });
const asked = message('u', 'user', { messageIndex: 1 });
const reply = (over) => message('r', 'assistant', { messageIndex: 2, swipeIndex: 0, swipeTotal: 1, isLast: true, ...over });
const chat = (over) => [greeting(), asked, reply(over)];

async function open(page, messages, { layout = 'bubble', settings = {} } = {}) {
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  await page.evaluate(({ messages, layout, settings }) => {
    window.__sent = [];
    window.bridge._sendToFlutter = (name, args) => window.__sent.push([name, ...args]);
    window.bridge.applyLayout(layout);
    window.bridge.setMessageSettings({ disableSwipeRegeneration: true, ...settings });
    window.bridge.setMessages(JSON.stringify(messages));
  }, { messages, layout, settings });
  await page.waitForTimeout(150);
}

const section = (page, id) => page.locator(`.message-section[data-message-id="${id}"]`);
const next = (page, id) => section(page, id).locator('.msg-switcher-btn.next');
const pill = (page, id) => section(page, id).locator('.msg-regenerate-pill');
const box = (page) => page.locator('.guided-swipe-container');
const sent = (page, name) => page.evaluate((name) => window.__sent.filter((c) => c[0] === name), name);

const shown = (page, id) => section(page, id).evaluate((el) =>
  [...el.querySelectorAll('.msg-footer button')]
    .filter((b) => b.offsetParent)
    .map((b) => b.dataset.action));

for (const layout of ['bubble', 'default', 'janitor']) {
  test(`${layout}: the newest reply has its whole row, on desktop with Copy`, async ({ page }) => {
    await open(page, chat(), { layout });
    expect(await shown(page, 'r')).toEqual([
      'swipe-left', 'open-variants', 'swipe-right', 'regenerate',
      'edit-message', 'delete-message', 'copy-message', 'open-actions',
    ]);
    await expect(section(page, 'r').locator('.msg-switcher-count')).toHaveText('1/1');
    await expect(section(page, 'g').locator('.msg-switcher, .msg-regenerate')).toHaveCount(0);
  });
}

test('Delete is red beside Edit, and only the newest reply shows it', async ({ page }) => {
  await open(page, chat(), { layout: 'default' });
  const colour = (cls) => section(page, 'r').locator(cls).evaluate((el) => getComputedStyle(el).color);
  expect(await colour('.msg-delete-btn')).toBe('rgb(229, 72, 77)');
  expect(await colour('.msg-edit-btn')).not.toBe('rgb(229, 72, 77)');
  await expect(section(page, 'u').locator('.msg-delete-btn')).toBeHidden();
  await section(page, 'r').locator('.msg-delete-btn').click();
  expect(await sent(page, 'onDeleteMessage')).toEqual([['onDeleteMessage', 'r']]);
});

test.describe('on a phone', () => {
  test.use(PHONE);
  const russian = {
    controlLabels: { regenerateShort: 'Заново', regenerateReply: 'Заново: написать новый вариант' },
  };
  for (const layout of ['bubble', 'default', 'janitor']) {
    test(`${layout}: the row is one line with room for a thumb`, async ({ page }) => {
      await open(page, chat({ swipeIndex: 127, swipeTotal: 128 }), { layout, settings: russian });
      expect(await shown(page, 'r')).toEqual([
        'swipe-left', 'open-variants', 'swipe-right', 'regenerate', 'edit-message', 'delete-message', 'open-actions',
      ]);
      await expect(pill(page, 'r')).toHaveText('Заново');
      const row = await section(page, 'r').evaluate((el) => {
        const buttons = [...el.querySelectorAll('.msg-footer button')].filter((b) => b.offsetParent);
        return buttons.map((b) => {
          const r = b.getBoundingClientRect();
          const extra = parseFloat(getComputedStyle(b, '::after').top) || 0;
          return { left: r.left, right: r.right, middle: r.top + r.height / 2, tall: r.height - 2 * Math.min(0, extra) };
        });
      });
      for (const [i, b] of row.entries()) {
        expect(b.tall).toBeGreaterThanOrEqual(44);
        expect(Math.abs(b.middle - row[0].middle)).toBeLessThan(2);
        expect(b.right).toBeLessThanOrEqual(360);
        if (i) expect(b.left).toBeGreaterThanOrEqual(row[i - 1].right - 0.5);
      }
    });
  }

  test('holding Regenerate opens the instructions box and starts nothing', async ({ page }) => {
    await open(page, chat());
    const at = await pill(page, 'r').boundingBox();
    const cdp = await page.context().newCDPSession(page);
    const point = [{ x: at.x + 20, y: at.y + 15 }];
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: point });
    await page.waitForTimeout(650);
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    await expect(box(page)).toBeVisible();
    await expect(box(page).locator('textarea')).toBeFocused();
    expect(await sent(page, 'onRegenerate')).toEqual([]);
    expect(await sent(page, 'onSelectionChange')).toEqual([]);

    await page.keyboard.type('Make it shorter');
    await box(page).locator('.guided-btn.confirm').tap();
    expect(await sent(page, 'onGuidedSwipe')).toEqual([['onGuidedSwipe', 'r', 'Make it shorter']]);
    await expect(box(page)).toHaveCount(0);
    // The next tap is an ordinary one again.
    await pill(page, 'r').tap();
    expect(await sent(page, 'onRegenerate')).toHaveLength(1);
  });

  const drag = async (page, id, dx) => {
    const at = await section(page, id).locator('.msg-body').boundingBox();
    const cdp = await page.context().newCDPSession(page);
    const y = at.y + 20;
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: 250, y }] });
    for (let i = 1; i <= 6; i++) {
      await cdp.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: 250 + (dx * i) / 6, y }] });
      await page.waitForTimeout(16);
    }
    await cdp.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
    await page.waitForTimeout(250);
  };

  test('the swipe writes a new version only when its setting is on', async ({ page }) => {
    await open(page, chat());
    await drag(page, 'r', -180);
    expect(await sent(page, 'onRegenerate')).toEqual([]);
    await page.evaluate(() => window.bridge.setMessageSettings({ disableSwipeRegeneration: false }));
    await drag(page, 'r', -180);
    expect(await sent(page, 'onRegenerate')).toEqual([['onRegenerate', 'r', 'new_variant']]);
  });

  test('a swipe on a lone greeting writes nothing', async ({ page }) => {
    await open(page, [greeting({ isLast: true })], { settings: { disableSwipeRegeneration: false } });
    await drag(page, 'g', -180);
    expect(await sent(page, 'onRegenerate')).toEqual([]);
  });
});

test('past the last version the right arrow writes one, with the setting off', async ({ page }) => {
  await open(page, chat({ swipeIndex: 1, swipeTotal: 2 }));
  await expect(next(page, 'r')).toHaveAccessibleName('Write a new version');
  await next(page, 'r').click();
  expect(await sent(page, 'onRegenerate')).toEqual([['onRegenerate', 'r', 'new_variant']]);
});

test('on an older version the right arrow moves forward', async ({ page }) => {
  await open(page, chat({ swipeIndex: 0, swipeTotal: 2 }));
  await expect(next(page, 'r')).toHaveAccessibleName('Next version');
  await next(page, 'r').click();
  await expect.poll(() => sent(page, 'onSwipe')).toHaveLength(1);
  // Dart answers; the tap that overshoots while the text slides in is dropped.
  await page.evaluate((m) => { window.bridge.updateMessage(JSON.stringify(m)); window.bridge.flush(); },
    reply({ swipeIndex: 1, swipeTotal: 2 }));
  await next(page, 'r').click();
  expect(await sent(page, 'onRegenerate')).toEqual([]);
  await page.waitForTimeout(500);
  await next(page, 'r').click();
  expect(await sent(page, 'onRegenerate')).toHaveLength(1);
});

test('an older message never writes', async ({ page }) => {
  await open(page, [greeting(), message('old', 'assistant', { messageIndex: 1, swipeIndex: 1, swipeTotal: 2 }), reply()]);
  await expect(pill(page, 'old')).toHaveCount(0);
  await expect(next(page, 'old')).toHaveAttribute('aria-disabled', 'true');
  await next(page, 'old').click({ force: true });
  expect(await sent(page, 'onRegenerate')).toEqual([]);
});

test('a greeting keeps its own switching and never writes', async ({ page }) => {
  await open(page, [greeting({ isLast: true, greetingIndex: 1, greetingTotal: 2 })]);
  await expect(pill(page, 'g')).toHaveCount(0);
  await expect(next(page, 'g')).toHaveAttribute('data-action', 'greeting-next');
  await next(page, 'g').click({ force: true });
  await section(page, 'g').locator('.msg-switcher-btn.prev').click();
  await expect.poll(() => sent(page, 'onChangeGreeting')).toEqual([['onChangeGreeting', 'g', -1]]);
  expect(await sent(page, 'onRegenerate')).toEqual([]);

  // One that was regenerated from the menu has versions, but no way past them.
  await open(page, [greeting({ isLast: true, swipeIndex: 1, swipeTotal: 2 })]);
  await expect(next(page, 'g')).toHaveAttribute('data-action', 'swipe-right');
  await next(page, 'g').click({ force: true });
  expect(await sent(page, 'onRegenerate')).toEqual([]);
});

test('a failed reply can be written again', async ({ page }) => {
  await open(page, chat({ isError: true, text: 'No connection' }));
  expect(await shown(page, 'r')).toContain('regenerate');
  await pill(page, 'r').click();
  expect(await sent(page, 'onRegenerate')).toEqual([['onRegenerate', 'r', 'magic']]);
  await section(page, 'r').locator('[data-action="regenerate"]').first().waitFor();
  expect(await section(page, 'r').locator('[data-action="regenerate"]').count()).toBe(1);
});

test('hidden and light-rendered replies keep the row; the pass switcher sits in it', async ({ page }) => {
  await open(page, chat({ isHidden: true, agentSwipeIndex: 1, agentSwipeTotal: 2, agentSwipeFinalCount: 2 }),
    { settings: { batterySaver: true } });
  expect((await shown(page, 'r')).slice(0, 7)).toEqual([
    'swipe-left', 'open-variants', 'swipe-right',
    'agent-swipe-left', 'open-variants', 'agent-swipe-right', 'regenerate',
  ]);
  await pill(page, 'r').click();
  expect(await sent(page, 'onRegenerate')).toHaveLength(1);
});

for (const [setter, name] of [
  ['setGenerating', 'a reply'], ['setSendPending', 'a send'],
  ['setPostGenRunning', 'follow-up work'], ['setImageGenerating', 'an image'],
]) {
  test(`nothing starts during ${name}, and the row comes back after`, async ({ page }) => {
    await open(page, chat());
    await page.evaluate((s) => window.bridge[s](true), setter);
    if (setter === 'setGenerating') await expect(pill(page, 'r')).toHaveCount(0);
    else {
      await expect(pill(page, 'r')).toHaveAttribute('aria-disabled', 'true');
      await pill(page, 'r').click({ force: true });
      await next(page, 'r').click({ force: true });
      await pill(page, 'r').click({ button: 'right', force: true });
    }
    expect(await sent(page, 'onRegenerate')).toEqual([]);
    await expect(box(page)).toHaveCount(0);
    await page.evaluate((s) => window.bridge[s](false), setter);
    await expect(pill(page, 'r')).not.toHaveAttribute('aria-disabled');
    await next(page, 'r').click();
    expect(await sent(page, 'onRegenerate')).toHaveLength(1);
  });
}

test('the row moves to the new newest reply', async ({ page }) => {
  await open(page, [greeting(), reply({ messageIndex: 1 }), message('n', 'assistant', { messageIndex: 2, swipeIndex: 0, swipeTotal: 1 })]);
  await page.evaluate(() => window.bridge.setLastMessage('n'));
  await expect(pill(page, 'n')).toBeVisible();
  await expect(section(page, 'r').locator('.msg-switcher, .msg-regenerate')).toHaveCount(0);
});

test('instructions typed while something runs are kept', async ({ page }) => {
  await open(page, chat());
  await page.evaluate(() => window.bridge.openGuidedRegenerate('r'));
  await page.keyboard.type('Slower');
  await page.evaluate(() => window.bridge.setPostGenRunning(true));
  await page.keyboard.press('Control+Enter');
  expect(await sent(page, 'onGuidedSwipe')).toEqual([]);
  await expect(box(page).locator('textarea')).toHaveValue('Slower');
  await page.evaluate(() => window.bridge.setPostGenRunning(false));
  await page.keyboard.press('Control+Enter');
  expect(await sent(page, 'onGuidedSwipe')).toEqual([['onGuidedSwipe', 'r', 'Slower']]);
});

test('the row works from the keyboard', async ({ page }) => {
  await open(page, chat({ swipeIndex: 1, swipeTotal: 2 }));
  await section(page, 'r').locator('.msg-switcher-btn.prev').focus();
  for (const name of ['Version 2 of 2', 'Write a new version', 'Regenerate: write a new version', 'Edit']) {
    await page.keyboard.press('Tab');
    expect(await page.evaluate(() => document.activeElement.getAttribute('aria-label'))).toBe(name);
  }
  await pill(page, 'r').focus();
  await page.keyboard.press('Enter');
  expect(await sent(page, 'onRegenerate')).toHaveLength(1);
  await page.evaluate(() => window.bridge.openGuidedRegenerate('r'));
  await page.keyboard.press('Escape');
  await expect(box(page)).toHaveCount(0);
  await expect(pill(page, 'r')).toBeFocused();
});

test('a new language renames the controls on screen', async ({ page }) => {
  await open(page, chat());
  await page.evaluate(() => window.bridge.setMessageSettings({
    controlLabels: { newVersion: 'Neu', regenerateShort: 'Nochmal', versionCount: '{index} von {total}' },
  }));
  await expect(next(page, 'r')).toHaveAccessibleName('Neu');
  await expect(pill(page, 'r')).toHaveText('Nochmal');
  await expect(section(page, 'r').locator('.msg-switcher-count')).toHaveAccessibleName('1 von 1');
});

test('the page carries the app language, and keeps it when a push has none', async ({ page }) => {
  await open(page, chat());
  await page.evaluate(() => window.bridge.setMessageSettings({ languageTag: 'zh-Hans' }));
  await expect(page.locator('html')).toHaveAttribute('lang', 'zh-Hans');
  await page.evaluate(() => window.bridge.setMessageSettings({}));
  await expect(page.locator('html')).toHaveAttribute('lang', 'zh-Hans');
});

test('message content and scripts cannot set the controls off', async ({ page }) => {
  const actions = ['regenerate', 'swipe-right', 'toggle-guided', 'edit-message', 'delete-message'];
  await open(page, chat({
    text: actions.map((a) => `<button data-action="${a}" data-message-id="r" data-mode="magic">${a}!</button>`).join(' '),
  }));
  for (const a of actions) {
    const at = await page.evaluate((a) => {
      const find = (root) => {
        for (const el of root.querySelectorAll('*')) {
          if (el.tagName === 'BUTTON' && el.textContent === `${a}!`) return el;
          const inner = el.shadowRoot && find(el.shadowRoot);
          if (inner) return inner;
        }
        return null;
      };
      const r = find(document)?.getBoundingClientRect();
      return r && { x: r.x + r.width / 2, y: r.y + r.height / 2 };
    }, a);
    expect(at, a).toBeTruthy();
    await page.mouse.click(at.x, at.y);
    await page.mouse.click(at.x, at.y, { delay: 550 });
  }
  // Clicks a script makes on the app's own buttons.
  await page.evaluate(() => {
    document.querySelectorAll('.msg-footer button').forEach((b) => {
      if (/regenerate|swipe-right|edit|delete/.test(b.dataset.action)) b.click();
    });
  });
  const names = await page.evaluate(() => window.__sent.map((c) => c[0]));
  for (const name of ['onRegenerate', 'onGuidedSwipe', 'onEditMessage', 'onDeleteMessage']) {
    expect(names).not.toContain(name);
  }
  await expect(box(page)).toHaveCount(0);
});

// The app's own words inside the page follow the app language, also when it is
// switched while a chat is open. The page has no translations: Flutter sends
// the words and the language with the message settings.
import { test, expect } from '@playwright/test';

const PAGE = '/assets/chat_webview/index.html';
const DAY = new Date(2025, 11, 30, 12).getTime();

const RU = {
  languageTag: 'ru',
  controlLabels: {
    reasoning: 'Мышление', copyCode: 'Копировать код', outputLimit: 'Достигнут лимит',
    memoryCovered: 'ПАМЯТЬ', nameUser: 'Вы', nameCharacter: 'Персонаж',
    createdOn: 'Создан {date}, {time}', copy: 'Копировать',
  },
};
const ZH = {
  languageTag: 'zh-Hans',
  controlLabels: {
    reasoning: '推理', copyCode: '复制代码', outputLimit: '已达到上限',
    memoryCovered: '记忆', nameUser: '你', nameCharacter: '角色',
    createdOn: '创建于 {date} {time}', copy: '复制',
  },
};

const messages = [
  { __separator: true, separatorKind: 'created', timestamp: DAY },
  { id: 'u', role: 'user', isUser: true, text: 'Hi', timestamp: DAY, messageIndex: 0 },
  {
    id: 'r', role: 'assistant', isAssistant: true, isLast: true, timestamp: DAY, messageIndex: 1,
    text: 'Text\n\n```js\nlet a;\n```\n\n<div class="card" data-label="reasoning">mine</div>',
    reasoning: 'thinking', memoryStatus: 'MEM', outputLimitHit: true,
  },
];

const settings = (page, value) =>
  page.evaluate((v) => window.bridge.setMessageSettings(v), value);

async function open(page, value) {
  await page.goto(PAGE);
  await page.waitForFunction(() => !!window.bridge);
  if (value) await settings(page, value);
  await page.evaluate((m) => window.bridge.setMessages(m), JSON.stringify(messages));
  await page.waitForTimeout(150);
}

/** Everything written on the page, shadow roots included. */
const words = (page) => page.evaluate(() => {
  const read = (node) => {
    if (node.nodeType === Node.TEXT_NODE) return node.data;
    if (node.nodeName === 'STYLE' || node.nodeName === 'SCRIPT') return '';
    const own = node.nodeType === Node.ELEMENT_NODE
      ? ` ${node.getAttribute('aria-label') ?? ''} ${node.getAttribute('title') ?? ''} ` : '';
    return own + [...(node.shadowRoot?.childNodes ?? []), ...node.childNodes].map(read).join(' ');
  };
  return read(document.getElementById('chat-container'));
});

const cardOf = (page) => page.evaluate(() => {
  const find = (root) => {
    for (const el of root.querySelectorAll('*')) {
      if (el.classList.contains('card')) return el;
      const inner = el.shadowRoot && find(el.shadowRoot);
      if (inner) return inner;
    }
    return null;
  };
  const card = find(document);
  return { text: card.textContent, label: card.dataset.label, aria: card.getAttribute('aria-label') };
});

for (const [name, lang, day] of [['Russian', RU, /Создан 30 дек\. 2025 г\., 12:00/], ['Chinese', ZH, /创建于 2025年12月30日 12:00/]]) {
  const l = lang.controlLabels;
  const expected = [l.reasoning, l.copyCode, l.outputLimit, l.memoryCovered, l.nameUser, l.nameCharacter];

  test(`a chat opened in ${name} has the app's words and dates in it`, async ({ page }) => {
    await open(page, lang);
    const text = await words(page);
    for (const word of expected) expect(text).toContain(word);
    expect(text).toMatch(day);
  });

  test(`switching to ${name} rewrites the chat on screen`, async ({ page }) => {
    await open(page);
    expect(await words(page)).toMatch(/Created on 12:00, Dec 30, 2025/);
    await settings(page, lang);
    await page.waitForTimeout(150);
    const text = await words(page);
    for (const word of expected) expect(text).toContain(word);
    expect(text).toMatch(day);
    for (const word of ['Reasoning', 'Copy code', 'Max output', 'Dec 30', 'Created']) {
      expect(text).not.toContain(word);
    }
    // A card may use the same attribute the page marks its own controls with.
    expect(await cardOf(page)).toEqual({ text: 'mine', label: 'reasoning', aria: null });
  });
}

test('the same settings again draw nothing anew', async ({ page }) => {
  await open(page, RU);
  await page.evaluate(() => {
    window.__changes = 0;
    new MutationObserver((list) => { window.__changes += list.length; })
      .observe(document.getElementById('chat-container'), { childList: true, subtree: true });
  });
  await settings(page, RU);
  await page.waitForTimeout(150);
  expect(await page.evaluate(() => window.__changes)).toBe(0);
});

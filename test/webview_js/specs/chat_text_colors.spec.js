// The Chat text screen's colours: text, bold and code for both sides. An empty
// value has to hand the text back to the colour around it.
import { test, expect } from '@playwright/test';

for (const layout of ['default', 'bubble']) {
  test(`chosen text, bold and code colours apply and reset (${layout})`, async ({ page }) => {
    await page.addInitScript(() => {
      window.flutter_inappwebview = { callHandler: () => Promise.resolve(null) };
    });
    await page.goto('/assets/chat_webview/index.html');
    await page.waitForFunction(() => !!window.bridge);
    await page.evaluate(() => {
      const m = (id, role) => ({
        id, role, text: 'Plain **bold** `code` "said **loud**"',
        timestamp: 1767225600000, displayName: role,
        isError: false, isHidden: false, isGenerating: false,
      });
      window.bridge.setMessages(JSON.stringify([m('u', 'user'), m('c', 'assistant')]));
    });
    const read = (vars) => page.evaluate((vars) => {
      window.bridge.applyTheme(JSON.stringify(vars));
      const out = [];
      const visit = (root) => root.querySelectorAll('*').forEach((el) => {
        if (el.shadowRoot) visit(el.shadowRoot);
        if (el.classList.contains('glaze-message') && el.querySelector('strong')) {
          const color = (n) => getComputedStyle(n).color;
          const [bold, quoted] = el.querySelectorAll('strong');
          out.push({
            text: color(el), bold: color(bold), code: color(el.querySelector('code')),
            quoted: color(quoted), quote: color(quoted.closest('.chat-quote-text, .chat-quote') ?? el),
          });
        }
      });
      visit(document);
      return out;
    }, vars);

    const base = {
      'chat-layout': layout, 'text-color': '#101010',
      'user-text-color': '#101010', 'char-text-color': '#101010',
      'user-quote-color': '#202020', 'char-quote-color': '#202020',
    };
    const set = await read({
      ...base, 'chat-text-color': '#010203',
      'user-text-color': '#010203', 'char-text-color': '#010203',
      'user-bold-color': '#040506', 'char-bold-color': '#040506',
      'user-code-color': '#070809', 'char-code-color': '#070809',
    });
    expect(set).toHaveLength(2);
    for (const m of set) {
      expect(m.text).toBe('rgb(1, 2, 3)');
      expect(m.bold).toBe('rgb(4, 5, 6)');
      expect(m.code).toBe('rgb(7, 8, 9)');
      expect(m.quoted).toBe('rgb(32, 32, 32)');
      expect(m.quoted).toBe(m.quote);
    }

    const cleared = await read({
      ...base, 'chat-text-color': '',
      'user-bold-color': '', 'char-bold-color': '',
      'user-code-color': '', 'char-code-color': '',
    });
    for (const m of cleared) {
      expect(m.text).toBe('rgb(16, 16, 16)');
      expect(m.bold).toBe(m.text);
      expect(m.code).toBe(m.text);
    }

    // Off: dialogue is drawn like the text around it, and back again.
    const off = await read({ ...base, 'chat-dialogue-color': 'currentcolor' });
    for (const m of off) expect(m.quote).toBe(m.text);
    const on = await read({ ...base, 'chat-dialogue-color': '' });
    for (const m of on) expect(m.quote).toBe('rgb(32, 32, 32)');
  });
}

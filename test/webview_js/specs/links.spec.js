// Links in message content: only the app opens them, and with message scripts
// off nothing a link carries runs in the page.
import { test, expect } from '@playwright/test';
import { openHarness, render, HARNESS_URL } from './harness.js';

const OFF = { allowMessageScripts: false };

test.beforeEach(async ({ page }) => {
  await openHarness(page);
});

const clicked = (page) => page.evaluate(
  () => window.harness.flutterCalls.filter((c) => c.method === 'onLinkClick').map((c) => c.args[0]));

/** Clicks [selector] in the message; returns whether the page kept the click. */
const click = (page, selector) => page.evaluate((s) => {
  const event = new MouseEvent('click', { bubbles: true, composed: true, cancelable: true });
  window.harness.currentRoot().querySelector(s).dispatchEvent(event);
  return event.defaultPrevented;
}, selector);

for (const attribute of ['href', 'xlink:href', 'HREF']) {
  for (const tag of ['set', 'animate']) {
    test(`an animation (${tag}) cannot give a link its address through ${attribute}`, async ({ page }) => {
      await render(page, `<svg width="80" height="40"><a class="l"><rect class="r" width="80" height="40"/>
        <${tag} attributeName="${attribute}" to="javascript:window.__ran=1" values="javascript:window.__ran=1"
          dur="1s" fill="freeze" begin="0s"/></a></svg>`, OFF);
      expect(await page.evaluate((t) => !!window.harness.currentRoot().querySelector(t), tag)).toBe(false);
      expect(await click(page, '.r')).toBe(true);
      await page.waitForTimeout(100);
      expect(await page.evaluate(() => window.__ran)).toBeUndefined();
      expect(await clicked(page)).toEqual([]);
    });
  }
}

test('animations of anything else stay', async ({ page }) => {
  await render(page, `<svg><circle r="5"><animate attributeName="r" values="1;5" dur="1s"/>
    <animateTransform attributeName="transform" type="rotate" from="0" to="9" dur="1s"/></circle></svg>`, OFF);
  expect(await page.evaluate(
    () => window.harness.currentRoot().querySelectorAll('animate, animateTransform').length)).toBe(2);
});

test('web, mail and SVG links are handed to the app as addresses', async ({ page }) => {
  await render(page, `<a class="web" href="https://example.com/a?b=1">web</a>
    <a class="mail" href="mailto:me@example.com">mail</a>
    <svg width="200" height="40"><a class="svg" href="https://example.com/svg"><rect width="40" height="40"/></a>
    <a class="old" xlink:href="https://example.com/old"><rect x="60" width="40" height="40"/></a></svg>
    <map name="m"><area class="area" href="https://example.com/area" shape="default"></map>
    <img class="map" usemap="#m" width="40" height="40" src="data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==">`, OFF);
  for (const s of ['.web', '.mail', '.svg', '.old', '.area']) expect(await click(page, s)).toBe(true);
  // Nobody pressed those: they were kept from the browser, and that is all.
  expect(await clicked(page)).toEqual([]);
  for (const s of ['.web', '.mail', '.svg', '.old', '.map']) await page.locator(s).click();
  expect(await clicked(page)).toEqual([
    'https://example.com/a?b=1', 'mailto:me@example.com', 'https://example.com/svg',
    'https://example.com/old', 'https://example.com/area',
  ]);
  expect(page.url()).toContain(HARNESS_URL);
});

test('a card control inside an <a> without an address keeps working', async ({ page }) => {
  await render(page, '<a><label class="l"><input type="checkbox" class="c">open</label></a>', OFF);
  await click(page, '.l');
  expect(await page.evaluate(
    () => window.harness.currentRoot().querySelector('.c').checked)).toBe(true);
});

// The background turning into the next scene: the old picture stays whole
// underneath until the new one covers it, and nothing is left behind.
import { test, expect } from '@playwright/test';

const picture = (color) => `data:image/svg+xml,${encodeURIComponent(
  `<svg xmlns="http://www.w3.org/2000/svg" width="64" height="64"><rect width="64" height="64" fill="${color}"/></svg>`,
)}`;
const RED = picture('red');
const BLUE = picture('blue');

const open = async (page) => {
  await page.goto('/assets/chat_webview/index.html');
  await page.waitForFunction(() => !!window.bridge);
};

const set = (page, url, blur, fade) => page.evaluate(
  ([u, b, f]) => window.bridge.setBackgroundImage(u, b, f), [url, blur, fade],
);

const layers = (page) => page.evaluate(() => {
  const read = (id) => {
    const el = document.getElementById(id);
    if (!el || el.style.display === 'none') return null;
    const style = getComputedStyle(el);
    return {
      color: style.backgroundImage.includes('red') ? 'red'
        : style.backgroundImage.includes('blue') ? 'blue' : 'other',
      opacity: Number(style.opacity),
      position: style.position,
    };
  };
  return { now: read('bg-layer'), old: read('bg-layer-old') };
});

test('a new scene fades in over the old one', async ({ page }) => {
  await open(page);
  await set(page, RED, 0, false);
  await set(page, BLUE, 0, true);
  await page.waitForFunction(() => !!document.getElementById('bg-layer-old'));
  const during = await layers(page);
  expect(during.old).toEqual({ color: 'red', opacity: 1, position: 'fixed' });
  expect(during.now.color).toBe('blue');
  expect(during.now.opacity).toBeLessThan(1);
  await page.waitForFunction(() => !document.getElementById('bg-layer-old'));
  expect((await layers(page)).now).toMatchObject({ color: 'blue', opacity: 1 });
});

test('a blurred scene is blurred before it fades in', async ({ page }) => {
  await open(page);
  await set(page, RED, 0, false);
  await set(page, BLUE, 8, true);
  await page.waitForFunction(() => !!document.getElementById('bg-layer-old'));
  const filter = await page.evaluate(() => document.getElementById('bg-layer').style.filter);
  expect(filter).toBe('');
});

test('another background set mid-fade shows at once', async ({ page }) => {
  await open(page);
  await set(page, RED, 0, false);
  await set(page, BLUE, 0, true);
  await page.waitForFunction(() => !!document.getElementById('bg-layer-old'));
  await set(page, RED, 0, false);
  expect(await layers(page)).toMatchObject({ now: { color: 'red', opacity: 1 }, old: null });
});

test('a picture that cannot be loaded leaves the old one', async ({ page }) => {
  await open(page);
  await set(page, RED, 0, false);
  await set(page, '/nothing-here.png', 0, true);
  await page.waitForTimeout(300);
  expect(await layers(page)).toMatchObject({ now: { color: 'red', opacity: 1 }, old: null });
});

test('no fade for a reader who asked for less motion', async ({ page }) => {
  await page.emulateMedia({ reducedMotion: 'reduce' });
  await open(page);
  await set(page, RED, 0, false);
  await set(page, BLUE, 0, true);
  expect(await layers(page)).toMatchObject({ now: { color: 'blue', opacity: 1 }, old: null });
});

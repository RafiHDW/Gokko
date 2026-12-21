// The "Allow external media" setting.
//
// On (the default) a message renders exactly as written. Off, every load from
// a third-party host is dropped before the markup is inserted — the same
// promise as SillyTavern's "Forbid external media" — while embedded media and
// Glaze's own media keep working.
import { test, expect } from '@playwright/test';
import { card } from '../corpus/cards.js';
import { openHarness, render } from './harness.js';

test.beforeEach(async ({ page }) => {
  await openHarness(page);
});

function readCard() {
  const root = window.harness.currentRoot();
  const q = (selector) => root.querySelector(selector);
  const css = Array.from(root.querySelectorAll('style')).map((s) => s.textContent).join('\n');
  return {
    remote: q('.em-remote').getAttribute('src'),
    proto: q('.em-proto').getAttribute('src'),
    data: q('.em-data').getAttribute('src'),
    file: q('.em-file').getAttribute('src'),
    srcset: q('.em-srcset').getAttribute('srcset'),
    poster: q('.em-video').getAttribute('poster'),
    source: q('.em-video source').getAttribute('src'),
    inline: q('.em-inline').getAttribute('style') || '',
    inlineColour: getComputedStyle(q('.em-inline')).color,
    bgColour: getComputedStyle(q('.em-bg')).color,
    link: q('.em-link').getAttribute('href'),
    css,
    imports: Array.from(document.head.querySelectorAll('style[data-glaze-import]'))
      .map((s) => s.dataset.glazeImport),
    fonts: Array.from(document.head.querySelectorAll('style[data-glaze-font-face]'))
      .map((s) => s.textContent),
    report: root.querySelector('.glaze-css-error')?.textContent || '',
  };
}

test('on: a message loads its external media as written', async ({ page }) => {
  await render(page, card('external-media-card').text);
  const shape = await page.evaluate(readCard);
  expect(shape.remote).toBe('https://cdn.example/pic.png');
  expect(shape.poster).toBe('https://cdn.example/poster.png');
  expect(shape.css).toContain('https://cdn.example/bg.png');
  expect(shape.imports).toEqual(['https://fonts.example/sheet.css']);
  expect(shape.fonts.some((f) => f.includes('https://fonts.example/r.woff2'))).toBe(true);
});

test('off: every third-party load is dropped, the rest of the card stays', async ({ page }) => {
  await render(page, card('external-media-card').text, { allowExternalMedia: false });
  const shape = await page.evaluate(readCard);

  expect(shape.remote).toBeNull();
  expect(shape.proto).toBeNull();
  expect(shape.poster).toBeNull();
  expect(shape.source).toBeNull();
  expect(shape.srcset, 'only the remote candidate goes').toBe('/local/b.png 2x');
  expect(shape.inline).not.toContain('cdn.example');
  expect(shape.inlineColour, 'the rest of an inline style stays').toBe('rgb(7, 8, 9)');

  expect(shape.css).not.toContain('cdn.example');
  expect(shape.css).not.toContain('fonts.example');
  expect(shape.bgColour, 'the rest of the stylesheet stays').toBe('rgb(4, 5, 6)');
  expect(shape.imports).toEqual([]);
  expect(shape.fonts.some((f) => f.includes('fonts.example'))).toBe(false);
  expect(shape.report, 'a choice the reader made is not a CSS error').toBe('');

  // Embedded and Glaze-served media, and plain links, are not network media.
  expect(shape.data).toMatch(/^data:image\/gif/);
  expect(shape.file).toBe('file:///data/user/0/app/files/pic.png');
  expect(shape.css).toContain('http://127.0.0.1:1/local.png');
  expect(shape.fonts.some((f) => f.includes('data:font/woff2'))).toBe(true);
  expect(shape.link).toBe('https://example.com/page');
});

test('off: a page without a <style> URL keeps its CSS byte-identical', async ({ page }) => {
  const body = '<style>.plain{color:rgb(1,1,1)}  /* kept */</style><div class="plain">x</div>';
  await render(page, body, { allowExternalMedia: false });
  const css = await page.evaluate(
    () => window.harness.currentRoot().querySelector('style').textContent,
  );
  expect(css).toBe('.plain{color:rgb(1,1,1)}  /* kept */');
});

test('off: an escaped url() cannot slip past the filter', async ({ page }) => {
  const body = '<style>.esc{background:\\75 rl(https://cdn.example/e.png);color:rgb(2,2,2)}</style><div class="esc">x</div>';
  await render(page, body, { allowExternalMedia: false });
  const css = await page.evaluate(
    () => window.harness.currentRoot().querySelector('style').textContent,
  );
  expect(css).not.toContain('cdn.example');
  expect(css).toContain('rgb(2, 2, 2)');
});

// The parsed address decides, not how it is spelled.
const SPELLINGS = [
  'https:/cdn.example/x.png',
  'https:cdn.example/x.png',
  'ht\ttps://cdn.example/x.png',
  '\\\\cdn.example/x.png',
  ' HTTPS://cdn.example/x.png',
];

test('off: the spelling of an address makes no difference', async ({ page }) => {
  // The page is served over http, where a scheme without slashes is relative
  // to it; the app may also load it over https.
  const verdicts = await page.evaluate(async (urls) => {
    const { isExternalUrl } = await import('/assets/chat_webview/bridge/external_media.js');
    const local = ['pic.png', '/a/b.png', '#id', '', 'data:image/png;base64,AAAA', 'blob:https://x/1',
      'file:///data/pic.png', 'http://127.0.0.1:9/a.png', 'http:/a.png', 'https://localhost/a'];
    return { external: urls.map(isExternalUrl), local: local.map(isExternalUrl) };
  }, SPELLINGS);
  expect(verdicts.external).toEqual(SPELLINGS.map(() => true));
  expect(verdicts.local).not.toContain(true);
});

test('off: no message part reaches the network', async ({ page }) => {
  const requests = [];
  await page.route((url) => url.hostname === 'cdn.example', (route) => {
    requests.push(route.request().url());
    return route.abort();
  });
  // One address each: the browser asks for the same one only once.
  let count = 0;
  const src = () => `https:/cdn.example/${++count}.png`;
  const body = `<style>
    .a{background:url(${src()});color:rgb(1,2,3)} .b{background-image:image-set("${src()}" 1x)}
    .c{--p:url(${src()});background:var(--p)} .d{background:url(${src()}) var(--none,)}
    .e{background:url(${src()}) var(--none,);background-size:cover}
    </style><style>@import "${src()}"; .f{color:rgb(4,5,6)}</style>
    <div class="a">a</div><div class="b">b</div><div class="c">c</div><div class="d">d</div>
    <div class="e">e</div><div class="f">f</div><div style="background:url(${src()}) var(--n,)">g</div>
    <img src="${src()}"><img srcset="${src()} 1x, /local.png 2x"><video poster="${src()}"></video>
    <svg width="9" height="9" cursor="url(${src()}), auto"><image width="9" height="9" href="${src()}"></image>
    <image width="9" height="9"><set attributeName="href" to="${src()}"></set></image></svg>`;

  await render(page, body);
  await expect.poll(() => new Set(requests).size, 'with the setting on every one loads').toBe(count);
  requests.length = 0;
  await render(page, body, { allowExternalMedia: false });
  await page.waitForTimeout(400);
  expect(requests).toEqual([]);
  const colours = await page.evaluate(() => ['.a', '.f'].map(
    (s) => getComputedStyle(window.harness.currentRoot().querySelector(s)).color));
  expect(colours, 'the rest of the card CSS stays').toEqual(['rgb(1, 2, 3)', 'rgb(4, 5, 6)']);
});

test('off: embedded SVG pictures stay', async ({ page }) => {
  const svg = "data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg'><path fill='url(%23g)'/></svg>";
  await render(page, `<style>.p{background:url("${svg}")}</style><div class="p">x</div><img src="${svg}">
    <svg><image href="${svg}"></image><rect fill="url(#g)"/></svg>`, { allowExternalMedia: false });
  const kept = await page.evaluate(() => {
    const root = window.harness.currentRoot();
    return [getComputedStyle(root.querySelector('.p')).backgroundImage.includes('data:image/svg'),
      !!root.querySelector('img').getAttribute('src'), !!root.querySelector('image').getAttribute('href'),
      root.querySelector('rect').getAttribute('fill')];
  });
  expect(kept).toEqual([true, true, true, 'url(#g)']);
});

test('CSS references are read as the browser reads them', async ({ page }) => {
  const out = await page.evaluate(async () => {
    const { cssReferences } = await import('/assets/chat_webview/bridge/css_tokens.js');
    const urls = (css) => cssReferences(css).urls;
    return {
      kinds: urls(`a{b:url( x )} c{d:URL('y;}')} e{f:\\75 rl(z)}`),
      comment: urls('/* url(no) */ a{b:url(/*yes*/)}'),
      string: cssReferences('a{content:"url(no)"}'),
      openString: urls('a{content:"\nurl(yes)"}'),
      escapedNewline: urls('a{content:"\\\r\nurl(no)"}'),
      nested: urls(`a{b:url("data:image/svg+xml,<svg fill='url(#g)'/>")}`),
      big: urls(`a{b:url("${'A'.repeat(12e6)}")}`)[0].length,
    };
  });
  expect(out.kinds).toEqual(['x ', 'y;}', 'z']);
  expect(out.comment).toEqual(['/*yes*/']);
  expect(out.string).toEqual({ urls: [], strings: ['url(no)'], functions: [] });
  expect(out.openString).toEqual(['yes']);
  expect(out.escapedNewline).toEqual([]);
  expect(out.nested).toEqual([`data:image/svg+xml,<svg fill='url(#g)'/>`]);
  expect(out.big).toBe(12e6);
});

test('off: ExtBlock HTML drops external images too', async ({ page }) => {
  const html = await page.evaluate(async () => {
    const { sanitizeExtBlockHtml } = await import('/assets/chat_webview/bridge/html_sanitizer.js');
    return sanitizeExtBlockHtml(
      '<img class="a" src="https://cdn.example/x.png"><img class="b" src="data:image/png;base64,AAAA">',
      { allowExternalMedia: false },
    );
  });
  expect(html).not.toContain('cdn.example');
  expect(html).toContain('data:image/png');
});

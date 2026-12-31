// Docs reader: #<page> opens site/docs/<page>.en.md, #<page>/<heading> one of
// its headings.
import { esc, md } from './markdown.js';

(() => {
  const pages = [...document.querySelectorAll('#toc a')].map((a) => ({
    slug: a.getAttribute('href').slice(1),
    title: a.textContent,
    group: a.closest('ul').previousElementSibling.textContent,
    link: a,
  }));
  const titleEl = document.getElementById('title');
  const crumbEl = document.getElementById('crumb');
  const bodyEl = document.getElementById('body');
  const docEl = document.getElementById('doc');
  const tocBox = document.getElementById('tocBox');
  const cache = new Map();

  // Heading links inside a page point at "#<page>/<heading>"; give the
  // heading elements ids the router can find.
  const anchorId = (slug, id) => `${slug}/${id}`;

  function pager(index) {
    const prev = pages[index - 1];
    const next = pages[index + 1];
    const a = (p, cls, label) => p ? `<a class="${cls}" href="#${p.slug}"><small>${label}</small>${esc(p.title)}</a>` : '<span style="flex:1"></span>';
    return `<nav class="pager" aria-label="More pages">${a(prev, 'prev', 'Previous')}${a(next, 'next', 'Next')}</nav>`;
  }

  async function show() {
    const [slug, anchor] = decodeURIComponent(location.hash.slice(1)).split('/');
    const index = Math.max(0, pages.findIndex((p) => p.slug === slug));
    const page = pages[index];
    pages.forEach((p) => p.link.removeAttribute('aria-current'));
    page.link.setAttribute('aria-current', 'page');
    titleEl.textContent = page.title;
    crumbEl.textContent = page.group;
    document.title = `${page.title} · ${page.group} · Gokko docs`;

    if (!cache.has(page.slug)) {
      bodyEl.innerHTML = '<p>Loading…</p>';
      try {
        const res = await fetch(`docs/${page.slug}.en.md`);
        if (!res.ok) throw new Error(res.status);
        cache.set(page.slug, md(await res.text()));
      } catch {
        bodyEl.innerHTML = `<p>This page didn't load. Read it on <a href="https://github.com/RafiHDW/Gokko/blob/main/site/docs/${page.slug}.en.md">GitHub</a> instead.</p>`;
        return;
      }
    }
    bodyEl.innerHTML = cache.get(page.slug) + pager(index);
    bodyEl.querySelectorAll('h2[id], h3[id], h4[id]').forEach((h) => { h.id = anchorId(page.slug, h.id); });

    if (narrow.matches) tocBox.open = false;
    const target = anchor && document.getElementById(anchorId(page.slug, anchor));
    if (target) target.scrollIntoView({ block: 'start' });
    else if (show.ran) { window.scrollTo(0, 0); docEl.focus({ preventScroll: true }); }
    show.ran = true;
  }

  // On a phone the page list folds away; on a wide screen it is always open.
  const narrow = matchMedia('(max-width: 860px)');
  tocBox.open = !narrow.matches;
  narrow.addEventListener('change', () => { tocBox.open = !narrow.matches; });
  addEventListener('hashchange', show);
  show();
})();

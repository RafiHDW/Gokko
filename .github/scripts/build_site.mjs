// Writes the published releases into the site: the whole list into
// changelog.html, the newest version into the download box on index.html.
//
//   gh api "repos/<owner>/<repo>/releases?per_page=100" > releases.json
//   node .github/scripts/build_site.mjs releases.json [site folder]
//
// pages.yml runs it on every deploy. The result is only uploaded, never
// committed: the pages in the repository keep the text they show without it.
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

import { esc, md } from '../../site/assets/markdown.js';

// Sections about the files, the same in every release. The page links to the
// release itself for them. "Android" and "Windows" are what build-release.yml
// adds to the notes.
const SKIPPED = /^(which file do i download\?|good to know|android|windows)$/i;

const day = (iso) => new Intl.DateTimeFormat('en-GB', { dateStyle: 'long', timeZone: 'UTC' }).format(new Date(iso));

/** Splits release notes into their `#` title and the sections worth showing. */
export function readNotes(body) {
  const lines = (body ?? '').replace(/\r\n?/g, '\n').split('\n');
  let title = '';
  let keep = true;
  let code = false;
  const kept = [];
  for (const line of lines) {
    if (line.startsWith('```')) code = !code;
    const heading = code ? null : line.match(/^(#{1,2}) +(.*?)\s*$/);
    if (heading?.[1] === '#' && !title) {
      title = heading[2];
      continue;
    }
    if (heading) keep = !SKIPPED.test(heading[2]);
    if (keep) kept.push(line);
  }
  return { title, text: kept.join('\n').trim() };
}

/** What people can download: no drafts, no test versions. Newest first. */
export const published = (releases) => releases
  .filter((r) => !r.draft && !r.prerelease)
  .sort((a, b) => b.published_at.localeCompare(a.published_at));

const number = (release) => release.tag_name.replace(/^v/, '');

function releaseHtml(release) {
  const { title, text } = readNotes(release.body);
  const tag = esc(release.tag_name);
  // Headings of several releases would share their ids.
  const notes = md(text, 3).replace(/(<h\d) id="[^"]*"/g, '$1');
  return `<article class="release" id="${tag}">
        <header>
          <a class="version" href="#${tag}">${esc(number(release))}</a>
          <time datetime="${esc(release.published_at)}">${day(release.published_at)}</time>
        </header>
        <div class="prose">
          <h2>${esc(title || `Gokko ${number(release)}`)}</h2>
          ${notes}
          <p class="more"><a href="${esc(release.html_url)}">Downloads and full notes for ${esc(number(release))}</a></p>
        </div>
      </article>`;
}

/** Replaces what is inside the one element that carries [attribute]. */
function fill(html, attribute, content) {
  const element = new RegExp(`(<(\\w+) ${attribute}>)[\\s\\S]*?(</\\2>)`, 'g');
  if ([...html.matchAll(element)].length !== 1) throw new Error(`Expected one ${attribute} on the page`);
  return html.replace(element, (_, open, tag, close) => open + content + close);
}

export const fillChangelog = (html, releases) =>
  fill(html, 'data-releases', `\n      ${releases.map(releaseHtml).join('\n      ')}\n    `);

export const fillHome = (html, [latest]) =>
  fill(html, 'data-latest', `Gokko ${esc(number(latest))} is out! <a href="changelog.html">See what's new</a>, or grab it here:`);

function main([file, site = 'site']) {
  const releases = published(JSON.parse(readFileSync(file, 'utf8')));
  if (!releases.length) throw new Error('No published release found');
  for (const [page, change] of [['changelog.html', fillChangelog], ['index.html', fillHome]]) {
    const path = join(site, page);
    writeFileSync(path, change(readFileSync(path, 'utf8'), releases));
  }
  console.log(`Wrote ${releases.length} releases, newest ${releases[0].tag_name}`);
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) main(process.argv.slice(2));

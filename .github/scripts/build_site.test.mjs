// node --test .github/scripts/build_site.test.mjs
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { fillChangelog, fillHome, published, readNotes } from './build_site.mjs';

const page = (name) => readFileSync(new URL(`../../site/${name}`, import.meta.url), 'utf8');
const release = (tag, date, body = '# A title\n\nText.', more = {}) => ({
  tag_name: tag, published_at: `${date}T12:00:00Z`, body, html_url: `https://example.com/${tag}`,
  draft: false, prerelease: false, ...more,
});

test('keeps the news and drops the parts about files', () => {
  const notes = readNotes([
    '# Big news', '', 'Please update.', '', "## What's new", '- One', '',
    '## Which file do I download?', '**Android**', '- a.apk', '',
    '## Good to know', '- Backup', '', '## Fixed', '- Two', '', '## Windows', '- b.exe',
  ].join('\r\n'));
  assert.equal(notes.title, 'Big news');
  assert.equal(notes.text, "Please update.\n\n## What's new\n- One\n\n## Fixed\n- Two");
});

test('takes notes without a title, and none at all', () => {
  assert.deepEqual(readNotes('## Changes\n\n- One'), { title: '', text: '## Changes\n\n- One' });
  assert.deepEqual(readNotes(null), { title: '', text: '' });
});

test('lists published releases only, newest first', () => {
  const list = published([
    release('v26.12.1', '2026-12-23'),
    release('v27.1.1', '2027-01-02', '', { draft: true, published_at: null }),
    release('v26.12.9', '2026-12-31', '', { prerelease: true }),
    release('v26.12.2', '2026-12-29'),
  ]);
  assert.deepEqual(list.map((r) => r.tag_name), ['v26.12.2', 'v26.12.1']);
});

test('fills the real pages', () => {
  const releases = [release('v26.12.2', '2026-12-29', "# Costs $& less\n\n## What's new\n\n- <b>One</b>"), release('v26.12.1', '2026-12-23', '')];
  const changelog = fillChangelog(page('changelog.html'), releases);
  assert.match(changelog, /id="v26\.12\.2"[\s\S]*29 December 2026[\s\S]*Costs \$&amp; less[\s\S]*<h3>What&#39;s new<\/h3>/);
  assert.match(changelog, /<li>&lt;b&gt;One&lt;\/b&gt;<\/li>/);
  assert.match(changelog, /<h2>Gokko 26\.12\.1<\/h2>/);
  assert.match(changelog, /<\/main>[\s\S]*<\/html>/);
  assert.match(fillHome(page('index.html'), releases), /Gokko 26\.12\.2 is out!/);
});

test('stops when a page lost its place for the releases', () => {
  assert.throws(() => fillHome('<p>Nothing here</p>', [release('v26.12.2', '2026-12-29')]));
});

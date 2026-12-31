// Markdown to HTML, for the docs reader and for the Changelog
// (.github/scripts/build_site.mjs). The source is escaped first, so a page can
// never inject markup of its own.
export const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]);
const ext = 'target="_blank" rel="noopener"';

function mdInline(text) {
  const code = [];
  return esc(text)
    .replace(/`([^`]+)`/g, (_, c) => `\u0000${code.push(c) - 1}\u0000`)
    .replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, (_, label, url) =>
      /^(https?:|mailto:|#)/.test(url) ? `<a href="${url}" ${url.startsWith('#') ? '' : ext}>${label}</a>` : label)
    .replace(/\*\*([^*]+)\*\*/g, '<strong>$1</strong>')
    .replace(/(^|[^*\w])\*([^*\s][^*]*)\*(?!\w)/g, '$1<em>$2</em>')
    .replace(/(^|[^_\w])_([^_\s][^_]*)_(?!\w)/g, '$1<em>$2</em>')
    .replace(/ {2,}\n/g, '<br>')
    .replace(/\u0000(\d+)\u0000/g, (_, i) => `<code>${code[i]}</code>`);
}

const headingId = (html) => html.replace(/<[^>]+>/g, '').replace(/&[a-z#0-9]+;/g, '')
  .toLowerCase().replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-+|-+$/g, '');

function tableCells(line) {
  const cells = [];
  let cell = '';
  let code = false;
  for (const ch of line.trim().replace(/^\||\|$/g, '')) {
    if (ch === '`') code = !code;
    if (ch === '|' && !code) { cells.push(cell.trim()); cell = ''; } else cell += ch;
  }
  cells.push(cell.trim());
  return cells;
}

// [top] is the largest heading the text may use.
export function md(src, top = 2) {
  const lines = src.replace(/\r\n?/g, '\n').split('\n');
  const out = [];
  let i = 0;
  const isBlockStart = (l) => /^(#{1,6} |> ?|[-*] |\d+\. |---+\s*$|```|\||\s*$)/.test(l);
  while (i < lines.length) {
    const line = lines[i];
    if (!line.trim()) { i++; continue; }
    let m;
    if (/^```/.test(line)) {
      const code = [];
      i++;
      while (i < lines.length && !/^```\s*$/.test(lines[i])) code.push(lines[i++]);
      i++;
      out.push(`<pre><code>${esc(code.join('\n'))}</code></pre>`);
    } else if (/^\|/.test(line) && /^\|?[\s:|-]+\|?\s*$/.test(lines[i + 1] || '') && lines[i + 1].includes('-')) {
      const head = tableCells(line);
      i += 2;
      const rows = [];
      while (i < lines.length && /^\|/.test(lines[i])) rows.push(tableCells(lines[i++]));
      out.push(`<div class="table-wrap"><table><thead><tr>${head.map((c) => `<th>${mdInline(c)}</th>`).join('')}</tr></thead>`
        + `<tbody>${rows.map((r) => `<tr>${r.map((c) => `<td>${mdInline(c)}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`);
    } else if ((m = line.match(/^(#{1,6}) +(.*)$/))) {
      const level = Math.min(Math.max(m[1].length, top), 6);
      const text = mdInline(m[2]);
      out.push(`<h${level} id="${headingId(text)}">${text}</h${level}>`);
      i++;
    } else if (/^---+\s*$/.test(line)) {
      out.push('<hr>');
      i++;
    } else if (/^> ?/.test(line)) {
      const quote = [];
      while (i < lines.length && /^> ?/.test(lines[i])) quote.push(lines[i++].replace(/^> ?/, ''));
      out.push(`<blockquote>${md(quote.join('\n'), top)}</blockquote>`);
    } else if (/^([-*]|\d+\.) /.test(line)) {
      const ordered = /^\d+\. /.test(line);
      const items = [];
      while (i < lines.length && /^([-*]|\d+\.) /.test(lines[i])) {
        let item = lines[i++].replace(/^([-*]|\d+\.) /, '');
        while (i < lines.length && /^ {2,}\S/.test(lines[i])) item += '\n' + lines[i++].trim();
        items.push(`<li>${mdInline(item)}</li>`);
      }
      out.push(`<${ordered ? 'ol' : 'ul'}>${items.join('')}</${ordered ? 'ol' : 'ul'}>`);
    } else {
      const para = [line];
      i++;
      while (i < lines.length && !isBlockStart(lines[i])) para.push(lines[i++]);
      out.push(`<p>${mdInline(para.join('\n'))}</p>`);
    }
  }
  return out.join('\n');
}

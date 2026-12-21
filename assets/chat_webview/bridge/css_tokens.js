// What a piece of CSS refers to, read the way the browser reads it.
//
// The CSS object model cannot answer this alone: a shorthand holding `var()`
// reports an empty value for every longhand, and a constructed stylesheet does
// not show its `@import` rules. CSS tokens, though, are fixed by the spec
// whatever rule or property they sit in, so a tokenizer that knows comments,
// strings, escapes and `url()` finds every reference in any fragment of CSS.
//
// Pure string work, no DOM: the chat chrome uses it too (chrome/template.js).

// Embedded fonts and pictures make tokens of many megabytes, which a regex
// that matches a whole token overflows the stack on: these only find its end.
const TOKEN_START = /\/\*|["'\\]|[-\w\u0080-\uffff]/g;
const NAME_END = /[^-\w\u0080-\uffff]/g;
const URL_END = /[)\\]/g;
const STRING_END = { '"': /["\\\n]/g, "'": /['\\\n]/g };
const ONE_ESCAPE = /\\(?:[0-9a-f]{1,6}[ \t\n]?|[^]|$)/iy;
const SPACE = /[ \t\n]*/y;

/** Where the token at [from] ends: the first [stop] that is not escaped. */
function endOf(text, from, stop) {
  let at = from;
  for (;;) {
    stop.lastIndex = at;
    const match = stop.exec(text);
    if (!match) return text.length;
    if (match[0] !== '\\') return match.index;
    ONE_ESCAPE.lastIndex = match.index;
    ONE_ESCAPE.exec(text);
    at = ONE_ESCAPE.lastIndex;
  }
}

const ESCAPES = /\\(?:([0-9a-f]{1,6})[ \t\n]?|\n|([^]))/gi;

function unescapeCss(text) {
  if (text.indexOf('\\') < 0) return text;
  return text.replace(ESCAPES, (_, hex, char) => {
    if (hex === undefined) return char === undefined ? '' : char;
    const code = parseInt(hex, 16);
    const valid = code > 0 && code <= 0x10ffff && !(code >= 0xd800 && code <= 0xdfff);
    return valid ? String.fromCodePoint(code) : '\ufffd';
  });
}

/**
 * The references in [css], escapes decoded: `urls` are the contents of every
 * `url()`, `strings` every other quoted string (`image-set("…")` and
 * `@import "…"` load one), `functions` the lower-case function names.
 */
export function cssReferences(css) {
  const text = String(css == null ? '' : css).replace(/\r\n?|\f/g, '\n');
  const found = { urls: [], strings: [], functions: [] };
  let inUrl = false;
  let at = 0;
  for (;;) {
    TOKEN_START.lastIndex = at;
    const start = TOKEN_START.exec(text);
    if (!start) return found;
    const from = start.index;
    if (start[0] === '/*') {
      const end = text.indexOf('*/', from + 2);
      if (end < 0) return found;
      at = end + 2;
      continue;
    }
    const stringEnd = STRING_END[start[0]];
    if (stringEnd) {
      const end = endOf(text, from + 1, stringEnd);
      (inUrl ? found.urls : found.strings).push(unescapeCss(text.slice(from + 1, end)));
      inUrl = false;
      at = end + 1;
      continue;
    }
    inUrl = false;
    at = endOf(text, from, NAME_END);
    if (text[at] !== '(') continue;
    const name = unescapeCss(text.slice(from, at)).toLowerCase();
    at += 1;
    found.functions.push(name);
    if (name !== 'url') continue;
    SPACE.lastIndex = at;
    SPACE.exec(text);
    at = SPACE.lastIndex;
    if (STRING_END[text[at]]) {
      inUrl = true;
      continue;
    }
    const end = endOf(text, at, URL_END);
    found.urls.push(unescapeCss(text.slice(at, end)));
    at = end + 1;
  }
}

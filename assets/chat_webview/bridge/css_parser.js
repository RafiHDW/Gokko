// Reads message CSS the way the browser does, for the code that has to look
// inside a `<style>` block: the external media setting, the CSS diagnostics and
// the rules hoisted out of a message. Nothing here rewrites or applies it.

// Inert parsing host. `createHTMLDocument` has no browsing context, so
// stylesheets are parsed but never applied and never fetch anything.
let parserDocument;

function getParserDocument() {
  if (parserDocument !== undefined) return parserDocument;
  try {
    parserDocument = document.implementation.createHTMLDocument('glaze-css');
  } catch (_) {
    parserDocument = null;
  }
  return parserDocument;
}

// Parses [css] with a constructed stylesheet — never attached to any document,
// and `replaceSync` drops @import for us. Returns null when the engine has no
// constructible stylesheets (older WebKit).
function withConstructedSheet(css, read) {
  if (typeof CSSStyleSheet !== 'function') return null;
  try {
    const sheet = new CSSStyleSheet();
    sheet.replaceSync(css);
    return read(sheet);
  } catch (_) {
    return null;
  }
}

// Fallback parser: an inert document has no browsing context, so its
// stylesheets are parsed but never applied and never fetch anything.
function withInertSheet(css, read) {
  const doc = getParserDocument();
  if (!doc) return null;
  const holder = doc.createElement('style');
  holder.textContent = css;
  doc.head.appendChild(holder);
  try {
    return holder.sheet ? read(holder.sheet) : null;
  } catch (_) {
    return null;
  } finally {
    holder.remove();
  }
}

// Parses [css] the safe way and hands the stylesheet to [read]: a constructed
// stylesheet when the engine has them, the inert document otherwise. Returns
// null when neither is available. Shared with the message CSS diagnostics,
// which reads a sheet without rewriting anything.
export function withParsedSheet(css, read) {
  return withConstructedSheet(css, read) ?? withInertSheet(css, read);
}

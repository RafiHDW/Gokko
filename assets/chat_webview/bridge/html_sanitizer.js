// Message HTML (`sanitizeMessageHtml`) is filtered for *code* and nothing else.
// Turning message scripts off has to stop JS from running — it must not also
// rewrite the markup: elements, attributes, `<style>` blocks and `style="…"`
// reach the message shadow root exactly as the author wrote them, so a card
// renders the same with execution on and off. Only the things that run code
// are dropped: `<script>`, the frame elements that host a document of their
// own, `on…=` handlers, script-bearing URLs and animations of either.
//
// It honours the "Allow external media" setting: with it off, every load from
// a third-party host is dropped as well (see external_media.js).

import { animatedAttribute, stripExternalMedia } from './external_media.js';

const URL_ATTRIBUTES = new Set([
  'href', 'src', 'xlink:href', 'action', 'formaction', 'poster',
]);

// The elements a message may not carry while script execution is off. Each one
// hosts a document (or plugin) that runs code of its own, which is the one
// thing the disabled mode has to prevent. Everything that merely *renders* —
// `<form>`, SVG animation, `<use>`, `<link rel=stylesheet>`, custom elements —
// stays, because the toggle is not a markup policy.
const MESSAGE_CODE_ELEMENTS = new Set(['script', 'iframe', 'object', 'embed']);

// `javascript:` and `vbscript:` run on navigation; a non-image `data:` URL can
// carry a document that does the same. `data:image/…` is a picture, so it is
// left alone like the rest of the markup.
function isMessageCodeUrl(compact) {
  return compact.startsWith('javascript:') ||
    compact.startsWith('vbscript:') ||
    (compact.startsWith('data:') && !compact.startsWith('data:image/'));
}

// An SVG animation can change an attribute after it was checked. One that
// targets a link address or a handler goes; every other animation stays.
function animatesCode(element) {
  const name = animatedAttribute(element);
  return URL_ATTRIBUTES.has(name) || name.startsWith('on');
}

// Strips the code out of message HTML and touches nothing else: no element is
// dropped for how it looks, and `<style>` / `style="…"` are left byte-identical
// so the message renders exactly as written.
function stripMessageCode(container) {
  for (const element of Array.from(container.querySelectorAll('*'))) {
    if (MESSAGE_CODE_ELEMENTS.has(element.localName.toLowerCase()) ||
        animatesCode(element)) {
      element.remove();
      continue;
    }
    for (const attribute of Array.from(element.attributes)) {
      const name = attribute.name.toLowerCase();
      if (name.startsWith('on') || name === 'srcdoc') {
        element.removeAttribute(attribute.name);
        continue;
      }
      if (!URL_ATTRIBUTES.has(name)) continue;
      const compact = attribute.value
        .trim()
        .replace(/[\u0000-\u0020]+/g, '')
        .toLowerCase();
      if (isMessageCodeUrl(compact)) element.removeAttribute(attribute.name);
    }
  }
}

// [allowScripts] mirrors the app's message-script setting. With execution on
// the message HTML is inserted verbatim; with it off the code is removed and
// the markup and CSS are still inserted verbatim. [allowExternalMedia] off
// additionally drops every load from a third-party host (external_media.js).
export function sanitizeMessageTree(
  html,
  { allowScripts = false, allowExternalMedia = true } = {},
) {
  const template = document.createElement('template');
  template.innerHTML = String(html == null ? '' : html);
  if (!allowScripts) stripMessageCode(template.content);
  if (!allowExternalMedia) stripExternalMedia(template.content);
  return template.content;
}

/** [sanitizeMessageTree] as an HTML string. */
export function sanitizeMessageHtml(html, options = {}) {
  const { allowScripts = false, allowExternalMedia = true } = options;
  if (allowScripts && allowExternalMedia) return String(html == null ? '' : html);
  const template = document.createElement('template');
  template.content.appendChild(sanitizeMessageTree(html, options));
  return template.innerHTML;
}

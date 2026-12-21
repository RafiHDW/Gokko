// The "Allow external media" setting, off: message and ExtBlock HTML may not
// load anything from the network.
//
// Same idea as SillyTavern's "Forbid external media": a remote `src`, a remote
// `url()` in CSS, a remote `@import` or `@font-face` is dropped before the
// markup is inserted, so the browser never makes the request. Embedded media
// (`data:`, `blob:`) and Glaze's own media — served from the page's origin,
// the loopback file server or `file://` — keep working.

import { withParsedSheet } from './css_sanitizer.js';
import { cssReferences } from './css_tokens.js';

/** Hosts that serve Glaze's own pages and media, never a third party. */
const LOCAL_HOSTS = new Set([
  'localhost', '127.0.0.1', '[::1]', 'appassets.androidplatform.net',
]);

const NETWORK_PROTOCOLS = new Set(['http:', 'https:', 'ws:', 'wss:']);

/** Attributes whose URL the browser fetches on its own, without a click. */
const MEDIA_ATTRIBUTES = ['src', 'poster', 'background', 'data'];

/** SVG references that load a resource (`<a href>` is a link, not a load). */
const SVG_REFERENCE_ELEMENTS = new Set(['image', 'use', 'feimage']);

/** Attributes an SVG animation can point at a new URL while the page runs. */
const ANIMATED_URL = /^(?:href|src)$/;
const SVG_NAMESPACE = 'http://www.w3.org/2000/svg';

/** True when [value] would be fetched from a host other than Glaze itself. */
export function isExternalUrl(value) {
  // The parsed address decides, not its spelling: the browser accepts many
  // ways of writing the same absolute URL.
  let url;
  try {
    url = new URL(String(value == null ? '' : value), document.baseURI);
  } catch (_) {
    return false;
  }
  const host = url.hostname.toLowerCase();
  // A file on another machine is reached over the network too.
  if (url.protocol === 'file:') return host !== '' && !LOCAL_HOSTS.has(host);
  if (!NETWORK_PROTOCOLS.has(url.protocol)) return false;
  return !LOCAL_HOSTS.has(host) && host !== location.hostname.toLowerCase();
}

/** True when the CSS text [value] references an external URL. */
export function hasExternalCssUrl(value) {
  const { urls, strings } = cssReferences(value);
  return urls.some(isExternalUrl) || strings.some(isExternalUrl);
}

/** What an animation element animates, without a namespace prefix. */
export function animatedAttribute(element) {
  const name = element.getAttribute('attributeName');
  return name == null ? '' : name.trim().toLowerCase().replace(/^.*:/, '');
}

/** Drops every declaration of [style] that would load an external URL. */
function stripDeclarations(style) {
  if (!style || typeof style.item !== 'function') return;
  const external = [];
  for (let i = 0; i < style.length; i++) {
    const property = style.item(i);
    if (hasExternalCssUrl(style.getPropertyValue(property))) external.push(property);
  }
  for (const property of external) style.removeProperty(property);
  // A shorthand holding `var()` has no longhand values to read until it is
  // resolved: when it is what loads, all of it goes.
  if (!hasExternalCssUrl(style.cssText)) return;
  for (const property of Array.from(style)) {
    if (!style.getPropertyValue(property)) style.removeProperty(property);
  }
}

function stripRules(owner) {
  const rules = owner.cssRules;
  if (!rules) return;
  for (let i = rules.length - 1; i >= 0; i--) {
    const rule = rules[i];
    if (typeof CSSImportRule === 'function' && rule instanceof CSSImportRule) {
      if (isExternalUrl(rule.href)) owner.deleteRule(i);
      continue;
    }
    stripDeclarations(rule.style);
    stripRules(rule);
  }
}

/**
 * [css] without anything that loads an external URL. A sheet with no external
 * URL comes back byte-identical; one that has them is re-serialised by the
 * browser's own parser.
 */
export function stripExternalCss(css) {
  const source = String(css == null ? '' : css);
  if (!hasExternalCssUrl(source)) return source;
  const stripped = withParsedSheet(source, (sheet) => {
    stripRules(sheet);
    return Array.from(sheet.cssRules)
      .map((rule) => rule.cssText)
      .filter((text) => !hasExternalCssUrl(text))
      .join('\n');
  });
  return stripped ?? '';
}

function stripSrcset(element) {
  const srcset = element.getAttribute('srcset');
  if (srcset == null) return;
  const kept = srcset.split(',').map((candidate) => candidate.trim()).filter((candidate) => {
    const url = candidate.split(/[ \t\n\f\r]+/)[0] || '';
    return candidate && !isExternalUrl(url);
  });
  if (kept.length) {
    element.setAttribute('srcset', kept.join(', '));
  } else {
    element.removeAttribute('srcset');
  }
}

/** Drops SVG attributes that are CSS (`cursor="url(…)"`) and load externally. */
function stripPresentationAttributes(element) {
  for (const { name, value } of Array.from(element.attributes)) {
    if (/^(?:data-|aria-|on|(?:xlink:)?href$)/i.test(name)) continue;
    if (hasExternalCssUrl(value)) element.removeAttribute(name);
  }
}

/**
 * Removes every external load from the parsed markup under [container], in
 * place: media sources, stylesheet links, SVG references, and external URLs in
 * `<style>` blocks and `style="…"` attributes.
 */
export function stripExternalMedia(container) {
  for (const element of Array.from(container.querySelectorAll('*'))) {
    const localName = element.localName.toLowerCase();
    if (localName === 'link') {
      if (isExternalUrl(element.getAttribute('href')) || element.hasAttribute('imagesrcset')) {
        element.remove();
      }
      continue;
    }
    if (localName === 'style') {
      const css = element.textContent;
      const stripped = stripExternalCss(css);
      if (stripped !== css) element.textContent = stripped;
      continue;
    }
    if (ANIMATED_URL.test(animatedAttribute(element))) {
      element.remove();
      continue;
    }
    for (const name of MEDIA_ATTRIBUTES) {
      if (isExternalUrl(element.getAttribute(name))) element.removeAttribute(name);
    }
    stripSrcset(element);
    if (SVG_REFERENCE_ELEMENTS.has(localName)) {
      for (const name of ['href', 'xlink:href']) {
        if (isExternalUrl(element.getAttribute(name))) element.removeAttribute(name);
      }
    }
    if (element.hasAttribute('style') && hasExternalCssUrl(element.getAttribute('style'))) {
      stripDeclarations(element.style);
      const left = element.getAttribute('style');
      if (!left || hasExternalCssUrl(left)) element.removeAttribute('style');
    }
    if (element.namespaceURI === SVG_NAMESPACE) stripPresentationAttributes(element);
  }
}

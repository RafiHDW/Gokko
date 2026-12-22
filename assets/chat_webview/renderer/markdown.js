import { claimControls } from './controls.js';
import { syncCodeBlockMetadata } from './code_highlight.js';
import { formatMessageBody } from './macros_in_message.js';
import { inspectBlockedAtRules, reportCssErrors } from './css_diagnostics.js';
import { isolateImgGenPlaceholders } from './imggen_placeholder.js';
import { sanitizeMessageTree } from '../bridge/html_sanitizer.js';
import {
  hoistStyleFontFaces,
  hoistStyleImports,
  installMessageDocument,
} from './message_document.js';
import { retryFailedLocalImages } from './local_image_retry.js';

/** Cheap pre-sanitize probe for an embedded `<script>` in formatted HTML. */
const SCRIPT_TAG = /<script\b/i;

/**
 * Tell Flutter that a message wanted to run JS while execution is off, so the
 * app can offer to turn it on. The check has to run on the *formatted* HTML:
 * with execution off `sanitizeMessageHtml` drops every `<script>` before
 * insertion, so by the time the script runner looks at the DOM there is
 * nothing left to see. The bridge de-duplicates, so calling this on every
 * render is fine.
 */
function notifyMessageScriptBlocked() {
  try {
    window.bridge?.notifyMessageScriptBlocked?.();
  } catch (_) {
    // Bridge not wired yet — a later render notifies instead.
  }
}

/** `<style>` bodies as the message wrote them, before the CSS policy ran. */
const STYLE_BLOCK = /<style\b[^>]*>([\s\S]*?)(?:<\/style\s*>|$)/gi;

/**
 * The message's own CSS, as written.
 *
 * Read off the formatted HTML rather than the DOM: the sanitizer rewrites
 * every `<style>` before insertion, so by the time the message is on screen
 * the at-rules it carried are already gone.
 */
function styleSources(formatted) {
  const sources = [];
  STYLE_BLOCK.lastIndex = 0;
  let match;
  while ((match = STYLE_BLOCK.exec(formatted)) !== null) sources.push(match[1]);
  return sources;
}

/** What the CSS policy did to the message's at-rules, as report lines. */
function cssPolicyNotes(sources, refusedImports, refusedFontFaces) {
  const notes = refusedImports.map(
    (url) => `@import ignored: ${url} (only https is loaded)`,
  );
  notes.push(...refusedFontFaces);
  for (const css of sources) notes.push(...inspectBlockedAtRules(css));
  return notes;
}

/**
 * The tree each streaming message was last written from, as it was before the
 * passes that run on the live nodes (`:target`, placeholders, retries) touched
 * it. Only a reply still arriving has an entry.
 */
const streamedFrom = new WeakMap();

/** Elements written whole: their content is not a list of nodes to extend. */
const WRITE_WHOLE = new Set(['style', 'script', 'template', 'textarea', 'select', 'svg', 'math']);

/** Whether [live], written from [before], can become [after] by growing. */
function canGrow(live, before, after) {
  if (before.nodeType === 3 && after.nodeType === 3) return live.nodeType === 3;
  return before.nodeType === 1 && after.nodeType === 1 &&
    live.localName === after.localName && !live.shadowRoot &&
    !WRITE_WHOLE.has(after.localName) &&
    before.cloneNode(false).isEqualNode(after.cloneNode(false));
}

/** Turns [live], written from [before], into [after], keeping what is equal. */
function growNode(live, before, after) {
  if (after.nodeType === 3) {
    live.data = after.data;
    return;
  }
  const old = before.childNodes;
  const next = after.childNodes;
  let kept = 0;
  // A count that moved means somebody else changed these children.
  if (live.childNodes.length === old.length) {
    while (kept < old.length && kept < next.length &&
        old[kept].isEqualNode(next[kept])) kept++;
    if (kept < old.length && kept < next.length &&
        canGrow(live.childNodes[kept], old[kept], next[kept])) {
      growNode(live.childNodes[kept], old[kept], next[kept]);
      kept++;
    }
  }
  while (live.childNodes.length > kept) live.lastChild.remove();
  for (const node of Array.from(next).slice(kept)) {
    live.appendChild(claimControls(document.importNode(node, true)));
  }
}

/**
 * Writes the next prefix of a streaming reply.
 *
 * A reply grows at its end, yet every chunk used to replace the whole body: a
 * card's stylesheet was parsed again, every paragraph laid out again, and the
 * cost grew with the reply. Everything before the growing end stays, along
 * with what the reader opened or selected in it.
 */
function writeStreamed(root, tree) {
  const before = streamedFrom.get(root);
  if (before) growNode(root, before, tree);
  else root.replaceChildren(claimControls(document.importNode(tree, true)));
  streamedFrom.set(root, tree);
}

export function writeShadowContent({
  host,
  text,
  isUser,
  isTyping,
  formatter,
  searchQuery,
  applySearchHighlight,
  allowMessageScripts = false,
  allowExternalMedia = true,
  isReasoning = false,
  messageId,
}) {
  if (!host || !host.shadowRoot) return;
  const root = host.shadowRoot.querySelector('.glaze-message');
  if (!root) return;
  try {
    if (isTyping && (!text || !text.trim())) {
      root.innerHTML = '';
      return;
    }
    let formatted = formatMessageBody(
      formatter,
      text,
      isUser,
      isReasoning,
      !isTyping,
    );
    if (searchQuery) formatted = applySearchHighlight(formatted);
    if (!allowMessageScripts && SCRIPT_TAG.test(formatted)) {
      notifyMessageScriptBlocked();
    }
    // Strip the code before insertion: assigning active HTML first can fire
    // load/error handlers before a later cleanup gets a chance to remove them.
    // Markup and CSS are never touched — with execution off the message is
    // still rendered exactly as written, it just cannot run anything.
    const tree = sanitizeMessageTree(formatted, {
      allowScripts: allowMessageScripts,
      allowExternalMedia,
    });
    // A script runs again on every write and expects the markup it has not
    // touched yet; a search marks matches inside the live nodes.
    const rewrites = searchQuery ||
      (allowMessageScripts && SCRIPT_TAG.test(formatted));
    if (isTyping && !rewrites) {
      writeStreamed(root, tree);
    } else {
      streamedFrom.delete(root);
      root.replaceChildren(claimControls(document.importNode(tree, true)));
    }
    // Before anything else touches the tree: the placeholder's content moves
    // behind a shadow boundary, out of reach of the message's own CSS.
    isolateImgGenPlaceholders(root, messageId);
    syncCodeBlockMetadata(root);
    // A reply still arriving is half a stylesheet, and every unclosed brace in
    // it is on its way to being closed — report only what the message settled
    // on. `isGenerating` covers the whole reply, `isTyping` its first chunks.
    // `@font-face` does not work inside a shadow root, so the fonts a card
    // embeds or imports are lifted to the document head (INV-MR5).
    // Everything the CSS policy still refuses is reported instead of failing
    // silently.
    const styles = styleSources(formatted);
    const refusedImports = hoistStyleImports(styles, { allowExternalMedia });
    const refusedFontFaces = hoistStyleFontFaces(styles, { allowExternalMedia });
    if (!isTyping && !window.bridge?.isGenerating) {
      reportCssErrors(root, cssPolicyNotes(styles, refusedImports, refusedFontFaces));
    }
    // The message's document: `:target` re-keyed, the scoped `document.*`
    // lookups installed for later events, and the card's own scripts run.
    // See renderer/message_document.js and INV-MR1…INV-MR9.
    installMessageDocument(root, { allowMessageScripts });
    retryFailedLocalImages(root);
  } catch (e) {
    streamedFrom.delete(root);
    root.textContent = text || '';
    console.error('Formatter error:', e);
  }
}

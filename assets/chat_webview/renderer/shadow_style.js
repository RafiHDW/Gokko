/* Style block injected into every shadow root */
const BASE_STYLE = `
  :host { display: block; font-size: inherit; color: inherit; }
  .glaze-message { word-wrap: break-word; line-height: 1.6; color: inherit; }
  :where(.glaze-message) > :where(div, section, article, aside, header, footer,
    main, nav, figure, details, form, center, table) { overflow-wrap: normal; }
  :where(.glaze-message) :where(*, *::before, *::after) { box-sizing: border-box; }
  :where(.glaze-message) p { margin: 0 0 var(--chat-paragraph-gap, 0.8em) 0; }
  :where(.glaze-message) p:first-child { margin-top: 0; }
  :where(.glaze-message) p:last-child { margin-bottom: 0; }
  :where(.glaze-message) strong { font-weight: 700; color: var(--current-bold-color, inherit); }
  :where(.glaze-message) em { font-style: italic; }
  :where(.glaze-message) del { text-decoration: line-through; }
  :where(.glaze-message) code {
    background: rgba(0,0,0,0.18);
    padding: 2px 6px;
    border-radius: 4px;
    font-family: 'Consolas','Monaco','Courier New',monospace;
    font-size: 0.9em;
    color: var(--current-code-color, inherit);
  }
  :where(.glaze-message) pre {
    background: rgba(0,0,0,0.18);
    padding: 12px;
    border-radius: 8px;
    overflow-x: auto;
    margin: 12px 0;
  }
  :where(.glaze-message) pre code { background: none; padding: 0; }
  .glaze-message blockquote,
  .glaze-message .chat-blockquote {
    border-left: 3px solid var(--current-italic-color, var(--italic-color, #888));
    margin: 4px 0;
    padding: 2px 8px;
    color: var(--current-italic-color, var(--italic-color, #888));
    font-style: italic;
  }
  .glaze-message .chat-quote,
  .glaze-message .chat-quote-text {
    color: var(--chat-dialogue-color,
      var(--current-quote-color, var(--quote-color, #C42A4A)));
  }
  .glaze-message :is(.font-color-block, [data-own-color])
    :is(.chat-quote, .chat-quote-text, .chat-italic) { color: inherit; }
  .glaze-message .chat-italic {
    color: var(--current-italic-color, var(--italic-color, #888));
    font-style: italic;
  }
  /* Emphasis inside dialogue stays dialogue: italic, in the quote colour. */
  .glaze-message .chat-quote-text .chat-italic { color: inherit; }
  :where(.glaze-message) :where(.chat-quote-text, .font-color-block, [data-own-color]) strong { color: inherit; }
  :where(.glaze-message) a { color: var(--primary-color, #C42A4A); text-decoration: underline; }
  :where(.glaze-message) img { max-width: 100%; height: auto; border-radius: 8px; margin: 8px 0; }
  /* Media Chromium lays out at a fixed intrinsic width. An audio element is
     300px wide by default, which is wider than a bubble gets on a phone (88%
     of the screen, less its padding) - so the player painted straight through
     the bubble's rounded border. Constraining the element is the fix rather
     than clipping the bubble: a card is allowed to paint outside it, which is
     what the CSS-only overlay cards are built on. */
  :where(.glaze-message) audio,
  :where(.glaze-message) video,
  :where(.glaze-message) iframe,
  :where(.glaze-message) canvas,
  :where(.glaze-message) embed,
  :where(.glaze-message) object {
    max-width: 100%;
    min-width: 0;
  }
  .glaze-message .chat-quote-unclosed {
    color: var(--current-quote-color, var(--quote-color, #C42A4A));
    opacity: 0.7;
  }
  .glaze-message .glaze-hc,
  .glaze-message .glaze-glow,
  .glaze-message .glaze-cg,
  .glaze-message .glaze-grad { font-weight: inherit; }
  .glaze-message .glaze-bg { color: #fff; }
  .glaze-message .glaze-mark { color: var(--current-quote-color, var(--quote-color, #C42A4A)); }
  .glaze-message .glaze-active { background: #ffeb3b; color: #000; padding: 2px 4px; border-radius: 4px; }
  .glaze-message .glaze-accent { color: var(--primary-color, #C42A4A); font-weight: 600; font-style: normal; }
  :where(.glaze-message) hr {
    border: 0;
    border-top: 1px solid var(--border-color, rgba(255,255,255,0.1));
    margin: 10px 0;
  }
  .glaze-message .font-style-block,
  .glaze-message .font-color-block { display: inline-block; vertical-align: baseline; color: inherit; }
  .glaze-message .code-block-wrapper { position: relative; margin: 8px 0; }
  /* Where a card's document.body.appendChild lands (INV-MR6). display:
     contents so the node lays out where the card expected it to, while
     staying under the message's own stylesheet. */
  .glaze-message .glaze-message-overlay { display: contents; }
  .glaze-message .code-block-header {
    display: flex; align-items: center; justify-content: space-between;
    gap: 8px; padding: 2px 4px 2px 12px;
    background: rgba(0,0,0,0.28);
    border-radius: 8px 8px 0 0;
  }
  .glaze-message .code-block-wrapper > pre { margin: 0; border-radius: 0 0 8px 8px; }
  .glaze-message .code-lang {
    font-size: 11px; opacity: 0.6;
    text-transform: lowercase; font-family: 'Consolas','Monaco','Courier New',monospace;
  }
  .glaze-message .code-copy-btn {
    display: flex; align-items: center; justify-content: center;
    width: 28px; height: 28px; padding: 0;
    background: none; border: none; border-radius: 6px;
    color: inherit; opacity: 0.6; cursor: pointer;
  }
  .glaze-message .code-copy-btn:hover { opacity: 1; background: rgba(255,255,255,0.08); }
  .glaze-message .code-copy-btn svg { width: 16px; height: 16px; fill: currentColor; }
  .glaze-message .code-copy-btn .code-copied-icon,
  .glaze-message .code-copy-btn[data-copied] .code-copy-icon { display: none; }
  .glaze-message .code-copy-btn[data-copied] .code-copied-icon { display: block; }
  .glaze-message .code-copy-btn[data-copied] { opacity: 1; }
  .glaze-message .janitor-img-wrapper {
    display: inline-block; position: relative; max-width: 100%; margin: 4px 0;
  }
  .glaze-message .janitor-img-wrapper .janitor-img {
    max-width: 100%; border-radius: 8px; cursor: pointer; display: block;
  }
  .glaze-message .janitor-options-btn,
  .glaze-message .imggen-options-btn {
    position: absolute;
    top: 8px;
    right: 8px;
    width: 28px;
    height: 28px;
    border-radius: 50%;
    background: rgba(0,0,0,0.50);
    border: none;
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
    padding: 0;
    opacity: 0;
    color: #fff;
    font-size: 18px;
    line-height: 1;
    transition: opacity 0.2s, background 0.15s;
  }
  .glaze-message .janitor-img-wrapper:hover .janitor-options-btn,
  .glaze-message .imggen-result-wrapper:hover .imggen-options-btn { opacity: 1; }
  @media (hover: none) {
    .glaze-message .janitor-options-btn,
    .glaze-message .imggen-options-btn { opacity: 0.7; }
  }
  .glaze-message .janitor-options-btn:active,
  .glaze-message .imggen-options-btn:active { background: rgba(0,0,0,0.75); }
  /* The scrim stays small on the picture; the finger gets 44px. */
  .glaze-message .imggen-options-btn::after {
    content: '';
    position: absolute;
    inset: -8px;
  }
  .glaze-message .janitor-options-btn svg,
  .glaze-message .imggen-options-btn svg { width: 16px; height: 16px; fill: #fff; pointer-events: none; }

  /* ── Imagen: drawing line ──
     Fallback only. The placeholder moves its content into a shadow root of its
     own right after insertion (renderer/imggen_placeholder.js), so message CSS
     cannot restyle it; these rules are what paints the line on an engine that
     refuses attachShadow. */
  .glaze-message .imggen-loading {
    display: block;
    position: relative;
    box-sizing: border-box;
    max-width: 100%;
    min-height: 44px;
    margin: 8px 0;
    padding: 12px 16px;
    border-radius: 16px;
    background: rgba(var(--primary-rgb, 121, 150, 206), 0.1);
    font-size: 14px;
    font-weight: 500;
    line-height: 20px;
    cursor: pointer;
    user-select: none;
  }
  .glaze-message .imggen-loading-timer {
    margin-inline-start: 12px;
    opacity: 0.7;
    font-variant-numeric: tabular-nums;
  }
  .glaze-message .imggen-stop-btn {
    position: absolute;
    top: 0;
    right: 0;
    width: 44px;
    height: 44px;
    padding: 0;
    border: none;
    background: none;
    color: inherit;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: center;
  }
  .glaze-message .imggen-stop-btn svg { width: 18px; height: 18px; fill: currentColor; pointer-events: none; }
  .glaze-message .imggen-queued-hint { display: none; }
  .glaze-message .imggen-loading.imggen-queued .imggen-loading-hint,
  .glaze-message .imggen-loading.imggen-queued .imggen-loading-timer,
  .glaze-message .imggen-loading.imggen-queued .imggen-stop-btn { display: none; }
  .glaze-message .imggen-loading.imggen-queued .imggen-queued-hint { display: inline; }
  .glaze-message .imggen-loading-prompt { display: none; }
  .glaze-message .imggen-loading.expanded .imggen-loading-prompt {
    display: block;
    margin-top: 8px;
    font-size: 12px;
    font-weight: 400;
    line-height: 18px;
    opacity: 0.75;
  }

  /* ── Broken message CSS: author-facing report ── */
  .glaze-message .glaze-css-error {
    margin: 8px 0;
    padding: 8px 10px;
    border-radius: 8px;
    box-sizing: border-box;
    max-width: 100%;
    background: rgba(var(--error-rgb, 255, 69, 58), 0.1);
    border: 1px solid rgba(var(--error-rgb, 255, 69, 58), 0.28);
    font-family: 'Consolas','Monaco','Courier New',monospace;
    font-size: 11px;
    line-height: 1.5;
    color: rgba(var(--error-rgb, 255, 69, 58), 0.9);
    word-break: break-word;
  }
  .glaze-message .glaze-css-error-head {
    font-weight: 700;
    letter-spacing: 0.06em;
    margin-bottom: 3px;
  }
  .glaze-message .glaze-css-error-item { opacity: 0.85; }

  /* ── Imagen: error line, only in chats from before pictures were drawn
     beside the reply ── */
  .glaze-message .imggen-error {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 4px 12px;
    max-width: 100%;
    margin: 8px 0;
    padding: 12px 16px;
    box-sizing: border-box;
    border-radius: 16px;
    background: rgba(var(--error-rgb, 255, 69, 58), 0.1);
    font-size: 14px;
    line-height: 20px;
  }
  .glaze-message .imggen-error-icon {
    flex: none;
    color: rgb(var(--error-rgb, 255, 69, 58));
    font-size: 18px;
    line-height: 20px;
  }
  .glaze-message .imggen-error-msg { flex: 1; min-width: 0; overflow-wrap: anywhere; }
  .glaze-message .imggen-error-actions { display: flex; flex-basis: 100%; gap: 4px; margin: 0 -12px -8px; }
  .glaze-message .imggen-error-retry,
  .glaze-message .imggen-error-options {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    min-width: 44px;
    height: 44px;
    padding: 0 12px;
    border: none;
    border-radius: 10px;
    background: none;
    color: inherit;
    font: inherit;
    font-weight: 500;
    cursor: pointer;
  }
  .glaze-message .imggen-error-retry:active,
  .glaze-message .imggen-error-options:active { background: rgba(var(--error-rgb, 255, 69, 58), 0.12); }
  .glaze-message .imggen-error-options svg {
    width: 18px;
    height: 18px;
    fill: currentColor;
    pointer-events: none;
  }

  /* ── Imagen: result ── */
  .glaze-message .imggen-result-wrapper {
    display: inline-block;
    position: relative;
    margin: 6px 0;
    max-width: 100%;
  }
  /* Block-level image switcher: the message switcher, shrunk and made
     see-through so it sits on the picture without covering it. Only rendered
     when the block holds more than one image. */
  .glaze-message .imggen-variants {
    position: absolute;
    left: 8px;
    bottom: 8px;
    display: flex;
    align-items: center;
    gap: 1px;
    height: 18px;
    padding: 0 2px;
    border-radius: 9px;
    background: rgba(0, 0, 0, 0.38);
    border: 1px solid rgba(255, 255, 255, 0.10);
    color: rgba(255, 255, 255, 0.92);
    font-size: 10px;
    line-height: 1;
    opacity: 0.45;
    transition: opacity 0.15s;
  }
  .glaze-message .imggen-result-wrapper:hover .imggen-variants { opacity: 1; }
  .glaze-message .imggen-variant-btn {
    width: 16px;
    height: 16px;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 0;
    border: none;
    background: none;
    color: inherit;
    cursor: pointer;
  }
  .glaze-message .imggen-variant-btn svg {
    width: 12px;
    height: 12px;
    fill: currentColor;
    pointer-events: none;
  }
  .glaze-message .imggen-variant-btn:active { opacity: 0.6; }
  .glaze-message .imggen-variant-count {
    min-width: 20px;
    text-align: center;
    font-variant-numeric: tabular-nums;
  }

  .glaze-message .imggen-result {
    max-width: 100%;
    border-radius: 16px;
    display: block;
    margin: 0;
    cursor: pointer;
  }
  /* A picture whose card styled it (INV-IG14): the wrapper leaves the layout,
     so the author's width/position resolve against the author's own box, and
     the image is the plain <img> the card was written for. The overlay
     buttons anchor to the nearest positioned box of the card. */
  .glaze-message .imggen-result-wrapper.imggen-authored { display: contents; }
  .glaze-message .imggen-authored > .imggen-result {
    display: inline;
    border-radius: 0;
  }
  .glaze-message table tbody tr:nth-child(even) { background-color: rgba(255,255,255,0.02); }
  .glaze-message table td { padding: 8px 12px; border-bottom: 1px solid rgba(255,255,255,0.08); }
  .glaze-message .chat-table {
    border-collapse: collapse;
    width: 100%;
    margin: 10px 0;
    font-size: 0.95em;
  }
  .glaze-message .chat-table th {
    padding: 8px 12px;
    text-align: left;
    font-weight: 600;
    border-bottom: 1px solid rgba(255,255,255,0.18);
  }
  /* Message headings stay close to body text — a bubble is not a document. */
  .glaze-message .chat-heading {
    margin: 12px 0 6px;
    line-height: 1.25;
    font-weight: 700;
  }
  .glaze-message .chat-heading:first-child { margin-top: 0; }
  .glaze-message h1.chat-heading { font-size: 1.35em; }
  .glaze-message h2.chat-heading { font-size: 1.22em; }
  .glaze-message h3.chat-heading { font-size: 1.12em; }
  .glaze-message h4.chat-heading,
  .glaze-message h5.chat-heading,
  .glaze-message h6.chat-heading { font-size: 1em; }
  .search-highlight-text {
    background-color: rgba(255, 215, 0, 0.4);
    color: #fff;
    border-radius: 4px;
    padding: 0 2px;
  }
  .search-highlight-text.active-search-match {
    background-color: rgba(244, 67, 54, 0.8);
    color: #fff;
  }
  /* Only the app's own reasoning panel. A card's <details>/<summary> is
     styled by its author alone — no frame, no marker swap, no arrow. */
  .glaze-message details.reasoning-block {
    margin: 8px 0;
    border: 1px solid rgba(255,255,255,0.08);
    border-radius: 8px;
    overflow: hidden;
    font-size: 0.95em;
    opacity: 0.9;
  }
  .glaze-message details.reasoning-block > summary {
    padding: 8px 12px;
    cursor: pointer;
    background: rgba(0,0,0,0.18);
    font-weight: 500;
    line-height: 1.4;
  }
  .search-highlight-text {
    background-color: rgba(255,215,0,0.4);
    border-radius: 4px;
    padding: 0 2px;
  }
  .search-highlight-text.active-search-match {
    background-color: rgba(244,67,54,0.8);
    color: #fff;
  }
  .edit-textarea {
    display: block;
    width: 100%;
    padding: 8px;
    border: 1px solid rgba(255,255,255,0.12);
    border-radius: 8px;
    background: var(--bg-color, #1a1a2e);
    color: var(--text-color, #e0e0e0);
    font-size: var(--font-size, 15px);
    font-family: inherit;
    resize: none;
    outline: none;
    line-height: 1.6;
    field-sizing: content;
  }
  .edit-textarea:focus { border-color: var(--primary-color, #C42A4A); }
  .message-section.editing .msg-reasoning { display: none; }
`;

const HAS_LAYERS = typeof CSSLayerBlockRule === 'function';

export function inStyleLayer(name, css) {
  return HAS_LAYERS && css ? `@layer ${name} {\n${css}\n}` : css;
}

// Outside the layers: the overlay because a card must not undo it, the tag
// colour because a theme must not. That one has no specificity at all, so any
// rule in the card's own CSS still wins over it.
const CORE_STYLE = `
  .glaze-message .glaze-message-overlay { display: contents; }
  :where([data-own-color])
    :where(.chat-quote, .chat-quote-text, .chat-italic, strong) { color: inherit; }
`;

export const SHADOW_STYLE =
  (HAS_LAYERS ? '@layer glaze-base, glaze-theme;\n' : '') +
  inStyleLayer('glaze-base', BASE_STYLE) +
  CORE_STYLE;

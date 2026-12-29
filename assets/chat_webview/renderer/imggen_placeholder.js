/* Isolates the "generating image" placeholder from message CSS.
 *
 * A message body is authored content: cards ship their own `<style>` blocks,
 * and those rules land in the same shadow root as everything the formatter
 * renders. A card that styles `div`, `button` or `*` therefore restyles the
 * loading placeholder too — and because a card's rules can carry `!important`,
 * no amount of specificity in `SHADOW_STYLE` wins that fight. The placeholder
 * is app chrome, not part of the reply, so it must look the same in every chat.
 *
 * The fix is a boundary rather than a specificity war: each `.imggen-loading`
 * becomes a shadow host of its own and its content moves inside, where message
 * rules cannot reach. Two leaks are closed by hand:
 *
 *  - the host element itself still lives in the message tree, so the geometry
 *    that keeps the block visible is pinned as inline `!important` (inline
 *    `!important` outranks a stylesheet's);
 *  - inherited properties (font, colour, spacing) cross a shadow boundary, so
 *    the wrapper inside starts from `all: initial` and sets its own.
 *
 * The shadow root is open, which is what keeps the rest of the WebView working
 * unchanged: click dispatch already walks `composedPath()` (it pierces shadow
 * boundaries), and `ImgGenTimer` descends into the nested root for its ticker.
 */

/** Styles for the placeholder's own shadow tree. Message CSS cannot reach it. */
const PLACEHOLDER_CSS = `
  :host { display: block; }
  .imggen-root {
    /* Cuts every inherited property off at the boundary, so a card's
       font-size / color / letter-spacing stops here. Custom properties are
       exempt from \`all\`, which is what lets the pinned theme values below
       still reach in. */
    all: initial;
    display: block;
    box-sizing: border-box;
    width: 100%;
    min-height: 44px;
    padding: 12px 16px;
    border-radius: 16px;
    background: rgba(var(--imggen-accent, 121, 150, 206), 0.1);
    font-family: var(--imggen-font, sans-serif);
    font-size: 14px;
    line-height: 20px;
    color: var(--imggen-fg, #e0e0e0);
    text-align: start;
    cursor: pointer;
    -webkit-user-select: none;
    user-select: none;
  }
  .imggen-head {
    display: flex;
    align-items: center;
    gap: 12px;
  }
  .imggen-spinner {
    flex: none;
    box-sizing: border-box;
    width: 18px;
    height: 18px;
    border: 2px solid rgba(var(--imggen-accent, 121, 150, 206), 0.25);
    border-top-color: rgb(var(--imggen-accent, 121, 150, 206));
    border-radius: 50%;
    animation: imggen-turn 1s infinite linear;
  }
  :host(.imggen-still) .imggen-spinner { animation: none; }
  @media (prefers-reduced-motion: reduce) {
    .imggen-spinner { animation: none; }
  }
  .imggen-loading-hint,
  .imggen-queued-hint { font-weight: 500; }
  .imggen-loading-timer {
    opacity: 0.7;
    font-variant-numeric: tabular-nums;
  }
  /* Queued: the reply is still streaming, or post-gen has not reached the
     image stage yet, so nothing is generating (INV-IG1). Neither an elapsed
     time nor a Stop button means anything here — the timer would count a wait
     that is not the generation's, and the button would cancel a token that
     does not exist yet. */
  .imggen-queued-hint { display: none; }
  :host(.imggen-queued) .imggen-loading-hint,
  :host(.imggen-queued) .imggen-loading-timer,
  :host(.imggen-queued) .imggen-stop-btn { display: none; }
  :host(.imggen-queued) .imggen-queued-hint { display: inline; }
  .imggen-stop-btn {
    position: absolute;
    top: 0;
    right: 0;
    width: 44px;
    height: 44px;
    margin: 0;
    padding: 0;
    border: none;
    background: none;
    color: inherit;
    cursor: pointer;
    display: flex;
    align-items: center;
    justify-content: center;
  }
  .imggen-stop-btn:active { opacity: 0.6; }
  .imggen-stop-btn svg {
    width: 18px;
    height: 18px;
    fill: currentColor;
    pointer-events: none;
  }
  /* Tapping the line opens what is being drawn; the class lands on the host. */
  .imggen-loading-prompt { display: none; }
  :host(.expanded) .imggen-loading-prompt {
    display: block;
    margin-top: 8px;
    font-size: 12px;
    line-height: 18px;
    opacity: 0.75;
    max-height: 144px;
    overflow-y: auto;
    word-break: break-word;
  }
  @keyframes imggen-turn { to { transform: rotate(360deg); } }
`;

/* Geometry pinned on the host, where message rules still apply. Inline
 * `!important` is the one declaration a message stylesheet cannot outrank, so
 * these are the properties a card must not be able to take away: the ones that
 * would hide the block outright, and the box the shadow tree is laid out in.
 * Painting is left to `.imggen-root` inside, hence the transparent host. */
const HOST_STYLE = [
  ['display', 'block'],
  ['position', 'relative'],
  ['box-sizing', 'border-box'],
  ['inset', 'auto'],
  ['width', 'auto'],
  ['max-width', '100%'],
  ['height', 'auto'],
  ['min-height', '44px'],
  ['max-height', 'none'],
  ['margin', '8px 0'],
  ['padding', '0'],
  ['border', '0'],
  ['border-radius', '16px'],
  ['overflow', 'hidden'],
  ['background', 'transparent'],
  ['box-shadow', 'none'],
  ['animation', 'none'],
  ['transform', 'none'],
  ['filter', 'none'],
  ['clip-path', 'none'],
  ['mix-blend-mode', 'normal'],
  ['float', 'none'],
  ['opacity', '1'],
  ['visibility', 'visible'],
  ['pointer-events', 'auto'],
  ['cursor', 'pointer'],
];

/* What *should* reach in: the app's own text colour, accent and font, so the
 * line belongs to the theme on a light page as well as a dark one. Custom
 * properties survive `all: initial`, and pinning the value the app set on the
 * document keeps a card from redefining it out from under the block. */
const PINNED_THEME = [
  ['--text-color', '--imggen-fg'],
  ['--primary-rgb', '--imggen-accent'],
];
const PINNED_FONT = '--imggen-font';

/** Children that belong on the placeholder's header row, in that order. */
const HEAD_CLASSES = [
  'imggen-loading-hint',
  'imggen-queued-hint',
  'imggen-loading-timer',
];

/** Holds the spinner still while Battery Saver is on. */
const STILL_CLASS = 'imggen-still';

/** Marks a block that is waiting its turn rather than generating. */
const QUEUED_CLASS = 'imggen-queued';

/* Elapsed-clock starts, keyed `<messageId>#<imgIndex>`.
 *
 * The clock belongs to the *generation*, not to the DOM node showing it. Every
 * render replaces the message body wholesale (`root.innerHTML = …`), so the
 * placeholder is a new element each time and anything stored on it is lost;
 * and the formatter memoizes its output on the message text, so the
 * `data-start` baked into the HTML is whatever the first render of that text
 * happened to stamp. Neither of those is the generation.
 *
 * Holding the start here instead means a re-render finds the clock it left
 * running — a new message arriving mid-generation used to send it back to
 * 0.0s — while a genuinely new attempt starts from zero, because the entry is
 * dropped as soon as the block stops being pending. */
const clockStarts = new Map();

/* The id of the message [node] belongs to, crossing shadow boundaries.
 *
 * Only a fallback. A section is built and its content written *before* it is
 * appended, so during the first render of a message there is no
 * `data-message-id` above the placeholder to find — which is why every caller
 * that knows the id passes it in. */
function messageIdOf(node) {
  let current = node;
  while (current) {
    if (current.nodeType === 1 && current.dataset && current.dataset.messageId) {
      return current.dataset.messageId;
    }
    // A ShadowRoot has no parentNode; its `host` is the way out.
    current = current.parentNode || current.host || null;
  }
  return '';
}

/** Which generation a placeholder's clock belongs to. */
function clockKey(block, messageId) {
  const index = (block.dataset && block.dataset.imgIndex) || '';
  return `${messageId || messageIdOf(block)}#${index}`;
}

/**
 * Whether a pending block is waiting rather than generating.
 *
 * `isGeneratingImage` is the image stage, and that stage is the only thing
 * that ever generates from an `[IMG:GEN…]` tag: `ImageGenProcessor` raises the
 * flag before it dispatches the first block of a message and drops it after
 * the last, on the pipeline path and on every manual retry alike. So the block
 * is live exactly while the flag is up — and queued for the whole reply
 * stream, the post-gen work before the image stage (with Studio on the cleaner
 * runs first and takes seconds), and any block simply left pending.
 *
 * Reading one flag rather than inferring from `isGenerating` also means there
 * is no window between the stream ending and post-gen taking its hold where a
 * block would flicker into a running state it is not in.
 */
function isQueued() {
  const bridge = window.bridge;
  if (!bridge) return false;
  return !bridge.isGeneratingImage;
}

/**
 * Re-reads the generation flags and restamps the placeholders on screen.
 *
 * Called by the bridge whenever a flag changes, because the transition can
 * happen with no re-render at all: the reply's last chunk is already painted
 * when the stream ends. The restamp matters as much as the class — `data-start`
 * was written when the block was *rendered*, so a block that waited out a long
 * reply would otherwise jump straight to "48.2s" the moment it goes live.
 */
export function refreshImgGenPlaceholderState() {
  const queued = isQueued();
  for (const host of document.querySelectorAll('.message-content')) {
    const root = host.shadowRoot;
    if (!root) continue;
    for (const block of root.querySelectorAll('.imggen-loading')) {
      const wasQueued = block.classList.contains(QUEUED_CLASS);
      if (wasQueued === queued) continue;
      block.classList.toggle(QUEUED_CLASS, queued);
      if (!queued) restartTimer(block);
    }
  }
}

/** Starts the elapsed clock from now, so it measures the generation itself. */
function restartTimer(block) {
  stampTimer(block, recordClockStart(clockKey(block), Date.now()));
}

/** Picks up a clock already running for this generation, or starts one. */
function resumeTimer(block, messageId) {
  const key = clockKey(block, messageId);
  const running = clockStarts.get(key);
  stampTimer(block, running == null
    ? recordClockStart(key, Date.now())
    : running);
}

function recordClockStart(key, at) {
  clockStarts.set(key, at);
  return at;
}

/** Writes [start] onto the placeholder's timer and paints the reading now. */
function stampTimer(block, start) {
  const root = block.shadowRoot || block;
  const timer = root.querySelector('.imggen-loading-timer');
  if (!timer) return;
  timer.dataset.start = String(start);
  timer.textContent = `${((Date.now() - start) / 1000).toFixed(1)}s`;
}

/* Forgets the clocks of generations that are over.
 *
 * A key survives only while its placeholder is still on screen: once the
 * picture lands, or the attempt fails, the block is gone and the next attempt
 * has to start from zero — which is the whole point of a retry.
 *
 * Only messages that are currently mounted are considered. A row the virtual
 * window unmounted has not finished generating, it has scrolled out of the
 * window, and it must find its clock again when it comes back. */
function pruneClocks() {
  if (clockStarts.size === 0) return;
  const live = new Set();
  const mounted = new Set();
  for (const host of document.querySelectorAll('.message-content')) {
    mounted.add(messageIdOf(host));
    const root = host.shadowRoot;
    if (!root) continue;
    for (const block of root.querySelectorAll('.imggen-loading')) {
      live.add(clockKey(block));
    }
  }
  for (const key of Array.from(clockStarts.keys())) {
    const messageId = key.slice(0, key.lastIndexOf('#'));
    if (!mounted.has(messageId)) continue;
    if (!live.has(key)) clockStarts.delete(key);
  }
}

/**
 * Moves every `.imggen-loading` placeholder under [root] into a shadow root of
 * its own. Idempotent: a placeholder that already has one is left alone, so
 * calling this after every render costs one query on an unchanged message.
 */
export function isolateImgGenPlaceholders(root, messageId) {
  if (!root || !root.querySelectorAll) return;
  for (const host of root.querySelectorAll('.imggen-loading')) {
    if (host.shadowRoot) continue;
    try {
      isolateOne(host, messageId);
    } catch (_) {
      // attachShadow refuses a host that already has one, and older engines
      // may refuse it outright. The block then renders from SHADOW_STYLE's
      // fallback rules — plainer, but never missing.
    }
  }
  // Next frame, not now: this runs while the section being rendered is still
  // detached, so the document still shows the message as it was a moment ago.
  // A block that just finished is live in that tree and dead in the new one.
  schedulePrune();
}

/* Coalesces the prune to one pass per frame.
 *
 * A render writes every mounted message, so an un-coalesced prune would sweep
 * the whole list once per message; and it has to run after the new sections
 * are attached, which is the frame after this one. */
let prunePending = false;
function schedulePrune() {
  if (prunePending || clockStarts.size === 0) return;
  prunePending = true;
  const run = () => {
    prunePending = false;
    pruneClocks();
  };
  if (typeof requestAnimationFrame === 'function') {
    requestAnimationFrame(run);
  } else {
    Promise.resolve().then(run);
  }
}

function isolateOne(host, messageId) {
  const shadow = host.attachShadow({ mode: 'open' });

  const wrapper = host.ownerDocument.createElement('div');
  wrapper.className = 'imggen-root';

  const head = host.ownerDocument.createElement('div');
  head.className = 'imggen-head';
  const spinner = host.ownerDocument.createElement('span');
  spinner.className = 'imggen-spinner';
  spinner.setAttribute('aria-hidden', 'true');
  head.appendChild(spinner);
  wrapper.appendChild(head);

  // The formatter emits the hint, the timer, the stop button and the prompt as
  // flat siblings; the header row is assembled here so the nested stylesheet
  // has a box to lay the first two out in.
  for (const child of Array.from(host.childNodes)) {
    const className = child.nodeType === 1 ? child.className : '';
    const inHead = typeof className === 'string' &&
      HEAD_CLASSES.some((name) => className.split(/\s+/).includes(name));
    (inHead ? head : wrapper).appendChild(child);
  }

  const style = host.ownerDocument.createElement('style');
  style.textContent = PLACEHOLDER_CSS;
  shadow.appendChild(style);
  shadow.appendChild(wrapper);

  for (const [property, value] of HOST_STYLE) {
    host.style.setProperty(property, value, 'important');
  }
  pinTheme(host);
  host.classList.toggle(STILL_CLASS, !!window.bridge?.batterySaver);
  // A freshly rendered block starts in whichever state the flags describe; a
  // render during streaming must not paint a running one for a frame.
  //
  // `resumeTimer`, not `restartTimer`: this element is new on every render of
  // the message, but the generation it stands for may have been running for
  // half a minute.
  if (isQueued()) {
    host.classList.add(QUEUED_CLASS);
  } else {
    resumeTimer(host, messageId);
  }
}

function pinTheme(host) {
  let theme;
  let font;
  try {
    theme = getComputedStyle(host.ownerDocument.documentElement);
    font = getComputedStyle(host.ownerDocument.body).fontFamily;
  } catch (_) {
    // No computed style to read (a detached tree): the stylesheet's own
    // fallbacks stand in.
    return;
  }
  for (const [source, pinned] of PINNED_THEME) {
    const value = theme.getPropertyValue(source).trim();
    if (value) host.style.setProperty(pinned, value, 'important');
  }
  if (font) host.style.setProperty(PINNED_FONT, font, 'important');
}

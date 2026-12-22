/* Extracted from ../bridge.legacy.js. Keep public behavior stable. */

import { controlAction, isPress, messageInPath } from '../renderer/controls.js';
import { TARGET_ATTRIBUTE } from '../renderer/target_toggle.js';

const XLINK_NAMESPACE = 'http://www.w3.org/1999/xlink';

/** The address [link] was written with (`href`, or SVG's older `xlink:href`). */
function linkAddress(link) {
  return link.getAttribute('href') ?? link.getAttributeNS(XLINK_NAMESPACE, 'href');
}

export class InteractionDispatch {
  constructor(bridge) {
    this.bridge = bridge;
  }

  handleClick(e) {
    const bridge = this.bridge;

    if (bridge._selectionManager.handleClick(e)) return;

    // Nothing below may reach the app unless a person pressed a control the
    // app itself made. Everything else on the page — a message's own buttons,
    // whatever they are called, and every click a script makes — stops here
    // (renderer/controls.js).
    const control = this._controlInPath(e);
    if (control) {
      if (!isPress(e, control)) return;
      this._actionMap[controlAction(control)]?.call(this, e, control);
      return;
    }

    // Imagen loading block: click anywhere (except action buttons handled
    // above) toggles the expanded prompt overlay. Ported from Glaze
    // useMessageImageGen.js handleContentClick.
    const loadingBlock = this._findInPath(e, 'imggen-loading');
    if (loadingBlock) {
      e.stopPropagation();
      loadingBlock.classList.toggle('expanded');
      return;
    }

    // composedPath() again: a link written by the message (a markdown link, or
    // the anchor an ST-style card toggles its panels with) lives in the
    // message shadow root, where e.target is retargeted to the host and
    // e.target.closest('a') never sees it.
    const link = this._closestLinkInPath(e);
    if (link) {
      e.preventDefault();
      const href = linkAddress(link);
      if (!href) return;
      if (href.startsWith('#')) {
        this._toggleFragmentTarget(link, href.slice(1));
        return;
      }
      if (!e.isTrusted) return;
      let url = href;
      try { url = new URL(href, document.baseURI).href; } catch (_) { /* keep it raw */ }
      bridge._sendToFlutter('onLinkClick', [url]);
      return;
    }

    bridge._selectionManager.hideSelectionBar();
  }

  /** Whether a person pressed [el], a control the app drew. */
  isAppControl(e, el) {
    return isPress(e, el);
  }

  openGuided(messageId) {
    if (this._swipeState(messageId).busy) return;
    this.bridge._swipeHandler.openGuidedSwipe(messageId);
  }

  // The control the click landed on, message shadow roots included. A picture
  // that only opens the viewer gives way to a control around it: a theme may
  // put the avatar inside a button of its own.
  _controlInPath(e) {
    let picture = null;
    for (const node of e.composedPath()) {
      const action = controlAction(node);
      if (action === undefined) continue;
      if (action !== 'view-avatar' && action !== 'view-image') return node;
      picture ??= node;
    }
    return picture;
  }

  // Returns the first link along the event's composed path (pierces Shadow DOM
  // boundaries), or null. An SVG <a> counts even without an address of its own:
  // the browser may still follow it, and only the app opens links.
  _closestLinkInPath(e) {
    const path = (e.composedPath && e.composedPath()) || [];
    for (const node of path) {
      if (!node || node.nodeType !== 1) continue;
      if (node.localName !== 'a' && node.localName !== 'area') continue;
      if (linkAddress(node) !== null || !(node instanceof HTMLElement)) return node;
    }
    return e.target && e.target.closest ? e.target.closest('a[href]') : null;
  }

  // Stands in for fragment navigation inside the root the link lives in (a
  // message shadow root, normally). The browser cannot do it there — a URL
  // fragment only resolves against the document tree — so the element the link
  // points at is marked instead, and the card's own `:target` rules, re-keyed
  // on that attribute at render time (renderer/target_toggle.js), light up.
  // Document semantics are kept: at most one target per root, and an empty
  // fragment (the `href="#"` a card closes its panel with) clears it.
  _toggleFragmentTarget(link, rawId) {
    const root = link.getRootNode ? link.getRootNode() : document;
    if (!root || !root.querySelectorAll) return;
    for (const marked of root.querySelectorAll(`[${TARGET_ATTRIBUTE}]`)) {
      marked.removeAttribute(TARGET_ATTRIBUTE);
    }
    let id = rawId;
    try { id = decodeURIComponent(rawId); } catch (_) { /* keep it raw */ }
    if (!id || id === 'top') return;
    let target = null;
    try { target = root.querySelector(`#${CSS.escape(id)}`); } catch (_) { target = null; }
    if (target) target.setAttribute(TARGET_ATTRIBUTE, '');
  }

  // Returns the first element along the event's composed path (pierces
  // Shadow DOM) that carries the given CSS class, or null.
  _findInPath(e, className) {
    const path = (e.composedPath && e.composedPath()) || [];
    for (const node of path) {
      if (node && node.nodeType === 1 && node.classList && node.classList.contains(className)) {
        return node;
      }
    }
    return null;
  }

  /* Reads the variation state a switcher arrow needs off the message section.
   * Every arrow consults this before animating: the slide/fade in
   * `animateVariantSwap` is driven by Flutter pushing an `updateMessage` back,
   * so firing it for a request Dart will refuse (edge of the list, or a
   * generation in flight) leaves the bubble faded out until the fallback timer
   * expires. `busy` covers the send, generation and follow-up window, where
   * every swipe/agent-swipe handler in ChatSwipeController bails out. */
  _swipeState(messageId) {
    const section = document.querySelector(`[data-message-id="${messageId}"]`);
    const num = (value, fallback) => {
      const parsed = parseInt(value, 10);
      return Number.isNaN(parsed) ? fallback : parsed;
    };
    return {
      section,
      swipeId: section ? num(section.dataset.swipeId, 0) : 0,
      swipeTotal: section ? num(section.dataset.swipeTotal, 1) : 1,
      agentSwipeId: section ? num(section.dataset.agentSwipeId, 0) : 0,
      agentSwipeTotal: section ? num(section.dataset.agentSwipeTotal, 1) : 1,
      greetingId: section ? num(section.dataset.greetingId, 0) : 0,
      greetingTotal: section ? num(section.dataset.greetingTotal, 1) : 1,
      isLast: section ? section.dataset.isLast === 'true' : false,
      isGreeting: section
        ? section.dataset.messageIndex === '0' && !section.classList.contains('error')
        : false,
      busy: !!(this.bridge.isGenerating || this.bridge.isSendPending
        || this.bridge.isPostGenRunning || this.bridge.isGeneratingImage),
    };
  }

  // `imgIndex` is the position of the block inside its message, stamped by the
  // formatter. -1 means "not an image gen block" (markdown images) and tells
  // Flutter to fall back to the whole-message behaviour.
  _extractImgInstruction(el, path) {
    const messageId = messageInPath(path)?.dataset.messageId || '';
    let instr = '';
    try { instr = decodeURIComponent(el.dataset.instruction || ''); }
    catch (_) { instr = el.dataset.instruction || ''; }
    const raw = parseInt(el.dataset.imgIndex, 10);
    const imgIndex = Number.isInteger(raw) && raw >= 0 ? raw : -1;
    return { instr, messageId, imgIndex };
  }

  // Pages one image block through the images it carries. The swap happens
  // here — the pictures are already in the page — and Flutter is told only so
  // the choice survives a reload. Like a message swipe, the ends are hard: the
  // first image does not wrap around to the last.
  _stepImageVariant(e, el, direction) {
    const wrapper = e.composedPath().find(
      (node) => node.classList?.contains('imggen-result-wrapper'),
    );
    if (!wrapper) return;
    const variants = (wrapper.dataset.variants || '').split(';;').filter(Boolean);
    if (variants.length < 2) return;

    const current = parseInt(wrapper.dataset.variantIndex, 10);
    const from = Number.isInteger(current) ? current : 0;
    const next = from + direction;
    if (next < 0 || next >= variants.length) return;

    const img = wrapper.querySelector('img.imggen-result');
    const src = variants[next];
    if (img) {
      img.src = src;
      img.dataset.src = src;
      // A retry counter from the previous image must not carry over.
      delete img.dataset.retryAttempt;
    }
    const options = wrapper.querySelector('.imggen-options-btn');
    if (options) options.dataset.src = src;
    const count = wrapper.querySelector('.imggen-variant-count');
    if (count) count.textContent = `${next + 1}/${variants.length}`;
    wrapper.dataset.variantIndex = String(next);

    const messageId = messageInPath(e.composedPath())?.dataset.messageId || '';
    const rawIndex = parseInt(el.dataset.imgIndex, 10);
    if (!messageId || !Number.isInteger(rawIndex) || rawIndex < 0) return;
    this.bridge._sendToFlutter('onImgVariant', [JSON.stringify({
      messageId,
      imgIndex: rawIndex,
      variantIndex: next,
    })]);
  }

  // The ext-block card's counterpart of `_stepImageVariant`: the picture is
  // swapped in place and Flutter stores the choice in the block's row.
  _stepExtBlockImageVariant(el, direction) {
    const wrapper = el.closest('.ext-block-image-wrapper');
    if (!wrapper) return;
    const variants = (wrapper.dataset.variants || '').split(';;').filter(Boolean);
    if (variants.length < 2) return;

    const current = parseInt(wrapper.dataset.variantIndex, 10);
    const from = Number.isInteger(current) ? current : 0;
    const next = from + direction;
    if (next < 0 || next >= variants.length) return;

    const src = variants[next];
    const img = wrapper.querySelector('img.ext-block-image');
    if (img) {
      img.src = src;
      img.dataset.src = src;
      delete img.dataset.retryAttempt;
    }
    const download = wrapper.querySelector('.img-download-btn');
    if (download) download.dataset.src = src;
    const count = wrapper.querySelector('.ext-block-variant-count');
    if (count) count.textContent = `${next + 1}/${variants.length}`;
    wrapper.dataset.variantIndex = String(next);

    const blockId = el.closest('.ext-block-item')?.dataset.blockId || '';
    const messageId = el.closest('[data-message-id]')?.dataset.messageId || '';
    const imgIndex = parseInt(el.dataset.imgIndex, 10);
    if (!blockId || !messageId || !Number.isInteger(imgIndex) || imgIndex < 0) return;
    this.bridge._sendToFlutter('onExtBlockImgVariant', [JSON.stringify({
      blockId,
      messageId,
      imgIndex,
      variantIndex: next,
    })]);
  }

  get _actionMap() {
    const bridge = this.bridge;
    return {
      'toggle-reasoning': (e, el) => el.closest('.msg-reasoning')?.classList.toggle('collapsed'),
      'view-avatar': (e, el) => {
        const img = el.querySelector('img');
        if (img && img.src) bridge._sendToFlutter('onImageClick', [img.src]);
      },
      'view-image': (e, el) => {
        if (el.src) bridge._sendToFlutter('onImageClick', [el.src]);
      },
      'copy-error': (e, el) => {
        const section = messageInPath(e.composedPath());
        if (!section) return;
        const raw = section.dataset.rawText || '';
        try { navigator.clipboard.writeText(raw); }
        catch (_) {
          const ta = document.createElement('textarea');
          ta.value = raw;
          document.body.appendChild(ta);
          ta.select();
          document.execCommand('copy');
          ta.remove();
        }
        el.dataset.copied = '1';
        setTimeout(() => { delete el.dataset.copied; }, 1200);
      },
      'memory-click': (e, el) => bridge._sendToFlutter('onMemoryClick', [el.dataset.messageId]),
      'inject-click': (e, el) => bridge._sendToFlutter('onInjectClick', [el.dataset.messageId]),
      'output-limit-click': (e, el) => bridge._sendToFlutter('onOutputLimitClick', [el.dataset.messageId]),
      'macro-limit-click': (e, el) => bridge._sendToFlutter('onMacroLimitClick', [el.dataset.messageId]),
      'ext-blocks-run-all': (e, el) => bridge._sendToFlutter('onExtBlocksRunAll', [el.dataset.messageId]),
      'ext-block-stop': (e, el) => bridge._sendToFlutter('onExtBlockStop', [el.dataset.blockId, el.dataset.messageId]),
      // Both run controls go dead on the first tap: a run takes a while to
      // show up in the card, and a second tap would start a second paid
      // request on the same block (issue #839). The next render of the panel
      // brings fresh buttons back.
      'ext-block-regen': (e, el) => {
        if (el.disabled) return;
        el.disabled = true;
        bridge._sendToFlutter('onExtBlockRegen', [el.dataset.blockId, el.dataset.messageId]);
      },
      'ext-block-regen-image': (e, el) => {
        if (el.disabled) return;
        el.disabled = true;
        bridge._sendToFlutter('onExtBlockRegenImage', [el.dataset.blockId, el.dataset.messageId]);
      },
      'ext-block-img-variant-prev': (e, el) => this._stepExtBlockImageVariant(el, -1),
      'ext-block-img-variant-next': (e, el) => this._stepExtBlockImageVariant(el, 1),
      'ext-block-edit': (e, el) => bridge._sendToFlutter('onExtBlockEdit', [el.dataset.blockId, el.dataset.messageId]),
      'ext-block-delete': (e, el) => bridge._sendToFlutter('onExtBlockDelete', [el.dataset.blockId, el.dataset.messageId]),
      // Copies through Flutter, the same way the selection bar does: the page
      // clipboard API is not available on every WebView the chat runs in.
      'copy-code': (e, el) => {
        const code = el.closest('.code-block-wrapper')?.querySelector('pre code');
        if (!code) return;
        bridge._sendToFlutter('onSelectionAction', [JSON.stringify({ action: 'copy', text: code.textContent })]);
        clearTimeout(el._copiedTimer);
        el.dataset.copied = '1';
        el._copiedTimer = setTimeout(() => { delete el.dataset.copied; }, 1200);
      },
      'toggle-hidden': (e, el) => bridge._sendToFlutter('onToggleHidden', [el.dataset.messageId]),
      'toggle-image-hidden': (e, el) => {
        const section = el.closest('.message-section');
        bridge._sendToFlutter('onToggleImageHidden', [section ? section.dataset.messageId : '']);
      },
      'swipe-left': (e, el) => {
        const id = el.dataset.messageId;
        // First variation → hard edge, no wrap to the last one and no
        // animation. Dart answers such a request with a no-op, so animating
        // would fade the bubble out and hold it blank until the 300 ms
        // fallback timer put it back — the "stuck message" symptom.
        const { swipeId, busy } = this._swipeState(id);
        if (busy || swipeId <= 0) return;
        bridge._swipeHandler.animateVariantSwap(id, 'prev', () =>
          bridge._sendToFlutter('onSwipe', [JSON.stringify({ id, direction: 'left' })])
        );
      },
      'swipe-right': (e, el) => {
        const id = el.dataset.messageId;
        // Past the last version of the newest reply the arrow writes a new one.
        // "Swipe to Regenerate" does not matter here: that setting is about
        // the touch gesture, which is easy to make by accident.
        const { section, swipeId, swipeTotal, isLast, isGreeting, busy } = this._swipeState(id);
        if (busy) return;
        if (swipeId >= swipeTotal - 1) {
          // `_variantSwap`: the last version is still sliding in, so this tap
          // belongs to a quick run through the versions and overshot it.
          if (isLast && !isGreeting && !section._variantSwap) {
            bridge._sendToFlutter('onRegenerate', [id, 'new_variant']);
          }
          return;
        }
        bridge._swipeHandler.animateVariantSwap(id, 'next', () =>
          bridge._sendToFlutter('onSwipe', [JSON.stringify({ id, direction: 'right' })])
        );
      },
      'agent-swipe-left': (e, el) => {
        const id = el.dataset.messageId;
        const { agentSwipeId, busy } = this._swipeState(id);
        if (busy || agentSwipeId <= 0) return;
        bridge._swipeHandler.animateVariantSwap(id, 'prev', () =>
          bridge._sendToFlutter('onAgentSwipe', [JSON.stringify({ id, direction: 'left' })])
        );
      },
      'agent-swipe-right': (e, el) => {
        const id = el.dataset.messageId;
        const { agentSwipeId, agentSwipeTotal, busy } = this._swipeState(id);
        if (busy || agentSwipeId >= agentSwipeTotal - 1) return;
        bridge._swipeHandler.animateVariantSwap(id, 'next', () =>
          bridge._sendToFlutter('onAgentSwipe', [JSON.stringify({ id, direction: 'right' })])
        );
      },
      'greeting-prev': (e, el) => {
        const id = el.dataset.messageId;
        const { greetingId, busy } = this._swipeState(id);
        if (busy || greetingId <= 0) return;
        bridge._swipeHandler.animateVariantSwap(id, 'prev', () =>
          bridge._sendToFlutter('onChangeGreeting', [id, -1])
        );
      },
      'greeting-next': (e, el) => {
        const id = el.dataset.messageId;
        const { greetingId, greetingTotal, busy } = this._swipeState(id);
        if (busy || greetingId >= greetingTotal - 1) return;
        bridge._swipeHandler.animateVariantSwap(id, 'next', () =>
          bridge._sendToFlutter('onChangeGreeting', [id, 1])
        );
      },
      // The counter between the arrows: Flutter opens a sheet listing every
      // variation of that switcher so the reader can jump straight to one.
      'open-variants': (e, el) => {
        const id = el.dataset.messageId;
        if (!id || el.dataset.edge || this._swipeState(id).busy) return;
        bridge._sendToFlutter('onOpenVariants', [id, el.dataset.kind || 'swipe']);
      },
      'stop': (e, el) => bridge._sendToFlutter('onStop', []),
      'regenerate': (e, el) => {
        const id = el.dataset.messageId;
        if (this._swipeState(id).busy) return;
        bridge._sendToFlutter('onRegenerate', [id, el.dataset.mode || 'magic']);
      },
      'toggle-guided': (e, el) => {
        const id = el.dataset.messageId;
        if (this._swipeState(id).busy) return;
        bridge._swipeHandler.toggleGuidedSwipe(id);
      },
      'copy-message': (e, el) => {
        const section = el.closest('.message-section');
        if (!section) return;
        const text = bridge._extractText(section);
        bridge._sendToFlutter('onSelectionAction', [JSON.stringify({ action: 'copy', text })]);
        clearTimeout(el._copiedTimer);
        el.dataset.copied = '1';
        el._copiedTimer = setTimeout(() => { delete el.dataset.copied; }, 1200);
      },
      'edit-message': (e, el) => bridge._sendToFlutter('onEditMessage', [el.dataset.messageId]),
      'delete-message': (e, el) => bridge._sendToFlutter('onDeleteMessage', [el.dataset.messageId]),
      'edit-save': (e, el) => bridge._editController.handleSave(el),
      'edit-cancel': (e, el) => bridge._editController.handleCancel(el),
      'open-actions': (e, el) => {
        const id = el.dataset.messageId;
        const section = document.querySelector(`[data-message-id="${id}"]`);
        if (section) {
          const isUser = section.classList.contains('user');
          const isSystem = section.classList.contains('system');
          const content = bridge._extractText(section);
          bridge._sendToFlutter('onMessageContext', [JSON.stringify({ id, isUser, isSystem, content })]);
        }
      },
      'img-retry': (e, el) => {
        const { instr, messageId, imgIndex } = this._extractImgInstruction(el, e.composedPath());
        bridge._sendToFlutter('onImgRetry', [instr, messageId, imgIndex]);
      },
      'img-enable-retry': (e, el) => {
        const { instr, messageId, imgIndex } = this._extractImgInstruction(el, e.composedPath());
        bridge._sendToFlutter('onImgEnableRetry', [instr, messageId, imgIndex]);
      },
      'img-find': (e, el) => {
        const { instr, messageId, imgIndex } = this._extractImgInstruction(el, e.composedPath());
        bridge._sendToFlutter('onImgFind', [instr, messageId, imgIndex]);
      },
      'img-regen': (e, el) => {
        const { instr, messageId, imgIndex } = this._extractImgInstruction(el, e.composedPath());
        bridge._sendToFlutter('onImgRegen', [instr, messageId, imgIndex]);
      },
      'img-stop': (e, el) => bridge._sendToFlutter('onImgCancel', []),
      'img-variant-prev': (e, el) => this._stepImageVariant(e, el, -1),
      'img-variant-next': (e, el) => this._stepImageVariant(e, el, 1),
      'img-options': (e, el) => {
        const { instr, messageId, imgIndex } = this._extractImgInstruction(el, e.composedPath());
        bridge._sendToFlutter('onImgOptions', [JSON.stringify({
          src: el.dataset.src || '',
          instruction: instr,
          messageId,
          imgIndex,
        })]);
      },
      'image-click': (e, el) => {
        const src = el.dataset.src || (el.tagName === 'IMG' ? el.src : '');
        if (src) bridge._sendToFlutter('onImageClick', [src]);
      },
      'img-download': (e, el) => {
        const src = el.dataset.src || '';
        if (src) bridge._sendToFlutter('onImgDownload', [src]);
      },
    };
  }
}

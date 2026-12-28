import { applyControlLabel, relabelControls } from '../renderer/control_labels.js';
import { makeControl } from '../renderer/controls.js';
import { ICON } from '../renderer/icon_library.js';
import { refreshMessageLayout } from '../renderer/theme_layout.js';


import { WHEEL_PIXEL_SCALE } from './scroll_relay.js';

/** What each footer held before the edit buttons took its place. */
const savedFooters = new WeakMap();

function restoreFooter(footer) {
  const nodes = footer && savedFooters.get(footer);
  if (!nodes) return;
  footer.replaceChildren(...nodes);
  // The language may have changed while these were off the page.
  relabelControls(footer);
  savedFooters.delete(footer);
}

function editButton(kind, icon, messageId) {
  const button = document.createElement('div');
  button.className = `edit-btn ${kind}`;
  button.dataset.messageId = messageId;
  applyControlLabel(button, kind);
  button.innerHTML = icon;
  return makeControl(button, `edit-${kind}`);
}

export class EditController {
  constructor(sendToFlutter) {
    this._sendToFlutter = sendToFlutter;
  }

  startEdit(messageId, scrollTopFn) {
    const section = document.querySelector(`[data-message-id="${messageId}"]`);
    if (!section) return;

    // If the section is already in editing state (e.g. a rapid cancel
    // followed immediately by another startEdit, or Dart sent startEdit
    // twice), take the first editor down before putting up the next.
    if (section.classList.contains('editing')) {
      section.querySelector('.msg-body > .edit-textarea')?.remove();
      restoreFooter(section.querySelector('.msg-footer'));
      section.classList.remove('editing');
    }

    const scrollPos = scrollTopFn();
    section.classList.add('editing');
    _refreshLayout(section, true);

    // Edit the stored text, not the rendering. `rawText` holds the display
    // form — macros expanded and display regexes applied — so saving from it
    // would persist the rendered output over the source (a `markdownOnly`
    // card regex would eat its own `{TRK|…}` marker). `sourceText` is sent
    // whenever the two differ; without it they are the same string.
    const editSource = section.dataset.sourceText ?? section.dataset.rawText ?? '';
    const rawText = editSource.replace(/^<think\b[^>]*>[\s\S]*?<\/think>\s*/, '');
    const reasoning = section.dataset.reasoning || '';
    let editText = rawText;
    if (reasoning) editText = '<' + 'think>\n' + reasoning + '\n</' + 'think>\n' + rawText;

    const body = section.querySelector('.msg-body');
    if (!body) return;

    // The attachment block and the bubble meta stay in the body, hidden by the
    // `.editing` rule: `updateMessageContent` carries them across a re-render
    // only when it finds them there, and neither can be rebuilt from the
    // section dataset — clearing them here lost the images until the chat was
    // re-rendered from Flutter.
    for (const child of [...body.children]) {
      if (!child.matches('.msg-image-attachment, .bubble-meta')) child.remove();
    }
    const textarea = document.createElement('textarea');
    textarea.className = 'edit-textarea';
    textarea.rows = 1;
    textarea.value = editText;
    textarea.dataset.originalText = editText;
    body.insertBefore(textarea, body.firstChild);

    textarea.addEventListener('wheel', (e) => {
      const delta = this._scaledWheelDelta(e, textarea);
      const maxScrollTop = textarea.scrollHeight - textarea.clientHeight;
      const canScrollSelf = maxScrollTop > 1 && (
        (delta < 0 && textarea.scrollTop > 0) ||
        (delta > 0 && textarea.scrollTop < maxScrollTop - 1)
      );

      if (!canScrollSelf) {
        // Let the event bubble to #chat-container. The container's own wheel
        // handler applies the same WebView scale factor and scrolls the chat.
        return;
      }

      e.preventDefault();
      e.stopPropagation();
      textarea.scrollTop += delta;
    }, { passive: false });

    const stopEditEventPropagation = (e) => e.stopPropagation();
    textarea.addEventListener('pointerdown', stopEditEventPropagation);
    textarea.addEventListener('mousedown', stopEditEventPropagation);
    textarea.addEventListener('click', stopEditEventPropagation);
    textarea.addEventListener('dblclick', stopEditEventPropagation);
    textarea.addEventListener('focus', () => {
      this._sendToFlutter('onEditFocusChange', [messageId, true]);
    });
    textarea.addEventListener('blur', () => {
      this._sendToFlutter('onEditFocusChange', [messageId, false]);
    });

    // Modern Chromium (123+) sizes textareas to content via `field-sizing: content`.
    // Old WebViews don't — fall back to JS-driven auto-grow on input.
    const supportsFieldSizing = typeof CSS !== 'undefined'
      && CSS.supports && CSS.supports('field-sizing', 'content');
    if (!supportsFieldSizing) {
      const autoGrow = () => {
        textarea.style.height = 'auto';
        textarea.style.height = textarea.scrollHeight + 'px';
      };
      textarea.addEventListener('input', autoGrow);
      autoGrow();
    }

    textarea.focus();

    const footer = section.querySelector('.msg-footer');
    if (footer) {
      // The buttons themselves are kept, not their HTML: only the elements the
      // renderer made are the app's controls (renderer/controls.js).
      savedFooters.set(footer, [...footer.childNodes]);
      footer.replaceChildren();

      const metaCol = document.createElement('div');
      metaCol.className = 'msg-meta';
      footer.appendChild(metaCol);

      const center = document.createElement('div');
      center.className = 'msg-center-controls';
      footer.appendChild(center);

      const editBox = document.createElement('div');
      editBox.className = 'edit-buttons';
      editBox.append(
        editButton('cancel', ICON.cancel, messageId),
        editButton('save', ICON.save, messageId),
      );
      footer.appendChild(editBox);
    }

    scrollTopFn(scrollPos);
  }

  stopEdit(messageId) {
    const section = document.querySelector(`[data-message-id="${messageId}"]`);
    if (!section) return;
    section.classList.remove('editing');
    _refreshLayout(section, false);

    // Re-render the body from the authoritative rawText / reasoning stored on
    // the section dataset.
    // This works for both Cancel (rawText unchanged) and Save (Dart updates
    // rawText via updateMessage before calling stopEdit).
    const body = section.querySelector('.msg-body');
    if (body) {
      if (window.bridge?.renderer) {
        const renderer = window.bridge.renderer;
        const isUser = section.classList.contains('user');
        renderer.updateMessageContent(
          section,
          section.dataset.rawText || '',
          section.dataset.reasoning || null,
          isUser, false, false,
        );
        // While the bubble was in edit mode it held a textarea instead of a
        // content host, so a search pass that ran in the meantime skipped it
        // and numbered the matches without it. Re-run the pass now that the
        // saved text is back in the DOM, or the counter and the active-match
        // highlight stay out of step with what is on screen.
        if (renderer.searchQuery) {
          renderer.setSearch(renderer.searchQuery, renderer.activeSearchIndex, false);
        }
      }
    }

    restoreFooter(section.querySelector('.msg-footer'));
  }

  handleSave(el) {
    const section = el.closest('.message-section');
    const ta = section ? section.querySelector('.edit-textarea') : null;
    this._sendToFlutter('onEditSave', [el.dataset.messageId, ta ? ta.value : '']);
  }

  handleCancel(el) {
    this._sendToFlutter('onEditCancel', [el.dataset.messageId]);
  }

  isEditing(section) {
    return section && section.classList.contains('editing');
  }

  _scaledWheelDelta(e, textarea) {
    if (e.deltaMode === 0) return e.deltaY * WHEEL_PIXEL_SCALE;
    if (e.deltaMode === 1) return e.deltaY * 16;
    return e.deltaY * textarea.clientHeight;
  }
}

/// A theme's layout can show its own Save/Cancel row instead of the footer.
function _refreshLayout(section, editing) {
  try {
    refreshMessageLayout(section, { isEditing: editing });
  } catch (_) { /* no layout, nothing to refresh */ }
}

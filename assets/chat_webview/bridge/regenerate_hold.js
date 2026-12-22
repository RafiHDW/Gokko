/* Holding Regenerate opens "Regenerate with instructions".
 *
 * Listens on the document rather than on the button: a footer is redrawn from
 * its HTML when an edit closes, which drops listeners bound to what is in it.
 * The same box is in the message menu, so nobody depends on finding this. */

const HOLD_MS = 450;
const MOVE_SLOP = 10;

export function setupRegenerateHold(dispatch) {
  let timer = null;
  let startX = 0;
  let startY = 0;
  // The press that opened the box still ends in a click on the button.
  let swallowClick = false;
  let heldId = null;

  const button = (e) => {
    const el = e.target.closest?.('[data-action="regenerate"]');
    return el && dispatch.isAppControl(e, el) ? el : null;
  };
  const cancel = () => {
    clearTimeout(timer);
    timer = null;
  };

  document.addEventListener('pointerdown', (e) => {
    swallowClick = false;
    heldId = null;
    cancel();
    if (e.button !== 0 || !e.isPrimary) return;
    const el = button(e);
    if (!el) return;
    startX = e.clientX;
    startY = e.clientY;
    timer = setTimeout(() => {
      timer = null;
      swallowClick = true;
      heldId = el.dataset.messageId;
      dispatch.openGuided(heldId);
    }, HOLD_MS);
  }, true);
  document.addEventListener('pointermove', (e) => {
    if (timer && Math.hypot(e.clientX - startX, e.clientY - startY) > MOVE_SLOP) cancel();
  }, true);
  document.addEventListener('pointerup', cancel, true);
  document.addEventListener('pointercancel', cancel, true);
  // Lifting the finger is what lets Android raise the keyboard, and the press
  // itself puts the focus on the button: hand it to the box again.
  const release = () => {
    if (!heldId) return;
    const id = heldId;
    heldId = null;
    dispatch.openGuided(id);
  };
  document.addEventListener('touchend', release, true);
  document.addEventListener('mouseup', release, true);
  document.addEventListener('mousedown', (e) => {
    if (swallowClick) e.preventDefault();
  }, true);

  document.addEventListener('click', (e) => {
    if (!swallowClick) return;
    swallowClick = false;
    if (!e.target.closest?.('[data-action="regenerate"]')) return;
    e.preventDefault();
    e.stopImmediatePropagation();
  }, true);

  // A right click, Shift+F10, or the long press Android reports by itself.
  document.addEventListener('contextmenu', (e) => {
    const el = button(e);
    if (!el) return;
    e.preventDefault();
    e.stopImmediatePropagation();
    if (swallowClick) return;
    // Android reports its long press while the finger is still down.
    if (timer) {
      swallowClick = true;
      heldId = el.dataset.messageId;
    }
    cancel();
    dispatch.openGuided(el.dataset.messageId);
  }, true);
}

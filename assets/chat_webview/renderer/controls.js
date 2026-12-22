/* The app's own controls inside the page, and nobody else's.
 *
 * Message text is written by a card or by the model. It may carry any class or
 * `data-action` it likes, so neither says whose a button is. What does is this
 * list: an element is a control because the app's code made it one, here, and
 * the click dispatcher ignores every other element (see
 * bridge/interaction_dispatch.js). A new button that must reach the app
 * therefore has to be registered; forgetting it leaves the button dead rather
 * than open to everyone.
 *
 * Controls the formatter writes into a message travel as HTML, where an element
 * has no identity. They carry an attribute whose name is drawn at random for
 * each page load, and `claimControls` trades it for a registration before the
 * markup enters the page. */

const call = Function.prototype.call;
const uncurry = (fn) => call.bind(fn);
const getControl = uncurry(WeakMap.prototype.get);
const setControl = uncurry(WeakMap.prototype.set);
const controls = new WeakMap();

const MARK = `data-c${Array.from(
  crypto.getRandomValues(new Uint8Array(16)),
  (byte) => byte.toString(16).padStart(2, '0'),
).join('')}`;

/** Makes [el] a control running [action]; returns it. */
export function makeControl(el, action) {
  el.dataset.action = action;
  setControl(controls, el, action);
  return el;
}

/** The action [el] was registered with, or undefined for anything else. */
export function controlAction(el) {
  return el ? getControl(controls, el) : undefined;
}

/** Marks every `data-action` of [fragment], which must be the app's markup. */
export function markControls(fragment) {
  for (const el of fragment.querySelectorAll('[data-action]')) el.setAttribute(MARK, '');
  return fragment;
}

/** Registers the marked elements in [root], [root] included; returns it. */
export function claimControls(root) {
  const marked = root.nodeType === 1 && root.hasAttribute(MARK) ? [root] : [];
  if (root.querySelectorAll) marked.push(...root.querySelectorAll(`[${MARK}]`));
  for (const el of marked) {
    el.removeAttribute(MARK);
    makeControl(el, el.dataset.action);
  }
  return root;
}

/** The attributes of a control written as HTML by the app's own code. */
export function controlAttributes(action) {
  return `data-action="${action}" ${MARK}`;
}

/** The message [path] (a click's composed path) goes through, or null. */
export function messageInPath(path) {
  // The outermost one: a card can write the class inside its own content.
  for (let i = path.length - 1; i >= 0; i--) {
    if (path[i].classList?.contains('message-section')) return path[i];
  }
  return null;
}

/* A press on a <label> is passed on by the browser to the control it belongs
 * to, as a second click that looks just as real. A message can write the label
 * but not the press on the button, so the passed-on click does not count. It
 * follows the first one before any other task runs. */
const passedOn = new Set();

document.addEventListener('click', (e) => {
  if (!e.isTrusted) return;
  const path = e.composedPath();
  for (const node of path) {
    const target = node.localName === 'label' ? node.control : null;
    if (!target || path.includes(target)) continue;
    passedOn.add(target);
    setTimeout(() => passedOn.delete(target), 0);
  }
}, true);

/** Whether [e] is a person pressing [el], and [el] is the app's control. */
export function isPress(e, el) {
  return e.isTrusted && !passedOn.has(el) && controlAction(el) !== undefined;
}

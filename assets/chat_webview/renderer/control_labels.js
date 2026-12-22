/* Words on the message controls.
 *
 * The page has no translations of its own, so Flutter sends these with the
 * message settings (Bridge.setMessageSettings). The English defaults keep a
 * footer drawn before that push, and the theme preview, readable.
 *
 * An element remembers which label it carries in `data-label` (and
 * `data-label-text` when the word is also printed inside it), so a language
 * change can rewrite the controls already on screen. */

const labels = {
  previousVersion: 'Previous version',
  nextVersion: 'Next version',
  newVersion: 'Write a new version',
  versionCount: 'Version {index} of {total}',
  previousGreeting: 'Previous greeting',
  nextGreeting: 'Next greeting',
  greetingCount: 'Greeting {index} of {total}',
  previousPass: 'Previous pass',
  nextPass: 'Next pass',
  passCount: 'Pass {index} of {total}',
  regenerate: 'Regenerate',
  // On the labelled button: the word printed on it, and its full name.
  regenerateShort: 'Regenerate',
  regenerateReply: 'Regenerate: write a new version',
  edit: 'Edit',
  copy: 'Copy',
  delete: 'Delete',
  more: 'More actions',
  guidedTitle: 'Regenerate with instructions',
  guidedPlaceholder: 'What should the new version do?',
  guidedConfirm: 'Regenerate',
  guidedCancel: 'Cancel',
  guidanceVersion: 'Instructions for this version',
};

export function controlLabel(key, values = {}) {
  return (labels[key] ?? '').replace(/\{(\w+)\}/g, (match, name) =>
    (name in values ? String(values[name]) : match));
}

/** Names [el] for screen readers and hover, and keeps it renameable. */
export function applyControlLabel(el, key, values) {
  const text = controlLabel(key, values);
  el.dataset.label = key;
  if (values) el.dataset.labelValues = JSON.stringify(values);
  if (el.getAttribute('aria-label') !== text) el.setAttribute('aria-label', text);
  if (el.title !== text) el.title = text;
}

/** Takes the app's words; returns whether any of them changed. */
export function setControlLabels(next) {
  if (!next || typeof next !== 'object') return false;
  let changed = false;
  for (const key of Object.keys(labels)) {
    const value = next[key];
    if (typeof value !== 'string' || !value || value === labels[key]) continue;
    labels[key] = value;
    changed = true;
  }
  return changed;
}

/** Rewrites every named control inside [root]. */
export function relabelControls(root) {
  for (const el of root.querySelectorAll('[data-label]')) {
    let values;
    try { values = el.dataset.labelValues ? JSON.parse(el.dataset.labelValues) : undefined; }
    catch (_) { values = undefined; }
    applyControlLabel(el, el.dataset.label, values);
  }
  for (const el of root.querySelectorAll('[data-label-text]')) {
    el.textContent = controlLabel(el.dataset.labelText);
  }
}

/* The app's own words inside the page: on the message controls, and in what
 * the app draws around and into a message.
 *
 * The page has no translations of its own, so Flutter sends these with the
 * message settings (Bridge.setMessageSettings). The English defaults keep a
 * footer drawn before that push, and the theme preview, readable.
 *
 * An element remembers which label it carries in `data-label` (and
 * `data-label-text` when the word is also printed inside it), so a language
 * change can rewrite the controls already on screen. That holds outside the
 * message bodies only: a card may use `data-label` for itself, so the words
 * the formatter writes into a body carry no mark, and a language change draws
 * the bodies again. */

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
  guidanceReply: 'Guided Generation',
  nameUser: 'You',
  nameCharacter: 'Character',
  nameSystem: 'System',
  reasoning: 'Reasoning',
  generating: 'Generating...',
  continuing: 'Continuing…',
  outputLimit: 'Max output tokens reached',
  macroLimit: 'Macro limit reached',
  error: 'Error',
  cancel: 'Cancel',
  save: 'Save',
  contextLimit: 'Context limit',
  today: 'Today',
  yesterday: 'Yesterday',
  createdOn: 'Created on {time}, {date}',
  branchedOn: 'Branched on {time}, {date}',
  memoryCovered: 'MEM',
  memoryPending: 'PENDING',
  memoryDraft: 'DRAFT',
  memoryStale: 'STALE',
  memoryRebuild: 'REBUILD',
  copyCode: 'Copy code',
  options: 'Options',
  attachment: 'Attached image',
  imageSent: 'Sent to the model',
  imageHidden: 'Hidden from the model',
  imageGenerating: 'Generating image…',
  imageQueued: 'Image queued…',
  imageStop: 'Stop image generation',
  imagePrevious: 'Previous image',
  imageNext: 'Next image',
  imageDisabled: 'Image generation disabled',
  imageEnable: 'Enable and generate',
  imageUnknownError: 'Unknown error',
};

export function controlLabel(key, values = {}) {
  return (labels[key] ?? '').replace(/\{(\w+)\}/g, (match, name) =>
    (name in values ? String(values[name]) : match));
}

/** The label for the markup the formatter builds, in text or an attribute. */
export function controlLabelHtml(key) {
  return controlLabel(key).replace(/[&<>"']/g, (c) => `&#${c.charCodeAt(0)};`);
}

/** Prints the label inside [el], and keeps it renameable. */
export function applyLabelText(el, key) {
  el.dataset.labelText = key;
  el.textContent = controlLabel(key);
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
  for (const el of root.querySelectorAll('[data-label-alt]')) {
    el.alt = controlLabel(el.dataset.labelAlt);
  }
}

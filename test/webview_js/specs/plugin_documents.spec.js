// The harness makes plugin frames' documents the way the app does
// (lib/features/plugins/runtime/plugin_frame_documents.dart). The corpus file
// holds the exact documents both must produce; the Dart side checks it in
// test/plugins/plugin_frames_test.dart. After a deliberate change:
// UPDATE_PLUGIN_DOCUMENTS=1 npx playwright test plugin_documents
import fs from 'node:fs';
import { fileURLToPath } from 'node:url';
import { test, expect } from '@playwright/test';

const FILE = fileURLToPath(new URL('../corpus/plugin_documents.json', import.meta.url));

test('documents and policies match the shared corpus', async ({ page }) => {
  const corpus = JSON.parse(fs.readFileSync(FILE, 'utf8'));
  await page.goto('/test/webview_js/harness/plugins.html');
  const built = await page.evaluate(({ payload, given, cases }) => cases.map((c) => ({
    policy: window.pluginApp.policyFor(c.plugin),
    ...window.pluginApp.documentFor(payload, c.plugin, c.kind, given, c.ask || {}),
  })), corpus);
  if (process.env.UPDATE_PLUGIN_DOCUMENTS) {
    corpus.cases.forEach((c, i) => { c.expect = built[i]; });
    fs.writeFileSync(FILE, JSON.stringify(corpus, null, 2) + '\n');
  }
  corpus.cases.forEach((c, i) => expect(built[i], c.name).toEqual(c.expect));
});

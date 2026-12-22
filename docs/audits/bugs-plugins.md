# Bug audit: plugins, chat WebView, security boundaries, updater

Date: 2026-12-22. Base: `da248fb0`. Read-only: no app code or tests were changed.

**How to read "Confirmed".** *By test* means a temporary Playwright spec (the
`test/webview_js` harness, headless Chromium) or a temporary Dart test showed
the behaviour; the tests were removed afterwards. *By reading* means the code
path allows no other outcome, but nothing was run. *Suspected* means the code
allows it and nobody has seen it happen. Nothing here was run in the real app
or on a phone.

**Private items.** This repository is public. Findings marked **P** are
security weaknesses, so only a one-line placeholder is given.
The details were handed to the maintainer privately.

Paths under `assets/chat_webview/` are shortened to `webview/`.

## Summary

| # | Finding | Size | Status |
|---|---------|------|--------|
| P1 | Private security item (chat view) | S | Fixed |
| P2 | Private security item (chat view) | S | Fixed |
| P3 | Private security item (themes) | S/M | Fixed |
| P4 | Private security item (chat view) | M | Fixed |
| P5 | Private security item (chat view) | S | Fixed |
| P6 | Private security item (plugins) | S | Fixed |
| P7 | Private security item (chat view) | M | Fixed |
| 1 | Reading old messages during a reply mounts the whole chat | S | Fixed |
| 2 | A message update closes sections the reader opened | S/M | Fixed |
| 3 | Two chat changes at once: one never reaches the screen | M | Fixed |
| 4 | API keys and account tokens are stored in plain text | L | Fixed on Windows and Android |
| 5 | Android backup may include those keys | S | Fixed |
| 6 | A plugin restart race can disconnect every plugin | S | Fixed |
| 7 | One plugin's setting change restarts all plugins | M | Fixed |
| 8 | A new plugin panel starts with old data | S | Fixed |
| 9 | Date separators land in the wrong place | S | Fixed |
| 10 | "Check for updates" cannot work on Gokko Dev | S | Fixed |
| 11 | The Windows in-app update is never offered | S | Fixed, needs one try by hand |
| 12 | A failed update download can end with no message | S | Fixed |
| 13 | Plugin images do not refresh after being saved again | S | Fixed |
| 14 | Reasoning edited by a plugin comes back after a swipe | S | Fixed |
| 15 | Plugins ask for an image permission that never works | S | Fixed |
| 16 | A stuck plugin can hold up sending | M | Fixed |
| 17 | An interrupted plugin update can lose the plugin | S | Fixed |
| 18 | Plugins with much stored data slow the chat | M | Fixed |
| 19 | The chat page is inspectable in release builds | S | Fixed |
| 20 | ExtBlocks leftovers and `bridge.legacy.js` still ship | M | Fixed |
| 21 | Docs describe code that is gone | S | Fixed |

## Findings

### P1–P7. Private security items

- **P1.** Private security item in the chat view area. Fixed.
- **P2.** Private security item in the chat view area. Fixed.
- **P3.** Private security item in the themes area. Fixed.
- **P4.** Private security item in the chat view area. Fixed.
- **P5.** Private security item in the chat view area. Fixed.
- **P6.** Private security item in the plugins area. Fixed.
- **P7.** Private security item in the chat view area. Fixed.

### 1. Reading old messages during a reply mounts the whole chat

- **User sees:** a stall when a reply starts or ends while they are scrolled up
  in a long chat. Phones and heavy cards should feel it most.
- **Trigger:** open a chat with hundreds of loaded messages, scroll up, let a
  reply arrive.
- **Cause:** `webview/useVirtualScroll.js:838`. When the list is not following
  the bottom, an append still moves the end of the rendered window to the end
  of the list, so every row between the reader and the bottom is mounted.
- **Fix:** when not following, leave the window alone and update only the
  spacers.
- **Size:** S.
- **Status:** fixed. Rows added below the reader stay unmounted until they come near the
  screen (`append_while_reading.spec.js`).

### 2. A message update closes sections the reader opened

- **User sees:** a section opened inside a card snaps shut, although the text
  did not change.
- **Trigger:** open a `<details>` section in a message, then let a badge on that
  message change (memory status, generation time, token count, game clock).
- **Cause:** `webview/bridge/chat_bridge_controller.js:1131` and `:1176` rewrite
  the body on every update; `webview/renderer/message_renderer.js:957` has no
  check for unchanged content. `lib/features/chat/widgets/chat_message_sync.dart`
  sends a full update for badge-only changes.
- **Fix:** skip the body rewrite when text, reasoning, typing state and render
  settings are unchanged; update only the badges.
- **Size:** S/M.
- **Status:** fixed. A body, reasoning panel or error is written again only when it would
  come out different (`settled_body_is_kept.spec.js`).

### 3. Two chat changes at once: one never reaches the screen

- **User sees:** a new message is missing, or an edit still shows the old text,
  until the chat is reopened.
- **Trigger:** two changes land in the same rebuild: older messages load while a
  message is added, or a message is edited while another is added (a plugin can
  do this).
- **Cause:** `lib/features/chat/widgets/chat_message_sync.dart:80-100`. When the
  list grew, the code handles either the prepend or the append and returns. It
  never handles both, and never compares the messages that were already there.
  The next comparison starts from the new list, so nothing repairs it.
- **Fix:** handle prefix, suffix and changed messages in one pass; fall back to a
  full reset when the old ids are not one unbroken run in the new list.
- **Size:** M.
- **Status:** fixed. One pass handles older messages, removals, new messages and edits
  (`chat_message_sync_combined_test.dart`). An edit with a delete was lost the same
  way, and a change to the reasoning alone was never sent; both are fixed too.

### 4. API keys and account tokens are stored in plain text

- **User risks:** anyone who can read the app's data folder, or a copy of it, can
  read every API key and stay signed in to the linked cloud and catalog accounts.
- **Trigger:** save an API key, connect cloud sync, or sign in to a catalog.
- **Cause:** the `apiKey` and `embeddingApiKey` columns in
  `lib/core/db/tables/studio_and_presets.dart:107` and `:156`, written by
  `lib/core/db/repositories/api_config_repo.dart:132`. Tokens are plain
  preferences: `gz_sync_tokens`
  (`lib/features/cloud_sync/services/dropbox/dropbox_auth.dart:151`,
  `gdrive/gdrive_auth.dart:139`), and the catalog tokens in
  `lib/features/catalog/chub_account_provider.dart:31`,
  `services/datacat_provider.dart:28`, `services/janny_provider.dart:10` and
  `services/saucepan_extractor.dart:29`. This breaks the project's own rule in
  `CLAUDE.md`. There is no secure-storage dependency.
- **Fix:** keep secrets in the platform's secure store under a reference id, move
  existing values on first start, then blank the old ones. Backup and sync must
  keep honouring their "include API keys" choices.
- **Size:** L.
- **Status:** fixed on Windows and Android: keys and logins are sealed with a key
  the system guards (`lib/core/services/credentials/secret_box.dart`). iOS, macOS
  and Linux still store them as before.

### 5. Android backup may include those keys

- **User risks:** the database and preferences, keys included, can be copied to
  the device's backup account.
- **Trigger:** system backup switched on, on an Android device.
- **Cause:** `android/app/src/main/AndroidManifest.xml:22` sets neither
  `allowBackup` nor extraction rules, and Android's default is to back up.
- **Fix:** set `allowBackup="false"`, or exclude the database and preferences for
  both cloud backup and device transfer.
- **Size:** S.
- **Status:** fixed: nothing goes to Android's cloud backup. A direct transfer to
  a new phone still copies the app. Not tried on a device.

### 6. A plugin restart race can disconnect every plugin

- **User sees:** plugin panels stop reacting or disappear until the chat is
  reopened.
- **Trigger:** two plugin restarts overlap, for example quick setting changes or
  a chat view rebuild during plugin start-up.
- **Cause:** `lib/features/plugins/runtime/plugin_chat_host.dart:284` disposes an
  outdated runtime after a newer one may already be attached.
  `plugin_chat_runtime.dart:197-212` then clears the shared callbacks and tears
  down the page without checking that it still owns them. The ownership check at
  `:200` and `:208` uses `identical` on method tear-offs, which is never true, so
  the request handler is also not released after a normal dispose.
- **Fix:** give each runtime an owner token; clear callbacks and tear down only
  while it is still the owner. Compare tear-offs with `==`.
- **Size:** S.
- **Status:** fixed. A runtime names itself in the page it sets up, and only that one can clear it; callbacks are let go only while they are still its own. A runtime that was outdated before it started touches nothing.

### 7. One plugin's setting change restarts all plugins

- **User sees:** changing one plugin's setting, permission or allowed host resets
  what every other plugin was showing or doing.
- **Trigger:** change any plugin setting while a chat is open underneath.
- **Cause:** `lib/features/plugins/runtime/plugin_chat_host.dart:442-467`. One key
  covers every plugin's config and access, and any difference restarts the whole
  runtime.
- **Fix:** compare per plugin and rebuild only that plugin's frames; push a config
  change as an event when the frame is already running.
- **Size:** M.
- **Status:** fixed. Plugins are compared one by one, and only the frames of a changed one are made again. A permission or address taken away is out of reach at once. Settings are not sent to a running frame: they would have to pass through the chat page, which never sees them.

### 8. A new plugin panel starts with old data

- **User sees:** a plugin panel under a message shows values from the previous
  chat, or from before the latest change.
- **Trigger:** switch chats, or let a plugin write to its storage, then scroll a
  message with a plugin panel into view.
- **Cause:** `webview/plugins/plugin_host.js:1037` sends new variables only to
  frames that already exist. `bootFor` (`:113-121`) fills new frames from the copy
  taken at setup.
- **Fix:** update the stored copy in `pushVars` and after each storage write.
- **Size:** S.
- **Status:** fixed. Variables were already kept in step; the copy new frames start with now follows storage writes as well.

### 9. Date separators land in the wrong place

- **User sees:** a date line in the middle of a day's messages, and none where the
  day really changes.
- **Trigger:** scroll up so that older messages load across a date change.
- **Cause:** `webview/bridge/chat_bridge_controller.js:1042-1057` renders the page
  last to first, while `webview/renderer/message_renderer.js:106-111` tracks the
  last date going forward. A separator that already exists is updated where it is
  instead of being moved.
- **Fix:** render the page in reading order, insert it as one block, then drop the
  old separator at the join when both sides share a date.
- **Size:** S.
- **Status:** fixed (`date_separators.spec.js`).

### 10. "Check for updates" cannot work on Gokko Dev

- **User sees:** the manual check fails; the start-up check stays silent.
- **Trigger:** check for updates in any build that is not the stable channel.
- **Cause:** `lib/core/services/update_check_service.dart:150` asks for runs of
  `build-branch.yml`, which is now `build-branch.yml.disabled`. The rolling
  `nightly-build` release is not produced either.
- **Fix:** hide the check on dev builds, or point it at something that is built.
- **Size:** S.
- **Status:** fixed. Dev builds have no published updates while `build-branch.yml` is switched off, so they no longer check or show the update section (`hasUpdateFeed`).

### 11. The Windows in-app update is never offered

- **User sees:** only a link to the release page, although the release notes say
  the installer "updates itself from inside the app".
- **Trigger:** a stable Windows build with a newer release available.
- **Cause:** `lib/core/services/update_check_service.dart:244` builds the update
  info without an installer. `InstallerAsset.fromRelease` exists but only tests
  call it. The promise is in `.github/workflows/build-release.yml:752`.
- **Fix:** confirm that the setup installs Gokko correctly, then pass the asset; or
  change the notes until then.
- **Size:** S, plus one manual install test.
- **Status:** fixed. A stable release now carries its setup file into the update sheet. Tested against made-up releases only: there is no published release yet, so one real install and update has to be tried by hand before the first one goes out.

### 12. A failed update download can end with no message

- **User sees:** the button returns to "Install" and nothing explains why.
- **Trigger:** a full disk or a locked file during the download.
- **Cause:** `lib/core/services/installer_update/installer_updater.dart:125` turns
  only network errors into messages. A file error reaches the general catch in
  `lib/features/menu/update_dialog.dart:114`, which only resets the button. The
  partial file may stay behind.
- **Fix:** show a message for file errors too, and delete the partial file.
- **Size:** S.
- **Status:** fixed. Every failed download or start of the setup ends with a message, and the partial file is deleted.

### 13. Plugin images do not refresh after being saved again

- **User sees:** a plugin keeps showing the old picture, or an empty spot for a
  picture that was created later.
- **Trigger:** a plugin shows a stored file, then saves a new file under that name.
- **Cause:** `webview/plugins/plugin_sdk.js:470-483` remembers each lookup for the
  life of the frame, including lookups that found nothing.
- **Fix:** forget the entry on save and delete, and do not remember misses.
- **Size:** S.
- **Status:** fixed. Saving, deleting or picking a file has every frame of the plugin look it up again, a chat switch does so for chat files, and a lookup that found nothing is forgotten after a second.

### 14. Reasoning edited by a plugin comes back after a swipe

- **User sees:** reasoning that a plugin changed or removed returns after swiping
  away and back.
- **Trigger:** a plugin edits a message's reasoning, then the user changes variants.
- **Cause:** `_edit` in `lib/features/plugins/runtime/api/messages_api.dart:158-187`
  updates the message but not the stored data of its current variant, which
  `lib/features/chat/chat_message_service.dart:482` and `:519` restore on a swipe.
- **Fix:** write the reasoning to the current variant as well, as editing a variant
  already does.
- **Size:** S.
- **Status:** fixed. An edit goes to the variant shown now as well, text and reasoning.

### 15. Plugins ask for an image permission that never works

- **User sees:** a switch for "Image generation"; turning it on leads to an error.
- **Trigger:** install a plugin that asks for the `images` permission and use it.
- **Cause:** `lib/features/plugins/runtime/api/generation_api.dart:201` always
  throws, while `lib/features/plugins/models/plugin_manifest.dart:47` still offers
  the permission.
- **Fix:** label it "Not supported in Gokko", as text-to-speech already is, and do
  not ask for it.
- **Size:** S.
- **Status:** fixed. The permission is shown as not supported, without a switch or a question, and the install sheet names it.

### 16. A stuck plugin can hold up sending

- **User sees:** a sent message sits there for up to 30 seconds, and generation
  can wait up to two minutes.
- **Trigger:** a plugin's send or generation hook never answers, or its frame is
  removed while it is answering.
- **Cause:** the limits in `webview/plugins/plugin_host.js:29` and `:1075` and
  `lib/features/plugins/runtime/plugin_chat_runtime.dart:324`. `removeFrame`
  (`plugin_host.js:388`) does not settle answers still expected from that frame.
- **Fix:** settle pending answers when a frame goes away; after a few seconds, name
  the plugin on screen and offer to skip it.
- **Size:** M.
- **Status:** confirmed by test and fixed. A frame that went away left the hook waiting for the full limit; it is settled at once now. A plugin may hold up a message for six seconds and all of them for ten; then it goes without the slow one, and the user is told once. `generation:prepare` keeps its two minutes, since plugins may ask a model there.

### 17. An interrupted plugin update can lose the plugin

- **User sees:** a plugin is gone or broken after the app closed during an update,
  or the plugin list is empty after a damaged registry file.
- **Trigger:** the app is killed, or a file is locked, between two file steps.
- **Cause:** `lib/features/plugins/services/plugin_store.dart:419-420` deletes the
  installed folder before moving the new one in. `_readRecords` (`:72-85`) treats
  an unreadable registry as empty, so the next write replaces it.
- **Fix:** rename the old folder aside, move the new one in, then delete the old
  one; recover leftovers at start. Keep a copy of an unreadable registry.
- **Size:** S.
- **Status:** confirmed by a test and fixed. An interrupted update goes back to the old version the next time plugins are read, and a damaged or missing registry is read from its copy.

### 18. Plugins with much stored data slow the chat

- **User sees:** slower scrolling past plugin panels and slower saves.
- **Trigger:** a plugin with a large storage and a panel under every message.
- **Cause:** every new frame carries the plugin's full storage and variables
  (`webview/plugins/plugin_host.js:113-121`), and panels are rebuilt as messages
  scroll back in (`:844-871`). Every single storage write rewrites and flushes the
  whole file (`lib/features/plugins/runtime/plugin_file_store.dart:51-65`).
- **Fix:** send storage once per plugin or on request; combine writes that arrive
  close together, and flush when the chat closes.
- **Size:** M.
- **Status:** fixed. Writes that come close together are one write, and saved values are encoded once per change instead of once per frame. Each frame still gets the plugin's storage, because `localStorage` has to answer at once.

### 19. The chat page is inspectable in release builds

- **User risks:** little. Someone with the unlocked device and developer tools can
  look inside the chat page.
- **Trigger:** attach a browser debugger to a release build.
- **Cause:** `lib/features/chat/bridge/chat_webview_settings.dart:90` defaults
  `isInspectable` to true, and none of the three callers passes a value.
- **Fix:** default to debug builds or developer mode only.
- **Size:** S.
- **Status:** fixed. Only debug builds are inspectable. Not tried on a device.

### 20. ExtBlocks leftovers and `bridge.legacy.js` still ship

- **User sees:** nothing. Every build carries about 125 KB of unused scripts.
- **Is `webview/bridge.legacy.js` still needed? No.** No page or module loads it.
  Only comments, `docs/ARCHITECTURE.md` and `test/webview_assets_test.dart:914-923`
  mention it. It ships because `pubspec.yaml:74` bundles the whole folder.
- **Also unused in `webview/`:** `headless.html`, `extblocks_compat.js`,
  `plugins/compat/extblocks_page.js`, `virtual_list.js`, and the marker files
  `bridge.js`, `renderer.js` and `formatter.js`.
- **Still loaded, but with nothing answering in Dart:** `glaze_sdk.js`,
  `bridge/panel_host.js`, and the ExtBlocks parts of
  `bridge/chat_bridge_controller.js` and `bridge/interaction_dispatch.js`.
- **Leftover Dart:** `requestFromJs` and `blockStatusByMessageId`
  (`lib/features/chat/bridge/chat_bridge_controller.dart:76` and `:203`).
- **Keep:** `lib/features/cloud_sync/adapters/ext_blocks_sync_stores.dart`. Its
  name is stale, but cloud sync uses all eight stores in it. Rename it.
- **Fix:** delete the unused files first, together with the tests that only read
  them; remove the still-loaded parts in a second change.
- **Size:** M.
- **Status:** fixed. No bundled theme, plugin or Tavo layer used the leftovers. A test now fails when a shipped page file is loaded by nothing, or the page calls something the app has no handler for.

### 21. Docs describe code that is gone

- **User sees:** nothing; contributors and agents are misled.
- **Cause:** `docs/ARCHITECTURE.md` § 9 and INV-EG/INV-JS in `docs/INVARIANTS.md`
  describe the removed ExtBlocks engine. `docs/WINDOWS_INSTALLER.md` still talks
  about `GlazeSetup.exe` and the `nightly` branch. `docs/WORKFLOW.md` describes
  release workflows that are switched off.
- **Fix:** remove or rewrite those sections together with finding 20.
- **Size:** S.
- **Status:** fixed. The sections were removed or rewritten; `docs/STUDIO_OVERVIEW.md` and `README.ru.md` still describe other removed features.

## Fix batches

1. **Security, first:** P1, P2, P3, P4, P5. (Done.)
2. **Security, second:** P6, P7, 5, 19.
3. **Chat view:** 1, 2, 3, 9. Add a render-suite or Dart test for each.
4. **Plugin correctness:** 6, 8, 13, 14, 15.
5. **Updates and installs:** 10, 11, 12, 17.
6. **Plugin speed and stalls:** 7, 16, 18.
7. **Clean-up:** 20, 21.
8. **Secure storage:** 4, on its own because it migrates user data.

## Checked and found sound

- Updates come only from this repository's GitHub releases over HTTPS, and the
  installer's size and SHA-256 are checked.
- Plugin packages: unsafe paths are refused, size is limited, and hub downloads are
  checked against a checksum and limited to the hub's own hosts.
- Plugin frames are sandboxed without same-origin access, and the host page, not the
  plugin, states which plugin is calling.
- Cloud sign-in uses PKCE and checks `state`.
- No code that logs API keys was found.

## Not checked

- The real app on any platform: no `flutter run`, WebView2, Android, iOS, macOS or
  Linux session. WebKit may behave differently from the Chromium harness.
- Real plugins from the hub, the Tavo manifest converter
  (`tavo_manifest_converter.dart`), and plugin data export and import.
- The screens for plugin access, consent and history, beyond the code they call.
- Theme import past the message layout: archives, fonts, SillyTavern and Tavo colour
  conversion, and the size limits.
- Windows setup itself (`windows/installer/`), the Android APK install on a device,
  and any real update from one version to the next.
- Memory growth over hours, battery use, and speed on a phone.
- The remaining chat sync code: the second half of `chat_webview_sync_dispatcher.dart`,
  `chat_streaming_bridge_sync.dart`, `chat_webview_build_listeners.dart`, and lines
  1700 onward of `webview/bridge/chat_bridge_controller.js`.
- The full `flutter analyze`, `flutter test` and render suites were not run locally.

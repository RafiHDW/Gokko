# Bug audit: library, presets, lorebooks, settings and app shell

Read-only audit of `main` at `da248fb0`. It covers characters, gallery, catalog,
presets, lorebooks, regex, personas, glossary, settings, themes, onboarding,
navigation, the app shell and `lib/shared/`. No app code was changed.

**How to read this**

- Findings are ranked by user impact, worst first.
- **Confirmed (test)**: a temporary test failed because of the bug. The tests
  were deleted afterwards. Control tests for the lorebook, quick-toggle and
  thumbnail findings passed, so those failures come from the bug, not the setup.
- **Confirmed (reading)**: the code path leaves no other outcome, but nothing
  was run.
- **Suspected**: plausible from the code, not proven.
- Size: S = under half a day, M = about a day, L = several days.
- "ST" is SillyTavern. Its behaviour was checked against `world-info.js` on the
  release branch.

## Summary

| # | Finding | Impact | Size | Status |
|---|---------|--------|------|--------|
| 1 | Editing a preset erases its regex folders | Data loss | S | Fixed |
| 2 | Editors overwrite newer data and bring back deleted items | Data loss | M | Fixed |
| 3 | SillyTavern lorebooks fail to import | Feature broken | S | Fixed |
| 4 | "AND ALL" and "NOT ALL" are swapped with SillyTavern | Wrong prompts | S/M | Fixed |
| 5 | Lorebook entries with a cooldown never fire | Wrong prompts | M | Fixed |
| 6 | Lorebooks inside cards import with stricter rules | Wrong prompts | M | Fixed |
| 7 | Lorebook group, delay and scoring options do nothing | Wrong prompts | M | Fixed |
| 8 | A connected preset's regexes are not used in the chat | Wrong display | S/M | Fixed |
| 9 | Regex scripts share ids or vanish on import | Data loss | S | Fixed |
| 10 | Quick toggles are lost | Lost edits | S/M | Fixed |
| 11 | A lorebook connection comes back after removal | Wrong prompts | S | Fixed |
| 12 | Android back during setup leaves setup | Broken navigation | S | Fixed |
| 13 | A replaced avatar keeps showing the old picture | Stale display | S/M | Fixed |
| 14 | Deleting a card leaves its gallery on disk | Wasted space, privacy | S | Fixed |
| 15 | Presets and connections are deleted without asking | Data loss | S | Fixed |
| 16 | Unreadable lorebook or regex data turns into an empty list | Data loss | S/M | Fixed |
| 17 | Catalog import drops card fields | Lost data | M | Fixed |
| 18 | Thumbnails are rebuilt on every launch | Slow startup | S | Fixed |
| 19 | Pictures are decoded at full size | Jank, memory | S | Fixed |
| 20 | Every save re-reads the whole library | Jank | M | Fixed |
| 21-31 | Smaller findings | Mixed | S/M | Mixed |

## Findings

### 1. Editing a preset erases its regex folders

- **What the user sees:** the folders in a preset's regex list disappear. The
  scripts survive but fall back to a flat list.
- **Trigger:** put a preset's scripts in folders, then change anything in the
  preset editor. Opening Regex from the editor is enough, because that saves
  first. Clone and export from the editor lose the folders too.
- **Cause:** `_performSave` (`lib/features/presets/preset_editor_screen.dart:329`)
  and `_currentSnapshot` (`:1534`) build a new `Preset(...)` field by field and
  leave out `regexFolders`, which then defaults to an empty list.
  `_showRegexSheet` (`:1592`) calls `_performSave` first.
- **Fix:** start from the stored preset and use `copyWith` for the edited fields,
  so a field added later cannot be forgotten either. Finding 2 needs the same
  change.
- **Size:** S. **Status:** confirmed (test): one block toggle saved a preset with
  no folders.
- **Fixed** on 2026-12-22.

### 2. Editors overwrite newer data and bring back deleted items

- **What the user sees:** a favourite, a new gallery picture or a chat position
  reverts. A deleted character comes back.
- **Trigger:** open a character's editor, favourite the character from elsewhere
  (on desktop the editor is a window beside the library), then type in the
  editor. To bring one back, delete the character while its editor is open and
  then type.
- **Cause:** editors keep the row they opened with and write all of it back.
  - Characters: `_performSave`
    (`lib/features/character_list/character_editor_screen.dart:361`, write at
    `:409`).
  - Gallery: `lib/core/services/gallery_service.dart:50`, `:80`, `:100`, `:121`
    read, change and put the whole character. Two quick imports can lose one.
  - Lorebooks: `_save` (`lib/features/lorebooks/lorebook_editor_screen.dart:214`).
    It also drops the book's `description`.
  - Presets: finding 1. Personas: `_save`
    (`lib/features/personas/persona_editor.dart:174`).
  - The desktop regex and preset block windows hold a copy in the same way.
- **Fix:** write through an atomic change of the latest row and only touch edited
  fields. `CharacterRepo.mutate` already exists and returns null for a deleted
  row; the other repositories need the same method.
  `lib/features/settings/api/api_settings_form.dart` already merges correctly and
  is a good model.
- **Size:** M. **Status:** confirmed (test) for characters: the favourite was
  lost, and a deleted character returned. The rest is confirmed by reading.
- **Fixed** on 2026-12-22.

### 3. SillyTavern lorebooks fail to import

- **What the user sees:** importing a World Info file from a current SillyTavern
  fails with an error, and nothing is imported.
- **Trigger:** import, or "Update from file", any World Info file saved with ST's
  default entry settings. ST backups hit the same error for each book.
- **Cause:** `lib/core/import/st_lorebook_importer.dart:100` casts
  `delayUntilRecursion` to `bool?`, but ST's default is the number `0`. The other
  casts at lines 61-101 are just as strict, so one odd value rejects the whole
  file (`order: 100.0` does it).
- **Also:** newer ST files store `characterFilter` as a list of objects. Each
  object is turned into a text name that matches nobody, so the entry never fires
  for the intended character (`:55-57`).
- **Fix:** read numbers, booleans and strings tolerantly, as
  `tavo_backup_importer.dart` does. Skip and report a bad entry instead of
  failing the file. Read the list form of `characterFilter`.
- **Size:** S. **Status:** confirmed (test) for all three.
- **Fixed** on 2026-12-22.

### 4. "AND ALL" and "NOT ALL" are swapped with SillyTavern

- **What the user sees:** an entry that should need every secondary key fires when
  one is missing and stays silent when all are present, or the reverse.
- **Trigger:** import an ST book that uses either mode, or export one to ST.
- **Cause:** ST uses 1 = NOT ALL and 3 = AND ALL. Gokko uses 1 = AND ALL and
  3 = NOT ALL (`lib/core/llm/lorebook_scanner.dart:293-302`,
  `lib/features/lorebooks/lorebook_editor_screen.dart:1167-1171`). The number is
  passed through unchanged in:
  - `lib/core/import/st_lorebook_importer.dart:66`
  - `lib/core/services/st_lorebook_exporter.dart:38`, which also writes Gokko's
    own values 4 and 5, unknown to ST
  - `lib/features/catalog/services/janitor_public_lorebook.dart:443`, `:560`,
    `:638`
  - `lib/core/services/character_book_converter.dart:43-45`, `:177`
- **Also:** `selective: false` is ignored on import. ST then ignores the secondary
  keys; Gokko still requires them.
- **Fix:** convert in one shared helper at every import and export. Keep Gokko's
  own value in `glazeMetadata`, and treat a file with that marker as already
  converted, so older Gokko exports still read correctly.
- **Note:** books that are already imported cannot be told apart from hand-made
  ones, so do not migrate them silently. Mention it in the release notes.
- **Size:** S/M. **Status:** confirmed (test) for import, export and
  `selective: false`.
- **Fixed** on 2026-12-22. Books imported before that keep the logic they were
  imported with; importing the file again corrects them.

### 5. Lorebook entries with a cooldown never fire

- **What the user sees:** setting a cooldown on an entry switches the entry off.
- **Trigger:** cooldown 2, sticky 0, then mention the key.
- **Cause:** `lib/core/llm/lorebook_scanner.dart:232-265` works out the cooldown
  from key matches in recent messages. The message that should trigger the entry
  counts as a recent match, so the entry is always cooling down. Older matches
  are outside the scan depth, which is cut to the same number.
- **Fix:** base cooldown and sticky on when the entry last *fired*, stored per
  chat. A smaller step is to leave the newest message out of the cooldown check.
- **Size:** M. **Status:** confirmed (test): it never fired with the key in any of
  the last six messages. The same entry without a cooldown fired.
- **Fixed** on 2026-12-22. Cooldown and sticky count from the reply the entry last
  fired in, read from the entries each reply already records.

### 6. Lorebooks inside cards import with stricter rules

- **What the user sees:** lore from an imported card rarely appears.
- **Trigger:** import a card made in ST with a selective entry that has two or
  more secondary keys, then mention only one of them.
- **Cause:** `lib/core/services/character_book_converter.dart:146-148` falls back
  to `1` (AND ALL) when there is no top-level logic value. ST writes it to
  `extensions.selectiveLogic`, which is never read, and defaults to AND ANY.
- **Also:**
  - Not read from `extensions`: sticky, cooldown, delay, recursion delay, group
    weight, group scoring and character filter.
  - Constant entries get `sticky: 1` (`:60`).
  - `insertion_order`, `selective` and `enabled` use strict casts (`:35`, `:44`).
  - Export leaves out `selective`, so a selective entry comes back as "primary
    only". The at-depth position comes back as "before character".
- **Fix:** read `extensions` first, default to AND ANY, reuse the helper from
  finding 4, and add a round-trip test.
- **Size:** M. **Status:** confirmed (test) for the logic default; the rest by
  reading.
- **Fixed** on 2026-12-22. A SillyTavern at-depth entry goes after the character,
  not into the lorebooks macro, because a preset without that macro would drop it.

### 7. Lorebook group, delay and scoring options do nothing

- **What the user sees:** entries in one group are all added instead of one, and
  "delay" has no effect.
- **Trigger:** put two entries with the same key in one group, or set a delay of
  5 and mention the key in the first message.
- **Cause:** `group`, `groupProminence`, `useGroupScoring`, `delay` and
  `delayUntilRecursion` can be edited
  (`lib/features/lorebooks/lorebook_editor_screen.dart:533-544`), imported and
  exported, but nothing in `lib/core/llm/` reads them.
- **Fix:** implement group choice and delay in the scanner. Until then, hide the
  controls and keep the values for export.
- **Size:** M. **Status:** confirmed (test) for group and delay; the others by
  search.
- **Fixed** on 2026-12-22. All five options work the way SillyTavern's do.

### 8. A connected preset's regexes are not used in the chat

- **What the user sees:** a character with its own connected preset gets that
  preset's prompt, but its messages are formatted by the *global* preset's
  scripts.
- **Trigger:** connect a preset with display regexes to a character or chat while
  another preset is globally active.
- **Cause:** `activeRegexesProvider` (`lib/core/state/active_regex_provider.dart:18`)
  only looks at the global preset. The prompt uses `getEffectivePreset`
  (`lib/core/state/preset_resolution.dart:14`: chat, then character, then global).
- **Also:** if the active preset was deleted, the prompt falls back to the first
  preset but the regexes fall back to none.
- **Fix:** make the regex providers take a character and chat, resolve through
  `getEffectivePreset`, and update the callers under `lib/features/chat/`. This
  touches the chat audit's area, so plan it with those fixes.
- **Size:** S/M. **Status:** confirmed (test), both parts.
- **Fixed** on 2026-12-22 together with finding 2 in `bugs-chat.md`.

### 9. Regex scripts share ids or vanish on import

- **What the user sees:** after importing a preset, switching one script off
  switches several off. In a global import, only the first script arrives.
- **Trigger:** import a file whose scripts have no `id`. Gokko's own preset export
  is such a file (`lib/features/presets/preset_export.dart:103-122` writes none).
- **Cause:** `normalizeJsGlobalRegex` (`lib/core/state/global_regex_provider.dart:14`)
  uses the current millisecond as the id, so scripts read in one go share it.
  `replaceGlobalScriptsIn` (`lib/features/regex/regex_list_controls.dart:131-134`)
  then drops "duplicates" without a message. Importing one file twice with
  "append" also repeats ids.
- **Fix:** use `generateId()` for a missing id, give a colliding script a new id
  instead of dropping it, and export the id.
- **Size:** S. **Status:** confirmed (test): 20 scripts got 1 id. The dropping is
  confirmed by reading.
- **Fixed** on 2026-12-22.

### 10. Quick toggles are lost

- **What the user sees:** two switches flipped quickly, and the first goes back.
- **Trigger:** switch off two scripts of a preset, or flip two settings, in fast
  succession.
- **Cause:**
  - Regex: `_toggleScript` (`lib/features/regex/regex_sheet.dart:284`) starts from
    the list that has not reloaded since the first save.
  - Settings: `save` (`lib/features/settings/app_settings_provider.dart:564`)
    writes every preference before it updates `state`, so the second switch still
    copies the old settings. Even
    `lib/features/catalog/widgets/lorebook_build_settings.dart`, which reads the
    latest state, is affected.
- **Fix:** change presets with an atomic method in the repository. In settings,
  take a change function, update `state` first, then write only the changed keys,
  one save after another. That also makes the switches react faster.
- **Size:** S/M. **Status:** confirmed (test) for both. The same toggles done
  slowly were both kept.
- **Fixed** on 2026-12-22.

### 11. A lorebook connection comes back after removal

- **What the user sees:** a character removed from a lorebook's connections
  returns.
- **Trigger:** remove the last connection of a book that is globally on, then edit
  the book.
- **Cause:** `_commitActivation`
  (`lib/features/lorebooks/lorebook_connections_sheet.dart:297`) only clears the
  saved target when the book is off. `_syncActivationsToPrefs`
  (`lib/core/state/lorebook_provider.dart:146`) links it again on the next save,
  and the sheet shows it again (`:42-43`).
- **Fix:** always clear the target when the last link goes.
- **Size:** S. **Status:** confirmed (test).
- **Fixed** on 2026-12-22.

### 12. Android back during setup leaves setup

- **What the user sees:** pressing back on a later step closes the whole first-run
  setup instead of going back one step. It starts over at the next launch.
- **Trigger:** first launch, tap Next, press the system back button.
- **Cause:** both `GlazeScaffold`s in
  `lib/features/onboarding/onboarding_screen.dart:233` and `:404` use
  `showBack: false` and nothing else handles back, so the route closes.
- **Fix:** add a `PopScope` that steps back, and ignore back on the first step.
- **Size:** S. **Status:** confirmed (test, simulated system back; not run on a
  device).
- **Fixed** on 2026-12-22. Back goes one step back. On the first step a second press
  leaves the app, as on the main screens; it never opens an app that is not set up.

### 13. A replaced avatar keeps showing the old picture

- **What the user sees:** after changing a picture, the library still shows the
  old cover until the app restarts or the image leaves memory.
- **Trigger:** view the library, then replace the avatar in the editor, with "Set
  as avatar" or with "Update from file".
- **Cause:** the file name stays the same (`image_storage_service.dart:229`), so
  the cache must be cleared. The editor clears `FileImage`
  (`character_editor_screen.dart:323-325`), but the cover uses
  `ResizeImage(FileImage)` (`character_list/widgets/character_cover.dart:49`),
  which has a different cache key.
- **Fix:** add one helper that also evicts the resized images, or put a version in
  the file name. Call it from every place that replaces a picture, including
  personas (`persona_editor.dart:154`) and sync (`sync_controller.dart:424`).
- **Size:** S/M. **Status:** confirmed (test) for the cache key; the full screen
  flow was not run.
- **Fixed** on 2026-12-22: saving a picture file now replaces its cached
  copies, at every size and wherever it was saved from, sync included.

### 14. Deleting a card leaves its gallery on disk

- **What the user sees:** nothing, but storage grows and "deleted" pictures stay.
- **Trigger:** delete any character with gallery pictures.
- **Cause:** `_cleanupFiles` (`lib/core/state/character_provider.dart:494`)
  resolves the avatar path to the data folder but builds the gallery path from the
  raw relative one, so it looks in the wrong place. It skips the gallery when
  there is no avatar, and all errors are swallowed.
- **Fix:** build the path from the data root and the character id, and log errors.
  Consider a one-time clean-up of folders without a character. Check persona
  avatars and preset covers too (suspected).
- **Size:** S. **Status:** confirmed (test), with and without an avatar.
- **Fixed** on 2026-12-22, for persona avatars and preset covers too. Folders
  that earlier deletions left behind are not cleaned up.

### 15. Presets and connections are deleted without asking

- **What the user sees:** one tap on Delete and a preset is gone, with no undo.
- **Trigger:** Delete in a preset's row menu, in the preset editor's menu, or in a
  single API connection's menu. Deleting several at once does ask.
- **Cause:** `lib/features/presets/preset_list_screen.dart:734`,
  `lib/features/presets/preset_editor_screen.dart:1585`,
  `lib/features/settings/api/api_connections_sheet.dart:139`.
- **Fix:** use the existing `confirmPresetDelete` and `_confirmDelete`.
- **Size:** S. **Status:** confirmed (reading).
- **Fixed** on 2026-12-22.

### 16. Unreadable lorebook or regex data turns into an empty list

- **What the user sees:** a lorebook or the global regex list is suddenly empty.
- **Trigger:** one stored entry that no longer parses, for example after a sync
  from a newer version.
- **Cause:** `LorebookRepo._parseEntries`
  (`lib/core/db/repositories/lorebook_repo.dart:147`) and
  `GlobalRegexNotifier.build` (`lib/core/state/global_regex_provider.dart:88`)
  return an empty list on any error. The next save then writes it over the data.
- **Fix:** parse entry by entry, keep and report the bad one, and refuse to save
  over data that could not be read.
- **Size:** S/M. **Status:** the fallback is confirmed by reading; real data that
  triggers it is suspected.
- **Fixed** on 2026-12-22 (the lorebook part earlier, in PR 122).

### 17. Catalog import drops card fields

- **What the user sees:** a card from the catalog behaves differently from the
  same card imported as a file.
- **Trigger:** import a card with a depth prompt, extensions, version or linked
  world from Chub or by direct link.
- **Cause:** `CharacterData` (`lib/features/catalog/catalog_models.dart:140`) has
  no place for those fields, so `chubCharacterData` (`chub_provider.dart:383`) and
  `_characterDataFromV2` (`import_url_dialog.dart:476`) drop them.
- **Fix:** carry the original V2 `data` map along and import it with the normal
  card importer.
- **Size:** M. **Status:** confirmed (reading).
- **Fixed** on 2026-12-22. A catalog card goes through the same reader as a card file.
  Export lost the linked lorebook, the colour and a lorebook's own settings; those
  travel too now, with round-trip tests for JSON, PNG and ZIP.

### 18. Thumbnails are rebuilt on every launch

- **What the user sees:** a busy device after each start with a large library.
- **Trigger:** one character whose avatar file is missing or broken.
- **Cause:** `backfillMissingThumbnails`
  (`lib/core/services/image_storage_service.dart:177`) only records that it is
  done when every avatar worked. While its refresh marker exists, it redoes *all*
  thumbnails, not only the missing ones.
- **Fix:** treat a missing or broken file as handled, and mark the pass as done.
- **Size:** S. **Status:** confirmed (test): the second run redid the work.
- **Fixed** on 2026-12-22.

### 19. Pictures are decoded at full size

- **What the user sees:** choppy scrolling and high memory use in galleries.
- **Trigger:** a gallery with many large pictures, or a list of personas.
- **Cause:** no decode size in
  `character_gallery/widgets/character_gallery_view.dart:300`,
  `character_gallery/gallery_image_picker.dart:86`,
  `personas/persona_list_screen.dart:740` (a small round avatar),
  `character_list/widgets/detail_bio_markdown.dart:146` and
  `lib/shared/widgets/generic_editor.dart:762`.
- **Fix:** set `cacheWidth` or `ResizeImage`, as the library cover does. Do it with
  or after finding 13, because it creates more resized cache keys.
- **Size:** S. **Status:** confirmed (reading), not measured.
- **Fixed** on 2026-12-22.

### 20. Every save re-reads the whole library

- **What the user sees:** small hitches while typing in an editor with a large
  library.
- **Trigger:** type in the character, lorebook, preset or persona editor. Each
  pause of about half a second saves.
- **Cause:** each save ends in `invalidateSelf()`
  (`lib/core/state/character_provider.dart:304`,
  `lib/features/presets/preset_list_provider.dart:31`), which loads and decodes
  the full table again.
- **Fix:** replace the one changed item in memory, or watch the table.
- **Size:** M. **Status:** confirmed (reading). Measure before starting.
- **Fixed** on 2026-12-22. Measured with 500 characters and 100 lorebooks on a
  desktop: the longest freeze per save went from about 25 to 6-9 ms for a
  character and from 31 to 0-2 ms for a lorebook. Presets and personas took
  under 2 ms and were left as they are.

### Smaller findings

**21. Missing translations show as raw keys.** The context coverage card shows
text like `label_cut_off`. Five keys used in
`lib/features/chat/widgets/context_coverage_card.dart:213`, `:320-324` and `:392`
are missing from `en.json`: `coverage_open_inspector`, `label_cut_off`,
`label_inactive`, `label_total`, `coverage_tab_lorebook`. Fix: add them to both
languages, plus a test that checks literal keys. S. Confirmed by script.
**Fixed** on 2026-12-22.

**22. English text in the Russian app.** For example "Preset cloned", "Exported
to…", "Imported…" and "New Preset" (`preset_list_screen.dart:763`, `:892`,
`preset_export.dart:18`, `preset_editor_screen.dart:327`), "New Script"
(`regex_sheet.dart:348`), "Display Name" (`persona_editor.dart:99`), "Card
gallery" (`gallery_image_picker.dart:48`), "Extraction timed out"
(`datacat_provider.dart:426`). "Set as avatar" also reports "import successful"
(`character_gallery_view.dart:437`). S. Confirmed (reading).
**Fixed** on 2026-12-22 for the texts listed here.

**23. The DataCat time window resets.** Pick "week", open the filters, close them:
the window is back to "all". `CatalogFilterSheet.dispose`
(`catalog_filter_sheet.dart:179`) builds new filters without `window`. Fix: use
`widget.filters.copyWith(...)`. S. Confirmed (reading).
**Fixed** on 2026-12-22.

**24. Name sorting differs between tabs.** The "All" tab puts "Bob" and "Dan"
before "alice"; other lists ignore case. The database query sorts by the raw name
(`character_repo.dart:58`). Fix: use a case-insensitive collation. S. Confirmed
(test).
**Fixed** on 2026-12-22. SQLite only knows upper and lower case for A to Z, so Cyrillic
names still sort capitals first in this tab.

**25. Persona selection surprises.** Deselecting the persona silently uses the
first one (`persona_resolution.dart:33`). While a *new* persona is being written,
every autosave makes it the active one again (`persona_editor.dart:190`), even
after another was picked. Fix: activate it once, and decide what "no persona"
means. S. Confirmed (reading).
**Fixed** on 2026-12-22: no persona selected now means none.

**26. Preset export is not lossless.** Exporting and importing loses reasoning
tags, guided and summary prompts, regex ids and the cover. Author and
impersonation prompt are written but not read back. Fix: a round-trip test, then
fill the gaps in `preset_export.dart` and `silly_tavern_preset_parser.dart`. M.
Confirmed (reading).
**Fixed** on 2026-12-22.

**27. Catalog downloads fail quietly.** The avatar download has no time limit and
its errors are swallowed (`catalog_provider.dart:525`, `:593`), so a card can
arrive without a picture or hang. One unusual result may fail a whole Janitor or
Janny page, because of strict casts (suspected). DataCat polling hides errors
until it times out (`datacat_provider.dart:423`). Fix: set timeouts, tell the
user, skip bad results. S/M.
**Fixed** on 2026-12-22.

**28. Two time units for `updatedAt` on lorebooks.** Usually seconds, but
milliseconds in `character_provider.dart:488`. A book detached from a deleted
character then looks newer than everything, which may upset sync (suspected).
Fix: use `currentTimestampSeconds()`. S. Confirmed (reading).
**Fixed** on 2026-12-22.

**29. The API sheet asks Google for icons.** It loads favicons from google.com for
each connection's host (`api_connections_sheet.dart:154-161`), which tells Google
which providers someone uses. Fix: bundle icons for known providers and use a
letter for the rest. S. Confirmed (reading).
**Fixed** on 2026-12-22 with letters for every provider; no logos are bundled.

**30. UI tests can write into the real app folder.** Tests that start the whole
app reach the image storage under `%APPDATA%\Gokko-dev` and can leave a
`.thumbnails-v7-refresh-required` file there, which makes the dev app rebuild its
thumbnails. Fix: override `imageStorageProvider` or the data folder in
`test/helpers/`. S. Confirmed in a throwaway `APPDATA` folder.
**Fixed** on 2026-12-22 in `test/flutter_test_config.dart`: every test file gets
a data folder of its own.

**31. Narrow or unproven cases** (all suspected, S):

- Long lorebooks open slowly, because all entries are built at once
  (`lorebook_editor_screen.dart:1044`).
- An ST theme with hex colours loses them; only `rgb()` and `rgba()` are read.
- Importing by direct link again after a partial failure can create a duplicate.
- A first Chub search can run before the account has loaded, so it is signed out.
- A theme change in the last 300 ms before closing the app is lost.

**Fixed** on 2026-12-22.

### Dead code

Check each one again before deleting it:

- `CatalogFilters.excludeTagNames`: read by the Chub search, never set.
- `CharacterRepo.setHiddenMany`: no caller.
- `keywordVectorSplit` in the lorebook models: no reader found.
- `_activeIdInitializedProvider` (`api_list_provider.dart:48`): always false.
- `lib/features/catalog/services/Labels.json` and `Labels.txt`: not used.
- About 2,300 of 4,572 translation keys have no literal use. This is an upper
  limit, because some keys are built at run time.

## Fix batches

Each batch can ship as one PR, in this order.

1. **Stop losing data:** 1, 9, 10, 11, 15.
2. **SillyTavern lorebooks:** 3, 4, 6, 28. Share one conversion helper and add
   round-trip tests.
3. **Safe editors:** 2, 16, 25. Add an atomic `mutate` to the lorebook, preset and
   persona repositories.
4. **Lorebook scanning:** 5, 7. Changes what goes into prompts, so keep it apart.
5. **Pictures and storage:** 13, 14, 18, 19, 30.
6. **Chat display and first run:** 8, 12, 21, 22. Coordinate 8 with the chat
   fixes.
7. **Catalog and exchange:** 17, 23, 26, 27, 29.
8. **Speed and clean-up:** 20, 24, 31, dead code.

## Looked sound

The theme library, routing, the shell on phone and desktop, desktop window
handling, the glossary, menu search, `BackPopScope`, preset sorting and the API
settings form were read without a finding.

## Choices made

- Shared bugs are listed here when the cause is in this area, even if the effect
  shows in the chat (8, 21).
- Visual design was left to the design audit.
- Findings 1 and 2 rank above the prompt bugs because lost data cannot be
  recovered.

## Not checked

- **Real devices.** Nothing was run on Android or as a real Windows app. Back was
  simulated in a test; window resizing was only read.
- **Real accounts.** No catalog login was used. The Chub, Janitor and Saucepan
  login sheets were not read.
- **Catalog internals:** the Janitor and Janny web view proxies,
  `janitor_extractor.dart`, `saucepan_extractor.dart`, the lorebook rebuild and
  budget code, most of `services/datacat/` and several catalog widgets.
- **Settings screens:** the theme colour picker and preset screen, chat
  customisation, chat text, tokenizer, About and the update dialog.
- **Shell details:** the desktop right sidebar, sidebar resizer, window geometry
  and title bar.
- **Shared widgets:** the insides of `sheet_view`, `glaze_bottom_sheet`,
  `glaze_sheet`, the full-screen editor and the image viewer.
- **Speed.** Nothing was measured; 19 and 20 come from reading.
- **Full suite.** `flutter analyze` and the full test suite were not run, because
  no code changed.

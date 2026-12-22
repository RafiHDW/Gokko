# Audit: data, backup, import and cloud sync

Read-only audit of `main` at `da248fb0` (2026-12-22). Batch 1 (D1 to D5) has
been fixed since; the other findings are open. Line numbers are those of the
audited commit.

**Scope:** `lib/core/db/`, `lib/core/services/` (backup, import, image storage,
migrations), `lib/core/import/`, `lib/features/backup/`,
`lib/features/cloud_sync/`.

**How findings were checked.** Every finding was re-read with the aim of
disproving it. "Confirmed (test)" means a temporary test reproduced it against
the production code with an in-memory or temp-folder database and, for sync,
the fake cloud from `test/k9/stale_sync_harness.dart`. Those tests were deleted
afterwards. "Confirmed (code)" means the code path leaves no other outcome, but
nothing was run. "Suspected" means a step was not proven. No real app data or
sync account was touched.

**Size:** S = under half a day, M = about a day, L = several days.

## Summary

| # | What the user sees | Status | Size | Batch |
|---|---|---|---|---|
| D1 | Restoring a valid Gokko backup erases the library | Fixed | S | 1 |
| D2 | One failed download lets a device overwrite or unlist newer work | Fixed | S | 1 |
| D3 | After a SillyTavern or Tavo import, the next sync empties the cloud library | Fixed | S | 1 |
| D4 | A bad SillyTavern or old Glaze file erases everything and reports success | Fixed | M | 1 |
| D5 | One unreadable entry empties a lorebook, and the next save makes it permanent | Fixed | S | 1 |
| D6 | API keys leave the device with "include API keys" off | Fixed | M | 2 |
| D7 | Pulling a chat replaces the character's avatar with the cloud's | Fixed | S | 3 |
| D8 | Lorebook links disappear after a pull | Fixed | M | 3 |
| D9 | Gallery images never reach a second device | Fixed | M | 3 |
| D10 | Old SillyTavern chats import with missing messages or today's date | Fixed | S | 2 |
| D11 | A restore drops gallery labels, dates and order | Fixed | S | 2 |
| D12 | An image that failed to upload is never retried | Fixed | M | 3 |
| D13 | Memory book settings never sync | Fixed | S | 3 |
| D14 | Edits to two different lorebooks force an all-or-nothing choice | Fixed | L | 6 |
| D15 | Chat pictures are uploaded although sync means to strip them | Fixed | M | 4 |
| D16 | Pictures made by older builds are missing after a restore | Fixed | S | 2 |
| D17 | "Sync done" appears while conflicts are waiting | Fixed | S | 4 |
| D18 | Sync fails on short network problems instead of retrying | Fixed | S | 4 |
| D19 | An interrupted pull can leave trackers or folders half empty | Fixed | M | 4 |
| D20 | A keyless restore can put a key in the wrong profile | Fixed | S | 2 |
| D21 | A crash while saving can leave a broken image | Fixed | S | 5 |
| D22 | An interrupted upgrade from v0.7.0 stops the app opening its data | Fixed | M | 5 |
| D23 | Deleted characters leave files behind, here and in the cloud | Fixed | M | 4 |
| D24 | Large libraries: slow sync, slow deletes, memory-heavy backup | Fixed | L | 5, 6 |
| D25 | Dead code and outdated docs | Fixed outside sync | S | 5 |

## Findings

### D1. Restoring a valid Gokko backup erases the library

- **User sees:** the restore finishes as "done", and characters, chats,
  presets, personas, lorebooks and connections are gone.
- **Trigger:** any `.glz` holding a file whose name ends in `settings.json`.
  Backups carry each plugin's package and files, so a plugin that ships or
  saves a `settings.json` is enough. No bundled code writes that name itself.
- **Cause:** `BackupService._detectFormat` tests for SillyTavern
  (`lib/core/services/backup_service.dart:162`) before Gokko, and
  `_isSillyTavernArchive` accepts any path ending in `settings.json`
  (`backup_service.dart:278`). The SillyTavern importer clears the tables, then
  finds nothing to import. A plugin file ending in `data.mdb` is taken for Tavo
  the same way (`backup_service.dart:265`).
- **Fix:** test for the Gokko `manifest.json` (with `_isGlazeBackup`) first.
  Match SillyTavern and Tavo files at the archive root or one folder down.
- **Checked:** the same archive restored correctly without the extra file; with
  `plugin_data/x.y/files/shared/settings.json` added it was detected as
  SillyTavern and left zero characters.
- **Fixed:** a file is a Gokko backup when its `manifest.json` says so, before anything
  else is looked at. SillyTavern and Tavo files count only at the archive root or
  one folder down. Tests: `test/backup_restore_safety_test.dart`.

### D2. One failed download lets a device overwrite or unlist newer work

- **User sees:** an edit made on the phone vanishes after editing on the PC,
  with no conflict shown. Or an item is missing on a newly connected device.
- **Trigger:** one file fails to download, is over 30 MB or is damaged during a
  pull. The pull still reports success.
- **Cause:** `SyncSerialization.readCloudEntity` turns every error into null
  (`lib/features/cloud_sync/services/sync_serialization.dart:227-242`).
  `_pullEntry` returns quietly on null (`sync_engine.dart:1324`), and the entry
  is added to `appliedEntries` anyway (`sync_engine.dart:965`), so the cloud
  version is recorded as this device's base. The next local edit looks like a
  clean change on top of it. If the item is missing locally,
  `SyncPushPlan.dropAbsent` unlists it on the next push (`sync_engine.dart:394`).
  `_applyCloudEntity` has the same effect for payloads that fail to apply: it
  rethrows only for seven types and swallows the rest, including characters,
  personas, presets, API configs, themes, folders and summaries
  (`sync_engine.dart:1631-1641`).
- **Fix:** use `readRequiredCloudEntity` for every pull and rethrow every apply
  error. The queue already collects errors and stops the base from moving.
  Better still, finalize the entries that did succeed and report the rest.
- **Checked:** three tests. (1) A's edit was overwritten by B's with no
  conflict. (2) After a failed first pull, B's push removed the character from
  the cloud manifest and a third device never received it. (3) A damaged
  payload was recorded as applied and never fetched again.
- **Fixed:** a pull records only what arrived. An item that failed to download or apply
  keeps its old base and is tried again, and the sync page says how many are
  missing. Tests: `test/k9/incomplete_pull_test.dart`.

### D3. After a SillyTavern or Tavo import, the next sync empties the cloud library

- **User sees:** the import replaces the local library as warned. The next push,
  including an automatic one, also removes the old library from the cloud, so
  the cloud copy can no longer bring it back. The files stay in the cloud
  folder but nothing lists them.
- **Trigger:** sync connected, import a SillyTavern or Tavo backup, then push.
- **Cause:** the Gokko and old Glaze importers call `BackupSyncHistory.reset()`
  (`flutter_backup_importer.dart:217`, `js_backup_importer.dart:29`).
  `st_backup_importer.dart` and `tavo_backup_importer.dart` do not, so the old
  sync base still claims this device had everything and `dropAbsent` reads the
  absence as a removal.
- **Fix:** call `BackupSyncHistory.reset()` in `BackupService` before any
  importer runs, so a new importer cannot forget it.
- **Checked:** after replacing the library the way the importer leaves it, with
  history kept, one push took the old character out of the cloud manifest.
- **Fixed:** every importer replaces the library through `replaceLibrary`
  (`lib/core/services/backup/library_replacement.dart`), which drops the sync
  history just before the commit, so a refused restore keeps it. Tests:
  `test/backup_restore_safety_test.dart`.

### D4. A bad SillyTavern or old Glaze file erases everything and reports success

- **User sees:** "restore complete" and an empty app.
- **Trigger:** a ZIP that only looks like a SillyTavern backup, or one whose
  cards or chats fail to parse.
- **Cause:** `StBackupImporter._import` clears the tables before looking at the
  content (`st_backup_importer.dart:89`). Failures go to `result.errors`, and
  `importBackupFromFile` ignores the returned result for both SillyTavern
  (`backup_service.dart:76`) and Tavo. The old Glaze JSON importer also clears
  first (`js_backup_importer.dart:30`). In all three only the clearing is a
  transaction, so a crash or cancel midway keeps the empty tables. Tavo at
  least parses the file before clearing.
- **Fix:** parse first and refuse a file with nothing importable. Run the
  clear and the import in one transaction, as the Gokko importer does. Show the
  skipped items on the final page.
- **Checked:** a ZIP holding only `some_folder/settings.json` was accepted,
  erased the library and raised no error.
- **Fixed:** clearing and importing are one transaction for every format. A file with
  nothing to import, or with characters of which none can be read, is refused.
  Skipped items are listed on the final page. Tests:
  `test/backup_restore_safety_test.dart`.

### D5. One unreadable entry empties a lorebook, and the next save makes it permanent

- **User sees:** a lorebook opens empty. Renaming it, or any other save, erases
  the entries for good; sync then spreads the loss.
- **Trigger:** one entry with a field of an unexpected type, for example from a
  newer app version through sync or a restore. Rare, but the loss is total.
- **Cause:** `LorebookRepo._parseEntries` returns an empty list on any error
  (`lib/core/db/repositories/lorebook_repo.dart:147-156`), and `put` writes the
  whole list back.
- **Fix:** parse entry by entry, keep the good ones, and refuse to write a book
  whose stored entries could not be read. Check other repositories for the same
  "error means empty" pattern.
- **Checked:** two entries, one with a text `order`: zero were read, and a
  rename stored `[]`.
- **Fixed:** entries are read one by one. Those this version cannot read are kept as
  they are through saves and sync. A book whose stored entries are no list at all
  is not uploaded. Tests: `test/lorebook_unreadable_entries_test.dart`.
- **Other repositories (fixed later):** memory books, summaries, Studio presets,
  author's notes, chat and global variables and character extensions had the same
  pattern and now keep what they cannot read. Characters, presets, personas and API
  connections do not have it: reading a bad row fails. Fallbacks in indexes and
  bookkeeping that the app rebuilds were left. Upload still leaves out unreadable
  memory book entries and Studio preset parts. Tests:
  `test/unreadable_stored_data_test.dart`.

### D6. API keys leave the device with "include API keys" off

- **User sees:** nothing, which is the problem. The backup screen promises "The
  file will hold no keys", and sync promises "Your provider keys stay on this
  device".
- **Trigger:** both switches off, then export or sync, when a key sits in one of
  these places:
  - a plugin's own storage, where an image-generation plugin would keep its key.
    Copied whole by `PluginSnapshot.backupFiles` and `_syncFiles`
    (`lib/features/plugins/services/plugin_snapshot.dart:40,188`);
  - a connection's extra request parameters. `BackupSecrets.tableColumns` lists
    only two columns (`backup_secrets.dart:37`), and sync blanks the same two
    (`sync_engine.dart:1453`, `sync_manifest.dart:587`);
  - the pipeline settings' custom memory key, uploaded as raw text
    (`sync_manifest.dart:717`). The current settings screens no longer set it,
    so this affects keys left from imports and older builds.
- **Fix:** run the synced `local_storage` payload through the `BackupSecrets`
  stripping and blank values in extra parameters. For plugins, either leave
  `storage.json` out when the switch is off or let plugins mark a secret; until
  then, correct the wording on both screens.
- **Checked:** a keyless export contained the plugin key and the extra-parameter
  key (the main key was removed correctly). A sync push with keys off uploaded
  the pipeline key while the manifest said no keys were included.
- **Fixed:** one filter (`lib/core/services/credentials/credential_filter.dart`)
  now serves backup and sync, and what plugins save stays on the device.
  `test/keyless_backup_leak_test.dart` plants a key in each place and searches
  the whole file for it.

### D7. Pulling a chat replaces the character's avatar with the cloud's

- **User sees:** a new avatar reverts to the old one. The first sync on a phone
  is also slow and heavy on data.
- **Trigger:** change an avatar, then pull any chat with that character before
  pushing.
- **Cause:** `_pullEntry` downloads the character avatar for every pulled chat
  (`sync_engine.dart:1340-1346`), and `pullCharacterAvatar` always writes over
  the local file (`sync_binary_asset_syncer.dart:46`). 200 chats with one
  character mean 200 downloads of the same picture. It also skips the
  thumbnail, so lists keep showing the previous one.
- **Fix:** for a chat, fetch the avatar only when the local file is missing, at
  most once per character per pull. Save a thumbnail with every pulled avatar.
- **Checked:** 20 pulled chats wrote the same avatar 20 times over a locally
  changed one, with no conflict. The thumbnail part was read, not run.
- **Fixed:** as proposed, in `SyncProfilePuller`. The avatar bytes have a hash of
  their own in the manifest, so an avatar changed on both sides is a conflict.

### D8. Lorebook links disappear after a pull

- **User sees:** a lorebook linked to several characters or chats stays linked
  to one. The world stops being used in the others.
- **Trigger:** any change to any lorebook on another device, then a pull.
- **Cause:** links live in the `lorebookActivations` preference, which is not
  synced. `_rebuildLorebookActivationsPrefs` rebuilds the whole map from the
  single scope and target stored on each book (`sync_engine.dart:1795-1809`);
  `docs/rules/database.md` calls those columns only a mirror of the map. The
  in-memory map is not reloaded after a pull
  (`sync_controller.dart`, `refreshDataProvidersAfterPull`), so the loss
  usually shows after a restart.
- **Fix:** sync the map itself with the lorebooks. Until then, merge: keep local
  links whose book and target still exist, add those from the columns, and
  reload the provider.
- **Checked:** a book linked to X and Y was linked only to X after a pull caused
  by an edit to an unrelated book.
- **Fixed:** the map travels with the lorebooks and merges link by link
  (`sync_lorebook_links.dart`), with removed links listed as such. A file without
  the map only adds the links its columns name. The map in memory is reloaded
  after a pull.

### D9. Gallery images never reach a second device

- **User sees:** an empty gallery on the other device, although the images were
  uploaded and use cloud space.
- **Trigger:** add gallery images, sync, open the character elsewhere.
- **Cause:** `_applyCloudCharacter` drops the cloud `gallery` list and keeps the
  local one (`sync_engine.dart:1686-1702`). `pullCharacterGallery` then loops
  over that local list (`sync_binary_asset_syncer.dart:217`), which is empty on
  a new device. The gallery is also left out of `profileHash`
  (`sync_manifest.dart:550`), so adding only an image never triggers an upload.
  Leaving it out of the hash was deliberate, to avoid false conflicts.
- **Fix:** hand the cloud gallery to `pullCharacterGallery` and merge by image
  id. Add the sorted image ids, without paths, to the hash.
- **Checked:** the cloud held the entry; the pulled character had none.
- **Fixed:** galleries merge by image id (`sync_gallery_merge.dart`) and never cause
  a conflict. A hash of the ids next to the profile hash triggers the upload.
  Removed images are listed in the character's cloud file, so no device brings
  them back; their cloud files stay until D23.

### D10. Old SillyTavern chats import with missing messages or today's date

- **User sees:** missing messages, or a years-old chat dated today.
- **Trigger:** import a chat whose `send_date` is a number, or text such as
  `June 19, 2023 2:20pm` or `2023-06-19 @14h 20m 11s 123ms`.
- **Cause:** `convertStMessage` casts the date to text
  (`lib/core/services/chat_import_export.dart:154`), and its catch drops the
  message without a word. `_parseSTDate` understands only ISO dates and
  otherwise returns the current time (`chat_import_export.dart:228`).
- **Fix:** accept numbers (seconds and milliseconds) and the two older text
  forms. When a date cannot be read, use the previous message's time. Count
  skipped messages and show the number.
- **Checked:** the numeric message disappeared, both text dates became "now",
  and an ISO date was right.
- **Fixed:** as proposed, in `StChatReader` and `parseStDate`. Undated messages at the
  start of a chat take the next known time, else the chat's own creation date, else none.
  The number of unreadable messages is shown after a chat import and listed after a restore.

### D11. A restore drops gallery labels, dates and order

- **User sees:** gallery captions are gone and the order may change.
- **Trigger:** restore any backup of a character with a gallery.
- **Cause:** `_restoreGalleryFromZip` writes `gallery_json` anew from file names
  alone (`flutter_backup_importer.dart:887-923`), over the full value the
  characters table had just restored. It also stores absolute paths. Errors for
  single images are swallowed.
- **Fix:** only write the files, and keep the restored `gallery_json`. Build
  entries from file names only for images it does not list.
- **Checked:** label and date were present in the backup and absent after the
  restore. The change of order follows from the code and was not run.
- **Fixed:** as proposed, in `PictureRestorer`. An entry's path changes only when it does
  not lead to the picture on this device, and is then stored relative. Pictures and
  avatars that could not be written are listed after the restore.

### D12. An image that failed to upload is never retried

- **User sees:** an avatar, gallery image or preset cover never appears on the
  other device.
- **Trigger:** the network drops while the picture uploads.
- **Cause:** every push method in `SyncBinaryAssetSyncer` ends in an empty
  `catch` (`sync_binary_asset_syncer.dart:43,87,141,214`), so the entry is still
  recorded as synced. In the gallery and cover loops, one failure also skips
  the remaining images. An avatar is compared by file size only
  (`sync_manifest.dart:550`), so a new picture of the same size is missed.
- **Fix:** let upload errors reach the queue, and upload images before the entry
  that refers to them, as plugins already do. Hash the bytes, cached by size
  and modified time.
- **Checked:** read only.
- **Fixed:** as proposed. All pictures of an entry are tried before the push reports
  the failure, and a retry sends only the missing ones.

### D13. Memory book settings never sync

- **User sees:** turning a memory book on, or changing its interval or limits,
  has no effect on the other device.
- **Trigger:** change only the settings of a memory book.
- **Cause:** the hash is meant to cover 16 settings, but
  `_memoryBookSettingsForHash` receives a model object, not a map, and returns
  an empty map (`sync_serialization.dart:132`). The hash is therefore always
  computed without settings.
- **Fix:** pass decoded JSON to the hash. Every stored hash changes once, so
  raise the manifest version and follow the existing hash-migration path.
- **Checked:** the hash was the same for on and off, and a push after a
  settings-only edit uploaded nothing.
- **Fixed:** the settings have a hash of their own next to the entry's, covering
  every setting that differs from its default. The old hash stays as it was, so
  no stored hash changes (see `docs/ARCHITECTURE.md` § 6, Manifest version 18).

### D14. Edits to two different lorebooks force an all-or-nothing choice

- **User sees:** one "lorebooks" conflict where either choice throws away the
  other device's work.
- **Trigger:** edit lorebook 1 on one device and lorebook 2 on another.
  Presets, API connections, themes and folders behave the same.
- **Cause:** each collection is one manifest entry
  (`sync_manifest.dart`, `_addSingletons`).
- **Fix:** keep the format and merge by item id with a stored per-item base, so
  only an item edited on both sides conflicts. Longer term, one entry per item.
- **Checked:** the unrelated edits conflicted, and "keep cloud" discarded the
  local one.
- **Fixed:** when both sides changed a collection, a pull compares its items with the
  version both sides last held (`SyncCollections`, `SyncItemMerge`). Different items
  combine; an item changed on both sides, or changed on one and deleted on the other, is
  the only question, by its own name. The version both held is a short hash per item in the
  local manifest state, never uploaded. Without one (first sync after the update) nothing
  counts as deleted. Folder members follow their folder and are never asked about. The
  cloud format did not change, so a device on an older version still gets the
  all-or-nothing question on its own side. Tests: `test/k9/sync_item_merge_test.dart`.

### D15. Chat pictures are uploaded although sync means to strip them

- **User sees:** broken images on the second device, slow uploads, and in the
  worst case a chat that cannot sync because it exceeds 30 MB.
- **Trigger:** a chat with inline image data, or finished image blocks from an
  older build.
- **Cause:** `stripImagesFromSession` expects each message to be a map, but
  `ChatSession.toJson()` holds message objects, so every message is skipped
  (`sync_image_stripper.dart:17`, `sync_engine.dart:1437`). The existing test
  passes hand-written maps and never sees this.
- **Fix:** do **not** just make the stripper run. It deletes finished blocks
  outright, and the next pull would then delete them from the original device
  too. First reduce blocks to their instruction with
  `SyncSerialization.normalizeImageGenContent` (written for this, used only by a
  test), and keep local image blocks when a pull updates a chat.
- **Checked:** a real session kept its image path and inline data in the cloud
  file; the same session decoded to maps was stripped.
- **Fixed:** differently from the proposal. Each picture is a cloud file named by its
  content (`chat_pictures/`), uploaded once, before the chat that refers to it, and put
  back on a pull (`SyncChatPictures`). That includes the files of finished image blocks. A
  pull never takes a picture from a message that has one here, so a device on an older
  version cannot remove them. One that is not in the cloud shows a note and is looked
  for on every pull. Unused files go to the cloud's trash after a day, once every chat is
  known not to use them. The stripper is gone.
  Tests: `test/cloud_sync/sync_chat_pictures_test.dart`.

### D16. Pictures made by older builds are missing after a restore

- **User sees:** broken image icons in old chats after moving to a new device.
- **Trigger:** back up a library with chat pictures from before in-chat image
  generation was removed (#6), then restore elsewhere.
- **Cause:** `BackupExporter._writeZip` copies `avatars/`, `gallery/` and
  plugins, but not `generated/` (`backup_exporter.dart:235-282`), which old
  messages still point at.
- **Fix:** add `generated/` to the backup, limited to files a chat refers to.
- **Checked:** read only.
- **Fixed:** as proposed, in `GeneratedPictures`. A stored absolute path is now also found
  when the backup came from another platform, such as a Windows path on a phone.

### D17. "Sync done" appears while conflicts are waiting

- **User sees:** a success message, although the pull stopped on conflicts.
  Auto-sync then stays paused.
- **Trigger:** "Sync" (push, then pull) with a conflict.
- **Cause:** the `full` case in `SyncController.doSync` always returns
  `sync_full_done`; the `pull` case does check for conflicts. Related: "wipe
  cloud data" and "disconnect" ignore the `_operationInProgress` lock
  (`sync_service.dart:317,492`), so either can run during a push.
- **Fix:** use the same conflict message in both cases, and put wipe and
  disconnect behind the lock.
- **Checked:** read only.
- **Fixed:** as proposed. Wipe and disconnect refuse with an error while a sync runs.
  Tests: `test/cloud_sync/sync_operation_lock_test.dart`.

### D18. Sync fails on short network problems instead of retrying

- **User sees:** a failed sync on a weak connection that a retry would fix.
- **Trigger:** a request timeout, a Google Drive rate limit, or a token refused
  before its recorded expiry.
- **Cause:** `SyncQueue._isRetryableError` searches the error text
  (`sync_queue.dart:96-110`). Dio timeouts do not contain the words it looks
  for, Drive reports rate limits as 403, and any three digits starting with 5
  count as a server error. For Dropbox, `_retryOn401` asks for a "valid" token
  again without forcing a refresh (`dropbox_adapter.dart:108-118`), so it
  resends the refused one.
- **Fix:** decide on `DioException.type`, the status code and `Retry-After`.
  Force a refresh after a 401.
- **Checked:** read only.
- **Fixed:** as proposed, in `RetryingCloudAdapter` and `CloudRetryPolicy`: whole cloud
  operations are repeated, each tried at most five times, so a create whose answer got
  lost is found and not made twice. A wait of over a minute ends the sync.
  Tests: `test/cloud_sync/cloud_retry_test.dart`.

### D19. An interrupted pull can leave trackers or folders half empty

- **User sees:** trackers, memory graph rows or folders missing after the app
  was closed during a pull.
- **Trigger:** the app is killed, or a row is rejected, between the delete and
  the last insert.
- **Cause:** these replace data as "delete all, then insert one by one" without
  a transaction: tracker snapshots and values (`sync_engine.dart:1644,1664`),
  character folders and the memory graph
  (`adapters/ext_blocks_sync_stores.dart`, `applyAll` and `applyBySessionId`).
  Character knowledge deletes outside its transaction.
- **Fix:** one transaction per entity, with the parsing done before the delete.
- **Checked:** read only. A later pull normally repairs it, unless this device
  pushes first.
- **Fixed:** as proposed, also for lorebooks, presets and API connections.
  Tests: `test/cloud_sync/pull_replaces_whole_entities_test.dart`.

### D20. A keyless restore can put a key in the wrong profile

- **User sees:** a provider rejects the key, or a key is sent to another
  provider's address.
- **Trigger:** restore a keyless backup holding a list of profiles whose order
  or content differs from the device.
- **Cause:** `BackupSecrets._refill` pairs list items by position
  (`backup_secrets.dart:133-138`).
- **Fix:** pair by `id`, and refill only when the endpoint also matches.
- **Checked:** the helper gave profile B's key to profile A. **Suspected:** that
  a current preference stores such a list. API connections use a table and are
  not affected.
- **Fixed:** as proposed, in `CredentialFilter.refill` and `ConnectionKeys.merge`.

### D21. A crash while saving can leave a broken image

- **User sees:** a blank avatar or gallery image.
- **Trigger:** the app is killed or the disk fills up while an image is written.
- **Cause:** `ImageStorageService` writes straight to the final file
  (`image_storage_service.dart:230,288,329`). Also, `GalleryService` reads,
  changes and writes the whole character
  (`gallery_service.dart:50,80,100`), which `docs/rules/database.md` forbids, so
  an edit at the same moment can be lost; and it names images by millisecond
  (`:32,62`), so two added in the same millisecond share a file. A cut-off PNG
  can raise a RangeError in `_stripPngTextChunks` (`:376`), shown as an unclear
  import failure.
- **Fix:** write to a temp file and rename. Use `CharacterRepo.mutate` and the
  shared id generator. Check bounds in the PNG reader.
- **Checked:** read only.
- **Fixed:** as proposed. Importing a cut-off PNG now says that the file is
  incomplete. Tests: `test/image_write_safety_test.dart`.

### D22. An interrupted upgrade from v0.7.0 stops the app opening its data

- **User sees:** no characters or chats, on every start.
- **Trigger:** update directly from v0.7.0 (schema 79 to 81) and have the app
  killed during the upgrade. v0.8.0 and later (schema 139+) skip these steps.
- **Cause:** drift does not wrap `onUpgrade` in a transaction and the app does
  not either (`app_db.dart:152`). Three steps rename a table to a temporary name
  and cannot run twice (`upgrade_v101_v131.dart:154,335,361`). No copy of the
  database is made before an upgrade. Separately, an older build that opens a
  newer database silently lowers its version number, so the next update runs
  some steps again.
- **Fix:** copy `glaze.db` before an upgrade and keep one copy. Run the upgrade
  in a transaction, or make the three steps repeatable. Refuse to open a
  database from a newer version, with a clear message.
- **Checked:** with the leftover table present, opening failed twice in a row
  with the same SQL error; the same database without it upgraded. A database
  marked 999 was opened and rewritten to 147.
- **Fixed:** the whole upgrade is one transaction, after a single safety copy, and
  five rebuild steps accept what an older version left halfway (two more than found
  here: `studio_config_rows` in v99 and v101). A newer database is refused with a
  message. Older builds already released still lower the version. Tests:
  `test/database_upgrade_safety_test.dart`, `test/library_too_new_app_test.dart`.

### D23. Deleted characters leave files behind, here and in the cloud

- **User sees:** disk and cloud space that never shrinks. Deleted pictures also
  stay in the user's cloud folder.
- **Trigger:** delete a character or persona with sync on.
- **Cause:** the push removes only the entry's JSON (`sync_engine.dart:290`),
  not its avatar or gallery. The receiving device deletes database rows only
  (`sync_engine.dart:1868-1876`), not the avatar, thumbnail or gallery files.
  The SillyTavern, Tavo and old Glaze importers clear 11 tables and leave
  folders, trackers, snapshots and memory graph rows of the old library behind.
- **Fix:** delete the binaries with the entry on both sides, share one cleanup
  between local and synced deletes, and clear every library table on import.
- **Checked:** read only.
- **Fixed (importers only):** `clearLibraryTables` empties every table but the Studio
  presets, which no other app's backup can replace. A new table is covered by default.
- **Fixed (sync):** `SyncDeletedPictures`. Once the deletion is published, the item's
  picture folder goes to the cloud's trash, only when the cloud lists the item as deleted,
  it does not exist here and no other push brings it back. A device that receives the
  deletion removes the avatar, thumbnail and gallery files nothing else shows. Still
  open: single images removed from a gallery stay in the cloud, and deleting a persona
  leaves its avatar file on the device it was deleted on.
  Tests: `test/cloud_sync/sync_deleted_pictures_test.dart`.

### D24. Large libraries: slow sync, slow deletes, memory-heavy backup

- **User sees:** long waits before a sync starts, slow bulk deletes, and
  possible crashes during a backup on a phone.
- **Cause:**
  - every sync reads and hashes the whole library, one query per session for
    each kind of session data (`SyncManifestBuilder.buildLocalManifest`), and
    `isDeleted` decodes its preference list on every call;
  - the export reads 500 rows a page (`backup_exporter.dart:51`), but one
    `chat_sessions` row is a whole chat, so most libraries load all chats at
    once, which the comment there says cannot happen;
  - deleting characters loads the whole character table once per character
    (`character_provider.dart:497`);
  - `chatSessionOpsProvider` decodes every message of every chat to list
    sessions (`chat_session_ops_provider.dart:10`);
  - the database runs in SQLite's default DELETE journal with full sync, which
    is slower for many small writes than WAL.
- **Fix:** page chats by size; check avatar use with one query; list sessions
  with `getAllSessionMetadata`; keep a dirty flag per entity for sync. Try WAL
  separately and measure it, since it adds side files that anything copying
  `glaze.db` must handle.
- **Checked:** the journal mode was read from a test database opened with the
  same options. The rest was read, not measured. Indexes were reviewed and no
  missing one stood out.
- **Fixed (backup and restore):** `BackupTablePager` limits a page to 4 MB as well as 500 rows,
  for every table. One larger chat is still read whole, alone. Restoring a Gokko
  backup writes its rows in batches with the same limits, inside the one restore
  transaction. Test: `test/backup_restore_memory_test.dart`.
- **Fixed (deletes and session list):** avatar use is checked with one query for the
  whole delete, and `chatSessionOpsProvider` reads session metadata. Counted, not
  timed: deleting 10 characters used to read the whole table 10 times more. Tests:
  `test/large_library_reads_test.dart`. The journal mode was not changed.
- **Fixed (sync):** chats without trackers are no longer asked about one by one, and the
  deletion list is decoded once. Measured with 1,500 chats, 300 characters and 5,000
  lorebook entries: preparing a sync went from 408 to 170 ms and from 3,003 queries to 3,
  and 1,000 deletion checks from 528 to 16 ms. The rest is reading and hashing the
  library itself. That stays: a dirty flag would have to be right on every write path.
  Test: `test/k9/sync_large_library_test.dart`.
- **Left:** the Tavo importer reads the whole Tavo database into memory, and
  the old Glaze importer the whole JSON file. Their formats have no smaller unit
  to read, short of a new parser. Both then write chats in small groups.
  The SillyTavern importer already reads and writes one chat at a time.

### D25. Dead code and outdated docs

- `migrateLegacyWindowsPreferences`
  (`windows_preferences_migration.dart:10`) is called only by its test.
- `MigrationService.importGlzBackup` and `migrationServiceProvider`
  (`db_provider.dart:119`) have no caller.
- Also unused: `EmbeddingRepo.getStaleStats`, `LorebookRepo.putFromJson` and
  `createEntryFromCatalog` (test only), `SyncService.incrementMessageCounter`,
  `SyncSerialization.computeImageHash` and `guessImageExt`, `enum EntityType`,
  `SyncConfig.dropboxAppSecret`.
- `docs/ARCHITECTURE.md` says extension presets, their settings and info blocks
  are synced. Only their cloud paths remain; nothing uploads them. It also gives
  schema 131 (it is 147) and says the newer edit wins a conflict (sync is
  three-way now). `docs/WORKFLOW.md` still sends PRs to `hydall/Glaze`.
- **Fix:** remove the code, correct the docs, and decide whether extension
  presets should sync.
- **Fixed (outside sync):** the unused code outside `lib/features/cloud_sync/` is gone
  and the docs are corrected. Extension presets stay unsynced, and the docs say so.
  The unused code inside `cloud_sync` was left to the sync work.

## Fix batches

Batch 1 comes first: each item in it can destroy a whole library or silently
discard someone's work, and most are small.

1. **Stop data loss:** D1, D2, D3, D4, D5. Done.
2. **Backup and import accuracy:** D6, D10, D11, D16, D20.
3. **Sync carries everything:** D7, D8, D9, D12, D13. Done.
4. **Sync holds up when interrupted:** D15, D17, D18, D19, D23. Done.
5. **Storage safety and cleanup:** D21, D22, D25, and the export paging, bulk
   delete and session list parts of D24.
6. **Larger work, one PR each:** D14, and the sync manifest part of D24.

Order inside the plan: do D2 before D12, since D12 relies on errors reaching
the queue. D13 changes stored hashes and D9 changes the profile hash, so ship
both in one release to pay for that once.

## Looked at and dropped

- **Preset covers breaking after a restore:** covers are always stored as PNG,
  so the restored name matches.
- **Absolute gallery paths breaking after a folder move:** paths inside a known
  Gokko or Glaze data folder are rebased when read.
- **A half-finished restore of a Gokko backup:** its tables are replaced in one
  transaction and existing tests cover rollback. Images, preferences and
  plugins are written after it and are not covered.
- **Interrupted pushes:** the notice files in `sync_publication.dart` handle
  them, and existing tests cover it.

## Not checked

- Nothing was run on a real device, in the real app, or against real Dropbox or
  Google Drive. Provider behaviour in D18 comes from the code and general
  knowledge of the APIs.
- iOS, macOS and Linux paths were read only where shared with Windows and
  Android.
- Speed and memory in D24 were not measured on a large library.
- Not read in full: the v51 to v100 and Studio legacy migrations (scanned for
  unsafe steps only), the rewrite, canon and ledger repositories, the Tavo LMDB
  reader, the smaller old-Glaze importers, theme folder sync, and the
  SillyTavern preset and character book converters.
- Restoring while a reply is generating or an automatic push is running may let
  old in-memory values overwrite restored ones. Suspected, not tested.
- The Gokko, SillyTavern, Tavo and old Glaze importers turn foreign keys on
  afterwards, while a normal start leaves them off, so the first session after
  a restore is stricter. No failure was found.
- `flutter analyze` and the full test suite were not run, because no code
  changed.

## Choices made without asking

- Findings that need a rare file or an old version rank below everyday ones,
  even when the damage is total (D5, D22).
- Plugin storage counts as a secret in D6 because the app's own text promises a
  file without keys.
- Bugs in plugin, chat or library screens were left to the sibling audits.

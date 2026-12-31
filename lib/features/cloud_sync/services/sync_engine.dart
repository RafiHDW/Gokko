import 'dart:convert';
import 'dart:math' show max;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../cloud_adapter.dart';
import '../cloud_versions.dart';
import '../sync_models.dart';
import 'folder_sync_scope.dart';
import 'sync_auto_resolver.dart';
import 'sync_binary_asset_syncer.dart';
import 'sync_chat_pictures.dart';
import 'sync_deleted_pictures.dart';
import 'sync_collection_writer.dart';
import 'sync_collections.dart';
import 'sync_conflict.dart';
import 'sync_queue.dart';
import 'sync_gallery_merge.dart';
import 'sync_image_hashes.dart';
import 'sync_landed.dart';
import 'sync_lorebook_links.dart';
import 'sync_manifest.dart';
import 'sync_manifest_parts.dart';
import 'sync_memory_books.dart';
import 'sync_merged_parts.dart';
import 'sync_profile_puller.dart';
import 'sync_publication.dart';
import 'sync_publication_store.dart';
import 'sync_push_plan.dart';
import 'sync_seen_manifest.dart';
import 'sync_serialization.dart';
import 'sync_settings_merge.dart';
import 'synced_settings.dart';
import 'theme_folder_state.dart';
import '../../../core/models/memory_book_codec.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/lorebook.dart';
import '../../../core/models/lorebook_codec.dart';
import '../../../core/models/api_config.dart';
import '../../../core/models/preset.dart';
import '../../../core/models/studio_agent_codec.dart';
import '../../../core/models/studio_preset_codec.dart';
import '../../../core/models/studio_preset_parts.dart';
import '../../../core/services/credentials/connection_keys.dart';
import '../../../core/services/credentials/credential_filter.dart';
import '../../../core/services/usage_stats_ledger.dart';
import '../../../core/application/session_deletion_store.dart';
import '../../../core/application/character_deletion_store.dart';
import '../../../shared/theme/theme_preset_compat.dart';
import '../sync_repo_interfaces.dart';
import '../../settings/app_settings_provider.dart';
import '../../../core/services/credentials/secret_prefs.dart';

export 'sync_publication_store.dart' show SyncPublicationUnknownException;

class SyncProgress {
  final int current;
  final int total;
  final String? message;

  const SyncProgress({this.current = 0, this.total = 0, this.message});

  /// Whether something newer is on its way from the cloud.
  bool get isDownload => total > 0 && (message?.startsWith('Pulling') ?? false);
}

class SyncEngine {
  final CloudAdapter _adapter;
  late final _publications = SyncPublicationStore(_adapter);
  final SyncManifestProvider _manifestBuilder;
  final SyncCharacterStore _characterRepo;
  final SyncChatStore _chatRepo;
  final SyncPersonaStore _personaRepo;
  final SyncPresetStore _presetRepo;
  final SyncApiConfigStore _apiRepo;
  final SyncMemoryBookStore _memoryBookRepo;
  final SyncLorebookStore _lorebookRepo;
  final SyncEmbeddingStore _embeddingRepo;
  final SyncImageStore _imageStorage;
  final SyncThemePresetStore _themePresetRepo;
  final SyncTrackerSnapshotStore _trackerSnapshotStore;
  final SyncTrackerValueStore _trackerValueStore;
  final SyncStudioConfigStore _studioConfigStore;
  final SyncStudioPresetStore? _studioPresetStore;
  final SyncChatSummaryStore? _chatSummaryStore;
  final SyncCharacterFolderStore? _characterFolderStore;
  final SyncFolderStore? _folderStore;
  final SyncMemoryGraphStore? _memoryGraphStore;
  final SyncCharacterKnowledgeStore? _characterKnowledgeStore;
  final SyncReconciliationStateStore? _reconciliationStateStore;
  final SyncSessionLorebookOverlayStore? _sessionLorebookOverlayStore;
  final SessionDeletionStore _sessionDeletionStore;
  final CharacterDeletionStore _characterDeletionStore;
  final Future<void> Function(Set<String>)? _reconcilePulledSessions;
  final int _operationDelayMs;
  final Duration _wipePollInterval;
  final SyncPluginStore? _pluginStore;
  final SyncThemeFolderStore? _themeFolderStore;

  /// Runs what replaces a whole library in one database transaction.
  final Future<void> Function(Future<void> Function() action) _transaction;
  static Future<void> _noTransaction(Future<void> Function() action) =>
      action();

  final SyncQueue _queue = SyncQueue();

  /// What this sync found of the cloud theme folders file: the hash of its
  /// actual content, or a block on a file this device must not overwrite —
  /// one it could not read and has not seen ([blockedBy] is its manifest
  /// entry), or one in a newer format ([newerFormat]; [blockedBy] is its
  /// manifest entry if it has one).
  ({
    String? fileHash,
    bool blocked,
    SyncManifestEntry? blockedBy,
    bool newerFormat,
  })?
  _themeCloud;

  /// Hash of the theme folders payload this push uploaded.
  String? _uploadedThemeFoldersHash;
  late final SyncBinaryAssetSyncer _binarySyncer;
  late final SyncMergedParts _merged;
  late final SyncProfilePuller _profiles;
  late final _chatPictures = SyncChatPictures(
    _adapter,
    _chatRepo,
    _imageStorage,
  );
  late final _deletedPictures = SyncDeletedPictures(
    _adapter,
    _characterRepo,
    _personaRepo,
    _presetRepo,
    _imageStorage,
  );
  late final _partsUpgrade = SyncPartsUpgrade(_adapter, _memoryBookRepo);

  late final _collections = SyncCollections(
    readLocal: (type) => _readLocalEntity(type, type),
    write: SyncCollectionWriter(
      _lorebookRepo,
      _embeddingRepo,
      _apiRepo,
      _presetRepo,
      _themePresetRepo,
      _folderStore,
      _characterFolderStore,
    ).write,
    ownership: () => _themeFolderStore?.ownership(),
    transaction: _transaction,
    includeKeys: () => _includeApiKeys,
  );

  /// For a sync that asks nothing: settings changed on both sides are
  /// combined, a chat that stays keeps what belongs to it, and there is no
  /// pause between files, as the adapter slows down when the cloud asks.
  bool automatic = false;

  /// For a sync that runs often: leaves out the check that every listed file
  /// is still there.
  bool quick = false;

  /// Whether a reply is being written in a chat.
  bool Function(String sessionId)? chatInUse;

  /// Called as soon as a pull has stored a chat, long before it is done with
  /// everything else.
  Future<void> Function(String sessionId)? chatStored;

  int get _delayMs => automatic ? 0 : _operationDelayMs;

  /// Keys of the entries the pulls of this engine changed here.
  final Set<String> changedHere = {};

  /// What this device held when the running pull decided what to replace.
  SyncManifest? _decidedOn;

  final _settings = SyncSettingsMerge();

  late final _landed = SyncLanded((entry) async {
    if (entry.type == 'chat') {
      final chat = await _chatRepo.getById(entry.id);
      return chat == null ? null : SyncLanded.ofChat(chat);
    }
    final data = await _readLocalEntity(entry.type, entry.id);
    return data == null ? null : (await _describe(entry, data)).contentKey;
  });

  /// What [decide] looked at: the hash here of each entry or item it settled.
  final Map<String, String> _settledOn = {};

  /// Collections this pull merges item by item, and the answers for items
  /// changed on both sides.
  final Set<String> _merging = {};
  ItemChoice? Function(String key, String local) _choose = _askUser;
  static ItemChoice? _askUser(String key, String local) => null;
  final List<SyncConflict> _itemConflicts = [];

  /// Whether the last pull left something here that the cloud does not have.
  bool get leftToUpload => _leftToUpload;
  bool _leftToUpload = false;

  /// Pulled entries of which this device kept something of its own. The local
  /// copy is then not the cloud's, and the next push sends it.
  final Set<String> _keptLocal = {};
  bool _includeApiKeys = false;

  /// The last pull of `api_presets` kept connections the cloud does not have.
  /// The local copy is then not the cloud's, and the next push sends them.
  bool _keptConnections = false;

  SyncEngine(
    this._adapter,
    this._manifestBuilder,
    this._characterRepo,
    this._chatRepo,
    this._personaRepo,
    this._presetRepo,
    this._apiRepo,
    this._memoryBookRepo,
    this._lorebookRepo,
    this._embeddingRepo,
    this._imageStorage,
    this._themePresetRepo,
    this._trackerSnapshotStore,
    this._trackerValueStore,
    this._studioConfigStore,
    this._studioPresetStore,
    this._chatSummaryStore,
    this._characterFolderStore,
    this._folderStore,
    this._memoryGraphStore,
    this._characterKnowledgeStore,
    this._sessionDeletionStore,
    this._characterDeletionStore,
    Future<void> Function(LorebookActivations) saveLorebookActivations, [
    this._reconciliationStateStore,
    this._sessionLorebookOverlayStore,
    this._reconcilePulledSessions,
    this._operationDelayMs = 300,
    this._wipePollInterval = const Duration(seconds: 2),
    this._pluginStore,
    this._themeFolderStore,
    this._transaction = _noTransaction,
  ]) {
    _binarySyncer = SyncBinaryAssetSyncer(_adapter, _presetRepo, _imageStorage);
    _merged = SyncMergedParts(
      _adapter,
      _characterRepo,
      _imageStorage,
      saveLorebookActivations,
    );
    _profiles = SyncProfilePuller(
      _characterRepo,
      _personaRepo,
      _binarySyncer,
      _merged,
      _imageStorage,
    );
  }

  Future<void> _loadState(SyncManifest previous) async {
    await _merged.load(previous);
    _chatPictures.load(previous);
    _collections.load(previous);
    _settings.load(previous);
    _decidedOn = null;
    _merging.clear();
    _choose = _askUser;
    _itemConflicts.clear();
    _leftToUpload = false;
  }

  Map<String, dynamic> _saveState(Map<String, dynamic> localState) =>
      _settings.saveInto(
        _collections.saveInto(
          _chatPictures.saveInto(_merged.saveInto(localState)),
        ),
      );

  /// Uploads what changed here since the last sync. An entry whose cloud
  /// copy moved since then is left alone (see [SyncPushPlan]) and counted in
  /// [SyncPushResult.needsPull].
  Future<SyncPushResult> pushEntities({
    required void Function(SyncProgress) onProgress,
    bool? includeApiKeys,
  }) async {
    _includeApiKeys =
        includeApiKeys ??
        SyncSerialization.includeApiKeys(await SharedPreferences.getInstance());
    await _adapter.ensureFolder(cloudBase);
    await _adapter.ensureFolder('$cloudBase/characters');
    await _adapter.ensureFolder('$cloudBase/personas');
    await _adapter.ensureFolder('$cloudBase/chats');
    await _adapter.ensureFolder('$cloudBase/memory_books');
    await _adapter.ensureFolder('$cloudBase/persona_avatars');
    await _adapter.ensureFolder('$cloudBase/preset_images');
    await _adapter.ensureFolder('$cloudBase/tracker_snapshots');
    await _adapter.ensureFolder('$cloudBase/tracker_values');
    await _adapter.ensureFolder('$cloudBase/studio_configs');
    await _adapter.ensureFolder('$cloudBase/studio_presets');
    await _adapter.ensureFolder('$cloudBase/chat_summaries');
    await _adapter.ensureFolder('$cloudBase/memory_graphs');
    await _adapter.ensureFolder('$cloudBase/character_knowledge');
    await _adapter.ensureFolder('$cloudBase/session_lorebook_overlays');
    await _adapter.ensureFolder('$cloudBase/reconciliation_state');
    if (_pluginStore != null) {
      await _adapter.ensureFolder('$cloudBase/plugins');
      if (_includeApiKeys) {
        await _adapter.ensureFolder('$cloudBase/plugin_data');
      }
    }

    onProgress(const SyncProgress(message: 'Building sync manifest...'));
    var known = await _manifestBuilder.readLocalManifest();
    final publications = await _publications.read(allowIncompleteListing: true);
    final listedVersion = _publications.listedVersion;
    final listed = await _withPluginData(publications.manifest);
    known = await _publications.withOwnPublishedBases(
      known,
      publications,
      await _manifestBuilder.getDeviceId(),
    );
    await _mergeCloudReconciliationState(listed, known);
    // Fold the other devices' counters in first, so the upload is the union
    // rather than this device's view alone.
    await _mergeCloudUsageStats(listed);
    await _mergeCloudThemeFolders(listed, known);
    final localManifest = await _manifestBuilder.buildLocalManifest(
      cloudManifest: listed,
    );
    await _rememberLocalFolderScope();
    final (base: previousManifest, cloud: cloudManifest) = await _partsUpgrade
        .align(local: localManifest, base: known, cloud: listed);
    await _loadState(previousManifest);
    _binarySyncer.beginPush();
    _announcedDetails.clear();

    final entries = [
      for (final entry in localManifest.entries.values)
        // Keys were left out of this push only; the manifest follows the
        // switch.
        if (!_staysAway(entry)) entry,
    ];
    final candidatePaths = cloudManifest == null || quick
        ? const <String>[]
        : entries
              .where((entry) {
                if (entry.deleted) return false;
                final cloudEntry = cloudManifest.entries[entry.key];
                return cloudEntry != null &&
                    !cloudEntry.deleted &&
                    cloudEntry.contentKey == entry.contentKey;
              })
              .map((entry) => entry.path)
              .toList();
    final cloudListing = candidatePaths.isEmpty
        ? (paths: <String>{}, foldersWithFiles: <String>{})
        : await _loadCloudFilePathsForEntries(
            candidatePaths,
            onProgress: onProgress,
          );

    final tasks = <Future<void> Function()>[];
    var processed = 0;
    var apiPresetsPushed = false;
    var needsPull = 0;

    // Keys of the entries whose file this push writes.
    final uploading = <String>{};
    // Changes to announce before any file is touched (see [SyncPublication]).
    final announced = <SyncManifestEntry>[];
    void addUpload(SyncManifestEntry entry) {
      if (_isAnnounced(entry.type)) announced.add(entry);
      tasks.add(() async {
        processed++;
        onProgress(
          SyncProgress(
            current: processed,
            total: tasks.length,
            message: 'Pushing ${entry.type}:${entry.id}',
          ),
        );
        if (_unsent.contains(entry.key)) return;
        final inCloud = cloudManifest?.entries[entry.key];
        if (await _pushEntry(
              entry,
              cloudHasFile: inCloud != null && !inCloud.deleted,
            ) &&
            entry.type == 'api_presets') {
          apiPresetsPushed = true;
        }
      });
    }

    // The uploaded manifest starts from what the cloud lists, so entries this
    // push leaves alone (another device's, or newer than this device's copy)
    // stay listed. This device's own manifest records only what it uploaded
    // or found equal; for an entry it skipped it keeps its previous base, so
    // it never claims a version it has not received.
    final uploadedEntries = <String, SyncManifestEntry>{
      ...?cloudManifest?.entries,
    };
    final keptEntries = <String, SyncManifestEntry>{};
    void agreed(SyncManifestEntry entry) {
      // An entry this push leaves in the cloud keeps what is known of it.
      if (keyBearingTypes.contains(entry.type) &&
          !uploading.contains(entry.key)) {
        final known = cloudManifest?.entries[entry.key];
        entry = entry.marked(known?.keyless, device: known?.device);
      }
      uploadedEntries[entry.key] = entry;
      keptEntries[entry.key] = entry;
    }

    void keepBase(String key) {
      final base = previousManifest.entries[key];
      if (base != null) keptEntries[key] = base;
    }

    for (var entry in entries) {
      // While the theme folders file is blocked, the generic folders payload
      // (the K8 mirror of theme rows) is held too: this device has not seen
      // the deletions in that file, so its theme rows must not reach builds
      // that read only the mirror.
      if (_themeCloud?.blocked == true && entry.type == 'folders') continue;
      if (entry.type == 'lorebooks' &&
          (await _lorebookRepo.getAll()).any(LorebookCodec.isDamaged)) {
        debugPrint('[sync] lorebooks not uploaded: one is damaged here');
        keepBase(entry.key);
        continue;
      }
      final cloudEntry = cloudManifest?.entries[entry.key];
      final base = previousManifest.entries[entry.key];

      if (entry.deleted) {
        switch (SyncPushPlan.delete(cloud: cloudEntry, base: base)) {
          case SyncDeleteAction.deleteCloud:
            entry = entry.copyWith(
              updatedAt: max(entry.updatedAt, cloudEntry!.updatedAt + 1),
            );
            agreed(entry);
            announced.add(entry);
            tasks.add(() async {
              processed++;
              onProgress(
                SyncProgress(
                  current: processed,
                  total: tasks.length,
                  message: 'Deleting ${entry.type}:${entry.id}',
                ),
              );
              await SyncSerialization.deleteCloudFileIfExists(_adapter, entry);
            });
          case SyncDeleteAction.keepCloud:
            needsPull++;
            keepBase(entry.key);
          case SyncDeleteAction.nothing:
            if (cloudEntry != null) {
              agreed(cloudEntry);
            } else if (base != null && base.deleted && cloudManifest != null) {
              agreed(base);
            }
        }
        continue;
      }

      // Theme folders: the content read this sync decides, not the listed
      // hash; a file this device may not overwrite is left as it is.
      final themeCloud = _themeCloud;
      if (entry.type == themeFoldersType && themeCloud != null) {
        agreed(entry);
        if (themeCloud.blocked || themeCloud.fileHash == entry.hash) continue;
        addUpload(entry);
        continue;
      }

      // The cloud copy was written without keys, but keys are wanted now.
      // The hashes can still agree (a pull accepted the stripped copy as
      // equal), so the hash alone must not skip the upload.
      // The other way round: a version that did not strip everything wrote the
      // cloud copy, and this device keeps its keys. Replace it even when the
      // content counts as equal. A copy another device made with keys on
      // purpose is left alone, like before.
      final mayHoldKeys =
          !_includeApiKeys &&
          keyBearingTypes.contains(entry.type) &&
          cloudEntry != null &&
          !cloudEntry.deleted &&
          cloudEntry.keyless == null &&
          !(entry.type == 'api_presets' && cloudManifest!.apiKeysIncluded);
      final apiKeysMissing =
          entry.type == 'api_presets' &&
          _includeApiKeys &&
          cloudManifest?.apiKeysIncluded != true;

      // Merge-only aggregates already hold the cloud copy (merged above), so
      // a different hash is this device's addition: two-way, as before.
      var action =
          _isMergeOnly(entry.type) || entry.type == 'reconciliation_state'
          ? (cloudEntry != null &&
                    !cloudEntry.deleted &&
                    cloudEntry.hash == entry.hash
                ? SyncPushAction.equal
                : SyncPushAction.upload)
          : SyncPushPlan.push(local: entry, cloud: cloudEntry, base: base);
      // Generic folders: theme rows in the payload are merged by theme
      // folder sync, so only the rest decides (see [FolderSyncScope]).
      if (action.needsPull && entry.type == 'folders' && cloudEntry != null) {
        final scopes = await _folderScopes(cloudEntry, base);
        if (scopes != null) {
          action =
              SyncPushPlan.pushScoped(
                local: scopes.local,
                cloud: scopes.cloud,
                base: scopes.base,
              ) ??
              action;
        }
      }

      final cloudLive = cloudEntry != null && !cloudEntry.deleted;
      var mergedMoved = false;
      if (SyncMergedParts.handles(entry.type)) {
        var merged = await _merged.localHash(entry);
        if (cloudLive &&
            _merged.lacksBase(cloudEntry) &&
            (merged.isNotEmpty || action == SyncPushAction.upload)) {
          await _merged.readOlderGallery(cloudEntry);
          merged = await _merged.localHash(entry);
        }
        entry = entry.withParts(detail: entry.detail, merged: merged);
        if (cloudLive && !action.needsPull) {
          mergedMoved = _merged.cloudMoved(cloudEntry, merged);
          if (action == SyncPushAction.equal &&
              _merged.mustUpload(cloudEntry, merged)) {
            action = SyncPushAction.upload;
          }
        }
      }

      if (entry.type == 'chat' && cloudLive && !action.needsPull) {
        entry = entry.withParts(
          detail: null,
          merged: _chatPictures.mergedOf(cloudEntry),
        );
        mergedMoved = _chatPictures.cloudMoved(cloudEntry);
        if (action == SyncPushAction.equal &&
            await _chatPictures.mustUpload(cloudEntry)) {
          action = SyncPushAction.upload;
        }
      }

      if (action.needsPull || mergedMoved) {
        // The cloud holds a version this device has not pulled. Uploading
        // would replace it unseen; the next pull applies it or asks.
        needsPull++;
        keepBase(entry.key);
        continue;
      }
      // An upload replaces the cloud version, so it is stamped as newer than
      // it; a peer without a base then sees it as the newer one.
      if (action == SyncPushAction.upload &&
          cloudEntry != null &&
          !cloudEntry.deleted &&
          entry.updatedAt <= cloudEntry.updatedAt) {
        entry = entry.copyWith(
          updatedAt: max(
            DateTime.now().millisecondsSinceEpoch,
            cloudEntry.updatedAt + 1,
          ),
        );
      }
      if (keyBearingTypes.contains(entry.type) &&
          (action == SyncPushAction.upload || mayHoldKeys || apiKeysMissing)) {
        uploading.add(entry.key);
        entry = _asUploaded(entry, localManifest.deviceId);
      }
      agreed(entry);

      // Trust the cloud manifest hash for the skip decision. A fresh folder
      // listing only serves to repair an entry whose file is genuinely missing.
      // Previously, when the listing came back empty or errored, every
      // hash-matching entry was re-uploaded because file existence could not be
      // confirmed — producing a full-cloud re-push with no duplicates. See the
      // empty-body fall-through that this replaces.
      if (action == SyncPushAction.equal && !apiKeysMissing && !mayHoldKeys) {
        final listingVerifiedMissing =
            cloudListing.foldersWithFiles.contains(
              _cloudParentFolder(entry.path),
            ) &&
            !cloudSyncPathExists(cloudListing.paths, entry.path);
        // Listing succeeded and the file is actually absent: repair it.
        if (!listingVerifiedMissing) {
          if (cloudLive && SyncMergedParts.handles(entry.type)) {
            await _merged.agreed(cloudEntry, entry.merged!);
          }
          continue;
        }
        if (keyBearingTypes.contains(entry.type)) {
          uploading.add(entry.key);
          entry = _asUploaded(entry, localManifest.deviceId);
          agreed(entry);
        }
      }
      addUpload(entry);
    }

    // Cloud entries this device does not have locally at all.
    var unlisted = false;
    SyncManifestEntry? ownPluginData;
    for (final cloudEntry
        in cloudManifest?.entries.values ?? const <SyncManifestEntry>[]) {
      if (localManifest.entries.containsKey(cloudEntry.key)) continue;
      if (_isMergeOnly(cloudEntry.type)) continue;
      if (_staysAway(cloudEntry)) {
        // Keys are off here. Plugin data this device uploaded while they were
        // on goes; another device's is not this one's to remove.
        if (cloudEntry.device == localManifest.deviceId) {
          ownPluginData = cloudEntry;
          uploadedEntries.remove(cloudEntry.key);
          unlisted = true;
        }
        continue;
      }
      if (SyncPushPlan.dropAbsent(
        cloud: cloudEntry,
        base: previousManifest.entries[cloudEntry.key],
      )) {
        uploadedEntries.remove(cloudEntry.key);
        unlisted = true;
      }
    }

    onProgress(
      SyncProgress(
        current: 0,
        total: tasks.length,
        message: tasks.isEmpty
            ? 'Nothing to push'
            : 'Pushing ${tasks.length} items...',
      ),
    );

    // Without the notices, the listed manifest may not describe the files:
    // change nothing. Nothing is lost; the next push tries again.
    if (!publications.complete) {
      if (tasks.isNotEmpty || unlisted) {
        throw const SyncPublicationUnknownException();
      }
      return SyncPushResult(uploaded: 0, needsPull: needsPull);
    }

    final ownDeviceId = localManifest.deviceId;
    final earlier = await _publications.ownNotices(publications, ownDeviceId);
    String? noticePath;
    _announcedFingerprints.clear();
    _unsent.clear();
    if (announced.isNotEmpty) {
      final changes = <String, SyncPublicationChange>{};
      for (final entry in announced) {
        if (entry.deleted) {
          changes[entry.key] = SyncPublicationChange(entry, null);
          continue;
        }
        final data = await _readLocalEntity(entry.type, entry.id);
        if (data == null) {
          _unsent.add(entry.key);
          continue;
        }
        final actual = await _describe(entry, data);
        // Accepted hashes can describe a different cloud representation.
        // A forced upload or repair must describe the actual local bytes.
        if (actual.contentKey != entry.contentKey &&
            actual.contentKey != localManifest.acceptedLocalHashes[entry.key] &&
            entry.type != 'api_presets') {
          _unsent.add(entry.key);
          continue;
        }
        agreed(actual);
        final fingerprint = SyncPublication.fingerprint(data);
        _announcedFingerprints[entry.key] = fingerprint;
        _announcedDetails[entry.key] = actual;
        changes[entry.key] = SyncPublicationChange(
          actual,
          fingerprint,
          apiKeysIncluded: entry.type == 'api_presets' ? _includeApiKeys : null,
        );
      }
      // Chat hashes use the repository's metadata projection. Check it once
      // after reading the sessions, without loading their message blobs again.
      if (changes.values.any(
        (c) => c.entry.type == 'chat' && !c.entry.deleted,
      )) {
        final hashes = {
          for (final meta in await _chatRepo.getAllSessionMetadata())
            meta.sessionId: SyncSerialization.computeChatMetadataHash(meta),
        };
        changes.removeWhere((key, change) {
          final entry = change.entry;
          if (entry.type != 'chat' ||
              entry.deleted ||
              hashes[entry.id] == entry.hash) {
            return false;
          }
          _unsent.add(key);
          return true;
        });
      }
      if (changes.isNotEmpty) {
        noticePath = await _publications.announce(
          ownDeviceId,
          earlier,
          changes,
        );
      }
    }

    // Another device may have published while this one was reading. Its files
    // are still untouched here, so the next round can build on them.
    final versions = cloudVersionsOf(_adapter);
    if (tasks.isNotEmpty &&
        versions != null &&
        await versions.versionOf(cloudPath('manifest', 'manifest')) !=
            listedVersion) {
      throw const CloudMovedException();
    }

    await _deletedPictures.announce(announced);
    List<Object>? taskErrors;
    if (tasks.isNotEmpty) {
      final result = await _queue.enqueueAll(
        tasks,
        concurrency: 3,
        delayMs: _delayMs,
      );
      taskErrors = result.errors;
    }

    if (taskErrors != null && taskErrors.isNotEmpty) {
      throw SyncQueueAggregateError(taskErrors);
    }
    // Changed locally after it was announced: not uploaded, so the cloud
    // entry and this device's base stay as they were; the next push sends it.
    for (final key in _unsent) {
      final cloudEntry = cloudManifest?.entries[key];
      if (cloudEntry != null) {
        uploadedEntries[key] = cloudEntry;
      } else {
        uploadedEntries.remove(key);
      }
      keptEntries.remove(key);
      keepBase(key);
    }

    // The manifest describes what was uploaded, even if theme folders changed
    // after the manifest was built.
    final themeKey = entryKey(themeFoldersType, themeFoldersType);
    final uploadedThemeHash = _uploadedThemeFoldersHash;
    final themeEntry = keptEntries[themeKey];
    if (uploadedThemeHash != null && themeEntry != null) {
      final fixed = themeEntry.copyWith(hash: uploadedThemeHash);
      uploadedEntries[themeKey] = fixed;
      keptEntries[themeKey] = fixed;
    }
    final themeBlocked = _themeCloud?.blocked == true;
    final themeBlockedBy = _themeCloud?.blockedBy;

    // A device that has never pulled keeps its first-sync state: a push
    // alone does not mean it has received the cloud library.
    final hasPulled = (previousManifest.lastSync ?? 0) != 0;
    final updatedManifest = localManifest.copyWith(
      version: SyncManifest.currentVersion,
      lastSync: hasPulled || cloudManifest == null
          ? DateTime.now().millisecondsSinceEpoch
          : previousManifest.lastSync,
      // The flag describes the presets file in the cloud. A push that left
      // that file alone must not relabel it — a device with the switch off
      // would otherwise mark another device's keys as absent.
      apiKeysIncluded: apiPresetsPushed
          ? _includeApiKeys
          : cloudManifest?.apiKeysIncluded ?? false,
    );
    // Entries left alone (the blocked theme folders file and the held
    // generic folders payload) keep their cloud entries, so other devices
    // still see what those files hold; this device keeps its own previous
    // entries, so it does not claim to know those files.
    final heldKeys = !themeBlocked
        ? const <String>[]
        : [themeKey, entryKey('folders', 'folders')];
    for (final key in heldKeys) {
      final cloudEntry = key == themeKey
          ? themeBlockedBy
          : cloudManifest?.entries[key];
      final previousEntry = previousManifest.entries[key];
      uploadedEntries.remove(key);
      keptEntries.remove(key);
      if (cloudEntry != null) uploadedEntries[key] = cloudEntry;
      if (previousEntry != null) keptEntries[key] = previousEntry;
    }
    final uploadedManifest = updatedManifest.copyWith(entries: uploadedEntries);
    _chatPictures.finishPush(uploadedManifest);
    await _collections.settle(keptEntries);
    final keptManifest = updatedManifest.copyWith(
      entries: keptEntries,
      localState: _saveState(updatedManifest.localState),
    );
    // Rewriting an equal manifest would send every other device looking for
    // changes that are not there.
    final settled =
        tasks.isEmpty &&
        !unlisted &&
        publications.notices.isEmpty &&
        listed != null &&
        _describesSame(listed, uploadedManifest);
    if (!settled) {
      await _publishManifest(uploadedManifest, listed, listedVersion);
    }
    if (ownPluginData != null) await _deletePluginData(ownPluginData);
    await _manifestBuilder.writeLocalManifest(keptManifest);
    await _publications.removeSettled(
      publications,
      written: noticePath,
      earlier: earlier,
    );
    await _manifestBuilder.clearDeleted({
      for (final entry in localManifest.entries.values)
        if (entry.deleted && uploadedEntries[entry.key]?.deleted != false)
          entry.key,
    });
    await _cleanUp(uploadedManifest, localManifest);
    if (_themeCloud?.newerFormat == true) {
      throw ThemeFolderUpdateRequiredException();
    }
    if (themeBlocked) {
      throw ThemeFolderSyncStateException(
        'The cloud copy of theme folders is missing or damaged, and this '
        'device has not seen its latest version, so it was left alone, and '
        'folder changes from this device wait until it is restored. '
        'Everything else was pushed. Sync the device that last changed theme '
        'folders to restore it.',
      );
    }
    return SyncPushResult(
      uploaded: tasks.length - _unsent.length,
      needsPull: needsPull,
    );
  }

  /// Whether publishing [next] over [listed] would tell nobody anything new.
  static bool _describesSame(SyncManifest listed, SyncManifest next) {
    if (listed.version != next.version ||
        listed.apiKeysIncluded != next.apiKeysIncluded ||
        listed.entries.length != next.entries.length) {
      return false;
    }
    for (final entry in next.entries.values) {
      final there = listed.entries[entry.key];
      if (there == null ||
          there.deleted != entry.deleted ||
          there.contentKey != entry.contentKey ||
          there.merged != entry.merged ||
          there.keyless != entry.keyless ||
          there.device != entry.device) {
        return false;
      }
    }
    return true;
  }

  /// Writes the manifest, unless another device wrote one since [version] was
  /// read: that one lists files this push knows nothing of.
  Future<void> _publishManifest(
    SyncManifest manifest,
    SyncManifest? listed,
    String? version,
  ) async {
    final path = cloudPath('manifest', 'manifest');
    final json = jsonEncode(manifest.toJson(includeLocalState: false));
    final versions = cloudVersionsOf(_adapter);
    if (versions == null) {
      await SyncManifestParts.upload(_adapter, manifest.entries.values);
      await _adapter.upload(path, json);
      return;
    }
    final next = await versions.uploadOver(path, json, expected: version);
    // Only on top of what this device had taken in; anything else in there is
    // still to be pulled.
    if (next != null &&
        (listed == null || version == await SyncSeenManifest.read())) {
      await SyncSeenManifest.write(next);
    }
    await SyncManifestParts.upload(_adapter, manifest.entries.values);
  }

  /// Removes cloud files nothing refers to any more. The push is complete
  /// without it, so a failure only leaves the rest for the next one.
  Future<void> _cleanUp(SyncManifest cloud, SyncManifest local) async {
    try {
      await _deletedPictures.trashAnnounced(_publications.read);
    } catch (e) {
      debugPrint('[sync] deleted pictures clean-up: ${e.runtimeType}');
    }
    if (!_chatPictures.wantsSweep) return;
    try {
      await _chatPictures.sweep(
        cloud: cloud,
        local: local,
        readCloud: _publications.read,
      );
    } catch (e) {
      debugPrint('[sync] chat picture clean-up: ${e.runtimeType}');
    }
    final kept = await _manifestBuilder.readLocalManifest();
    await _manifestBuilder.writeLocalManifest(
      kept.copyWith(localState: _chatPictures.saveInto(kept.localState)),
    );
  }

  Future<({Set<String> paths, Set<String> foldersWithFiles})>
  _loadCloudFilePathsForEntries(
    List<String> entryPaths, {
    required void Function(SyncProgress) onProgress,
  }) async {
    onProgress(const SyncProgress(message: 'Checking cloud files...'));
    final folders = entryPaths.map(_cloudParentFolder).toSet();
    final paths = <String>{};
    final foldersWithFiles = <String>{};
    for (final folder in folders) {
      try {
        final files = await _adapter.listFolder(folder);
        if (files.any((file) => !file.isFolder)) {
          foldersWithFiles.add(folder);
        }
        paths.addAll(
          files
              .where((f) => !f.isFolder)
              .map((f) => normalizeCloudSyncPath(f.path)),
        );
      } catch (e, st) {
        // A failed listing used to silently drop the folder from cloudFilePaths,
        // which collapsed the skip gate and triggered a full re-push. Log it so
        // the cause is visible; the skip logic now trusts the manifest hash
        // regardless of listing success.
        debugPrint('[sync] listFolder failed for "$folder": $e\n$st');
      }
    }
    return (paths: paths, foldersWithFiles: foldersWithFiles);
  }

  String _cloudParentFolder(String path) {
    final slash = path.lastIndexOf('/');
    if (slash <= 0) return cloudBase;
    return path.substring(0, slash);
  }

  Future<void> pullEntities({
    required void Function(SyncProgress) onProgress,
    required void Function(SyncConflict) onConflict,
  }) async {
    await _loadKeyPolicy();
    final publications = await _publications.read();
    final version = _publications.listedVersion;
    var cloudManifest = await _withPluginData(publications.manifest);
    if (cloudManifest == null) return;
    var previousManifest = await _publications.withOwnPublishedBases(
      await _manifestBuilder.readLocalManifest(),
      publications,
      await _manifestBuilder.getDeviceId(),
    );
    await _mergeCloudUsageStats(cloudManifest);
    await _mergeCloudThemeFolders(cloudManifest, previousManifest);
    final localManifest = await _manifestBuilder.buildLocalManifest(
      cloudManifest: cloudManifest,
    );
    await _rememberLocalFolderScope();
    final aligned = await _partsUpgrade.align(
      local: localManifest,
      base: previousManifest,
      cloud: cloudManifest,
    );
    previousManifest = aligned.base;
    cloudManifest = aligned.cloud!;
    await _loadState(previousManifest);

    final entries = cloudManifest.entries.values.toList();
    final conflicts = <SyncConflict>[];
    final pullEntries = <SyncManifestEntry>[];
    final acceptedCloudEntries = <SyncManifestEntry>[];
    // Entries not applied here (local-only edits, conflicts) keep the base
    // they had, so the next push and pull still see who changed what.
    final keptBases = <String, SyncManifestEntry?>{};
    final protectedParents = await _protectedParents(
      localManifest,
      cloudManifest,
      previousManifest,
    );
    _findKeptChats(
      protectedParents,
      localManifest,
      cloudManifest,
      previousManifest,
    );

    for (final cloudEntry in entries) {
      // Already merged above; never a conflict, never pulled over local.
      if (_isMergeOnly(cloudEntry.type)) continue;
      if (_staysAway(cloudEntry)) continue;
      final localEntry = localManifest.entries[cloudEntry.key];
      final previouslyAccepted = previousManifest.entries[cloudEntry.key];

      if (_isAlreadyCurrentOrAccepted(
        cloudEntry,
        localEntry,
        previouslyAccepted,
      )) {
        if (cloudEntry.deleted) acceptedCloudEntries.add(cloudEntry);
        continue;
      }

      // Never synced here: an empty local copy (a fresh install's empty
      // collections) takes the cloud copy without asking. One that holds
      // data is never replaced unasked; [SyncPushPlan.pull] makes it a
      // conflict unless it equals the cloud copy.
      final localHoldsData = await _holdsLocalDataWithoutBase(
        localEntry,
        previouslyAccepted,
      );
      if (localEntry != null &&
          !localEntry.deleted &&
          !localHoldsData &&
          !cloudEntry.deleted) {
        pullEntries.add(cloudEntry);
        continue;
      }

      // This aggregate is merge-only, but validating it reads the owning chat.
      // Defer the merge until the ordered pull phase has applied that chat.
      if (cloudEntry.type == 'reconciliation_state') {
        pullEntries.add(cloudEntry);
        continue;
      }

      if (await _entriesSemanticallyEqual(
        cloudEntry,
        localEntry,
        cloudManifest,
      )) {
        acceptedCloudEntries.add(cloudEntry);
        continue;
      }

      final action = await _pullAction(
        protectedParents,
        localEntry,
        cloudEntry,
        previouslyAccepted,
        localHoldsData,
      );
      if (action == SyncPullAction.current) continue;
      if (action == SyncPullAction.adoptCloudBase) {
        keptBases[cloudEntry.key] = cloudEntry;
        continue;
      }
      if (action == SyncPullAction.keepLocal) {
        keptBases[cloudEntry.key] = previouslyAccepted;
        continue;
      }
      if (action == SyncPullAction.conflict &&
          (_mergesByItem(localEntry, cloudEntry) ||
              _mergesSettings(localEntry, cloudEntry))) {
        _merging.add(cloudEntry.key);
        pullEntries.add(cloudEntry);
        continue;
      }
      if (action == SyncPullAction.conflict) {
        keptBases[cloudEntry.key] = previouslyAccepted;
        final localData = await _readLocalEntity(
          cloudEntry.type,
          cloudEntry.id,
        );
        String? characterName;
        if (cloudEntry.type == 'chat') {
          final charId = localData?['characterId'] as String?;
          if (charId != null) {
            final character = await _characterRepo.getById(charId);
            characterName = character?.name;
          }
        }
        final name = SyncConflictDetector.getConflictName(
          cloudEntry.type,
          localData,
          null,
          cloudEntry.id,
          characterName: characterName,
        );
        conflicts.add(
          SyncConflict(
            key: cloudEntry.key,
            type: cloudEntry.type,
            id: cloudEntry.id,
            localEntry: localEntry!,
            cloudEntry: cloudEntry,
            name: name,
          ),
        );
        continue;
      }

      pullEntries.add(cloudEntry);
    }

    for (final c in conflicts) {
      onConflict(c);
    }

    final foldEntries = await _entriesToFold(
      cloudManifest,
      localManifest,
      pullEntries,
    );
    if (pullEntries.isNotEmpty || foldEntries.isNotEmpty) {
      try {
        await _applyPullEntries(
          pullEntries,
          localManifest,
          previousManifest,
          cloudManifest,
          onProgress,
          acceptedCloudEntries: acceptedCloudEntries,
          keptBases: keptBases,
          foldEntries: foldEntries,
        );
      } finally {
        // The conflicts are shown even when some items did not arrive, so
        // resolving them must work.
        _itemConflicts.forEach(onConflict);
        if (conflicts.isNotEmpty || _itemConflicts.isNotEmpty) {
          await _saveCloudManifestForPendingPull(cloudManifest);
        }
      }
    } else if (conflicts.isEmpty) {
      onProgress(
        const SyncProgress(current: 0, total: 0, message: 'Nothing to pull'),
      );
      await _finalizePull(
        localManifest,
        cloudManifest,
        acceptedCloudEntries: acceptedCloudEntries,
        keptBases: keptBases,
      );
    } else {
      await _saveCloudManifestForPendingPull(cloudManifest);
    }
    if (version != null && conflicts.isEmpty && _itemConflicts.isEmpty) {
      await SyncSeenManifest.write(version);
    }
  }

  /// Whether the items of this collection can be combined one by one.
  static bool _mergesByItem(
    SyncManifestEntry? local,
    SyncManifestEntry cloud,
  ) =>
      SyncCollections.handles(cloud.type) &&
      !cloud.deleted &&
      local != null &&
      !local.deleted;

  /// Decides [conflicts] the way [SyncAutoResolver] does, copies included.
  /// The answers count once [applyPendingPull] has them.
  Future<AutoResolution> decide(List<SyncConflict> conflicts) async {
    await _loadKeyPolicy();
    await _loadState(await _manifestBuilder.readLocalManifest());
    _settledOn
      ..clear()
      ..addAll({for (final c in conflicts) c.key: c.localEntry.contentKey});
    final settled = await SyncAutoResolver(
      adapter: _adapter,
      chats: _chatRepo,
      characters: _characterRepo,
      personas: _personaRepo,
      memoryBooks: _memoryBookRepo,
      lorebooks: _lorebookRepo,
      presets: _presetRepo,
      themes: _themePresetRepo,
      studioPresets: _studioPresetStore,
      plugins: _pluginStore,
      binaries: _binarySyncer,
      images: _imageStorage,
      readLocal: _readLocalEntity,
      chatOf: _chatPictures.read,
    ).settle(conflicts);
    changedHere.addAll(settled.written);
    for (final key in settled.written) {
      if (key.startsWith('chat:')) {
        await chatStored?.call(key.substring('chat:'.length));
      }
    }
    return settled;
  }

  /// Whether [local] is still what [decide] settled [key] on. The user can
  /// have gone on with it since, and then it is decided again.
  bool _stillSettled(String key, String local) =>
      (_settledOn[key] ?? local) == local;

  /// Whether settings changed on both sides are combined one by one.
  bool _mergesSettings(SyncManifestEntry? local, SyncManifestEntry cloud) =>
      automatic &&
      cloud.type == 'local_storage' &&
      !cloud.deleted &&
      local != null &&
      !local.deleted;

  Future<void> applyPendingPull({
    required void Function(SyncProgress) onProgress,
    List<String>? resolvedAsCloud,
    bool pushLocalChanges = false,
  }) async {
    await _loadKeyPolicy();
    var cloudManifest =
        await _loadCloudManifestForPendingPull() ??
        await _withPluginData((await _publications.read()).manifest);
    if (cloudManifest == null) return;
    var previousManifest = await _manifestBuilder.readLocalManifest();
    await _mergeCloudUsageStats(cloudManifest);
    await _mergeCloudThemeFolders(cloudManifest, previousManifest);
    final localManifest = await _manifestBuilder.buildLocalManifest(
      cloudManifest: cloudManifest,
    );
    await _rememberLocalFolderScope();
    final aligned = await _partsUpgrade.align(
      local: localManifest,
      base: previousManifest,
      cloud: cloudManifest,
    );
    previousManifest = aligned.base;
    cloudManifest = aligned.cloud!;
    await _loadState(previousManifest);
    _choose = (key, local) => resolvedAsCloud?.contains(key) ?? false
        ? (_stillSettled(key, local) ? ItemChoice.cloud : null)
        : pushLocalChanges
        ? ItemChoice.local
        : null;

    final pullEntries = <SyncManifestEntry>[];
    final acceptedCloudEntries = <SyncManifestEntry>[];
    final keptBases = <String, SyncManifestEntry?>{};
    final protectedParents = await _protectedParents(
      localManifest,
      cloudManifest,
      previousManifest,
    );
    _findKeptChats(
      protectedParents,
      localManifest,
      cloudManifest,
      previousManifest,
    );

    for (final cloudEntry in cloudManifest.entries.values) {
      if (_isMergeOnly(cloudEntry.type)) continue;
      if (_staysAway(cloudEntry)) continue;
      final localEntry = localManifest.entries[cloudEntry.key];
      final previouslyAccepted = previousManifest.entries[cloudEntry.key];
      if (_isAlreadyCurrentOrAccepted(
        cloudEntry,
        localEntry,
        previouslyAccepted,
      )) {
        if (cloudEntry.deleted) acceptedCloudEntries.add(cloudEntry);
        continue;
      }
      if (cloudEntry.type == 'reconciliation_state') {
        pullEntries.add(cloudEntry);
        continue;
      }
      if (await _entriesSemanticallyEqual(
        cloudEntry,
        localEntry,
        cloudManifest,
      )) {
        acceptedCloudEntries.add(cloudEntry);
        continue;
      }
      final action = await _pullAction(
        protectedParents,
        localEntry,
        cloudEntry,
        previouslyAccepted,
        await _holdsLocalDataWithoutBase(localEntry, previouslyAccepted),
      );
      if (action == SyncPullAction.current) continue;
      if (action == SyncPullAction.adoptCloudBase) {
        keptBases[cloudEntry.key] = cloudEntry;
        continue;
      }
      if (action == SyncPullAction.keepLocal) {
        keptBases[cloudEntry.key] = previouslyAccepted;
        continue;
      }
      if (action == SyncPullAction.conflict &&
          (_mergesByItem(localEntry, cloudEntry) ||
              _mergesSettings(localEntry, cloudEntry))) {
        _merging.add(cloudEntry.key);
        pullEntries.add(cloudEntry);
        continue;
      }
      if (action == SyncPullAction.conflict) {
        if (resolvedAsCloud != null &&
            resolvedAsCloud.contains(cloudEntry.key)) {
          if (_stillSettled(cloudEntry.key, localEntry?.contentKey ?? '')) {
            pullEntries.add(cloudEntry);
          } else {
            keptBases[cloudEntry.key] = previouslyAccepted;
          }
        } else {
          // Kept here by the user: the base becomes the cloud version they
          // saw and declined, so the push uploads this device's copy over
          // exactly that version and the pull stops asking. Unresolved, the
          // old base stays and the conflict comes back.
          keptBases[cloudEntry.key] = pushLocalChanges
              ? cloudEntry
              : previouslyAccepted;
        }
        continue;
      }
      pullEntries.add(cloudEntry);
    }

    // A per-row choice to keep a child cannot coexist with deleting its
    // parent. Reject the batch before either cascade starts, in either order.
    if (keptBases.isNotEmpty && pullEntries.any((entry) => entry.deleted)) {
      final retainedParents = await _protectedParents(
        localManifest,
        cloudManifest,
        previousManifest,
        retainedKeys: keptBases.keys.toSet(),
      );
      if (pullEntries.any(
        (entry) => entry.deleted && retainedParents.contains(entry.key),
      )) {
        throw StateError(
          'A deletion would remove data you chose to keep. '
          'Pull again and keep the parent or delete both.',
        );
      }
    }

    final foldEntries = await _entriesToFold(
      cloudManifest,
      localManifest,
      pullEntries,
    );
    if (pullEntries.isNotEmpty || foldEntries.isNotEmpty) {
      await _applyPullEntries(
        pullEntries,
        localManifest,
        previousManifest,
        cloudManifest,
        onProgress,
        acceptedCloudEntries: acceptedCloudEntries,
        keptBases: keptBases,
        foldEntries: foldEntries,
      );
    } else {
      onProgress(
        const SyncProgress(current: 0, total: 0, message: 'Nothing to pull'),
      );
      await _finalizePull(
        localManifest,
        cloudManifest,
        acceptedCloudEntries: acceptedCloudEntries,
        keptBases: keptBases,
      );
    }

    // A local conflict winner must become cloud truth immediately. In
    // particular, this preserves additive local entities (such as Loom
    // presets) absent from an older cloud manifest.
    if (pushLocalChanges) {
      await pushEntities(onProgress: onProgress);
    }

    await _clearPendingPullManifest();
  }

  /// Applies [pullEntries] and records the ones that arrived as synced. An
  /// entry that could not be downloaded or applied keeps the base it had, so
  /// the next pull tries again and no push replaces or unlists the cloud
  /// version this device never received. Throws [SyncPullIncompleteException]
  /// at the end when there were such entries.
  Future<void> _applyPullEntries(
    List<SyncManifestEntry> pullEntries,
    SyncManifest localManifest,
    SyncManifest previousManifest,
    SyncManifest cloudManifest,
    void Function(SyncProgress) onProgress, {
    List<SyncManifestEntry> acceptedCloudEntries = const [],
    Map<String, SyncManifestEntry?> keptBases = const {},
    List<SyncManifestEntry> foldEntries = const [],
  }) async {
    final total = pullEntries.length + foldEntries.length;
    _decidedOn = localManifest;
    _keptLocal.clear();
    _landed.clear();
    _profiles.beginPull(pullEntries);
    final appliedEntries = <SyncManifestEntry>[];
    final errors = <SyncManifestEntry, Object>{};
    var processed = 0;
    final primaryEntries = pullEntries
        .where(
          (entry) =>
              entry.type != 'session_lorebook_overlays' &&
              entry.type != 'reconciliation_state' &&
              entry.type != pluginDataType,
        )
        .toList(growable: false);
    final overlayEntries = pullEntries
        .where((entry) => entry.type == 'session_lorebook_overlays')
        .toList(growable: false);
    final reconciliationEntries = pullEntries
        .where((entry) => entry.type == 'reconciliation_state')
        .toList(growable: false);

    Future<void> applyEntries(
      List<SyncManifestEntry> entries, {
      bool foldOnly = false,
    }) async {
      final tasks = <Future<void> Function()>[];
      for (final entry in entries) {
        tasks.add(() async {
          processed++;
          onProgress(
            SyncProgress(
              current: processed,
              total: total,
              message: 'Pulling ${entry.type}:${entry.id}',
            ),
          );
          final SyncManifestEntry applied;
          try {
            if (foldOnly) {
              await _foldEntry(entry);
              changedHere.add(entry.key);
              errors.remove(entry);
              return;
            }
            applied = await _pullEntry(entry);
            if (!entry.deleted) await _landed.stored(entry);
            changedHere.add(entry.key);
            if (entry.type == 'chat') await chatStored?.call(entry.id);
          } catch (e) {
            errors[entry] = e;
            rethrow;
          }
          // The queue may have needed more than one try.
          errors.remove(entry);
          // Part of it still waits for an answer.
          if (_itemConflicts.any((c) => c.type == entry.type)) return;
          appliedEntries.add(applied);
        });
      }
      if (tasks.isEmpty) return;
      await _queue.enqueueAll(tasks, concurrency: 3, delayMs: _delayMs);
    }

    onProgress(
      SyncProgress(
        current: 0,
        total: total,
        message: 'Pulling $total items...',
      ),
    );

    // Both dependent aggregates validate against chats/base lorebooks. Apply
    // primary entities first, current lore projections second, and immutable
    // reconciliation provenance last.
    await applyEntries(primaryEntries);
    await applyEntries(foldEntries, foldOnly: true);
    await _profiles.retryMissingImages();
    await _merged.finishColumns(
      listed: {
        for (final e in cloudManifest.entries.values)
          if (!e.deleted) e.key,
      },
      chatIds: _chatIds,
    );
    // Goes to plugins that are installed, and both write the registry.
    if (!errors.keys.any((e) => e.type == 'plugins')) {
      await applyEntries([
        for (final entry in pullEntries)
          if (entry.type == pluginDataType) entry,
      ]);
    }
    final touched = [
      for (final entry in appliedEntries)
        if (entry.type == 'chat' ||
            entry.type == 'tracker_snapshot' ||
            entry.type == 'tracker_value')
          entry,
    ];
    final reconcile = _reconcilePulledSessions;
    if (touched.isNotEmpty && reconcile != null) {
      await _landed.except(
        touched,
        () => reconcile({for (final entry in touched) entry.id}),
      );
    }

    // One applied over a session that did not fully arrive could be cut down
    // to fit the old one, so it waits for the next pull.
    final incomplete = {for (final entry in errors.keys) entry.id};
    final lorebooksMissing = errors.keys.any((e) => e.type == 'lorebooks');
    bool waits(SyncManifestEntry entry) =>
        incomplete.contains(entry.id) ||
        (lorebooksMissing && entry.type == 'session_lorebook_overlays');
    await applyEntries(overlayEntries.where((e) => !waits(e)).toList());
    await applyEntries(reconciliationEntries.where((e) => !waits(e)).toList());

    final appliedKeys = {for (final entry in appliedEntries) entry.key};
    await _finalizePull(
      localManifest,
      cloudManifest,
      acceptedCloudEntries: [...acceptedCloudEntries, ...appliedEntries],
      keptBases: {
        ...keptBases,
        for (final entry in pullEntries)
          if (!appliedKeys.contains(entry.key))
            entry.key: previousManifest.entries[entry.key],
      },
    );
    if (errors.isNotEmpty) throw SyncPullIncompleteException(errors);
  }

  Future<Set<String>> _chatIds() async => {
    for (final s in await _chatRepo.getAllSessionMetadata()) s.sessionId,
  };

  /// Entries this pull leaves as they are here (equal, edited here or in
  /// conflict) but whose gallery or links moved in the cloud.
  Future<List<SyncManifestEntry>> _entriesToFold(
    SyncManifest cloud,
    SyncManifest local,
    List<SyncManifestEntry> pulling,
  ) async {
    final pulled = {for (final e in pulling) e.key};
    final out = <SyncManifestEntry>[];
    for (final entry in cloud.entries.values) {
      if (entry.deleted ||
          pulled.contains(entry.key) ||
          (local.entries[entry.key]?.deleted ?? true)) {
        continue;
      }
      if (entry.type == 'chat' && _chatPictures.cloudMoved(entry)) {
        out.add(entry);
      }
      if (!SyncMergedParts.handles(entry.type)) continue;
      final merged = await _merged.localHash(entry);
      if (_merged.cloudMoved(entry, merged)) {
        out.add(entry);
      } else {
        await _merged.agreed(entry, merged);
      }
    }
    return out;
  }

  Future<void> _foldEntry(SyncManifestEntry entry) async {
    if (entry.type == 'chat') return _chatPictures.fold(entry);
    final cloud = await SyncSerialization.readRequiredCloudEntity(
      _adapter,
      entry,
    );
    if (entry.type == 'character') {
      await _profiles.foldGallery(entry, cloud);
    } else if (cloud[lorebookLinksKey] is Map) {
      await _merged.foldLinks(entry, cloud, const []);
    }
  }

  Future<void> _finalizePull(
    SyncManifest localManifest,
    SyncManifest cloudManifest, {
    List<SyncManifestEntry> acceptedCloudEntries = const [],
    Map<String, SyncManifestEntry?> keptBases = const {},
  }) async {
    await _chatPictures.retryMissing();
    final rebuilt = await _manifestBuilder.buildLocalManifest(
      cloudManifest: cloudManifest,
      applyAcceptedHashes: false,
    );
    final entries = Map<String, SyncManifestEntry>.from(rebuilt.entries);
    final previous = await _manifestBuilder.readLocalManifest();
    final acceptedLocalHashes = <String, String>{};

    for (final accepted in localManifest.acceptedLocalHashes.entries) {
      final rebuiltEntry = rebuilt.entries[accepted.key];
      final baselineEntry = localManifest.entries[accepted.key];
      if (rebuiltEntry == null ||
          baselineEntry == null ||
          rebuiltEntry.contentKey != accepted.value) {
        continue;
      }
      entries[accepted.key] = baselineEntry;
      acceptedLocalHashes[accepted.key] = accepted.value;
    }
    for (final entry in acceptedCloudEntries) {
      final rebuiltEntry = rebuilt.entries[entry.key];
      entries[entry.key] = entry;
      if (rebuiltEntry != null &&
          !(entry.type == 'api_presets' && _keptConnections) &&
          !_keptLocal.contains(entry.key) &&
          rebuiltEntry.deleted == entry.deleted &&
          rebuiltEntry.contentKey != entry.contentKey &&
          !await _landed.changedSince(entry)) {
        acceptedLocalHashes[entry.key] = rebuiltEntry.contentKey;
      } else {
        acceptedLocalHashes.remove(entry.key);
      }
    }
    // Equal when the pull began, and changed here since: what both sides
    // agreed on is the cloud's version, or the change would never go up.
    for (final entry in rebuilt.entries.values) {
      final cloud = cloudManifest.entries[entry.key];
      if (cloud == null ||
          cloud.deleted ||
          _isMergeOnly(entry.type) ||
          entry.type == 'reconciliation_state' ||
          entry.contentKey == cloud.contentKey && !entry.deleted ||
          !identical(entries[entry.key], entry)) {
        continue;
      }
      final before = localManifest.entries[entry.key];
      if (before != null &&
          !before.deleted &&
          before.contentKey == cloud.contentKey) {
        entries[entry.key] = cloud;
        _leftToUpload = true;
      }
    }
    // A local-only item has no agreed cloud version. Recording it as synced
    // could let a later upload from another device replace it without asking.
    entries.removeWhere(
      (key, entry) =>
          _isAnnounced(entry.type) &&
          !cloudManifest.entries.containsKey(key) &&
          previous.entries[key]?.deleted != true,
    );
    acceptedLocalHashes.removeWhere((key, _) => !entries.containsKey(key));

    // Not applied on this pull: the local copy is not the cloud's, so the
    // recorded base must stay what both sides last agreed on (or none).
    for (final kept in keptBases.entries) {
      acceptedLocalHashes.remove(kept.key);
      final base = kept.value;
      if (base == null) {
        entries.remove(kept.key);
      } else {
        entries[kept.key] = base;
      }
    }
    await _collections.settle(entries);
    await _manifestBuilder.writeLocalManifest(
      rebuilt.copyWith(
        createdAt: cloudManifest.createdAt != 0
            ? cloudManifest.createdAt
            : rebuilt.createdAt,
        lastSync: DateTime.now().millisecondsSinceEpoch,
        entries: entries,
        acceptedLocalHashes: acceptedLocalHashes,
        localState: _saveState(rebuilt.localState),
      ),
    );
    await _manifestBuilder.clearDeleted({
      for (final entry in localManifest.entries.values)
        if (entry.deleted &&
            !keptBases.containsKey(entry.key) &&
            cloudManifest.entries.containsKey(entry.key))
          entry.key,
    });
  }

  bool _isAlreadyCurrentOrAccepted(
    SyncManifestEntry cloudEntry,
    SyncManifestEntry? localEntry,
    SyncManifestEntry? previouslyAccepted,
  ) {
    if (cloudEntry.contentKey == localEntry?.contentKey &&
        cloudEntry.deleted == localEntry?.deleted) {
      return true;
    }
    return (cloudEntry.type == 'reconciliation_state' ||
            cloudEntry.type == 'session_lorebook_overlays') &&
        cloudEntry.hash == previouslyAccepted?.hash &&
        cloudEntry.deleted == previouslyAccepted?.deleted;
  }

  static const _pendingManifestKey = 'gz_sync_pending_pull_manifest';

  Future<void> _saveCloudManifestForPendingPull(SyncManifest manifest) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingManifestKey, jsonEncode(manifest.toJson()));
  }

  Future<SyncManifest?> _loadCloudManifestForPendingPull() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingManifestKey);
    if (raw == null) return null;
    try {
      return SyncManifest.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> _clearPendingPullManifest() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_pendingManifestKey);
  }

  Future<void> resolveConflict(SyncConflict conflict, String choice) async {
    await _loadKeyPolicy();
    await _loadState(await _manifestBuilder.readLocalManifest());
    if (conflict.item case final item?) {
      return _resolveItem(conflict, item, choice);
    }
    var agreedEntry = conflict.cloudEntry;
    if (choice == 'cloud') {
      // A parent deletion must wait for all dependent conflict decisions.
      if (conflict.type == 'session_lorebook_overlays' ||
          (conflict.cloudEntry.deleted &&
              (conflict.type == 'character' || conflict.type == 'chat'))) {
        return;
      }
      _keptLocal.clear();
      _profiles.beginPull([conflict.cloudEntry]);
      agreedEntry = await _pullEntry(conflict.cloudEntry);
      await _merged.finishColumns(chatIds: _chatIds);
    }

    // Only this entry's base changes; every other entry keeps the base it
    // has, or pending local edits elsewhere would look already synced.
    final previous = await _manifestBuilder.readLocalManifest();
    final updatedEntries = Map<String, SyncManifestEntry>.from(
      previous.entries,
    );
    final acceptedLocalHashes = Map<String, String>.from(
      previous.acceptedLocalHashes,
    )..remove(conflict.key);
    // Either way the base becomes the cloud version the user saw. Kept as
    // cloud, local now holds it, so the conflict does not reappear. Kept
    // here, local differs from that base while the cloud does not, so the
    // next push uploads this copy and the next pull leaves it alone, unless
    // the cloud moves again, which is a new conflict.
    updatedEntries[conflict.key] = agreedEntry;
    if (choice == 'cloud') {
      final rebuilt = await _manifestBuilder.buildLocalManifest(
        applyAcceptedHashes: false,
      );
      final localHash = rebuilt.entries[conflict.key]?.contentKey;
      if (localHash != null &&
          !(conflict.type == 'api_presets' && _keptConnections) &&
          !_keptLocal.contains(conflict.key) &&
          !agreedEntry.deleted &&
          localHash != agreedEntry.contentKey) {
        acceptedLocalHashes[conflict.key] = localHash;
      }
    }

    await _manifestBuilder.writeLocalManifest(
      previous.copyWith(
        entries: updatedEntries,
        acceptedLocalHashes: acceptedLocalHashes,
        localState: _saveState(previous.localState),
      ),
    );
  }

  /// Settles one item of a collection. The collection keeps its base until the
  /// pull that follows the last answer.
  Future<void> _resolveItem(
    SyncConflict conflict,
    String item,
    String choice,
  ) async {
    if (choice == 'cloud') {
      final listed = (await _loadCloudManifestForPendingPull())
          ?.entries[entryKey(conflict.type, conflict.id)];
      _choose = (key, _) => key == conflict.key ? ItemChoice.cloud : null;
      await _mergeCollection(
        listed ??
            SyncManifestEntry(
              type: conflict.type,
              id: conflict.id,
              path: conflict.cloudEntry.path,
              updatedAt: 0,
              hash: '',
            ),
        resolving: true,
      );
    } else {
      _collections.keepLocal(conflict.type, item);
    }
    final previous = await _manifestBuilder.readLocalManifest();
    await _manifestBuilder.writeLocalManifest(
      previous.copyWith(localState: _saveState(previous.localState)),
    );
  }

  /// Combines a collection that changed on both sides, item by item.
  Future<void> _mergeCollection(
    SyncManifestEntry entry, {
    bool resolving = false,
  }) async {
    final cloud = await SyncSerialization.readRequiredCloudEntity(
      _adapter,
      entry,
    );
    // Before the presets, as in [_pullEntry].
    final covers = entry.type == 'theme_presets'
        ? await _binarySyncer.fetchPresetImages([
            for (final item in _itemsOf(cloud)) Preset.fromJson(item),
          ])
        : const <String, String>{};
    final result = await _collections.merge(
      entry,
      cloud,
      choose: _choose,
      resolving: resolving,
    );
    if (covers.isNotEmpty) await _binarySyncer.movePresetImages(covers);
    if (entry.type == 'lorebooks' && !resolving) {
      await _merged.foldLinks(entry, cloud, await _booksForLinks(cloud));
    }
    _itemConflicts
      ..removeWhere((c) => c.type == entry.type)
      ..addAll(result.conflicts);
    if (result.keptLocal) {
      _keptLocal.add(entry.key);
      _leftToUpload = true;
    }
  }

  /// The books here after a merge. An older version's file names one link on
  /// each of its books; the ones only this device has add none.
  Future<List<Lorebook>> _booksForLinks(Map<String, dynamic> cloud) async {
    final there = {
      for (final book in _itemsOf(cloud).map(LorebookCodec.decodeBook))
        book.id: book,
    };
    return [
      for (final book in await _lorebookRepo.getAll())
        there[book.id] ??
            book.copyWith(activationScope: 'global', activationTargetId: null),
    ];
  }

  Future<void> wipeCloudData({
    required void Function(SyncProgress) onProgress,
  }) async {
    onProgress(const SyncProgress(message: 'Deleting cloud data...'));
    try {
      await _adapter.deleteFolder(cloudBase);
    } on CloudFileNotFoundException {
      // Nothing to wipe.
    } catch (e) {
      final msg = e.toString();
      if (!msg.contains('not_found') && !msg.contains('path_not_found')) {
        rethrow;
      }
    }

    onProgress(const SyncProgress(message: 'Waiting for cloud to finalize...'));
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(_wipePollInterval);
      try {
        final files = await _adapter.listFolder(cloudBase);
        if (files.isEmpty) break;
      } catch (_) {
        break;
      }
    }

    onProgress(const SyncProgress(message: 'Recreating cloud folder...'));
    await _adapter.invalidateFolderCache();
    try {
      await _adapter.ensureFolder(cloudBase);
    } catch (_) {}
  }

  String _payloadHash(SyncManifestEntry entry, Map<String, dynamic> data) =>
      switch (entry.type) {
        'character' ||
        'persona' => SyncManifestBuilder.profileHash(data, _imageStorage),
        'chat' => entry.hash, // Checked in bulk against session metadata.
        'memory_book' => SyncSerialization.computeMemoryBookHash(data),
        'studio_config' => SyncSerialization.computeStudioConfigHash(data),
        'studio_preset' => SyncSerialization.computeSyncHash(
          {...data}..remove(StudioPresetParts.key),
        ),
        'lorebooks' ||
        'api_presets' ||
        'theme_presets' ||
        'ui_themes' => SyncSerialization.computeSyncHash(data['items']),
        'plugins' || pluginDataType => SyncSerialization.computeSyncHash(
          {...data}
            ..remove('__singleton')
            ..remove('__device'),
        ),
        _ => SyncSerialization.computeSyncHash(data),
      };

  /// [entry] with the hashes of [data], the payload about to be uploaded.
  Future<SyncManifestEntry> _describe(
    SyncManifestEntry entry,
    Map<String, dynamic> data,
  ) async => entry
      .copyWith(hash: _payloadHash(entry, data))
      .withParts(
        detail: switch (entry.type) {
          'character' || 'persona' => await SyncImageHashes(
            _imageStorage,
          ).of(data['avatarPath'] as String?),
          'memory_book' => SyncSerialization.memorySettingsHash(
            data['settings'],
          ),
          _ => null,
        },
        merged: switch (entry.type) {
          'character' => GalleryMerge.hashOf(
            GalleryMerge.parse(data['gallery']).map((e) => e.id),
          ),
          'lorebooks' => LorebookLinks.hashOf(
            LorebookLinks.parse(data[lorebookLinksKey]),
          ),
          'chat' => SyncChatPictures.hashOf(data),
          _ => null,
        },
      );

  Future<bool> _pushEntry(
    SyncManifestEntry entry, {
    required bool cloudHasFile,
  }) async {
    final data = await _readLocalEntity(entry.type, entry.id);
    if (data == null ||
        (_isAnnounced(entry.type) &&
            SyncPublication.fingerprint(data) !=
                _announcedFingerprints[entry.key])) {
      _unsent.add(entry.key);
      return false;
    }
    final json = jsonEncode(data);
    if (json.length > maxSyncPayloadBytes) {
      throw Exception('Payload exceeds limit for ${entry.key}');
    }
    // A plugin's files go up before the entry that lists them, so a device
    // pulling in between never finds the entry without its files.
    if (entry.type == 'plugins' || entry.type == pluginDataType) {
      await _pushPluginFiles(entry, data);
    }
    if (!await _pushPictures(entry, data, cloudHasFile: cloudHasFile)) {
      _unsent.add(entry.key);
      return false;
    }
    await _adapter.upload(entry.path, json);
    if (entry.type == themeFoldersType) {
      _uploadedThemeFoldersHash = SyncSerialization.computeSyncHash(data);
    }
    if (SyncMergedParts.handles(entry.type)) {
      _merged.uploaded(_announcedDetails[entry.key]!, data);
    }
    if (entry.type == 'chat') {
      _chatPictures.uploaded(_announcedDetails[entry.key]!, data);
    }
    if (SyncCollections.handles(entry.type)) {
      await _collections.uploaded(_announcedDetails[entry.key] ?? entry, data);
    }
    if (entry.type == 'local_storage') _settings.uploaded(data);
    return true;
  }

  /// Pictures go up before the entry that refers to them, too. False when the
  /// avatar changed after it was announced.
  Future<bool> _pushPictures(
    SyncManifestEntry entry,
    Map<String, dynamic> data, {
    required bool cloudHasFile,
  }) async {
    final id = entry.id;
    switch (entry.type) {
      case 'character':
        final sent = await _binarySyncer.pushAvatar(
          data['avatarPath'] as String?,
          expectedHash: _announcedDetails[entry.key]!.detail!,
          folder: '$cloudBase/gallery/$id',
          cloudPathFor: (ext) => galleryCloudPath(id, 'avatar', ext),
        );
        if (!sent) return false;
        await _binarySyncer.pushGallery(
          id,
          _merged.newImages(id, data, cloudHasFile: cloudHasFile),
        );
      case 'persona':
        return _binarySyncer.pushAvatar(
          data['avatarPath'] as String?,
          expectedHash: _announcedDetails[entry.key]!.detail!,
          folder: '$cloudBase/persona_avatars/$id',
          cloudPathFor: (ext) => personaAvatarCloudPath(id, ext),
        );
      case 'chat':
        await _chatPictures.upload(data);
      // Presets travel as one singleton entry, so their covers are pushed as
      // a batch keyed by preset id rather than per manifest entry.
      case 'theme_presets':
        await _binarySyncer.pushPresetImages();
    }
    return true;
  }

  /// Uploads the zip of every plugin whose package (or saved data, for
  /// [pluginDataType]) differs from the cloud's, and removes those of plugins
  /// the cloud lists no more. A cloud copy of an older version, with the data
  /// in the packages, counts as different, so its zips are replaced.
  Future<void> _pushPluginFiles(
    SyncManifestEntry entry,
    Map<String, dynamic> data,
  ) async {
    final store = _pluginStore;
    if (store == null) return;
    final isData = entry.type == pluginDataType;
    final pathOf = isData ? pluginDataCloudPath : pluginFilesCloudPath;
    final cloudData = await SyncSerialization.readCloudEntity(_adapter, entry);
    final cloud = _pluginHashes(cloudData?['plugins']);
    final local = _pluginHashes(data['plugins']);
    for (final e in local.entries) {
      if (cloud[e.key] == e.value) continue;
      await _adapter.uploadBinary(
        pathOf(e.key),
        await store.pack(e.key, data: isData),
      );
    }
    for (final id in {
      ...cloud.keys,
      ..._pluginHashes(cloudData?['items']).keys,
    }) {
      if (local.containsKey(id)) continue;
      try {
        await _adapter.deleteFile(pathOf(id));
      } on CloudFileNotFoundException {
        // Already gone.
      }
    }
  }

  /// Hash of each plugin's files in a `plugins` or [pluginDataType] payload,
  /// for the plugins that have any.
  static Map<String, String> _pluginHashes(Object? plugins) => {
    if (plugins is Map)
      for (final e in plugins.entries)
        if (e.value case {'hash': final String hash} when hash.isNotEmpty)
          '${e.key}': hash,
    if (plugins is List)
      for (final item in plugins)
        if (item case {
          'record': {'id': final String id},
          'hash': final String hash,
        })
          id: hash,
  };

  SyncManifestEntry _asUploaded(SyncManifestEntry entry, String deviceId) =>
      entry.marked(
        !_includeApiKeys,
        device: entry.type == pluginDataType ? deviceId : null,
      );

  /// Reads the switch before anything is hashed or compared.
  Future<void> _loadKeyPolicy() async {
    _includeApiKeys = SyncSerialization.includeApiKeys(
      await SharedPreferences.getInstance(),
    );
  }

  /// Plugin data while keys are off here: neither pulled, nor replaced, nor
  /// taken off the list.
  bool _staysAway(SyncManifestEntry entry) =>
      entry.type == pluginDataType && !_includeApiKeys;

  /// [manifest] with the plugin data entry, when the file is there but not
  /// listed. Older versions do not know the entry and drop it from the
  /// manifest they write; without this the data would be taken for gone, and
  /// a copy of this device's would stay behind after its keys were turned
  /// off.
  Future<SyncManifest?> _withPluginData(SyncManifest? manifest) async {
    if (manifest == null || _pluginStore == null) return manifest;
    final key = entryKey(pluginDataType, pluginDataType);
    final listed = manifest.entries[key];
    if (listed != null && listed.device != null) return manifest;
    final path = cloudPath(pluginDataType, pluginDataType);
    final data = (await _readCloudMap(path)).data;
    if (data == null) return manifest;
    final entry = SyncManifestEntry(
      type: pluginDataType,
      id: pluginDataType,
      path: path,
      updatedAt: listed?.updatedAt ?? 0,
      hash: '',
    );
    return manifest.copyWith(
      entries: {
        ...manifest.entries,
        key: entry
            .copyWith(hash: _payloadHash(entry, data))
            .marked(false, device: data['__device'] as String?),
      },
    );
  }

  /// Removes the plugin data this device uploaded, once no manifest lists it.
  /// The file that names the zips goes last, so a push cut off here finishes
  /// on the next one.
  Future<void> _deletePluginData(SyncManifestEntry entry) async {
    final data = await SyncSerialization.readCloudEntity(_adapter, entry);
    final plugins = data?['plugins'];
    for (final id in plugins is Map ? plugins.keys : const []) {
      try {
        await _adapter.deleteFile(pluginDataCloudPath('$id'));
      } on CloudFileNotFoundException {
        // No files, or already gone.
      }
    }
    await SyncSerialization.deleteCloudFileIfExists(_adapter, entry);
  }

  /// Downloads and applies [entry], pictures included. Throws when either
  /// fails, so the caller never records a version this device does not hold.
  /// Returns the entry to record.
  Future<SyncManifestEntry> _pullEntry(SyncManifestEntry entry) async {
    if (entry.deleted) {
      await _checkUntouched(entry);
      await _deleteLocalEntity(entry.type, entry.id);
      if (entry.type == 'character') _merged.forgetCharacter(entry.id);
      return entry;
    }

    if (_merging.contains(entry.key) && entry.type != 'local_storage') {
      await _mergeCollection(entry);
      return entry;
    }

    final cloudData = await SyncSerialization.readRequiredCloudEntity(
      _adapter,
      entry,
    );
    await _checkUntouched(entry);
    switch (entry.type) {
      case 'character' || 'persona':
        final pulled = entry.type == 'character'
            ? await _profiles.pullCharacter(entry, cloudData)
            : await _profiles.pullPersona(entry, cloudData);
        if (pulled.kept) _keptLocal.add(entry.key);
        return pulled.entry;
      case 'memory_book':
        return _pullMemoryBook(entry, cloudData);
      case 'theme_presets':
        // Before the presets: once those match the cloud's, the next pull has
        // no reason to look at them again.
        final covers = await _binarySyncer.fetchPresetImages([
          for (final item in _itemsOf(cloudData)) Preset.fromJson(item),
        ]);
        await _applyCloudEntity(entry.type, entry.id, cloudData);
        await _binarySyncer.movePresetImages(covers);
      case 'lorebooks':
        final books = await _applyLorebooksWithEmbeddingCleanup(cloudData);
        await _merged.foldLinks(entry, cloudData, books);
      case 'chat':
        await _chatPictures.apply(entry, cloudData);
        final charId = cloudData['characterId'] as String?;
        if (charId != null) await _profiles.ensureAvatar(charId);
      default:
        await _applyCloudEntity(entry.type, entry.id, cloudData);
    }
    if (SyncCollections.handles(entry.type)) {
      await _collections.received(entry, cloudData);
    }
    return entry;
  }

  /// Types whose local copy [_checkUntouched] can compare with what the pull
  /// decided on. The others merge, or only change together with a chat.
  static const _guarded = {
    'character',
    'persona',
    'chat',
    'memory_book',
    'lorebooks',
    'theme_presets',
    'ui_themes',
    'studio_preset',
  };

  /// The app stays usable during a pull. What the user changed since the pull
  /// decided to replace it was not part of that decision, so it stays.
  Future<void> _checkUntouched(SyncManifestEntry entry) async {
    final decided = _decidedOn;
    if (decided == null) return;
    if ((entry.type == 'chat' ||
            SyncAutoResolver.ofChat.contains(entry.type)) &&
        (chatInUse?.call(entry.id) ?? false)) {
      throw const ChangedMeanwhileException();
    }
    if (!_guarded.contains(entry.type)) return;
    final before = decided.entries[entry.key];
    final data = await _readLocalEntity(entry.type, entry.id);
    // Gone together with its parent.
    if (entry.deleted && data == null) return;
    if (before == null || before.deleted) {
      if (data == null || before != null) return;
      if (SyncCollections.handles(entry.type)) return;
      throw const ChangedMeanwhileException();
    }
    if (data == null) throw const ChangedMeanwhileException();
    var now = await _describe(before, data);
    if (entry.type == 'chat') {
      final all = await _chatRepo.getAllSessionMetadata();
      final meta = all.where((m) => m.sessionId == entry.id).firstOrNull;
      if (meta == null) {
        if (entry.deleted) return;
        throw const ChangedMeanwhileException();
      }
      now = now.copyWith(hash: SyncSerialization.computeChatMetadataHash(meta));
    }
    if (now.contentKey != before.contentKey &&
        now.contentKey != decided.acceptedLocalHashes[entry.key]) {
      throw const ChangedMeanwhileException();
    }
  }

  /// An older version neither notices nor sends a change of the settings: its
  /// file holds whatever it last had. They are only taken for a new book.
  Future<SyncManifestEntry> _pullMemoryBook(
    SyncManifestEntry entry,
    Map<String, dynamic> data,
  ) async {
    final book = MemoryBookCodec.decodeBook(data);
    final local = entry.detail != null
        ? null
        : await _memoryBookRepo.getBySessionId(entry.id);
    await SyncMemoryBooks.replace(
      _memoryBookRepo,
      local == null ? book : book.copyWith(settings: local.settings),
    );
    if (entry.detail != null) return entry;
    final detail = SyncSerialization.memorySettingsHash(book.settings);
    if (local != null &&
        SyncSerialization.memorySettingsHash(local.settings) != detail) {
      _keptLocal.add(entry.key);
    }
    return entry.withParts(detail: detail);
  }

  static List<Map<String, dynamic>> _itemsOf(Map<String, dynamic> data) =>
      data.containsKey('items')
      ? (data['items'] as List).cast<Map<String, dynamic>>()
      : [data];

  Future<bool> _entriesSemanticallyEqual(
    SyncManifestEntry cloudEntry,
    SyncManifestEntry? localEntry,
    SyncManifest cloudManifest,
  ) async {
    if (localEntry == null || localEntry.deleted || cloudEntry.deleted) {
      return false;
    }
    if (cloudEntry.contentKey == localEntry.contentKey) return true;

    switch (cloudEntry.type) {
      case 'reconciliation_state':
        final store = _reconciliationStateStore;
        if (store == null) return false;
        final cloudData = await SyncSerialization.readRequiredCloudEntity(
          _adapter,
          cloudEntry,
        );
        await store.mergeBySessionId(cloudEntry.id, cloudData);
        // This aggregate intentionally normalizes or discards stale derived
        // provenance. A successful merge is therefore semantic equality even
        // when the resulting canonical payload no longer has the cloud hash.
        return true;
      case 'memory_book':
        final localMb = await _memoryBookRepo.getBySessionId(cloudEntry.id);
        if (localMb == null) return false;
        final cloudData = await SyncSerialization.readCloudEntity(
          _adapter,
          cloudEntry,
        );
        if (cloudData == null) return false;
        final localHash = SyncSerialization.computeMemoryBookHash(
          localMb.toJson(),
        );
        final cloudHash = SyncSerialization.computeMemoryBookHash(cloudData);
        return localHash == cloudHash &&
            SyncSerialization.memorySettingsHash(localMb.settings) ==
                SyncSerialization.memorySettingsHash(cloudData['settings']);
      case 'studio_config':
        final localConfig = await _studioConfigStore.getById(cloudEntry.id);
        if (localConfig == null) return false;
        final cloudData = await SyncSerialization.readCloudEntity(
          _adapter,
          cloudEntry,
        );
        if (cloudData == null) return false;
        return SyncSerialization.computeStudioConfigHash(cloudData) ==
            SyncSerialization.computeStudioConfigHash(
              SyncSerialization.settingsPayload(
                localConfig.toJson(),
                includeKeys: _includeApiKeys,
              ),
            );
      case 'api_presets':
        if (cloudManifest.apiKeysIncluded) return false;
        final localAll = await _apiRepo.getAll();
        final cloudData = await SyncSerialization.readCloudEntity(
          _adapter,
          cloudEntry,
        );
        if (cloudData == null) return false;
        final List<Map<String, dynamic>> cloudItems;
        if (cloudData['__singleton'] == true) {
          cloudItems = (cloudData['items'] as List)
              .cast<Map<String, dynamic>>();
        } else if (cloudData.containsKey('items')) {
          cloudItems = (cloudData['items'] as List)
              .cast<Map<String, dynamic>>();
        } else {
          cloudItems = [cloudData];
        }
        final localHash = SyncSerialization.computeApiPresetsHash(
          localAll.map((a) => a.toJson()),
        );
        final cloudHash = SyncSerialization.computeApiPresetsHash(cloudItems);
        if (localHash != cloudHash) return false;
        await _collections.received(cloudEntry, cloudData);
        return true;
      default:
        return false;
    }
  }

  Future<Map<String, dynamic>?> _readLocalEntity(String type, String id) async {
    try {
      switch (type) {
        case 'character':
          final c = await _characterRepo.getById(id);
          if (c == null) return null;
          return _merged.characterPayload(c);
        case 'persona':
          final p = await _personaRepo.getById(id);
          if (p == null) return null;
          return p.toJson();
        case 'chat':
          final s = await _chatRepo.getById(id);
          if (s == null) return null;
          return _chatPictures.payloadOf(s);
        case 'memory_book':
          final mb = await _memoryBookRepo.getBySessionId(id);
          if (mb == null) return null;
          if (MemoryBookCodec.isDamaged(mb)) {
            debugPrint('[sync] a memory book is not uploaded: damaged here');
            return null;
          }
          return mb.unreadableEntries.isEmpty && mb.unreadableDrafts.isEmpty
              ? mb.toJson()
              : MemoryBookCodec.encodeBook(mb);
        case 'lorebooks':
          final all = await _lorebookRepo.getAll()
            ..sort((a, b) => a.id.compareTo(b.id));
          return {
            '__singleton': true,
            'items': all.map(LorebookCodec.encodeBook).toList(),
            ...await _merged.linksPayload(all),
          };
        case 'api_presets':
          final all = await _apiRepo.getAll();
          final items = SyncSerialization.apiPresetItems(
            all,
            includeKeys: _includeApiKeys,
          );
          return {'__singleton': true, 'items': items};
        case 'theme_presets':
          final all = await _presetRepo.getAll();
          return {
            '__singleton': true,
            'items': [
              for (final p in all)
                SyncSerialization.settingsPayload(
                  p.toJson(),
                  includeKeys: _includeApiKeys,
                ),
            ],
          };
        case 'ui_themes':
          final all = await _themePresetRepo.getAll();
          return {
            '__singleton': true,
            'items': all.map((t) => t.toJson()).toList(),
          };
        case 'local_storage':
          return SyncSerialization.readLocalStorage(
            await SharedPreferences.getInstance(),
            includeKeys: _includeApiKeys,
          );
        case 'plugins':
          if (_pluginStore == null) return null;
          return {'__singleton': true, ...await _pluginStore.readPackages()};
        case pluginDataType:
          // Never without keys, whatever a manifest asks for.
          if (_pluginStore == null || !_includeApiKeys) return null;
          return {
            '__singleton': true,
            '__device': await _manifestBuilder.getDeviceId(),
            ...await _pluginStore.readData(),
          };
        case usageStatsType:
          return UsageStatsLedger.payload(
            await SharedPreferences.getInstance(),
          );
        case 'tracker_snapshot':
          final snaps = await _trackerSnapshotStore.getBySessionId(id);
          return {'__trackerSnapshots': true, 'items': snaps};
        case 'tracker_value':
          final trackers = await _trackerValueStore.getBySessionId(id);
          return {'__trackerValues': true, 'items': trackers};
        case 'studio_config':
          final config = await _studioConfigStore.getById(id);
          return config == null
              ? null
              : SyncSerialization.settingsPayload(
                  config.toJson(),
                  includeKeys: _includeApiKeys,
                );
        case 'studio_preset':
          if (_studioPresetStore == null) return null;
          final preset = await _studioPresetStore.getById(id);
          if (preset == null) return null;
          final parts = await _studioPresetStore.unreadableParts(id);
          if (parts == null) {
            debugPrint('[sync] a Studio preset is not uploaded: damaged here');
            return null;
          }
          return SyncSerialization.settingsPayload({
            ...preset.toJson(),
            if (parts.isNotEmpty) StudioPresetParts.key: parts,
          }, includeKeys: _includeApiKeys);
        case 'chat_summary':
          if (_chatSummaryStore == null) return null;
          return _chatSummaryStore.getBySessionId(id);
        case 'character_folders':
          if (_characterFolderStore == null) return null;
          return _characterFolderStore.getAll();
        case 'folders':
          if (_folderStore == null) return null;
          return await _folderStore.getAll();
        case themeFoldersType:
          return await _themeFolderStore?.payload();
        case 'memory_graph':
          if (_memoryGraphStore == null) return null;
          return _memoryGraphStore.getBySessionId(id);
        case 'character_knowledge':
          if (_characterKnowledgeStore == null) return null;
          return _characterKnowledgeStore.getBySessionId(id);
        case 'session_lorebook_overlays':
          if (_sessionLorebookOverlayStore == null) return null;
          return _sessionLorebookOverlayStore.getBySessionId(id);
        case 'reconciliation_state':
          if (_reconciliationStateStore == null) return null;
          return _reconciliationStateStore.getBySessionId(id);
        default:
          return null;
      }
    } catch (_) {
      return null;
    }
  }

  Future<void> _applyCloudEntity(
    String type,
    String id,
    Map<String, dynamic> data,
  ) async {
    switch (type) {
      case 'api_presets':
        await _applyApiConfigs(data);
        break;
      case 'theme_presets':
        await _applySingleton<Preset>(
          SyncSerialization.refillSettings(data, {
            'items': [for (final p in await _presetRepo.getAll()) p.toJson()],
          }),
          Preset.fromJson,
          _presetRepo,
          idOf: (p) => p.id,
        );
        break;
      case 'ui_themes':
        await _applyUiThemes(data);
        break;
      case 'local_storage':
        final prefs = await SharedPreferences.getInstance();
        final merged = _settings.merge(
          here: SyncSerialization.readLocalStorage(
            prefs,
            includeKeys: _includeApiKeys,
          ),
          cloud: data,
          // The user (or the lack of changes here) already chose the cloud.
          keepBothChanged: _merging.contains(entryKey(type, id)),
        );
        await _applyLocalStorage(merged.payload);
        if (merged.keptLocal) {
          _keptLocal.add(entryKey(type, id));
          _leftToUpload = true;
        }
        break;
      case usageStatsType:
        await UsageStatsLedger.merge(
          await SharedPreferences.getInstance(),
          data,
        );
        break;
      case 'plugins':
        if (_pluginStore != null) {
          await _pluginStore.applyPackages(
            data,
            (id) => _adapter.downloadBinary(pluginFilesCloudPath(id)),
            withData: _includeApiKeys,
          );
        }
        break;
      case pluginDataType:
        if (_pluginStore != null && _includeApiKeys) {
          await _pluginStore.applyData(
            data,
            (id) => _adapter.downloadBinary(pluginDataCloudPath(id)),
          );
        }
        break;
      case 'tracker_snapshot':
        await _applyCloudTrackerSnapshots(id, data);
        break;
      case 'tracker_value':
        await _applyCloudTrackerValues(id, data);
        break;
      case 'studio_config':
        final mine = await _studioConfigStore.getById(id);
        await _studioConfigStore.put(
          StudioAgentCodec.decodeConfig(
            SyncSerialization.refillSettings(data, mine?.toJson()),
          ),
        );
        break;
      case 'studio_preset':
        if (_studioPresetStore != null) {
          final mine = await _studioPresetStore.getById(id);
          final json = SyncSerialization.refillSettings(
            StudioPresetParts.inPlace(data),
            mine == null
                ? null
                : {
                    ...mine.toJson(),
                    ...?await _studioPresetStore.unreadableParts(id),
                  },
          );
          await _studioPresetStore.putWithParts(
            StudioPresetCodec.decodePreset(json).preset,
            StudioPresetParts.unreadableIn(json),
          );
        }
        break;
      case 'chat_summary':
        if (_chatSummaryStore != null) {
          await _chatSummaryStore.putRaw(data);
        }
        break;
      case 'character_folders':
        if (_characterFolderStore != null) {
          await _characterFolderStore.applyAll(data);
        }
        break;
      case 'folders':
        if (_folderStore != null) {
          await _folderStore.applyAll(data);
        }
        break;
      case themeFoldersType:
        await _themeFolderStore?.merge(cloud: data);
        break;
      case 'memory_graph':
        if (_memoryGraphStore != null) {
          await _memoryGraphStore.applyBySessionId(id, data);
        }
        break;
      case 'character_knowledge':
        if (_characterKnowledgeStore != null) {
          await _characterKnowledgeStore.applyBySessionId(id, data);
        }
        break;
      case 'session_lorebook_overlays':
        if (_sessionLorebookOverlayStore != null) {
          await _sessionLorebookOverlayStore.applyBySessionId(id, data);
        }
        break;
      case 'reconciliation_state':
        if (_reconciliationStateStore != null) {
          await _reconciliationStateStore.mergeBySessionId(id, data);
        }
        break;
    }
  }

  Future<void> _applyCloudTrackerSnapshots(
    String sessionId,
    Map<String, dynamic> data,
  ) async {
    final List<Map<String, dynamic>> items;
    if (data['__trackerSnapshots'] == true) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else if (data.containsKey('items')) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else {
      return;
    }

    await _trackerSnapshotStore.applyBySessionId(sessionId, items);
  }

  Future<void> _applyCloudTrackerValues(
    String sessionId,
    Map<String, dynamic> data,
  ) async {
    final List<Map<String, dynamic>> items;
    if (data['__trackerValues'] == true) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else if (data.containsKey('items')) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else {
      return;
    }

    await _trackerValueStore.applyBySessionId(sessionId, items);
  }

  Future<void> _applySingleton<T>(
    Map<String, dynamic> data,
    T Function(Map<String, dynamic>) fromJson,
    dynamic repo, {
    String Function(T)? idOf,
  }) async {
    final List<Map<String, dynamic>> items;
    if (data['__singleton'] == true) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else if (data.containsKey('items')) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else {
      items = [data];
    }

    final getAll = repo.getAll as Future<List<T>> Function();
    final put = repo.put as Future<void> Function(T);
    final delete = repo.delete as Future<void> Function(String);

    final cloudIds = <String>{};
    final parsed = <T>[];
    for (final item in items) {
      final entity = fromJson(item);
      parsed.add(entity);
      if (idOf != null) {
        cloudIds.add(idOf(entity));
      }
    }

    await _transaction(() async {
      if (idOf != null) {
        final existing = await getAll();
        for (final entity in existing) {
          final id = idOf(entity);
          if (!cloudIds.contains(id)) {
            await delete(id);
          }
        }
      }

      for (final entity in parsed) {
        await put(entity);
      }
    });
  }

  /// Applies the lorebook singleton from cloud data, cleaning up embeddings for
  /// removed lorebooks. Their links are merged apart from it (see
  /// [SyncMergedParts.foldLinks]).
  Future<List<Lorebook>> _applyLorebooksWithEmbeddingCleanup(
    Map<String, dynamic> data,
  ) async {
    final parsed = _itemsOf(data).map(LorebookCodec.decodeBook).toList();
    final cloudIds = {for (final lb in parsed) lb.id};

    await _transaction(() async {
      // Delete lorebooks no longer in the cloud, and their embedding vectors.
      final existing = await _lorebookRepo.getAll();
      for (final lb in existing) {
        if (!cloudIds.contains(lb.id)) {
          await _lorebookRepo.delete(lb.id);
          await _embeddingRepo.deleteBySourceId(lb.id);
        }
      }

      await _lorebookRepo.putAll(parsed, keepUnreadable: false);
    });
    return parsed;
  }

  /// Applies cloud api_presets while keeping this device's keys: a copy
  /// synced without keys must not wipe them, and a key only goes back to the
  /// host it was used with (see [ConnectionKeys.merge]).
  ///
  /// The first time these connections sync here, ones of this device that hold
  /// a key and are not in the cloud are kept. Later their absence means they
  /// were deleted elsewhere.
  Future<void> _applyApiConfigs(Map<String, dynamic> data) async {
    final List<Map<String, dynamic>> items;
    if (data['__singleton'] == true) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else if (data.containsKey('items')) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else {
      items = [data];
    }

    final existing = await _apiRepo.getAll();
    final base = (await _manifestBuilder.readLocalManifest())
        .entries[entryKey('api_presets', 'api_presets')];
    // All parsed before the first write, so a bad one changes nothing.
    final merged = ConnectionKeys.merge(
      items.map(ApiConfig.fromJson).toList(),
      existing,
      keepMissing: base == null || base.deleted,
    );
    final all = [...merged.connections, ...merged.kept];
    await _transaction(() async {
      for (final config in all) {
        await _apiRepo.put(config);
      }

      // Delete local configs that no longer exist in cloud.
      final ids = {for (final c in all) c.id};
      for (final local in existing) {
        if (!ids.contains(local.id)) await _apiRepo.delete(local.id);
      }
    });
    _keptConnections = merged.kept.isNotEmpty;
  }

  Future<void> _applyUiThemes(Map<String, dynamic> data) async {
    final List<Map<String, dynamic>> items;
    if (data['__singleton'] == true) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else if (data.containsKey('items')) {
      items = (data['items'] as List).cast<Map<String, dynamic>>();
    } else {
      items = [data];
    }
    final compat = ThemePresetCompat(await _themePresetRepo.getAll());
    final presets = items.map(compat.decode).toList();
    await _themePresetRepo.putAll(presets);
  }

  Future<void> _deleteLocalEntity(String type, String id) async {
    switch (type) {
      case 'character':
        await _deletedPictures.deleteHere(
          type,
          id,
          () => _characterDeletionStore.deleteCharacters({id}),
        );
        break;
      case 'persona':
        await _deletedPictures.deleteHere(
          type,
          id,
          () => _personaRepo.delete(id),
        );
        break;
      case 'chat':
        await _sessionDeletionStore.deleteSession(id);
        break;
      case 'memory_book':
        await _memoryBookRepo.deleteBySessionId(id);
        break;
      case 'lorebooks':
        final all = await _lorebookRepo.getAll();
        for (final lb in all) {
          await _lorebookRepo.delete(lb.id);
          await _embeddingRepo.deleteBySourceId(lb.id);
        }
        break;
      case 'api_presets':
        final apis = await _apiRepo.getAll();
        for (final a in apis) {
          await _apiRepo.delete(a.id);
        }
        break;
      case 'theme_presets':
        final presets = await _presetRepo.getAll();
        for (final p in presets) {
          await _presetRepo.delete(p.id);
        }
        break;
      case 'ui_themes':
        await _themePresetRepo.putAll([]);
        break;
      case 'local_storage':
        await _deleteLocalStorage();
        break;
      case 'tracker_snapshot':
        await _trackerSnapshotStore.deleteBySessionId(id);
        break;
      case 'tracker_value':
        await _trackerValueStore.deleteBySessionId(id);
        break;
      case 'studio_config':
        await _studioConfigStore.delete(id);
        break;
      case 'studio_preset':
        if (_studioPresetStore != null) {
          await _studioPresetStore.delete(id);
        }
        break;
      case 'chat_summary':
        if (_chatSummaryStore != null) {
          await _chatSummaryStore.deleteBySessionId(id);
        }
        break;
      case 'memory_graph':
        if (_memoryGraphStore != null) {
          await _memoryGraphStore.deleteBySessionId(id);
        }
        break;
      case 'character_knowledge':
        if (_characterKnowledgeStore != null) {
          await _characterKnowledgeStore.deleteBySessionId(id);
        }
        break;
      case 'session_lorebook_overlays':
        if (_sessionLorebookOverlayStore != null) {
          await _sessionLorebookOverlayStore.deleteBySessionId(id);
        }
        break;
      case 'reconciliation_state':
        if (_reconciliationStateStore != null) {
          await _reconciliationStateStore.deleteBySessionId(id);
        }
        break;
      // extensions_settings has no meaningful "delete" — it's always present.
    }
  }

  /// Folds the cloud's usage counters into the local ones. Skipped when the
  /// local counters already equal the cloud copy. The last accepted manifest
  /// cannot decide that: a restored or cleared preferences file can lose the
  /// cached counters and keep the manifest.
  ///
  /// The file is read even when the manifest does not list it. A push from a
  /// version without usage stats drops the entry but leaves the file, and so
  /// does a first push cut off before its manifest.
  ///
  /// Only a file that is really absent counts as empty. Any other failure
  /// stops the sync: pushing without the merge would upload a copy missing the
  /// other devices' counters, and the counters of a device that is gone (an
  /// old install) would then be lost for good.
  Future<void> _mergeCloudUsageStats(SyncManifest? cloudManifest) async {
    final prefs = await SharedPreferences.getInstance();
    final listed =
        cloudManifest?.entries[entryKey(usageStatsType, usageStatsType)];
    if (listed != null && !listed.deleted) {
      final local = await UsageStatsLedger.payload(prefs);
      if (SyncSerialization.computeSyncHash(local) == listed.hash) return;
    }
    final Map<String, dynamic> data;
    try {
      data = await SyncSerialization.readRequiredCloudEntity(
        _adapter,
        SyncManifestEntry(
          type: usageStatsType,
          id: usageStatsType,
          path: cloudPath(usageStatsType, usageStatsType),
          updatedAt: 0,
          hash: '',
        ),
      );
    } on CloudFileNotFoundException {
      // Nothing to merge, and the push uploads the file.
      return;
    }
    await UsageStatsLedger.merge(prefs, data);
  }

  /// Singletons folded in before every manifest build, never pulled over the
  /// local copy, never a conflict and never deleted.
  static bool _isMergeOnly(String type) =>
      type == usageStatsType || type == themeFoldersType;

  /// Folds the cloud theme folders into the local ones before the manifest is
  /// built, the same way as [_mergeCloudUsageStats].
  ///
  /// The file is the source of truth and is read on every sync; its manifest
  /// entry is only a hint. A device that uploaded the file but stopped before
  /// the manifest, a build without theme folders that rewrote the manifest
  /// without the entry, and a missing manifest all leave a file that pushing
  /// unread would overwrite. The generic `folders` payload is read too when its
  /// hash is not known to match, or when nothing lists it, for the theme rows
  /// that builds without this singleton mirror there.
  ///
  /// The manifest listing a file that cannot be read is different: that file
  /// held history (deletions included) that this device may never have seen.
  /// Unless its listed hash is one this device produced or merged, the push
  /// leaves it alone and reports [ThemeFolderSyncStateException] instead of
  /// uploading a copy that could bring deleted folders back. The device that
  /// wrote it repairs it on its next sync.
  Future<void> _mergeCloudThemeFolders(
    SyncManifest? cloudManifest,
    SyncManifest previousManifest,
  ) async {
    _themeCloud = null;
    final store = _themeFolderStore;
    if (store == null) return;

    final key = entryKey(themeFoldersType, themeFoldersType);
    final listed = cloudManifest?.entries[key];
    final path = cloudPath(themeFoldersType, themeFoldersType);
    var (data: cloud, readable: readable) = await _readCloudMap(path);
    // A newer build's file is left alone whether or not the manifest lists
    // it and whatever hash this device remembers for it: writing this
    // format over it would lose what the newer build stored. The generic
    // `folders` payload is held with it (see [pushEntities]).
    if (ThemeFolderState.isNewerFormat(cloud)) {
      debugPrint('[sync] theme folders file is from a newer app version');
      _themeCloud = (
        fileHash: null,
        blocked: true,
        blockedBy: listed,
        newerFormat: true,
      );
      // Local repair still runs; nothing from the cloud is folded in.
      await store.merge();
      return;
    }
    // A JSON object that is not a theme folders payload (`{}`, wrong types)
    // is as damaged as invalid JSON: read as empty, it would erase deletions.
    if (cloud != null && ThemeFolderState.tryParse(cloud) == null) {
      debugPrint('[sync] theme folders file is malformed');
      cloud = null;
      readable = false;
    }

    if (cloud == null && listed != null && !listed.deleted) {
      final localHash = SyncSerialization.computeSyncHash(
        await store.payload(),
      );
      final known =
          listed.hash == localHash ||
          listed.hash == previousManifest.entries[key]?.hash;
      if (!known) {
        _themeCloud = (
          fileHash: null,
          blocked: true,
          blockedBy: listed,
          newerFormat: false,
        );
        // Local repair still runs; nothing from the cloud is folded in.
        await store.merge();
        return;
      }
    } else if (!readable) {
      debugPrint('[sync] unlisted theme folders file is replaced');
    }

    Map<String, dynamic>? mirror;
    final folderStore = _folderStore;
    if (folderStore != null) {
      final folders = cloudManifest?.entries[entryKey('folders', 'folders')];
      final known =
          folders != null &&
          !folders.deleted &&
          folders.hash ==
              SyncSerialization.computeSyncHash(await folderStore.getAll());
      if (!known && folders?.deleted != true) {
        mirror = (await _readCloudMap(cloudPath('folders', 'folders'))).data;
      }
    }

    // Always: the merge also runs the local repair of folders that an older
    // build turned into lorebook folders.
    await store.merge(cloud: cloud, foldersMirror: mirror);
    _themeCloud = (
      fileHash: cloud == null ? null : SyncSerialization.computeSyncHash(cloud),
      blocked: false,
      blockedBy: null,
      newerFormat: false,
    );
  }

  /// Remembers the scope hash of the local folders payload, so it can serve
  /// as a base once this version is synced.
  Future<({String hash, String scope})?> _rememberLocalFolderScope() async {
    final themes = _themeFolderStore;
    final folders = _folderStore;
    if (themes == null || folders == null) return null;
    final data = await folders.getAll();
    final scope = FolderSyncScope.hash(data, await themes.ownership());
    final hash = SyncSerialization.computeSyncHash(data);
    await FolderSyncScope.remember(
      await SharedPreferences.getInstance(),
      hash,
      scope,
    );
    return (hash: hash, scope: scope);
  }

  /// Fingerprints announced by the current push, and entries it did not
  /// upload because they changed after the announcement.
  final _announcedFingerprints = <String, String>{};

  /// The announced entries, with the hashes of what is uploaded for them.
  final _announcedDetails = <String, SyncManifestEntry>{};
  final _unsent = <String>{};

  /// Entry types whose files a push announces. Merge-only aggregates,
  /// reconciliation state and theme folders are folded in from the file
  /// itself by every reader, so an unlisted version of them loses nothing.
  bool _isAnnounced(String type) =>
      !_isMergeOnly(type) &&
      type != 'reconciliation_state' &&
      type != themeFoldersType;

  // Database deletions cascade. A parent must not silently discard children
  // that are still live or need their own conflict decision.
  Future<Set<String>> _protectedParents(
    SyncManifest local,
    SyncManifest cloud,
    SyncManifest previous, {
    Set<String>? retainedKeys,
  }) async {
    if (!cloud.entries.values.any(
      (e) =>
          e.deleted &&
          (e.type == 'chat' || e.type == 'character') &&
          local.entries[e.key]?.deleted == false,
    )) {
      return {};
    }
    return SyncPushPlan.protectedParents(local, cloud, previous, {
      for (final session in await _chatRepo.getAllSessionMetadata())
        session.sessionId: session.characterId,
    }, retainedKeys: retainedKeys);
  }

  /// Chats deleted in the cloud that are staying here.
  final Set<String> _keptChats = {};

  void _findKeptChats(
    Set<String> protectedParents,
    SyncManifest local,
    SyncManifest cloud,
    SyncManifest base,
  ) {
    _keptChats.clear();
    if (!automatic) return;
    for (final entry in cloud.entries.values) {
      final here = local.entries[entry.key];
      if (entry.type != 'chat' ||
          !entry.deleted ||
          here == null ||
          here.deleted) {
        continue;
      }
      if (protectedParents.contains(entry.key) ||
          here.contentKey != base.entries[entry.key]?.contentKey) {
        _keptChats.add(entry.id);
      }
    }
  }

  Future<SyncPullAction> _pullAction(
    Set<String> protectedParents,
    SyncManifestEntry? local,
    SyncManifestEntry cloud,
    SyncManifestEntry? base,
    bool localHoldsData,
  ) async {
    // The chat was deleted there but changed here, so it stays, and with it
    // what belongs to it.
    if (automatic &&
        cloud.deleted &&
        local != null &&
        !local.deleted &&
        localHoldsData &&
        _keptChats.contains(cloud.id) &&
        SyncAutoResolver.ofChat.contains(cloud.type)) {
      return SyncPullAction.conflict;
    }
    // The manifest synthesizes empty trackers while their chat is still
    // present. After accepting their deletion they are not local restores.
    if (cloud.deleted &&
        !localHoldsData &&
        (cloud.type == 'tracker_snapshot' || cloud.type == 'tracker_value')) {
      return SyncPullAction.pull;
    }
    final action = SyncPushPlan.pull(
      local: local,
      cloud: cloud,
      base: base,
      localHoldsData: localHoldsData,
    );
    if (cloud.deleted &&
        local != null &&
        !local.deleted &&
        action == SyncPullAction.pull &&
        protectedParents.contains(cloud.key)) {
      return SyncPullAction.conflict;
    }
    if (cloud.type != 'folders' ||
        (action != SyncPullAction.pull && action != SyncPullAction.conflict)) {
      return action;
    }
    final scopes = await _folderScopes(cloud, base);
    if (scopes == null) return action;
    return SyncPushPlan.pullScoped(
          local: scopes.local,
          cloud: scopes.cloud,
          base: scopes.base,
        ) ??
        action;
  }

  /// Whether a local entry with no usable base holds data a pull must not
  /// replace unasked. True whenever a base exists (three-way decides then).
  ///
  /// Empty collections (a fresh install's lorebooks, presets, folders,
  /// plugins) hold nothing. Device settings in `local_storage` count only
  /// for their regex scripts: preferences of a device that never synced
  /// take the cloud's, as before. Reconciliation state is merged, never
  /// replaced.
  Future<bool> _holdsLocalDataWithoutBase(
    SyncManifestEntry? local,
    SyncManifestEntry? base,
  ) async {
    if (base != null && !base.deleted) return true;
    if (local == null || local.deleted) return false;
    switch (local.type) {
      case 'reconciliation_state':
        return false;
      case 'lorebooks':
        // Links merge; only the books can be replaced.
        return (await _lorebookRepo.getAll()).isNotEmpty;
      case 'local_storage':
        final prefs = await SharedPreferences.getInstance();
        return _holdsRegexScripts(
              prefs.getString(SyncSerialization.globalRegexScriptsKey),
            ) ||
            _holdsRegexScripts(
              prefs.getString(SyncSerialization.studioRegexScriptsKey),
            );
      case 'folders':
        // Theme rows in the payload belong to theme folder sync, which
        // merges them; only the rest can be replaced by this pull.
        final scope = await _rememberLocalFolderScope();
        if (scope != null) {
          return scope.scope != FolderSyncScope.emptyHash;
        }
    }
    return !_isEmptyPayload(await _readLocalEntity(local.type, local.id));
  }

  static bool _holdsRegexScripts(String? raw) {
    if (raw == null || raw.trim().isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      return !(decoded is List && decoded.isEmpty) &&
          !(decoded is Map && decoded.isEmpty);
    } on FormatException {
      return true;
    }
  }

  /// No data in [payload]: null, an empty collection, or a map whose values
  /// are all null, empty strings, empty collections or `__` markers.
  static bool _isEmptyPayload(Object? payload) {
    if (payload == null) return true;
    if (payload is List) return payload.isEmpty;
    if (payload is Map) {
      for (final e in payload.entries) {
        if ('${e.key}'.startsWith('__')) continue;
        final v = e.value;
        if (v == null || (v is String && v.isEmpty)) continue;
        if (v is List && v.isEmpty) continue;
        if (v is Map && v.isEmpty) continue;
        return false;
      }
      return true;
    }
    return false;
  }

  /// Scope hashes of the local folders, the cloud copy and the base, for
  /// [FolderSyncScope] decisions. Null when the cloud copy cannot be read;
  /// `base` is null when this device never saw the base's scope.
  Future<({String local, String cloud, String? base})?> _folderScopes(
    SyncManifestEntry cloudEntry,
    SyncManifestEntry? base,
  ) async {
    final themes = _themeFolderStore;
    if (themes == null || cloudEntry.deleted) return null;
    final local = await _rememberLocalFolderScope();
    if (local == null) return null;
    final cloudData = (await _readCloudMap(cloudEntry.path)).data;
    if (cloudData == null) return null;
    final cloud = FolderSyncScope.hash(cloudData, await themes.ownership());
    final prefs = await SharedPreferences.getInstance();
    await FolderSyncScope.remember(prefs, cloudEntry.hash, cloud);
    final baseScope = base == null || base.deleted
        ? null
        : FolderSyncScope.recall(prefs, base.hash);
    return (local: local.scope, cloud: cloud, base: baseScope);
  }

  /// A cloud JSON object: null data when the file does not exist, and
  /// `readable: false` when it exists but is not a JSON object. Any other
  /// failure (network, size limit) stops the sync.
  Future<({Map<String, dynamic>? data, bool readable})> _readCloudMap(
    String path,
  ) async {
    final String raw;
    try {
      raw = await _adapter.download(path);
    } on CloudFileNotFoundException {
      return (data: null, readable: true);
    }
    if (raw.length > maxSyncPayloadBytes) {
      throw Exception('Payload exceeds limit for $path');
    }
    try {
      final json = jsonDecode(raw);
      if (json is Map<String, dynamic>) return (data: json, readable: true);
    } on FormatException {
      // Falls through: unreadable.
    }
    debugPrint('[sync] cloud file is not a JSON object: $path');
    return (data: null, readable: false);
  }

  Future<void> _mergeCloudReconciliationState(
    SyncManifest? cloudManifest,
    SyncManifest previousManifest,
  ) async {
    final store = _reconciliationStateStore;
    if (store == null || cloudManifest == null) return;
    for (final entry in cloudManifest.entries.values) {
      if (entry.type != 'reconciliation_state' || entry.deleted) continue;
      final previouslyAccepted = previousManifest.entries[entry.key];
      if (previouslyAccepted != null &&
          !previouslyAccepted.deleted &&
          previouslyAccepted.hash == entry.hash) {
        continue;
      }
      if (await _manifestBuilder.isDeleted(entry.type, entry.id) ||
          await _manifestBuilder.isDeleted('chat', entry.id)) {
        continue;
      }
      if (await _chatRepo.getById(entry.id) == null) {
        final chatEntry = cloudManifest.entries[entryKey('chat', entry.id)];
        if (chatEntry == null || chatEntry.deleted) {
          throw StateError(
            'Reconciliation state has no owning cloud chat: ${entry.id}',
          );
        }
        final chatData = await SyncSerialization.readRequiredCloudEntity(
          _adapter,
          chatEntry,
        );
        await _chatRepo.put(ChatSession.fromJson(chatData));
      }
      final cloudData = await SyncSerialization.readRequiredCloudEntity(
        _adapter,
        entry,
      );
      await store.mergeBySessionId(entry.id, cloudData);
    }
  }

  Future<void> _applyLocalStorage(Map<String, dynamic> data) async {
    final prefs = await SharedPreferences.getInstance();
    final pipelineSettings =
        data[SyncSerialization.keylessPipelineSettingsKey] ??
        data[SyncSerialization.pipelineSettingsKey];
    if (pipelineSettings is String) {
      if (pipelineSettings.isEmpty) {
        await prefs.remove(SyncSerialization.pipelineSettingsKey);
      } else {
        await prefs.setSecret(
          SyncSerialization.pipelineSettingsKey,
          // Its keys were left out, or were never set over there.
          CredentialFilter.refill(
                SyncSerialization.pipelineSettingsKey,
                pipelineSettings,
                prefs.getSecret(SyncSerialization.pipelineSettingsKey),
              )!
              as String,
        );
      }
    }
    final activeStudioPresetId = data[SyncSerialization.activeStudioPresetKey];
    if (activeStudioPresetId is String) {
      if (activeStudioPresetId.isEmpty) {
        await prefs.remove(SyncSerialization.activeStudioPresetKey);
      } else {
        await prefs.setString(
          SyncSerialization.activeStudioPresetKey,
          activeStudioPresetId,
        );
      }
    }
    await _applyLocalStorageString(
      prefs,
      data,
      SyncSerialization.globalRegexScriptsKey,
    );
    await _applyLocalStorageString(
      prefs,
      data,
      SyncSerialization.studioRegexScriptsKey,
    );
    final rawAppSettings = data[SyncSerialization.appSettingsKey];
    if (rawAppSettings is Map) {
      await AppSettingsPreferences.applyPartial(
        prefs,
        Map<String, dynamic>.from(rawAppSettings),
      );
    }
    // Absent from payloads written before the layout was synced; those leave
    // the local layout alone.
    final rawChatLayout = data[SyncSerialization.chatLayoutKey];
    if (rawChatLayout is Map) {
      await SyncSerialization.applyChatLayout(
        prefs,
        Map<String, dynamic>.from(rawChatLayout),
      );
    }
    final settings = data[SyncedSettings.payloadKey];
    if (settings is Map) {
      await SyncedSettings.apply(prefs, settings.cast<String, dynamic>());
    }
  }

  Future<void> _applyLocalStorageString(
    SharedPreferences prefs,
    Map<String, dynamic> data,
    String key,
  ) async {
    final value = data[key];
    if (value is! String) return;
    if (value.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, value);
    }
  }

  Future<void> _deleteLocalStorage() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(SyncSerialization.pipelineSettingsKey);
    await prefs.remove(SyncSerialization.activeStudioPresetKey);
    await prefs.remove(SyncSerialization.globalRegexScriptsKey);
    await prefs.remove(SyncSerialization.studioRegexScriptsKey);
    await AppSettingsPreferences.removeAll(prefs);
  }
}

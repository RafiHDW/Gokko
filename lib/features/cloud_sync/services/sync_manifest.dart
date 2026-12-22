import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/models/lorebook_codec.dart';
import '../../../core/services/usage_stats_ledger.dart';
import 'sync_gallery_merge.dart';
import 'sync_image_hashes.dart';
import 'sync_serialization.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';

class SyncManifestBuilder implements SyncManifestProvider {
  final SyncCharacterStore _characterRepo;
  final SyncChatStore _chatRepo;
  final SyncPersonaStore _personaRepo;
  final SyncPresetStore _presetRepo;
  final SyncApiConfigStore _apiRepo;
  final SyncMemoryBookStore _memoryBookRepo;
  final SyncLorebookStore _lorebookRepo;
  final SyncThemePresetStore _themePresetRepo;
  final SyncTrackerSnapshotStore _trackerSnapshotStore;
  final SyncTrackerValueStore _trackerValueStore;
  final SyncStudioConfigStore _studioConfigStore;
  final SyncStudioPresetStore? _studioPresetStore;
  final SyncChatSummaryStore? _chatSummaryStore;
  final SyncCharacterFolderStore? _characterFolderStore;
  final SyncFolderStore? _folderStore;
  final SyncThemeFolderStore? _themeFolderStore;
  final SyncMemoryGraphStore? _memoryGraphStore;
  final SyncCharacterKnowledgeStore? _characterKnowledgeStore;
  final SyncSessionLorebookOverlayStore? _sessionLorebookOverlayStore;
  final SyncReconciliationStateStore? _reconciliationStateStore;
  final SyncImageStore? _imageStore;
  final SyncPluginStore? _pluginStore;

  late final SyncImageHashes _imageHashes = SyncImageHashes(_imageStore);

  static const _manifestKey = 'gz_sync_manifest_v2';
  static const _deviceIdKey = 'gz_sync_device_id';
  static const _deletedKey = 'gz_sync_deleted_entries';

  SyncManifestBuilder({
    required this._characterRepo,
    required this._chatRepo,
    required this._personaRepo,
    required this._presetRepo,
    required this._apiRepo,
    required this._memoryBookRepo,
    required this._lorebookRepo,
    required this._themePresetRepo,
    required this._trackerSnapshotStore,
    required this._trackerValueStore,
    required this._studioConfigStore,
    this._studioPresetStore,
    this._chatSummaryStore,
    this._characterFolderStore,
    this._folderStore,
    this._memoryGraphStore,
    this._characterKnowledgeStore,
    this._sessionLorebookOverlayStore,
    this._reconciliationStateStore,
    this._imageStore,
    this._pluginStore,
    this._themeFolderStore,
  });

  @override
  Future<String> getDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceIdKey);
    if (id == null) {
      id =
          '${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(999999)}';
      await prefs.setString(_deviceIdKey, id);
    }
    return id;
  }

  /// [cloudManifest] — when pulling, used to avoid bumping updatedAt to now for
  /// entities that only differ from a stale local manifest but match cloud.
  @override
  Future<SyncManifest> buildLocalManifest({
    SyncManifest? cloudManifest,
    bool applyAcceptedHashes = true,
  }) async {
    final deviceId = await getDeviceId();
    final now = DateTime.now().millisecondsSinceEpoch;
    final entries = <String, SyncManifestEntry>{};

    final previous = await readLocalManifest();
    final includeKeys = SyncSerialization.includeApiKeys(
      await SharedPreferences.getInstance(),
    );

    _imageHashes.load(previous.localState[_imageHashesKey]);

    final characters = await _characterRepo.getAll();
    final characterAvatars = await _imageHashes.ofAll([
      for (final c in characters) c.avatarPath,
    ]);
    for (final c in characters) {
      final json = c.toJson();
      final hash = profileHash(json, _imageStore);
      final detail = characterAvatars[c.avatarPath] ?? '';
      final key = entryKey('character', c.id);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      var updatedAt = _resolveUpdatedAt(
        hash: hash,
        detail: detail,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );
      if (c.updatedAt > updatedAt) updatedAt = c.updatedAt;

      entries[key] = SyncManifestEntry(
        type: 'character',
        id: c.id,
        path: cloudPath('character', c.id),
        updatedAt: updatedAt,
        hash: hash,
        detail: detail,
      );
    }

    final personas = await _personaRepo.getAll();
    final personaAvatars = await _imageHashes.ofAll([
      for (final p in personas) p.avatarPath,
    ]);
    for (final p in personas) {
      final json = p.toJson();
      final hash = profileHash(json, _imageStore);
      final detail = personaAvatars[p.avatarPath] ?? '';
      final key = entryKey('persona', p.id);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      final updatedAt = _resolveUpdatedAt(
        hash: hash,
        detail: detail,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );

      entries[key] = SyncManifestEntry(
        type: 'persona',
        id: p.id,
        path: cloudPath('persona', p.id),
        updatedAt: updatedAt,
        hash: hash,
        detail: detail,
      );
    }

    final sessions = await _chatRepo.getAllSessionMetadata();
    for (final s in sessions) {
      final hash = SyncSerialization.computeChatMetadataHash(s);
      final key = entryKey('chat', s.sessionId);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      var updatedAt = _resolveUpdatedAt(
        hash: hash,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );
      if (s.updatedAt > updatedAt) updatedAt = s.updatedAt;

      entries[key] = SyncManifestEntry(
        type: 'chat',
        id: s.sessionId,
        path: cloudPath('chat', s.sessionId),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    final memoryBooks = await _memoryBookRepo.getAll();
    for (final mb in memoryBooks) {
      final json = mb.toJson();
      final hash = SyncSerialization.computeMemoryBookHash(json);
      final detail = SyncSerialization.memorySettingsHash(mb.settings);
      final key = entryKey('memory_book', mb.sessionId);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      var updatedAt = _resolveUpdatedAt(
        hash: hash,
        detail: detail,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );
      if (mb.updatedAt > updatedAt) updatedAt = mb.updatedAt;

      entries[key] = SyncManifestEntry(
        type: 'memory_book',
        id: mb.sessionId,
        path: cloudPath('memory_book', mb.sessionId),
        updatedAt: updatedAt,
        hash: hash,
        detail: detail,
      );
    }

    final chatSessionIds = sessions.map((session) => session.sessionId).toSet();
    // Every chat has an entry for these, but most have nothing stored. Those
    // share one hash, and are not asked about one by one.
    final withSnapshots = {...await _trackerSnapshotStore.getAllSessionIds()};
    final noSnapshots = SyncSerialization.computeSyncHash({
      '__trackerSnapshots': true,
      'items': const <Object>[],
    });
    for (final sessionId in {...chatSessionIds, ...withSnapshots}) {
      final hash = !withSnapshots.contains(sessionId)
          ? noSnapshots
          : SyncSerialization.computeSyncHash({
              '__trackerSnapshots': true,
              'items': await _trackerSnapshotStore.getBySessionId(sessionId),
            });
      final key = entryKey('tracker_snapshot', sessionId);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      final updatedAt = _resolveUpdatedAt(
        hash: hash,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );

      entries[key] = SyncManifestEntry(
        type: 'tracker_snapshot',
        id: sessionId,
        path: cloudPath('tracker_snapshot', sessionId),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    final withValues = {...await _trackerValueStore.getAllSessionIds()};
    final noValues = SyncSerialization.computeSyncHash({
      '__trackerValues': true,
      'items': const <Object>[],
    });
    for (final sessionId in {...chatSessionIds, ...withValues}) {
      final hash = !withValues.contains(sessionId)
          ? noValues
          : SyncSerialization.computeSyncHash({
              '__trackerValues': true,
              'items': await _trackerValueStore.getBySessionId(sessionId),
            });
      final key = entryKey('tracker_value', sessionId);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      final updatedAt = _resolveUpdatedAt(
        hash: hash,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );

      entries[key] = SyncManifestEntry(
        type: 'tracker_value',
        id: sessionId,
        path: cloudPath('tracker_value', sessionId),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    final studioConfigs = await _studioConfigStore.getAll();
    for (final config in studioConfigs) {
      final id = config.sessionId;
      final json = SyncSerialization.settingsPayload(
        config.toJson(),
        includeKeys: includeKeys,
      );
      final hash = SyncSerialization.computeStudioConfigHash(json);
      final key = entryKey('studio_config', id);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      var updatedAt = _resolveUpdatedAt(
        hash: hash,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );
      if (config.updatedAt > updatedAt) updatedAt = config.updatedAt;

      entries[key] = SyncManifestEntry(
        type: 'studio_config',
        id: id,
        path: cloudPath('studio_config', id),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    if (_studioPresetStore != null) {
      final studioPresets = await _studioPresetStore.getAll();
      for (final preset in studioPresets) {
        final json = SyncSerialization.settingsPayload(
          preset.toJson(),
          includeKeys: includeKeys,
        );
        final hash = SyncSerialization.computeSyncHash(json);
        final key = entryKey('studio_preset', preset.id);
        final prevEntry = previous.entries[key];
        final cloudEntry = cloudManifest?.entries[key];
        var updatedAt = _resolveUpdatedAt(
          hash: hash,
          prevEntry: prevEntry,
          cloudEntry: cloudEntry,
          now: now,
        );
        if (preset.updatedAt > updatedAt) updatedAt = preset.updatedAt;

        entries[key] = SyncManifestEntry(
          type: 'studio_preset',
          id: preset.id,
          path: cloudPath('studio_preset', preset.id),
          updatedAt: updatedAt,
          hash: hash,
        );
      }
    }

    // Chat summaries — per-session, like tracker_value.
    if (_chatSummaryStore != null) {
      final summarySessionIds = await _chatSummaryStore.getAllSessionIds();
      for (final sessionId in summarySessionIds) {
        final summary = await _chatSummaryStore.getBySessionId(sessionId);
        if (summary == null) continue;
        final hash = SyncSerialization.computeSyncHash(summary);
        final key = entryKey('chat_summary', sessionId);
        final prevEntry = previous.entries[key];
        final cloudEntry = cloudManifest?.entries[key];
        final updatedAt = _resolveUpdatedAt(
          hash: hash,
          prevEntry: prevEntry,
          cloudEntry: cloudEntry,
          now: now,
        );

        entries[key] = SyncManifestEntry(
          type: 'chat_summary',
          id: sessionId,
          path: cloudPath('chat_summary', sessionId),
          updatedAt: updatedAt,
          hash: hash,
        );
      }
    }

    // Memory graph — per-session, packs 5 tables into one JSON.
    if (_memoryGraphStore != null) {
      final graphSessionIds = await _memoryGraphStore.getAllSessionIds();
      for (final sessionId in graphSessionIds) {
        final graph = await _memoryGraphStore.getBySessionId(sessionId);
        if (graph == null) continue;
        final hash = SyncSerialization.computeSyncHash(graph);
        final key = entryKey('memory_graph', sessionId);
        final prevEntry = previous.entries[key];
        final cloudEntry = cloudManifest?.entries[key];
        final updatedAt = _resolveUpdatedAt(
          hash: hash,
          prevEntry: prevEntry,
          cloudEntry: cloudEntry,
          now: now,
        );

        entries[key] = SyncManifestEntry(
          type: 'memory_graph',
          id: sessionId,
          path: cloudPath('memory_graph', sessionId),
          updatedAt: updatedAt,
          hash: hash,
        );
      }
    }

    if (_characterKnowledgeStore != null) {
      final sessionIds = await _characterKnowledgeStore.getAllSessionIds();
      for (final sessionId in sessionIds) {
        final knowledge = await _characterKnowledgeStore.getBySessionId(
          sessionId,
        );
        if (knowledge == null) continue;
        final hash = SyncSerialization.computeSyncHash(knowledge);
        final key = entryKey('character_knowledge', sessionId);
        final prevEntry = previous.entries[key];
        final cloudEntry = cloudManifest?.entries[key];
        final updatedAt = _resolveUpdatedAt(
          hash: hash,
          prevEntry: prevEntry,
          cloudEntry: cloudEntry,
          now: now,
        );
        entries[key] = SyncManifestEntry(
          type: 'character_knowledge',
          id: sessionId,
          path: cloudPath('character_knowledge', sessionId),
          updatedAt: updatedAt,
          hash: hash,
        );
      }
    }

    if (_sessionLorebookOverlayStore != null) {
      final sessionIds = await _sessionLorebookOverlayStore.getAllSessionIds();
      for (final sessionId in sessionIds) {
        final overlays = await _sessionLorebookOverlayStore.getBySessionId(
          sessionId,
        );
        if (overlays == null) continue;
        final hash = SyncSerialization.computeSyncHash(overlays);
        final key = entryKey('session_lorebook_overlays', sessionId);
        final updatedAt = _resolveUpdatedAt(
          hash: hash,
          prevEntry: previous.entries[key],
          cloudEntry: cloudManifest?.entries[key],
          now: now,
        );
        entries[key] = SyncManifestEntry(
          type: 'session_lorebook_overlays',
          id: sessionId,
          path: cloudPath('session_lorebook_overlays', sessionId),
          updatedAt: updatedAt,
          hash: hash,
        );
      }
      final chatSessionIds = sessions
          .map((session) => session.sessionId)
          .toSet();
      for (final previousEntry in previous.entries.values) {
        if (previousEntry.type != 'session_lorebook_overlays' ||
            entries.containsKey(previousEntry.key) ||
            !chatSessionIds.contains(previousEntry.id)) {
          continue;
        }
        final cloudEntry = cloudManifest?.entries[previousEntry.key];
        if (cloudEntry == null ||
            cloudEntry.deleted ||
            cloudEntry.hash != previousEntry.hash ||
            await isDeleted(previousEntry.type, previousEntry.id) ||
            await isDeleted('chat', previousEntry.id)) {
          continue;
        }
        // An accepted empty aggregate has no local rows to rebuild from.
        entries[previousEntry.key] = cloudEntry;
      }
    }

    if (_reconciliationStateStore != null) {
      final sessionIds = await _reconciliationStateStore.getAllSessionIds();
      for (final sessionId in sessionIds) {
        final state = await _reconciliationStateStore.getBySessionId(sessionId);
        if (state == null) continue;
        final hash = SyncSerialization.computeSyncHash(state);
        final key = entryKey('reconciliation_state', sessionId);
        final prevEntry = previous.entries[key];
        final cloudEntry = cloudManifest?.entries[key];
        final updatedAt = _resolveUpdatedAt(
          hash: hash,
          prevEntry: prevEntry,
          cloudEntry: cloudEntry,
          now: now,
        );
        entries[key] = SyncManifestEntry(
          type: 'reconciliation_state',
          id: sessionId,
          path: cloudPath('reconciliation_state', sessionId),
          updatedAt: updatedAt,
          hash: hash,
        );
      }
      final chatSessionIds = sessions
          .map((session) => session.sessionId)
          .toSet();
      for (final previousEntry in previous.entries.values) {
        if (previousEntry.type != 'reconciliation_state' ||
            entries.containsKey(previousEntry.key) ||
            !chatSessionIds.contains(previousEntry.id)) {
          continue;
        }
        final cloudEntry = cloudManifest?.entries[previousEntry.key];
        if (cloudEntry == null ||
            cloudEntry.deleted ||
            cloudEntry.hash != previousEntry.hash ||
            await isDeleted(previousEntry.type, previousEntry.id) ||
            await isDeleted('chat', previousEntry.id)) {
          continue;
        }
        // A cloud state may normalize to no durable runs (for example, stale
        // legacy anchors). Keep its accepted manifest marker so it is not
        // downloaded and rejected again on every pull.
        entries[previousEntry.key] = cloudEntry;
      }
    }

    await _addSingletons(entries, previous, now, cloudManifest, includeKeys);
    await _addDeletedEntries(entries, now);

    // An accepted deletion remains the base until a restore. Older writers
    // can omit it from their manifest, so keep it through empty sync cycles.
    for (final base in previous.entries.values) {
      if (base.deleted && !entries.containsKey(base.key)) {
        entries[base.key] = base;
      }
    }

    final acceptedLocalHashes = <String, String>{};
    if (applyAcceptedHashes) {
      for (final accepted in previous.acceptedLocalHashes.entries) {
        final entry = entries[accepted.key];
        final previousEntry = previous.entries[accepted.key];
        if (entry == null ||
            previousEntry == null ||
            entry.deleted != previousEntry.deleted ||
            !_isAccepted(entry, accepted.value)) {
          continue;
        }
        entries[accepted.key] = previousEntry.withParts(
          detail: previousEntry.detail ?? entry.detail,
          merged: previousEntry.merged,
        );
        acceptedLocalHashes[accepted.key] = entry.contentKey;
      }
    }

    return SyncManifest(
      deviceId: deviceId,
      createdAt: previous.createdAt,
      lastSync: previous.lastSync,
      entries: entries,
      acceptedLocalHashes: acceptedLocalHashes,
      localState: {
        ...previous.localState,
        _imageHashesKey: _imageHashes.toJson(),
      },
    );
  }

  static const _imageHashesKey = 'imageHashes';

  /// Versions before 18 recorded the hash without the detail.
  static bool _isAccepted(SyncManifestEntry local, String accepted) =>
      local.contentKey == accepted ||
      (local.detail != null &&
          !accepted.contains('+') &&
          local.hash == accepted);

  /// Decides manifest updatedAt without spurious "now" bumps on hash drift.
  static int _resolveUpdatedAt({
    required String hash,
    String? detail,
    required SyncManifestEntry? prevEntry,
    required SyncManifestEntry? cloudEntry,
    required int now,
  }) {
    bool same(SyncManifestEntry entry) =>
        entry.hash == hash &&
        (detail == null || entry.detail == null || entry.detail == detail);
    if (prevEntry != null && same(prevEntry)) return prevEntry.updatedAt;
    if (cloudEntry != null && same(cloudEntry)) return cloudEntry.updatedAt;
    if (prevEntry != null &&
        cloudEntry != null &&
        prevEntry.hash == cloudEntry.hash) {
      // Was aligned with cloud; local DB changed → treat as local edit.
      return now;
    }
    // No previous manifest entry — entity was never synced from this device.
    // Don't claim "now" (would always beat cloud); let entity-level updatedAt
    // (c.updatedAt, s.updatedAt) override if the entity was genuinely edited.
    return prevEntry?.updatedAt ?? 0;
  }

  /// Returns the size of the avatar file in bytes, or 0 if the file doesn't
  /// exist or avatarPath is null. The size is platform-neutral (same bytes on
  /// Android and Windows for the same image), unlike the path itself.
  static int _avatarFileSize(String? avatarPath, SyncImageStore? store) {
    if (avatarPath == null || avatarPath.isEmpty) return 0;
    if (store == null) return 0;
    try {
      final absPath = store.absolutePath(avatarPath);
      if (absPath == null) return 0;
      final file = File(absPath);
      if (!file.existsSync()) return 0;
      return file.lengthSync();
    } catch (_) {
      return 0;
    }
  }

  /// Remove device-specific fields from entity JSON before hashing so that
  /// the same logical entity produces the same hash on every device.
  /// avatarPath is replaced by _avatarFileSize (platform-neutral) so that
  /// a missing or changed avatar binary triggers a re-push without causing
  /// Android↔Windows false-conflicts from differing absolute paths.
  /// The size misses a new picture of the same size, and the gallery is not in
  /// here at all. Both have hashes of their own ([SyncManifestEntry.detail],
  /// [SyncManifestEntry.merged]), so that this one stays what older versions
  /// compute.
  static String profileHash(Map<String, dynamic> json, SyncImageStore? store) {
    final out = Map<String, dynamic>.from(json);
    final avatarPath = out['avatarPath'] as String?;
    out.remove('avatarPath');
    out.remove('gallery');
    out.remove(galleryRemovedKey);
    // Include avatar file size so that uploading/deleting the avatar binary
    // changes the hash and triggers a re-push, even when the JSON is unchanged.
    // Using file size (not path) keeps hashes consistent across platforms.
    final avatarSize = _avatarFileSize(avatarPath, store);
    if (avatarSize > 0) {
      out['_avatarFileSize'] = avatarSize;
    }
    return SyncSerialization.computeSyncHash(out);
  }

  Future<void> _addSingletons(
    Map<String, SyncManifestEntry> entries,
    SyncManifest previous,
    int now,
    SyncManifest? cloudManifest,
    bool includeKeys,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final singletons = <String, dynamic>{};

    final lorebooks = await _lorebookRepo.getAll()
      ..sort((a, b) => a.id.compareTo(b.id));
    singletons['lorebooks'] = lorebooks.map(LorebookCodec.encodeBook).toList();

    singletons['api_presets'] = SyncSerialization.apiPresetItems(
      await _apiRepo.getAll(),
      includeKeys: includeKeys,
    );

    final presets = await _presetRepo.getAll();
    singletons['theme_presets'] = [
      for (final p in presets)
        SyncSerialization.settingsPayload(p.toJson(), includeKeys: includeKeys),
    ];

    final uiThemes = await _themePresetRepo.getAll();
    singletons['ui_themes'] = uiThemes.map((t) => t.toJson()).toList();

    for (final entry in singletons.entries) {
      final type = entry.key;
      final items = entry.value as List;
      final hash = SyncSerialization.computeSyncHash(entry.value);
      final key = entryKey(type, type);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      final updatedAt = items.isEmpty
          ? 0
          : _resolveUpdatedAt(
              hash: hash,
              prevEntry: prevEntry,
              cloudEntry: cloudEntry,
              now: now,
            );

      entries[key] = SyncManifestEntry(
        type: type,
        id: type,
        path: cloudPath(type, type),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    // Character folders — singleton (all folders + members in one JSON).
    if (_characterFolderStore != null) {
      const type = 'character_folders';
      final data = await _characterFolderStore.getAll();
      final hash = SyncSerialization.computeSyncHash(data);
      final key = entryKey(type, type);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      final updatedAt = _resolveUpdatedAt(
        hash: hash,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );

      entries[key] = SyncManifestEntry(
        type: type,
        id: type,
        path: cloudPath(type, type),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    // Generic + preset folders — singleton (all folders + members in one JSON).
    if (_folderStore != null) {
      const type = 'folders';
      final data = await _folderStore.getAll();
      final hash = SyncSerialization.computeSyncHash(data);
      final key = entryKey(type, type);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      final updatedAt = _resolveUpdatedAt(
        hash: hash,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );

      entries[key] = SyncManifestEntry(
        type: type,
        id: type,
        path: cloudPath(type, type),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    // Theme folders — merge-only singleton, like usage statistics. The engine
    // folds the cloud copy in before building this, so the hash alone decides
    // whether it is pushed.
    if (_themeFolderStore != null) {
      const type = themeFoldersType;
      final payload = await _themeFolderStore.payload();
      final hash = SyncSerialization.computeSyncHash(payload);
      final key = entryKey(type, type);
      entries[key] = SyncManifestEntry(
        type: type,
        id: type,
        path: cloudPath(type, type),
        updatedAt: _resolveUpdatedAt(
          hash: hash,
          prevEntry: previous.entries[key],
          cloudEntry: cloudManifest?.entries[key],
          now: now,
        ),
        hash: hash,
      );
    }

    // Installed plugins — singleton; each item carries a hash of the
    // plugin's package. What they saved is an entry of its own, listed only
    // while keys are synced.
    if (_pluginStore != null) {
      for (final (type, payload) in [
        ('plugins', await _pluginStore.readPackages()),
        if (includeKeys) (pluginDataType, await _pluginStore.readData()),
      ]) {
        final hash = SyncSerialization.computeSyncHash(payload);
        final key = entryKey(type, type);
        final items = payload['plugins'];
        final empty =
            items is List && items.isEmpty ||
            items is Map && items.isEmpty && payload['shared'] == null;
        final updatedAt = empty
            ? 0
            : _resolveUpdatedAt(
                hash: hash,
                prevEntry: previous.entries[key],
                cloudEntry: cloudManifest?.entries[key],
                now: now,
              );
        entries[key] = SyncManifestEntry(
          type: type,
          id: type,
          path: cloudPath(type, type),
          updatedAt: updatedAt,
          hash: hash,
        );
      }
    }

    {
      const type = 'local_storage';
      final payload = SyncSerialization.readLocalStorage(
        prefs,
        includeKeys: includeKeys,
      );
      final hash = SyncSerialization.computeSyncHash(payload);
      final key = entryKey(type, type);
      final prevEntry = previous.entries[key];
      final cloudEntry = cloudManifest?.entries[key];
      final updatedAt = _resolveUpdatedAt(
        hash: hash,
        prevEntry: prevEntry,
        cloudEntry: cloudEntry,
        now: now,
      );

      entries[key] = SyncManifestEntry(
        type: type,
        id: type,
        path: cloudPath(type, type),
        updatedAt: updatedAt,
        hash: hash,
      );
    }

    // Usage statistics — merge-only singleton. The hash alone decides whether
    // it is pushed; it never takes part in conflict detection.
    {
      const type = usageStatsType;
      final payload = await UsageStatsLedger.payload(prefs);
      final hash = SyncSerialization.computeSyncHash(payload);
      final key = entryKey(type, type);
      entries[key] = SyncManifestEntry(
        type: type,
        id: type,
        path: cloudPath(type, type),
        updatedAt: _resolveUpdatedAt(
          hash: hash,
          prevEntry: previous.entries[key],
          cloudEntry: cloudManifest?.entries[key],
          now: now,
        ),
        hash: hash,
      );
    }
  }

  Future<void> _addDeletedEntries(
    Map<String, SyncManifestEntry> entries,
    int now,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_deletedKey);
    if (raw == null) return;

    final deleted = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
    for (final d in deleted) {
      final type = d['type'] as String;
      final id = d['id'] as String;
      final key = entryKey(type, id);
      if (!entries.containsKey(key)) {
        entries[key] = SyncManifestEntry(
          type: type,
          id: id,
          path: cloudPath(type, id),
          updatedAt: now,
          hash: '',
          deleted: true,
        );
      }
    }
  }

  @override
  Future<SyncManifest> readLocalManifest() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_manifestKey);
    if (raw == null) return const SyncManifest(deviceId: '', createdAt: 0);
    try {
      return SyncManifest.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const SyncManifest(deviceId: '', createdAt: 0);
    }
  }

  @override
  Future<void> writeLocalManifest(SyncManifest manifest) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_manifestKey, jsonEncode(manifest.toJson()));
  }

  Future<void> markDeleted(String type, String id) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_deletedKey);
    final deleted = raw != null
        ? (jsonDecode(raw) as List).cast<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
    deleted.add({'type': type, 'id': id});
    await prefs.setString(_deletedKey, jsonEncode(deleted));
  }

  @override
  Future<void> clearLocalManifest() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_manifestKey);
    await prefs.remove(_deletedKey);
  }

  @override
  Future<void> clearDeleted(Set<String> keys) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_deletedKey);
    if (raw == null || keys.isEmpty) return;
    final pending =
        (jsonDecode(raw) as List).cast<Map<String, dynamic>>().toList()
          ..removeWhere(
            (row) => keys.contains(
              entryKey(row['type'] as String, row['id'] as String),
            ),
          );
    if (pending.isEmpty) {
      await prefs.remove(_deletedKey);
    } else {
      await prefs.setString(_deletedKey, jsonEncode(pending));
    }
  }

  @override
  Future<bool> isDeleted(String type, String id) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_deletedKey);
    if (raw == null) return false;
    // Asked once per entry; the list is only read again when it changed.
    if (raw != _deletedRaw) {
      _deletedKeys = {
        for (final row in jsonDecode(raw) as List)
          entryKey((row as Map)['type'] as String, row['id'] as String),
      };
      _deletedRaw = raw;
    }
    return _deletedKeys.contains(entryKey(type, id));
  }

  String? _deletedRaw;
  Set<String> _deletedKeys = const {};
}

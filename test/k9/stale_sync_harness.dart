// Multi-device harness for K9B stale-sync PR-1 (ported from the
// investigation branch `codex/k9b-stale-sync`, f582234a).
//
// Every device gets its own in-memory stores and its own SharedPreferences
// snapshot (manifest, deletion list, device ID). All devices share one fake
// cloud. Each operation swaps the device's preferences in, runs the real
// SyncManifestBuilder + SyncEngine, and saves the preferences back, so the
// engine code under test is exactly the production code.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/application/character_deletion_store.dart';
import 'package:glaze_flutter/core/application/session_deletion_store.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/memory_entry_revisions.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/models/studio_config.dart';
import 'package:glaze_flutter/core/utils/sync_deletion_tracker.dart';
import 'package:glaze_flutter/features/cloud_sync/cloud_adapter.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_conflict.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_engine.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_manifest.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_push_plan.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_repo_interfaces.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ─── Shared cloud ───────────────────────────────────────────────────

class SharedFakeCloud implements CloudAdapter {
  final Map<String, String> files = {};
  final Set<String> uploadFailures = {};
  final Set<String> downloadFailures = {};
  void Function(String path)? beforeList;
  final Set<String> folders = {};
  final Set<String> listFailures = {};

  /// Every upload and picture download that got through, in order.
  final List<String> uploads = [];
  final List<String> pictureDownloads = [];

  /// Called after each successful upload, with its path.
  void Function(String path)? afterUpload;

  Future<bool> isConnected() async => true;
  @override
  Future<void> ensureFolder(String path) async {
    folders.add(path);
  }

  @override
  Future<void> upload(String path, String data) async {
    if (uploadFailures.contains(path)) throw Exception('upload failed: $path');
    files[path] = data;
    uploads.add(path);
    afterUpload?.call(path);
  }

  @override
  Future<void> uploadBinary(String path, Uint8List data) async {
    if (uploadFailures.contains(path)) throw Exception('upload failed: $path');
    files[path] = String.fromCharCodes(data);
    uploads.add(path);
  }

  @override
  Future<String> download(String path) async {
    if (downloadFailures.contains(path)) throw Exception('private-data');
    final data = files[path];
    if (data == null) throw CloudFileNotFoundException(path);
    return data;
  }

  @override
  Future<Uint8List> downloadBinary(String path) async {
    if (downloadFailures.contains(path)) throw Exception('private-data');
    final data = files[path];
    if (data == null) throw CloudFileNotFoundException(path);
    pictureDownloads.add(path);
    return Uint8List.fromList(data.codeUnits);
  }

  @override
  Future<void> deleteFile(String path) async => files.remove(path);

  /// What went to the trash: path to bytes. A folder takes its files along.
  final Map<String, String> trashed = {};
  final Set<String> trashFailures = {};
  void Function(String path)? afterTrash;

  @override
  Future<void> trash(String path) async {
    if (trashFailures.contains(path)) throw Exception('trash failed: $path');
    final gone = [
      for (final p in files.keys)
        if (p == path || p.startsWith('$path/')) p,
    ];
    if (gone.isEmpty) throw CloudFileNotFoundException(path);
    for (final p in gone) {
      trashed[p] = files.remove(p)!;
      afterTrash?.call(p);
    }
  }

  @override
  Future<void> deleteFolder(String path) async =>
      files.removeWhere((k, _) => k.startsWith(path));
  @override
  Future<List<CloudFileInfo>> listFolder(String path) async {
    beforeList?.call(path);
    if (listFailures.contains(path)) throw Exception('listing failed: $path');
    return _list(path);
  }

  List<CloudFileInfo> _list(String path) => files.keys
      .where((k) => k.startsWith(path))
      .map(
        (k) => CloudFileInfo(path: k, name: k.split('/').last, isFolder: false),
      )
      .toList();
  @override
  Future<Map<String, dynamic>?> getAccountInfo() async => {};
  @override
  Future<void> invalidateFolderCache() async {}

  // ── Inspection helpers ──
  SyncManifest? get manifest {
    final raw = files[cloudPath('manifest', 'manifest')];
    if (raw == null) return null;
    return SyncManifest.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Map<String, dynamic>? read(String type, String id) {
    final raw = files[cloudPath(type, id)];
    if (raw == null) return null;
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  List<String> singletonIds(String type) {
    final data = read(type, type);
    if (data == null) return const [];
    return [
      for (final item in (data['items'] as List).cast<Map<String, dynamic>>())
        item['id'] as String,
    ]..sort();
  }

  Map<String, String> singletonNames(String type) {
    final data = read(type, type);
    if (data == null) return const {};
    return {
      for (final item in (data['items'] as List).cast<Map<String, dynamic>>())
        item['id'] as String: item['name'] as String,
    };
  }
}

// ─── Per-device stores ──────────────────────────────────────────────

class _MapStore<T> {
  final Map<String, T> data = {};
  Future<List<T>> getAll() async => data.values.toList();
  Future<T?> getById(String id) async => data[id];
  Future<void> delete(String id) async => data.remove(id);
}

class CharacterStore extends _MapStore<Character>
    implements SyncCharacterStore {
  @override
  Future<void> put(Character c) async => data[c.id] = c;
}

class PersonaStore extends _MapStore<Persona> implements SyncPersonaStore {
  @override
  Future<void> put(Persona p) async => data[p.id] = p;
}

class PresetStore extends _MapStore<Preset> implements SyncPresetStore {
  @override
  Future<void> put(Preset p) async => data[p.id] = p;
}

class ApiStore extends _MapStore<ApiConfig> implements SyncApiConfigStore {
  @override
  Future<void> put(ApiConfig c) async => data[c.id] = c;
}

class LorebookStore extends _MapStore<Lorebook> implements SyncLorebookStore {
  Future<void> put(Lorebook l) async => data[l.id] = l;
  @override
  Future<void> putAll(
    List<Lorebook> lorebooks, {
    bool keepUnreadable = true,
  }) async {
    for (final l in lorebooks) {
      data[l.id] = l;
    }
  }
}

class StudioConfigStore extends _MapStore<StudioConfig>
    implements SyncStudioConfigStore {
  @override
  Future<void> put(StudioConfig config) async =>
      data[config.sessionId] = config;
}

class StudioPresetStore extends _MapStore<StudioPreset>
    implements SyncStudioPresetStore {
  @override
  Future<void> put(StudioPreset preset) async => data[preset.id] = preset;

  final Map<String, Map<String, Object?>> parts = {};
  @override
  Future<Map<String, Object?>?> unreadableParts(String id) async =>
      parts[id] ?? const {};
  @override
  Future<void> putWithParts(
    StudioPreset preset,
    Map<String, Object?> parts,
  ) async {
    await put(preset);
    this.parts[preset.id] = parts;
  }
}

class ChatStore implements SyncChatStore {
  final Map<String, ChatSession> data = {};
  @override
  Future<ChatSession?> mutateSession({
    required String sessionId,
    required ChatSession? Function(ChatSession session) mutate,
  }) async {
    final session = data[sessionId];
    final changed = session == null ? null : mutate(session);
    return changed == null ? null : data[sessionId] = changed;
  }

  static SessionMetadata metadataOf(ChatSession s) => SessionMetadata(
    sessionId: s.id,
    characterId: s.characterId,
    sessionIndex: s.sessionIndex,
    updatedAt: s.updatedAt,
    messageCount: s.messages.length,
    lastMessageContent: s.messages.lastOrNull?.content ?? '',
    lastMessageTimestamp: 0,
  );

  @override
  Future<List<SessionMetadata>> getAllSessionMetadata() async => [
    for (final s in data.values) metadataOf(s),
  ];
  @override
  Future<ChatSession?> getById(String id) async => data[id];
  /// Called after each write.
  void Function()? onPut;

  @override
  Future<void> put(ChatSession s) async {
    data[s.id] = s;
    onPut?.call();
  }

  Future<void> delete(String id) async => data.remove(id);
}

class MemoryBookStore implements SyncMemoryBookStore {
  final Map<String, MemoryBook> data = {};
  @override
  Future<List<MemoryBook>> getAll() async => data.values.toList();
  @override
  Future<MemoryBook?> getBySessionId(String sessionId) async => data[sessionId];
  @override
  Future<void> put(MemoryBook book) async {
    // Refuses another text history of the same memory, like the real one.
    final stored = {
      for (final e in data[book.sessionId]?.entries ?? const <MemoryEntry>[])
        e.id: e,
    };
    data[book.sessionId] = book.copyWith(
      entries: [
        for (final e in book.entries)
          MemoryEntryRevisions.prepare(e, stored[e.id]),
      ],
    );
  }
  @override
  Future<void> deleteBySessionId(String sessionId) async =>
      data.remove(sessionId);
}

class EmbeddingStore implements SyncEmbeddingStore {
  @override
  Future<void> deleteBySourceId(String sourceId) async {}
}

class ImageStore implements SyncImageStore {
  @override
  String? absolutePath(String? relativePath) => null;
  @override
  Future<String> saveBytes(
    Uint8List bytes,
    String subfolder,
    String filename,
    String ext,
  ) async => '$subfolder/$filename.$ext';
}

/// Pictures in a real folder, the way `ImageStorageService` keeps them.
class DiskImageStore implements ImageStore, SyncThumbnailStore {
  final Directory root;
  DiskImageStore(this.root);

  /// Bytes of the picture each thumbnail was made from.
  final Map<String, List<int>> thumbnails = {};

  File file(String path) => File('${root.path}/$path');

  @override
  String? absolutePath(String? relativePath) =>
      relativePath == null || relativePath.isEmpty
      ? null
      : file(relativePath).path;

  @override
  Future<String> saveBytes(
    Uint8List bytes,
    String subfolder,
    String filename,
    String ext,
  ) async => write('$subfolder/$filename.$ext', bytes);

  @override
  Future<void> saveThumbnail(String name, Uint8List imageBytes) async =>
      thumbnails[name] = imageBytes;

  String write(String path, List<int> bytes) {
    file(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
    return path;
  }
}

class ThemeStore implements SyncThemePresetStore {
  List<ThemePreset> data = [];
  @override
  Future<List<ThemePreset>> getAll() async => data;
  @override
  Future<void> putAll(List<ThemePreset> presets) async =>
      data = List.of(presets);
}

class _SessionRowStore {
  final Map<String, List<Map<String, dynamic>>> data = {};
  Future<List<String>> getAllSessionIds() async => data.keys.toList();
  Future<List<Map<String, dynamic>>> getBySessionId(String sid) async =>
      data[sid] ?? [];
  Future<void> deleteBySessionId(String sid) async => data.remove(sid);
  Future<void> applyBySessionId(
    String sid,
    List<Map<String, dynamic>> rows,
  ) async {
    data[sid] = List.of(rows);
  }

  Future<void> insertRaw(Map<String, dynamic> row) async =>
      data.putIfAbsent(row['sessionId'] as String? ?? '', () => []).add(row);
}

class TrackerSnapshotStore extends _SessionRowStore
    implements SyncTrackerSnapshotStore {}

class TrackerValueStore extends _SessionRowStore
    implements SyncTrackerValueStore {}

/// Wholesale-replace folder store, same contract as the production
/// `FolderSyncStore` on main (`applyAll` replaces everything it is given).
class FolderStore implements SyncFolderStore, SyncCharacterFolderStore {
  Map<String, dynamic> data = {
    'genericFolders': <Map<String, dynamic>>[],
    'genericMembers': <Map<String, dynamic>>[],
  };

  @override
  Future<Map<String, dynamic>> getAll() async =>
      jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
  @override
  Future<void> applyAll(Map<String, dynamic> incoming) async =>
      data = jsonDecode(jsonEncode(incoming)) as Map<String, dynamic>;

  List<String> get folderIds => [
    for (final f in (data['genericFolders'] as List))
      (f as Map)['id'] as String,
  ]..sort();

  void addFolder(String id, String name) {
    (data['genericFolders'] as List).add({
      'id': id,
      'name': name,
      'domain': 'lorebook',
    });
  }
}

class SessionDeletions implements SessionDeletionStore {
  final ChatStore chats;
  SessionDeletions(this.chats);
  @override
  Future<void> deleteSession(String sessionId) => chats.delete(sessionId);
}

class CharacterDeletions implements CharacterDeletionStore {
  final CharacterStore characters;
  final ChatStore chats;
  CharacterDeletions(this.characters, this.chats);
  @override
  Future<CharacterDeletionResult> deleteCharacters(Set<String> ids) async {
    chats.data.removeWhere((_, chat) => ids.contains(chat.characterId));
    for (final id in ids) {
      await characters.delete(id);
    }
    return CharacterDeletionResult(
      characterIds: ids,
      sessionIds: const {},
      studioConfigSessionIds: const {},
      detachedLorebookIds: const {},
    );
  }
}

/// SyncManifestProvider backed by the real SyncManifestBuilder, which keeps
/// its state in SharedPreferences (swapped per device by [Device.run]).
class PrefsManifestProvider implements SyncManifestProvider {
  final SyncManifestBuilder builder;
  PrefsManifestProvider(this.builder);

  @override
  Future<SyncManifest> buildLocalManifest({
    SyncManifest? cloudManifest,
    bool applyAcceptedHashes = true,
  }) => builder.buildLocalManifest(
    cloudManifest: cloudManifest,
    applyAcceptedHashes: applyAcceptedHashes,
  );
  @override
  Future<SyncManifest> readLocalManifest() => builder.readLocalManifest();
  @override
  Future<void> writeLocalManifest(SyncManifest m) =>
      builder.writeLocalManifest(m);
  Future<void> clearLocalManifest() => builder.clearLocalManifest();
  @override
  Future<void> clearDeleted(Set<String> keys) => builder.clearDeleted(keys);
  @override
  Future<String> getDeviceId() => builder.getDeviceId();
  @override
  Future<bool> isDeleted(String type, String id) => builder.isDeleted(type, id);
}

// ─── Device ─────────────────────────────────────────────────────────

class Device {
  final String name;
  final SharedFakeCloud cloud;
  Map<String, Object> prefs = {};

  final characters = CharacterStore();
  final chats = ChatStore();
  final personas = PersonaStore();
  final presets = PresetStore();
  final apiConfigs = ApiStore();
  final memoryBooks = MemoryBookStore();
  final lorebooks = LorebookStore();
  final themes = ThemeStore();
  final studioConfigs = StudioConfigStore();
  final studioPresets = StudioPresetStore();
  final folders = FolderStore();
  final characterFolders = FolderStore();
  final trackerSnapshots = TrackerSnapshotStore();
  final trackerValues = TrackerValueStore();
  final ImageStore images;

  /// Conflicts reported by the most recent pull.
  final List<SyncConflict> conflicts = [];

  late final SyncManifestBuilder _builder = SyncManifestBuilder(
    characterRepo: characters,
    chatRepo: chats,
    personaRepo: personas,
    presetRepo: presets,
    apiRepo: apiConfigs,
    memoryBookRepo: memoryBooks,
    lorebookRepo: lorebooks,
    themePresetRepo: themes,
    trackerSnapshotStore: trackerSnapshots,
    trackerValueStore: trackerValues,
    studioConfigStore: studioConfigs,
    studioPresetStore: studioPresets,
    characterFolderStore: characterFolders,
    folderStore: folders,
    imageStore: images,
  );

  late final SyncEngine _engine = SyncEngine(
    _through?.call(cloud) ?? cloud,
    PrefsManifestProvider(_builder),
    characters,
    chats,
    personas,
    presets,
    apiConfigs,
    memoryBooks,
    lorebooks,
    EmbeddingStore(),
    images,
    themes,
    trackerSnapshots,
    trackerValues,
    studioConfigs,
    studioPresets,
    null,
    characterFolders,
    folders,
    null,
    null,
    SessionDeletions(chats),
    CharacterDeletions(characters, chats),
    (links) async => (await SharedPreferences.getInstance()).setString(
      _linksKey,
      jsonEncode(links.toJson()),
    ),
    null,
    null,
    null,
    0,
    Duration.zero,
  );

  /// What stands between the engine and [cloud].
  final CloudAdapter Function(CloudAdapter cloud)? _through;

  Device(this.name, this.cloud, {ImageStore? images, this._through})
    : images = images ?? ImageStore();

  static const _linksKey = 'lorebookActivations';

  /// Which characters and chats use which lorebooks.
  LorebookActivations get links => prefs[_linksKey] == null
      ? const LorebookActivations()
      : LorebookActivations.fromJson(
          jsonDecode(prefs[_linksKey]! as String) as Map<String, dynamic>,
        );
  set links(LorebookActivations value) =>
      prefs[_linksKey] = jsonEncode(value.toJson());

  /// Runs [op] with this device's SharedPreferences, then saves them back.
  Future<T> run<T>(Future<T> Function() op) async {
    SharedPreferences.setMockInitialValues(Map.of(prefs));
    try {
      return await op();
    } finally {
      final p = await SharedPreferences.getInstance();
      prefs = {for (final k in p.getKeys()) k: p.get(k)!};
      // Keep wall-clock order strict between devices' manifest timestamps.
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }
  }

  /// "Push" button and auto-sync after N messages (`SyncService.fullPush`).
  Future<SyncPushResult> push({bool includeApiKeys = false}) => run(
    () => _engine.pushEntities(
      onProgress: (_) {},
      includeApiKeys: includeApiKeys,
    ),
  );

  /// "Pull" button (`SyncService.fullPull`). Collects conflicts.
  Future<List<SyncConflict>> pull() => run(() async {
    conflicts.clear();
    await _engine.pullEntities(onProgress: (_) {}, onConflict: conflicts.add);
    return List.of(conflicts);
  });

  /// `SyncService.fullSync`: push, then pull, then push what the pull combined.
  Future<List<SyncConflict>> fullSync() async {
    await push();
    final found = await pull();
    if (found.isEmpty && _engine.leftToUpload) await push();
    return found;
  }

  Future<void> deleteChat(String id) => run(() async {
    await chats.delete(id);
    for (final type in ['chat', 'tracker_snapshot', 'tracker_value']) {
      await SyncDeletionTracker.record(type, id);
    }
  });

  Future<void> resolveMixed(List<String> order, Set<String> cloudKeys) =>
      run(() async {
        for (final key in order) {
          final c = conflicts.singleWhere((c) => c.key == key);
          await _engine.resolveConflict(
            c,
            cloudKeys.contains(key) ? 'cloud' : 'local',
          );
        }
        await _engine.applyPendingPull(
          onProgress: (_) {},
          resolvedAsCloud: cloudKeys.toList(),
          pushLocalChanges: true,
        );
      });

  /// Resolves the pending conflicts one by one, then applies the pending
  /// pull: the sheet's per-row buttons (`SyncService.resolveConflict`, then
  /// `applyPendingPullAfterResolve`).
  Future<void> resolveEach(String choice) => run(() async {
    final pending = List.of(conflicts);
    conflicts.clear();
    for (final c in pending) {
      await _engine.resolveConflict(c, choice);
    }
    await _engine.applyPendingPull(
      onProgress: (_) {},
      resolvedAsCloud: choice == 'cloud'
          ? [for (final c in pending) c.key]
          : null,
      pushLocalChanges: choice == 'local',
    );
  });

  /// What an older build left behind for an unresolved conflict or a
  /// "keep local" choice: the current local state recorded as synced.
  Future<void> writeLegacyManifest() => run(() async {
    final m = await _builder.buildLocalManifest();
    await _builder.writeLocalManifest(m);
  });

  /// To be used inside [run].
  Future<void> writeManifest(SyncManifest m) => _builder.writeLocalManifest(m);

  /// The manifest this device keeps (its bases).
  Future<SyncManifest> localManifest() =>
      run(() => _builder.readLocalManifest());

  /// Resolves every pending conflict as [choice] (`cloud` or `local`), the
  /// way `SyncService.resolveAllConflictsAndApply` does.
  Future<void> resolveAll(String choice) => run(() async {
    final keys = conflicts.map((c) => c.key).toList();
    conflicts.clear();
    await _engine.applyPendingPull(
      onProgress: (_) {},
      resolvedAsCloud: choice == 'cloud' ? keys : null,
      pushLocalChanges: choice == 'local',
    );
  });

  /// What the app does when the user deletes a character.
  Future<void> deleteCharacter(String id) => run(() async {
    await characters.delete(id);
    await SyncDeletionTracker.record('character', id);
  });

  List<String> get lorebookIds => lorebooks.data.keys.toList()..sort();
  List<String> get apiIds => apiConfigs.data.keys.toList()..sort();
  List<String> get presetIds => presets.data.keys.toList()..sort();
  List<String> get characterIds => characters.data.keys.toList()..sort();
}

Lorebook lorebook(String id, [String? name]) =>
    Lorebook(id: id, name: name ?? id);
ApiConfig api(String id, [String? name]) => ApiConfig(id: id, name: name ?? id);
Preset preset(String id, [String? name]) => Preset(id: id, name: name ?? id);
Character character(String id, {String? name, int updatedAt = 0}) =>
    Character(id: id, name: name ?? id, updatedAt: updatedAt);
int nowMs() => DateTime.now().millisecondsSinceEpoch;

/// Device A with a populated library, synced to an empty cloud.
Future<Device> seededDevice(SharedFakeCloud cloud) async {
  final a = Device('A', cloud);
  a.lorebooks.data
    ..['L1'] = lorebook('L1')
    ..['L2'] = lorebook('L2');
  a.apiConfigs.data['P1'] = api('P1');
  a.presets.data['R1'] = preset('R1');
  a.folders.addFolder('F1', 'Fantasy');
  a.characters.data['X'] = character('X', updatedAt: nowMs());
  await a.push();
  return a;
}

/// A second device that has pulled everything from [cloud].
Future<Device> syncedPeer(String name, SharedFakeCloud cloud) async {
  final d = Device(name, cloud);
  final conflicts = await d.pull();
  expect(conflicts, isEmpty, reason: '$name first pull has no conflicts');
  return d;
}

List<String> keys(List<SyncConflict> conflicts) => [
  for (final c in conflicts) c.key,
];

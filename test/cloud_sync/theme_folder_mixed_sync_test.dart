// Theme folders across devices on one mocked cloud account, including builds
// that predate the `theme_folders` singleton. All data is synthetic.
import 'dart:convert';

import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/folder_repo.dart';
import 'package:glaze_flutter/core/db/repositories/lorebook_repo.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/db/repositories/preset_folder_repo.dart';
import 'package:glaze_flutter/core/models/folder.dart';
import 'package:glaze_flutter/features/cloud_sync/adapters/folder_sync_store.dart';
import 'package:glaze_flutter/features/cloud_sync/adapters/theme_folder_sync_journal.dart';
import 'package:glaze_flutter/features/cloud_sync/adapters/theme_folder_sync_store.dart';
import 'package:glaze_flutter/features/cloud_sync/services/folder_sync_scope.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_conflict.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_engine.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_manifest.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_repo_interfaces.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_preset_storage.dart';

import '../sync_lifecycle_test.dart'
    show
        FakeApiConfigStore,
        FakeCharacterDeletionStore,
        FakeCharacterStore,
        FakeChatStore,
        FakeCloudAdapter,
        FakeEmbeddingStore,
        FakeImageStore,
        FakeLorebookStore,
        FakeMemoryBookStore,
        FakePersonaStore,
        FakePresetStore,
        FakeSessionDeletionStore,
        FakeStudioConfigStore,
        FakeStudioPresetStore,
        FakeThemePresetStore,
        FakeTrackerSnapshotStore,
        FakeTrackerValueStore;
import 'theme_folder_sync_store_test.dart' show Clock, MemoryStateStorage;

/// Runs [beforeSecondPayload] when sync asks for the payload a second time in
/// one push: after the manifest is built, before the upload.
class EditDuringPush implements SyncThemeFolderStore {
  final ThemeFolderSyncStore inner;
  Future<void> Function()? beforeSecondPayload;
  int _calls = 0;
  EditDuringPush(this.inner);

  @override
  Future<Map<String, dynamic>> payload() async {
    _calls++;
    final edit = beforeSecondPayload;
    if (_calls == 2 && edit != null) {
      beforeSecondPayload = null;
      await edit();
    }
    return inner.payload();
  }

  @override
  Future<void> merge({
    Map<String, dynamic>? cloud,
    Map<String, dynamic>? foldersMirror,
  }) => inner.merge(cloud: cloud, foldersMirror: foldersMirror);

  @override
  Future<ThemeFolderOwnership> ownership() => inner.ownership();

  void reset() => _calls = 0;
}

/// The build that shipped before theme folders: `FolderDomain` had no
/// `theme`, so `fromWireName` turned it into `lorebook` on the way out.
class PreK8FolderSyncStore extends _WholesaleFolderSyncStore {
  PreK8FolderSyncStore(super.db);
  static const _known = {'lorebook', 'persona', 'imageStyle', 'regex'};
  @override
  String outgoingDomain(String domain) =>
      _known.contains(domain) ? domain : 'lorebook';
}

/// K8 as merged (`7f02712e`): knows `theme`, still replaces every folder.
class UnfixedK8FolderSyncStore extends _WholesaleFolderSyncStore {
  UnfixedK8FolderSyncStore(super.db);
  @override
  String outgoingDomain(String domain) =>
      FolderDomain.fromWireName(domain).wireName;
}

abstract class _WholesaleFolderSyncStore implements SyncFolderStore {
  final AppDatabase db;
  _WholesaleFolderSyncStore(this.db);

  String outgoingDomain(String domain);

  @override
  Future<Map<String, dynamic>> getAll() async {
    final repo = FolderRepo(db);
    final rows =
        await (db.select(db.folders)..orderBy([
              (t) => OrderingTerm.asc(t.domain),
              (t) => OrderingTerm.asc(t.sortOrder),
              (t) => OrderingTerm.asc(t.createdAt),
            ]))
            .get();
    return {
      '__folders': true,
      'genericFolders': [
        for (final f in rows)
          {
            'folderId': f.folderId,
            'domain': outgoingDomain(f.domain),
            'name': f.name,
            'color': f.color,
            'sortOrder': f.sortOrder,
            'createdAt': f.createdAt,
            'updatedAt': f.updatedAt,
          },
      ],
      'genericMembers': [
        for (final m in await repo.getAllMembers())
          {
            'folderId': m.folderId,
            'memberId': m.memberId,
            'addedAt': m.addedAt,
          },
      ],
      'presetFolders': const <Object>[],
      'presetMembers': const <Object>[],
    };
  }

  @override
  Future<void> applyAll(Map<String, dynamic> data) async {
    final repo = FolderRepo(db);
    await db.transaction(() async {
      await repo.deleteAllFoldersAndMembers();
      for (final json
          in (data['genericFolders'] as List).cast<Map<String, dynamic>>()) {
        await repo.upsertFolderRaw(
          FolderRow(
            folderId: json['folderId'] as String,
            domain: json['domain'] as String,
            name: json['name'] as String? ?? '',
            color: json['color'] as String?,
            sortOrder: json['sortOrder'] as int? ?? 0,
            createdAt: json['createdAt'] as int? ?? 0,
            updatedAt: json['updatedAt'] as int? ?? 0,
          ),
        );
      }
      for (final json
          in (data['genericMembers'] as List).cast<Map<String, dynamic>>()) {
        await repo.upsertMemberRaw(
          FolderMemberRow(
            folderId: json['folderId'] as String,
            memberId: json['memberId'] as String,
            addedAt: json['addedAt'] as int? ?? 0,
          ),
        );
      }
    });
  }
}

enum Build { fixed, unfixedK8, preK8 }

class DeviceManifestProvider implements SyncManifestProvider {
  final SyncManifestBuilder builder;
  String? stored;
  DeviceManifestProvider(this.builder);

  Future<void> _expose() async {
    final prefs = await SharedPreferences.getInstance();
    if (stored == null) {
      await prefs.remove('gz_sync_manifest_v2');
    } else {
      await prefs.setString('gz_sync_manifest_v2', stored!);
    }
  }

  @override
  Future<SyncManifest> buildLocalManifest({
    SyncManifest? cloudManifest,
    bool applyAcceptedHashes = true,
  }) async {
    await _expose();
    return builder.buildLocalManifest(
      cloudManifest: cloudManifest,
      applyAcceptedHashes: applyAcceptedHashes,
    );
  }

  @override
  Future<SyncManifest> readLocalManifest() async => stored == null
      ? const SyncManifest(deviceId: '', createdAt: 0)
      : SyncManifest.fromJson(jsonDecode(stored!) as Map<String, dynamic>);

  @override
  Future<void> writeLocalManifest(SyncManifest manifest) async =>
      stored = jsonEncode(manifest.toJson());

  @override
  Future<void> clearLocalManifest() async => stored = null;

  @override
  Future<void> clearDeleted(Set<String> keys) async {}

  @override
  Future<bool> isDeleted(String type, String id) async => false;

  @override
  Future<String> getDeviceId() async => 'device';
}

/// One installation: its own database, manifest and theme folder state.
class Device {
  final Build build;
  final FakeCloudAdapter cloud;
  final AppDatabase db = AppDatabase.forTesting(NativeDatabase.memory());
  final MemoryStateStorage state;
  final Clock clock;
  late final FolderRepo folders = FolderRepo(db);
  late final ThemeFolderSyncStore? themeStore;

  /// What sync talks to: [themeStore], possibly wrapped by a test.
  late final SyncThemeFolderStore? syncThemeStore;
  late final SyncFolderStore folderStore;
  late final SyncEngine engine;
  late final DeviceManifestProvider manifest;

  /// [makeThemeStore] replaces the default store (no repair lookups);
  /// [wrapThemeStore] lets a test observe what sync asks of it.
  Device(
    this.build,
    this.cloud,
    this.clock, {
    MemoryStateStorage? state,
    ThemeFolderSyncStore Function(AppDatabase db, MemoryStateStorage state)?
    makeThemeStore,
    SyncThemeFolderStore Function(ThemeFolderSyncStore store)? wrapThemeStore,
  }) : state = state ?? MemoryStateStorage() {
    themeStore = build != Build.fixed
        ? null
        : makeThemeStore?.call(db, this.state) ??
              ThemeFolderSyncStore(
                db,
                storage: this.state,
                now: clock.call,
                // The app always passes the lookups; no lorebooks here.
                lorebookIds: () async => <String>{},
              );
    final store = themeStore;
    syncThemeStore = store == null
        ? null
        : wrapThemeStore?.call(store) ?? store;
    folderStore = switch (build) {
      Build.fixed => FolderSyncStore(
        db,
        folders,
        PresetFolderRepo(db),
        syncThemeStore,
      ),
      Build.unfixedK8 => UnfixedK8FolderSyncStore(db),
      Build.preK8 => PreK8FolderSyncStore(db),
    };
    final characters = FakeCharacterStore();
    final chats = FakeChatStore();
    final personas = FakePersonaStore();
    final presets = FakePresetStore();
    final apiConfigs = FakeApiConfigStore();
    final memoryBooks = FakeMemoryBookStore();
    final lorebooks = FakeLorebookStore();
    final uiThemes = FakeThemePresetStore();
    final studioConfigs = FakeStudioConfigStore();
    final studioPresets = FakeStudioPresetStore();
    final trackerSnapshots = FakeTrackerSnapshotStore();
    final trackerValues = FakeTrackerValueStore();
    manifest = DeviceManifestProvider(
      SyncManifestBuilder(
        characterRepo: characters,
        chatRepo: chats,
        personaRepo: personas,
        presetRepo: presets,
        apiRepo: apiConfigs,
        memoryBookRepo: memoryBooks,
        lorebookRepo: lorebooks,
        themePresetRepo: uiThemes,
        trackerSnapshotStore: trackerSnapshots,
        trackerValueStore: trackerValues,
        studioConfigStore: studioConfigs,
        studioPresetStore: studioPresets,
        folderStore: folderStore,
        themeFolderStore: syncThemeStore,
      ),
    );
    engine = SyncEngine(
      cloud,
      manifest,
      characters,
      chats,
      personas,
      presets,
      apiConfigs,
      memoryBooks,
      lorebooks,
      FakeEmbeddingStore(),
      FakeImageStore(),
      uiThemes,
      trackerSnapshots,
      trackerValues,
      studioConfigs,
      studioPresets,
      null,
      null,
      folderStore,
      null,
      null,
      FakeSessionDeletionStore(chats),
      FakeCharacterDeletionStore(characters),
      (_) async {},
      null,
      null,
      null,
      0,
      Duration.zero,
      null,
      syncThemeStore,
    );
  }

  /// Pull, then push. With [pushFirst], the order of the app's "full" sync.
  /// Conflicts on other entries are left pending, as the app leaves them.
  Future<void> sync({bool pushFirst = false}) async {
    Future<void> push() =>
        engine.pushEntities(onProgress: (_) {}, includeApiKeys: false);
    Future<void> pull() =>
        engine.pullEntities(onProgress: (_) {}, onConflict: (_) {});
    if (pushFirst) {
      await push();
      await pull();
    } else {
      await pull();
      await push();
    }
  }

  Future<void> putFolder(
    String id,
    String name, {
    String domain = 'theme',
    int updatedAt = 100,
    int sortOrder = 0,
  }) => folders.upsertFolderRaw(
    FolderRow(
      folderId: id,
      domain: domain,
      name: name,
      sortOrder: sortOrder,
      createdAt: 10,
      updatedAt: updatedAt,
    ),
  );

  Future<void> addMember(String folderId, String memberId, {int at = 100}) =>
      folders.upsertMemberRaw(
        FolderMemberRow(folderId: folderId, memberId: memberId, addedAt: at),
      );

  Future<Map<String, String>> themeFolders() async => {
    for (final f in await folders.getFolders(FolderDomain.theme)) f.id: f.name,
  };

  Future<Set<String>> lorebookFolderIds() async => {
    for (final f in await folders.getFolders(FolderDomain.lorebook)) f.id,
  };

  Future<Set<String>> members(String folderId) async => {
    for (final m in await folders.getAllMembers())
      if (m.folderId == folderId) m.memberId,
  };

  /// A pull that reports its conflicts, as the sync sheet lists them.
  Future<List<SyncConflict>> pull() async {
    final found = <SyncConflict>[];
    await engine.pullEntities(onProgress: (_) {}, onConflict: found.add);
    return found;
  }

  /// Push alone; returns how many entries waited for a pull.
  Future<int> push() async => (await engine.pushEntities(
    onProgress: (_) {},
    includeApiKeys: false,
  )).needsPull;

  /// Resolves [conflicts] one by one, then applies the pending pull, as the
  /// sync sheet does.
  Future<void> resolve(List<SyncConflict> conflicts, String choice) async {
    for (final c in conflicts) {
      await engine.resolveConflict(c, choice);
    }
    await engine.applyPendingPull(
      onProgress: (_) {},
      resolvedAsCloud: choice == 'cloud'
          ? [for (final c in conflicts) c.key]
          : null,
      pushLocalChanges: choice == 'local',
    );
  }

  Future<void> close() => db.close();
}

void main() {
  late FakeCloudAdapter cloud;
  late Clock clock;
  final devices = <Device>[];

  Device device(
    Build build, {
    MemoryStateStorage? state,
    ThemeFolderSyncStore Function(AppDatabase db, MemoryStateStorage state)?
    makeThemeStore,
    SyncThemeFolderStore Function(ThemeFolderSyncStore store)? wrapThemeStore,
  }) {
    final d = Device(
      build,
      cloud,
      clock,
      state: state,
      makeThemeStore: makeThemeStore,
      wrapThemeStore: wrapThemeStore,
    );
    devices.add(d);
    return d;
  }

  /// Domain of [folderId] in the cloud `folders` payload.
  String? cloudDomainOf(String folderId) {
    final raw = cloud.files[cloudPath('folders', 'folders')];
    if (raw == null) return null;
    for (final f in (jsonDecode(raw) as Map)['genericFolders'] as List) {
      if ((f as Map)['folderId'] == folderId) return f['domain'] as String?;
    }
    return null;
  }

  bool manifestLists(String type) {
    final raw = cloud.files[cloudPath('manifest', 'manifest')];
    if (raw == null) return false;
    final entries =
        (jsonDecode(raw) as Map<String, dynamic>)['entries'] as Map? ?? {};
    return entries.containsKey(entryKey(type, type));
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    cloud = FakeCloudAdapter();
    clock = Clock();
  });

  tearDown(() async {
    for (final d in devices) {
      await d.close();
    }
    devices.clear();
  });

  test(
    'upgrade keeps K8 theme folders, members, order and other domains',
    () async {
      // A K8 device synced theme folders through the generic payload only.
      final k8 = device(Build.unfixedK8);
      await k8.putFolder('f1', 'Dark', sortOrder: 5);
      await k8.putFolder('f2', 'Light', sortOrder: 2);
      await k8.addMember('f1', 't1');
      await k8.addMember('f1', 't2');
      await k8.putFolder('l1', 'Worlds', domain: 'lorebook');
      await k8.addMember('l1', 'book-1');
      await k8.sync();
      expect(
        cloud.files.containsKey(cloudPath(themeFoldersType, themeFoldersType)),
        isFalse,
      );

      // The same profile after the update, and a second, fresh device.
      final same = device(Build.fixed);
      for (final f in await k8.folders.getAllFolderRows()) {
        await same.folders.upsertFolderRaw(f);
      }
      for (final m in await k8.folders.getAllMembers()) {
        await same.folders.upsertMemberRaw(m);
      }
      same.manifest.stored = k8.manifest.stored;
      await same.sync();
      final fresh = device(Build.fixed);
      await fresh.sync();

      for (final d in [same, fresh]) {
        expect(await d.themeFolders(), {'f1': 'Dark', 'f2': 'Light'});
        final ordered = await d.folders.getFolders(FolderDomain.theme);
        expect(ordered.map((f) => f.id), ['f2', 'f1']);
        expect(await d.members('f1'), {'t1', 't2'});
        expect(await d.lorebookFolderIds(), {'l1'});
        expect(await d.members('l1'), {'book-1'});
      }
      expect(manifestLists(themeFoldersType), isTrue);
    },
  );

  test('three devices: an old build in between overwrites nothing', () async {
    final a = device(Build.fixed);
    final old = device(Build.preK8);
    final c = device(Build.fixed);

    await a.putFolder('x', 'Dark', updatedAt: 100);
    await a.addMember('x', 't1');
    await a.putFolder('l1', 'Worlds', domain: 'lorebook');
    await a.sync();
    await c.sync();
    await old.sync();
    expect(await c.themeFolders(), {'x': 'Dark'});

    // A edits, then the old build syncs and drops the entry from the manifest.
    clock.now = 2000;
    await a.putFolder('x', 'Dark (A)', updatedAt: 2000);
    await a.addMember('x', 't2', at: 2000);
    await a.sync();
    await old.sync();
    // A real older build rewrites the manifest from its own entries, so the
    // entry disappears. The old device here runs the current engine, which
    // keeps other devices' entries (stale-sync PR-1), so drop it the way the
    // older engine does.
    final manifestPath = cloudPath('manifest', 'manifest');
    final rewritten =
        jsonDecode(cloud.files[manifestPath]!) as Map<String, dynamic>;
    (rewritten['entries'] as Map).remove(
      entryKey(themeFoldersType, themeFoldersType),
    );
    cloud.files[manifestPath] = jsonEncode(rewritten);
    expect(
      manifestLists(themeFoldersType),
      isFalse,
      reason: 'the old build rewrites the manifest without the entry',
    );

    // C edits without having seen A's edit, then syncs.
    clock.now = 3000;
    await c.putFolder('y', 'Light', updatedAt: 3000);
    await c.sync();
    await a.sync();

    for (final d in [a, c]) {
      expect(await d.themeFolders(), {'x': 'Dark (A)', 'y': 'Light'});
      expect(await d.members('x'), {'t1', 't2'});
      expect(await d.lorebookFolderIds(), {
        'l1',
      }, reason: 'no lorebook copy of a theme folder');
    }
    expect(manifestLists(themeFoldersType), isTrue);
  });

  test(
    'three devices, push-first ("full") order: theme folders converge',
    () async {
      final a = device(Build.fixed);
      final old = device(Build.preK8);
      final c = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.sync(pushFirst: true);
      await c.sync(pushFirst: true);
      await old.sync(pushFirst: true);

      clock.now = 2000;
      await a.putFolder('x', 'Dark (A)', updatedAt: 2000);
      await a.sync(pushFirst: true);
      await old.sync(pushFirst: true);
      clock.now = 3000;
      await c.putFolder('y', 'Light', updatedAt: 3000);
      await c.sync(pushFirst: true);
      await a.sync(pushFirst: true);

      for (final d in [a, c]) {
        expect(await d.themeFolders(), {'x': 'Dark (A)', 'y': 'Light'});
        expect(await d.lorebookFolderIds(), isEmpty);
      }
    },
  );

  test(
    'a deletion propagates and the old build cannot bring it back',
    () async {
      final a = device(Build.fixed);
      final old = device(Build.preK8);
      final c = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.addMember('x', 't1');
      await a.sync();
      await old.sync();
      // Any folder edit on the old build uploads its rewritten payload.
      await old.putFolder('o1', 'Old notes', domain: 'lorebook');
      await old.sync();
      expect(cloudDomainOf('x'), 'lorebook');
      await c.sync();
      expect(await c.themeFolders(), {'x': 'Dark'});
      expect(await c.lorebookFolderIds(), {'o1'});

      clock.now = 2000;
      await a.folders.delete('x');
      await a.sync();
      await old.sync();
      await c.sync();
      await a.sync();

      for (final d in [a, c]) {
        expect(await d.themeFolders(), isEmpty);
        expect(await d.lorebookFolderIds(), {'o1'});
      }
    },
  );

  test('a removed membership propagates', () async {
    final a = device(Build.fixed);
    final c = device(Build.fixed);
    await a.putFolder('x', 'Dark');
    await a.addMember('x', 't1');
    await a.addMember('x', 't2');
    await a.sync();
    await c.sync();

    clock.now = 2000;
    await c.folders.removeMember('x', 't1');
    await c.sync();
    await a.sync();
    expect(await a.members('x'), {'t2'});
  });

  test('conflicting edits: the later one wins on every device', () async {
    final a = device(Build.fixed);
    final c = device(Build.fixed);
    await a.putFolder('x', 'Dark');
    await a.putFolder('z', 'Gone soon');
    await a.sync();
    await c.sync();

    // Concurrent: A renames x later than C; C deletes z after A renamed it.
    await a.putFolder('x', 'A wins', updatedAt: 3000);
    await c.putFolder('x', 'C loses', updatedAt: 2000);
    await a.putFolder('z', 'Renamed', updatedAt: 2500);
    clock.now = 4000;
    await c.folders.delete('z');

    await c.sync();
    await a.sync();
    await c.sync();
    for (final d in [a, c]) {
      expect(await d.themeFolders(), {'x': 'A wins'});
    }
  });

  test('missing file and missing manifest entry keep local folders', () async {
    final a = device(Build.fixed);
    await a.putFolder('x', 'Dark');
    await a.sync();

    cloud.files.remove(cloudPath(themeFoldersType, themeFoldersType));
    final manifestPath = cloudPath('manifest', 'manifest');
    final manifest =
        jsonDecode(cloud.files[manifestPath]!) as Map<String, dynamic>;
    (manifest['entries'] as Map).remove(
      entryKey(themeFoldersType, themeFoldersType),
    );
    cloud.files[manifestPath] = jsonEncode(manifest);

    await a.sync();
    expect(await a.themeFolders(), {'x': 'Dark'});
    expect(
      cloud.files.containsKey(cloudPath(themeFoldersType, themeFoldersType)),
      isTrue,
    );
    expect(manifestLists(themeFoldersType), isTrue);
  });

  test(
    'an explicit tombstone entry for the singleton deletes nothing',
    () async {
      final a = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.sync();

      final manifestPath = cloudPath('manifest', 'manifest');
      final manifest =
          jsonDecode(cloud.files[manifestPath]!) as Map<String, dynamic>;
      final key = entryKey(themeFoldersType, themeFoldersType);
      final entries = manifest['entries'] as Map<String, dynamic>;
      entries[key] = {
        ...(entries[key] as Map<String, dynamic>),
        'deleted': true,
        'updatedAt': 999999999,
      };
      cloud.files[manifestPath] = jsonEncode(manifest);

      final c = device(Build.fixed);
      await c.putFolder('y', 'Mine');
      await c.sync();
      await a.sync();
      for (final d in [a, c]) {
        expect(await d.themeFolders(), {'x': 'Dark', 'y': 'Mine'});
      }
    },
  );

  test('an unfixed K8 device keeps seeing and editing theme folders', () async {
    final a = device(Build.fixed);
    final k8 = device(Build.unfixedK8);
    await a.putFolder('x', 'Dark');
    await a.sync();
    await k8.sync();
    expect(await k8.themeFolders(), {'x': 'Dark'});

    clock.now = 2000;
    await k8.addMember('x', 't9', at: 2000);
    await k8.putFolder('k', 'From K8', updatedAt: 2000);
    await k8.sync();
    await a.sync();
    expect(await a.themeFolders(), {'x': 'Dark', 'k': 'From K8'});
    expect(await a.members('x'), {'t9'});
  });

  test('a device already damaged by an old build is repaired', () async {
    // Fixed device knows x; an unfixed K8 device pulled the bounced copy.
    final a = device(Build.fixed);
    final old = device(Build.preK8);
    await a.putFolder('x', 'Dark');
    await a.addMember('x', 't1');
    await a.sync();
    await old.sync();
    await old.putFolder('o1', 'Old notes', domain: 'lorebook');
    await old.sync();
    expect(cloudDomainOf('x'), 'lorebook');

    final damaged = device(Build.unfixedK8);
    await damaged.sync();
    expect(await damaged.lorebookFolderIds(), {'x', 'o1'});

    // That profile updates.
    final repaired = device(Build.fixed);
    for (final f in await damaged.folders.getAllFolderRows()) {
      await repaired.folders.upsertFolderRaw(f);
    }
    for (final m in await damaged.folders.getAllMembers()) {
      await repaired.folders.upsertMemberRaw(m);
    }
    repaired.manifest.stored = damaged.manifest.stored;
    await repaired.sync();

    expect(await repaired.themeFolders(), {'x': 'Dark'});
    expect(await repaired.lorebookFolderIds(), {'o1'});
    expect(await repaired.members('x'), {'t1'});
  });

  group('missing or inconsistent cloud state', () {
    test('a K8 mirror survives a lost manifest', () async {
      final a = device(Build.unfixedK8);
      await a.putFolder('x', 'Dark');
      await a.addMember('x', 't');
      await a.sync();
      cloud.files.remove(cloudPath('manifest', 'manifest'));

      final b = device(Build.fixed);
      await b.sync(pushFirst: true);
      expect(cloudDomainOf('x'), 'theme');
      expect(await b.themeFolders(), {'x': 'Dark'});
      expect(await b.members('x'), {'t'});
    });

    test(
      'a file uploaded before an interrupted manifest update is still read',
      () async {
        final a = device(Build.fixed);
        final b = device(Build.fixed);
        await a.putFolder('x', 'Dark');
        await a.sync();
        await b.sync();
        final path = cloudPath('manifest', 'manifest');
        final prior = cloud.files[path]!;
        await a.folders.delete('x');
        await a.sync();
        cloud.files[path] = prior; // the manifest upload never happened

        await b.sync(pushFirst: true);
        expect(await b.themeFolders(), isEmpty);
      },
    );

    test('a listed file that is missing is not rebuilt by a device that never '
        'saw it', () async {
      final a = device(Build.fixed);
      final b = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.sync();
      await b.sync();
      await a.folders.delete('x');
      await a.sync();
      final file = cloudPath(themeFoldersType, themeFoldersType);
      cloud.files.remove(file);

      // B still has x. It must not upload it over the lost deletion.
      await expectLater(
        b.sync(pushFirst: true),
        throwsA(isA<ThemeFolderSyncStateException>()),
      );
      expect(cloud.files.containsKey(file), isFalse);
      expect(manifestLists(themeFoldersType), isTrue);

      final c = device(Build.fixed);
      await expectLater(
        c.sync(),
        throwsA(isA<ThemeFolderSyncStateException>()),
      );
      expect(await c.themeFolders(), isEmpty);

      // A wrote that version, so A repairs it; then everyone converges.
      await a.sync();
      expect(cloud.files.containsKey(file), isTrue);
      await b.sync();
      await c.sync();
      for (final d in [a, b, c]) {
        expect(await d.themeFolders(), isEmpty);
      }
    });

    test('a damaged file that this device wrote is repaired', () async {
      final a = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.sync();
      final file = cloudPath(themeFoldersType, themeFoldersType);
      cloud.files[file] = '{not json';

      await a.sync();
      expect(jsonDecode(cloud.files[file]!), isA<Map<String, dynamic>>());
      final c = device(Build.fixed);
      await c.sync();
      expect(await c.themeFolders(), {'x': 'Dark'});
    });

    test('a damaged history slot does not bring a deletion back', () async {
      final a = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.sync();
      await a.folders.delete('x');
      a.state.value = '{bad';
      await a.sync(pushFirst: true);
      expect(await a.themeFolders(), isEmpty);
      final c = device(Build.fixed);
      await c.sync();
      expect(await c.themeFolders(), isEmpty);
    });
  });

  group('what the cloud holds', () {
    test('the manifest hash describes the uploaded file', () async {
      late EditDuringPush wrapped;
      final a = device(
        Build.fixed,
        wrapThemeStore: (store) => wrapped = EditDuringPush(store),
      );
      await a.putFolder('x', 'Dark');
      wrapped.beforeSecondPayload = () => a.putFolder('y', 'Late');
      await a.engine.pushEntities(onProgress: (_) {}, includeApiKeys: false);

      final file = cloud.files[cloudPath(themeFoldersType, themeFoldersType)]!;
      final manifest =
          jsonDecode(cloud.files[cloudPath('manifest', 'manifest')]!)
              as Map<String, dynamic>;
      final listed =
          (manifest['entries'] as Map)[entryKey(
                themeFoldersType,
                themeFoldersType,
              )]
              as Map;
      expect(
        listed['hash'],
        SyncSerialization.computeSyncHash(jsonDecode(file)),
      );
      expect(file, contains('Late'));
    });

    test('another writer\'s file under a hash this device knows is merged and '
        'pushed back', () async {
      final a = device(Build.fixed);
      final b = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.sync();
      await b.sync();
      // B uploads its file, but A's manifest write lands last.
      final manifestPath = cloudPath('manifest', 'manifest');
      final manifestOfA = cloud.files[manifestPath]!;
      clock.now = 2000;
      await b.putFolder('y', 'From B', updatedAt: 2000);
      await b.sync();
      cloud.files[manifestPath] = manifestOfA;

      await a.sync();
      expect(await a.themeFolders(), {'x': 'Dark', 'y': 'From B'});
      final c = device(Build.fixed);
      await c.sync();
      expect(await c.themeFolders(), {'x': 'Dark', 'y': 'From B'});
    });
  });

  test('an older file under the current hash is replaced', () async {
    final a = device(Build.fixed);
    await a.putFolder('x', 'Dark');
    await a.sync();
    final file = cloudPath(themeFoldersType, themeFoldersType);
    final older = cloud.files[file]!;
    await a.putFolder('y', 'Light');
    await a.sync();
    // A stale writer (or a restored revision) puts the older file back; the
    // manifest still lists A's current hash.
    cloud.files[file] = older;

    await a.sync();
    expect(cloud.files[file], contains('Light'));
    final c = device(Build.fixed);
    await c.sync();
    expect(await c.themeFolders(), {'x': 'Dark', 'y': 'Light'});
  });

  group('repair on upgrade', () {
    test('a profile holding only a bounced folder is repaired', () async {
      final a = device(Build.unfixedK8);
      await a.putFolder('x', 'Dark', domain: 'lorebook');
      await a.addMember('x', 't');
      await a.sync();

      final b = device(
        Build.fixed,
        makeThemeStore: (db, state) => ThemeFolderSyncStore(
          db,
          storage: state,
          now: clock.call,
          themeIds: () async => {'t'},
          lorebookIds: () async => <String>{},
        ),
      );
      await b.putFolder('x', 'Dark', domain: 'lorebook');
      await b.addMember('x', 't');
      await b.sync(pushFirst: true);
      await b.sync();
      expect(await b.themeFolders(), {'x': 'Dark'});
      expect(await b.lorebookFolderIds(), isEmpty);
    });

    test('the app\'s lookups repair themes and spare lorebooks', () async {
      final themes = await ThemePresetStorage.create();
      await themes.saveAll(const [
        ThemePreset(id: 'theme-a', name: 'A'),
        ThemePreset(id: 'theme-b', name: 'B'),
      ]);
      late LorebookRepo lorebooks;
      final b = device(
        Build.fixed,
        makeThemeStore: (db, state) {
          lorebooks = LorebookRepo(db);
          return ThemeFolderSyncStore.forLibraries(
            db,
            themes: themes,
            lorebooks: lorebooks,
            storage: state,
            now: clock.call,
          );
        },
      );
      await lorebooks.put(const Lorebook(id: 'book-1', name: 'World'));
      await b.putFolder('bounced', 'Dark', domain: 'lorebook');
      await b.addMember('bounced', 'theme-a');
      await b.addMember('bounced', 'theme-b');
      await b.putFolder('mixed', 'Mixed', domain: 'lorebook');
      await b.addMember('mixed', 'theme-a');
      await b.addMember('mixed', 'book-1');
      await b.putFolder('real', 'Worlds', domain: 'lorebook');
      await b.addMember('real', 'book-1');
      await b.putFolder('empty', 'Empty', domain: 'lorebook');

      await b.sync();
      expect(await b.themeFolders(), {'bounced': 'Dark'});
      expect(await b.lorebookFolderIds(), {'mixed', 'real', 'empty'});
      expect(await b.members('bounced'), {'theme-a', 'theme-b'});
    });
  });

  // Codex re-review of 1c52e81d: five follow-up findings.
  group('second review follow-up', () {
    final file = cloudPath(themeFoldersType, themeFoldersType);

    test('a blocked push holds the K8 mirror as well', () async {
      final a = device(Build.fixed);
      final b = device(Build.fixed);
      await a.putFolder('x', 'Dark');
      await a.sync();
      await b.sync();
      await a.folders.delete('x');
      await a.sync();
      expect(cloudDomainOf('x'), isNull);
      cloud.files.remove(file);
      // A lorebook folder change on B waits with the mirror.
      await b.putFolder('l', 'Worlds', domain: 'lorebook');

      await expectLater(
        b.sync(pushFirst: true),
        throwsA(isA<ThemeFolderSyncStateException>()),
      );
      expect(cloudDomainOf('x'), isNull);
      expect(cloudDomainOf('l'), isNull);
      final k = device(Build.unfixedK8);
      await k.engine.pullEntities(onProgress: (_) {}, onConflict: (_) {});
      expect(await k.themeFolders(), isEmpty);

      // A restores the file; B's next push goes out normally, without x.
      // (A pull first would apply the cloud folders over B's held change:
      // the existing wholesale `folders` rule, stale-sync PR-1.)
      await a.sync();
      await b.sync(pushFirst: true);
      expect(await b.themeFolders(), isEmpty);
      expect(cloudDomainOf('x'), isNull);
      expect(cloudDomainOf('l'), 'lorebook');
      await k.engine.pullEntities(onProgress: (_) {}, onConflict: (_) {});
      expect(await k.themeFolders(), isEmpty);
    });

    for (final (label, bad) in [
      ('an empty object', '{}'),
      ('no members list', '{"__themeFolders":1,"folders":[]}'),
      (
        'a format marker that is not a number',
        '{"__themeFolders":"2","folders":[],"members":[]}',
      ),
      (
        'a mistyped record',
        '{"__themeFolders":1,"folders":[{"folderId":"x","version":"300",'
            '"deleted":true}],"members":[]}',
      ),
    ]) {
      test('a listed file holding $label is not trusted', () async {
        final a = device(Build.fixed);
        final b = device(Build.fixed);
        await a.putFolder('x', 'Dark');
        await a.sync();
        await b.sync();
        await a.folders.delete('x');
        await a.sync();
        cloud.files[file] = bad;

        await expectLater(
          b.sync(pushFirst: true),
          throwsA(isA<ThemeFolderSyncStateException>()),
        );
        expect(cloud.files[file], bad);
        expect(cloudDomainOf('x'), isNull);
        final c = device(Build.fixed);
        await expectLater(
          c.sync(),
          throwsA(isA<ThemeFolderSyncStateException>()),
        );
        expect(await c.themeFolders(), isEmpty);

        // A wrote the listed version, so A repairs it; everyone converges.
        await a.sync();
        await b.sync();
        await c.sync();
        for (final d in [a, b, c]) {
          expect(await d.themeFolders(), isEmpty);
        }
      });
    }

    test(
      'a bad record in the primary history slot recovers from the mirror',
      () async {
        final a = device(Build.fixed);
        await a.putFolder('x', 'Dark');
        await a.putFolder('y', 'Light');
        await a.sync();
        await a.folders.delete('x');
        final saved = jsonDecode(a.state.value!) as Map<String, dynamic>;
        ((saved['state'] as Map)['folders'] as List)[0]['name'] = 123;
        a.state.value = jsonEncode(saved);

        await a.sync(pushFirst: true);
        expect(await a.themeFolders(), {'y': 'Light'});
        expect(a.state.slots[ThemeFolderJournal.quarantine], isNull);
        final c = device(Build.fixed);
        await c.sync();
        expect(await c.themeFolders(), {'y': 'Light'});
      },
    );
  });
  // Third review: a newer build's file is never replaced, whatever the
  // manifest says. Changing it back to format 1 stands in for updating the
  // app on this device.
  group('a newer format', () {
    final file = cloudPath(themeFoldersType, themeFoldersType);
    final manifestPath = cloudPath('manifest', 'manifest');
    final key = entryKey(themeFoldersType, themeFoldersType);
    final newer = jsonEncode({
      '__themeFolders': 2,
      'folders': <Object>[],
      'members': <Object>[],
      'newData': 'preserve',
    });

    String? listedHash() {
      final entries =
          (jsonDecode(cloud.files[manifestPath]!) as Map)['entries'] as Map;
      return (entries[key] as Map?)?['hash'] as String?;
    }

    for (final unlisted in [true, false]) {
      final label = unlisted
          ? 'without a manifest entry'
          : 'under a hash this device wrote';
      test('a newer file $label is left alone', () async {
        final a = device(Build.fixed);
        await a.putFolder('x', 'Dark');
        await a.sync();
        if (unlisted) {
          final manifest =
              jsonDecode(cloud.files[manifestPath]!) as Map<String, dynamic>;
          (manifest['entries'] as Map).remove(key);
          cloud.files[manifestPath] = jsonEncode(manifest);
        }
        final hashBefore = listedHash();
        cloud.files[file] = newer;
        // A local change that must wait, mirror included.
        await a.putFolder('y', 'Light', updatedAt: 200);

        for (final pushFirst in [true, false]) {
          await expectLater(
            a.sync(pushFirst: pushFirst),
            throwsA(isA<ThemeFolderUpdateRequiredException>()),
          );
          expect(cloud.files[file], newer);
          expect(listedHash(), hashBefore);
          expect(cloudDomainOf('y'), isNull);
        }
        // A device that never saw the file does not replace it either.
        final c = device(Build.fixed);
        await expectLater(
          c.sync(),
          throwsA(isA<ThemeFolderUpdateRequiredException>()),
        );
        expect(cloud.files[file], newer);
        expect(await a.themeFolders(), {'x': 'Dark', 'y': 'Light'});

        // Recoverable: once the file is readable here, the held change goes
        // out and both devices converge.
        cloud.files[file] = jsonEncode(
          (jsonDecode(newer) as Map<String, dynamic>)
            ..['__themeFolders'] = 1
            ..remove('newData'),
        );
        await a.sync();
        await c.sync();
        expect(cloudDomainOf('y'), 'theme');
        expect(await c.themeFolders(), {'x': 'Dark', 'y': 'Light'});
      });
    }

    test('the update-required error says what to do', () {
      final e = ThemeFolderUpdateRequiredException();
      expect(e, isA<ThemeFolderSyncStateException>());
      expect(e.message, contains('newer version'));
      expect(e.message, contains('update'));
    });
  });

  // Stale-sync PR-1: three-way decisions on the generic folders payload. Its
  // theme rows are merged by theme folder sync, so only the rest decides.
  group('stale-sync PR-1, generic folders', () {
    final themeFile = cloudPath(themeFoldersType, themeFoldersType);
    final foldersKey = entryKey('folders', 'folders');

    // Mandatory cases deferred from PR #47 (Codex review_limits_test.dart).
    for (final restored in [false, true]) {
      test(
        'a held lorebook folder survives a pull (restored: $restored)',
        () async {
          final a = device(Build.fixed);
          final b = device(Build.fixed);
          await a.putFolder('x', 'Dark');
          await a.sync();
          await b.sync();
          await a.folders.delete('x');
          await a.sync();
          cloud.files.remove(themeFile);
          await b.putFolder('l', 'Worlds', domain: 'lorebook');
          await b.addMember('l', 'book');
          await expectLater(
            b.sync(pushFirst: true),
            throwsA(isA<ThemeFolderSyncStateException>()),
          );
          if (restored) await a.sync();

          final conflicts = await b.pull();
          expect(await b.lorebookFolderIds(), contains('l'));
          expect(await b.members('l'), contains('book'));
          expect(
            conflicts,
            isEmpty,
            reason: 'A changed theme rows only; the lorebook folder is B\'s',
          );

          // Recovery: the held change goes out once the file is restored, and
          // every device converges with the deletion and the new folder.
          if (!restored) await a.sync();
          await b.sync();
          expect(cloudDomainOf('l'), 'lorebook');
          expect(cloudDomainOf('x'), isNull);
          expect(await a.pull(), isEmpty);
          for (final d in [a, b]) {
            expect(await d.themeFolders(), isEmpty);
            expect(await d.lorebookFolderIds(), {'l'});
            expect(await d.members('l'), {'book'});
          }
          expect(await b.pull(), isEmpty);
          expect(await a.push(), 0);
          expect(await b.push(), 0);
        },
      );
    }

    for (final pushFirst in [false, true]) {
      test('theme folder edits on two devices raise no folders conflict '
          '(push first: $pushFirst)', () async {
        final a = device(Build.fixed);
        final b = device(Build.fixed);
        await a.putFolder('x', 'Dark');
        await a.putFolder('l', 'Worlds', domain: 'lorebook');
        await a.sync();
        await b.sync();

        clock.now = 2000;
        await a.putFolder('x', 'Dark (A)', updatedAt: 2000);
        await b.putFolder('y', 'Light', updatedAt: 2000);
        await a.sync(pushFirst: pushFirst);
        if (pushFirst) {
          expect(await b.push(), 0, reason: 'only theme rows differ');
          expect(await b.pull(), isEmpty);
        } else {
          expect(await b.pull(), isEmpty);
          expect(await b.push(), 0);
        }
        expect(await a.pull(), isEmpty);
        for (final d in [a, b]) {
          expect(await d.themeFolders(), {'x': 'Dark (A)', 'y': 'Light'});
          expect(await d.lorebookFolderIds(), {'l'});
        }
        // The mirror for builds without theme folders carries both too.
        expect(cloudDomainOf('y'), 'theme');
      });
    }

    test(
      'without a remembered base scope the folders of both sides stay',
      () async {
        final a = device(Build.fixed);
        final b = device(Build.fixed);
        await a.putFolder('x', 'Dark');
        await a.sync();
        await b.sync();
        await a.folders.delete('x');
        await a.sync();
        await b.putFolder('l', 'Worlds', domain: 'lorebook');
        // An upgraded device has not recorded any scope yet.
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(FolderSyncScope.prefsKey);

        expect(await b.pull(), isEmpty);
        expect(await b.lorebookFolderIds(), {'l'});

        await b.push();
        expect(cloudDomainOf('l'), 'lorebook');
        expect(await a.pull(), isEmpty);
        expect(await a.lorebookFolderIds(), {'l'});
        expect(await b.pull(), isEmpty);
        for (final d in [a, b]) {
          expect(await d.themeFolders(), isEmpty);
        }
      },
    );

    test('lorebook folders added on two devices combine', () async {
      final a = device(Build.fixed);
      final b = device(Build.fixed);
      await a.putFolder('base', 'Base', domain: 'lorebook');
      await a.sync();
      await b.sync();

      await a.putFolder('la', 'From A', domain: 'lorebook');
      await b.putFolder('lb', 'From B', domain: 'lorebook');
      await a.sync();
      expect(await b.push(), 1, reason: 'B must pull before replacing it');
      expect(cloudDomainOf('lb'), isNull);

      expect(await b.pull(), isEmpty);
      expect(await b.push(), 0);
      expect(await a.pull(), isEmpty);
      expect(await a.push(), 0);
      for (final d in [a, b]) {
        expect(await d.lorebookFolderIds(), {'base', 'la', 'lb'});
        expect(await d.pull(), isEmpty);
      }
    });

    for (final choice in ['cloud', 'local']) {
      test(
        'a lorebook folder renamed on two devices: "$choice" converges',
        () async {
          final a = device(Build.fixed);
          final b = device(Build.fixed);
          await a.putFolder('f', 'Base', domain: 'lorebook');
          await a.sync();
          await b.sync();
          await a.putFolder('f', 'From A', domain: 'lorebook');
          await b.putFolder('f', 'From B', domain: 'lorebook');
          await a.sync();

          final conflicts = await b.pull();
          expect(conflicts.map((c) => c.key), ['$foldersKey/genericFolders/f']);
          await b.resolve(conflicts, choice);
          expect(await a.pull(), isEmpty);
          expect(await b.pull(), isEmpty);
          expect(await a.push(), 0);
          expect(await b.push(), 0);
          expect(
            cloud.files[cloudPath('folders', 'folders')],
            contains(choice == 'cloud' ? 'From A' : 'From B'),
          );
          expect(await a.pull(), isEmpty);
          expect(await b.pull(), isEmpty);
        },
      );
    }
  });
}

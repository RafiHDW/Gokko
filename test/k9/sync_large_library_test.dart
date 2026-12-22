@Tags(['k9-stale-sync'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/utils/sync_deletion_tracker.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_manifest.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stale_sync_harness.dart';
import 'sync_parts_fixture.dart';

/// Finding D24 of `docs/audits/bugs-data.md`: what a sync does for a library
/// with many chats.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  SyncManifestBuilder builderFor(
    ChatStore chats,
    TrackerSnapshotStore snapshots,
    TrackerValueStore values,
  ) => SyncManifestBuilder(
    characterRepo: CharacterStore(),
    chatRepo: chats,
    personaRepo: PersonaStore(),
    presetRepo: PresetStore(),
    apiRepo: ApiStore(),
    memoryBookRepo: MemoryBookStore(),
    lorebookRepo: LorebookStore(),
    themePresetRepo: ThemeStore(),
    trackerSnapshotStore: snapshots,
    trackerValueStore: values,
    studioConfigStore: StudioConfigStore(),
  );

  test('only chats that have trackers are read for them', () async {
    final chats = ChatStore();
    for (var i = 0; i < 200; i++) {
      chats.data['S$i'] = chat('S$i', 'X');
    }
    final snapshots = _Snapshots();
    final values = _Values()
      ..data['S7'] = [
        {'sessionId': 'S7', 'name': 'mood'},
      ];
    final manifest = await builderFor(
      chats,
      snapshots,
      values,
    ).buildLocalManifest();
    expect(snapshots.read, isEmpty);
    expect(values.read, ['S7']);

    // Listed all the same, with the hash other versions compute.
    String hash(String key, List<Object> items) =>
        SyncSerialization.computeSyncHash({key: true, 'items': items});
    final entries = manifest.entries;
    expect(
      entries[entryKey('tracker_snapshot', 'S3')]!.hash,
      hash('__trackerSnapshots', []),
    );
    expect(
      entries[entryKey('tracker_value', 'S3')]!.hash,
      hash('__trackerValues', []),
    );
    expect(
      entries[entryKey('tracker_value', 'S7')]!.hash,
      hash('__trackerValues', values.data['S7']!),
    );
  });

  test('a deletion counts right after it was recorded', () async {
    final builder = builderFor(
      ChatStore(),
      TrackerSnapshotStore(),
      TrackerValueStore(),
    );
    expect(await builder.isDeleted('chat', 'S1'), isFalse);
    await SyncDeletionTracker.record('chat', 'S1');
    expect(await builder.isDeleted('chat', 'S1'), isTrue);
    await SyncDeletionTracker.record('chat', 'S2');
    expect(await builder.isDeleted('chat', 'S2'), isTrue);
    await builder.clearDeleted({entryKey('chat', 'S1')});
    expect(await builder.isDeleted('chat', 'S1'), isFalse);
    expect(await builder.isDeleted('chat', 'S2'), isTrue);
  });
}

class _Snapshots extends TrackerSnapshotStore {
  final List<String> read = [];
  @override
  Future<List<Map<String, dynamic>>> getBySessionId(String sid) {
    read.add(sid);
    return super.getBySessionId(sid);
  }
}

class _Values extends TrackerValueStore {
  final List<String> read = [];
  @override
  Future<List<Map<String, dynamic>>> getBySessionId(String sid) {
    read.add(sid);
    return super.getBySessionId(sid);
  }
}

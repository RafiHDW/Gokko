import 'dart:async';

import 'package:drift/native.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_conflict.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_controller.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_engine.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_service.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../k9/stale_sync_harness.dart';

/// A cloud whose uploads wait until the test lets them go on.
class _SlowCloud extends SharedFakeCloud {
  final started = Completer<void>();
  final goOn = Completer<void>();
  bool wiped = false;

  @override
  Future<void> ensureFolder(String path) async {
    if (!started.isCompleted) started.complete();
    await goOn.future;
    return super.ensureFolder(path);
  }

  @override
  Future<void> deleteFolder(String path) {
    wiped = true;
    return super.deleteFolder(path);
  }
}

SyncService _service(Device d, SharedFakeCloud cloud) => SyncService(
  characterRepo: d.characters,
  chatRepo: d.chats,
  personaRepo: d.personas,
  presetRepo: d.presets,
  apiRepo: d.apiConfigs,
  memoryBookRepo: d.memoryBooks,
  lorebookRepo: d.lorebooks,
  embeddingRepo: EmbeddingStore(),
  imageStorage: d.images,
  themePresetRepo: d.themes,
  trackerSnapshotStore: d.trackerSnapshots,
  trackerValueStore: d.trackerValues,
  studioConfigStore: d.studioConfigs,
  sessionDeletionStore: SessionDeletions(d.chats),
  characterDeletionStore: CharacterDeletions(d.characters, d.chats),
  saveLorebookActivations: (_) async {},
  adapterFor: (_) => cloud,
);

class _WithConflict extends Fake implements SyncService {
  @override
  final conflicts = <SyncConflict>[
    SyncConflict(
      key: 'character:X',
      type: 'character',
      id: 'X',
      localEntry: _entry,
      cloudEntry: _entry,
      name: 'X',
    ),
  ];
  static final _entry = SyncManifestEntry(
    type: 'character',
    id: 'X',
    path: cloudPath('character', 'X'),
    updatedAt: 1,
    hash: 'h',
  );
  @override
  SyncStatus get status => SyncStatus.conflict;
  @override
  Future<void> fullSync({
    void Function(SyncProgress)? onProgress,
    bool? includeApiKeys,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('wipe and disconnect wait their turn', () async {
    SharedPreferences.setMockInitialValues({});
    final cloud = _SlowCloud();
    final device = Device('A', cloud)..characters.data['X'] = character('X');
    final service = _service(device, cloud);

    final push = service.fullPush();
    await cloud.started.future;
    await expectLater(service.wipeCloudData(), throwsA(isA<StateError>()));
    await expectLater(service.disconnect(), throwsA(isA<StateError>()));
    expect(service.isSyncing, isTrue, reason: 'the push still runs');
    cloud.goOn.complete();
    await push;
    expect(cloud.wiped, isFalse);
    expect(cloud.manifest!.entries.keys, contains('character:X'));

    await service.disconnect();
    expect(service.operationInProgress, isFalse);
  });

  test('nothing starts while the cloud is wiped', () async {
    SharedPreferences.setMockInitialValues({});
    final cloud = _SlowCloud()..started.complete();
    final service = _service(Device('A', cloud), cloud);
    final wipe = service.wipeCloudData();
    await Future<void>.delayed(Duration.zero);
    await expectLater(service.fullPush(), throwsA(isA<StateError>()));
    cloud.goOn.complete();
    await wipe;
    expect(cloud.wiped, isTrue);
  });

  testWidgets('"Sync" says that conflicts are waiting', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Localization.load(
      const Locale('en'),
      translations: Translations({
        'sync_conflicts_n': {'one': '{} waiting', 'other': '{} waiting'},
      }),
    );
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    late WidgetRef ref;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDbProvider.overrideWithValue(db),
          syncServiceProvider.overrideWith((ref) async => _WithConflict()),
        ],
        child: Consumer(
          builder: (_, r, _) {
            ref = r;
            return const SizedBox();
          },
        ),
      ),
    );
    final controller = SyncController(ref, isMounted: () => true);
    String? message;
    var done = false;
    unawaited(
      controller
          .doSync('full')
          .then((m) => message = m)
          .whenComplete(() => done = true),
    );
    for (var i = 0; !done && i < 200; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump();
    }
    expect(message, '1 waiting');
    expect(controller.syncResult, {'type': 'full', 'conflictsCount': 1});
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    unawaited(db.close());
  });
}

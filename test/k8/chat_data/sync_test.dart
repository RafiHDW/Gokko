import 'dart:async';
import 'dart:io' show SocketException;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/cloud_sync/services/auto_sync.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_conflict.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_engine.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_serialization.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_service.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_config.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_provider.dart';
import 'package:glaze_flutter/features/cloud_sync/widgets/sync_sheet.dart';

import 'support.dart';

/// A cloud that exists only in this test. It keeps a log of what it was
/// asked to do and never opens a connection.
class _FakeSync implements SyncService {
  _FakeSync({this.connected = true, this.provider = SyncProvider.gdrive});

  bool connected;
  final log = <String>[];

  @override
  SyncProvider provider;
  @override
  SyncStatus status = SyncStatus.idle;
  @override
  List<SyncConflict> conflicts = [];
  @override
  int? lastSyncTime;
  @override
  bool autoSyncEnabled = false;
  @override
  int cloudNewerCount = 0;

  /// What the next push leaves for a pull (the cloud moved first).
  int nextPushNeedsPull = 0;
  @override
  String? gdriveFolderId = '1AbCdEfG-folder';
  @override
  Map<String, dynamic>? get accountInfo => {'email': 'reader@example.test'};

  /// Holds a push open so the running state can be looked at.
  Completer<void>? gate;
  Object? failure;

  @override
  bool isConnected() => connected;

  @override
  Future<void> connectDropbox() async {
    log.add('connect dropbox');
    final failure = this.failure;
    if (failure != null) throw failure;
    connected = true;
    provider = SyncProvider.dropbox;
  }

  @override
  Future<void> fullPush({
    void Function(SyncProgress)? onProgress,
    bool? includeApiKeys,
  }) async {
    log.add('push keys=$includeApiKeys');
    onProgress?.call(
      const SyncProgress(current: 3, total: 12, message: 'Pushing chat:m_0'),
    );
    await gate?.future;
    final failure = this.failure;
    if (failure != null) {
      status = SyncStatus.error;
      throw failure;
    }
    cloudNewerCount = nextPushNeedsPull;
  }

  @override
  Future<void> resolveConflict(SyncConflict conflict, String choice) async {
    log.add('resolve ${conflict.id} $choice');
    conflicts = [...conflicts]..removeWhere((c) => c.key == conflict.key);
    status = SyncStatus.conflict;
  }

  @override
  Future<void> resolveAllConflictsAndApply(
    String choice, {
    void Function(SyncProgress)? onProgress,
  }) async {
    log.add('resolve all $choice');
    // Stops before the app reloads its data, which this test does not have.
    throw StateError('offline');
  }

  @override
  Future<void> setAutoSync(bool enabled) async {
    log.add('auto $enabled');
    autoSyncEnabled = enabled;
  }

  @override
  bool get operationInProgress => false;
  List<String> copies = [];

  @override
  Future<AutoSyncResult?> autoSync({
    required bool localChanges,
    bool thorough = false,
    bool startOver = false,
    void Function(SyncProgress)? onProgress,
  }) async {
    log.add(
      'sync changes=$localChanges thorough=$thorough '
      'startOver=$startOver',
    );
    final failure = this.failure;
    if (failure != null) {
      status = SyncStatus.error;
      throw failure;
    }
    status = SyncStatus.idle;
    lastSyncTime = DateTime(2026, 5, 4, 18, 20).millisecondsSinceEpoch;
    return AutoSyncResult(copies: copies);
  }

  @override
  Future<void> disconnect() async {
    log.add('disconnect');
    connected = false;
  }

  @override
  Future<void> wipeCloudData({void Function(SyncProgress)? onProgress}) async {
    log.add('wipe');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SyncConflict _conflict(String id, String name) {
  SyncManifestEntry entry(int at) => SyncManifestEntry(
    type: 'chat',
    id: id,
    path: '/$id.json',
    updatedAt: at,
    hash: '$at',
  );
  return SyncConflict(
    key: 'chat:$id',
    type: 'chat',
    id: id,
    name: name,
    localEntry: entry(
      DateTime(2026, 5, 4, 18, 20).millisecondsSinceEpoch ~/ 1000,
    ),
    cloudEntry: entry(DateTime(2026, 5, 3, 9).millisecondsSinceEpoch),
  );
}

void main() {
  /// The scheduler looks at the cloud every so often until it is told not to.
  Future<void> stopAuto(WidgetTester tester) async {
    ProviderScope.containerOf(
      tester.element(find.byType(SyncSheet)),
    ).read(autoSyncProvider).stopForTest();
    await tester.pump();
  }

  late AppDatabase db;

  setUpAll(() async {
    await setUpK8();
    dotenv.loadFromString(
      envString: 'DROPBOX_APP_KEY=test\nGDRIVE_CLIENT_ID=test',
    );
    await SyncConfig.load();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  Future<void> pump(
    WidgetTester tester,
    _FakeSync sync, {
    Size size = const Size(412, 840),
    double textScale = 1,
    Brightness brightness = Brightness.dark,
    Locale locale = const Locale('en'),
  }) => pumpK8(
    tester,
    const SyncSheet(),
    overrides: [
      appDbProvider.overrideWithValue(db),
      syncServiceProvider.overrideWith((ref) async => sync),
      syncConnectedProvider.overrideWith((ref) => sync.connected),
      syncProviderProvider.overrideWith((ref) => sync.provider),
      syncAutoEnabledProvider.overrideWith((ref) => sync.autoSyncEnabled),
      syncConflictsProvider.overrideWith((ref) => sync.conflicts),
    ],
    size: size,
    textScale: textScale,
    brightness: brightness,
    locale: locale,
  );

  testWidgets('connecting says where the data goes first', (tester) async {
    final sync = _FakeSync(connected: false, provider: SyncProvider.dropbox);
    await pump(tester, sync);
    expect(find.textContaining('not encrypted'), findsOneWidget);
    await preview('sync-connect-412');

    sync.failure = StateError('denied');
    await tapText(tester, 'Dropbox');
    expect(find.textContaining('denied'), findsWidgets);
    expect(sync.connected, isFalse);
    await closeK8(tester);
  });

  testWidgets('an upload shows its progress and leaves the keys out', (
    tester,
  ) async {
    final sync = _FakeSync()..gate = Completer();
    await pump(tester, sync);
    await preview('sync-home-412');
    await tapText(tester, 'Upload');
    expect(sync.log, ['push keys=false']);
    expect(find.text('Uploading...'), findsOneWidget);
    expect(find.text('3 / 12'), findsOneWidget);
    expect(find.textContaining('chat:m_0'), findsNothing);
    await preview('sync-running-412');

    // Nothing else starts while it runs.
    await tapText(tester, 'Download');
    await tapText(tester, 'Wipe cloud data');
    await tapText(tester, 'Disconnect');
    expect(sync.log, hasLength(1));

    sync.gate!.complete();
    await settle(tester);
    expect(find.text('Uploaded 12 items'), findsOneWidget);
    await closeK8(tester);
  });

  testWidgets('an upload that skipped newer cloud data asks for a download', (
    tester,
  ) async {
    final sync = _FakeSync()..nextPushNeedsPull = 2;
    await pump(tester, sync);
    await tapText(tester, 'Upload');
    await settle(tester);
    expect(
      find.text(
        '2 items changed in the cloud and were not uploaded. '
        'Download first.',
      ),
      findsOneWidget,
    );
    await closeK8(tester);
  });

  testWidgets('a quiet automatic upload that skipped data still says so', (
    tester,
  ) async {
    final sync = _FakeSync()..cloudNewerCount = 1;
    await pump(tester, sync);
    expect(
      find.text(
        '1 item changed in the cloud and was not uploaded. '
        'Download first.',
      ),
      findsOneWidget,
    );
    await closeK8(tester);
  });

  testWidgets('a failed sync stays on the sheet with its reason', (
    tester,
  ) async {
    final sync = _FakeSync()..failure = StateError('the cloud is away');
    await pump(tester, sync);
    await tapText(tester, 'Upload');
    expect(find.text('The last sync failed'), findsOneWidget);
    expect(find.textContaining('the cloud is away'), findsOneWidget);
    await preview('sync-failed-412');
    await closeK8(tester);
  });

  testWidgets('keys go to the cloud only once that is switched on', (
    tester,
  ) async {
    final sync = _FakeSync();
    await pump(tester, sync);
    expect(find.textContaining('stay on this device'), findsOneWidget);
    await tapText(tester, 'Include API keys and plugin data');
    expect(find.textContaining('without extra encryption'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(SyncSerialization.includeApiKeysPrefKey), isTrue);
    await tapText(tester, 'Upload');
    expect(sync.log, ['push keys=true']);
    await closeK8(tester);
  });

  testWidgets('with Automatic on there is one button, and it checks all', (
    tester,
  ) async {
    final sync = _FakeSync();
    await pump(tester, sync);
    expect(find.text('Upload'), findsOneWidget);
    expect(find.text('Sync now'), findsNothing);
    await tapText(tester, 'Automatic sync');
    expect(sync.log, ['auto true']);
    expect(find.text('Upload'), findsNothing);
    expect(find.text('Download'), findsNothing);
    await preview('sync-auto-412');
    await tapText(tester, 'Sync now');
    await settle(tester);
    expect(sync.log.last, 'sync changes=true thorough=true startOver=true');
    expect(find.textContaining('Last synced'), findsOneWidget);
    await stopAuto(tester);
    await closeK8(tester);
  });

  testWidgets('it says what was kept twice', (tester) async {
    final sync = _FakeSync()
      ..autoSyncEnabled = true
      ..copies = ['Mira — Chat #0 (other version)'];
    await pump(tester, sync);
    await tapText(tester, 'Sync now');
    await settle(tester);
    expect(find.textContaining('both versions were kept'), findsOneWidget);
    expect(find.text('Mira — Chat #0 (other version)'), findsOneWidget);
    await stopAuto(tester);
    await closeK8(tester);
  });

  testWidgets('no connection is not shown as a failure', (tester) async {
    final sync = _FakeSync()
      ..autoSyncEnabled = true
      ..failure = const SocketException('no route');
    await pump(tester, sync);
    await tapText(tester, 'Sync now');
    await settle(tester);
    expect(find.textContaining('No connection'), findsOneWidget);
    expect(find.text('The last sync failed'), findsNothing);

    sync.failure = const CloudCopyGoneException();
    await tapText(tester, 'Sync now');
    await settle(tester);
    expect(find.text('The last sync failed'), findsOneWidget);
    expect(find.textContaining('cloud copy was deleted'), findsOneWidget);
    await preview('sync-gone-412');
    await stopAuto(tester);
    await closeK8(tester);
  });

  testWidgets('conflicts show both dates; all at once asks first', (
    tester,
  ) async {
    final sync = _FakeSync()
      ..status = SyncStatus.conflict
      ..conflicts = [
        _conflict('a', 'Mira — Chat #0'),
        _conflict('b', 'A lorebook with a name long enough to wrap a line'),
        _conflict('c', 'Guild law'),
      ];
    await pump(tester, sync);
    expect(find.text('3 items changed in both places'), findsOneWidget);
    expect(find.textContaining('May 4, 2026'), findsNWidgets(3));
    expect(find.textContaining('May 3, 2026'), findsNWidgets(3));
    await preview('sync-conflicts-412');

    // Centred: at the top edge it would sit under the sheet's solid header.
    await Scrollable.ensureVisible(
      tester.element(find.text("Keep this device's").first),
      alignment: 0.5,
    );
    await tester.pump();
    await tester.tap(find.text("Keep this device's").first);
    await settle(tester);
    expect(sync.log, ['resolve a local']);

    await tapText(tester, "Keep all of the cloud's");
    expect(find.textContaining('2 items will be replaced'), findsOneWidget);
    await tapText(tester, 'Cancel');
    expect(sync.log, hasLength(1));
    await tapText(tester, "Keep all of the cloud's");
    await tapText(tester, 'Replace them');
    expect(sync.log.last, 'resolve all cloud');
    expect(find.text('2 items changed in both places'), findsOneWidget);
    await closeK8(tester);
  });

  testWidgets('the cloud is wiped only after a yes and the typed name', (
    tester,
  ) async {
    final sync = _FakeSync();
    await pump(tester, sync);

    await tapText(tester, 'Wipe cloud data');
    await tapText(tester, 'Cancel');
    expect(sync.log, isEmpty);

    Future<void> typeName(String text) async {
      await tapText(tester, 'Wipe cloud data');
      await tapText(tester, 'Wipe cloud data');
      expect(find.textContaining('type Google Drive'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).last, text);
      await settle(tester);
      if (text == 'Dropbox') await preview('sync-wipe-412');
      await tapText(tester, 'Wipe cloud data');
    }

    await typeName('Dropbox');
    expect(find.textContaining('Nothing was deleted'), findsWidgets);
    expect(sync.log, isEmpty);
    Navigator.of(
      tester.element(find.textContaining('Nothing was deleted').first),
      rootNavigator: true,
    ).pop();
    await settle(tester);

    await typeName('google drive');
    expect(sync.log, ['wipe']);
    expect(find.text('Cloud data wiped'), findsOneWidget);
    await closeK8(tester);
  });

  testWidgets('disconnecting asks and leaves the sheet ready to connect', (
    tester,
  ) async {
    final sync = _FakeSync();
    await pump(tester, sync);
    await tapText(tester, 'Disconnect');
    expect(sync.log, isEmpty);
    await tapText(tester, 'Disconnect');
    expect(sync.log, ['disconnect']);
    expect(find.text('Connect a cloud'), findsOneWidget);
    await closeK8(tester);
  });

  testWidgets('it holds on a small phone, large text and desktop', (
    tester,
  ) async {
    for (final (name, size, scale, light, ru) in [
      ('320', k8Sizes[0], 1.0, false, false),
      ('1280', k8Sizes[2], 1.0, false, false),
      ('ru-light-2x', k8Sizes[1], 2.0, true, true),
    ]) {
      final sync = _FakeSync()
        ..autoSyncEnabled = true
        ..conflicts = [_conflict('a', 'Mira — Chat #0')];
      await pump(
        tester,
        sync,
        size: size,
        textScale: scale,
        brightness: light ? Brightness.light : Brightness.dark,
        locale: Locale(ru ? 'ru' : 'en'),
      );
      expect(tester.takeException(), isNull);
      await preview('sync-$name');
      await closeK8(tester);
    }
  });
}

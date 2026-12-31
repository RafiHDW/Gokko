import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/services/generation_notification_service.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/generating_sessions_provider.dart';
import 'package:glaze_flutter/features/cloud_sync/services/auto_sync.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_engine.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_refresh.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_service.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_provider.dart';
import 'package:glaze_flutter/features/plugins/models/installed_plugin.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_library_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoPlugins extends PluginLibraryNotifier {
  @override
  Future<List<InstalledPlugin>> build() async => const [];
}

class _Service extends Fake implements SyncService {
  final runs = <bool>[];

  /// What the next run reports on its way, and how it ends.
  List<SyncProgress> steps = const [];
  Object? error;

  @override
  bool isConnected() => true;
  @override
  bool get operationInProgress => false;
  @override
  int? get lastSyncTime => 1;
  @override
  SyncStatus get status => SyncStatus.idle;
  @override
  SyncProvider get provider => SyncProvider.dropbox;

  @override
  Future<AutoSyncResult?> autoSync({
    required bool localChanges,
    bool thorough = false,
    bool startOver = false,
    void Function(SyncProgress)? onProgress,
  }) async {
    runs.add(localChanges);
    steps.forEach(onProgress ?? (_) {});
    if (error case final error?) throw error;
    return const AutoSyncResult();
  }
}

void main() {
  late AppDatabase db;
  late _Service service;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    service = _Service();
  });

  ProviderContainer container() => ProviderContainer(
    overrides: [
      appDbProvider.overrideWithValue(db),
      syncServiceProvider.overrideWith((ref) async => service),
      syncConnectedProvider.overrideWith((ref) => true),
      syncAutoEnabledProvider.overrideWith((ref) => true),
      pluginLibraryProvider.overrideWith(_NoPlugins.new),
    ],
  );

  testWidgets('what is written here starts a sync by itself', (tester) async {
    final c = container();
    // Work on the database takes real time.
    Future<void> real(Future<void> Function() work) async {
      await tester.runAsync(() async {
        await work();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pump();
    }

    final auto = c.read(autoSyncProvider);
    await real(auto.launch);
    expect(service.runs, [true]);
    service.runs.clear();

    await real(
      () => c
          .read(characterRepoProvider)
          .put(const Character(id: 'X', name: 'X')),
    );
    expect(auto.hasPending, isTrue);

    // Not while a reply is being written.
    c.read(generatingSessionsProvider.notifier).mark('X_0');
    await real(auto.leaving);
    expect(service.runs, isEmpty);
    expect(c.read(syncWaitProvider), SyncWait.reply);
    c.read(generatingSessionsProvider.notifier).unmark('X_0');
    await real(auto.leaving);
    expect(service.runs, [true]);
    expect(c.read(syncWaitProvider), isNull);
    expect(auto.hasPending, isFalse);

    // Turned off, nothing follows.
    service.runs.clear();
    c.read(syncAutoEnabledProvider.notifier).state = false;
    await real(
      () => c
          .read(characterRepoProvider)
          .put(const Character(id: 'Y', name: 'Y')),
    );
    await tester.pump(const Duration(minutes: 2));
    expect(service.runs, isEmpty);
    c.dispose();
    await tester.runAsync(db.close);
  });

  test('what arrives shows up in the open chat, which stays open', () async {
    final c = container();
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    const said = ChatMessage(id: 'm1', role: 'user', content: 'hello');
    const chat = ChatSession(
      id: 'X_0',
      characterId: 'X',
      sessionIndex: 0,
      messages: [said],
    );
    final chats = c.read(chatRepoProvider);
    await c
        .read(characterRepoProvider)
        .put(const Character(id: 'X', name: 'X'));
    await chats.put(chat);
    final sub = c.listen(chatProvider('X'), (_, _) {});
    addTearDown(sub.close);
    await c.read(chatProvider('X').future);
    final notifications = GenerationNotificationService.instance;
    notifications.setActiveContext('X', 'X_0');
    addTearDown(() => notifications.setActiveContext(null, null));

    // The other device went on here, and in a newer chat of its own.
    await chats.put(
      chat.copyWith(
        messages: const [
          said,
          ChatMessage(id: 'm2', role: 'assistant', content: 'from the phone'),
        ],
      ),
    );
    await chats.put(chat.copyWith(id: 'X_1', sessionIndex: 1));
    await c
        .read(characterRepoProvider)
        .put(const Character(id: 'X', name: 'X', currentSessionIndex: 1));
    await c.read(syncRefreshProvider).only({
      'chat:X_0',
      'chat:X_1',
      'character:X',
    });
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final shown = c.read(chatProvider('X')).value!.session!;
    expect(shown.id, 'X_0');
    expect(shown.messages.last.content, 'from the phone');
  });

  test('a chat opens with what arrived before the sync is done', () async {
    final c = container();
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    const said = ChatMessage(id: 'm1', role: 'user', content: 'hello');
    const chat = ChatSession(
      id: 'X_0',
      characterId: 'X',
      sessionIndex: 0,
      messages: [said],
    );
    final chats = c.read(chatRepoProvider);
    await c
        .read(characterRepoProvider)
        .put(const Character(id: 'X', name: 'X'));
    await chats.put(chat);
    // Opened once and left again: it stays in memory.
    c.listen(chatProvider('X'), (_, _) {}).close();
    await c.read(chatProvider('X').future);

    Future<String> arrives(String text) async {
      await chats.put(
        chat.copyWith(
          messages: [
            said,
            ChatMessage(id: text, role: 'assistant', content: text),
          ],
        ),
      );
      await c.read(syncRefreshProvider).chatStored('X_0');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final shown = await c.read(chatProvider('X').future);
      return shown.session!.messages.last.content;
    }

    expect(await arrives('while it was closed'), 'while it was closed');
    final notifications = GenerationNotificationService.instance;
    notifications.setActiveContext('X', 'X_0');
    addTearDown(() => notifications.setActiveContext(null, null));
    expect(await arrives('while it was open'), 'while it was open');
  });

  test('only what is newer when the app is opened is announced', () async {
    final c = container();
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    final said = <SyncNotice?>[];
    c.listen(syncNoticeProvider, (_, next) => said.add(next));
    final auto = c.read(autoSyncProvider);
    addTearDown(auto.stopForTest);
    const download = SyncProgress(total: 2, message: 'Pulling chat:X_0');
    const upload = SyncProgress(total: 2, message: 'Pushing chat:X_0');
    Future<List<SyncNotice?>> after(Future<void> Function() work) async {
      said.clear();
      await work();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return [...said];
    }

    service.steps = const [download, upload];
    expect(await after(auto.launch), [SyncNotice.syncing, SyncNotice.done]);
    c.read(syncNoticeProvider.notifier).state = null;

    // While the app is in use, and when only the focus came back.
    expect(await after(auto.now), isEmpty);
    expect(await after(() async => auto.resumed()), isEmpty);

    // Opened again.
    await auto.leaving();
    service.steps = const [upload];
    expect(await after(() async => auto.resumed()), isEmpty);
    await auto.leaving();
    service.steps = const [download];
    expect(await after(() async => auto.resumed()), [
      SyncNotice.syncing,
      SyncNotice.done,
    ]);

    // A failure is said once, not on every retry.
    await auto.leaving();
    service.error = StateError('broken');
    expect(await after(() async => auto.resumed()), [
      SyncNotice.syncing,
      SyncNotice.failed,
    ]);
    expect(await after(auto.now), [SyncNotice.syncing, null]);
    service.error = null;
    expect(await after(auto.now), [SyncNotice.syncing, SyncNotice.done]);

    // Being offline is no fault.
    c.read(syncNoticeProvider.notifier).state = null;
    await auto.leaving();
    service.error = DioException.connectionError(
      requestOptions: RequestOptions(),
      reason: 'offline',
    );
    expect(await after(() async => auto.resumed()), [SyncNotice.syncing, null]);
  });

  test('settings that arrive are in use without a restart', () async {
    final c = container();
    addTearDown(() async {
      c.dispose();
      await db.close();
    });
    expect(c.read(globalVarsProvider), isEmpty);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('globalVars', '{"mood":"calm"}');
    await prefs.setString('activePresetId', 'R1');
    await c.read(syncRefreshProvider).only({'local_storage:local_storage'});
    expect(c.read(globalVarsProvider), {'mood': 'calm'});
    expect(c.read(activePresetIdProvider), 'R1');
  });
}

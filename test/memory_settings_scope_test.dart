import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/llm/memory_injection_service.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/memory_settings_provider.dart';
import 'package:glaze_flutter/features/memory/controllers/memory_book_controller.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
  });

  /// A chat whose book was made before the settings were changed.
  Future<void> olderChat(String sessionId, {bool enabled = true}) => container
      .read(memoryBookRepoProvider)
      .put(
        MemoryBook(
          id: sessionId,
          sessionId: sessionId,
          settings: MemoryBookSettings(enabled: enabled, maxInjectedEntries: 7),
          entries: [
            for (var i = 0; i < 7; i++)
              MemoryEntry(
                id: '$sessionId-$i',
                title: 'Harbour $i',
                content: 'What happened at the harbour, part $i.',
                keys: const ['harbour'],
              ),
          ],
        ),
      );

  Future<int> injected(String sessionId) async {
    final selection =
        await MemoryInjectionService(
          container.read(memoryBookRepoProvider),
          container.read(memoryCatalogRepoProvider),
          () => container.read(memoryGlobalSettingsProvider),
        ).buildCandidates(
          sessionId: sessionId,
          history: const [
            ChatMessage(id: 'u', role: 'user', content: 'Back to the harbour.'),
          ],
          currentText: 'Back to the harbour.',
        );
    return selection.entries.length;
  }

  Future<MemoryBookController> panel(WidgetTester tester, String id) async {
    late MemoryBookController controller;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, _) {
            controller = MemoryBookController(ref, id, 'c');
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.runAsync(controller.load);
    return controller;
  }

  test('a changed limit applies to a chat that already had a book', () async {
    await olderChat('old');
    await container
        .read(memoryGlobalSettingsProvider.notifier)
        .save(const MemoryGlobalSettings(maxInjectedEntries: 2));
    expect(await injected('old'), 2);
  });

  test('memory a plugin switched off in one chat stays off there', () async {
    await olderChat('off', enabled: false);
    await olderChat('on');
    expect(await injected('off'), 0);
    expect(await injected('on'), greaterThan(0));
  });

  testWidgets('the switch in the sheet reaches every chat', (tester) async {
    await tester.runAsync(() async {
      await olderChat('a', enabled: false);
      await olderChat('b', enabled: false);
      await container
          .read(memoryGlobalSettingsProvider.notifier)
          .save(const MemoryGlobalSettings(enabled: false));
    });
    final controller = await panel(tester, 'a');
    await tester.runAsync(
      () => controller.updateSettings(
        controller.globalSettingsAsBookSettings().copyWith(enabled: true),
        0.5,
      ),
    );
    expect(await tester.runAsync(() => injected('b')), greaterThan(0));
  });

  testWidgets('an edit in an open panel leaves removed memories out', (
    tester,
  ) async {
    await tester.runAsync(() => olderChat('a'));
    final controller = await panel(tester, 'a');
    await tester.runAsync(() async {
      final repo = container.read(memoryBookRepoProvider);
      // What deleting a message does while the panel is open.
      await repo.deleteEntry(sessionId: 'a', entryId: 'a-0');
      await controller.addEntry(
        const MemoryEntry(id: 'new', title: 'New', content: 'New'),
      );
      final stored = (await repo.getBySessionId('a'))!.entries;
      expect([for (final e in stored) e.id], isNot(contains('a-0')));
      expect([for (final e in stored) e.id], contains('new'));
    });
  });
}

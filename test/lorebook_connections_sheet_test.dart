import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_connections_sheet.dart';
import 'package:glaze_flutter/shared/widgets/connection_sheet_widgets.dart';

/// Removing a lorebook's connections, for a book that is also globally on.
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

  Future<Lorebook> stored() async =>
      (await container.read(lorebookRepoProvider).getById('lb'))!;

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
  }

  Future<void> open(
    WidgetTester tester, {
    Map<String, List<String>> character = const {},
    Map<String, List<String>> chat = const {},
  }) async {
    await tester.runAsync(() async {
      await container
          .read(lorebookRepoProvider)
          .put(
            Lorebook(
              id: 'lb',
              name: 'Harbour',
              enabled: true,
              activationScope: 'character',
              activationTargetId: character.keys.first,
              entries: const [LorebookEntry(id: '1', content: 'lore')],
            ),
          );
      container.read(lorebookActivationsProvider.notifier).state =
          LorebookActivations(character: character, chat: chat);
      await container.read(lorebooksProvider.future);
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(body: LorebookConnectionsSheet(lorebookId: 'lb')),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> removeFirst(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(ConnectionChip).first,
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pump();
  }

  /// What the lorebook editor does on every edit.
  Future<void> editBook(WidgetTester tester) => tester.runAsync(() async {
    final book = (await container.read(lorebooksProvider.future)).single;
    await container
        .read(lorebooksProvider.notifier)
        .updateLorebook(book.copyWith(name: 'Harbour nights'));
  });

  testWidgets('the last connection stays removed after the book is edited', (
    tester,
  ) async {
    await open(
      tester,
      character: {
        'c1': ['lb'],
      },
    );
    await removeFirst(tester);
    await settle(tester);
    await editBook(tester);
    await settle(tester);

    expect(find.byType(ConnectionChip), findsNothing);
    expect(container.read(lorebookActivationsProvider).character, isEmpty);
    final book = (await tester.runAsync(stored))!;
    expect(book.activationTargetId, isNull);
    expect(book.enabled, isTrue);
    expect(book.entries, hasLength(1));
  });

  testWidgets('two connections removed at once both stay removed', (
    tester,
  ) async {
    await open(
      tester,
      character: {
        'c1': ['lb'],
        'c2': ['lb'],
      },
    );
    await removeFirst(tester);
    await removeFirst(tester);
    await settle(tester);
    expect(container.read(lorebookActivationsProvider).character, isEmpty);
    expect((await tester.runAsync(stored))!.activationTargetId, isNull);
  });

  testWidgets('a book that is still linked to a chat follows that link', (
    tester,
  ) async {
    await open(
      tester,
      character: {
        'c1': ['lb'],
      },
      chat: {
        's1': ['lb'],
      },
    );
    await removeFirst(tester);
    await settle(tester);
    final book = (await tester.runAsync(stored))!;
    expect((book.activationScope, book.activationTargetId), ('chat', 's1'));
  });
}

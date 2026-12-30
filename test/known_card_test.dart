import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/services/character_bulk_import_service.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/features/character_list/character_file_import_helper.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/duplicates/library_duplicates_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/duplicates_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Importing a card that is in the library already.
void main() {
  setUpAll(initLocalizationOnce);

  CharacterImportSource file(String name) => CharacterImportSource(
    name: '$name.json',
    openBytes: () async => Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'name': name,
          'description': 'The one and only $name.',
          'first_mes': 'Hello.',
        }),
      ),
    ),
  );

  Future<LibraryFixture> import(WidgetTester tester, List<String> names) async {
    final app = LibraryFixture.create(tester);
    await addCopies(app, ['mine'], name: 'Mira');
    await app.open();
    final element = tester.element(find.byType(CharacterListScreen));
    await tester.runAsync(() async {
      // Not awaited: a question may be waiting for its answer.
      runCharacterBulkImport(element, element as WidgetRef, [
        for (final name in names) file(name),
      ]).ignore();
    });
    return app;
  }

  final question = find.text('Already in your library');

  Future<LibraryFixture> importKnown(WidgetTester tester) async {
    final app = await import(tester, ['Mira']);
    await app.until(() => question.evaluate().isNotEmpty);
    expect(question, findsOneWidget);
    await app.settle();
    return app;
  }

  Future<void> imported(LibraryFixture app, int cards) => app.until(
    () async =>
        (await app.container.read(characterRepoProvider).getAll()).length ==
        cards,
  );

  Future<List<Character>> library(LibraryFixture app) async {
    for (var i = 0; i < 4; i++) {
      await app.settle();
    }
    return app.container.read(characterRepoProvider).getAll();
  }

  testWidgets('asks, and opens the one that is there', (tester) async {
    final app = await importKnown(tester);
    await app.tap(find.text('Open existing'));
    final detail = find.byType(CharacterDetailScreen);
    await app.until(() => detail.evaluate().isNotEmpty);
    expect(await library(app), hasLength(1));
    expect(detail, findsOneWidget);
    await app.finish();
  });

  testWidgets('imported anyway, it is not offered to combine', (tester) async {
    final app = await importKnown(tester);
    await app.tap(find.text('Import anyway'));
    await app.until(() => app.container.read(keptApartProvider).isNotEmpty);
    final cards = await library(app);
    expect(cards, hasLength(2));
    expect(app.container.read(keptApartProvider).single, contains('mine'));
    await app.finish();
  });

  testWidgets('closing the question imports nothing', (tester) async {
    final app = await importKnown(tester);
    await app.back();
    expect(await library(app), hasLength(1));
    expect(find.byType(CharacterDetailScreen), findsNothing);
    await app.finish();
  });

  testWidgets('a new card goes through without a question', (tester) async {
    final app = await import(tester, ['Nova']);
    await imported(app, 2);
    expect(question, findsNothing);
    expect(await library(app), hasLength(2));
    await app.finish();
  });

  testWidgets('several files are counted, not asked about', (tester) async {
    final app = await import(tester, ['Mira', 'Nova']);
    final counted = find.textContaining('1 was in your library already');
    await app.until(() => counted.evaluate().isNotEmpty);
    expect(question, findsNothing);
    expect(counted, findsOneWidget);
    expect(await library(app), hasLength(3));
    await app.finish();
  });
}

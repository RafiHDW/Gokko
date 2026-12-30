import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_list/character_detail_launcher.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/character_list/widgets/variation_row.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_provider.dart';
import 'package:glaze_flutter/features/cloud_sync/widgets/sync_sheet.dart';
import 'package:glaze_flutter/features/duplicates/duplicates_note.dart';
import 'package:glaze_flutter/features/duplicates/duplicates_screen.dart';
import 'package:glaze_flutter/features/duplicates/library_duplicates_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/duplicates_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  Future<LibraryFixture> open(WidgetTester tester) async {
    final app = LibraryFixture.create(
      tester,
      overrides: [duplicatesWithoutCloud],
    );
    await addCopies(app, ['phone', 'laptop'], name: 'Mira', chats: 1);
    await addCopies(app, ['p2', 'l2'], name: 'Tobias');
    await app.open();
    return app;
  }

  Future<List<int>> groupSizes(LibraryFixture app) async {
    // The writes run on a clock that only settling moves.
    for (var i = 0; i < 6; i++) {
      await app.settle();
    }
    final repo = app.container.read(characterRepoProvider);
    return [
      (await repo.getVariants('phone')).length,
      (await repo.getVariants('p2')).length,
    ];
  }

  testWidgets('combines what is ticked and leaves the rest', (tester) async {
    final app = await open(tester);
    expect(find.text('2 characters are here twice'), findsOneWidget);

    await app.tap(find.byType(DuplicatesNote));
    expect(find.byType(DuplicatesScreen), findsOneWidget);
    expect(find.text('2 copies • 2 chats'), findsOneWidget);

    await app.tap(find.text('Tobias').last);
    await app.tap(find.text('Combine'));
    await app.settle();
    expect(find.text('Combined. Every chat is kept.'), findsOneWidget);

    expect(await groupSizes(app), [2, 1]);
    // The page stays for the one that is left.
    expect(find.byType(DuplicatesScreen), findsOneWidget);
    await app.finish();
  });

  testWidgets('combining everything closes the page and the note goes', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byType(DuplicatesNote));
    await app.tap(find.text('Combine'));

    expect(await groupSizes(app), [2, 2]);
    expect(find.byType(DuplicatesScreen), findsNothing);
    expect(find.textContaining('here twice'), findsNothing);
    await app.finish();
  });

  testWidgets('kept separate, nothing changes and the note goes', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.byType(DuplicatesNote));
    await app.tap(find.text('Keep separate'));

    expect(await groupSizes(app), [1, 1]);
    expect(app.container.read(keptApartProvider), {'laptop|phone', 'l2|p2'});
    expect(find.byType(DuplicatesScreen), findsNothing);
    expect(find.textContaining('here twice'), findsNothing);
    await app.finish();
  });

  testWidgets('a combined card can be separated from its menu', (tester) async {
    final app = await open(tester);
    app.container.read(libraryCombinerProvider).combine([
      {'phone', 'laptop'},
    ]).ignore();
    expect(await groupSizes(app), [2, 1]);
    openCharacterVariations(
      tester.element(find.byType(CharacterListScreen)),
      groupId: 'phone',
      sourceId: 'phone',
    ).ignore();
    await app.settle();
    expect(find.byType(VariationRow), findsNWidgets(2));

    // The first one has nothing to leave.
    final menus = find.descendant(
      of: find.byType(VariationRow),
      matching: find.byIcon(Icons.more_vert_rounded),
    );
    await app.tap(menus.first);
    expect(find.text('Separate'), findsNothing);
    await app.back();

    await app.tap(menus.last);
    await app.tap(find.text('Separate'));
    expect((await groupSizes(app)).first, 1);
    expect(app.container.read(keptApartProvider), {'laptop|phone'});
    await app.finish();
  });

  testWidgets('Cloud sync has the same note', (tester) async {
    final app = await open(tester);
    app.container.read(routerProvider).go('/sync');
    await app.settle();
    app.container.read(syncConnectedProvider.notifier).state = true;
    await app.settle();
    await app.tap(
      find.descendant(
        of: find.byType(SyncSheet),
        matching: find.byType(DuplicatesNote),
      ),
    );
    expect(find.byType(DuplicatesScreen), findsOneWidget);
    await app.finish();
  });

  testWidgets('without sync there is no note', (tester) async {
    final app = LibraryFixture.create(tester);
    await addCopies(app, ['phone', 'laptop'], name: 'Mira');
    await app.open();
    expect(find.textContaining('here twice'), findsNothing);
    await app.finish();
  });
}

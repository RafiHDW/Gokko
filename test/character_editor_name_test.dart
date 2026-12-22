import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  testWidgets(
    'blank name keeps the last saved name and still saves other edits',
    (tester) async {
      final library = LibraryFixture.create(tester);
      await tester.runAsync(() => library.character('Ada'));
      await library.open(
        size: const Size(540, 920),
        location: '/character/Ada/edit',
      );
      final fields = find.byType(EditableText);
      final repo = library.container.read(characterRepoProvider);
      await tester.enterText(fields.first, '   ');
      await tester.pump();
      expect(find.text('Name is required.'), findsOneWidget);
      // Twice: past the debounce, then until the save has left its transaction.
      await tester.enterText(fields.at(1), 'Countess');
      await library.settle();
      await library.settle();
      final cards = await tester.runAsync(repo.getAll);
      expect(cards!.single.name, 'Ada');
      expect(cards.single.displayName, 'Countess');

      await tester.enterText(fields.first, 'Ada Lovelace');
      await library.settle();
      await library.settle();
      expect(find.text('Name is required.'), findsNothing);
      final renamed = await tester.runAsync(repo.getAll);
      expect(renamed!.single.name, 'Ada Lovelace');
      await library.finish();
    },
  );
}

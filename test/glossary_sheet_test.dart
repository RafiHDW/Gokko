import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/shared/widgets/menu_group.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  testWidgets('the glossary finds a term by its old name and steps back out', (
    tester,
  ) async {
    final app = LibraryFixture.create(tester);
    await app.open(size: const Size(400, 900), location: '/settings/glossary');
    expect(find.widgetWithText(MenuItem, 'Text rules (regex)'), findsOneWidget);
    expect(find.text('1 terms'), findsNothing);

    await tester.enterText(find.byType(TextField), 'Embeddings');
    await app.settle();
    // An exact match on another name comes first.
    expect(
      tester.widget<MenuItem>(find.byType(MenuItem).first).label,
      'Smart search',
    );
    await app.tap(find.text('Smart search').first);
    expect(
      find.textContaining('search by meaning', findRichText: true),
      findsOneWidget,
    );

    await app.back();
    expect(find.byType(TextField), findsOneWidget);
    await app.finish();
  });
}

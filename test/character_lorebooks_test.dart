import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_import_use.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Several lorebooks for one character, picked in its editor or right after an
/// import.
void main() {
  setUpAll(initLocalizationOnce);

  Future<LibraryFixture> seed(WidgetTester tester, {String? world}) async {
    final library = LibraryFixture.create(tester);
    await tester.runAsync(() async {
      await library.character('Ada', groupId: 'group');
      final characters = library.container.read(characterRepoProvider);
      final ada = (await characters.getAll()).single;
      await characters.put(ada.copyWith(world: world));
      await library.container.read(lorebookRepoProvider).putAll(const [
        Lorebook(id: 'harbour', name: 'Harbour', enabled: false),
        Lorebook(id: 'magic', name: 'Magic', enabled: false),
        Lorebook(id: 'cities', name: 'Cities', enabled: false),
      ]);
    });
    return library;
  }

  List<String> linked(LibraryFixture library) =>
      library.container.read(lorebookActivationsProvider).character['group'] ??
      const [];

  Finder row(String id) => find.byKey(ValueKey('character_lorebook_$id'));

  testWidgets('the editor adds and removes any number of lorebooks', (
    tester,
  ) async {
    final library = await seed(tester, world: 'Cities');
    await library.open(
      size: const Size(540, 1400),
      location: '/character/Ada/edit',
    );
    final choose = find.byKey(const Key('character_lorebooks_choose'));
    await tester.scrollUntilVisible(
      choose,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await library.settle();
    expect(row('cities'), findsOneWidget, reason: 'named by the card');

    await library.tap(choose);
    await library.tap(find.byKey(const ValueKey('pick_lorebook_harbour')));
    await library.tap(find.byKey(const ValueKey('pick_lorebook_magic')));
    expect(linked(library), ['harbour', 'magic']);
    await library.tap(find.byKey(const ValueKey('pick_lorebook_magic')));
    await library.tap(find.byKey(const ValueKey('pick_lorebook_cities')));
    expect(linked(library), ['harbour']);
    await library.back();

    expect(row('harbour'), findsOneWidget);
    expect(row('magic'), findsNothing);
    expect(row('cities'), findsNothing);
    final ada = await tester.runAsync(
      () => library.container.read(characterRepoProvider).getById('Ada'),
    );
    expect(ada!.world, isNull);

    await library.tap(
      find.descendant(of: row('harbour'), matching: find.byIcon(Icons.close)),
    );
    expect(row('harbour'), findsNothing);
    expect(linked(library), isEmpty);
    await library.finish();
  });

  testWidgets(
    'on desktop the header says Add in words',
    (tester) async {
      final library = await seed(tester);
      await library.open(
        size: const Size(1280, 800),
        desktop: true,
        location: '/settings/lorebooks',
      );
      await library.tap(find.text('Add'));
      expect(find.text('Import from File'), findsOneWidget);
      await library.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('imported lorebooks go to the character that is picked', (
    tester,
  ) async {
    final library = await seed(tester);
    await library.open(location: '/characters');
    await tester.runAsync(
      () => library.container.read(lorebooksProvider.future),
    );
    final list = tester.element(find.byType(CharacterListScreen));
    Future<void> ask() async {
      unawaited(
        askWhereToUseLorebooks(list, list as WidgetRef, ['harbour', 'magic']),
      );
      await library.settle();
    }

    await ask();
    expect(
      find.text('Where should these 2 lorebooks be used?'),
      findsOneWidget,
    );
    await library.tap(find.text('Decide later'));
    expect(linked(library), isEmpty);

    await ask();
    await library.tap(find.text('With a character'));
    await tester.tap(find.text('Ada').last, warnIfMissed: false);
    await library.settle();
    expect(linked(library), ['harbour', 'magic']);

    await ask();
    await library.tap(find.text('Use in every chat'));
    final books = await tester.runAsync(
      () => library.container.read(lorebookRepoProvider).getAll(),
    );
    expect(
      {for (final book in books!) book.id: book.enabled},
      {'harbour': true, 'magic': true, 'cities': false},
    );
    await library.finish();
  });
}

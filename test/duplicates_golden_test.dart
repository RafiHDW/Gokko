import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/features/character_list/character_detail_launcher.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_provider.dart';
import 'package:glaze_flutter/features/duplicates/duplicates_note.dart';
import 'package:glaze_flutter/features/duplicates/known_card_sheet.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/duplicates_fixture.dart';
import 'helpers/golden_fonts.dart';
import 'helpers/pump_glaze_app.dart';

/// Renders the note about copies, the page behind it and the import question,
/// with the variations sheet they are modelled on, for design review.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/duplicates_golden_test.dart
void main() {
  late Directory art;

  setUpAll(() async {
    await initLocalizationOnce();
    if (!runGoldens) return;
    await loadGoldenFonts();
    art = Directory.systemTemp.createTempSync('gokko_duplicates_art');
  });
  tearDownAll(() {
    if (!runGoldens) return;
    // Windows may still hold the last picture open.
    try {
      art.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  for (final (name, size, desktop, light) in const [
    ('phone_dark', Size(390, 844), false, false),
    ('phone_light', Size(390, 844), false, true),
    ('desktop_dark', Size(1440, 900), true, false),
    ('desktop_light', Size(1440, 900), true, true),
  ]) {
    testWidgets(name, (tester) async {
      Future<String> portrait(int seed) async {
        final file = File('${art.path}/$seed.png');
        await tester.runAsync(() => paintPortrait(file, seed));
        return file.path;
      }

      final app = LibraryFixture.create(
        tester,
        overrides: [duplicatesWithoutCloud],
      );
      await addCopies(
        app,
        ['mira1', 'mira2', 'mira3'],
        name: 'Mira',
        avatarPath: await portrait(1),
        chats: 2,
      );
      await addCopies(
        app,
        ['long1', 'long2'],
        name:
            'Bartholomew Alexander Fitzgerald-Montgomery, Keeper of the '
            'Northern Lighthouse and All Its Ghosts',
        avatarPath: await portrait(2),
      );
      await addCopies(app, ['tob1', 'tob2'], name: 'Tobias', chats: 1);
      await addCopies(
        app,
        ['nova'],
        name: 'Nova',
        avatarPath: await portrait(4),
      );
      await addBook(app, 'b1', name: 'Harbour', characterId: 'mira1');
      await addBook(app, 'b2', name: 'Harbour', characterId: 'mira2');
      await addBook(app, 'w1', name: 'World of Saltwick', entries: 12);
      await addBook(app, 'w2', name: 'World of Saltwick', entries: 12);

      Future<void> shoot(String page) async {
        for (var i = 0; i < 4; i++) {
          await app.settle();
        }
        await expectLater(
          find.byType(MaterialApp).first,
          matchesGoldenFile('goldens/duplicates_${name}_$page.png'),
        );
      }

      await app.open(size: size, desktop: desktop);
      if (light) {
        // Not awaited: the save runs on a clock that only settling moves.
        unawaited(
          app.container
              .read(themeProvider.notifier)
              .setThemeMode(kThemeModeLight),
        );
      }
      await shoot('library');

      await app.tap(find.byType(DuplicatesNote));
      await app.tap(find.text('Tobias').last);
      await shoot('review');

      app.container.read(routerProvider).go('/settings');
      await app.settle();
      await app.back();
      app.container.read(routerProvider).go('/characters');
      await app.settle();
      final library = tester.element(find.byType(CharacterListScreen));
      unawaited(
        openCharacterVariations(library, groupId: 'mira1', sourceId: 'mira1'),
      );
      await shoot('model_variations');
      await app.back();

      unawaited(
        chooseImport(
          library,
          library as WidgetRef,
          const Character(
            id: 'new',
            name: 'Nova',
            description: 'The one and only Nova.',
            firstMes: 'Hello.',
          ),
        ),
      );
      await shoot('import');
      await app.back();

      app.container.read(routerProvider).go('/sync');
      await app.settle();
      app.container.read(syncConnectedProvider.notifier).state = true;
      await shoot('sync');
      await app.finish();
    }, skip: !runGoldens);
  }
}

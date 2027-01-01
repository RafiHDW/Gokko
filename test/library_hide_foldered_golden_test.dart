import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/golden_fonts.dart';
import 'helpers/pump_glaze_app.dart';

/// Renders the library with "Hide characters in folders": its switch, All
/// without the filed characters, and All with everyone filed.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/library_hide_foldered_golden_test.dart
void main() {
  late Directory art;

  setUpAll(() async {
    await initLocalizationOnce();
    if (!runGoldens) return;
    await loadGoldenFonts();
    art = Directory.systemTemp.createTempSync('gokko_foldered_art');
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
  ]) {
    testWidgets(name, (tester) async {
      const names = ['Mirelle', 'Oswin Thatch', 'Juno Ferrow', 'Ilya Wren'];
      final app = LibraryFixture.create(tester);
      await tester.runAsync(() async {
        for (final (i, who) in names.indexed) {
          final file = File('${art.path}/$i.png');
          await paintPortrait(file, i + 1);
          await app.character(
            'c$i',
            name: who,
            createdAt: 10 - i,
            avatarPath: file.path,
          );
        }
        await app.folder('Fantasy', ['c0', 'c2']);
      });

      Future<void> shoot(String page) async {
        for (var i = 0; i < 4; i++) {
          await app.settle();
        }
        await expectLater(
          find.byType(MaterialApp).first,
          matchesGoldenFile('goldens/library_foldered_${name}_$page.png'),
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
      await app.settle();
      await app.tap(find.byIcon(Icons.filter_alt_outlined));
      await app.tap(find.text('Hide characters in folders'));
      await shoot('switch');
      await app.back();
      await shoot('on');
      // Not awaited either: the open library is listening to the folders.
      unawaited(app.folder('Later', ['c1', 'c3']));
      await shoot('empty');
      await app.finish();
    }, skip: !runGoldens);
  }
}

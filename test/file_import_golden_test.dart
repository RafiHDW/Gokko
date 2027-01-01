import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/import/import_file.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/file_import/incoming_files.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/import_fixtures.dart';
import 'helpers/live_chat_fixture.dart' show loadGoldenFonts;
import 'helpers/pump_glaze_app.dart';

/// Renders what the importer asks and says, for design review.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens \
///     test/file_import_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await loadGoldenFonts();
  });

  for (final mode in const [kThemeModeDark, kThemeModeLight]) {
    testWidgets(mode, (tester) async {
      final app = LibraryFixture.create(tester);
      await tester.runAsync(() async {
        await app.character('ilya', name: 'Ilya', description: 'A tailor.');
        await app.container
            .read(presetRepoProvider)
            .put(const Preset(id: 'mine', name: 'Slow burn'));
      });
      await app.open(size: const Size(390, 844));
      unawaited(app.container.read(themeProvider.notifier).setThemeMode(mode));
      await app.settle();

      Future<void> drop(List<ImportFile> files, String text, String as) async {
        await tester.runAsync(
          () async =>
              app.container.read(incomingFilesProvider.notifier).add(files),
        );
        await app.until(() => find.textContaining(text).evaluate().isNotEmpty);
        await app.settle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/file_import_${as}_$mode.png'),
        );
      }

      await drop(
        [importFile('Juno Hale.json', unclearJson)],
        'Persona or character?',
        'unclear',
      );
      await app.back();
      await drop(
        [importFile('x.json', regexJson)],
        'Where should this',
        'regex',
      );
      await app.back();
      await drop(
        [importFile('Mira - 2026-12-30@21h04m.jsonl', chatJsonl('Mira'))],
        'Character for “Mira - 2026-12-30@21h04m.jsonl”',
        'chat',
      );
      await app.back();
      await drop(
        [
          importFile('b.json', personaJson),
          importFile('d.json', presetJson),
          importFile('package.json', 'Dear diary'),
        ],
        'Personas: Imported “Juno”',
        'mixed',
      );
      await app.finish();
    }, skip: !_runGoldens);
  }
}

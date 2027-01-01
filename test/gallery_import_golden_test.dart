import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/services/character_bulk_import_service.dart';
import 'package:glaze_flutter/features/character_list/character_file_import_helper.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/live_chat_fixture.dart' show loadGoldenFonts;
import 'helpers/onboarding_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Renders the gallery row of the Add menu and of first-run setup, and the
/// message for a picture without a card, to PNG for design review.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens \
///     test/gallery_import_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

final _android = TargetPlatformVariant.only(TargetPlatform.android);

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await loadGoldenFonts();
  });

  Future<void> shoot(LibraryFixture app, String name) async {
    await app.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/gallery_import_$name.png'),
    );
  }

  for (final mode in const ['dark', 'light']) {
    testWidgets(
      mode,
      (tester) async {
        final f = OnboardingFixture.create(tester);
        await f.open(pixelRatio: 2);
        await f.tap('Next');
        if (mode == 'light') await f.tap('Light');
        await f.tap('Next');
        await f.tap('Skip for now');
        await f.tap('Skip for now');
        if (find.text('From a file').evaluate().isEmpty) {
          await f.tap('Not now');
        }
        await shoot(f.app, '${mode}_setup');
        await f.leaveBy('Skip for now');

        await f.tap('Add');
        await shoot(f.app, '${mode}_menu');
        await f.app.back();

        final element = tester.element(find.byType(CharacterListScreen));
        await tester.runAsync(() async {
          runCharacterBulkImport(element, element as WidgetRef, [
            CharacterImportSource(
              name: 'photo.jpg',
              openBytes: () async =>
                  Uint8List.fromList(const [0xFF, 0xD8, 0xFF, 0xE0]),
            ),
          ]).ignore();
        });
        await f.app.until(
          () => find.textContaining('No character card').evaluate().isNotEmpty,
        );
        await shoot(f.app, '${mode}_no_card');
        await f.app.finish();
      },
      skip: !_runGoldens,
      variant: _android,
    );
  }
}

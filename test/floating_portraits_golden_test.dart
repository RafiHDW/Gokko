import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Both portraits over a chat. The messages are drawn by a web page, which a
/// widget test cannot run, so a caption stands in their place.
///
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/floating_portraits_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

void main() {
  late Directory art;
  setUpAll(() async {
    await initLocalizationOnce();
    if (!_runGoldens) return;
    await loadGoldenFonts();
    art = Directory.systemTemp.createTempSync('gokko_portraits_art');
    await paintPortrait(File('${art.path}/0.png'), 1);
    await paintPortrait(File('${art.path}/1.png'), 4);
  });
  tearDownAll(() {
    if (!_runGoldens) return;
    // Windows may still hold the last picture open.
    try {
      art.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  for (final (name, size, mode) in const [
    ('phone_dark', Size(390, 844), 'dark'),
    ('phone_light', Size(390, 844), 'light'),
    ('windows_dark', Size(1440, 900), 'dark'),
    ('windows_light', Size(1440, 900), 'light'),
  ]) {
    final desktop = name.startsWith('windows');
    testWidgets(
      name,
      (t) async {
        final f = await LiveChatFixture.create(
          t,
          avatarPath: '${art.path}/0.png',
        );
        await t.runAsync(
          () => f.library.container
              .read(personaRepoProvider)
              .put(
                Persona(
                  id: 'reader',
                  name: 'Reader',
                  avatarPath: '${art.path}/1.png',
                ),
              ),
        );
        await f.open(size: size, desktop: desktop);
        // Not awaited: the save runs on a clock that only settling moves.
        unawaited(
          f.library.container.read(themeProvider.notifier).setThemeMode(mode),
        );
        for (final i in [0, 1]) {
          await f.page.emit('onImageClick', ['${art.path}/$i.png']);
        }
        for (var i = 0; i < 4; i++) {
          await f.library.settle();
        }
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/floating_portraits_$name.png'),
        );
        await f.library.finish();
      },
      skip: !_runGoldens,
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }
}

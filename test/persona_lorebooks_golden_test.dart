import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/lorebook_provider.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_connections_sheet.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_list_screen.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

// GLAZE_GOLDENS=1 flutter test test/persona_lorebooks_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

Future<ByteData> _font(String path) async =>
    ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer);

Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}'
      '/bin/cache/artifacts/material_fonts';
  await (FontLoader(
    'MaterialIcons',
  )..addFont(_font('$fonts/MaterialIcons-Regular.otf'))).load();
  for (final family in const ['Roboto', 'Segoe UI', 'monospace']) {
    final loader = FontLoader(family);
    for (final weight in const ['Regular', 'Medium', 'Bold']) {
      loader.addFont(_font('$fonts/Roboto-$weight.ttf'));
    }
    await loader.load();
  }
}

/// The persona editor beside the character editor it copies, the picker and the
/// lorebook's own sheet.
void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await _loadFonts();
  });

  for (final (name, size, desktop, mode) in const [
    ('phone_dark', Size(390, 844), false, kThemeModeDark),
    ('phone_light', Size(390, 844), false, kThemeModeLight),
    ('desktop_dark', Size(1440, 900), true, kThemeModeDark),
    ('desktop_light', Size(1440, 900), true, kThemeModeLight),
  ]) {
    testWidgets(
      'persona lorebooks, $name',
      (tester) async {
        final library = LibraryFixture.create(tester);
        final c = library.container;
        await tester.runAsync(() async {
          await library.character('Ada', groupId: 'Ada');
          final personas = c.read(personaRepoProvider);
          await personas.put(
            const Persona(
              id: 'juno',
              name: 'Juno',
              prompt: 'A sailor who left the navy and never says why.',
              createdAt: 1,
            ),
          );
          await personas.put(
            const Persona(
              id: 'ilya',
              name: 'Ilya of the Very Long Name That Does Not End Anywhere',
              createdAt: 2,
            ),
          );
          await c.read(lorebookRepoProvider).putAll(const [
            Lorebook(id: 'navy', name: 'Navy years', enabled: false),
            Lorebook(
              id: 'harbour',
              name: 'The harbour, its taverns and everyone who drinks in them',
              enabled: false,
            ),
            Lorebook(id: 'magic', name: 'Magic'),
          ]);
        });
        await library.open(
          size: size,
          desktop: desktop,
          location: '/settings/personas',
        );
        unawaited(c.read(themeProvider.notifier).setThemeMode(mode));
        await tester.runAsync(() async {
          final books = c.read(lorebooksProvider.notifier);
          await c.read(lorebooksProvider.future);
          for (final persona in const ['juno', 'ilya']) {
            await books.linkToPersona('navy', persona);
            await books.linkToPersona('harbour', persona);
          }
          await books.linkToCharacter(const ['navy', 'harbour'], 'Ada');
        });
        Future<void> shoot(String what) async {
          for (var i = 0; i < 3; i++) {
            await library.settle();
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/persona_lorebooks_${name}_$what.png'),
          );
        }

        await library.tap(find.byIcon(Icons.more_vert_rounded).last);
        await library.tap(find.text('Edit'));
        final choose = find.byKey(const Key('persona_lorebooks_choose'));
        await tester.ensureVisible(choose);
        await shoot('editor');
        await library.tap(choose);
        await shoot('picker');
        await library.back();

        c.read(routerProvider).go('/settings/lorebooks');
        await library.settle();
        showLorebookConnections(
          tester.element(find.byType(LorebookListScreen)),
          'navy',
        );
        await shoot('used_by');
        await library.back();

        c.read(routerProvider).go('/character/Ada/edit');
        await library.settle();
        await tester.scrollUntilVisible(
          find.byKey(const Key('character_lorebooks_choose')),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await shoot('model_character');
        await library.finish();
      },
      skip: !_runGoldens,
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }
}

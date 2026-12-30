import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_menu_button.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

// GLAZE_GOLDENS=1 flutter test test/new_chat_golden_test.dart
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

const _personas = [
  Persona(
    id: 'sailor',
    name: 'Juno',
    prompt: 'A sailor of twenty-six who left the navy and never says why.',
    createdAt: 1,
  ),
  Persona(
    id: 'scholar',
    name: 'Ilya of the Very Long Name That Does Not End',
    prompt:
        'A quiet scholar who writes everything down, owns three coats and '
        'has read every book in the harbour library at least twice.',
    createdAt: 2,
  ),
  Persona(id: 'blank', name: 'Sable', createdAt: 3),
];

void main() {
  late Directory art;
  setUpAll(() async {
    await initLocalizationOnce();
    if (!_runGoldens) return;
    await _loadFonts();
    art = Directory.systemTemp.createTempSync('glaze_new_chat_art');
  });
  tearDownAll(() {
    if (_runGoldens) art.deleteSync(recursive: true);
  });

  for (final (name, size, desktop, mode) in const [
    ('phone_dark', Size(390, 844), false, kThemeModeDark),
    ('phone_light', Size(390, 844), false, kThemeModeLight),
    ('desktop', Size(1440, 900), true, kThemeModeDark),
  ]) {
    testWidgets(
      'new chat, $name',
      (tester) async {
        final portrait = File('${art.path}/$name.png');
        await tester.runAsync(() => paintPortrait(portrait, 3));
        final f = await LiveChatFixture.create(tester);
        await tester.runAsync(() async {
          final repo = f.library.container.read(personaRepoProvider);
          for (final persona in _personas) {
            await repo.put(
              persona.id == 'sailor'
                  ? persona.copyWith(avatarPath: portrait.path)
                  : persona,
            );
          }
        });
        await f.open(size: size, desktop: desktop);
        unawaited(
          f.library.container.read(themeProvider.notifier).setThemeMode(mode),
        );
        Future<void> shoot(String what) async {
          for (var i = 0; i < 3; i++) {
            await f.library.settle();
          }
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/new_chat_${name}_$what.png'),
          );
        }

        final newChat = find.text(ChatMenuAction.newChat.labelKey.tr());
        if (!desktop) {
          await f.library.tap(find.byType(ChatMenuButton));
          await shoot('menu');
        }
        await f.library.tap(newChat.hitTestable());
        await shoot('persona');
        await f.library.back();
        await f.library.finish();
      },
      skip: !_runGoldens,
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }
}

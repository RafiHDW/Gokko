import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/character_list/character_detail_launcher.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/features/character_list/character_editor_screen.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_editor_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/golden_fonts.dart';
import 'helpers/pump_glaze_app.dart';

/// Renders the rebuilt desktop layout to PNG for design review.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens \
///     test/desktop_workspace_golden_test.dart
void main() {
  late Directory art;

  setUpAll(() async {
    await initLocalizationOnce();
    if (!runGoldens) return;
    await loadGoldenFonts();
    art = Directory.systemTemp.createTempSync('gokko_workspace_art');
  });
  tearDownAll(() {
    if (!runGoldens) return;
    // Windows may still hold the last picture open.
    try {
      art.deleteSync(recursive: true);
    } on FileSystemException catch (_) {}
  });

  Future<void> shoot(LibraryFixture app, String name) async {
    for (var i = 0; i < 4; i++) {
      await app.settle();
    }
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/workspace_$name.png'),
    );
  }

  const pages = {
    'characters': '/characters',
    'chats': '/',
    'setup': '/setup',
    'setup_api': '/setup?section=api',
    'setup_agents': '/setup?section=agents',
    'settings': '/settings',
    'chat': '/chat/c0?session=0',
  };

  for (final (name, size, brightness) in const [
    ('1440_dark', Size(1440, 900), Brightness.dark),
    ('1440_light', Size(1440, 900), Brightness.light),
    ('1920_dark', Size(1920, 1080), Brightness.dark),
    ('2560_dark', Size(2560, 1440), Brightness.dark),
    ('1000_dark', Size(1000, 700), Brightness.dark),
    ('900_dark', Size(900, 700), Brightness.dark),
  ]) {
    testWidgets(
      name,
      (tester) async {
        FakeChatPage.install();
        final app = await workspaceApp(
          tester,
          art: art,
          connections: true,
          presets: const [
            'Quiet prose',
            'Vivid prose, long replies',
            'Harbour nights',
            'Short and dry',
          ],
        );
        await app.open(size: size, desktop: true);
        if (brightness == Brightness.light) {
          // Not awaited: the save runs on a clock that only settling moves.
          unawaited(
            app.container
                .read(themeProvider.notifier)
                .setThemeMode(kThemeModeLight),
          );
        }
        for (final MapEntry(:key, :value) in pages.entries) {
          app.container.read(routerProvider).go(value);
          await shoot(app, '${name}_$key');
          if (key == 'setup') {
            await app.tap(find.text('Harbour nights'));
            await shoot(app, '${name}_setup_open');
          }
          if (key == 'settings') {
            await app.tap(find.text('Appearance').first);
            await shoot(app, '${name}_settings_appearance');
            await app.tap(find.text('Customize').first);
            await shoot(app, '${name}_settings_customize');
          }
        }
        if (find.byType(ChatToolsPane).evaluate().isEmpty) {
          await app.tap(find.byType(ChatToolsButton));
          await shoot(app, '${name}_chat_tools');
        }
        await app.tap(
          find.descendant(
            of: find.byType(ChatToolsPane),
            matching: find.text('Presets'),
          ),
        );
        await shoot(app, '${name}_chat_tool');
        unawaited(
          openLorebookEditor(
            tester.element(find.byType(ChatInputBar)),
            'harbour',
          ),
        );
        await shoot(app, '${name}_chat_docked');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
        unawaited(
          showCharacterDetailSheet(
            tester.element(find.byType(ChatInputBar)),
            'c0',
          ),
        );
        await shoot(app, '${name}_chat_character');
        app.container.read(routerProvider).go('/characters');
        await app.settle();
        unawaited(
          openCharacterDetail(
            tester.element(find.byType(Scrollable).last),
            'c0',
          ),
        );
        await shoot(app, '${name}_character');
        unawaited(
          openCharacterEditor(
            tester.element(find.byType(CharacterDetailScreen)),
            'c0',
          ),
        );
        await shoot(app, '${name}_character_editor');
        // Last: its first visit opens a tour over everything.
        app.container.read(routerProvider).go('/browse');
        await shoot(app, '${name}_browse');
        await app.finish();
      },
      skip: !runGoldens,
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }
}

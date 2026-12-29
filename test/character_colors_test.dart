import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/features/character_list/character_accent_provider.dart';
import 'package:glaze_flutter/features/character_list/character_detail_launcher.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/chat/widgets/magic_drawer.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_screen.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav_item.dart';

import 'character_accent_test.dart' show paint;
import 'helpers/character_library_fixture.dart';
import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

const _on = <String, Object>{'characterColors': true};

void main() {
  late Directory art;
  setUpAll(initLocalizationOnce);
  setUp(() => art = Directory.systemTemp.createTempSync('glaze_colors'));
  tearDown(() => art.deleteSync(recursive: true));

  ColorScheme schemeAt(Finder finder, WidgetTester t) =>
      Theme.of(t.element(finder.first)).colorScheme;
  double hueAt(Finder finder, WidgetTester t) =>
      HSLColor.fromColor(schemeAt(finder, t).primary).hue;

  final composer = find.byType(ChatInputBar);
  final profile = find.byType(CharacterDetailScreen);
  const amber = Color(0xFFF2B544);
  double hue(Color color) => HSLColor.fromColor(color).hue;

  Future<String> portrait(WidgetTester t, String name, Color color) async {
    final file = File('${art.path}/$name.png');
    await t.runAsync(() => paint(file, const Color(0xFF202020), color));
    return file.path;
  }

  Future<void> enable(LibraryFixture f, bool value) async {
    final notifier = f.container.read(appSettingsProvider.notifier);
    await f.tester.runAsync(
      () => notifier.save(
        f.container
            .read(appSettingsProvider)
            .value!
            .copyWith(characterColors: value),
      ),
    );
    await f.settle();
    await f.settle();
  }

  testWidgets('off, on and off again in an open chat', (t) async {
    final f = await LiveChatFixture.create(
      t,
      avatarPath: await portrait(t, 'teal', Colors.teal),
    );
    await f.open();
    final off = Theme.of(t.element(composer));
    expect(off.colorScheme.primary, amber);
    expect(
      f.library.container.exists(portraitAccentCacheProvider),
      isFalse,
      reason: 'nothing is sampled while the switch is off',
    );
    await t.enterText(f.field.last, 'Still here');
    final themes = f.page.count('applyTheme');

    await enable(f.library, true);
    expect(hueAt(composer, t), closeTo(hue(Colors.teal), 12));
    expect(f.page.count('applyTheme'), greaterThan(themes));
    final on = schemeAt(composer, t);
    expect(on.surface, off.colorScheme.surface);
    expect(on.error, off.colorScheme.error);
    expect(schemeAt(find.byType(Navigator), t).primary, amber);

    await enable(f.library, false);
    expect(Theme.of(t.element(composer)), off);
    expect(
      t.widget<TextField>(f.field.last).controller!.text,
      'Still here',
      reason: 'the composer was kept',
    );
    expect(f.page.views, 1);
    expect(f.page.count('setMessages'), 1);
    await f.library.finish();
  });

  testWidgets('the page is sent the accent, and its own colors back', (
    t,
  ) async {
    final f = await LiveChatFixture.create(
      t,
      avatarPath: await portrait(t, 'teal', Colors.teal),
    );
    await f.open(prefs: _on);
    String theme() => f.page.sources.lastWhere((s) => s.contains('applyTheme'));
    String hex(Color c) =>
        (c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0');
    final accent = schemeAt(composer, t).primary;
    expect(accent, isNot(amber));
    expect(theme(), contains('#${hex(accent)}'));
    expect(theme(), isNot(contains('#f2b544')));

    await enable(f.library, false);
    expect(theme(), contains('#f2b544'));
    expect(theme(), isNot(contains('#${hex(accent)}')));
    expect(f.page.count('setMessages'), 1);
    await f.library.finish();
  });

  testWidgets('leaving the chat restores the app, and quick switches do not '
      'mix characters up', (t) async {
    final teal = await portrait(t, 'teal', Colors.teal);
    final pink = await portrait(t, 'pink', Colors.pink);
    final f = await LiveChatFixture.create(t, avatarPath: teal);
    await t.runAsync(() async {
      await f.library.character('c1', name: 'Oswin', avatarPath: pink);
      await f.library.character('c2', name: 'Plain');
      await f.library.character(
        'c3',
        name: 'Lost',
        avatarPath: '${art.path}/gone.png',
      );
      for (final id in ['c1', 'c2', 'c3']) {
        await f.library.session(id, 0, at: 1765555200000, name: id);
      }
    });
    await f.open(prefs: _on);
    final router = f.library.container.read(routerProvider);
    Finder chat(String id) =>
        find.byWidgetPredicate((w) => w is ChatScreen && w.charId == id);

    // Never a frame with the color of the one before.
    router.go('/chat/c1?session=0');
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if (chat('c1').evaluate().isEmpty) continue;
      expect(hueAt(chat('c1'), t), isNot(closeTo(hue(Colors.teal), 12)));
    }
    router.go('/chat/c0?session=0');
    await t.pump();
    router.go('/chat/c1?session=0');
    await f.library.settle();
    expect(hueAt(chat('c1'), t), closeTo(hue(Colors.pink), 12));

    for (final id in ['c2', 'c3']) {
      router.go('/chat/$id?session=0');
      await f.library.settle();
      expect(schemeAt(chat(id), t).primary, amber, reason: id);
    }

    router.go('/');
    await f.library.settle();
    expect(schemeAt(find.byType(ChatHistoryScreen), t).primary, amber);
    await f.library.finish();
  });

  testWidgets('a replaced portrait changes the accent', (t) async {
    final path = await portrait(t, 'a', Colors.teal);
    final f = await LiveChatFixture.create(t, avatarPath: path);
    await f.open(prefs: _on);
    expect(hueAt(composer, t), closeTo(hue(Colors.teal), 12));

    await portrait(t, 'a', Colors.pink);
    File(path).setLastModifiedSync(DateTime(2030));
    f.library.container.read(avatarVersionProvider.notifier).state++;
    await f.library.settle();
    await f.library.settle();
    expect(hueAt(composer, t), closeTo(hue(Colors.pink), 12));

    File(path).writeAsStringSync('broken');
    f.library.container.read(avatarVersionProvider.notifier).state++;
    await f.library.settle();
    await f.library.settle();
    expect(schemeAt(composer, t).primary, amber);
    expect(f.page.views, 1);
    expect(f.page.count('setMessages'), 1);
    await f.library.finish();
  });

  testWidgets('a profile opened over another character’s chat', (t) async {
    final f = await LiveChatFixture.create(
      t,
      avatarPath: await portrait(t, 'teal', Colors.teal),
    );
    await t.runAsync(() => f.library.character('plain', name: 'Plain'));
    await f.open(prefs: _on);
    final chat = t.element(find.byType(ChatScreen));
    showCharacterDetailSheet(chat, 'c0').ignore();
    await f.library.settle();
    expect(hueAt(profile, t), closeTo(hue(Colors.teal), 12));
    await f.library.back();
    showCharacterDetailSheet(chat, 'plain').ignore();
    await f.library.settle();
    expect(schemeAt(profile, t).primary, amber);
    await f.library.finish();
  });

  testWidgets('imported themes and colors set by hand stay', (t) async {
    final f = await LiveChatFixture.create(
      t,
      avatarPath: await portrait(t, 'teal', Colors.teal),
    );
    await f.open(prefs: _on);
    final theme = f.library.container.read(themeProvider.notifier);
    await t.runAsync(
      () => theme.updatePreset(
        f.library.container
            .read(themeProvider)
            .activePreset
            .copyWith(charQuoteColor: '#123456', userBubbleColor: '#654321'),
      ),
    );
    await f.library.settle();
    String sent() => f.page.sources.lastWhere((s) => s.contains('applyTheme'));
    expect(hueAt(composer, t), closeTo(hue(Colors.teal), 12));
    expect(sent(), contains('#123456'));
    expect(sent(), contains('101, 67, 33'));

    const imported = ThemePreset(
      id: 'imported',
      name: 'Imported',
      accentColor: '#7FB4FF',
    );
    await t.runAsync(() async {
      await theme.importPreset(imported);
      await theme.applyPreset(imported);
    });
    await f.library.settle();
    expect(schemeAt(composer, t).primary, const Color(0xFF7FB4FF));
    expect(f.page.views, 1);
    await f.library.finish();
  });

  testWidgets(
    'Windows: the tools follow the chat, the sidebar does not',
    (t) async {
      final f = await LiveChatFixture.create(
        t,
        avatarPath: await portrait(t, 'teal', Colors.teal),
      );
      await f.open(size: const Size(1440, 900), desktop: true, prefs: _on);
      expect(hueAt(composer, t), closeTo(hue(Colors.teal), 12));
      expect(
        hueAt(find.byType(MagicDrawerPanel), t),
        closeTo(hue(Colors.teal), 12),
      );
      expect(schemeAt(find.byType(SideNavItem).first, t).primary, amber);
      await f.library.finish();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  test('the switch survives a restart, and an old backup keeps it', () async {
    SharedPreferences.setMockInitialValues({});
    final first = ProviderContainer();
    expect(
      (await first.read(appSettingsProvider.future)).characterColors,
      false,
    );
    await first
        .read(appSettingsProvider.notifier)
        .save(const AppSettings(characterColors: true));
    first.dispose();

    final second = ProviderContainer();
    addTearDown(second.dispose);
    expect(
      (await second.read(appSettingsProvider.future)).characterColors,
      true,
    );

    final prefs = await SharedPreferences.getInstance();
    await AppSettingsPreferences.applyPartial(prefs, {'enterToSend': true});
    final restored = AppSettingsPreferences.read(prefs);
    expect(restored.characterColors, true);
    expect(restored.enterToSend, true);
  });
}

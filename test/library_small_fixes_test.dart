import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/character_repo.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/core/platform/desktop_window.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_editor_screen.dart';
import 'package:glaze_flutter/features/settings/api_settings_screen.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_preset_storage.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  Future<void> push(LibraryFixture app, Widget screen) async {
    unawaited(
      app.container
          .read(routerProvider)
          .routerDelegate
          .navigatorKey
          .currentState!
          .push(MaterialPageRoute<void>(builder: (_) => screen)),
    );
    await app.settle();
  }

  test('sorting by name ignores case', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repo = CharacterRepo(db);
    for (final name in ['Dan', 'alice', 'Bob', 'carol']) {
      await repo.put(Character(id: name, name: name, variantGroupId: name));
    }
    Future<List<String>> names(CharacterSortDir dir) async => [
      for (final c in await repo.getPage(
        limit: 10,
        offset: 0,
        sort: CharacterSortField.name,
        dir: dir,
      ))
        c.name,
    ];
    const sorted = ['alice', 'Bob', 'carol', 'Dan'];
    expect(await names(CharacterSortDir.asc), sorted);
    expect(await names(CharacterSortDir.desc), sorted.reversed);
  });

  test('a SillyTavern theme with hex colours keeps them', () async {
    SharedPreferences.setMockInitialValues({});
    final storage = ThemePresetStorage(await SharedPreferences.getInstance());
    final theme = await storage.importFromJson(
      jsonEncode({
        'name': 'Hex',
        'main_text_color': '#fdfdfd',
        'quote_text_color': '#fa6',
        'blur_tint_color': '#f0f0f080',
        'user_mes_blur_tint_color': '#1234',
        'border_color': '#a09d48',
      }),
    );
    expect(theme.userTextColor, '#FDFDFD');
    expect(theme.accentColor, '#FFAA66');
    expect(theme.uiColor, '#F0F0F0');
    expect(theme.elementOpacity, closeTo(0.5, 0.01));
    expect(theme.themeMode, 'light');
    expect(theme.userBubbleColor, '#44112233');
    expect(theme.borderColor, '#A09D48');
  });

  testWidgets('a theme change survives putting the app away at once', (
    tester,
  ) async {
    final app = LibraryFixture.create(tester);
    await app.open();
    final themes = app.container.read(themeProvider.notifier);
    await tester.runAsync(
      () => themes.importPreset(const ThemePreset(id: 'mine', name: 'Mine')),
    );

    Future<bool> stored(String name) async {
      final prefs = await SharedPreferences.getInstance();
      return '${prefs.get('theme_presets')}'.contains(name);
    }

    // Real time for the write, while the test's own clock, and with it the
    // usual delay before a write, stands still.
    Future<void> written() => tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );

    unawaited(
      themes.updatePreset(const ThemePreset(id: 'mine', name: 'Put away')),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await written();
    expect(await stored('Put away'), isTrue);

    // A desktop window goes without any lifecycle state.
    unawaited(
      themes.updatePreset(const ThemePreset(id: 'mine', name: 'Closed')),
    );
    unawaited(prepareDesktopClose());
    await written();
    expect(await stored('Closed'), isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await app.finish();
    expect(saveBeforeDesktopClose, isNull);
  });

  test('a save that fails still lets the window close', () async {
    addTearDown(() => saveBeforeDesktopClose = null);
    saveBeforeDesktopClose = () async => throw StateError('no disk');
    var native = false;
    await prepareDesktopClose(native: () async => native = true);
    expect(native, isTrue);
  });

  testWidgets('the connection list shows letters and loads nothing', (
    tester,
  ) async {
    final app = LibraryFixture.create(tester);
    final repo = app.container.read(apiConfigRepoProvider);
    for (final (id, endpoint) in [
      ('one', 'https://openrouter.ai/api/v1'),
      ('two', 'https://api.deepseek.com'),
      ('three', 'http://192.168.0.7:8080/v1'),
    ]) {
      await repo.put(ApiConfig(id: id, name: 'Name $id', endpoint: endpoint));
    }
    await app.open(prefs: const {'gz_api_active_id': 'three'});
    await push(app, const ApiSettingsScreen());
    await app.tap(find.textContaining('Name ').first);

    expect(find.text('Name two'), findsWidgets);
    expect(find.text('D'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w is Image && w.image is NetworkImage),
      findsNothing,
    );
    await app.finish();
  });

  testWidgets('a long lorebook builds only the rows in view', (tester) async {
    final app = LibraryFixture.create(tester);
    await app.container
        .read(lorebookRepoProvider)
        .put(
          Lorebook(
            id: 'book',
            name: 'Book',
            entries: [
              for (var i = 0; i < 400; i++)
                LorebookEntry(id: '$i', comment: 'Entry $i', keys: ['k$i']),
            ],
          ),
        );
    await app.open();
    await push(app, const LorebookEditorScreen(lorebookId: 'book'));
    final rows = find.textContaining(RegExp(r'^Entry \d+$'));
    expect(rows, findsWidgets);
    expect(rows.evaluate().length, lessThan(60));

    await tester.scrollUntilVisible(
      find.text('Entry 60'),
      600,
      scrollable: find
          .ancestor(of: rows.first, matching: find.byType(Scrollable))
          .first,
    );
    await app.tap(find.text('Entry 60'));
    expect(find.text('k60'), findsOneWidget);
    await app.finish();
  });
}

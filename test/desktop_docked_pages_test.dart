import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_editor_screen.dart';
import 'package:glaze_flutter/features/menu/about_screen.dart';
import 'package:glaze_flutter/features/menu/search/menu_search_index.dart';
import 'package:glaze_flutter/features/menu/settings_list_pane.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_list_screen.dart';
import 'package:glaze_flutter/features/personas/persona_list_screen.dart';
import 'package:glaze_flutter/features/presets/preset_editor_screen.dart';
import 'package:glaze_flutter/features/settings/api_settings_screen.dart';
import 'package:glaze_flutter/features/settings/app_settings_screen.dart';
import 'package:glaze_flutter/features/settings/theme_library.dart';
import 'package:glaze_flutter/features/settings/theme_preset_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/docked_pages_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_room.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/docked_pages.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/docked_place.dart';

import 'package:glaze_flutter/shared/shell/desktop/workspace/workspace_header.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);
const _size = Size(1440, 900);

void main() {
  setUpAll(initLocalizationOnce);

  Finder inList(String text) => find.descendant(
    of: find.byType(SettingsListPane),
    matching: find.text(text),
  );
  final arrow = find.descendant(
    of: find.byType(DockedPages),
    matching: find.byIcon(Icons.arrow_back_rounded),
  );
  String path(LibraryFixture app) => app.container
      .read(routerProvider)
      .routerDelegate
      .currentConfiguration
      .uri
      .path;

  group('the room a docked page gets', () {
    test('a list keeps its column beside it', () {
      for (final (width, list) in [
        (640.0, 272),
        (1212.0, 300),
        (2280.0, 360),
      ]) {
        final layout = DockLayout.of(kSettingsPlace, width);
        expect(layout.mode, DockMode.list);
        expect(layout.listWidth, list);
      }
    });
    test('a chat keeps its place while there is a margin to use', () {
      ChatRoom room(double width, {bool shown = true, bool editor = false}) =>
          ChatRoom.of(width, columnWidth: 680, shown: shown, editor: editor);
      for (final width in [1440.0, 1640.0, 2280.0]) {
        expect(room(width).pageWidth, width);
        expect(room(width).paneLeft, (width + 680) / 2);
        expect(
          room(width, editor: true).paneLeft +
              room(width, editor: true).paneWidth,
          lessThanOrEqualTo(width),
        );
      }
      // Without one the page makes room, and never drops below a phone's.
      for (final width in [860.0, 1212.0]) {
        expect(room(width).pageWidth, width - kChatToolsWidth);
        expect(room(width, editor: true).pageWidth, greaterThanOrEqualTo(480));
        expect(room(width, shown: false).pageWidth, width);
      }
      expect(room(700).over, isTrue);
      expect(room(700).pageWidth, 700);
    });
    test('an empty preset list has the page to itself', () {
      expect(
        DockLayout.of(kPresetsPlace, 1212, hasPresets: false).mode,
        DockMode.cover,
      );
    });
  });

  testWidgets('Settings shows one page beside its list and keeps it', (
    t,
  ) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true, location: '/settings');
    expect(find.byType(AppSettingsScreen), findsOneWidget);
    expect(arrow, findsNothing);
    final list = t.getRect(find.byType(SettingsListPane));
    final page = t.getRect(find.byType(AppSettingsScreen));
    expect(list.width, 300);
    expect(page.left - list.right, lessThan(40));

    await app.tap(inList('Appearance'));
    expect(find.byType(ThemePresetScreen), findsOneWidget);
    expect(find.byType(AppSettingsScreen, skipOffstage: false), findsNothing);

    app.container.read(routerProvider).go('/characters');
    await app.settle();
    expect(find.byType(ThemePresetScreen), findsNothing);
    app.container.read(routerProvider).go('/settings');
    await app.settle();
    expect(find.byType(ThemePresetScreen), findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets('a page opened from a page steps back to it', (t) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true, location: '/settings');
    await app.tap(inList('Appearance'));
    unawaited(openThemeLibrary(t.element(find.byType(ThemePresetScreen))));
    await app.settle();
    expect(find.byType(ThemeLibrary), findsOneWidget);
    await app.tap(arrow);
    expect(find.byType(ThemeLibrary), findsNothing);
    expect(find.byType(ThemePresetScreen), findsOneWidget);
    expect(arrow, findsNothing);
    // There is nothing to close to: the list always has a page beside it.
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.byType(ThemePresetScreen), findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets('a setting found by search opens in Settings', (t) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true);
    final entry = buildSettingsSearchIndex().firstWhere(
      (e) => e.title == 'Appearance',
    );
    entry.open(t.element(find.byType(DockedPages)));
    await app.settle();
    expect(path(app), '/settings');
    expect(find.byType(ThemePresetScreen), findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets(
    'a preset opens beside the list and survives editing a part',
    (t) async {
      final app = await workspaceApp(
        t,
        characters: 1,
        presets: ['Quiet prose', 'Vivid prose'],
      );
      await app.open(size: _size, desktop: true, location: '/setup');
      await app.tap(find.text('Vivid prose').first);
      final editor = find.byType(PresetEditorBody);
      expect(editor, findsOneWidget);
      expect(find.text('Quiet prose'), findsOneWidget);
      final state = t.state(editor);

      await app.tap(find.text('Writing style'));
      expect(arrow, findsOneWidget);
      expect(find.byType(PresetBlockEditorWindow), findsOneWidget);
      await app.tap(arrow);
      expect(find.byType(PresetBlockEditorWindow), findsNothing);
      expect(t.state(editor), same(state));

      // The connection form has no list, so nothing stands beside it.
      app.container.read(routerProvider).go('/setup?section=api');
      await app.settle();
      expect(find.byType(ApiSettingsScreen), findsOneWidget);
      expect(editor, findsNothing);
      await app.finish();
    },
    variant: _windows,
  );

  testWidgets('an editor opened from a chat stands beside the messages', (
    t,
  ) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true, location: '/chat/c0?session=0');
    await app.settle();
    await app.settle();
    final chat = find.byType(ChatInputBar);
    unawaited(openLorebookEditor(t.element(chat), 'missing'));
    await app.settle();
    final editor = find.byType(LorebookEditorScreen);
    expect(t.getRect(editor).left, greaterThanOrEqualTo(t.getRect(chat).right));
    expect(t.getRect(chat).width, greaterThanOrEqualTo(440));

    t.view.physicalSize = const Size(900, 700);
    await app.settle();
    expect(t.getRect(editor).width, greaterThan(700));
    expect(t.takeException(), isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(editor, findsNothing);
    expect(app.container.read(dockedPagesProvider), isEmpty);
    await app.finish();
  }, variant: _windows);

  testWidgets('a screen that edits in place offers the way back', (t) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true, location: '/settings');
    await app.tap(inList('Personas'));
    expect(arrow, findsNothing);
    final page = find.byType(PersonaListScreen);
    await app.tap(find.text('New Persona'));
    // Its menu has the same name for it.
    await app.tap(find.text('New Persona').last);
    expect(arrow, findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(arrow, findsNothing);
    expect(page, findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets('a chat tool takes the place of the list and gives it back', (
    t,
  ) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 2);
    await app.open(
      size: const Size(1920, 1080),
      desktop: true,
      location: '/chat/c0?session=0',
    );
    await app.settle();
    await app.settle();
    final chat = find.byType(ChatInputBar);
    final before = t.getRect(chat);
    final tools = find.byType(ChatToolsPane);
    expect(t.getRect(tools).left, greaterThanOrEqualTo(before.right - 16));

    Finder tool(String label) =>
        find.descendant(of: tools, matching: find.text(label));
    await app.tap(tool('Lorebooks'));
    expect(find.byType(LorebookListScreen), findsOneWidget);
    expect(tools, findsNothing);
    expect(t.getRect(chat), before);
    await app.tap(arrow);
    expect(find.byType(LorebookListScreen), findsNothing);
    expect(tools, findsOneWidget);

    // A tool is about its own chat.
    await app.tap(tool('Memory'));
    app.container.read(routerProvider).go('/chat/c1?session=0');
    await app.settle();
    await app.settle();
    expect(app.container.read(dockedPagesProvider), isEmpty);

    await app.tap(find.byType(ChatToolsButton));
    expect(tools, findsNothing);
    expect(t.takeException(), isNull);
    await app.finish();
  }, variant: _windows);

  testWidgets('a small window opens the tools over the chat', (t) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 1);
    await app.open(
      size: const Size(900, 700),
      desktop: true,
      location: '/chat/c0?session=0',
    );
    await app.settle();
    await app.settle();
    final tools = find.byType(ChatToolsPane);
    final before = t.getRect(find.byType(ChatInputBar));
    expect(tools, findsNothing);
    await app.tap(find.byType(ChatToolsButton));
    expect(tools, findsOneWidget);
    expect(t.getRect(find.byType(ChatInputBar)), before);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(tools, findsNothing);
    await app.finish();
  }, variant: _windows);

  testWidgets('every Settings page opens and none keeps a window', (t) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: const Size(1440, 1200), desktop: true);
    await app.tap(find.text('Settings').first);
    for (final label in [
      'Personas',
      'Lorebooks',
      'Text rules (regex)',
      'Plugins',
      'Pictures',
      'Backups',
      'Browse sources',
      'Statistics',
      'Cloud Sync',
      'Glossary',
      'About Gokko',
    ]) {
      await t.ensureVisible(inList(label));
      await app.tap(inList(label));
      expect(t.takeException(), isNull, reason: label);
      expect(path(app), '/settings', reason: label);
      expect(app.container.read(dockedPagesProvider), hasLength(1));
      expect(arrow, findsNothing, reason: label);
    }
    expect(find.byType(AboutScreen), findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets('editing a theme leaves the library for Appearance', (t) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true, location: '/settings');
    await app.tap(inList('Appearance'));
    await t.runAsync(
      () => app.container
          .read(themeProvider.notifier)
          .createPreset('Dusk', accent: '#F2B544'),
    );
    app.container
        .read(dockedPagesProvider.notifier)
        .push(
          app.container.read(dockedPagesProvider).single.id,
          'theme-library',
        );
    await app.settle();
    await app.tap(
      find
          .descendant(
            of: find.byType(ThemeLibrary),
            matching: find.byIcon(Icons.more_vert_rounded),
          )
          .last,
    );
    await app.tap(find.text('Edit Theme'));
    expect(find.byType(ThemeLibrary), findsNothing);
    expect(find.byType(ThemePresetScreen), findsOneWidget);
    expect(app.container.read(dockedPagesProvider).single.stack, [
      'theme-settings',
    ]);
    await app.finish();
  }, variant: _windows);

  testWidgets(
    'the header gains Add when a window grows past the phone layout',
    (t) async {
      final app = await workspaceApp(t, characters: 2);
      await app.open(size: const Size(700, 800), desktop: true);
      final add = find.descendant(
        of: find.byType(WorkspaceHeader),
        matching: find.text('Add'),
      );
      expect(find.byType(WorkspaceHeader), findsNothing);
      t.view.physicalSize = _size;
      await app.settle();
      expect(find.byType(WorkspaceHeader), findsOneWidget);
      expect(add, findsOneWidget);
      await app.finish();
    },
    variant: _windows,
  );
}

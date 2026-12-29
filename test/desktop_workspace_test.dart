import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_provider.dart';
import 'package:glaze_flutter/features/menu/menu_screen.dart';
import 'package:glaze_flutter/features/settings/app_settings_screen.dart';
import 'package:glaze_flutter/features/settings/setup_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chats_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chats_strip.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav_item.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav_state.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/workspace_header.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

ChatSessionInfo _chat(String group, int index, {String? character}) =>
    ChatSessionInfo(
      sessionId: '${character ?? group}_$index',
      characterId: character ?? group,
      characterName: group,
      variantGroupId: group,
      lastMessage: '',
      lastMessageTime: 0,
      messageCount: 1,
      sessionIndex: index,
    );

void main() {
  setUpAll(initLocalizationOnce);

  Finder inNav(String text) => find.descendant(
    of: find.byType(DesktopSideNav),
    matching: find.text(text),
  );
  Finder inHeader(Finder finder) =>
      find.descendant(of: find.byType(WorkspaceHeader), matching: finder);
  double navWidth(WidgetTester t) =>
      t.getSize(find.byType(DesktopSideNav)).width;
  String path(LibraryFixture app) => app.container
      .read(routerProvider)
      .routerDelegate
      .currentConfiguration
      .uri
      .path;

  group('the folded chat list', () {
    final sessions = [_chat('a', 2), _chat('a', 1), _chat('b', 0)];
    List<String> ids({required bool grouped, String? active}) => [
      for (final s in stripChats(sessions, grouped: grouped, activeId: active))
        s.sessionId,
    ];

    test('show each character once, as its newest chat', () {
      expect(ids(grouped: true), ['a_2', 'b_0']);
    });
    test('show the open chat in its character’s place', () {
      expect(ids(grouped: true, active: 'a_1'), ['a_1', 'b_0']);
    });
    test('show every chat when chats are not grouped', () {
      expect(ids(grouped: false), ['a_2', 'a_1', 'b_0']);
    });
  });

  testWidgets('the sidebar reaches every page and each has one header', (
    t,
  ) async {
    FakeChatPage.install();
    final app = await workspaceApp(t);
    await app.open(size: const Size(1440, 900), desktop: true);
    expect(find.byType(CharacterListScreen), findsOneWidget);
    expect(inHeader(find.text('Characters')), findsOneWidget);
    expect(inHeader(find.byIcon(Icons.arrow_back_rounded)), findsNothing);
    // The sidebar runs from the top edge to the bottom one.
    expect(
      t.getRect(find.byType(DesktopSideNav)),
      const Rect.fromLTWH(0, 0, 228, 900),
    );

    for (final (label, screen) in [
      ('Setup', SetupScreen),
      ('Settings', MenuScreen),
      ('Chats', ChatScreen),
    ]) {
      await app.tap(inNav(label));
      // Left half loaded, the chat page keeps the test from ending.
      if (screen == ChatScreen) await app.settle();
      if (screen == ChatScreen) await app.settle();
      expect(find.byType(screen), findsOneWidget, reason: label);
      expect(find.byType(WorkspaceHeader), findsOneWidget);
      expect(
        t
            .widgetList<SideNavItem>(
              find.descendant(
                of: find.byType(DesktopSideNav),
                matching: find.byType(SideNavItem),
              ),
            )
            .where((item) => item.selected)
            .map((item) => item.label),
        [label],
      );
    }
    await app.finish();
  }, variant: _windows);

  testWidgets('a page inside Settings goes back with the one arrow', (t) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(
      size: const Size(1440, 900),
      desktop: true,
      location: '/settings/app',
    );
    expect(find.byType(AppSettingsScreen), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
    await app.tap(find.byIcon(Icons.arrow_back_rounded));
    expect(path(app), '/settings');
    expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
    await app.finish();
  }, variant: _windows);

  Finder inList(String text) =>
      find.descendant(of: find.byType(ChatsPane), matching: find.text(text));
  Future<void> openChat(LibraryFixture app, Finder row) async {
    await app.tap(row);
    // Left half loaded, the chat page keeps the test from ending.
    await app.settle();
    await app.settle();
  }

  testWidgets('chats are a list, with the open one beside it', (t) async {
    FakeChatPage.install();
    final app = await workspaceApp(t);
    await app.open(size: const Size(1440, 900), desktop: true, location: '/');
    expect(find.text('Pick a chat'), findsOneWidget);
    expect(inNav('Oswin Thatch'), findsNothing);
    final list = t.getRect(find.byType(ChatsPane));
    expect(list, const Rect.fromLTWH(228, 0, 300, 900));

    await openChat(app, inList('Oswin Thatch'));
    expect(path(app), '/chat/c1');
    expect(t.getRect(find.byType(ChatsPane)), list);
    // The messages start at the list and the tools end the window.
    expect(t.getRect(find.byType(ChatScreen)).left, list.right);
    expect(t.getRect(find.byType(ChatToolsPane)).right, 1440);
    expect(inHeader(find.byIcon(Icons.arrow_back_rounded)), findsNothing);
    expect(
      t.getSemantics(
        find
            .ancestor(
              of: inList('Oswin Thatch'),
              matching: find.byType(InkWell),
            )
            .first,
      ),
      isSemantics(isSelected: true, isButton: true),
    );

    // Chats comes back to the chat that was open.
    await app.tap(inNav('Characters'));
    expect(path(app), '/characters');
    await openChat(app, inNav('Chats'));
    expect(path(app), '/chat/c1');
    await app.finish();
  }, variant: _windows);

  testWidgets('a character with several chats unfolds, then opens one', (
    t,
  ) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 3);
    await t.runAsync(
      () => app.session('c0', 1, at: 1, name: 'The other one', message: 'Hi.'),
    );
    await app.open(size: const Size(1440, 900), desktop: true, location: '/');
    expect(inList('The other one'), findsNothing);
    await app.tap(inList('Mirelle of the Glass Harbour'));
    expect(path(app), '/');
    await openChat(app, inList('The other one'));
    expect(path(app), '/chat/c0');
    await app.finish();
  }, variant: _windows);

  testWidgets('a small window folds the list beside the tools', (t) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 3);
    await app.open(
      size: const Size(1200, 800),
      desktop: true,
      location: '/chat/c0?session=0',
    );
    await app.settle();
    if (find.byType(ChatToolsPane).evaluate().isEmpty) {
      await app.tap(find.byType(ChatToolsButton));
    }
    expect(find.byType(ChatsStrip), findsOneWidget);
    await app.tap(find.byTooltip('Show the chat list'));
    await app.settle();
    expect(find.byType(ChatsStrip), findsNothing);
    expect(find.byType(ChatToolsPane), findsNothing);
    expect(inList('Oswin Thatch'), findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets('the sidebar folds, and a wide window remembers it', (t) async {
    final app = await workspaceApp(t, characters: 3);
    await app.open(size: const Size(1440, 900), desktop: true);
    expect(navWidth(t), 228);
    await app.tap(find.byTooltip('Collapse sidebar'));
    expect(navWidth(t), kSideNavRailWidth);
    expect(inNav('Characters'), findsOneWidget);

    // Folded or not in a small window is its own choice.
    t.view.physicalSize = const Size(1000, 700);
    await app.settle();
    expect(navWidth(t), kSideNavRailWidth);
    await app.tap(find.byTooltip('Expand sidebar'));
    expect(navWidth(t), 228);
    t.view.physicalSize = const Size(2560, 1440);
    await app.settle();
    expect(navWidth(t), kSideNavRailWidth);
    await app.tap(find.byTooltip('Expand sidebar'));
    expect(navWidth(t), 336);
    await app.finish();
  }, variant: _windows);

  testWidgets('short windows and large text do not overflow', (t) async {
    final app = await workspaceApp(t, characters: 4);
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await app.open(size: const Size(1200, 620), desktop: true);
    expect(t.takeException(), isNull);
    t.view.physicalSize = const Size(780, 600);
    await app.settle();
    expect(t.takeException(), isNull);
    expect(inNav('Settings').hitTestable(), findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets('Ctrl+K still opens the search', (t) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: const Size(1440, 900), desktop: true);
    final fields = find.byType(TextField).evaluate().length;
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyK);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await app.settle();
    expect(find.byType(TextField).evaluate().length, greaterThan(fields));
    await app.finish();
  }, variant: _windows);
}

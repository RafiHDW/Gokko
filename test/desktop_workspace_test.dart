import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_provider.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_screen.dart';
import 'package:glaze_flutter/features/menu/menu_screen.dart';
import 'package:glaze_flutter/features/settings/app_settings_screen.dart';
import 'package:glaze_flutter/features/settings/setup_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_left_sidebar.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_navigation_bar.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_right_sidebar.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/new_layout_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav_item.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav_recents.dart';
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

  group('recent chats', () {
    final sessions = [_chat('a', 2), _chat('a', 1), _chat('b', 0)];
    List<String> ids({required bool grouped, String? active}) => [
      for (final s in recentSideNavChats(
        sessions,
        grouped: grouped,
        activeId: active,
      ))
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

  testWidgets('the switch is off unless a build asks for it', (t) async {
    final app = LibraryFixture.create(t);
    expect(app.container.read(newDesktopLayoutProvider), isFalse);
    await app.open(size: const Size(1440, 900), desktop: true);
    expect(find.byType(DesktopNavigationBar), findsOneWidget);
    expect(find.byType(DesktopSideNav), findsNothing);
    await app.finish();
  }, variant: _windows);

  testWidgets('the sidebar reaches every page and each has one header', (
    t,
  ) async {
    final app = await workspaceApp(t);
    await app.open(size: const Size(1440, 900), desktop: true);
    expect(find.byType(DesktopNavigationBar), findsNothing);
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
      ('Chats', ChatHistoryScreen),
      ('Settings', MenuScreen),
    ]) {
      await app.tap(inNav(label));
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

  testWidgets('a recent chat opens and is marked, with no second list', (
    t,
  ) async {
    FakeChatPage.install();
    final app = await workspaceApp(t);
    await app.open(size: const Size(1440, 900), desktop: true);
    await app.tap(inNav('Oswin Thatch'));
    // Left half loaded, the chat page keeps the test from ending.
    await app.settle();
    await app.settle();
    expect(path(app), '/chat/c1');
    expect(find.byType(ChatScreen), findsOneWidget);
    expect(find.byType(DesktopRecentChats), findsNothing);
    expect(find.byType(DesktopRightSidebar), findsOneWidget);
    expect(
      inHeader(find.textContaining('Oswin Thatch', findRichText: true)),
      findsOneWidget,
    );
    expect(
      t.getSemantics(
        find
            .ancestor(of: inNav('Oswin Thatch'), matching: find.byType(InkWell))
            .first,
      ),
      isSemantics(isSelected: true, isButton: true),
    );
    await app.finish();
  }, variant: _windows);

  testWidgets('the sidebar folds, and a wide window remembers it', (t) async {
    final app = await workspaceApp(t, characters: 3);
    await app.open(size: const Size(1440, 900), desktop: true);
    expect(navWidth(t), 228);
    await app.tap(find.byTooltip('Collapse sidebar'));
    expect(navWidth(t), kSideNavRailWidth);
    expect(inNav('Recent chats'), findsNothing);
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
    expect(navWidth(t), 280);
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

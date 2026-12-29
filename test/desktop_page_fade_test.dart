import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/character_list/character_list_screen.dart';
import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/menu/menu_screen.dart';
import 'package:glaze_flutter/features/settings/app_settings_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chats_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

/// How much of [finder]'s widget is seen: every fade above it, multiplied.
double _seen(Finder finder) {
  final found = finder.evaluate();
  if (found.isEmpty) return 0;
  var seen = 1.0;
  found.first.visitAncestorElements((element) {
    seen *= switch (element.widget) {
      FadeTransition(:final opacity) => opacity.value,
      Opacity(:final opacity) => opacity,
      Offstage(:final offstage) => offstage ? 0 : 1,
      _ => 1,
    };
    return true;
  });
  return seen;
}

void main() {
  setUpAll(initLocalizationOnce);

  final chat = find.byType(ChatScreen, skipOffstage: false);
  final page = find.text(
    'messages are drawn by the web page',
    skipOffstage: false,
  );
  Finder inNav(String text) => find.descendant(
    of: find.byType(DesktopSideNav),
    matching: find.text(text),
  );

  Future<LibraryFixture> openChat(WidgetTester t) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 3);
    await app.open(
      size: const Size(1920, 1080),
      desktop: true,
      location: '/chat/c0?session=0',
    );
    await app.settle();
    return app;
  }

  /// Runs the change in frames of 10 ms and hands each to [check].
  Future<void> frames(WidgetTester t, void Function(int ms) check) async {
    for (var ms = 0; ms <= 400; ms += 10) {
      await t.pump(ms == 0 ? Duration.zero : const Duration(milliseconds: 10));
      check(ms);
    }
  }

  for (final (tab, next) in [
    ('Settings', find.byType(MenuScreen, skipOffstage: false)),
    ('Characters', find.byType(CharacterListScreen, skipOffstage: false)),
  ]) {
    testWidgets('leaving a chat for $tab fades it out where it stood', (
      t,
    ) async {
      final app = await openChat(t);
      final place = t.getRect(chat);
      final messages = t.getRect(page);
      final tools = find.byType(ChatToolsPane, skipOffstage: false);
      final toolsPlace = t.getRect(tools);
      final chats = find.byType(ChatsPane, skipOffstage: false);
      final docked = find.byType(AppSettingsScreen, skipOffstage: false);

      await t.tap(inNav(tab));
      var chatSeen = 0;
      await frames(t, (ms) {
        if (chat.evaluate().isNotEmpty) {
          // Out of sight too: the web page would have to draw itself again.
          expect(t.getSize(chat), place.size, reason: '$ms ms');
        }
        if (_seen(chat) > 0) {
          chatSeen++;
          expect(t.getRect(chat), place, reason: '$ms ms');
          expect(t.getRect(page), messages, reason: '$ms ms');
          expect(_seen(next), 0, reason: '$ms ms');
          expect(_seen(docked), 0, reason: '$ms ms');
        }
        if (_seen(tools) > 0) {
          expect(t.getRect(tools), toolsPlace, reason: '$ms ms');
          expect(_seen(next), 0, reason: '$ms ms');
        }
        if (_seen(next) > 0) expect(_seen(chats), 0, reason: '$ms ms');
      });
      expect(chatSeen, greaterThan(3));
      expect(_seen(next), 1);
      await app.settle();
      await app.finish();
    }, variant: _windows);
  }

  testWidgets('a chat fades in at its own size', (t) async {
    final app = await openChat(t);
    final place = t.getRect(chat);
    await app.tap(inNav('Settings'));
    expect(chat, findsNothing);
    final settings = find.byType(MenuScreen, skipOffstage: false);
    final settingsPlace = t.getRect(settings);

    app.container.read(routerProvider).go('/chat/c0?session=0');
    await frames(t, (ms) {
      if (chat.evaluate().isNotEmpty) {
        expect(t.getSize(chat), place.size, reason: '$ms ms');
      }
      if (_seen(chat) > 0) {
        expect(t.getRect(chat), place, reason: '$ms ms');
        expect(_seen(settings), 0, reason: '$ms ms');
      }
      if (_seen(settings) > 0) {
        expect(t.getRect(settings), settingsPlace, reason: '$ms ms');
      }
    });
    expect(_seen(chat), 1);
    await app.settle();
    await app.finish();
  }, variant: _windows);

  testWidgets('the chat list stays put between two chats', (t) async {
    final app = await openChat(t);
    final chats = find.byType(ChatsPane, skipOffstage: false);
    app.container.read(routerProvider).go('/chat/c1?session=0');
    await frames(t, (ms) {
      expect(_seen(chats), 1, reason: '$ms ms');
      expect(_seen(chat), 1, reason: '$ms ms');
    });
    app.container.read(routerProvider).go('/');
    await frames(t, (ms) => expect(_seen(chats), 1, reason: '$ms ms'));
    expect(chat, findsNothing);
    await app.settle();
    await app.finish();
  }, variant: _windows);

  testWidgets('changing one\'s mind halfway leaves the chat whole', (t) async {
    final app = await openChat(t);
    final place = t.getRect(chat);
    final router = app.container.read(routerProvider);
    router.go('/settings');
    await t.pump();
    await t.pump(const Duration(milliseconds: 30));
    router.go('/chat/c0?session=0');
    await app.settle();
    expect(_seen(chat), 1);
    expect(t.getRect(chat), place);
    expect(_seen(find.byType(ChatsPane)), 1);
    expect(t.takeException(), isNull);
    await app.finish();
  }, variant: _windows);

  testWidgets('with animations off pages change at once', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final app = await openChat(t);
    app.container.read(routerProvider).go('/settings');
    await t.pump();
    await t.pump();
    expect(_seen(find.byType(MenuScreen, skipOffstage: false)), 1);
    await app.settle();
    await app.finish();
  }, variant: _windows);
}

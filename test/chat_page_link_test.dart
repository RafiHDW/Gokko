import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_bridge_registry.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_webview_scroll_relay.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';

// One chat page serves chat after chat on the desktop layout. Everything that
// reaches into it has to follow it there: the wheel died in a chat the reader
// came back to, until the app was restarted.

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  setUpAll(initLocalizationOnce);

  Future<(LibraryFixture, FakeChatPage)> openApp(WidgetTester t) async {
    final page = FakeChatPage.install();
    final app = await workspaceApp(t, characters: 3);
    await app.open(
      size: const Size(1440, 900),
      desktop: true,
      location: '/chat/c0?session=0',
    );
    await app.settle();
    await app.settle();
    return (app, page);
  }

  Future<void> goTo(LibraryFixture app, String id) async {
    app.container.read(routerProvider).go('/chat/$id?session=0');
    await app.settle();
    await app.settle();
  }

  /// How many scrolls one notch over the chat makes in the page.
  Future<int> wheel(WidgetTester t, FakeChatPage page) async {
    final before = page.count('wheelScroll');
    await t.sendEventToBinding(
      PointerScrollEvent(
        position: t.getCenter(find.byType(ChatWebViewScrollRelay)),
        scrollDelta: const Offset(0, -100),
      ),
    );
    await t.pump();
    return page.count('wheelScroll') - before;
  }

  /// The chats a page is on record for.
  List<String> published(LibraryFixture app) => [
    for (final id in const ['c0', 'c1', 'c2'])
      if (app.container.read(chatBridgeRegistryProvider(id)) != null) id,
  ];

  testWidgets('the wheel and the page follow the reader back to a chat', (
    t,
  ) async {
    final (app, page) = await openApp(t);
    expect(await wheel(t, page), 1);
    expect(published(app), ['c0']);

    for (final id in const ['c1', 'c0', 'c1', 'c2', 'c0']) {
      await goTo(app, id);
      expect(await wheel(t, page), 1, reason: 'the wheel over $id');
      expect(published(app), [id]);
    }
    // The case at hand: a chat opened before takes over the page that is up.
    final views = page.views;
    await goTo(app, 'c1');
    expect(page.views, views);
    await app.finish();
  }, variant: _windows);

  testWidgets(
    'a chat left and opened again during the fade keeps its page',
    (t) async {
      final (app, page) = await openApp(t);
      final router = app.container.read(routerProvider);
      for (final ms in const [0, 20, 60, 120, 300]) {
        router.go('/characters');
        await t.pump();
        await t.pump(Duration(milliseconds: ms));
        await goTo(app, 'c0');
        expect(await wheel(t, page), 1, reason: 'back after $ms ms');
        expect(published(app), ['c0'], reason: 'back after $ms ms');
      }
      await app.finish();
    },
    variant: _windows,
  );

  testWidgets('no page is on record once the chat is left', (t) async {
    final (app, _) = await openApp(t);
    app.container.read(routerProvider).go('/characters');
    await app.settle();
    await app.settle();
    expect(published(app), isEmpty);
    await app.finish();
  }, variant: _windows);

  testWidgets('a message setting reaches the page of a chat opened again', (
    t,
  ) async {
    final (app, page) = await openApp(t);
    await goTo(app, 'c1');
    await goTo(app, 'c0');
    final before = page.count('setAllowMessageScripts');
    final settings = app.container.read(appSettingsProvider.notifier);
    await t.runAsync(
      () => settings.change((s) => s.copyWith(allowMessageScripts: true)),
    );
    await app.settle();
    expect(page.count('setAllowMessageScripts'), before + 1);
    expect(page.sources.last, contains('setAllowMessageScripts(true)'));
    await app.finish();
  }, variant: _windows);
}

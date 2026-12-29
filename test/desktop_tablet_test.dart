import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/character_list/character_detail_launcher.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_editor_screen.dart';
import 'package:glaze_flutter/features/lorebooks/lorebook_list_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_search.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav.dart';
import 'package:glaze_flutter/shared/widgets/glass_nav_bar.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/golden_fonts.dart';
import 'helpers/pump_glaze_app.dart';

final _android = TargetPlatformVariant.only(TargetPlatform.android);
const _sideways = Size(1280, 800);
const _upright = Size(800, 1280);

/// The status bar and the gesture bar of an Android tablet.
const _bars = FakeViewPadding(top: 24, bottom: 20);
const _keyboard = FakeViewPadding(bottom: 340);

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (runGoldens) await loadGoldenFonts();
  });

  String path(LibraryFixture app) => app.container
      .read(routerProvider)
      .routerDelegate
      .currentConfiguration
      .uri
      .path;

  Future<LibraryFixture> open(WidgetTester t, String location) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 6);
    t.view
      ..padding = _bars
      ..viewPadding = _bars;
    addTearDown(t.view.reset);
    await app.open(size: _sideways, desktop: true, location: location);
    await app.settle();
    await app.settle();
    return app;
  }

  Future<void> shoot(LibraryFixture app, String name) async {
    if (!runGoldens) return;
    await app.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/tablet_$name.png'),
    );
  }

  Future<void> back(WidgetTester t, LibraryFixture app) async {
    await t.binding.handlePopRoute();
    await app.settle();
  }

  test('only a tablet held sideways gets the sidebar', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    bool wide(Size size) => isDesktopViewportSize(size, androidTablets: true);
    expect(wide(_sideways), isTrue);
    expect(wide(const Size(960, 600)), isTrue);
    expect(wide(_upright), isFalse);
    expect(wide(const Size(915, 412)), isFalse);
    expect(wide(const Size(412, 915)), isFalse);
    // The old layout leaves Android alone.
    expect(isDesktopViewportSize(_sideways, androidTablets: false), isFalse);
  });

  testWidgets('turning the tablet swaps the layout and keeps the chat', (
    t,
  ) async {
    final app = await open(t, '/chat/c0?session=0');
    expect(find.byType(DesktopSideNav), findsOneWidget);
    expect(find.byType(GlassNavBar), findsNothing);
    await shoot(app, 'chat');

    t.view.physicalSize = _upright;
    await app.settle();
    expect(find.byType(DesktopSideNav), findsNothing);
    expect(path(app), '/chat/c0');
    t.view.physicalSize = _sideways;
    await app.settle();
    expect(find.byType(DesktopSideNav), findsOneWidget);
    expect(find.byType(ChatInputBar), findsOneWidget);
    expect(t.takeException(), isNull);
    await app.finish();
  }, variant: _android);

  testWidgets('the back button walks out one step at a time', (t) async {
    final app = await open(t, '/chat/c0?session=0');
    await app.tap(
      find.descendant(
        of: find.byType(ChatToolsPane),
        matching: find.text('Lorebooks'),
      ),
    );
    unawaited(
      openLorebookEditor(t.element(find.byType(LorebookListScreen)), 'harbour'),
    );
    await app.settle();
    expect(find.byType(LorebookEditorScreen), findsOneWidget);
    await back(t, app);
    expect(find.byType(LorebookEditorScreen), findsNothing);
    expect(find.byType(LorebookListScreen), findsOneWidget);
    await back(t, app);
    expect(find.byType(LorebookListScreen), findsNothing);
    expect(find.byType(ChatToolsPane), findsOneWidget);
    expect(path(app), '/chat/c0');

    // A page opened in place goes before the chat does.
    unawaited(
      showCharacterDetailSheet(t.element(find.byType(ChatInputBar)), 'c0'),
    );
    await app.settle();
    await back(t, app);
    expect(find.byType(CharacterDetailScreen), findsNothing);
    expect(path(app), '/chat/c0');

    await back(t, app);
    expect(path(app), '/');
    // One press at a tab's root says how to leave, and stays.
    await back(t, app);
    expect(path(app), '/');
    expect(find.text('Press again to exit'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await app.finish();
  }, variant: _android);

  testWidgets('the keyboard covers neither the message nor a dialog', (
    t,
  ) async {
    final app = await open(t, '/chat/c0?session=0');
    final chat = find.byType(ChatInputBar);
    expect(t.getRect(chat).bottom, lessThanOrEqualTo(800));
    t.view.viewInsets = _keyboard;
    await app.settle();
    expect(find.byType(DesktopSideNav), findsOneWidget);
    expect(t.getRect(chat).bottom, lessThanOrEqualTo(800 - 340));
    expect(t.takeException(), isNull);
    await shoot(app, 'chat_keyboard');

    await app.tap(
      find.descendant(
        of: find.byType(DesktopSideNav),
        matching: find.text('Search'),
      ),
    );
    final field = find.byType(TextField).last;
    expect(t.getRect(field).top, greaterThan(24));
    expect(t.getRect(field).bottom, lessThan(800 - 340));
    await shoot(app, 'search_keyboard');
    expect(t.takeException(), isNull);
    await app.finish();
  }, variant: _android);

  testWidgets('pages stay clear of the system bars', (t) async {
    final app = await open(t, '/settings');
    await shoot(app, 'settings');
    app.container.read(routerProvider).go('/characters');
    await app.settle();
    await shoot(app, 'characters');
    unawaited(
      openCharacterDetail(t.element(find.byType(Scrollable).last), 'c0'),
    );
    await app.settle();
    expect(t.getRect(find.byType(CharacterDetailScreen)).top, 24 + 56);
    await shoot(app, 'character');
    expect(t.takeException(), isNull);
    await app.finish();
  }, variant: _android);
}

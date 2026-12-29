import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/character_list/character_detail_launcher.dart';
import 'package:glaze_flutter/features/character_list/character_detail_screen.dart';
import 'package:glaze_flutter/features/character_list/character_editor_screen.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/glossary/glossary_sheet.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/page_area.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav.dart';
import 'package:glaze_flutter/shared/widgets/fullscreen_editor.dart';
import 'package:glaze_flutter/shared/widgets/glaze_sheet.dart';
import 'package:glaze_flutter/shared/widgets/sheet_view.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);
const _size = Size(1440, 900);
const _nav = 228.0;

void main() {
  setUpAll(initLocalizationOnce);

  final arrow = find.byIcon(Icons.arrow_back_rounded);
  String path(LibraryFixture app) => app.container
      .read(routerProvider)
      .routerDelegate
      .currentConfiguration
      .uri
      .path;
  Finder inNav(String label) => find.descendant(
    of: find.byType(DesktopSideNav),
    matching: find.text(label),
  );

  Future<LibraryFixture> openChat(WidgetTester t, {Size size = _size}) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 2);
    await app.open(size: size, desktop: true, location: '/chat/c0?session=0');
    await app.settle();
    await app.settle();
    return app;
  }

  testWidgets('a profile takes the page, and the sidebar leaves it in one '
      'click', (t) async {
    final app = await workspaceApp(t, characters: 2);
    await app.open(size: _size, desktop: true, location: '/characters');
    unawaited(
      openCharacterDetail(t.element(find.byType(Scrollable).first), 'c0'),
    );
    await app.settle();
    final profile = find.byType(CharacterDetailScreen);
    expect(find.byType(GlazeSheetWindow), findsNothing);
    expect(t.getRect(profile).left, _nav);
    expect(t.getRect(profile).bottom, 900);

    // Its editor opens on top and comes back to it.
    unawaited(openCharacterEditor(t.element(profile), 'c0'));
    await app.settle();
    expect(find.byType(CharacterEditorScreen), findsOneWidget);
    await app.tap(arrow.last);
    expect(find.byType(CharacterEditorScreen), findsNothing);
    expect(profile, findsOneWidget);

    // Both go at once when another tab is picked.
    unawaited(openCharacterEditor(t.element(profile), 'c0'));
    await app.settle();
    await app.tap(inNav('Browse'));
    await app.settle();
    expect(find.byType(CharacterEditorScreen), findsNothing);
    expect(profile, findsNothing);
    expect(path(app), '/browse');
    expect(app.container.read(placedPagesProvider), isEmpty);
    await app.finish();
  }, variant: _windows);

  testWidgets('beside a chat it leaves the chat usable', (t) async {
    final app = await openChat(t, size: const Size(1920, 1080));
    final chat = find.byType(ChatInputBar);
    final before = t.getRect(chat);
    final result = showGlazeSheet<String>(
      context: t.element(chat),
      useRootNavigator: true,
      builder: (context) => SheetView(
        title: 'A part of the memory',
        body: TextButton(
          onPressed: () => Navigator.of(context).pop('saved'),
          child: const Text('Keep it'),
        ),
      ),
    );
    await app.settle();
    final page = find.text('Keep it');
    // The chat stays where it starts, and gives the page some of its width.
    final during = t.getRect(chat);
    expect(during.topLeft, before.topLeft);
    expect(during.width, greaterThanOrEqualTo(480));
    expect(t.getRect(page).left, greaterThanOrEqualTo(during.right - 16));
    expect(find.text('A part of the memory'), findsOneWidget);

    await app.tap(find.descendant(of: chat, matching: find.byType(TextField)));
    t.testTextInput.enterText('still here');
    await app.settle();
    expect(find.text('still here'), findsOneWidget);
    expect(page, findsOneWidget);

    await app.tap(page);
    expect(await result, 'saved');
    expect(find.byType(ChatToolsPane), findsOneWidget);
    expect(t.getRect(chat), before);

    // Another chat has nothing to do with a page opened for this one.
    unawaited(showCharacterDetailSheet(t.element(chat), 'c0'));
    await app.settle();
    expect(find.byType(CharacterDetailScreen), findsOneWidget);
    app.container.read(routerProvider).go('/chat/c1?session=0');
    await app.settle();
    await app.settle();
    expect(find.byType(CharacterDetailScreen), findsNothing);
    expect(t.takeException(), isNull);
    await app.finish();
  }, variant: _windows);

  testWidgets('a page with unsaved changes asks before a press leaves it', (
    t,
  ) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true, location: '/characters');
    var asked = 0;
    var agree = false;
    unawaited(
      showGlazeSheet<void>(
        context: t.element(find.byType(Scrollable).first),
        useRootNavigator: true,
        builder: (_) => SheetView(
          title: 'Half written',
          confirmDismiss: () async {
            asked++;
            return agree;
          },
          body: const Text('Half a sentence'),
        ),
      ),
    );
    await app.settle();
    await app.tap(inNav('Browse'));
    expect(asked, 1);
    expect(path(app), '/characters');
    expect(find.text('Half a sentence'), findsOneWidget);
    agree = true;
    await app.tap(arrow);
    expect(find.text('Half a sentence'), findsNothing);
    await app.finish();
  }, variant: _windows);

  testWidgets('a big text editor gets everything beside the sidebar', (
    t,
  ) async {
    final app = await openChat(t);
    unawaited(
      FullscreenEditorScreen.show(
        t.element(find.byType(ChatInputBar)),
        title: 'Text',
        initialValue: 'Long',
      ),
    );
    await app.settle();
    expect(t.getRect(find.byType(FullscreenEditorScreen)).left, _nav);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    expect(find.byType(FullscreenEditorScreen), findsNothing);
    await app.finish();
  }, variant: _windows);

  testWidgets('a quick look stays a small window that cannot be moved', (
    t,
  ) async {
    final app = await workspaceApp(t, characters: 1);
    await app.open(size: _size, desktop: true, location: '/characters');
    unawaited(GlossarySheet.show(t.element(find.byType(Scrollable).first)));
    await app.settle();
    final window = find.byType(GlossarySheet);
    expect(find.byType(GlazeSheetWindow), findsOneWidget);
    final before = t.getRect(window);
    expect(before.center.dx, moreOrLessEquals(720, epsilon: 1));
    await t.dragFrom(
      before.topCenter - const Offset(0, 20),
      const Offset(90, 60),
    );
    await app.settle();
    expect(t.getRect(window), before);
    await app.finish();
  }, variant: _windows);
}

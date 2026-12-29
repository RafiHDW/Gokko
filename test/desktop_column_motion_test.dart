import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/chat/chat_screen.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_menu_button.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chat_tools_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/chats_pane.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_nav.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/side_pane_motion.dart';
import 'package:glaze_flutter/shared/widgets/resize_cover.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/desktop_workspace_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/pump_glaze_app.dart';

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  setUpAll(initLocalizationOnce);

  final chat = find.byType(ChatScreen, skipOffstage: false);
  final chats = find.byType(ChatsPane, skipOffstage: false);
  final nav = find.byType(DesktopSideNav);
  final tools = find.byType(ChatToolsPane);
  final leaving = find.byType(LeavingSidePane);
  final menu = find.byType(ChatMenuButton);
  final toolsButton = find.byType(ChatToolsButton);

  Future<LibraryFixture> openChat(WidgetTester t, {Size? size}) async {
    FakeChatPage.install();
    final app = await workspaceApp(t, characters: 3);
    await app.open(
      size: size ?? const Size(1920, 1080),
      desktop: true,
      location: '/chat/c0?session=0',
    );
    await app.settle();
    return app;
  }

  /// Runs a move in frames of 10 ms and hands each to [check].
  Future<void> frames(WidgetTester t, void Function(int ms) check) async {
    for (var ms = 0; ms <= 400; ms += 10) {
      await t.pump(ms == 0 ? Duration.zero : const Duration(milliseconds: 10));
      check(ms);
    }
  }

  testWidgets('the tools slide out and in, and the chat resizes once', (
    t,
  ) async {
    final app = await openChat(t);
    final narrow = t.getRect(chat);
    final stand = t.getRect(tools);
    expect(narrow.right, stand.left);

    await t.tap(toolsButton);
    var last = stand.left;
    var steps = 0;
    await frames(t, (ms) {
      expect(t.getRect(chat).left, narrow.left, reason: '$ms ms');
      expect(t.getRect(chat).right, 1920, reason: '$ms ms');
      expect(tools, findsNothing, reason: '$ms ms');
      if (leaving.evaluate().isEmpty) return;
      final left = t.getRect(leaving).left;
      expect(left, greaterThanOrEqualTo(last), reason: '$ms ms');
      if (left > last) steps++;
      last = left;
    });
    expect(steps, greaterThan(5));
    expect(leaving, findsNothing);

    await t.tap(toolsButton);
    last = 1920;
    steps = 0;
    await frames(t, (ms) {
      expect(t.getRect(chat), narrow, reason: '$ms ms');
      final left = t
          .getRect(find.byKey(const ValueKey('tools'), skipOffstage: false))
          .left;
      expect(left, lessThanOrEqualTo(last), reason: '$ms ms');
      if (left < last) steps++;
      last = left;
    });
    expect(steps, greaterThan(5));
    expect(t.getRect(tools), stand);
    await app.settle();
    await app.finish();
  }, variant: _windows);

  testWidgets(
    'changing one\'s mind turns the tools around where they are',
    (t) async {
      final app = await openChat(t);
      final stand = t.getRect(tools);
      await t.tap(toolsButton);
      for (var i = 0; i < 9; i++) {
        await t.pump(const Duration(milliseconds: 10));
      }
      final there = t.getRect(leaving).left;
      expect(there, inExclusiveRange(stand.left, 1920));
      await t.tap(toolsButton);
      await t.pump();
      final pane = find.byKey(const ValueKey('tools'));
      expect(t.getRect(pane).left, moreOrLessEquals(there, epsilon: 1));
      expect(leaving, findsNothing);
      await app.settle();
      expect(t.getRect(tools), stand);
      await app.finish();
    },
    variant: _windows,
  );

  testWidgets('the header\'s icons are there while the tools are not', (
    t,
  ) async {
    final app = await openChat(t);
    expect(menu, findsNothing);
    await app.tap(toolsButton);
    expect(menu, findsOneWidget);
    await app.tap(menu);
    expect(find.text('Customize'), findsOneWidget);
    await t.tapAt(const Offset(900, 700));
    await app.settle();

    await app.tap(toolsButton);
    expect(menu, findsNothing);
    // What only the menu had is in the tools.
    await t.ensureVisible(find.text('Customize'));
    expect(find.text('Customize'), findsOneWidget);
    await app.finish();
  }, variant: _windows);

  testWidgets('the sidebar folds with the columns at its edge', (t) async {
    final app = await openChat(t);
    final open = t.getRect(nav);
    final wide = find.byTooltip('Collapse sidebar');
    final fold = find.descendant(of: nav, matching: find.byType(IconButton));
    expect(wide, findsOneWidget);

    for (final to in [80.0, open.width]) {
      final stand = t.getRect(tools);
      final before = t.getSize(chat).width;
      await t.tap(fold);
      final widths = <double>{};
      var steps = 0;
      var last = t.getRect(nav).width;
      await frames(t, (ms) {
        final edge = t.getRect(nav).right;
        expect(
          t.getRect(chats).left,
          moreOrLessEquals(edge, epsilon: .01),
          reason: '$ms ms',
        );
        expect(t.getRect(tools), stand, reason: '$ms ms');
        widths.add(t.getSize(chat).width);
        if (edge != last) steps++;
        last = edge;
      });
      expect(steps, greaterThan(5));
      expect(t.getRect(nav).width, to);
      expect(widths, hasLength(1));
      expect(widths.single, isNot(before));
      expect(t.takeException(), isNull);
    }
    await app.finish();
  }, variant: _windows);

  testWidgets('with animations off the columns change at once', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final app = await openChat(t);
    await t.tap(toolsButton);
    await t.pump();
    await t.pump();
    expect(tools, findsNothing);
    expect(leaving, findsNothing);
    expect(menu, findsOneWidget);
    await app.finish();
  }, variant: _windows);

  group('ResizeCover', () {
    Future<void> show(
      WidgetTester t,
      double width, {
      Future<void> Function(double)? settle,
    }) => t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: const MediaQueryData(size: Size(800, 600)),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: 100,
              child: ResizeCover(
                settle: settle,
                child: const ColoredBox(color: Color(0xFFFF0000)),
              ),
            ),
          ),
        ),
      ),
    );

    final cover = find.byType(ResizeCover);
    final page = find.byType(ColoredBox);

    /// The picture is made outside the test's own clock.
    Future<void> pictureMade(WidgetTester t) async {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await t.pump();
      await t.pump();
    }

    testWidgets('keeps the last picture up until the page is ready', (t) async {
      final ready = Completer<void>();
      double? asked;
      Future<void> settle(double width) {
        asked = width;
        return ready.future;
      }

      await show(t, 400, settle: settle);
      expect(cover, isNot(paints..drawImageRect()));
      await show(t, 300, settle: settle);
      expect(t.getSize(page).width, 400, reason: 'there is no picture yet');
      expect(asked, isNull);
      await pictureMade(t);
      expect(t.getSize(page).width, 300);
      expect(asked, 300);
      expect(
        cover,
        paints..drawImageRect(destination: const Rect.fromLTWH(0, 0, 400, 100)),
      );
      ready.complete();
      await t.pumpAndSettle();
      expect(cover, isNot(paints..drawImageRect()));
    });

    testWidgets('gives up on a page that never answers', (t) async {
      await show(t, 400, settle: (_) => Completer<void>().future);
      await show(t, 300, settle: (_) => Completer<void>().future);
      await pictureMade(t);
      expect(cover, paints..drawImageRect());
      await t.pump(ResizeCover.patience);
      await t.pumpAndSettle();
      expect(cover, isNot(paints..drawImageRect()));
    });

    testWidgets('covers nothing for a page that draws in step', (t) async {
      await show(t, 400);
      await show(t, 300);
      expect(t.getSize(page).width, 300);
      expect(cover, isNot(paints..drawImageRect()));
    });
  });
}

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/features/settings/app_settings_provider.dart';
import 'package:glaze_flutter/features/settings/app_settings_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/docked_pages_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/shell/desktop/workspace/docked_page_content.dart';
import 'package:glaze_flutter/shared/shell/phone_landscape.dart';
import 'package:glaze_flutter/shared/shell/shell_header_provider.dart';
import 'package:glaze_flutter/shared/widgets/responsive_grid.dart';

void main() {
  group('desktop breakpoint', () {
    Future<bool> reportsDesktop(WidgetTester tester, Size size) async {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      late bool isDesktop;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              isDesktop = isDesktopViewportSize(MediaQuery.sizeOf(context));
              return const SizedBox.expand();
            },
          ),
        ),
      );
      return isDesktop;
    }

    testWidgets(
      'a tablet uses desktop only in landscape',
      (tester) async {
        // Phone held upright.
        expect(await reportsDesktop(tester, const Size(400, 800)), isFalse);
        // A tablet upright stays on the phone layout even when its width clears
        // the breakpoint on paper.
        expect(await reportsDesktop(tester, const Size(800, 1280)), isFalse);
        // Rotating the tablet to landscape turns on the desktop layout…
        expect(await reportsDesktop(tester, const Size(1280, 800)), isTrue);
        // …and the 11" tablet's own portrait size is below the breakpoint anyway.
        expect(
          await reportsDesktop(
            tester,
            const Size(kTabletShortestSideBreakpoint, 960),
          ),
          isFalse,
        );
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets('a phone turned sideways keeps the phone layout', (
      tester,
    ) async {
      // 915x412 is past the width breakpoint, but a phone is far too short
      // for the desktop layout; it gets the phone layout's landscape form.
      expect(await reportsDesktop(tester, const Size(915, 412)), isFalse);
      expect(await reportsDesktop(tester, const Size(780, 360)), isFalse);
      expect(isPhoneLandscapeSize(const Size(915, 412)), isTrue);
      // Upright phones and landscape tablets are not "phone landscape".
      expect(isPhoneLandscapeSize(const Size(412, 915)), isFalse);
      expect(isPhoneLandscapeSize(const Size(1280, 800)), isFalse);
    });

    testWidgets('desktop windows keep the width rule in portrait', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        // A wide window is desktop regardless of shape.
        expect(
          await reportsDesktop(
            tester,
            const Size(kDesktopWidthBreakpoint + 100, 600),
          ),
          isTrue,
        );
        expect(await reportsDesktop(tester, const Size(720, 620)), isTrue);
        // A tall window on a portrait monitor is still desktop, not a tablet.
        expect(await reportsDesktop(tester, const Size(900, 1400)), isTrue);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets(
      'Windows ignores saved forceMobileLayout preference',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'gz_force_mobile_layout': true,
        });
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.runAsync(() async {
          await container.read(appSettingsProvider.future);
        });
        expect(container.read(forceMobileLayoutProvider), isFalse);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );

    testWidgets(
      'non-Windows still honors saved forceMobileLayout preference',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'gz_force_mobile_layout': true,
        });
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.runAsync(() async {
          await container.read(appSettingsProvider.future);
        });
        expect(container.read(forceMobileLayoutProvider), isTrue);
      },
      variant: const TargetPlatformVariant({TargetPlatform.iOS}),
    );
  });

  group('responsive grid', () {
    test('fits more columns as the viewport grows', () {
      int columnsAt(double width) => ResponsiveGridDelegate(
        availableWidth: width,
        minCellExtent: 180,
        childAspectRatio: 2 / 3,
      ).crossAxisCount;

      // Phone width still gets the original two columns…
      expect(columnsAt(380), 2);
      // …while a desktop middle column stops blowing cards up to poster size.
      expect(columnsAt(760), 4);
      expect(columnsAt(1500), greaterThanOrEqualTo(7));
    });

    test('never drops below the minimum column count', () {
      final delegate = ResponsiveGridDelegate(
        availableWidth: 100,
        minCellExtent: 180,
        childAspectRatio: 1,
        minColumns: 3,
      );
      expect(delegate.crossAxisCount, 3);
    });
  });

  group('docked pages', () {
    late ProviderContainer container;
    late DockedPagesNotifier pages;
    List<DockedPage> open() => container.read(dockedPagesProvider);

    setUp(() {
      container = ProviderContainer();
      addTearDown(container.dispose);
      pages = container.read(dockedPagesProvider.notifier);
    });

    test('drilling in stays on the page and steps back out', () {
      pages.dock('settings', 'settings');
      final id = open().single.id;
      pages.push(id, 'chat-customize');
      expect(open().single.stack, ['settings', 'chat-customize']);
      expect(open().single.activeView, 'chat-customize');
      pages.pop(id);
      expect(open().single.stack, ['settings']);
      pages.pop(id);
      expect(open(), isEmpty);
    });

    test('each place holds one page', () {
      pages.dock('settings', 'settings');
      final id = open().single.id;
      pages.push(id, 'chat-text');
      // The page that is already open steps back to its root.
      pages.dock('settings', 'settings');
      expect(open().single.id, id);
      expect(open().single.stack, ['settings']);
      pages.dock('about', 'settings');
      expect(open().single.rootView, 'about');
      pages.dock('stats', 'chat');
      expect(open().map((p) => p.rootView), ['about', 'stats']);
    });

    test('every docked view phone route is an absolute location', () {
      for (final route in dockedViews.values.nonNulls) {
        expect(route, startsWith('/'));
      }
    });

    test('every docked view opens a screen', () {
      for (final id in dockedViews.keys) {
        // A chat tool needs to be told which one.
        final view = id == 'chat-tool' ? '$id?id=memory&char=c' : id;
        expect(dockedPageContent(view), isNot(isA<SizedBox>()), reason: id);
        // A chat tool's own header always names it.
        if (id != 'chat-tool') {
          expect(dockedPageTitle(view), isNotEmpty, reason: id);
        }
      }
    });

    test('a view id carries its arguments as a query', () {
      const id = 'settings?highlight=language';
      expect(dockedViewName(id), 'settings');
      expect(dockedViews, contains(dockedViewName(id)));
      final screen = dockedPageContent(id);
      expect(screen, isA<AppSettingsScreen>());
      expect((screen as AppSettingsScreen).highlightId, 'language');
    });

    test('each level of each page has a header of its own', () {
      final branches = {
        for (final (page, depth) in [(1, 0), (1, 1), (2, 0), (2, 1)])
          dockedHeaderBranch(page, depth),
      };
      expect(branches, hasLength(4));
      expect(branches.every(isDockedHeaderBranch), isTrue);
      expect(isDockedHeaderBranch(kDetachedChromeBranch), isFalse);
    });
  });
}

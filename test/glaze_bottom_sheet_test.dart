import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:glaze_flutter/shared/widgets/desktop_popup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_preset_storage.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_bottom_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_sheet.dart';
import 'package:glaze_flutter/shared/widgets/top_edge_blur.dart';

class _GlassTheme extends ThemeNotifier {
  _GlassTheme()
    : super(storageFactory: () => Completer<ThemePresetStore>().future) {
    state = state.copyWith(
      activePreset: const ThemePreset(id: 'glass', name: 'Glass'),
    );
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget testApp(VoidCallback onOpen) {
    return ProviderScope(
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) =>
                ElevatedButton(onPressed: onOpen, child: const Text('Open')),
          ),
        ),
      ),
    );
  }

  testWidgets('the sheet is solid, not glass', (tester) async {
    await tester.pumpWidget(testApp(() {}));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => GlazeBottomSheet.show<void>(
                  context,
                  title: 'Sheet',
                  items: [
                    BottomSheetItem(label: 'one', onTap: () {}),
                    BottomSheetItem(label: 'two', onTap: () {}),
                  ],
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('one'), findsOneWidget);
    // The shell composites its tint against the surface colour instead of
    // blurring the dimmed screen behind it, and everything it contains
    // inherits that, so nothing in the sheet paints a backdrop pass. The
    // header strip keeps its own blur — that one is over the sheet's own
    // scrolling content, not over what is behind the sheet.
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('a sheet opened for a plugin is signed in its header', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => GlazeBottomSheet.show<void>(
                  context,
                  title: 'Enter your API key',
                  source: 'Probe',
                  items: [BottomSheetItem(label: 'one', onTap: () {})],
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Enter your API key'), findsOneWidget);
    expect(find.text('Probe'), findsOneWidget);
    expect(find.byIcon(Icons.extension_outlined), findsOneWidget);
  });

  testWidgets('lazy items only build rows in the viewport', (tester) async {
    var buildCount = 0;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => GlazeBottomSheet.show<void>(
                  context,
                  itemCount: 100,
                  itemBuilder: (context, index) {
                    buildCount++;
                    return BottomSheetItem(label: 'Item $index', onTap: () {});
                  },
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(buildCount, lessThan(100));
    expect(find.text('Item 99'), findsNothing);
  });

  testWidgets('lazy item tap invokes callback and returns the result', (
    tester,
  ) async {
    var tapped = false;
    String? result;
    late BuildContext sheetContext;

    await tester.pumpWidget(
      testApp(() {
        GlazeBottomSheet.show<String>(
          sheetContext,
          itemCount: 50,
          itemBuilder: (context, index) => BottomSheetItem(
            label: 'Item $index',
            onTap: () {
              tapped = true;
              Navigator.of(context, rootNavigator: true).pop('item-$index');
            },
          ),
        ).then((value) => result = value);
      }),
    );
    sheetContext = tester.element(find.text('Open'));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Item 2'));
    await tester.pumpAndSettle();

    expect(tapped, isTrue);
    expect(result, 'item-2');
  });

  /// Three rows with distinct labels, opened as a searchable sheet.
  Future<void> pumpSearchSheet(
    WidgetTester tester, {
    required bool batterySaver,
  }) async {
    // Pinned as a mode, not just the resolved bool: under the `system` default
    // the notifier asks the platform and overwrites whatever was seeded here.
    SharedPreferences.setMockInitialValues({
      'batterySaver': batterySaver,
      'batterySaverMode': batterySaver ? 'on' : 'off',
    });
    late BuildContext sheetContext;
    final items = [
      BottomSheetItem(label: 'gpt-4o-mini', onTap: () {}),
      BottomSheetItem(label: 'claude-opus', onTap: () {}),
      BottomSheetItem(label: 'gemini-pro', onTap: () {}),
    ];

    await tester.pumpWidget(
      testApp(
        () => GlazeBottomSheet.show<void>(
          sheetContext,
          items: items,
          searchable: true,
          searchHint: 'Search models',
        ),
      ),
    );
    sheetContext = tester.element(find.text('Open'));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('search field filters the rows down to the matches', (
    tester,
  ) async {
    await pumpSearchSheet(tester, batterySaver: false);

    expect(find.text('Search models'), findsOneWidget);
    expect(find.text('claude-opus'), findsOneWidget);

    // Tokens match independently, so "gpt 4o" still finds "gpt-4o-mini".
    await tester.enterText(find.byType(TextField), 'gpt 4o');
    await tester.pumpAndSettle();

    expect(find.text('gpt-4o-mini'), findsOneWidget);
    expect(find.text('claude-opus'), findsNothing);
    expect(find.text('gemini-pro'), findsNothing);
  });

  testWidgets('filtered-out rows animate away instead of popping', (
    tester,
  ) async {
    await pumpSearchSheet(tester, batterySaver: false);

    await tester.enterText(find.byType(TextField), 'gpt');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    // Mid-flight: the row is collapsing, so it is still mounted.
    expect(find.text('claude-opus'), findsOneWidget);

    await tester.pumpAndSettle();
    expect(find.text('claude-opus'), findsNothing);
  });

  testWidgets('battery saver drops the filter animation', (tester) async {
    await pumpSearchSheet(tester, batterySaver: true);

    await tester.enterText(find.byType(TextField), 'gpt');
    await tester.pump();

    // No transition to wait out — the row is gone on the very next frame.
    expect(find.text('claude-opus'), findsNothing);
    expect(find.text('gpt-4o-mini'), findsOneWidget);
  });

  testWidgets('search shows an empty state when nothing matches', (
    tester,
  ) async {
    await pumpSearchSheet(tester, batterySaver: false);

    await tester.enterText(find.byType(TextField), 'nothing-matches-this');
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.search_off_rounded), findsOneWidget);
    expect(find.text('gpt-4o-mini'), findsNothing);

    // Clearing restores every row.
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.search_off_rounded), findsNothing);
    expect(find.text('gpt-4o-mini'), findsOneWidget);
    expect(find.text('claude-opus'), findsOneWidget);
  });

  testWidgets('materialized items still build every row', (tester) async {
    late BuildContext sheetContext;
    final items = List.generate(
      100,
      (index) => BottomSheetItem(label: 'Item $index', onTap: () {}),
    );

    await tester.pumpWidget(
      testApp(() => GlazeBottomSheet.show<void>(sheetContext, items: items)),
    );
    sheetContext = tester.element(find.text('Open'));

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('Item 99', skipOffstage: false), findsOneWidget);
  });

  testWidgets(
    'sheet actions expose accessible labels, 48dp mobile targets, and invoke only their own callback',
    (tester) async {
      final handle = tester.ensureSemantics();
      try {
        await tester.binding.setSurfaceSize(const Size(320, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        var rowTaps = 0;
        var restoreTaps = 0;
        var deleteTaps = 0;
        late BuildContext sheetContext;

        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: ThemeData.dark(),
              home: DesktopScope(
                isDesktop: false,
                child: Scaffold(
                  body: Builder(
                    builder: (context) {
                      sheetContext = context;
                      return ElevatedButton(
                        onPressed: () => GlazeBottomSheet.show<void>(
                          sheetContext,
                          title: 'Stash',
                          items: [
                            BottomSheetItem(
                              icon: Icons.notes_rounded,
                              label: 'A long stashed prompt block title',
                              onTap: () => rowTaps++,
                              actions: [
                                BottomSheetAction(
                                  icon: Icons.unarchive_outlined,
                                  label: 'Restore from Stash',
                                  onTap: () => restoreTaps++,
                                ),
                                BottomSheetAction(
                                  icon: Icons.delete_outline,
                                  label: 'Delete',
                                  color: Colors.redAccent,
                                  onTap: () => deleteTaps++,
                                ),
                              ],
                            ),
                          ],
                        ),
                        child: const Text('Open'),
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

        final restoreFinder = find.bySemanticsLabel('Restore from Stash');
        final deleteFinder = find.bySemanticsLabel('Delete');
        expect(restoreFinder, findsOneWidget);
        expect(deleteFinder, findsOneWidget);

        expect(tester.getSize(restoreFinder).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(restoreFinder).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(deleteFinder).width, greaterThanOrEqualTo(48));
        expect(tester.getSize(deleteFinder).height, greaterThanOrEqualTo(48));

        await tester.tap(restoreFinder);
        await tester.pump();
        expect(restoreTaps, 1);
        expect(deleteTaps, 0);
        expect(rowTaps, 0);

        await tester.tap(deleteFinder);
        await tester.pump();
        expect(restoreTaps, 1);
        expect(deleteTaps, 1);
        expect(rowTaps, 0);
      } finally {
        handle.dispose();
      }
    },
  );

  testWidgets('a desktop menu works with the keyboard alone', (tester) async {
    final picked = <String>[];
    BottomSheetItem item(BuildContext context, String label) => BottomSheetItem(
      label: label,
      onTap: () {
        Navigator.of(context, rootNavigator: true).pop();
        picked.add(label);
      },
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: DesktopScope(
            isDesktop: true,
            child: PointerPositionTracker(
              child: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    autofocus: true,
                    onPressed: () => GlazeBottomSheet.show<void>(
                      context,
                      items: [item(context, 'Edit'), item(context, 'Delete')],
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(picked, ['Delete']);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('desktop popup forwards BottomSheetAction labels and callbacks', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var rowTaps = 0;
      var actionTaps = 0;
      late BuildContext sheetContext;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: DesktopScope(
              isDesktop: true,
              child: Scaffold(
                body: Builder(
                  builder: (context) {
                    sheetContext = context;
                    return ElevatedButton(
                      onPressed: () => GlazeBottomSheet.show<void>(
                        sheetContext,
                        title: 'Stash',
                        items: [
                          BottomSheetItem(
                            label: 'My block',
                            onTap: () => rowTaps++,
                            actions: [
                              BottomSheetAction(
                                icon: Icons.unarchive_outlined,
                                label: 'Restore from Stash',
                                onTap: () => actionTaps++,
                              ),
                            ],
                          ),
                        ],
                      ),
                      child: const Text('Open'),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final actionFinder = find.bySemanticsLabel('Restore from Stash');
      expect(actionFinder, findsOneWidget);
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));

      await tester.tap(actionFinder);
      await tester.pumpAndSettle();
      expect(actionTaps, 1);
      expect(rowTaps, 0);
    } finally {
      handle.dispose();
    }
  });

  testWidgets('mobile top edge blur stays off until the sheet scrolls', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [themeProvider.overrideWith((_) => _GlassTheme())],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => GlazeBottomSheet.show<void>(
                  context,
                  title: 'API',
                  items: [
                    for (var i = 0; i < 30; i++)
                      BottomSheetItem(label: 'Config $i', onTap: () {}),
                  ],
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(
      tester.widget<TopEdgeBlur>(find.byType(TopEdgeBlur)).enabled,
      isFalse,
    );

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -120),
    );
    await tester.pump();

    expect(
      tester.widget<TopEdgeBlur>(find.byType(TopEdgeBlur)).enabled,
      isTrue,
    );
  });

  testWidgets('mobile showGlazeSheet isolates its child in a RepaintBoundary', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const marker = ValueKey('sheet-child');

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showGlazeSheet<void>(
                  context: context,
                  builder: (_) => const SizedBox(
                    key: marker,
                    height: 200,
                    child: Text('Body'),
                  ),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final boundary = tester.widget<RepaintBoundary>(
      find
          .ancestor(
            of: find.byKey(marker),
            matching: find.byType(RepaintBoundary),
          )
          .first,
    );
    expect(boundary.child, isA<SizedBox>());
  });
}

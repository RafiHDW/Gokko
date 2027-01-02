import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/chat/widgets/magic_drawer_list_row.dart';
import 'package:glaze_flutter/features/chat/widgets/magic_drawer_models.dart';
import 'package:glaze_flutter/features/chat/widgets/magic_drawer_widgets.dart';

/// Beside the desktop chat the drawer's cards are rows of quiet blocks rather
/// than the phone's three-column grid.
void main() {
  const item = MagicDrawerCardItem(
    def: MagicDrawerItemDef(
      id: 'memory',
      label: 'Memory',
      icon: Icons.notes,
      category: MagicDrawerCategory.knowledge,
    ),
    status: '3 entries',
  );

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(body: SizedBox(width: 320, child: child)),
    ),
  );

  testWidgets('a list card is a full-width row with its label and status', (
    tester,
  ) async {
    var taps = 0;
    await pump(
      tester,
      MagicCard(
        item: item,
        editing: false,
        hovered: false,
        onTap: () => taps++,
        onDelete: () {},
        listRow: true,
      ),
    );

    expect(find.byType(MagicDrawerListRow), findsOneWidget);
    expect(find.text('Memory'), findsOneWidget);
    expect(find.text('3 entries'), findsOneWidget);
    expect(tester.getSize(find.byType(MagicDrawerListRow)).width, 320);
    // Nothing to delete with outside edit mode.
    expect(find.byIcon(Icons.close), findsNothing);

    await tester.tap(find.text('Memory'));
    expect(taps, 1);
  });

  testWidgets('a plugin card leads its status with the puzzle piece', (
    tester,
  ) async {
    const plugin = MagicDrawerCardItem(
      def: MagicDrawerItemDef(
        id: 'plugin:a:b',
        label: 'Roll dice',
        icon: Icons.widgets_outlined,
        // Missing on disk: the fallback icon stands in.
        iconFile: '/nowhere/dice.png',
        category: MagicDrawerCategory.more,
      ),
      status: 'Dice',
      statusIcon: Icons.extension_rounded,
    );
    for (final listRow in [true, false]) {
      await pump(
        tester,
        MagicCard(
          item: plugin,
          editing: false,
          hovered: false,
          onTap: () {},
          onDelete: () {},
          listRow: listRow,
        ),
      );
      // The file read is real IO, outside the fake clock.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pump();
      expect(find.text('Roll dice'), findsOneWidget);
      expect(find.text('Dice'), findsOneWidget);
      expect(find.byIcon(Icons.extension_rounded), findsOneWidget);
      expect(find.byIcon(Icons.widgets_outlined), findsOneWidget);
    }
  });

  testWidgets('the icon keeps its place with or without a status line', (
    tester,
  ) async {
    final centers = <Offset>[];
    for (final status in ['3 entries', null]) {
      await pump(
        tester,
        MagicCard(
          item: MagicDrawerCardItem(def: item.def, status: status),
          editing: false,
          hovered: false,
          onTap: () {},
          onDelete: () {},
          listRow: true,
        ),
      );
      centers.add(tester.getCenter(find.byIcon(Icons.notes)));
      expect(
        tester.getSize(find.byType(MagicDrawerListRow)).height,
        kMagicDrawerRowHeight,
      );
    }
    expect(centers.first, centers.last);
  });

  testWidgets('edit mode puts a full-size delete button at the row end', (
    tester,
  ) async {
    var deleted = 0;
    await pump(
      tester,
      MagicCard(
        item: item,
        editing: true,
        hovered: false,
        onTap: () {},
        onDelete: () => deleted++,
        listRow: true,
      ),
    );

    final row = tester.getRect(find.byType(MagicDrawerListRow));
    final button = tester.getRect(find.byType(IconButton));
    expect(row.expandToInclude(button), row);
    expect(button.left, greaterThan(row.center.dx));
    expect(button.shortestSide, greaterThanOrEqualTo(44));
    // It stands where the status was.
    expect(find.text('3 entries'), findsNothing);

    await tester.tap(find.byType(IconButton));
    expect(deleted, 1);
  });

  testWidgets('the add card becomes an add row', (tester) async {
    var taps = 0;
    await pump(tester, AddMagicCard(onTap: () => taps++, listRow: true));

    expect(find.byType(MagicDrawerListRow), findsOneWidget);
    expect(find.byIcon(Icons.add), findsOneWidget);
    await tester.tap(find.byType(MagicDrawerListRow));
    expect(taps, 1);
  });

  testWidgets('a long status gives way to the label', (tester) async {
    await pump(
      tester,
      const MagicCard(
        item: MagicDrawerCardItem(
          def: MagicDrawerItemDef(
            id: 'presets',
            label: 'Part',
            icon: Icons.notes,
            category: MagicDrawerCategory.answers,
          ),
          status: 'A preset name somebody typed without ever stopping',
        ),
        editing: false,
        hovered: false,
        onTap: _nothing,
        onDelete: _nothing,
        listRow: true,
      ),
    );
    final label = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text('Part'), matching: find.byType(RichText)),
    );
    expect(label.didExceedMaxLines, isFalse);
  });
}

void _nothing() {}

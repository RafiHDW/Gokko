import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/shared/widgets/glaze_popup_menu.dart';

void main() {
  Widget buildHarness({
    required void Function(String? picked) onFinished,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: TextButton(
              key: const ValueKey('open-menu'),
              onPressed: () async {
                final box = context.findRenderObject()! as RenderBox;
                final picked = await showGlazePopupMenu<String>(
                  context: context,
                  anchor: box.localToGlobal(Offset.zero) & box.size,
                  items: const [
                    PopupMenuItem<String>(
                      value: 'picked',
                      child: Text('Pick me'),
                    ),
                  ],
                );
                onFinished(picked);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a picked row resolves and dismisses the menu immediately', (
    tester,
  ) async {
    String? picked;
    var finished = false;

    await tester.pumpWidget(
      buildHarness(
        onFinished: (value) {
          picked = value;
          finished = true;
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Pick me'), findsOneWidget);
    final menuFade = find.ancestor(
      of: find.text('Pick me'),
      matching: find.byType(FadeTransition),
    );
    expect(menuFade, findsOneWidget);
    expect(tester.widget<FadeTransition>(menuFade).opacity.value, 1.0);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Pick me'));
    await tester.pump();
    expect(finished, isTrue);
    expect(picked, 'picked');
    expect(find.text('Pick me'), findsNothing);
  });

  testWidgets('dismissing outside keeps the short reverse fade', (
    tester,
  ) async {
    String? picked = 'initial';
    var finished = false;

    await tester.pumpWidget(
      buildHarness(
        onFinished: (value) {
          picked = value;
          finished = true;
        },
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('Pick me'), findsOneWidget);

    await tester.tapAt(const Offset(10, 10));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    expect(finished, isTrue);
    expect(picked, isNull);
    expect(find.text('Pick me'), findsOneWidget);
    final menuFade = find.ancestor(
      of: find.text('Pick me'),
      matching: find.byType(FadeTransition),
    );
    expect(menuFade, findsOneWidget);
    final closingOpacity =
        tester.widget<FadeTransition>(menuFade).opacity.value;
    expect(closingOpacity, inExclusiveRange(0.0, 1.0));

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.text('Pick me'), findsNothing);
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/shared/widgets/glaze_popup_menu.dart';

void main() {
  testWidgets('a picked row resolves only after the menu finishes closing', (
    tester,
  ) async {
    String? picked;
    var finished = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                key: const ValueKey('open-menu'),
                onPressed: () async {
                  final box = context.findRenderObject()! as RenderBox;
                  picked = await showGlazePopupMenu<String>(
                    context: context,
                    anchor: box.localToGlobal(Offset.zero) & box.size,
                    items: const [
                      PopupMenuItem<String>(
                        value: 'picked',
                        child: Text('Pick me'),
                      ),
                    ],
                  );
                  finished = true;
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('open-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Pick me'), findsOneWidget);

    await tester.tap(find.text('Pick me'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(finished, isFalse, reason: 'menu is still fading out');

    await tester.pump(const Duration(milliseconds: 80));
    await tester.pump();
    expect(finished, isTrue);
    expect(picked, 'picked');
  });
}

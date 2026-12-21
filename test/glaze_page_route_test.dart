import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/shared/widgets/glaze_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_spinner.dart';

void main() {
  testWidgets(
    'glazePageRoute uses a two-step opaque fade-through on Android',
    variant: TargetPlatformVariant.only(TargetPlatform.android),
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    glazePageRoute<void>(
                      builder: (_) => const Scaffold(body: Text('Opened page')),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pump();
      // First 35% (0-70ms): cover fades in while incoming page stays hidden.
      await tester.pump(const Duration(milliseconds: 40));

      expect(find.text('Opened page'), findsOneWidget);
      final fadeFinder = find.ancestor(
        of: find.text('Opened page'),
        matching: find.byType(FadeTransition),
      );
      expect(fadeFinder, findsOneWidget);
      final earlyFade = tester.widget<FadeTransition>(fadeFinder);
      expect(earlyFade.opacity.value, equals(0));

      // Past 35% (>70ms): incoming page fades in over the opaque cover.
      await tester.pump(const Duration(milliseconds: 80));
      final midFade = tester.widget<FadeTransition>(fadeFinder);
      expect(midFade.opacity.value, greaterThan(0));
      expect(midFade.opacity.value, lessThan(1));

      final route = ModalRoute.of(tester.element(find.text('Opened page')));
      expect(route, isA<PageRoute<void>>());
      expect((route! as PageRoute<void>).opaque, isTrue);

      await tester.pumpAndSettle();
      expect(find.text('Opened page'), findsOneWidget);
    },
  );

  testWidgets('DelayedGlazeSpinner stays hidden until delay passes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DelayedGlazeSpinner(delay: Duration(milliseconds: 150)),
        ),
      ),
    );

    expect(find.byType(GlazeSpinner), findsNothing);
    await tester.pump(const Duration(milliseconds: 149));
    expect(find.byType(GlazeSpinner), findsNothing);

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(GlazeSpinner), findsOneWidget);
  });
}

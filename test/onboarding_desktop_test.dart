import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_onboarding_sheet.dart';
import 'package:glaze_flutter/features/onboarding/onboarding_screen.dart';
import 'package:glaze_flutter/features/onboarding/widgets/onboarding_desktop_wizard.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_sheet.dart';
import 'package:glaze_flutter/shared/widgets/glaze_stepper_sheet.dart';

import 'helpers/pump_localized.dart';

/// Every one-time onboarding must present correctly when the window is wide
/// enough for the desktop layout — either its own wide build (the first-run
/// wizard) or the desktop window the sheet system substitutes for a bottom
/// sheet. These run at a desktop viewport so `isDesktopLayout` is true.
void main() {
  const desktop = Size(1280, 800);

  /// Pumps at a desktop viewport with a real (English) locale. [child] is
  /// built under the shell's [DesktopScope], so `showGlazeSheet` picks its
  /// window path and, inside the wizard, the wide build is selected.
  Future<void> pumpDesktop(
    WidgetTester tester,
    Widget child, {
    Map<String, Object> prefs = const {},
  }) async {
    await pumpLocalized(
      tester,
      DesktopScope(isDesktop: true, child: child),
      locale: const Locale('en'),
      prefs: prefs,
      surfaceSize: desktop,
    );
  }

  /// A frame or two for a pushed route's transition (180ms) to finish without
  /// `pumpAndSettle`, which would run forever against the guide tour's pulse.
  Future<void> settleRoute(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  group('first-run wizard', () {
    testWidgets(
      'uses the wide wizard, not the phone flow',
      (tester) async {
        await pumpDesktop(tester, const OnboardingScreen());

        expect(find.byType(OnboardingDesktopWizard), findsOneWidget);
        expect(find.text('Welcome to Gokko'), findsOneWidget);
        expect(find.byType(BottomSheet), findsNothing);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );

    testWidgets(
      'advances and goes back through the slides',
      (tester) async {
        await pumpDesktop(tester, const OnboardingScreen());

        await tester.tap(find.text('Next'));
        await settleRoute(tester);
        expect(find.text('Make it yours'), findsOneWidget);

        // Back returns to the first slide.
        await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
        await settleRoute(tester);
        expect(find.text('Welcome to Gokko'), findsOneWidget);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );

    testWidgets(
      'lays out at the narrowest desktop window',
      (tester) async {
        // The native Windows window can be resized to 720 logical pixels.
        await pumpLocalized(
          tester,
          const DesktopScope(isDesktop: true, child: OnboardingScreen()),
          locale: const Locale('en'),
          surfaceSize: const Size(720, 600),
        );

        expect(find.byType(OnboardingDesktopWizard), findsOneWidget);
        await tester.tap(find.text('Next'));
        await settleRoute(tester);
        expect(find.byType(OnboardingDesktopWizard), findsOneWidget);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );
  });

  group('catalog explainer', () {
    testWidgets('opens as a desktop window and pages through', (tester) async {
      await pumpDesktop(
        tester,
        Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const ValueKey('open'),
              onPressed: () => unawaited(showCatalogOnboarding(context)),
              child: const Text('open'),
            ),
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('open')));
      await settleRoute(tester);

      expect(find.byType(GlazeSheetWindow), findsOneWidget);
      expect(find.byType(GlazeStepperSheet), findsOneWidget);
      expect(find.text('Characters from across the web'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
    });
  });
}

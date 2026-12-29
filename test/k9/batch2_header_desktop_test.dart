import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/catalog/widgets/third_party_providers_screen.dart';
import 'package:glaze_flutter/shared/shell/desktop/desktop_layout_provider.dart';
import 'package:glaze_flutter/shared/shell/shell_header_pills.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_scaffold.dart';

import '../helpers/live_chat_fixture.dart' show loadGoldenFonts;
import '../helpers/pump_glaze_app.dart';
import '../helpers/test_container.dart';

final _capture = Platform.environment['K9_PREVIEWS'] == '1';

Future<void> _capturePreview(String name) async {
  if (_capture) {
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/$name.png'),
    );
  }
}

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    if (_capture) await loadGoldenFonts();
  });

  group('K9B Batch 2 — Desktop breakpoint consistency', () {
    for (final platform in [
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    ]) {
      test('keeps desktop layout down to 720px on $platform', () {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        expect(isDesktopViewportSize(const Size(720, 560)), isTrue);
        expect(isDesktopViewportSize(const Size(750, 560)), isTrue);
        expect(isDesktopViewportSize(const Size(719, 560)), isFalse);
      });
    }

    test('gives a tablet the desktop layout only in landscape', () {
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(isDesktopViewportSize(const Size(1024, 768)), isTrue);
        expect(isDesktopViewportSize(const Size(768, 1024)), isFalse);
        expect(isDesktopViewportSize(const Size(915, 412)), isFalse);
      }
    });
  });

  group('K9B Batch 2 — Header consistency & desktop brand suppression', () {
    testWidgets(
      'MenuScreen and Appearance use flat headers on Android 412dp (Dark & Light)',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final container = makeContainer(db);
        addTearDown(() async {
          container.dispose();
          await db.close();
        });
        await tester.binding.setSurfaceSize(const Size(412, 840));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await pumpGlazeApp(
          tester,
          container: container,
          prefsSeed: const {
            'hideBuildWatermark': true,
            'gz_force_mobile_layout': true,
          },
        );
        container.read(routerProvider).go('/settings');
        await pumpNavigation(tester);

        final morePills = tester.widget<ShellHeaderPills>(
          find.byType(ShellHeaderPills),
        );
        expect(morePills.config.flat, isTrue);
        expect(find.byType(ShellBrandMark), findsNothing);
        await _capturePreview('more-412-dark-after');

        await tester.runAsync(
          () => container
              .read(themeProvider.notifier)
              .setThemeMode(kThemeModeLight),
        );
        await pumpNavigation(tester);
        await tester.pump(const Duration(milliseconds: 500));
        await _capturePreview('more-412-light-after');

        container.read(routerProvider).go('/settings/appearance');
        await pumpNavigation(tester);

        final appearancePills = tester.widget<ShellHeaderPills>(
          find.byType(ShellHeaderPills),
        );
        expect(appearancePills.config.flat, isTrue);
        await _capturePreview('appearance-412-light-after');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );

    testWidgets(
      'Desktop More (1280px Light & 720px Narrow Dark) has single brand mark and flat header',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final container = makeContainer(db);
        addTearDown(() async {
          container.dispose();
          await db.close();
        });
        await tester.binding.setSurfaceSize(const Size(1280, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await pumpGlazeApp(
          tester,
          container: container,
          prefsSeed: const {
            'hideBuildWatermark': true,
            'gz_force_mobile_layout': false,
          },
        );
        container.read(routerProvider).go('/settings');
        await pumpNavigation(tester);

        // Only the sidebar shows the brand mark, never the page header.
        expect(find.byType(ShellBrandMark), findsOneWidget);
        expect(find.byType(ShellHeaderPills), findsNothing);

        await tester.runAsync(
          () => container
              .read(themeProvider.notifier)
              .setThemeMode(kThemeModeLight),
        );
        await pumpNavigation(tester);
        await tester.pump(const Duration(milliseconds: 500));
        await _capturePreview('more-1280-light-after');

        await tester.runAsync(
          () => container
              .read(themeProvider.notifier)
              .setThemeMode(kThemeModeDark),
        );
        await tester.binding.setSurfaceSize(const Size(720, 560));
        await pumpNavigation(tester);
        await tester.pump(const Duration(milliseconds: 500));
        // The sidebar folds to icons here, with no room for the mark.
        expect(find.byType(ShellBrandMark), findsNothing);
        await _capturePreview('more-720-narrow-desktop-after');

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );

    for (final width in [320.0, 412.0]) {
      testWidgets(
        'ThirdPartyProvidersScreen uses flat GlazeAppBar and no section strip at ${width.toInt()}dp',
        (tester) async {
          final db = AppDatabase.forTesting(NativeDatabase.memory());
          final container = makeContainer(db);
          addTearDown(() async {
            container.dispose();
            await tester.runAsync(db.close);
          });
          await tester.binding.setSurfaceSize(Size(width, 720));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          final base = AppTheme.dark(kGlazeDefault);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: _capture
                    ? base.copyWith(
                        textTheme: base.textTheme.apply(fontFamily: 'Roboto'),
                      )
                    : base,
                home: ColoredBox(
                  color: base.colorScheme.surface,
                  child: const DesktopScope(
                    isDesktop: false,
                    child: ThirdPartyProvidersScreen(),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          final appBar = tester.widget<GlazeAppBar>(find.byType(GlazeAppBar));
          expect(appBar.flat, isTrue);
          expect(find.byType(ShaderMask), findsNothing);
          // The flat header has no fill, so rows must not scroll under it.
          expect(
            tester.getTopLeft(find.byType(Scrollable).first).dy,
            greaterThanOrEqualTo(
              tester.getBottomLeft(find.byType(GlazeAppBar)).dy,
            ),
          );

          await _capturePreview('providers-${width.toInt()}-dark-after');
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  });
}

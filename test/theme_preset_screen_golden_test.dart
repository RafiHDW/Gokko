import 'dart:io';

import 'package:drift/native.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/menu/menu_screen.dart';
import 'package:glaze_flutter/features/settings/theme_preset_screen.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/pump_glaze_app.dart';
import 'helpers/test_container.dart';

/// Renders the theme preset list — at rest and scrolled under the header and
/// the tab strip — to PNG.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/theme_preset_screen_golden_test.dart
Future<ByteData> _font(String path) async =>
    ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer);

Future<void> _loadFonts() async {
  final icons = FontLoader('MaterialIcons')
    ..addFont(
      _font(
        '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/fl/flutter'}'
        '/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ),
    );
  await icons.load();
  // The existing navigation labels still specify Neue Montreal.
  await (FontLoader('NeueMontreal')
        ..addFont(_font('assets/fonts/neue-montreal/NeueMontreal-Regular.otf'))
        ..addFont(_font('assets/fonts/neue-montreal/NeueMontreal-Medium.otf'))
        ..addFont(_font('assets/fonts/neue-montreal/NeueMontreal-Bold.otf')))
      .load();
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/fl/flutter'}'
      '/bin/cache/artifacts/material_fonts';
  await (FontLoader('Roboto')
        ..addFont(_font('$fonts/Roboto-Regular.ttf'))
        ..addFont(_font('$fonts/Roboto-Medium.ttf'))
        ..addFont(_font('$fonts/Roboto-Bold.ttf')))
      .load();
}

final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await EasyLocalization.ensureInitialized();
    if (_runGoldens) await _loadFonts();
  });

  Future<ProviderContainer> pumpAppearance(
    WidgetTester tester,
    Size size,
  ) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = makeContainer(db);
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await pumpGlazeApp(
      tester,
      container: container,
      prefsSeed: {'hideBuildWatermark': true},
    );

    container.read(routerProvider).go('/settings/appearance');
    await pumpNavigation(tester);
    return container;
  }

  testWidgets(
    'Appearance restores Glaze after a custom accent and Material You',
    (tester) async {
      final container = await pumpAppearance(tester, const Size(360, 740));
      await tester.tap(find.bySemanticsLabel('Asagi · #4CC3BD'));
      await tester.pump();
      await pumpNavigation(tester);
      expect(container.read(themeProvider).activePreset.accentColor, '#4CC3BD');
      await tester.tap(find.text('Yamabuki'));
      await pumpNavigation(tester);
      await tester.tap(find.text('Pure black dark mode'));
      await pumpNavigation(tester);
      await tester.drag(find.byType(ListView).first, const Offset(0, -240));
      await pumpNavigation(tester);
      await tester.tap(find.text('Material You'));
      await pumpNavigation(tester);
      expect(container.read(themeProvider).activePreset.isMaterialYou, isTrue);
      await tester.tap(find.text('Material You'));
      await pumpNavigation(tester);
      expect(
        container.read(themeProvider).activePreset,
        kGlazeDefault.copyWith(pureBlack: false),
      );
      await tester.pump();
    },
  );

  testWidgets('back from Appearance returns to More', (tester) async {
    final container = await pumpAppearance(tester, const Size(360, 740));
    container.read(routerProvider).go('/settings');
    await pumpNavigation(tester);
    final row = find.descendant(
      of: find.byType(MenuScreen),
      matching: find.text('Appearance'),
    );
    await tester.ensureVisible(row);
    await tester.pump();
    await tester.tap(row);
    await pumpNavigation(tester);
    expect(find.byType(ThemePresetScreen), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).last);
    await pumpNavigation(tester);
    expect(find.byType(ThemePresetScreen), findsNothing);
    expect(find.byType(MenuScreen), findsOneWidget);
  });

  testWidgets('Appearance at rest', (tester) async {
    await pumpAppearance(tester, const Size(412, 740));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/theme_presets_rest.png'),
    );
  }, skip: !_runGoldens);

  testWidgets('Glaze charcoal preview', (tester) async {
    await pumpAppearance(tester, const Size(412, 740));
    await tester.tap(find.text('Pure black dark mode'));
    await pumpNavigation(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/theme_presets_charcoal.png'),
    );
  }, skip: !_runGoldens);

  testWidgets('Light appearance scrolled under the header', (tester) async {
    final container = await pumpAppearance(tester, const Size(412, 440));
    await tester.tap(find.text('Light').first);
    await pumpNavigation(tester);
    expect(container.read(themeProvider).effectiveThemeMode, kThemeModeLight);
    await tester.drag(find.byType(ListView).first, const Offset(0, -155));
    await tester.pump(const Duration(milliseconds: 300));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/theme_presets_scrolled.png'),
    );
  }, skip: !_runGoldens);
}

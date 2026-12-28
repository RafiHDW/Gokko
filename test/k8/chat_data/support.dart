import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/constants/app_languages.dart';
import 'package:glaze_flutter/shared/theme/app_theme.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';

import '../../helpers/live_chat_fixture.dart' show loadGoldenFonts;

final previewsOn = Platform.environment['K8_PREVIEWS'] == '1';

/// Exercise the shipped translations in the integration suite.
class _Strings extends AssetLoader {
  const _Strings();

  static Map<String, dynamic> read(String path) =>
      jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

  @override
  Future<Map<String, dynamic>?> load(String path, Locale locale) async => {
    ...read('$path/${locale.languageCode}.json'),
  };
}

Future<void> setUpK8() async {
  SharedPreferences.setMockInitialValues({});
  EasyLocalization.logger.enableBuildModes = [];
  await EasyLocalization.ensureInitialized();
  // Always, not only for previews: the test font is twice as wide, and a row
  // the phone shows would sit off screen here.
  await loadGoldenFonts();
}

/// The pages the previews and layout checks run at: a small phone, a common
/// phone, a desktop window.
const k8Sizes = [Size(320, 640), Size(412, 840), Size(1280, 800)];

Future<void> pumpK8(
  WidgetTester tester,
  Widget home, {
  List<Override> overrides = const [],
  Size size = const Size(412, 840),
  double textScale = 1,
  Brightness brightness = Brightness.dark,
  Locale locale = const Locale('en'),
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  const preset = kGlazeDefault;
  await tester.runAsync(() async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides,
        child: EasyLocalization(
          supportedLocales: appLocales,
          path: 'assets/translations',
          assetLoader: const _Strings(),
          fallbackLocale: const Locale('en'),
          startLocale: locale,
          saveLocale: false,
          child: Builder(
            builder: (context) => MaterialApp(
              debugShowCheckedModeBanner: false,
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              theme: brightness == Brightness.dark
                  ? AppTheme.dark(preset, fontFamily: 'Roboto')
                  : AppTheme.light(preset, fontFamily: 'Roboto'),
              builder: (context, child) => MediaQuery.withClampedTextScaling(
                minScaleFactor: textScale,
                maxScaleFactor: textScale,
                child: child!,
              ),
              home: home,
            ),
          ),
        ),
      ),
    );
    await settleK8(tester);
  });
}

/// Lets real IO, sheets and header measurement finish. Not pumpAndSettle:
/// the noise texture repaints forever.
Future<void> settleK8(WidgetTester tester) async {
  // One pump per hop of an IO chain begun by a tap: a save is many hops.
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 8));
    await tester.pump(const Duration(milliseconds: 25));
  }
}

Future<void> settle(WidgetTester tester) =>
    tester.runAsync(() => settleK8(tester));

/// Takes the page down in real time, so work it still had in flight ends
/// before the database under it closes.
Future<void> closeK8(WidgetTester tester) => tester.runAsync(() async {
  await tester.pumpWidget(const SizedBox());
  await settleK8(tester);
});

/// Waits in real time, up to [timeout], for [finder] to match. [settleK8]
/// spends a fixed budget; under a loaded full suite real IO (a plugin library
/// read, a prompt build) can outlast it. A finder that never matches still
/// fails at the caller.
Future<void> waitFor(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  if (finder.evaluate().isNotEmpty) return;
  final clock = Stopwatch()..start();
  await tester.runAsync(() async {
    while (finder.evaluate().isEmpty && clock.elapsed < timeout) {
      await Future<void>.delayed(const Duration(milliseconds: 8));
      await tester.pump(const Duration(milliseconds: 25));
    }
  });
}

Future<void> tapText(WidgetTester tester, String text) async {
  await waitFor(tester, find.text(text));
  await tester.ensureVisible(find.text(text).last);
  await tester.pump();
  await tester.tap(find.text(text).last);
  await settle(tester);
}

Future<void> preview(String name) async {
  if (!previewsOn) return;
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('../../../build/k8-chat-data/$name.png'),
  );
}

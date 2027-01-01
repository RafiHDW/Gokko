import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_model_sheet.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/pump_glaze_app.dart';
import 'helpers/setup_fixture.dart';

// GLAZE_GOLDENS=1 flutter test --update-goldens test/model_limits_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

Future<ByteData> _font(String path) async =>
    ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer);

Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}'
      '/bin/cache/artifacts/material_fonts';
  await (FontLoader(
    'MaterialIcons',
  )..addFont(_font('$fonts/MaterialIcons-Regular.otf'))).load();
  for (final family in const ['Roboto', 'Segoe UI']) {
    final loader = FontLoader(family);
    for (final weight in const ['Regular', 'Medium', 'Bold']) {
      loader.addFont(_font('$fonts/Roboto-$weight.ttf'));
    }
    await loader.load();
  }
}

/// The model picker with what is left today, beside the same picker for a
/// provider that says nothing.
void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await _loadFonts();
  });

  final reset = DateTime(2027, 1, 2, 7).toUtc().toIso8601String();
  Map<String, Object> left(int remaining, String group, int ofGroup) => {
    'remaining': remaining,
    'limit': 50,
    'reset_at': reset,
    'group': {'name': group, 'remaining': ofGroup, 'limit': 150},
  };
  final daily = <String, Object>{
    'harbour-mini': left(38, 'Evening', 138),
    'harbour-large': left(0, 'Evening', 138),
    'harbour-vision': {'remaining': 1200, 'limit': 5000, 'reset_at': reset},
    'night-harbour-of-the-very-long-name-3.1-pro-preview-20270101': left(
      50,
      'Evening',
      138,
    ),
  };

  for (final (name, size, desktop, mode, scale) in const [
    ('phone_dark', Size(390, 844), false, kThemeModeDark, 1.0),
    ('phone_light', Size(390, 844), false, kThemeModeLight, 1.0),
    ('phone_large_text', Size(390, 844), false, kThemeModeDark, 1.6),
    ('desktop_dark', Size(1440, 900), true, kThemeModeDark, 1.0),
    ('desktop_light', Size(1440, 900), true, kThemeModeLight, 1.0),
  ]) {
    testWidgets(
      'model limits, $name',
      (tester) async {
        final transport = FakeTransport()
          ..models = [...daily.keys, 'harbour-classic'];
        final app = setupApp(tester, transport);
        await app.connections(const <ApiConfig>[harbour, quill]);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearAllTestValues);
        await app.open(size: size, desktop: desktop, location: '/setup');
        await tester.runAsync(
          () => app.container.read(themeProvider.notifier).setThemeMode(mode),
        );
        for (final (what, limits) in [
          ('plain', const <String, Object>{}),
          ('limits', daily),
          (
            'no_limit',
            {
              for (final model in daily.keys) model: const {'unlimited': true},
            },
          ),
        ]) {
          if (what != 'limits' && !name.startsWith('phone_dark')) continue;
          transport.daily = limits;
          showChatModelSheet(
            app.container
                .read(routerProvider)
                .routerDelegate
                .navigatorKey
                .currentContext!,
            onEditConnection: () {},
          ).ignore();
          await app.settle();
          await app.settle();
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/model_limits_${name}_$what.png'),
          );
          await app.back();
        }
        await app.finish();
      },
      skip: !_runGoldens,
      variant: TargetPlatformVariant.only(
        desktop ? TargetPlatform.windows : TargetPlatform.android,
      ),
    );
  }
}

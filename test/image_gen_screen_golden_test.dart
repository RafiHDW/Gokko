import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_screen.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_settings.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/menu/menu_screen.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';
import 'helpers/setup_fixture.dart';

/// Renders the Pictures page to PNG for design review, next to the Connection
/// page it takes its look from (`setup_golden_test.dart`).
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens \
///     test/image_gen_screen_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

const _phone = Size(390, 844);
const _desktop = Size(1440, 900);

Future<ByteData> _font(String path) async =>
    ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer);

Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/fl/flutter'}'
      '/bin/cache/artifacts/material_fonts';
  await (FontLoader(
    'MaterialIcons',
  )..addFont(_font('$fonts/MaterialIcons-Regular.otf'))).load();
  await (FontLoader('Roboto')
        ..addFont(_font('$fonts/Roboto-Regular.ttf'))
        ..addFont(_font('$fonts/Roboto-Medium.ttf'))
        ..addFont(_font('$fonts/Roboto-Bold.ttf')))
      .load();
  await (FontLoader('NeueMontreal')
        ..addFont(_font('assets/fonts/neue-montreal/NeueMontreal-Regular.otf'))
        ..addFont(_font('assets/fonts/neue-montreal/NeueMontreal-Medium.otf'))
        ..addFont(_font('assets/fonts/neue-montreal/NeueMontreal-Bold.otf')))
      .load();
}

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await _loadFonts();
  });

  ImageGenSettings swarm(String model) => ImageGenSettings(
    backgrounds: model.isNotEmpty,
  ).connecting(ImageConnection.of(ImageService.swarm).copyWith(model: model));

  ImageGenSettings online(
    ImageService service, {
    String key = 'sk-not-a-real-key',
    String? model,
    String? endpoint,
  }) => ImageGenSettings(service: service, replyPictures: true).connecting(
    ImageConnection.of(
      service,
    ).copyWith(key: key, model: model, endpoint: endpoint),
  );

  Future<LibraryFixture> openPictures(
    WidgetTester tester, {
    required String mode,
    Size size = _phone,
    ImageGenSettings? settings,
  }) async {
    final shown = settings ?? swarm('anima/turbo.safetensors');
    final app = setupApp(tester, FakeTransport());
    await app.connections([harbour]);
    await app.open(
      size: size,
      pixelRatio: size == _phone ? 2 : 1,
      location: '/settings',
      prefs: {
        ImageGenSettingsNotifier.settingsKey: jsonEncode(shown.toJson()),
        for (final connection in shown.connections.values)
          connection.service.keyPref: connection.key,
      },
    );
    await tester.runAsync(
      () => app.container.read(themeProvider.notifier).setThemeMode(mode),
    );
    await app.settle();
    unawaited(openImageGenScreen(tester.element(find.byType(MenuScreen))));
    await app.settle();
    return app;
  }

  Future<void> shoot(String name) => expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/image_gen_$name.png'),
  );

  for (final mode in ['dark', 'light']) {
    testWidgets('phone, $mode', (tester) async {
      final app = await openPictures(tester, mode: mode);
      await shoot('phone_$mode');

      final page = find.descendant(
        of: find.byType(ImageGenScreen),
        matching: find.byType(ListView),
      );
      await tester.drag(page, const Offset(0, -2000));
      await app.settle();
      await tester.tap(find.text('Advanced'));
      await app.settle();
      await tester.drag(page, const Offset(0, -500));
      await app.settle();
      await shoot('phone_${mode}_advanced');
      await tester.drag(page, const Offset(0, -2000));
      await app.settle();
      await shoot('phone_${mode}_end');
      await app.finish();
    }, skip: !_runGoldens);

    testWidgets('desktop, $mode', (tester) async {
      final app = await openPictures(tester, mode: mode, size: _desktop);
      await shoot('desktop_$mode');
      await app.finish();
    }, skip: !_runGoldens);
  }

  for (final mode in ['dark', 'light']) {
    testWidgets('online, $mode', (tester) async {
      final settings = online(ImageService.gemini);
      final app = await openPictures(tester, mode: mode, settings: settings);
      await shoot('online_$mode');
      final page = find.descendant(
        of: find.byType(ImageGenScreen),
        matching: find.byType(ListView),
      );
      await tester.drag(page, const Offset(0, -2000));
      await app.settle();
      await tester.tap(find.text('Advanced'));
      await app.settle();
      await tester.drag(page, const Offset(0, -2000));
      await app.settle();
      await shoot('online_${mode}_end');
      await app.finish();
    }, skip: !_runGoldens);

    testWidgets('online desktop, $mode', (tester) async {
      final app = await openPictures(
        tester,
        mode: mode,
        size: _desktop,
        settings: online(ImageService.gemini),
      );
      await shoot('online_desktop_$mode');
      await app.finish();
    }, skip: !_runGoldens);

    testWidgets('services, $mode', (tester) async {
      final app = await openPictures(tester, mode: mode);
      await tester.tap(find.text('Drawn by'));
      await app.settle();
      await shoot('services_$mode');
      await app.finish();
    }, skip: !_runGoldens);
  }

  const long =
      'illustrious/community-merges/a-very-long-model-name-that-nobody-'
      'shortened-v14-final-fp16.safetensors';
  final states = {
    'no_model': swarm(''),
    'long_model': swarm(long),
    'no_key': online(ImageService.openai, key: ''),
    'mirrors': online(ImageService.routMy),
    'novelai': online(ImageService.novelAi),
    'a1111':
        const ImageGenSettings(
          service: ImageService.a1111,
          backgrounds: true,
        ).connecting(
          ImageConnection.of(
            ImageService.a1111,
          ).copyWith(model: 'illustrious-xl.safetensors [1a2b3c4d5e]'),
        ),
    'custom': online(
      ImageService.custom,
      endpoint: 'http://127.0.0.1:1',
      model: long,
    ),
  };
  for (final MapEntry(key: name, value: settings) in states.entries) {
    testWidgets('phone, $name', (tester) async {
      final app = await openPictures(tester, mode: 'dark', settings: settings);
      await shoot('phone_$name');
      await app.finish();
    }, skip: !_runGoldens);
  }

  testWidgets('phone, a model with only a negative prompt', (tester) async {
    final app = await openPictures(
      tester,
      mode: 'dark',
      settings: online(ImageService.naistera, model: 'novelai-v5'),
    );
    final page = find.descendant(
      of: find.byType(ImageGenScreen),
      matching: find.byType(ListView),
    );
    await tester.drag(page, const Offset(0, -2000));
    await app.settle();
    await tester.tap(find.text('Advanced'));
    await app.settle();
    await tester.drag(page, const Offset(0, -2000));
    await app.settle();
    await shoot('phone_negative');
    await app.finish();
  }, skip: !_runGoldens);

  for (final (mode, workflow) in [('dark', ''), ('light', '{}')]) {
    testWidgets('phone, comfyui, $mode', (tester) async {
      final app = await openPictures(
        tester,
        mode: mode,
        settings: const ImageGenSettings(service: ImageService.comfy)
            .connecting(
              ImageConnection.of(
                ImageService.comfy,
              ).copyWith(model: 'anima.safetensors', workflow: workflow),
            ),
      );
      await shoot('phone_comfy_$mode');
      final page = find.descendant(
        of: find.byType(ImageGenScreen),
        matching: find.byType(ListView),
      );
      await tester.drag(page, const Offset(0, -2000));
      await app.settle();
      await tester.tap(find.text('Advanced'));
      await app.settle();
      await tester.drag(page, const Offset(0, -500));
      await app.settle();
      await shoot('phone_comfy_${mode}_advanced');
      await tester.tap(find.text('Workflow'));
      await app.settle();
      await shoot('phone_comfy_${mode}_workflow');
      await app.finish();
    }, skip: !_runGoldens);
  }

  testWidgets('phone, an error', (tester) async {
    final app = await openPictures(
      tester,
      mode: 'dark',
      settings: states['custom'],
    );
    final list = find.byTooltip('Select a model');
    await tester.ensureVisible(list);
    await app.settle();
    await tester.tap(list);
    await app.settle();
    await shoot('phone_error');
    await app.finish();
  }, skip: !_runGoldens);
}

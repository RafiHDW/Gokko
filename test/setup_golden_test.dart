import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/preset_folder_provider.dart';
import 'package:glaze_flutter/core/models/preset_folder.dart';
import 'package:glaze_flutter/features/settings/api_settings_screen.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';
import 'helpers/setup_fixture.dart';

/// Renders Setup with made-up presets and connections, on a phone and in the
/// desktop window, to PNG for design review.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/setup_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

Future<ByteData> _font(String path) async =>
    ByteData.view(Uint8List.fromList(File(path).readAsBytesSync()).buffer);

/// The system fonts the default theme falls to on Android and Windows, both
/// drawn with the Roboto that ships with Flutter.
Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}'
      '/bin/cache/artifacts/material_fonts';
  await (FontLoader(
    'MaterialIcons',
  )..addFont(_font('$fonts/MaterialIcons-Regular.otf'))).load();
  for (final family in const ['Roboto', 'Segoe UI', 'monospace']) {
    final loader = FontLoader(family);
    for (final weight in const ['Regular', 'Medium', 'Bold']) {
      loader.addFont(_font('$fonts/Roboto-$weight.ttf'));
    }
    await loader.load();
  }
}

const _presets = [
  'Harbour nights',
  'Slow burn, third person',
  'The Very Long Preset Name Somebody Typed Without Ever Stopping for Breath',
  'Concise',
  'Adventure with dice',
];

Future<(LibraryFixture, FakeTransport)> _setup(WidgetTester tester) async {
  final transport = FakeTransport();
  final app = setupApp(tester, transport);
  await app.presets(_presets);
  await app.connections();
  await tester.runAsync(() async {
    final folders = app.container.read(presetFolderRepoProvider);
    final folder = await folders.create(name: 'Favourites');
    await folders.addMember(folder.id, 'p3', PresetKind.normal);
  });
  return (app, transport);
}

Future<void> _shoot(LibraryFixture app, String name) async {
  await app.settle();
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/setup_$name.png'),
  );
}

Future<void> _go(LibraryFixture app, String section) async {
  app.container.read(routerProvider).go('/setup?section=$section');
  await app.settle();
}

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await _loadFonts();
  });

  testWidgets('phone', (tester) async {
    final (app, transport) = await _setup(tester);
    await app.open(pixelRatio: 2, location: '/setup');
    await _shoot(app, 'phone_presets');
    await app.tap(find.text('Adventure with dice'));
    await _shoot(app, 'phone_presets_active');
    await tester.longPress(find.text('Harbour nights'));
    await _shoot(app, 'phone_presets_selecting');
    await app.back();
    // The folder's own menu comes first.
    await app.tap(find.byIcon(Icons.more_vert_rounded).at(1));
    await app.tap(find.text('Edit'));
    await _shoot(app, 'phone_preset_editor');
    await app.back();

    await _go(app, 'api');
    await _shoot(app, 'phone_api');
    await app.tap(find.text('Harbour').first);
    await _shoot(app, 'phone_connections');
    await app.back();
    transport.error = StateError('The server refused the connection');
    await app.tap(find.text('Test connection'));
    await _shoot(app, 'phone_api_failed');
    await app.tap(find.text('Agents'));
    await _shoot(app, 'phone_agents');

    transport.error = null;
    await _go(app, 'models');
    await _shoot(app, 'phone_models_idle');
    transport.gate = Completer();
    await tester.tap(find.text('Fetch models'));
    await _shoot(app, 'phone_models_loading');
    transport.gate!.complete();
    await app.settle();
    await _shoot(app, 'phone_models');

    // The same form as chat opens it.
    unawaited(
      showApiSettingsSheet(tester.element(find.byType(ApiSettingsScreen))),
    );
    await app.settle();
    await _shoot(app, 'phone_api_sheet');
    await app.back();
    await app.finish();
  }, skip: !_runGoldens);

  testWidgets('phone empty, narrow and large text', (tester) async {
    final app = setupApp(tester, FakeTransport());
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await app.open(
      size: const Size(320, 780),
      pixelRatio: 2,
      location: '/setup?section=api',
    );
    await _shoot(app, 'narrow_api_empty');
    await app.finish();
  }, skip: !_runGoldens);

  testWidgets('narrow with large text', (tester) async {
    final (app, _) = await _setup(tester);
    await app.connections([
      harbour.copyWith(name: 'A connection with an unreasonably long name'),
    ]);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await app.open(
      size: const Size(320, 780),
      pixelRatio: 2,
      location: '/setup',
    );
    await _shoot(app, 'narrow_presets');
    await _go(app, 'api');
    await _shoot(app, 'narrow_api');
    await _go(app, 'models');
    await tester.ensureVisible(find.text('Fetch models'));
    await app.settle();
    await app.tap(find.text('Fetch models'));
    await _shoot(app, 'narrow_models');
    await app.finish();
  }, skip: !_runGoldens);

  testWidgets(
    'windows',
    (tester) async {
      final (app, _) = await _setup(tester);
      await app.open(
        size: const Size(1440, 900),
        desktop: true,
        location: '/setup',
      );
      await app.tap(find.text('Adventure with dice'));
      await _shoot(app, 'windows_presets');
      await _go(app, 'api');
      await _shoot(app, 'windows_api');
      await _go(app, 'models');
      await app.tap(find.text('Fetch models'));
      await _shoot(app, 'windows_models');
      await app.finish();
    },
    skip: !_runGoldens,
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

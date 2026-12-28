import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_screen.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_settings.dart';
import 'package:glaze_flutter/features/image_gen/services/image_gen_service.dart';
import 'package:glaze_flutter/features/image_gen/services/swarm_client.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';

import 'helpers/pump_localized.dart';

class _Swarm extends SwarmClient {
  _Swarm(this.models);

  final List<String>? models;

  @override
  Future<List<String>> listModels(ImageGenSettings settings) async =>
      models ?? (throw const SwarmException('Sign in first'));
}

void main() {
  Future<ImageGenSettings> Function() pump(
    WidgetTester tester,
    List<String>? models,
  ) {
    return () async {
      await pumpLocalized(
        tester,
        const ImageGenScreen(),
        locale: const Locale('en'),
        surfaceSize: const Size(412, 1500),
        overrides: [swarmClientProvider.overrideWithValue(_Swarm(models))],
      );
      await tester.pump(const Duration(milliseconds: 500));
      return ProviderScope.containerOf(
        tester.element(find.byType(ImageGenScreen)),
      ).read(imageGenSettingsProvider.future);
    };
  }

  ImageGenSettings settings(WidgetTester tester) => ProviderScope.containerOf(
    tester.element(find.byType(ImageGenScreen)),
  ).read(imageGenSettingsProvider).requireValue;

  Future<void> settle(WidgetTester tester) async {
    // The settings load outside the test's clock, so let real time pass too.
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('drawing can be switched on once a model is picked', (
    tester,
  ) async {
    await pump(tester, ['anima/turbo.safetensors'])();
    await tester.tap(find.byType(Switch).first);
    await settle(tester);
    expect(settings(tester).backgrounds, isFalse);
    expect(find.text('Pick a model first.'), findsOneWidget);
    GlazeToast.hide();

    await tester.tap(find.text('Pick a model'));
    await settle(tester);
    await tester.tap(find.text('anima/turbo'));
    await settle(tester);
    expect(settings(tester).model, 'anima/turbo.safetensors');

    await tester.tap(find.byType(Switch).first);
    await settle(tester);
    expect(settings(tester).backgrounds, isTrue);
    expect(settings(tester).replyPictures, isFalse);
  });

  testWidgets('says why there is no model list', (tester) async {
    await pump(tester, null)();
    await tester.tap(find.text('Pick a model'));
    await settle(tester);
    expect(find.text('Sign in first'), findsOneWidget);
    GlazeToast.hide();
    await settle(tester);
  });
}

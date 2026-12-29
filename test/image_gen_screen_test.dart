import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_screen.dart';
import 'package:glaze_flutter/features/image_gen/image_gen_settings.dart';
import 'package:glaze_flutter/features/image_gen/image_connection.dart';
import 'package:glaze_flutter/features/image_gen/image_service.dart';
import 'package:glaze_flutter/features/image_gen/services/clients/image_client.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';
import 'package:glaze_flutter/shared/widgets/menu_group.dart';

import 'helpers/pump_localized.dart';

class _Client extends Fake implements ImageClient {
  _Client(this.models);

  final List<String>? models;

  @override
  Future<List<ImageModel>> listModels() async => [
    for (final id
        in models ?? (throw const ImageServiceException('Sign in first')))
      (id: id, name: null),
  ];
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
        overrides: [
          imageClientProvider.overrideWithValue((_) => _Client(models)),
        ],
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
    expect(settings(tester).connection.model, 'anima/turbo.safetensors');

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

  testWidgets('each service keeps its own key, address and model', (
    tester,
  ) async {
    await pump(tester, ['gpt-image-2'])();
    Future<void> choose(String service) async {
      await tester.tap(find.text('Drawn by'));
      await settle(tester);
      await tester.tap(find.text(service).last);
      await settle(tester);
    }

    Finder field(String label) => find.descendant(
      of: find.ancestor(
        of: find.text(label),
        matching: find.byType(MenuFieldItem),
      ),
      matching: find.byType(TextField),
    );

    await choose('OpenAI');
    expect(find.text('Address'), findsNothing);
    // It has a model from the start, and only wants a key.
    await tester.tap(find.byType(Switch).first);
    await settle(tester);
    expect(settings(tester).backgrounds, isFalse);
    expect(find.text('Enter an API key first.'), findsOneWidget);
    GlazeToast.hide();
    await tester.enterText(field('API Key'), 'sk-openai');
    await settle(tester);
    await tester.tap(find.byType(Switch).first);
    await settle(tester);
    expect(settings(tester).backgrounds, isTrue);
    expect(find.text("Keep the character's look"), findsOneWidget);

    await choose('Google AI Studio');
    expect(find.text('sk-openai'), findsNothing);
    expect(settings(tester).connection.key, isEmpty);
    expect(settings(tester).isReady, isFalse);
    expect(find.textContaining('Nothing is drawn until'), findsOneWidget);

    await choose('SwarmUI');
    expect(find.text('Address'), findsOneWidget);
    expect(find.text('API Key'), findsNothing);
    expect(find.text("Keep the character's look"), findsNothing);

    await choose('OpenAI');
    expect(settings(tester).connection.key, 'sk-openai');
    expect(
      settings(tester).connectionOf(ImageService.custom),
      isA<ImageConnection>().having((c) => c.key, 'key', isEmpty),
    );
  });

  testWidgets('a custom address takes a typed model and other words', (
    tester,
  ) async {
    await pump(tester, ['listed'])();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(ImageGenScreen)),
    );
    await tester.runAsync(
      () => container
          .read(imageGenSettingsProvider.notifier)
          .change((s) => s.copyWith(service: ImageService.custom)),
    );
    await settle(tester);
    await tester.tap(find.byTooltip('Select a model'));
    await settle(tester);
    expect(find.text('Enter the address first.'), findsOneWidget);
    GlazeToast.hide();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'http://127.0.0.1:9');
    await tester.enterText(fields.at(2), 'typed');
    await settle(tester);
    expect(settings(tester).connection.model, 'typed');
    expect(settings(tester).isReady, isTrue);

    await tester.tap(find.text('Works like'));
    await settle(tester);
    await tester.tap(find.text('Gemini'));
    await settle(tester);
    expect(settings(tester).connection.api, ImageApi.gemini);
    expect(settings(tester).connection.detail, '1K');

    await tester.tap(find.byTooltip('Select a model'));
    await settle(tester);
    await tester.tap(find.text('listed'));
    await settle(tester);
    expect(settings(tester).connection.model, 'listed');
    expect(find.text('listed'), findsOneWidget);
  });
}

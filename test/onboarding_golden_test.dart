import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/services/onboarding_service.dart';

import 'helpers/fake_chat_page.dart';
import 'helpers/live_chat_fixture.dart' show loadGoldenFonts;
import 'helpers/onboarding_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Renders first-run setup and the chat checklist, on a phone and in the
/// desktop window, to PNG for design review.
///
/// Run with:
///   GLAZE_GOLDENS=1 flutter test --update-goldens test/onboarding_golden_test.dart
final bool _runGoldens = Platform.environment['GLAZE_GOLDENS'] == '1';

final _windows = TargetPlatformVariant.only(TargetPlatform.windows);
final _android = TargetPlatformVariant.only(TargetPlatform.android);

const _models = [
  'openrouter/auto',
  'openrouter/free',
  'harbour/harbour-large',
  'harbour/harbour-mini',
  'harbour/a-very-long-model-name-nobody-ever-shortened-preview-2026-12-01',
  'quill/quill-2',
  'quill/quill-3',
  'quill/quill-3-fast',
  'wren/wren-1',
  'wren/wren-2',
];

void main() {
  setUpAll(() async {
    await initLocalizationOnce();
    if (_runGoldens) await loadGoldenFonts();
  });
  setUp(FakeChatPage.install);

  Future<void> shoot(OnboardingFixture f, String name) async {
    await f.app.settle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/onboarding_$name.png'),
    );
  }

  Future<void> walk(OnboardingFixture f, String prefix) async {
    f.providers.transport.models = _models;
    await shoot(f, '${prefix}_1_welcome');
    await f.tap('Next');
    await shoot(f, '${prefix}_2_look');
    await f.tap('Next');
    await shoot(f, '${prefix}_3_name');
    await f.type('name', 'Wren');
    await f.tapTo('Next', find.text('Connect an AI'));
    await shoot(f, '${prefix}_4_connect');
    await f.tap('OpenRouter');
    await shoot(f, '${prefix}_5_key');
    f.providers.status = 401;
    await f.type('credential', 'made-up');
    await shoot(f, '${prefix}_5_key_rejected');
    f.providers.offline = true;
    await f.type('credential', 'made-up-2');
    await shoot(f, '${prefix}_5_key_offline');
    f.providers
      ..offline = false
      ..status = 200;
    await f.type('credential', 'made-up-key');
    await shoot(f, '${prefix}_5_key_works');
    await f.tapTo('Connect', find.text('Who do you want to talk to?'));
    await shoot(f, '${prefix}_6_character');
    // One at a time: the list on screen reads between two writes.
    for (final (i, name) in const [
      'The Very Long Name Somebody Typed Without Ever Stopping',
      'Mirelle Vale',
    ].indexed) {
      await f.tester.runAsync(
        () => f.app.character('c$i', name: name, createdAt: i + 1),
      );
      await f.app.settle();
    }
    await shoot(f, '${prefix}_6_character_added');
    await f.app.back();
    await shoot(f, '${prefix}_7_connected');
    await f.app.finish();
  }

  for (final mode in const ['dark', 'light']) {
    Future<void> themed(OnboardingFixture f) async {
      if (mode == 'dark') return;
      await f.tap('Next');
      await f.tap('Light');
      await f.app.back();
    }

    testWidgets('phone $mode', (tester) async {
      final f = OnboardingFixture.create(tester);
      await f.open(pixelRatio: 2);
      await themed(f);
      await walk(f, 'phone_$mode');
    }, skip: !_runGoldens);

    testWidgets(
      'desktop $mode',
      (tester) async {
        final f = OnboardingFixture.create(tester);
        await f.open(size: const Size(1440, 900), desktop: true);
        await themed(f);
        await walk(f, 'desktop_$mode');
      },
      skip: !_runGoldens,
      variant: _windows,
    );
  }

  testWidgets('narrow with large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final f = OnboardingFixture.create(tester);
    f.providers.transport.models = _models;
    await f.open(size: const Size(320, 640), pixelRatio: 2);
    await shoot(f, 'narrow_1_welcome');
    await f.toPersona();
    await shoot(f, 'narrow_3_name');
    await f.tapTo('Skip for now', find.text('Connect an AI'));
    await tester.ensureVisible(find.text('On my computer'));
    await f.tap('On my computer');
    await shoot(f, 'narrow_5_local');
    await f.app.finish();
  }, skip: !_runGoldens);

  // Last: a chat starts workers that do not survive into another test.
  for (final (name, size) in const [
    ('phone', Size(390, 844)),
    ('desktop', Size(1440, 900)),
  ]) {
    testWidgets(
      'checklist $name',
      (tester) async {
        final f = OnboardingFixture.create(tester);
        await tester.runAsync(
          () => f.app.character('c0', name: 'Mirelle Vale'),
        );
        await f.app.open(
          size: size,
          desktop: name == 'desktop',
          location: '/chat/c0',
          prefs: {kSetupChecklistKey: true},
        );
        await shoot(f, '${name}_8_checklist');
        await f.app.finish();
      },
      skip: !_runGoldens,
      variant: name == 'desktop' ? _windows : _android,
    );
  }
}

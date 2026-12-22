import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/onboarding/onboarding_screen.dart';

import 'character_library_fixture.dart';
import 'fake_providers.dart';

/// First-run setup over the whole app, with made-up providers.
class OnboardingFixture {
  OnboardingFixture._(this.app, this.providers);

  /// Setup over [app], which brings its own providers.
  OnboardingFixture.over(this.app) : providers = FakeProviders();

  static OnboardingFixture create(WidgetTester tester) {
    final providers = FakeProviders();
    return OnboardingFixture._(
      LibraryFixture.create(tester, overrides: providers.overrides),
      providers,
    );
  }

  final LibraryFixture app;
  final FakeProviders providers;
  WidgetTester get tester => app.tester;

  Future<void> open({
    Size size = const Size(390, 844),
    bool desktop = false,
    double pixelRatio = 1,
    Map<String, Object> prefs = const {},
  }) async {
    await app.open(
      size: size,
      desktop: desktop,
      pixelRatio: pixelRatio,
      prefs: {'onboarding_complete': false, 'setup_checklist': true, ...prefs},
    );
    await show();
  }

  /// Opens setup again, as the next launch would.
  Future<void> show() async {
    unawaited(
      app.container
          .read(routerProvider)
          .routerDelegate
          .navigatorKey
          .currentState!
          .push(
            MaterialPageRoute<void>(builder: (_) => const OnboardingScreen()),
          ),
    );
    await app.settle();
  }

  Future<void> tap(String text) => app.tap(find.text(text).last);

  /// Taps [text], which ends setup, and waits for the last of it to be saved.
  Future<void> leaveBy(String text) async {
    await tap(text);
    await _until(() => find.byType(OnboardingScreen).evaluate().isEmpty);
  }

  /// Taps [text], which saves something, and waits for [next] to show.
  Future<void> tapTo(String text, Finder next) async {
    await tap(text);
    await _until(() => next.evaluate().isNotEmpty);
  }

  Future<void> _until(bool Function() done) async {
    for (var i = 0; i < 10 && !done(); i++) {
      await app.settle();
    }
    expect(done(), isTrue);
  }

  Future<void> type(String field, String text) async {
    await tester.enterText(
      find.descendant(
        of: find.byKey(ValueKey('setup-$field')),
        matching: find.byType(EditableText),
        matchRoot: true,
      ),
      text,
    );
    // Past the pause before a key is checked.
    await tester.pump(const Duration(seconds: 1));
    await app.settle();
  }

  Future<void> toPersona() async {
    await tap('Next');
    await tap('Next');
  }

  Future<void> toConnect() async {
    await toPersona();
    await tap('Skip for now');
  }

  Future<List<Persona>> personas() async => (await tester.runAsync(
    () => app.container.read(personaRepoProvider).getAll(),
  ))!;

  Future<List<ApiConfig>> connections() async => (await tester.runAsync(
    () => app.container.read(apiConfigRepoProvider).getAll(),
  ))!;

  String get location => app.container
      .read(routerProvider)
      .routerDelegate
      .currentConfiguration
      .uri
      .toString();
}

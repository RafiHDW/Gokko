import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/services/onboarding_service.dart';
import 'package:glaze_flutter/features/chat/widgets/setup_checklist_card.dart';
import 'package:glaze_flutter/features/onboarding/onboarding_screen.dart';

import 'helpers/fake_chat_page.dart';
import 'helpers/onboarding_fixture.dart';
import 'helpers/pump_glaze_app.dart';

const _title = 'Finish setting up to get replies';

void main() {
  setUpAll(initLocalizationOnce);
  setUp(FakeChatPage.install);

  /// The card alone, over the app.
  Future<void> openCard(OnboardingFixture f, {bool checklist = true}) async {
    await f.app.open(prefs: {if (checklist) kSetupChecklistKey: true});
    unawaited(
      f.app.container
          .read(routerProvider)
          .routerDelegate
          .navigatorKey
          .currentState!
          .push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(
                body: SetupChecklistCard(chat: (charId: 'c0', sessionId: 's')),
              ),
            ),
          ),
    );
    await f.app.settle();
  }

  testWidgets('leaving the full form empty changes nothing', (tester) async {
    final f = OnboardingFixture.create(tester);
    await openCard(f);
    await f.tap('Connect');
    await tester.ensureVisible(find.text('Other'));
    await f.tap('Other');
    await f.app.back();
    await f.app.back();
    expect(find.byType(OnboardingScreen), findsNothing);
    expect(await f.connections(), isEmpty);
    expect(find.text(_title), findsOneWidget);
    await f.app.finish();
  });

  testWidgets('closing it is remembered', (tester) async {
    final f = OnboardingFixture.create(tester);
    await openCard(f);
    await f.app.tap(find.byTooltip('Close'));
    expect(find.text(_title), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(kSetupChecklistKey), isFalse);
    await f.app.finish();
  });

  testWidgets('existing users never see it', (tester) async {
    final f = OnboardingFixture.create(tester);
    await openCard(f, checklist: false);
    expect(find.byType(SetupChecklistCard), findsOneWidget);
    expect(find.text(_title), findsNothing);
    await f.app.finish();
  });

  // Last: a chat starts workers that do not survive into another test.
  testWidgets('both missing things can be fixed from the chat', (tester) async {
    final f = OnboardingFixture.create(tester);
    f.providers.transport.models = ['deepseek-flash'];
    await tester.runAsync(() => f.app.character('c0', name: 'Mirelle Vale'));
    await f.app.open(location: '/chat/c0', prefs: {kSetupChecklistKey: true});
    expect(find.text(_title), findsOneWidget);

    await f.tap('Add name');
    expect(find.byType(OnboardingScreen), findsOneWidget);
    await f.type('name', 'Wren');
    await f.leaveBy('Save');
    expect(find.text('Add name'), findsNothing);
    expect(find.text(_title), findsOneWidget);

    await f.tap('Connect');
    await f.tap('DeepSeek');
    await f.type('credential', 'made-up-key');
    await f.leaveBy('Connect');
    expect(find.text(_title), findsNothing);
    expect((await f.personas()).single.name, 'Wren');
    expect(await f.connections(), hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(kSetupChecklistKey), isFalse);
    expect(prefs.getString('onboarding_connection_id'), isNull);
    await f.app.finish();
  });
}

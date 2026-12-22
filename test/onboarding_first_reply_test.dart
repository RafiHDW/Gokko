import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/fake_chat_page.dart';
import 'helpers/fake_model_server.dart';
import 'helpers/onboarding_fixture.dart';
import 'helpers/pump_glaze_app.dart';

/// Setup against a model on this machine. In a file of its own: the app's
/// prompt workers do not survive the fake clock of an earlier test.
void main() {
  setUpAll(initLocalizationOnce);
  setUp(FakeChatPage.install);

  testWidgets('first launch to a streamed reply', (tester) async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    final server = (await tester.runAsync(FakeModelServer.start))!
      ..models = ['llama'];
    addTearDown(server.stop);
    // The app's own check and transports, against a server on this machine.
    final app = LibraryFixture.create(tester);
    final f = OnboardingFixture.over(app);
    await f.open();
    await f.toConnect();
    await f.tap('On my computer');
    await f.type('credential', server.endpoint);
    await app.settle();
    expect(find.text('Server found'), findsOneWidget);
    await f.tapTo('Connect', find.text('Who do you want to talk to?'));
    await tester.runAsync(() => app.character('c0', name: 'Mirelle Vale'));
    await app.settle();
    await f.leaveBy('Start chatting');
    expect(find.text('Finish setting up to get replies'), findsNothing);

    await tester.enterText(
      find.descendant(
        of: find.byType(ChatInputBar),
        matching: find.byType(TextField),
      ),
      'Good evening',
    );
    await app.settle();
    await app.tap(
      find.descendant(
        of: find.byType(ChatInputBar),
        matching: find.byIcon(Icons.send_rounded),
      ),
    );
    for (var i = 0; i < 60 && server.requests.isEmpty; i++) {
      await app.settle();
    }
    expect(server.requests.single['stream'], isTrue);
    expect(server.requests.single['model'], 'llama');
    server.write('The lamps ');
    await app.settle();
    server.write('are lit.');
    await tester.runAsync(server.finish);
    await app.settle();
    await app.settle();
    final sessions = (await tester.runAsync(
      () => app.container.read(chatRepoProvider).getByCharacterId('c0'),
    ))!;
    expect(sessions.single.messages.last.content, 'The lamps are lit.');
    await app.finish();
  });
}

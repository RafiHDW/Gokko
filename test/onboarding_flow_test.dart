import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/llm/transport/llm_protocol.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/services/onboarding_service.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/backup/backup_screen.dart';
import 'package:glaze_flutter/features/onboarding/onboarding_screen.dart';
import 'package:glaze_flutter/features/settings/api_settings_screen.dart';
import 'package:glaze_flutter/shared/theme/theme_preset.dart';
import 'package:glaze_flutter/shared/theme/theme_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_action_button.dart';

import 'helpers/fake_chat_page.dart';
import 'helpers/onboarding_fixture.dart';
import 'helpers/pump_glaze_app.dart';

const _key = 'made-up-key';

void main() {
  setUpAll(initLocalizationOnce);
  setUp(FakeChatPage.install);

  testWidgets('skipping everything still makes a persona', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.toConnect();
    await f.tap('Skip for now');
    await f.leaveBy('Skip for now');
    expect(f.location, '/characters');
    final persona = (await f.personas()).single;
    expect(persona.name, 'You');
    expect(f.app.container.read(activePersonaIdProvider), persona.id);
    expect(await f.connections(), isEmpty);
    await f.app.finish();
  });

  testWidgets('skipping is plain text on every page', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    void plain(String label) {
      expect(find.widgetWithText(TextButton, label), findsOneWidget);
      expect(find.widgetWithText(GlazeActionButton, label), findsNothing);
    }

    plain('Skip setup');
    expect(find.text('Restore from backup'), findsOneWidget);
    await f.toPersona();
    plain('Skip for now');
    await f.tap('Skip for now');
    plain('Skip for now');
    await f.tap('Skip for now');
    plain('Skip for now');
    await f.app.finish();
  });

  testWidgets('skipping from the first page finishes setup', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.leaveBy('Skip setup');
    expect((await f.personas()).single.name, 'You');
    expect(await tester.runAsync(isOnboardingComplete), isTrue);
    await f.app.finish();
  });

  testWidgets('restoring a backup opens from the first page', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.tap('Restore from backup');
    expect(find.byType(BackupScreen), findsOneWidget);
    await f.app.finish();
  });

  testWidgets('back and closing halfway add nothing twice', (tester) async {
    final f = OnboardingFixture.create(tester);
    f.providers.transport.models = ['deepseek-flash'];
    await f.open();
    await f.toPersona();
    await f.type('name', 'Wren');
    await f.tap('Next');
    await f.tap('DeepSeek');
    await f.type('credential', _key);
    await f.tapTo('Connect', find.text('Who do you want to talk to?'));

    // System back walks every page, down to the first one.
    await f.app.back();
    expect(find.text('Connected'), findsOneWidget);
    await f.app.back();
    expect(find.text('Wren'), findsOneWidget);
    await f.app.back();
    await f.app.back();
    expect(find.byType(OnboardingScreen), findsOneWidget);

    // From there it never opens an app that is not set up: it leaves it, on a
    // second press.
    var left = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'SystemNavigator.pop') left++;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await f.app.back();
    expect(find.byType(OnboardingScreen), findsOneWidget);
    expect(find.text('Press again to exit'), findsOneWidget);
    expect(left, 0);
    await f.app.back();
    expect(left, 1);
    expect(await tester.runAsync(isOnboardingComplete), isFalse);

    // The next start.
    Navigator.of(tester.element(find.byType(OnboardingScreen))).pop();
    await f.app.settle();
    await f.show();
    await f.toPersona();
    expect(find.text('Wren'), findsOneWidget);
    await f.type('name', 'Robin');
    await f.tap('Next');
    await f.tap('Anthropic Claude');
    await f.type('credential', 'another-key');
    await f.type('model', 'claude-typed');
    await f.tap('Use “claude-typed”');
    await f.tapTo('Connect', find.text('Who do you want to talk to?'));
    expect((await f.personas()).single.name, 'Robin');
    final connection = (await f.connections()).single;
    expect(connection.protocol, LlmProtocol.anthropic);
    expect(connection.apiKey, 'another-key');
    await f.app.finish();
  });

  testWidgets('each problem with a key has its own message', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.toConnect();
    await f.tap('OpenAI');

    f.providers.status = 401;
    await f.type('credential', _key);
    expect(find.textContaining('did not accept this key'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Model'), findsNothing);

    f.providers.offline = true;
    await f.type('credential', '$_key-2');
    expect(find.textContaining('Could not reach OpenAI'), findsOneWidget);
    expect(find.text('Key works'), findsNothing);

    f.providers
      ..offline = false
      ..status = 200
      ..transport.models = [];
    await f.tap('Try again');
    expect(find.text('Key works'), findsOneWidget);
    expect(find.textContaining('No models were listed'), findsOneWidget);
    await f.type('model', 'my-model');
    await f.tap('Use “my-model”');
    await f.tapTo('Connect', find.text('Who do you want to talk to?'));
    expect((await f.connections()).single.model, 'my-model');
    await f.app.finish();
  });

  testWidgets('the key is hidden until asked for', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.toConnect();
    await f.tap('Google Gemini');
    await f.type('credential', _key);
    bool hidden() => tester
        .widget<EditableText>(
          find.descendant(
            of: find.byKey(const ValueKey('setup-credential')),
            matching: find.byType(EditableText),
            matchRoot: true,
          ),
        )
        .obscureText;
    expect(hidden(), isTrue);
    await f.app.tap(find.byTooltip('Show key'));
    expect(hidden(), isFalse);
    await f.app.finish();
  });

  testWidgets('a server on this computer needs an address', (tester) async {
    final f = OnboardingFixture.create(tester);
    f.providers.transport.models = ['llama'];
    await f.open();
    await f.toConnect();
    await f.tap('On my computer');
    expect(find.text('Key'), findsNothing);
    await f.type('credential', 'http://localhost:11434');
    expect(find.text('Server found'), findsOneWidget);
    await f.tapTo('Connect', find.text('Who do you want to talk to?'));
    final made = (await f.connections()).single;
    expect(made.endpoint, startsWith('http://localhost:11434'));
    expect(made.model, 'llama');
    await f.app.finish();
  });

  testWidgets('Other opens the full form on one new connection', (
    tester,
  ) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.toConnect();
    for (var i = 0; i < 2; i++) {
      await tester.ensureVisible(find.text('Other'));
      await f.tapTo('Other', find.byType(ApiSettingsScreen));
      await f.app.back();
      expect(find.byType(ApiSettingsScreen), findsNothing);
    }
    final made = (await f.connections()).single;
    expect(made.stream, isTrue);
    // Left empty, so it does not stay.
    await f.tap('Skip for now');
    await f.leaveBy('Skip for now');
    expect(await f.connections(), isEmpty);
    await f.app.finish();
  });

  testWidgets('replaying setup leaves an existing user as they were', (
    tester,
  ) async {
    final f = OnboardingFixture.create(tester);
    const reader = Persona(id: 'reader', name: 'Reader', prompt: 'Mine.');
    await tester.runAsync(() async {
      final read = f.app.container.read;
      await read(personaRepoProvider).put(reader);
      await read(apiConfigRepoProvider).put(
        const ApiConfig(
          id: 'mine',
          name: 'Harbour',
          endpoint: 'https://harbour.test/v1',
          apiKey: 'fixture-a',
          model: 'harbour-mini',
        ),
      );
    });
    final connections = await f.connections();
    await f.open(
      prefs: {'activePersonaId': 'reader', 'activeApiConfigId': 'mine'},
    );
    await f.toPersona();
    expect(find.text('Reader'), findsOneWidget);
    expect(find.byKey(const ValueKey('setup-name')), findsNothing);
    await f.tap('Next');
    expect(find.text('Harbour'), findsOneWidget);
    await f.tap('Next');
    await f.leaveBy('Skip for now');
    expect(await f.personas(), [reader]);
    expect(await f.connections(), connections);
    await f.app.finish();
  });

  testWidgets('Look switches theme mode and accent live', (tester) async {
    final f = OnboardingFixture.create(tester);
    await f.open();
    await f.tap('Next');
    expect(
      find.text('Ready when you are. How should we begin?'),
      findsOneWidget,
    );
    await f.tap('Light');
    final container = f.app.container;
    expect(container.read(themeProvider).effectiveThemeMode, kThemeModeLight);
    final title = tester.widget<Text>(find.text('Make it yours'));
    expect(title.style!.color!.computeLuminance(), lessThan(0.2));
    await tester.ensureVisible(find.bySemanticsLabel('Asagi'));
    await f.app.tap(find.bySemanticsLabel('Asagi'));
    expect(
      container.read(themeProvider).activePreset.accent,
      const Color(0xFF4CC3BD),
    );
    await f.app.finish();
  });

  // Last: a chat starts workers that do not survive into another test.
  testWidgets('a new user pastes a key and lands in a chat', (tester) async {
    final f = OnboardingFixture.create(tester);
    f.providers.transport.models = ['openrouter/auto', 'harbour-mini'];
    await f.open();
    await f.toPersona();
    await f.type('name', 'Wren');
    await f.type('about', 'A sailor.');
    await f.tap('Next');

    await f.tap('OpenRouter');
    expect(find.text('Get a key from OpenRouter'), findsOneWidget);
    await f.type('credential', _key);
    expect(find.text('Key works'), findsOneWidget);
    await f.tapTo('Connect', find.text('Who do you want to talk to?'));

    expect(find.text('Who do you want to talk to?'), findsOneWidget);
    expect(find.text('Start chatting'), findsNothing);
    await tester.runAsync(
      () => f.app.character('c0', name: 'Mirelle Vale', createdAt: 5),
    );
    await f.app.settle();
    expect(find.text('Just added'), findsOneWidget);
    await f.leaveBy('Start chatting');

    expect(find.byType(OnboardingScreen), findsNothing);
    expect(f.location, startsWith('/chat/c0'));
    expect(await tester.runAsync(isOnboardingComplete), isTrue);
    final persona = (await f.personas()).single;
    expect((persona.name, persona.prompt), ('Wren', 'A sailor.'));
    final connection = (await f.connections()).single;
    expect(connection.name, 'OpenRouter');
    expect(connection.protocol, LlmProtocol.openrouter);
    expect(connection.apiKey, _key);
    expect(connection.model, 'openrouter/auto');
    expect(connection.stream, isTrue);
    expect(find.text('Finish setting up to get replies'), findsNothing);
    await f.app.finish();
  });
}

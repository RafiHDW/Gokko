import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/settings/api/api_connection_rows.dart';

import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/services/credentials/aes_gcm_cipher.dart';
import 'package:glaze_flutter/core/services/credentials/secret_box.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/character_list/widgets/library_message.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_quick_switchers.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_screen.dart';
import 'package:glaze_flutter/features/settings/api/api_settings_form.dart';
import 'package:glaze_flutter/features/settings/api_list_provider.dart';
import 'package:glaze_flutter/features/settings/api_settings_screen.dart';
import 'package:glaze_flutter/features/settings/widgets/auxiliary_slots_tab.dart';
import 'package:glaze_flutter/shared/widgets/glaze_error_block.dart';
import 'package:glaze_flutter/shared/widgets/glaze_list_item.dart';
import 'package:glaze_flutter/shared/widgets/glaze_spinner.dart';
import 'package:glaze_flutter/shared/widgets/glaze_tab_bar.dart';
import 'package:glaze_flutter/shared/widgets/menu_group.dart';

import 'helpers/character_library_fixture.dart';
import 'helpers/pump_glaze_app.dart';
import 'helpers/setup_fixture.dart';

/// The active connection's name in Setup's connection card.
Finder _connection(String name) => find.descendant(
  of: find.byType(ApiConnectionRows),
  matching: find.text(name),
);

void main() {
  setUpAll(initLocalizationOnce);

  late FakeTransport transport;
  setUp(() => transport = FakeTransport());

  Future<LibraryFixture> open(
    WidgetTester tester, {
    String section = 'api',
    List<ApiConfig> configs = const [harbour, quill],
  }) async {
    final app = setupApp(tester, transport);
    await app.connections(configs);
    await app.open(location: '/setup?section=$section');
    return app;
  }

  Future<ApiConfig?> stored(LibraryFixture app, String id) =>
      app.tester.runAsync<ApiConfig?>(
        () => app.container.read(apiConfigRepoProvider).getById(id),
      );

  ApiConfig? active(LibraryFixture app) =>
      app.container.read(activeApiConfigProvider);

  Future<void> go(LibraryFixture app, String location) async {
    app.container.read(routerProvider).go(location);
    await app.settle();
  }

  /// Switches the way chat does.
  Future<void> activate(LibraryFixture app, String id) async {
    app.container.read(activeApiPresetIdProvider.notifier).state = id;
    await app.settle();
  }

  testWidgets('a sealed key is shown as saved, and one that cannot be opened '
      'says so', (tester) async {
    final box = SecretBox(AesGcmCipher(Uint8List(32)));
    SecretBox.instance = box;
    addTearDown(() => SecretBox.instance = SecretBox(null));
    final app = setupApp(tester, transport);
    await app.connections([harbour, quill]);
    await app.open(location: '/setup?section=api');
    expect(find.widgetWithText(TextField, harbour.apiKey), findsOneWidget);
    expect(find.textContaining("can't be opened"), findsNothing);

    // The store went away: another device, or a Keystore that fails.
    SecretBox.instance = SecretBox(null);
    app.container.invalidate(apiListProvider);
    await app.settle();
    expect(find.widgetWithText(TextField, harbour.apiKey), findsNothing);
    expect(find.textContaining("can't be opened"), findsOneWidget);
    await app.finish();
  });

  testWidgets('switching the connection saves the edit to the one it was made '
      'on', (tester) async {
    final app = await open(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'harbour-mini'),
      'harbour-typed',
    );
    await tester.tap(find.text('Harbour').first);
    await app.settle();
    await app.tap(find.widgetWithText(GlazeListItem, 'Quill'));

    expect(active(app)?.id, 'quill');
    expect((await stored(app, 'harbour'))!.model, 'harbour-typed');
    expect((await stored(app, 'quill'))!.model, 'quill-2');
    expect(find.widgetWithText(TextField, 'quill-2'), findsOneWidget);
    await app.finish();
  });

  testWidgets('an edit left in Setup is not written to the connection chat '
      'switched to', (tester) async {
    final app = await open(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'harbour-mini'),
      'harbour-typed',
    );
    // Both happen before the typing debounce is over.
    app.container.read(routerProvider).go('/');
    await tester.pump();
    app.container.read(activeApiPresetIdProvider.notifier).state = 'quill';
    await app.settle();
    await tester.pump(const Duration(seconds: 1));
    await app.settle();

    expect((await stored(app, 'harbour'))!.model, 'harbour-typed');
    final other = (await stored(app, 'quill'))!;
    expect(other.model, 'quill-2');
    expect(other.endpoint, startsWith('https://quill.test'));
    expect(other.apiKey, quill.apiKey);

    await go(app, '/setup?section=api');
    expect(find.widgetWithText(TextField, 'quill-2'), findsOneWidget);
    await app.finish();
  });

  testWidgets('Setup has one row of tabs, and keeps the form across them', (
    tester,
  ) async {
    final app = await open(tester);
    expect(find.byType(GlazeTabBar), findsOneWidget);
    final form = tester.state(find.byType(ApiSettingsScreen));
    await app.tap(find.text('Agents'));
    expect(find.byType(AuxiliarySlotsTab), findsOneWidget);
    expect(find.byType(GlazeTabBar), findsOneWidget);
    await app.tap(find.text('Presets'));
    expect(find.byType(AuxiliarySlotsTab), findsNothing);
    await app.tap(find.text('Agents'));
    expect(tester.state(find.byType(ApiSettingsScreen)), same(form));

    // A swipe moves the row too.
    await tester.fling(
      find.byType(AuxiliarySlotsTab),
      const Offset(300, 0),
      1000,
    );
    await app.settle();
    expect(find.byType(AuxiliarySlotsTab), findsNothing);
    expect(_connection('Harbour'), findsOneWidget);
    expect(
      app.container
          .read(routerProvider)
          .routeInformationProvider
          .value
          .uri
          .queryParameters['section'],
      'api',
    );
    await app.finish();
  });

  testWidgets('a model picked in Setup is the one chat uses, and back', (
    tester,
  ) async {
    final app = await open(tester);
    await tester.ensureVisible(find.byTooltip('Fetch models'));
    await app.settle();
    await app.tap(find.byTooltip('Fetch models'));
    await app.tap(find.text('harbour-large').last);
    expect(active(app)?.model, 'harbour-large');

    // Chat's own switcher.
    await go(app, '/');
    final chats = tester.element(find.byType(ChatHistoryScreen));
    unawaited(showChatModelPicker(chats, chats as WidgetRef, charId: 'c1'));
    await app.settle();
    await app.tap(find.widgetWithText(MenuItem, 'Harbour').first);
    await app.tap(find.text('Quill'));
    expect(active(app)?.id, 'quill');
    await app.back();

    await go(app, '/setup?section=api');
    expect(find.widgetWithText(TextField, 'quill-2'), findsOneWidget);
    // The form is still scrolled down to the model field; back to the top.
    tester
        .state<ScrollableState>(
          find
              .ancestor(
                of: find.widgetWithText(TextField, 'quill-2'),
                matching: find.byType(Scrollable),
              )
              .last,
        )
        .position
        .jumpTo(0);
    await app.settle();
    expect(_connection('Quill'), findsOneWidget);
    // The other provider's models are gone with it: the picker fetches anew.
    expect(find.byTooltip('Fetch models'), findsOneWidget);
    await app.finish();
  });

  testWidgets('what was saved in Setup is there after a restart', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(find.text('Harbour').first);
    await app.tap(find.widgetWithText(GlazeListItem, 'Quill'));
    await tester.enterText(
      find.widgetWithText(TextField, 'quill-2'),
      'quill-3',
    );
    // Closing the app right away still saves it.
    await app.finish();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );

    final restarted = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(app.db)],
    );
    addTearDown(restarted.dispose);
    await tester.runAsync(() => restarted.read(apiListProvider.future));
    final config = restarted.read(activeApiConfigProvider)!;
    expect(config.id, 'quill');
    expect(config.model, 'quill-3');
    expect(config.apiKey, quill.apiKey);
  });

  testWidgets('with no connection Setup offers to add one, and cancelling '
      'adds nothing', (tester) async {
    final app = await open(tester, configs: const []);
    expect(find.byType(LibraryMessage), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await go(app, '/setup?section=api');
    expect(find.text('No connections yet'), findsOneWidget);

    await app.tap(find.text('Add connection'));
    await app.back();
    expect(app.container.read(apiListProvider).value, isEmpty);

    await app.tap(find.text('Add connection'));
    await app.tap(find.text('OpenRouter'));
    expect(active(app)?.name, 'OpenRouter');
    expect(active(app)?.protocol, 'openrouter');
    expect(active(app)?.apiKey, isEmpty);
    expect(_connection('OpenRouter'), findsOneWidget);
    // Nothing to ask a provider about yet.
    expect(transport.endpoints, isEmpty);

    // A second one gets a name of its own.
    await app.tap(find.byTooltip('New connection'));
    await app.tap(find.text('OpenRouter').last);
    expect(active(app)?.name, 'OpenRouter 2');
    expect(app.container.read(apiListProvider).value, hasLength(2));
    await app.finish();
  });

  testWidgets('deleting one connection from its menu names it and asks first', (
    tester,
  ) async {
    final app = await open(tester);
    Future<void> ask() async {
      await app.tap(
        find.descendant(
          of: find.widgetWithText(GlazeListItem, 'Quill'),
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
      );
      await app.tap(find.text('Delete'));
      expect(find.textContaining('connection "Quill"?'), findsOneWidget);
    }

    await app.tap(find.text('Harbour').first);
    await ask();
    await app.tap(find.text('Cancel'));
    expect(await stored(app, 'quill'), isNotNull);

    await ask();
    await app.tap(find.text('Delete').first);
    await app.settle();
    expect(await stored(app, 'quill'), isNull);
    expect(await stored(app, 'harbour'), isNotNull);
    await app.finish();
  });

  testWidgets('cancelling a delete keeps every connection, confirming it moves '
      'to one that is left', (tester) async {
    final app = await open(tester);
    Future<void> selectHarbour() async {
      await app.tap(find.text('Harbour').first);
      await tester.longPress(find.widgetWithText(GlazeListItem, 'Harbour'));
      await app.settle();
      await app.tap(find.byTooltip('Delete'));
    }

    await selectHarbour();
    await app.tap(find.text('Cancel'));
    expect(app.container.read(apiListProvider).value, hasLength(2));
    await app.back();

    // An edit pending on it must not bring the deleted row back.
    await tester.enterText(
      find.widgetWithText(TextField, 'harbour-mini'),
      'typed',
    );
    await selectHarbour();
    // The sheet's title says Delete too, and comes last.
    await app.tap(find.text('Delete').first);
    await tester.pump(const Duration(seconds: 1));
    await app.settle();
    expect(await stored(app, 'harbour'), isNull);
    expect(active(app)?.id, 'quill');
    await app.back();
    expect(find.widgetWithText(TextField, 'quill-2'), findsOneWidget);
    await app.finish();
  });

  testWidgets('an answer for the connection left behind is dropped', (
    tester,
  ) async {
    final app = await open(tester);
    transport.gate = Completer();
    await tester.ensureVisible(find.byTooltip('Fetch models'));
    await app.settle();
    await app.tap(find.byTooltip('Fetch models'));
    await activate(app, 'quill');
    expect(find.byType(GlazeSpinner), findsNothing);
    transport.gate!.complete();
    await app.settle();
    expect(find.text('harbour-large'), findsNothing);
    expect(find.byTooltip('Fetch models'), findsOneWidget);
    await app.finish();
  });

  testWidgets('the connection test reports failure and success', (
    tester,
  ) async {
    final app = await open(tester);
    transport.error = StateError('refused');
    await app.tap(find.text('Test Connection'));
    expect(find.text('Failed'), findsOneWidget);
    expect(find.byType(GlazeErrorBlock), findsOneWidget);

    transport.error = null;
    await app.tap(find.text('Test Connection'));
    expect(find.text('Connected'), findsOneWidget);
    expect(find.byType(GlazeErrorBlock), findsNothing);
    expect(transport.endpoints, everyElement(startsWith('https://harbour.')));
    await tester.pump(const Duration(seconds: 5));

    // The verdict belongs to the connection it was about.
    await activate(app, 'quill');
    expect(find.text('Connected'), findsNothing);
    await app.finish();
  });

  testWidgets('a reset puts Advanced on the recommended values and leaves the '
      'rest of the connection', (tester) async {
    final app = await open(
      tester,
      configs: [
        harbour.copyWith(
          historyTrimMode: 'sliding',
          cacheControlTtl: '1h',
          cacheBreakpointMode: 'depth',
          maxTokens: 900,
          contextSize: 64000,
        ),
        quill,
      ],
    );
    final row = find.descendant(
      of: find.byKey(const Key('api_reset_recommended')),
      matching: find.text('Reset to recommended'),
    );
    if (row.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        find.text('Advanced'),
        200,
        scrollable: find
            .descendant(
              of: find.byKey(const PageStorageKey('api-llm')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.ensureVisible(find.text('Advanced'));
      await app.settle();
      await app.tap(find.text('Advanced'));
    }
    await tester.ensureVisible(row);
    await app.settle();
    await app.tap(row);
    await app.tap(find.text('Reset'));

    final config = (await stored(app, 'harbour'))!;
    expect(config.historyTrimMode, 'stepped');
    expect(config.cacheBreakpointMode, 'stable_prefix');
    expect(config.maxTokens, 900);
    expect(config.contextSize, 64000);
    expect(config.model, harbour.model);
    expect(config.apiKey, harbour.apiKey);
    await app.finish();
  });

  testWidgets('each half opens on its own settings', (tester) async {
    final app = await open(tester);
    expect(
      tester.getCenter(find.text('Connection').first).dx,
      lessThan(tester.getCenter(find.text('Agents')).dx),
    );
    expect(find.text('Embeddings'), findsNothing);
    await app.tap(find.text('Agents'));
    expect(find.byType(AuxiliarySlotsTab), findsOneWidget);
    expect(find.widgetWithText(TextField, 'harbour-mini'), findsNothing);
    await app.tap(find.text('Connection').first);
    expect(find.byType(AuxiliarySlotsTab), findsNothing);
    expect(find.widgetWithText(TextField, 'harbour-mini'), findsOneWidget);
    await app.finish();
  });

  testWidgets('a deep link at the MemoryBook slot opens the Agents tab', (
    tester,
  ) async {
    final app = await open(tester);
    unawaited(
      showApiSettingsSheet(
        tester.element(find.byType(ApiSettingsScreen)),
        focusSection: ApiSettingsSection.memoryBook,
      ),
    );
    await app.settle();
    await app.settle();
    expect(find.byType(AuxiliarySlotsTab), findsOneWidget);
    await app.back();
    await app.finish();
  });

  test('a merged save keeps what another surface changed meanwhile', () {
    final merged = mergeApiConfigEdits(
      before: harbour,
      edited: harbour.copyWith(model: 'typed'),
      current: harbour.copyWith(endpoint: 'https://new.test', temperature: 1),
    );
    expect(merged.model, 'typed');
    expect(merged.endpoint, 'https://new.test');
    expect(merged.temperature, 1);
    expect(merged.apiKey, harbour.apiKey);
  });
}

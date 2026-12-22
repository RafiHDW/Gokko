import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_model_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_quick_switchers.dart';
import 'package:glaze_flutter/features/presets/preset_list_provider.dart';
import 'package:glaze_flutter/features/settings/api/api_connection_probe.dart';
import 'package:glaze_flutter/features/settings/api/recent_models_provider.dart';
import 'package:glaze_flutter/features/settings/api_list_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/setup_fixture.dart';

class _StubPresetList extends PresetListNotifier {
  _StubPresetList(this.items);

  final List<Preset> items;

  @override
  Future<List<Preset>> build() async => items;
}

class _StubApiList extends ApiListNotifier {
  _StubApiList(this.items);

  List<ApiConfig> items;
  final List<ApiConfig> saved = [];

  @override
  Future<List<ApiConfig>> build() async => items;

  @override
  Future<void> put(ApiConfig config) async {
    saved.add(config);
    items = [for (final c in items) c.id == config.id ? config : c];
    state = AsyncData(items);
  }
}

Future<ProviderContainer> _pumpTrigger(
  WidgetTester tester, {
  List<Preset> presets = const [],
  required Future<void> Function(BuildContext context, WidgetRef ref) onTap,
}) async {
  SharedPreferences.setMockInitialValues({});
  final container = ProviderContainer(
    overrides: [
      presetListProvider.overrideWith(() => _StubPresetList(presets)),
      apiListProvider.overrideWith(() => _StubApiList(const [])),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) {
              ref.watch(presetListProvider);
              ref.watch(apiListProvider);
              return ElevatedButton(
                onPressed: () => onTap(context, ref),
                child: const Text('open'),
              );
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

void main() {
  testWidgets('preset quick switcher activates tapped preset in one tap', (
    tester,
  ) async {
    final container = await _pumpTrigger(
      tester,
      presets: const [
        Preset(id: 'p1', name: 'Storyteller'),
        Preset(id: 'p2', name: 'Concise RP'),
      ],
      onTap: (context, ref) =>
          showChatPresetSwitcher(context, ref, charId: 'c1', sessionId: 's1'),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Storyteller'), findsOneWidget);
    expect(find.text('Concise RP'), findsOneWidget);

    await tester.tap(find.text('Concise RP'));
    await tester.pumpAndSettle();

    expect(container.read(activePresetIdProvider), 'p2');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('activePresetId'), 'p2');
  });

  group('the model sheet', () {
    late FakeTransport transport;
    late _StubApiList list;
    var edited = false;
    setUp(() {
      transport = FakeTransport();
      list = _StubApiList(const [harbour, quill]);
      edited = false;
    });

    Future<ProviderContainer> open(
      WidgetTester tester, {
      Map<String, Object> prefs = const {},
    }) async {
      SharedPreferences.setMockInitialValues(prefs);
      final container = ProviderContainer(
        overrides: [
          apiListProvider.overrideWith(() => list),
          apiTransportPickerProvider.overrideWithValue((_) => transport),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  ref.watch(apiListProvider);
                  return ElevatedButton(
                    onPressed: () => showChatModelSheet(
                      context,
                      onEditConnection: () => edited = true,
                    ),
                    child: const Text('open'),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return container;
    }

    String? model(ProviderContainer c) =>
        c.read(activeApiConfigProvider)?.model;

    testWidgets('switches the model on the connection in one tap', (
      tester,
    ) async {
      final container = await open(tester);
      expect(transport.endpoints, [harbour.endpoint]);
      await tester.tap(find.text('harbour-large'));
      await tester.pumpAndSettle();

      expect(find.byType(ChatModelSheet), findsNothing);
      expect(model(container), 'harbour-large');
      expect(list.saved.single.apiKey, harbour.apiKey);

      // The one before it is still at hand.
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(await container.read(recentModelsProvider.future), [
        (connectionId: 'harbour', model: 'harbour-large'),
        (connectionId: 'harbour', model: 'harbour-mini'),
      ]);
      expect(find.text('harbour-mini'), findsNWidgets(2));
    });

    testWidgets('a recent model brings its connection along', (tester) async {
      final container = await open(
        tester,
        prefs: {
          'gz_recent_models': '[["quill","quill-3"],["gone","old-model"]]',
        },
      );
      expect(find.text('old-model'), findsNothing);
      await tester.tap(find.text('quill-3'));
      await tester.pumpAndSettle();
      expect(container.read(activeApiPresetIdProvider), 'quill');
      expect(model(container), 'quill-3');
      expect(list.saved.map((c) => c.id), ['quill']);
    });

    testWidgets('switching the connection lists its models', (tester) async {
      final container = await open(tester);
      await tester.tap(find.text('chat_model_connection'));
      await tester.pumpAndSettle();
      transport.models = const ['quill-9'];
      await tester.tap(find.text('Quill'));
      await tester.pumpAndSettle();
      expect(container.read(activeApiPresetIdProvider), 'quill');
      expect(transport.endpoints.last, quill.endpoint);
      expect(find.text('quill-9'), findsOneWidget);
      expect(find.text('harbour-large'), findsNothing);
      expect(list.saved, isEmpty);
    });

    testWidgets('a search narrows the list and can use a name as typed', (
      tester,
    ) async {
      final container = await open(tester);
      await tester.enterText(find.byType(TextField), 'Large');
      await tester.pumpAndSettle();
      expect(find.text('harbour-large'), findsOneWidget);
      expect(find.text('harbour-mini'), findsNothing);
      await tester.enterText(find.byType(TextField), 'brand-new');
      await tester.pumpAndSettle();
      await tester.tap(find.text('chat_model_use_typed'));
      await tester.pumpAndSettle();
      expect(model(container), 'brand-new');
    });

    testWidgets('a provider that refuses can be tried again or edited', (
      tester,
    ) async {
      transport.error = StateError('refused');
      await open(tester);
      expect(find.textContaining('refused'), findsOneWidget);
      transport.error = null;
      await tester.tap(find.text('btn_retry'));
      await tester.pumpAndSettle();
      expect(find.text('harbour-large'), findsOneWidget);
      await tester.tap(find.byTooltip('chat_model_edit_connection'));
      await tester.pumpAndSettle();
      expect(edited, isTrue);
      expect(find.byType(ChatModelSheet), findsNothing);
    });
  });
}

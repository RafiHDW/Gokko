import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/transport/chat_transport.dart';
import 'package:glaze_flutter/core/llm/transport/chat_transport_request.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/settings/api/api_connection_probe.dart';

import 'character_library_fixture.dart';

/// Stands in for every provider: it answers from memory and counts the calls.
class FakeTransport implements ChatTransport {
  List<String> models = const ['harbour-mini', 'harbour-large', 'quill-2'];
  Object? error;

  /// What some of [models] carry as `daily_limit`.
  Map<String, Object> daily = const {};

  /// While set, answers wait for it.
  Completer<void>? gate;
  final List<String> endpoints = [];

  @override
  Future<List<Map<String, dynamic>>> fetchModels({
    required String endpoint,
    required String apiKey,
  }) async {
    endpoints.add(endpoint);
    await gate?.future;
    if (error case final error?) throw error;
    return [
      for (final model in models) {'id': model, 'daily_limit': ?daily[model]},
    ];
  }

  @override
  Future<void> stream({
    required ChatTransportRequest request,
    CancelToken? cancelToken,
    ChatTransportOnUpdate? onUpdate,
    ChatTransportOnComplete? onComplete,
    ChatTransportOnError? onError,
  }) => throw StateError('Setup must not generate');
}

/// Two made-up connections. The keys are not keys of anything.
const harbour = ApiConfig(
  id: 'harbour',
  name: 'Harbour',
  endpoint: 'https://harbour.test/v1',
  apiKey: 'fixture-a',
  model: 'harbour-mini',
);
const quill = ApiConfig(
  id: 'quill',
  name: 'Quill',
  endpoint: 'https://quill.test/v1',
  apiKey: 'fixture-b',
  model: 'quill-2',
);

/// The app with [transport] in place of every provider.
LibraryFixture setupApp(WidgetTester tester, FakeTransport transport) =>
    LibraryFixture.create(
      tester,
      overrides: [
        apiTransportPickerProvider.overrideWithValue((_) => transport),
      ],
    );

extension SetupData on LibraryFixture {
  Future<void> connections([
    List<ApiConfig> configs = const [harbour, quill],
  ]) => tester.runAsync(() async {
    for (final config in configs) {
      await container.read(apiConfigRepoProvider).put(config);
    }
  });

  Future<void> presets(List<String> names) => tester.runAsync(() async {
    for (final (i, name) in names.indexed) {
      await container
          .read(presetRepoProvider)
          .put(
            Preset(
              id: 'p$i',
              name: name,
              author: i.isOdd ? 'Wren' : null,
              createdAt: i,
              blocks: [
                PresetBlock(
                  id: 'b$i',
                  name: 'Main',
                  role: 'system',
                  content: 'Write the next reply as {{char}}. ' * (i + 1),
                ),
              ],
            ),
          );
    }
  });
}

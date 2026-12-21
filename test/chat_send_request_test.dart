import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_session_service.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';

import 'helpers/fake_model_server.dart';

Preset _preset(String id) => Preset(
  id: id,
  name: id,
  blocks: [
    PresetBlock(
      id: 'main',
      name: 'Main',
      role: 'system',
      content: 'You follow $id.',
    ),
    const PresetBlock(
      id: 'chat_history',
      name: 'History',
      role: 'system',
      content: '',
    ),
  ],
);

/// What the real chat sends to a model on this machine, and what it saves.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  late FakeModelServer model;

  setUp(() async {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
    ChatSessionService.clearCache();
    model = await FakeModelServer.start();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db)],
    );
    // SillyTavern's group-chat setting; it must not matter here.
    await container
        .read(characterRepoProvider)
        .put(
          const Character(
            id: 'c',
            name: 'Mirelle',
            currentSessionIndex: 0,
            extensions: {'talkativeness': 0.0},
          ),
        );
    await container
        .read(chatRepoProvider)
        .put(
          const ChatSession(
            id: 'c_0',
            characterId: 'c',
            sessionIndex: 0,
            messages: [
              ChatMessage(id: 'g', role: 'assistant', content: 'Good evening.'),
              ChatMessage(id: 'u', role: 'user', content: 'Hello?'),
              ChatMessage(
                id: 'e',
                role: 'assistant',
                content: 'SocketException: refused',
                isError: true,
              ),
            ],
          ),
        );
    await container
        .read(apiConfigRepoProvider)
        .put(
          ApiConfig(
            id: 'api',
            name: 'Local',
            endpoint: model.endpoint,
            apiKey: 'test',
            model: 'test',
            stream: true,
          ),
        );
    for (final id in const ['global', 'linked']) {
      await container.read(presetRepoProvider).put(_preset(id));
    }
    container.read(activePresetIdProvider.notifier).state = 'global';
    container.listen(chatProvider('c'), (_, _) {});
    await container.read(chatProvider('c').future);
  });

  tearDown(() async {
    await model.stop();
    container.dispose();
    ChatSessionService.clearCache();
    await db.close();
  });

  ChatState state() => container.read(chatProvider('c')).requireValue;

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  Future<String> requestAfter(Future<void> Function() act) async {
    final before = model.requests.length;
    final run = act();
    await until(() => model.requests.length > before);
    model.write('I had time to think\nand to rethink\nit.');
    await model.finish();
    await run;
    await until(() => !state().isGenerating && !state().isPostGenRunning);
    return model.requests.last['messages'].toString();
  }

  test('a send is answered with the linked preset, without the error text, '
      'and the reply keeps its words', () async {
    container.read(presetConnectionsProvider.notifier).state =
        const PresetConnections(chat: {'c_0': 'linked'});

    final sent = await requestAfter(
      () => container.read(chatProvider('c').notifier).sendMessage('Again?'),
    );

    expect(sent, contains('You follow linked.'));
    expect(sent, isNot(contains('You follow global.')));
    expect(sent, contains('Hello?'));
    expect(sent, isNot(contains('SocketException')));
    expect(
      state().messages.last.content,
      'I had time to think\nand to rethink\nit.',
    );
  });

  test('Continue on an error bubble asks for the reply again', () async {
    final sent = await requestAfter(
      () => container.read(chatProvider('c').notifier).continueMessage(),
    );

    expect(sent, isNot(contains('SocketException')));
    expect(state().messages, hasLength(3));
    expect(state().messages.last.isError, isFalse);
    expect(state().messages.last.content, startsWith('I had time'));
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/memory_settings_provider.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_session_service.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';

import 'fake_model_server.dart';

/// The real chat of character `c`, answered by a model on this machine, so a
/// test can act while a reply is half written.
class LiveChat {
  LiveChat._(this.db, this.container, this.model);

  final AppDatabase db;
  final ProviderContainer container;
  final FakeModelServer model;

  /// Opens `c_0`, holding [messages], next to a second chat `c_1`.
  static Future<LiveChat> open(
    List<ChatMessage> messages, {
    List<Override> overrides = const [],
  }) async {
    HttpOverrides.global = null;
    // The model below answers whatever comes last. Memory and summary requests
    // after a reply would be taken for the next one.
    SharedPreferences.setMockInitialValues({
      'memorySettings': jsonEncode({'autoGenerateEnabled': false}),
      'summaryCompaction': jsonEncode({'autoEnabled': false}),
    });
    ChatSessionService.clearCache();
    final model = await FakeModelServer.start();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db), ...overrides],
    );
    await container.read(memoryGlobalSettingsProvider.notifier).load();
    await container
        .read(characterRepoProvider)
        .put(const Character(id: 'c', name: 'Mirelle', currentSessionIndex: 0));
    final chats = container.read(chatRepoProvider);
    await chats.put(
      ChatSession(
        id: 'c_0',
        characterId: 'c',
        sessionIndex: 0,
        messages: messages,
      ),
    );
    await chats.put(
      const ChatSession(
        id: 'c_1',
        characterId: 'c',
        sessionIndex: 1,
        messages: [
          ChatMessage(id: 'other', role: 'assistant', content: 'Other chat.'),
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
    await container
        .read(presetRepoProvider)
        .put(
          const Preset(
            id: 'p',
            name: 'p',
            blocks: [
              PresetBlock(
                id: 'chat_history',
                name: 'History',
                role: 'system',
                content: '',
              ),
            ],
          ),
        );
    container.read(activePresetIdProvider.notifier).state = 'p';
    container.listen(chatProvider('c'), (_, _) {});
    await container.read(chatProvider('c').future);
    return LiveChat._(db, container, model);
  }

  Future<void> close() async {
    await model.stop();
    container.dispose();
    ChatSessionService.clearCache();
    await db.close();
  }

  ChatNotifier get notifier => container.read(chatProvider('c').notifier);

  ChatState get state => container.read(chatProvider('c')).requireValue;

  bool get idle =>
      !state.isGenerating &&
      !state.isPostGenRunning &&
      !state.isStopping &&
      !state.isSendPending;

  Future<List<ChatMessage>> stored(String sessionId) async =>
      (await container.read(chatRepoProvider).getById(sessionId))!.messages;

  Future<void> until(bool Function() done, {String? reason}) async {
    for (var i = 0; i < 500 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      _drawFrame();
    }
    expect(done(), isTrue, reason: reason);
  }

  /// Streamed text is shown once per frame, and a plain test draws none.
  void _drawFrame() => SchedulerBinding.instance
    ..handleBeginFrame(null)
    ..handleDrawFrame();

  /// Starts [act] and leaves its reply open with [text] received. The run
  /// itself is `run` in the result: a bare future would be awaited with it.
  Future<({Future<void> run})> replying(
    Future<void> Function() act, {
    String text = 'Half a reply',
  }) async {
    final before = model.requests.length;
    final run = act();
    await until(() => model.requests.length > before, reason: 'no request');
    model.write(text);
    await until(
      () => container.read(streamingStateProvider('c')).text.contains(text),
      reason: 'nothing streamed',
    );
    return (run: run);
  }
}

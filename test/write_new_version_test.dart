// `writeNewVersion` is what every control under a reply calls: one tap starts
// one reply, and never in the place of something that is already running.
import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/llm/studio_turn_config_snapshot.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_generation_service.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_session_service.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat/editing_message_provider.dart';
import 'package:glaze_flutter/features/chat/services/saved_message_writer.dart';

/// A model that answers when the test says so.
class _HeldGenerationService extends ChatGenerationService {
  _HeldGenerationService(super.ref);

  final List<String?> guidance = [];
  final answer = Completer<void>();

  @override
  Future<ChatState> generate({
    required ChatSession session,
    ChatSession? saveSession,
    required String charId,
    required int genId,
    required ChatState currentState,
    required void Function(ChatState) onStateUpdate,
    required bool Function() isAborted,
    List<String>? previousSwipes,
    int previousSwipeId = 0,
    String? previousReasoning,
    String? previousGenTime,
    int? previousTokens,
    int? previousTtftMs,
    List<Map<String, dynamic>>? previousSwipesMeta,
    String? guidanceText,
    String guidanceType = 'GENERATION',
    String? regenTargetId,
    String? continueTargetId,
    StudioTurnConfigSnapshot? studioTurnConfig,
  }) async {
    guidance.add(guidanceText);
    await answer.future;
    return const SavedMessageWriter().writeAssistant(
      text: 'fresh',
      reasoning: null,
      currentSession: saveSession!,
      isAborted: () => false,
      previousSwipes: previousSwipes,
      previousSwipeId: previousSwipeId,
      previousSwipesMeta: previousSwipesMeta,
      regenTargetId: regenTargetId,
    );
  }
}

const _asked = ChatMessage(id: 'u', role: 'user', content: 'Hi', timestamp: 1);
const _reply = ChatMessage(
  id: 'r',
  role: 'assistant',
  content: 'two',
  swipes: ['one', 'two'],
  swipeId: 1,
  swipesMeta: [{}, {}],
  timestamp: 2,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late _HeldGenerationService service;

  Future<ChatNotifier> open(List<ChatMessage> messages) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        chatGenerationServiceProvider.overrideWith(
          (ref) => service = _HeldGenerationService(ref),
        ),
      ],
    );
    addTearDown(() async {
      if (!service.answer.isCompleted) service.answer.complete();
      await pumpEventQueue();
      container.dispose();
      ChatSessionService.clearCache();
      await db.close();
    });
    await container
        .read(characterRepoProvider)
        .put(const Character(id: 'c', name: 'Alice'));
    await container
        .read(chatRepoProvider)
        .put(
          ChatSession(
            id: 's',
            characterId: 'c',
            sessionIndex: 0,
            messages: messages,
          ),
        );
    await container.read(chatProvider('c').future);
    container.read(chatGenerationServiceProvider);
    return container.read(chatProvider('c').notifier);
  }

  ChatState state() => container.read(chatProvider('c')).value!;

  test('two taps together write one version and keep the old ones', () async {
    final notifier = await open([_asked, _reply]);
    final first = notifier.writeNewVersion('r', pastLastVersion: true);
    final second = notifier.writeNewVersion('r');
    expect(await second, isFalse);
    // Nor does a third, now that the reply is being written.
    expect(await notifier.writeNewVersion('r'), isFalse);
    expect(state().isGenerating, isTrue);
    service.answer.complete();
    expect(await first, isTrue);
    expect(service.guidance, [null]);
    expect(state().messages.last.swipes, ['one', 'two', 'fresh']);
  });

  test('instructions reach the one reply they were written for', () async {
    final notifier = await open([_asked, _reply]);
    service.answer.complete();
    await notifier.writeNewVersion('r', guidanceText: 'shorter');
    expect(service.guidance, ['shorter']);
  });

  test('a send, a reply, an image or follow-up work refuses it', () async {
    final notifier = await open([_asked, _reply]);
    final idle = state();
    for (final busy in [
      idle.copyWith(isGenerating: true),
      idle.copyWith(isSendPending: true),
      idle.copyWith(isPostGenRunning: true),
      idle.copyWith(isGeneratingImage: true),
    ]) {
      // ignore: invalid_use_of_protected_member
      notifier.state = AsyncData(busy);
      expect(await notifier.writeNewVersion('r'), isFalse);
      expect(state(), same(busy));
    }
    // ignore: invalid_use_of_protected_member
    notifier.state = AsyncData(idle);
    container.read(editingMessageIdProvider('c').notifier).state = 'r';
    expect(await notifier.writeNewVersion('r'), isFalse);
    expect(service.guidance, isEmpty);
  });

  test('only the newest message, and the arrow only past its end', () async {
    final notifier = await open([_asked, _reply.copyWith(swipeId: 0)]);
    expect(await notifier.writeNewVersion('u'), isFalse);
    expect(await notifier.writeNewVersion('r', pastLastVersion: true), isFalse);
    expect(service.guidance, isEmpty);
    service.answer.complete();
    expect(await notifier.writeNewVersion('r'), isTrue);
  });

  test('the arrow does not write a greeting, Regenerate does', () async {
    final notifier = await open([_reply]);
    expect(await notifier.writeNewVersion('r', pastLastVersion: true), isFalse);
    service.answer.complete();
    expect(await notifier.writeNewVersion('r'), isTrue);
  });

  test('a chat that ends in your message gets its reply', () async {
    final notifier = await open([_reply, _asked]);
    expect(await notifier.writeNewVersion('u', pastLastVersion: true), isFalse);
    service.answer.complete();
    expect(await notifier.writeNewVersion('u'), isTrue);
    expect(state().messages, hasLength(3));
  });
}

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/chat_repo.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/core/state/active_regex_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_session_service.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat/controllers/chat_message_ops_controller.dart';
import 'package:glaze_flutter/features/chat/state/chat_session_write_queue.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';

class _WriteScript {
  _WriteScript({this.gate, this.error});

  final Completer<void>? gate;
  final Object? error;
}

class _ControllableChatRepo extends ChatRepo {
  _ControllableChatRepo(super.db);

  final List<_WriteScript> scripts = [];
  int mutateCalls = 0;

  @override
  Future<ChatSession?> mutateMessagesWithBeforeWrite({
    required String sessionId,
    required List<ChatMessage> Function(List<ChatMessage> messages) mutate,
    required int updatedAt,
    required Future<void> Function(ChatSession before, ChatSession after)
    beforeWrite,
  }) async {
    mutateCalls++;
    final script = scripts.isNotEmpty ? scripts.removeAt(0) : null;
    if (script?.gate != null) {
      await script!.gate!.future;
    }
    if (script?.error != null) {
      throw script!.error!;
    }
    return super.mutateMessagesWithBeforeWrite(
      sessionId: sessionId,
      mutate: mutate,
      updatedAt: updatedAt,
      beforeWrite: beforeWrite,
    );
  }
}

/// Saving an edit says what became of it. A refusal that returned quietly
/// closed the editor over the old text, and the reader could not tell a lost
/// edit from a saved one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const session = ChatSession(
    id: 'char_0',
    characterId: 'char',
    sessionIndex: 0,
    messages: [
      ChatMessage(id: 'm1', role: 'user', content: 'Hello'),
      ChatMessage(
        id: 'm2',
        role: 'assistant',
        content: 'Reply',
        reasoning: 'Thought',
      ),
    ],
  );

  const otherSession = ChatSession(
    id: 'char_1',
    characterId: 'char',
    sessionIndex: 1,
    messages: [
      ChatMessage(id: 'o1', role: 'user', content: 'Other chat message'),
    ],
  );

  late AppDatabase db;
  late _ControllableChatRepo controllableRepo;
  late ProviderContainer container;
  late AsyncValue<ChatState> state;
  late List<ChatSession> published;
  late Provider<ChatMessageOpsController> controllerProvider;
  late List<PresetRegex> regexes;
  late ChatSessionWriteQueue writes;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ChatSessionService.clearCache();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    controllableRepo = _ControllableChatRepo(db);
    regexes = const [];
    container = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        chatRepoProvider.overrideWithValue(controllableRepo),
        activeRegexesProvider.overrideWith((ref, _) async => regexes),
      ],
    );
    await container.read(chatRepoProvider).put(session);
    state = const AsyncData(ChatState(session: session));
    published = [];
    writes = ChatSessionWriteQueue();
    controllerProvider = Provider(
      (ref) => ChatMessageOpsController(
        ref: ref,
        charId: 'char',
        setState: (next) {
          state = next;
          final session = next.value?.session;
          if (session != null) published.add(session);
        },
        getState: () => state,
        invalidateHistory: () {},
        writes: writes,
        stopSettled: () async {},
      ),
    );
  });

  tearDown(() async {
    GlazeToast.hide();
    ChatSessionService.clearCache();
    container.dispose();
    await db.close();
  });

  ChatMessageOpsController controller() => container.read(controllerProvider);

  // The edit is painted first and written behind it: wait for the write.
  Future<ChatSession> stored([String id = 'char_0']) async {
    await writes.settle();
    return (await container.read(chatRepoProvider).getById(id))!;
  }

  test('a saved edit lands in the chat and says so', () async {
    final outcome = await controller().editMessage(0, 'Hello there');

    expect(outcome, MessageEditOutcome.saved);
    expect((await stored()).messages.first.content, 'Hello there');
    expect(published.last.messages.first.content, 'Hello there');
  });

  test('think tags set the reasoning apart from the text', () async {
    final outcome = await controller().editMessage(
      1,
      '<think>\nNew thought\n</think>\nNew reply',
      tagStart: '<think>',
      tagEnd: '</think>',
    );

    expect(outcome, MessageEditOutcome.saved);
    final message = (await stored()).messages[1];
    expect(message.content, 'New reply');
    expect(message.reasoning, 'New thought');
  });

  test('the text the message already has is nothing to save', () async {
    final outcome = await controller().editMessage(0, 'Hello');

    expect(outcome, MessageEditOutcome.unchanged);
    expect(published, isEmpty);
  });

  test('a save without changes still applies run-on-edit scripts', () async {
    regexes = const [
      PresetRegex(
        id: 'r1',
        name: 'Greeting',
        regex: 'Hello',
        replacement: 'Hi',
        runOnEdit: true,
      ),
    ];

    final outcome = await controller().editMessage(0, 'Hello');

    expect(outcome, MessageEditOutcome.saved);
    expect((await stored()).messages.first.content, 'Hi');
    expect(published.last.messages.first.content, 'Hi');
  });

  test('a script that changes nothing leaves the save unchanged', () async {
    regexes = const [
      PresetRegex(
        id: 'r1',
        name: 'No match',
        regex: 'Goodbye',
        replacement: 'Bye',
        runOnEdit: true,
      ),
    ];

    final outcome = await controller().editMessage(0, 'Hello');

    expect(outcome, MessageEditOutcome.unchanged);
    expect(published, isEmpty);
  });

  test('an edit is refused, and says busy, while the chat works', () async {
    for (final busy in [
      const ChatState(session: session, isGenerating: true),
      const ChatState(session: session, isGeneratingImage: true),
      const ChatState(session: session, isPostGenRunning: true),
      const ChatState(session: session, isStopping: true),
    ]) {
      state = AsyncData(busy);

      final outcome = await controller().editMessage(0, 'Hello there');

      expect(outcome, MessageEditOutcome.busy);
    }
    expect((await stored()).messages.first.content, 'Hello');
    expect(published, isEmpty);
  });

  test('a message past the end of the chat is gone', () async {
    expect(
      await controller().editMessage(5, 'Hello there'),
      MessageEditOutcome.gone,
    );
  });

  test('the bubble takes the edit before the database does', () async {
    final gate = Completer<void>();
    controllableRepo.scripts.add(_WriteScript(gate: gate));

    final outcome = await controller().editMessage(0, 'Hello there');

    expect(outcome, MessageEditOutcome.saved);
    expect(published.single.messages.first.content, 'Hello there');
    // Database has not received the write yet while the gate is closed.
    final beforeCommit = (await container
        .read(chatRepoProvider)
        .getById('char_0'))!;
    expect(beforeCommit.messages.first.content, 'Hello');

    gate.complete();
    expect((await stored()).messages.first.content, 'Hello there');
  });

  test('an edit of a message deleted under the editor is not written, '
      'and the chat shows the row as it is', () async {
    await container
        .read(chatRepoProvider)
        .mutateMessages(
          sessionId: 'char_0',
          updatedAt: 10,
          mutate: (messages) => messages..removeAt(0),
        );

    await controller().editMessage(0, 'Hello there');

    expect((await stored()).messages.map((m) => m.id), ['m2']);
    expect(published.last.messages.map((m) => m.id), ['m2']);
  });

  test(
    'repeated rapid edits to the same message never flash stale text and keep the newest edit',
    () async {
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      controllableRepo.scripts.addAll([
        _WriteScript(gate: firstGate),
        _WriteScript(gate: secondGate),
      ]);

      expect(
        await controller().editMessage(0, 'First edit'),
        MessageEditOutcome.saved,
      );
      expect(state.value!.session!.messages.first.content, 'First edit');

      expect(
        await controller().editMessage(0, 'Second edit'),
        MessageEditOutcome.saved,
      );
      expect(state.value!.session!.messages.first.content, 'Second edit');

      // Completing the first write must not overwrite the newer optimistic UI.
      firstGate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(state.value!.session!.messages.first.content, 'Second edit');
      expect(
        published.last.messages.first.content,
        'Second edit',
        reason: 'stale publication token must not repaint First edit',
      );

      secondGate.complete();
      expect((await stored()).messages.first.content, 'Second edit');
      expect(state.value!.session!.messages.first.content, 'Second edit');
    },
  );

  test(
    'editing different messages while a prior write is pending persists both without stale flicker',
    () async {
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      controllableRepo.scripts.addAll([
        _WriteScript(gate: firstGate),
        _WriteScript(gate: secondGate),
      ]);

      expect(
        await controller().editMessage(0, 'Edited m1'),
        MessageEditOutcome.saved,
      );
      expect(
        await controller().editMessage(1, 'Edited m2'),
        MessageEditOutcome.saved,
      );
      expect(state.value!.session!.messages.map((m) => m.content), [
        'Edited m1',
        'Edited m2',
      ]);

      firstGate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      // Stale commit for m1 must not revert m2 back to 'Reply'.
      expect(state.value!.session!.messages.map((m) => m.content), [
        'Edited m1',
        'Edited m2',
      ]);

      secondGate.complete();
      final persisted = await stored();
      expect(persisted.messages.map((m) => m.content), [
        'Edited m1',
        'Edited m2',
      ]);
      expect(state.value!.session!.messages.map((m) => m.content), [
        'Edited m1',
        'Edited m2',
      ]);
    },
  );

  test(
    'a failed earlier write never rolls back a newer edit on the same message',
    () async {
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      controllableRepo.scripts.addAll([
        _WriteScript(gate: firstGate, error: StateError('transient IO error')),
        _WriteScript(gate: secondGate),
      ]);

      expect(
        await controller().editMessage(0, 'First doomed edit'),
        MessageEditOutcome.saved,
      );
      expect(
        await controller().editMessage(0, 'Second surviving edit'),
        MessageEditOutcome.saved,
      );

      firstGate.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      // Rollback for edit 1 must see that edit 2 owns the session and leave it alone.
      expect(
        state.value!.session!.messages.first.content,
        'Second surviving edit',
      );

      secondGate.complete();
      expect((await stored()).messages.first.content, 'Second surviving edit');
      expect(
        state.value!.session!.messages.first.content,
        'Second surviving edit',
      );
    },
  );

  test(
    'a failed write on one message still lets a subsequent edit on another message succeed cleanly',
    () async {
      final firstGate = Completer<void>();
      final secondGate = Completer<void>();
      controllableRepo.scripts.addAll([
        _WriteScript(gate: firstGate, error: StateError('write 1 failed')),
        _WriteScript(gate: secondGate),
      ]);

      await controller().editMessage(0, 'Failed m1');
      await controller().editMessage(1, 'Saved m2');

      firstGate.complete();
      secondGate.complete();

      final persisted = await stored();
      expect(persisted.messages.map((m) => m.content), ['Hello', 'Saved m2']);
      expect(state.value!.session!.messages.map((m) => m.content), [
        'Hello',
        'Saved m2',
      ]);
    },
  );

  test(
    'starting generation immediately after saving an edit waits for durability and sees edited text',
    () async {
      final gate = Completer<void>();
      controllableRepo.scripts.add(_WriteScript(gate: gate));

      expect(
        await controller().editMessage(0, 'Updated prompt turn'),
        MessageEditOutcome.saved,
      );

      var generationSawContent = '';
      var generationStarted = false;
      final generationFuture = () async {
        await writes.settle();
        generationStarted = true;
        final durable = (await container
            .read(chatRepoProvider)
            .getById('char_0'))!;
        generationSawContent = durable.messages.first.content;
      }();

      await Future<void>.delayed(Duration.zero);
      expect(generationStarted, isFalse);

      gate.complete();
      await generationFuture;
      expect(generationStarted, isTrue);
      expect(generationSawContent, 'Updated prompt turn');
    },
  );

  test(
    'switching sessions during a pending write does not overwrite the new session on success',
    () async {
      await container.read(chatRepoProvider).put(otherSession);
      final gate = Completer<void>();
      controllableRepo.scripts.add(_WriteScript(gate: gate));

      expect(
        await controller().editMessage(0, 'Edited in session 0'),
        MessageEditOutcome.saved,
      );

      // User switches to session 1 before the DB write completes.
      state = const AsyncData(ChatState(session: otherSession));

      gate.complete();
      final persistedA = await stored('char_0');
      expect(persistedA.messages.first.content, 'Edited in session 0');
      expect(state.value!.session!.id, 'char_1');
      expect(state.value!.session!.messages.first.content, 'Other chat message');
    },
  );

  test(
    'switching sessions during a failing write leaves the new session untouched and restores the old session cache',
    () async {
      await container.read(chatRepoProvider).put(otherSession);
      final gate = Completer<void>();
      controllableRepo.scripts.add(
        _WriteScript(gate: gate, error: StateError('disk full')),
      );

      expect(
        await controller().editMessage(0, 'Failed edit in session 0'),
        MessageEditOutcome.saved,
      );

      // User switches to session 1 while session 0's write is pending.
      state = const AsyncData(ChatState(session: otherSession));

      gate.complete();
      await writes.settle();
      await Future<void>.delayed(Duration.zero);

      // Session 1 remains untouched.
      expect(state.value!.session!.id, 'char_1');
      expect(state.value!.session!.messages.first.content, 'Other chat message');

      // Switching back to session 0 through ChatSessionService must NOT return
      // the failed optimistic edit from the static cache.
      final service = container.read(Provider((ref) => ChatSessionService(ref)));
      final reopened = await service.switchToSession('char', 0);
      expect(reopened.messages.first.content, 'Hello');
      await Future<void>.delayed(Duration.zero);
    },
  );

  test(
    'editing preserves sibling swipes, agent swipes, attachments, reasoning, and metadata',
    () async {
      const richSession = ChatSession(
        id: 'char_0',
        characterId: 'char',
        sessionIndex: 0,
        messages: [
          ChatMessage(
            id: 'm_rich',
            role: 'assistant',
            content: 'Variant two',
            reasoning: 'Old thought',
            swipes: ['Variant one', 'Variant two'],
            swipeId: 1,
            swipesMeta: [
              {'reasoning': 'First thought', 'tokens': 2},
              {'reasoning': 'Old thought', 'tokens': 2},
            ],
            agentSwipes: [
              AgentSwipe(
                content: 'Variant two',
                kind: 'final',
                reasoning: 'Old thought',
              ),
            ],
            agentSwipeId: 0,
            imagePath: 'attachments/pic.png',
            extraImagePaths: ['attachments/pic2.png'],
            isHidden: true,
            timestamp: 123456,
          ),
        ],
      );
      await container.read(chatRepoProvider).put(richSession);
      state = const AsyncData(ChatState(session: richSession));

      final outcome = await controller().editMessage(
        0,
        '<think>Updated thought</think>\nUpdated variant two',
        tagStart: '<think>',
        tagEnd: '</think>',
      );

      expect(outcome, MessageEditOutcome.saved);
      final optimisticMsg = state.value!.session!.messages.single;
      expect(optimisticMsg.content, 'Updated variant two');
      expect(optimisticMsg.reasoning, 'Updated thought');
      expect(optimisticMsg.swipes, ['Variant one', 'Updated variant two']);
      expect(optimisticMsg.swipeId, 1);
      expect(optimisticMsg.agentSwipes.single.content, 'Updated variant two');
      expect(optimisticMsg.attachments, [
        'attachments/pic.png',
        'attachments/pic2.png',
      ]);
      expect(optimisticMsg.isHidden, isTrue);
      expect(optimisticMsg.timestamp, 123456);

      // Reopen from DB and verify persistence matches.
      final persistedMsg = (await stored()).messages.single;
      expect(persistedMsg.content, 'Updated variant two');
      expect(persistedMsg.reasoning, 'Updated thought');
      expect(persistedMsg.swipes, ['Variant one', 'Updated variant two']);
      expect(persistedMsg.swipeId, 1);
      expect(persistedMsg.agentSwipes.single.content, 'Updated variant two');
      expect(persistedMsg.attachments, [
        'attachments/pic.png',
        'attachments/pic2.png',
      ]);
      expect(persistedMsg.isHidden, isTrue);
      expect(persistedMsg.timestamp, 123456);
    },
  );

  testWidgets(
    'a failed write rolls back the message and shows a visible error toast',
    (tester) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(home: Overlay(key: toastOverlayKey)),
        ),
      );

      final gate = Completer<void>();
      controllableRepo.scripts.add(
        _WriteScript(gate: gate, error: StateError('disk full')),
      );

      final outcome = await tester.runAsync(
        () => controller().editMessage(0, 'Doomed edit'),
      );
      expect(outcome, MessageEditOutcome.saved);
      expect(state.value!.session!.messages.first.content, 'Doomed edit');

      await tester.runAsync(() async {
        gate.complete();
        await writes.settle();
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();

      expect(state.value!.session!.messages.first.content, 'Hello');
      final persisted = await tester.runAsync(
        () => container.read(chatRepoProvider).getById('char_0'),
      );
      expect(persisted!.messages.first.content, 'Hello');
      // GlazeToast renders the error message on toastOverlayKey.
      expect(find.textContaining('error_edit_message_failed'), findsOneWidget);

      GlazeToast.hide();
      await tester.pump(const Duration(seconds: 3));
    },
  );
}

import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_bridge_controller.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_message_sync.dart';

void main() {
  group('Long-chat paging & sync baseline', () {
    List<ChatMessage> buildMessages(int count) => [
      for (var i = 0; i < count; i++)
        ChatMessage(
          id: 'm$i',
          role: i.isEven ? 'assistant' : 'user',
          content: 'Turn $i content for scroll baseline verification.',
          timestamp: 1767225600000 + i * 1000,
        ),
    ];

    test('1000-message session slices trailing page and steps cleanly to 0', () {
      final all = buildMessages(1000);
      final session = ChatSession(
        id: 's-long',
        characterId: 'c1',
        sessionIndex: 0,
        messages: all,
      );

      final initialStart = all.length - ChatState.initialPageSize;
      var state = ChatState(session: session, visibleStartIndex: initialStart);

      expect(state.visibleMessages.length, ChatState.initialPageSize);
      expect(state.visibleMessages.first.id, 'm980');
      expect(state.visibleMessages.last.id, 'm999');
      expect(state.hasMoreOlder, isTrue);

      final seenIds = <String>[...state.visibleMessages.map((m) => m.id)];
      while (state.hasMoreOlder) {
        final nextStart = state.visibleStartIndex > ChatState.olderPageSize
            ? state.visibleStartIndex - ChatState.olderPageSize
            : 0;
        final prependedCount = state.visibleStartIndex - nextStart;
        state = state.copyWith(visibleStartIndex: nextStart);
        seenIds.insertAll(
          0,
          state.visibleMessages.take(prependedCount).map((m) => m.id),
        );
      }

      expect(state.visibleStartIndex, 0);
      expect(state.hasMoreOlder, isFalse);
      expect(state.visibleMessages.length, 1000);
      expect(seenIds, all.map((m) => m.id).toList());
    });

    test('ChatMessageSync pages older, appends, and updates without full reset', () async {
      final all = buildMessages(400);
      final bridge = _BaselineBridge();
      const sync = ChatMessageSync();

      // 1) Initial 20-message mount at tail.
      final page1 = all.sublist(380);
      await sync.sync(
        bridge: bridge,
        oldMsgs: const [],
        newMsgs: page1,
        visibleStartIndex: 380,
        busy: false,
        sessionSwitching: false,
      );
      expect(bridge.setMessagesCalls, 1);
      expect(bridge.clearAllCalls, 0);

      // 2) Prepend 20 older messages (loadOlderMessages).
      final page2 = all.sublist(360);
      await sync.sync(
        bridge: bridge,
        oldMsgs: page1,
        newMsgs: page2,
        visibleStartIndex: 360,
        busy: false,
        sessionSwitching: false,
      );
      expect(bridge.prependCalls, 1);
      expect(bridge.lastPrependedIds.length, 20);
      expect(bridge.clearAllCalls, 0);

      // 3) Append new user/assistant pair at tail.
      final appended = [
        ...page2,
        ChatMessage(id: 'm400', role: 'user', content: 'Next', timestamp: 2),
      ];
      await sync.sync(
        bridge: bridge,
        oldMsgs: page2,
        newMsgs: appended,
        visibleStartIndex: 360,
        busy: false,
        sessionSwitching: false,
      );
      expect(bridge.appendCalls, 1);
      expect(bridge.clearAllCalls, 0);

      // 4) Edit single message inside a 41-message loaded window.
      final edited = [
        ...appended.sublist(0, 10),
        appended[10].copyWith(content: 'Edited content'),
        ...appended.sublist(11),
      ];
      await sync.sync(
        bridge: bridge,
        oldMsgs: appended,
        newMsgs: edited,
        visibleStartIndex: 360,
        busy: false,
        sessionSwitching: false,
      );
      expect(bridge.updatedIds, ['m370']);
      expect(bridge.clearAllCalls, 0);
    });
  });
}

class _BaselineBridge implements ChatBridgeController {
  @override
  List<PresetRegex> get displayRegexes => const [];

  int setMessagesCalls = 0;
  int clearAllCalls = 0;
  int prependCalls = 0;
  int appendCalls = 0;
  List<String> lastPrependedIds = const [];
  final List<String> updatedIds = [];

  @override
  Future<void> clearAll({bool keepPlaceholder = true}) async {
    clearAllCalls++;
  }

  @override
  Future<void> setMessages(
    List<ChatMessage> messages, {
    int visibleStartIndex = 0,
    bool preserveScroll = false,
  }) async {
    setMessagesCalls++;
  }

  @override
  Future<void> prependMessages(
    List<ChatMessage> messages, {
    int visibleStartIndex = 0,
  }) async {
    prependCalls++;
    lastPrependedIds = messages.map((m) => m.id).toList();
  }

  @override
  Future<void> appendMessages(
    List<ChatMessage> messages, {
    int startIndex = 0,
  }) async {
    appendCalls++;
  }

  @override
  Future<void> updateMessage(
    ChatMessage message, {
    bool isStreamingUpdate = false,
    bool isLast = false,
  }) async {
    updatedIds.add(message.id);
  }

  @override
  Future<void> setLastMessage(String? messageId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

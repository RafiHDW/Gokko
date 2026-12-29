import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/preset.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_bridge_controller.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_message_sync.dart';

/// Two chat changes in one rebuild both reach the page
/// (docs/audits/bugs-plugins.md, finding 3).
void main() {
  Future<List<String>> sync(
    List<ChatMessage> before,
    List<ChatMessage> after, {
    int visibleStartIndex = 0,
  }) async {
    final bridge = _RecordingBridge();
    await const ChatMessageSync().sync(
      bridge: bridge,
      oldMsgs: before,
      newMsgs: after,
      visibleStartIndex: visibleStartIndex,
      busy: true,
      sessionSwitching: false,
    );
    return bridge.calls;
  }

  final a = _msg('a'), b = _msg('b'), c = _msg('c'), d = _msg('d');

  test('older messages and a new one at once', () async {
    expect(await sync([b, c], [a, b, c, d], visibleStartIndex: 4), [
      'prepend a @4',
      'append d @7',
    ]);
  });

  test('an edit and a new message at once', () async {
    final edited = a.copyWith(content: 'edited');
    expect(await sync([a, b], [edited, b, c]), [
      'append c @2',
      'update a=edited',
    ]);
  });

  test('an edit and older messages at once', () async {
    final edited = c.copyWith(content: 'edited');
    expect(await sync([b, c], [a, b, edited]), [
      'prepend a @0',
      'update c=edited',
    ]);
  });

  test('an edit and a delete at once', () async {
    final edited = a.copyWith(content: 'edited');
    expect(await sync([a, b, c], [edited, c]), [
      'remove b',
      'update a=edited',
    ]);
  });

  test('a reasoning-only change is sent', () async {
    expect(await sync([a], [a.copyWith(reasoning: 'new')]), ['update a=a']);
  });

  test('a message put in the middle takes a full reset', () async {
    expect(await sync([a, c], [a, b, c]), ['clear', 'set a,b,c']);
  });

  test('a longer list that dropped an old message takes a full reset', () async {
    expect(await sync([a, b], [b, c, d]), ['clear', 'set b,c,d']);
  });
}

ChatMessage _msg(String id) =>
    ChatMessage(id: id, role: 'assistant', content: id, timestamp: 1);

class _RecordingBridge implements ChatBridgeController {
  @override
  List<PresetRegex> get displayRegexes => const [];

  final calls = <String>[];

  String _ids(List<ChatMessage> messages) => messages.map((m) => m.id).join(',');

  @override
  Future<void> prependMessages(
    List<ChatMessage> messages, {
    int visibleStartIndex = 0,
  }) async => calls.add('prepend ${_ids(messages)} @$visibleStartIndex');

  @override
  Future<void> appendMessages(
    List<ChatMessage> messages, {
    int startIndex = 0,
  }) async => calls.add('append ${_ids(messages)} @$startIndex');

  @override
  Future<void> updateMessage(
    ChatMessage message, {
    bool isStreamingUpdate = false,
    bool isLast = false,
  }) async => calls.add('update ${message.id}=${message.content}');

  @override
  Future<void> removeMessage(String messageId) async =>
      calls.add('remove $messageId');

  @override
  Future<void> clearAll({bool keepPlaceholder = true}) async =>
      calls.add('clear');

  @override
  Future<void> setMessages(
    List<ChatMessage> messages, {
    int visibleStartIndex = 0,
    bool preserveScroll = false,
  }) async => calls.add('set ${_ids(messages)}');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

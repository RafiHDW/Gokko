import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_message_mapper.dart';
import 'package:glaze_flutter/features/chat/services/reply_issue.dart';

import 'helpers/live_chat.dart';

/// A reply that fails part-way keeps the words that arrived.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LiveChat chat;

  setUp(() async {
    chat = await LiveChat.open(const [
      ChatMessage(id: 'u', role: 'user', content: 'Hello?'),
      ChatMessage(id: 'a', role: 'assistant', content: 'Good evening.'),
    ]);
  });
  tearDown(() => chat.close());

  Future<ChatMessage> settled(Future<void> run) async {
    await run;
    await chat.until(() => chat.idle);
    final shown = chat.state.messages.last;
    final stored = (await chat.stored('c_0')).last;
    expect(stored.content, shown.content);
    expect(stored.swipesMeta, shown.swipesMeta);
    return shown;
  }

  test('a dropped connection keeps the text of a new reply', () async {
    final (:run) = await chat.replying(
      () => chat.notifier.sendMessage('Go on'),
    );
    await chat.model.drop();
    final reply = await settled(run);

    expect(reply.content, 'Half a reply');
    expect(reply.isError, isFalse);
    expect(ReplyIssue.of(reply)?.kind, ReplyIssueKind.interrupted);
    final sent = ChatMessageMapper.toMap(
      reply,
      const ChatMessageMapperContext(isGenerating: false),
    );
    expect(sent['replyIssue'], isNotEmpty);
  });

  test('a provider error keeps the text of a new variation, and going back '
      'to the old one drops the notice', () async {
    final (:run) = await chat.replying(chat.notifier.regenerateLastAssistant);
    await chat.model.fail('Overloaded');
    final reply = await settled(run);

    expect(reply.swipes, ['Good evening.', 'Half a reply']);
    expect(reply.isError, isFalse);
    expect(ReplyIssue.of(reply)?.error, contains('Overloaded'));

    await chat.notifier.setSwipe(1, 0);
    expect(ReplyIssue.of(chat.state.messages.last), isNull);
  });

  test('a cut-off Continue keeps what it added, and one that finishes clears '
      'the notice', () async {
    var (:run) = await chat.replying(chat.notifier.continueMessage);
    await chat.model.fail('Overloaded');
    var reply = await settled(run);

    expect(reply.content, 'Good evening.\n\nHalf a reply');
    expect(ReplyIssue.of(reply)?.kind, ReplyIssueKind.interrupted);

    (:run) = await chat.replying(
      chat.notifier.continueMessage,
      text: 'The rest',
    );
    await chat.model.finish();
    reply = await settled(run);

    expect(reply.content, endsWith('Half a reply\n\nThe rest'));
    expect(ReplyIssue.of(reply), isNull);
  });

  test('an error before any text is an error bubble with its words', () async {
    final run = chat.notifier.sendMessage('Go on');
    await chat.until(() => chat.model.requests.isNotEmpty);
    await chat.model.fail('Slow down');
    final reply = await settled(run);

    expect(reply.isError, isTrue);
    expect(reply.content, contains('Slow down'));
  });

  test('a reply with nothing in it is an error, not an empty bubble', () async {
    final run = chat.notifier.sendMessage('Go on');
    await chat.until(() => chat.model.requests.isNotEmpty);
    await chat.model.finish();

    expect((await settled(run)).isError, isTrue);
  });

  test('a reply that ends without a finish signal says so', () async {
    final (:run) = await chat.replying(
      () => chat.notifier.sendMessage('Go on'),
    );
    await chat.model.closeEarly();
    final reply = await settled(run);

    expect(reply.content, 'Half a reply');
    expect(ReplyIssue.of(reply)?.kind, ReplyIssueKind.incomplete);
  });
}

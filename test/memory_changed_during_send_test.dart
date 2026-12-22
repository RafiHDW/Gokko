import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/db/repositories/memory_book_repo.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';

import 'helpers/live_chat.dart';

/// Reports the memories of a prompt as changed [stale] times.
class _ChangingRepo extends MemoryBookRepo {
  _ChangingRepo(super.db, super.ref, this.stale);

  int stale;
  int checks = 0;

  @override
  Future<bool> areEntriesCurrent(
    String sessionId,
    Iterable<MemoryEntry> expected,
  ) async {
    checks++;
    return stale-- <= 0 && await super.areEntriesCurrent(sessionId, expected);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<(LiveChat, _ChangingRepo)> open(int stale) async {
    late _ChangingRepo repo;
    final chat = await LiveChat.open(
      const [ChatMessage(id: 'm0', role: 'assistant', content: 'Hello.')],
      overrides: [
        memoryBookRepoProvider.overrideWith(
          (ref) => repo = _ChangingRepo(ref.watch(appDbProvider), ref, stale),
        ),
      ],
    );
    addTearDown(chat.close);
    await chat.container
        .read(memoryBookRepoProvider)
        .put(
          const MemoryBook(
            id: 'b',
            sessionId: 'c_0',
            entries: [
              MemoryEntry(
                id: 'e',
                title: 'Harbour',
                content: 'They met at the harbour.',
                keys: ['harbour'],
              ),
            ],
          ),
        );
    return (chat, repo);
  }

  test('a memory changed during a send costs one silent rebuild', () async {
    final (chat, repo) = await open(1);
    final reply = await chat.replying(
      () => chat.notifier.sendMessage('Back to the harbour.'),
      text: 'Gulls.',
    );
    await chat.model.finish();
    await reply.run;
    await chat.until(() => chat.idle);

    expect(repo.checks, greaterThan(1));
    expect(chat.model.requests, hasLength(1));
    expect(chat.state.messages.last.content, 'Gulls.');
    expect(chat.state.messages.any((m) => m.isError), isFalse);
  });

  test('memory that keeps changing is reported', () async {
    final (chat, repo) = await open(99);
    await chat.notifier.sendMessage('Back to the harbour.');
    await chat.until(() => chat.idle);

    expect(repo.checks, 2);
    expect(chat.model.requests, isEmpty);
    expect(chat.state.messages.last.isError, isTrue);
  });
}

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/llm/memory_draft_planner.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/memory_source_manifest.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_message_service.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_session_service.dart';
import 'package:glaze_flutter/features/memory/state/memory_book_revision_provider.dart';

final _messageServiceProvider = Provider(ChatMessageService.new);

ChatMessage _message(int i) => ChatMessage(
  id: 'm$i',
  role: i.isEven ? 'user' : 'assistant',
  content: 'Line $i',
  timestamp: i,
);

MemoryEntry _entry(String id, List<ChatMessage> sources) => MemoryEntry(
  id: id,
  title: id,
  content: 'Summary $id',
  messageIds: [for (final m in sources) m.id],
  sourceManifest: MemorySourceManifest.capture('s', sources, [
    for (final m in sources) m.id,
  ]),
);

/// [entry] the way an older build stored one it switched off.
MemoryEntry _switchedOffByOldBuild(MemoryEntry entry) {
  final json = entry.sourceManifest!.toJson()..['invalidated'] = true;
  return entry.copyWith(sourceManifest: MemorySourceManifest.fromJson(json));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ProviderContainer container;
  final messages = [for (var i = 0; i < 12; i++) _message(i)];
  final session = ChatSession(
    id: 's',
    characterId: 'c',
    sessionIndex: 0,
    messages: messages,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ChatSessionService.clearCache();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    ChatSessionService.clearCache();
    await db.close();
  });

  Future<void> store(
    ChatSession session,
    List<MemoryEntry> entries, {
    List<MemoryDraft> drafts = const [],
  }) async {
    await container.read(chatRepoProvider).put(session);
    await container
        .read(memoryBookRepoProvider)
        .put(
          MemoryBook(
            id: 'memorybook_s',
            sessionId: 's',
            entries: entries,
            pendingDrafts: drafts,
          ),
        );
  }

  Future<Map<String, bool>> usable() async {
    final book = await container
        .read(memoryBookRepoProvider)
        .getBySessionId('s');
    return {
      for (final e in book!.entries)
        e.id: e.sourceManifest?.invalidated != true,
    };
  }

  test(
    'deleting a message switches off only the memory made from it',
    () async {
      await store(
        session,
        [
          _entry('first', messages.sublist(0, 4)),
          _entry('second', messages.sublist(4, 8)),
          // An older format without a manifest is deleted, not switched off.
          const MemoryEntry(id: 'legacy', content: 'Old', messageIds: ['m8']),
        ],
        drafts: const [
          MemoryDraft(id: 'draft', messageIds: ['m9', 'm10'], content: 'Text'),
        ],
      );

      await container.read(_messageServiceProvider).deleteMessages(session, {
        1,
      });

      expect(await usable(), {'first': false, 'second': true, 'legacy': true});
      final book = await container
          .read(memoryBookRepoProvider)
          .getBySessionId('s');
      expect(book!.pendingDrafts.single.id, 'draft');
    },
  );

  test('an open memory panel is told that a message was deleted', () async {
    await store(session, [_entry('first', messages.sublist(0, 4))]);
    final before = container.read(memoryBookRevisionProvider);
    await container.read(_messageServiceProvider).deleteMessages(session, {1});
    expect(container.read(memoryBookRevisionProvider), greaterThan(before));
  });

  test('messages of a switched-off memory are offered again', () {
    final off = _entry('off', messages.sublist(0, 4));
    final plan = MemoryDraftPlanner.plan(
      book: MemoryBook(
        id: 'b',
        sessionId: 's',
        entries: [
          off.copyWith(sourceManifest: off.sourceManifest!.invalidate()),
          _entry('on', messages.sublist(4, 8)),
        ],
      ),
      messages: messages,
      interval: 4,
      lagMessages: 4,
      source: 'scan_chat',
      nowMillis: 1,
    );

    expect(plan.drafts.single.messageIds, ['m0', 'm1', 'm2', 'm3']);
  });

  test('an error bubble is not a source and does not move the ranges', () {
    final plan = MemoryDraftPlanner.plan(
      book: const MemoryBook(id: 'b', sessionId: 's'),
      messages: [
        ...messages.take(1),
        messages[1].copyWith(isError: true),
        ...messages.skip(2),
      ],
      interval: 4,
      lagMessages: 4,
      source: 'scan_chat',
      nowMillis: 1,
    );

    expect(plan.drafts.first.messageIds, ['m0', 'm2', 'm3']);
    expect(plan.drafts.last.title, '5-8');
  });

  group('memories an older build switched off', () {
    // Message m0 is gone; the count of deletions says so.
    final afterDelete = session.copyWith(
      messages: messages.sublist(1),
      sessionVars: {ChatSessionX.deletedMessagesVarKey: '1'},
    );
    final intact = _switchedOffByOldBuild(
      _entry('intact', messages.sublist(4, 8)),
    );

    Future<int> restore(ChatSession session) => container
        .read(memoryBookRepoProvider)
        .restoreMistakenlyInvalidated(session);

    test('come back when every source is still there unchanged', () async {
      final book = [
        _switchedOffByOldBuild(_entry('deleted', messages.sublist(0, 4))),
        intact,
        _switchedOffByOldBuild(_entry('edited', messages.sublist(8, 10))),
        _switchedOffByOldBuild(_entry('hidden', messages.sublist(10))),
      ];
      final chat = afterDelete.copyWith(
        messages: [
          for (final m in afterDelete.messages)
            switch (m.id) {
              'm8' => m.copyWith(content: 'Rewritten'),
              'm10' => m.copyWith(isHidden: true),
              _ => m,
            },
        ],
      );
      await store(chat, book);

      expect(await restore(chat), 2);
      expect(await usable(), {
        'deleted': false,
        'intact': true,
        'edited': false,
        'hidden': true,
      });
      expect(await restore(chat), 0);
    });

    test('stay off when nothing was ever deleted from the chat', () async {
      final untouched = session;
      await store(untouched, [intact]);
      expect(await restore(untouched), 0);
      expect(await usable(), {'intact': false});
    });

    test('stay off when a source the draft had skipped is gone', () async {
      // m0 was hidden when the memory was written: listed, but not stamped.
      final entry = _entry('skipped', messages.sublist(1, 4));
      await store(afterDelete, [
        _switchedOffByOldBuild(
          entry.copyWith(messageIds: ['m0', ...entry.messageIds]),
        ),
      ]);
      expect(await restore(afterDelete), 0);
    });

    test('stay off when the memory lost its own source', () async {
      // Two identical variations: the text matches, but the evidence is gone.
      final entry = _entry('variation', messages.sublist(4, 8));
      await store(afterDelete, [
        entry.copyWith(
          sourceManifest: entry.sourceManifest!.removeVariation('m5', 0, null),
        ),
      ]);
      expect(await restore(afterDelete), 0);
    });

    test('come back by opening the chat', () async {
      await container
          .read(characterRepoProvider)
          .put(const Character(id: 'c', name: 'C', currentSessionIndex: 0));
      await store(afterDelete, [intact]);

      await container.read(chatProvider('c').future);
      for (
        var i = 0;
        i < 100 && container.read(memoryBookRevisionProvider) == 0;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }

      expect(container.read(memoryBookRevisionProvider), 1);
      expect(await usable(), {'intact': true});
    });
  });
}

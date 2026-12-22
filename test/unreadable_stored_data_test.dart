import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart' hide ChatSummary;
import 'package:glaze_flutter/core/db/app_db.dart' as rows show ChatSummary;
import 'package:glaze_flutter/core/db/repositories/character_repo.dart';
import 'package:glaze_flutter/core/db/repositories/chat_repo.dart';
import 'package:glaze_flutter/core/db/repositories/global_variables_repo.dart';
import 'package:glaze_flutter/core/db/repositories/studio_preset_repo.dart';
import 'package:glaze_flutter/core/llm/summary_service.dart';
import 'package:glaze_flutter/core/db/repositories/summary_repo.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/memory_book_codec.dart';
import 'package:glaze_flutter/core/models/summary_block.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What this build cannot read shows as missing, but the next save must not
/// make that permanent. Lorebooks have their own test
/// (`lorebook_unreadable_entries_test.dart`).
void main() {
  late AppDatabase db;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });
  tearDown(() => db.close());

  group('memory book', () {
    const good = {'id': 'good', 'content': 'kept'};
    const future = {
      'id': 'future',
      'content': {'from': 'a newer app'},
    };
    const draft = {'id': 'draft_1', 'content': 'draft'};

    late ProviderContainer container;
    setUp(() {
      container = ProviderContainer(
        overrides: [appDbProvider.overrideWithValue(db)],
      );
      addTearDown(container.dispose);
    });

    Future<void> store({
      Object entries = const [good, future],
      Object drafts = const [draft, future],
      String settings = '{}',
    }) => db
        .into(db.memoryBookRows)
        .insert(
          MemoryBookRowsCompanion.insert(
            sessionId: 's',
            entriesJson: Value(
              entries is String ? entries : jsonEncode(entries),
            ),
            pendingDraftsJson: Value(jsonEncode(drafts)),
            settingsJson: Value(settings),
          ),
        );
    Future<MemoryBookRow> row() => db.select(db.memoryBookRows).getSingle();

    test('one unreadable entry does not empty it', () async {
      await store();
      final book = (await container
          .read(memoryBookRepoProvider)
          .getBySessionId('s'))!;
      expect(book.entries.single.id, 'good');
      expect(book.pendingDrafts.single.id, 'draft_1');
      expect(book.unreadableEntries, [future]);
      expect(book.unreadableDrafts, [future]);
    });

    test('a save keeps what it could not read', () async {
      await store(settings: '{"maxInjectedEntries":"many"}');
      final repo = container.read(memoryBookRepoProvider);
      expect(await repo.deleteEntry(sessionId: 's', entryId: 'good'), isTrue);
      // Also one that never saw the stored book.
      await repo.put(const MemoryBook(id: 'memorybook_s', sessionId: 's'));

      expect(jsonDecode((await row()).entriesJson), [future]);
      expect(jsonDecode((await row()).pendingDraftsJson), [future]);
      expect((await row()).settingsJson, '{"maxInjectedEntries":"many"}');
    });

    test('settings the reader changes replace unreadable ones', () async {
      await store(settings: '{"maxInjectedEntries":"many"}');
      final repo = container.read(memoryBookRepoProvider);
      final book = (await repo.getBySessionId('s'))!;
      await repo.put(
        book.copyWith(settings: book.settings.copyWith(maxInjectedEntries: 3)),
      );
      expect(
        jsonDecode((await row()).settingsJson),
        containsPair('maxInjectedEntries', 3),
      );
    });

    test('entries that are no list are kept whole', () async {
      await store(entries: '[{"id":"cut o');
      final repo = container.read(memoryBookRepoProvider);
      final book = (await repo.getBySessionId('s'))!;
      expect(MemoryBookCodec.isDamaged(book), isTrue);
      await repo.put(book);
      expect(jsonDecode((await row()).entriesJson), ['[{"id":"cut o']);
    });

    test('a copy for another device carries them there and back', () {
      final book = MemoryBookCodec.decodeBook({
        'id': 'memorybook_s',
        'sessionId': 's',
        'entries': [good, future],
        'pendingDrafts': [future],
      });
      expect(book.entries.single.id, 'good');
      final sent = MemoryBookCodec.encodeBook(book);
      expect(sent['entries'], [containsPair('id', 'good'), future]);
      expect(sent['pendingDrafts'], [future]);
      expect(
        MemoryBookCodec.decodeBook(
          jsonDecode(jsonEncode(sent)) as Map<String, dynamic>,
        ),
        book,
      );
    });
  });

  group('summary', () {
    const good = {'id': 'good', 'level': 0, 'content': 'kept'};
    const future = {'id': 'future', 'content': 'x', 'sourceHash': 7};

    test('one unreadable block does not empty the chain, nor get lost by a '
        'save', () async {
      final repo = SummaryRepo(db);
      await repo.putSynced(
        sessionId: 's',
        content: 'kept',
        messageCount: 1,
        enabled: true,
        prompt: null,
        updatedAt: 1,
        blocksJson: jsonEncode([good, future]),
      );
      final service = SummaryService(repo);
      expect((await service.getBlocks('s')).single.id, 'good');

      await service.mutateBlocks(
        sessionId: 's',
        messages: const [],
        change: (blocks) => [blocks.single.copyWith(content: 'edited')],
      );
      List<dynamic> stored(rows.ChatSummary? row) =>
          jsonDecode(row!.blocksJson!) as List;
      expect(stored(await repo.get('s')), [
        containsPair('content', 'edited'),
        future,
      ]);

      await service.saveBlocks(sessionId: 's', blocks: [], messages: const []);
      expect(stored(await repo.get('s')), [future]);
    });

    test('a readable list is replaced as it is', () {
      expect(SummaryBlock.keepUnreadable('[]', jsonEncode([good])), '[]');
    });
  });

  group('Studio preset', () {
    test('parts it cannot read survive a rename', () async {
      final repo = StudioPresetRepo(db);
      const agents = '[{"id":"a","controllerId":"continuity","enabled":"?"}]';
      const runtime = '{"broadcastBlocks":"not a list"}';
      await db
          .into(db.studioPresetRows)
          .insert(
            StudioPresetRowsCompanion.insert(
              presetId: 'p',
              name: 'Old',
              blocksJson: const Value('[{"id":"cut o'),
              agentsJson: const Value(agents),
              agentEnabledJson: const Value('{"cut'),
              runtimeSettingsJson: const Value(runtime),
            ),
          );
      final preset = (await repo.getById('p'))!;
      expect(preset.agents, isEmpty, reason: 'the test needs unreadable data');

      await repo.upsert(preset.copyWith(name: 'New'));

      final row = await (db.select(
        db.studioPresetRows,
      )..where((t) => t.presetId.equals('p'))).getSingle();
      expect(row.name, 'New');
      expect(row.blocksJson, '[{"id":"cut o');
      expect(row.agentsJson, agents);
      expect(row.agentEnabledJson, '{"cut');
      expect(row.runtimeSettingsJson, runtime);
    });
  });

  group('chat', () {
    const note = '{"content":"stay in the rain","depth":"deep"}';
    late ChatRepo repo;

    setUp(() async {
      repo = ChatRepo(db);
      await repo.put(
        const ChatSession(id: 's', characterId: 'c', sessionIndex: 0),
      );
    });
    Future<ChatSessionRow> row() => db.select(db.chatSessions).getSingle();

    test("an author's note it cannot read survives other changes", () async {
      await db.customStatement(
        'UPDATE chat_sessions SET authors_note_json = ?',
        [note],
      );
      await repo.mutateSession(
        sessionId: 's',
        mutate: (s) => s.copyWith(draft: 'hello'),
      );
      expect((await row()).draft, 'hello');
      expect((await row()).authorsNoteJson, note);
    });

    test("an author's note it can read is still removed", () async {
      await repo.mutateSession(
        sessionId: 's',
        mutate: (s) => s.copyWith(authorsNote: const AuthorsNote(content: 'x')),
      );
      await repo.mutateSession(
        sessionId: 's',
        mutate: (s) => s.copyWith(authorsNote: null),
      );
      expect((await row()).authorsNoteJson, isNull);
    });

    test('variables it cannot read are not written over', () async {
      await db.customStatement(
        "UPDATE chat_sessions SET session_vars_json = '{\"cut'",
      );
      await expectLater(
        repo.updateSessionVarsJson('s', (vars) => {...vars, 'a': '1'}),
        throwsFormatException,
      );
      expect((await row()).sessionVarsJson, '{"cut');
    });
  });

  test('character extensions it cannot read are not written over', () async {
    final repo = CharacterRepo(db);
    await repo.put(const Character(id: 'c', name: 'Mia'));
    await db.customStatement("UPDATE characters SET extensions_json = '[1]'");
    await expectLater(
      repo.updateExtensionsJson('c', (map) => {...map, 'a': 1}),
      throwsFormatException,
    );
    expect((await db.select(db.characters).getSingle()).extensionsJson, '[1]');
  });

  test('global variables it cannot read are set aside', () async {
    const key = 'glaze.global_variables';
    SharedPreferences.setMockInitialValues({key: '{"cut'});
    final repo = GlobalVariablesRepo.withPrefsLoader(
      SharedPreferences.getInstance,
    );
    await repo.update((vars) => {...vars, 'a': 1});
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString(key)!), {'a': 1});
    expect(prefs.getString('$key.unreadable'), '{"cut');
  });
}

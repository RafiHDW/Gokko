import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/memory_source_manifest.dart';
import 'package:glaze_flutter/core/models/summary_block.dart';
import 'package:glaze_flutter/core/services/chat_file_memory.dart';
import 'package:glaze_flutter/core/services/chat_import_export.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_actions_service.dart';

import 'helpers/live_chat.dart';

/// An exported chat carries its memories and summary, and an import puts them
/// back in the new chat.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const messages = [
    ChatMessage(id: 'u0', role: 'user', content: 'Привет 👋'),
    ChatMessage(id: 'a0', role: 'assistant', content: 'Hello\nthere'),
    ChatMessage(id: 'u1', role: 'user', content: 'Go on'),
    ChatMessage(id: 'a1', role: 'assistant', content: 'Then it rained'),
  ];

  late LiveChat chat;
  late Directory dir;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('chat_export_memory');
    chat = await LiveChat.open(messages);
  });
  tearDown(() async {
    await chat.close();
    dir.deleteSync(recursive: true);
  });

  final book = MemoryBook(
    id: 'memorybook_c_0',
    sessionId: 'c_0',
    entries: [
      MemoryEntry(
        id: 'told',
        title: 'Rain',
        content: 'They met in the rain.',
        messageIds: const ['u0', 'a0'],
        sourceManifest: MemorySourceManifest.capture(
          'c_0',
          messages.take(2).toList(),
          const ['u0', 'a0'],
        ),
      ),
      const MemoryEntry(id: 'by_hand', content: 'She hates tea.'),
    ],
    pendingDrafts: const [
      MemoryDraft(id: 'draft', messageIds: ['u1', 'a1']),
    ],
  );

  final blocks = SummaryBlock.encodeList([
    SummaryBlock(
      id: 'b1',
      level: 1,
      content: 'A meeting.',
      messageIds: const ['u0', 'a0'],
      sourceHash: SummaryChain.fingerprint(const [
        'u0',
        'a0',
      ], SummaryChain.index(messages)),
    ),
  ]);

  Future<String> exported(ChatFileMemory? memory) async {
    final result = await exportChatAsJsonl(
      session: const ChatSession(
        id: 'c_0',
        characterId: 'c',
        sessionIndex: 0,
        messages: messages,
      ),
      character: const Character(id: 'c', name: 'Mirelle'),
      outputDir: dir.path,
      memory: memory,
    );
    return File(result.filePath).readAsStringSync();
  }

  Future<ChatImportSaveResult> import(String file) => chat.container
      .read(chatActionsServiceProvider)
      .importChatFromResult('c', importChatFromJsonlString(file));

  test('memories and summary come back in the imported chat', () async {
    final saved = await import(
      await exported(
        ChatFileMemory.of(
          book: book,
          summary: ChatFileSummary(
            content: 'A meeting.',
            messageCount: 2,
            enabled: false,
            prompt: 'Short',
            blocksJson: blocks,
          ),
        ),
      ),
    );
    final id = saved.sessionId!;
    expect(id, isNot('c_0'));
    expect(saved.memoryUnreadable, isFalse);

    final stored = (await chat.container
        .read(memoryBookRepoProvider)
        .getBySessionId(id))!;
    expect(stored.entries.map((e) => e.content), [
      'They met in the rain.',
      'She hates tea.',
    ]);
    expect(stored.entries.map((e) => e.id), ['told@$id', 'by_hand@$id']);
    expect(stored.pendingDrafts.single.messageIds, ['u1', 'a1']);
    final session = (await chat.container.read(chatRepoProvider).getById(id))!;
    expect(
      session.messages.map((m) => m.id),
      containsAll(stored.entries.first.messageIds),
    );
    expect(stored.entries.first.sourceManifest!.invalidated, isFalse);

    final summary = (await chat.container.read(summaryRepoProvider).get(id))!;
    expect(summary.content, 'A meeting.');
    expect(summary.enabled, isFalse);
    expect(summary.prompt, 'Short');
    final block = SummaryBlock.decodeList(summary.blocksJson).single;
    expect(
      SummaryChain.isStale(block, SummaryChain.index(session.messages)),
      isFalse,
    );
  });

  test('the file stays a SillyTavern chat', () async {
    final lines = const LineSplitter()
        .convert(await exported(ChatFileMemory.of(book: book)))
        .map((l) => jsonDecode(l) as Map<String, dynamic>)
        .toList();
    expect(lines, hasLength(messages.length + 1));
    expect(lines.first.keys, [
      'user_name',
      'character_name',
      'create_date',
      'chat_metadata',
    ]);
    expect(lines.skip(1).map((l) => l['mes']), messages.map((m) => m.content));
    expect(lines.first.toString(), isNot(contains('settings')));
  });

  test('a chat with nothing to remember exports none', () async {
    expect(
      ChatFileMemory.of(
        book: const MemoryBook(id: 'memorybook_c_0', sessionId: 'c_0'),
        summary: const ChatFileSummary(content: ' '),
      ),
      isNull,
    );
    expect(await exported(null), isNot(contains(ChatFileMemory.metadataKey)));
  });

  test('a broken memory costs the memory, not the chat', () async {
    for (final broken in <Object>[
      'text',
      {'book': 'text'},
      {'summary': <String, Object?>{}},
    ]) {
      final lines = (await exported(null)).split('\n');
      final header = jsonDecode(lines.first) as Map<String, dynamic>;
      (header['chat_metadata'] as Map)[ChatFileMemory.metadataKey] = broken;
      lines[0] = jsonEncode(header);
      final result = importChatFromJsonlString(lines.join('\n'));
      expect(result.messages, hasLength(messages.length));
      expect(result.skipped, 0);
      expect(result.memory, isNull);
      expect(result.memoryUnreadable, isTrue);
    }
  });
}

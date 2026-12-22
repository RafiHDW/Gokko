import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/llm/history_assembler.dart';
import 'package:glaze_flutter/core/llm/memory_selector.dart';
import 'package:glaze_flutter/core/llm/prompt/memory_block_injector.dart';
import 'package:glaze_flutter/core/llm/prompt_builder.dart';
import 'package:glaze_flutter/core/llm/request_tokens.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/preset.dart';

/// Which memories fit changes with nearly every reply. A provider's prompt
/// cache reuses a request only up to its first change, so they sit next to the
/// newest message, with the whole chat unchanged in front of them.
const _block = PresetBlock(
  id: 'memory',
  name: 'Memory Book',
  role: 'system',
  content: '',
  isStatic: true,
);

const _history = [
  ChatMessage(id: 'm1', role: 'user', content: 'First question'),
  ChatMessage(id: 'm2', role: 'assistant', content: 'First answer'),
  ChatMessage(id: 'm3', role: 'user', content: 'Second question'),
  ChatMessage(id: 'm4', role: 'assistant', content: 'Second answer'),
  ChatMessage(id: 'm5', role: 'user', content: 'Third question'),
];

PromptResult _build(
  List<ChatMessage> history,
  String memory, {
  List<PresetBlock> memoryBlocks = const [_block],
}) => buildPrompt(
  PromptPayload(
    character: Character(id: 'c1', name: 'Alice'),
    preset: Preset(
      id: 'p1',
      name: 'Prompt',
      blocks: [
        const PresetBlock(
          id: 'main',
          name: 'Main',
          role: 'system',
          content: 'Play the part.',
        ),
        ...memoryBlocks,
        const PresetBlock(
          id: 'chat_history',
          name: 'History',
          role: 'system',
          content: '',
        ),
      ],
    ),
    history: history,
    apiConfig: const ApiConfig(id: 'api', name: 'API'),
    memorySelection: MemorySelector.select(
      MemorySelectionInput(
        entries: [
          MemoryEntry(
            id: memory,
            title: memory,
            keys: const ['bridge'],
            content: 'What happened: $memory',
            messageIds: const ['gone'],
          ),
        ],
        keywordMatchedTerms: {
          memory: const ['bridge'],
        },
        maxInjectionTokens: 5000,
        maxInjectedEntries: 1,
      ),
    ),
    memoryInjectionTarget: 'hard_block',
  ),
);

PromptMessage _message(
  String role,
  String text, {
  String? block,
  bool history = false,
}) => PromptMessage(
  role: role,
  content: text,
  blockId: block,
  isHistory: history,
);

void main() {
  for (final (name, blocks) in [
    ('the preset\'s Memory Book block', const [_block]),
    ('the block Gokko adds', const <PresetBlock>[]),
  ]) {
    test('$name is sent inside the newest user message', () {
      final result = _build(_history, 'the bridge', memoryBlocks: blocks);
      final request = buildApiMessages(result.messages);

      expect(request.map((m) => m['role']), [
        'system',
        'user',
        'assistant',
        'user',
        'assistant',
        'user',
      ]);
      final newest = request.last['content'] as String;
      expect(newest, contains('What happened: the bridge'));
      expect(newest, endsWith('Third question'));
      expect(result.breakdown.totalTokens, countRequestTokens(request));
    });
  }

  test('other memories leave everything before the newest turn as it was', () {
    final first = buildApiMessages(_build(_history, 'the bridge').messages);
    final second = buildApiMessages(
      _build([
        ..._history,
        const ChatMessage(id: 'm6', role: 'assistant', content: 'Third answer'),
        const ChatMessage(id: 'm7', role: 'user', content: 'Fourth question'),
      ], 'the harbour').messages,
    );

    // All but the message the memories were in, which goes back to its text.
    expect(second.take(first.length - 1), first.take(first.length - 1));
    expect(second[first.length - 1]['content'], 'Third question');
    expect(second.last['content'], contains('What happened: the harbour'));
  });

  test('a prompt with Studio canon blocks keeps its order', () {
    final messages = [
      _message('system', 'Memories', block: 'memory'),
      _message('system', 'State', block: 'current_character_state'),
      _message('user', 'Hello', history: true),
    ];
    placeRecalledContextNearNewest(messages);
    expect(messages.map((m) => m.content), ['Memories', 'State', 'Hello']);
  });

  test('a chat with no user message keeps the memories in front', () {
    final messages = [
      _message('system', 'Memories', block: 'memory'),
      _message('assistant', 'Greeting', history: true),
    ];
    placeRecalledContextNearNewest(messages);
    expect(messages.map((m) => m.content), ['Memories', 'Greeting']);
    expect(foldRecalledContext(messages), hasLength(2));
  });
}

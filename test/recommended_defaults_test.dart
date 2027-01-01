import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/llm/context_calculator.dart';
import 'package:glaze_flutter/core/llm/history_assembler.dart';
import 'package:glaze_flutter/core/llm/history_trim.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/core/models/summary_block.dart';
import 'package:glaze_flutter/core/state/memory_settings_provider.dart';
import 'package:glaze_flutter/core/state/summary_providers.dart';
import 'package:glaze_flutter/features/chat/services/summary_generation_service.dart';

ProviderContainer _container(Map<String, Object> prefs) {
  SharedPreferences.setMockInitialValues(prefs);
  final container = ProviderContainer();
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('untouched settings', () {
    test('compact and remember by themselves', () async {
      final container = _container({});
      final summary = await container.read(
        summaryCompactionSettingsProvider.future,
      );
      expect(summary.autoEnabled, isTrue);
      expect(summary.triggerPercent, 75);
      expect(summary.compactToPercent, 50);

      await container.read(memoryGlobalSettingsProvider.notifier).load();
      final memory = container.read(memoryGlobalSettingsProvider);
      expect(memory.autoGenerateEnabled, isTrue);
      expect(memory.autoApproveEnabled, isTrue);
      expect(memory.maxInjectedEntries, 5);
      // The book's own copy opens on the same values.
      const book = MemoryBookSettings();
      expect(book.autoGenerateEnabled, memory.autoGenerateEnabled);
      expect(book.autoApproveEnabled, memory.autoApproveEnabled);
      expect(book.maxInjectedEntries, memory.maxInjectedEntries);
    });

    test('a new connection trims in blocks and marks a steady prefix', () {
      const config = ApiConfig(id: 'a', name: 'A');
      expect(config.historyTrimMode, HistoryTrimMode.stepped);
      expect(config.cacheControlTtl, 'auto');
      expect(config.cacheBreakpointMode, 'stable_prefix');
    });

    test('compaction starts before the trim for every usual window', () {
      const summary = SummaryCompactionSettings();
      const config = ApiConfig(id: 'a', name: 'A');
      for (final context in [16000, 32000, 64000, 80000, 128000, 200000]) {
        final usable = context - config.maxTokens;
        expect(
          usable * summary.triggerPercent ~/ 100,
          lessThan(context * config.historyTrimTriggerPercent ~/ 100),
          reason: '$context',
        );
        expect(
          summary.compactToTokens(usable),
          lessThan(usable * summary.triggerPercent ~/ 100),
        );
      }
    });
  });

  group('saved before the defaults changed', () {
    test('compaction and memory stay as they were', () async {
      final container = _container({
        'summaryCompaction': jsonEncode({'triggerPercent': 80}),
        'memorySettings': jsonEncode({'batchSize': 2}),
      });
      final summary = await container.read(
        summaryCompactionSettingsProvider.future,
      );
      expect(summary.autoEnabled, isFalse);
      expect(summary.compactToPercent, 80);

      await container.read(memoryGlobalSettingsProvider.notifier).load();
      final memory = container.read(memoryGlobalSettingsProvider);
      expect(memory.autoGenerateEnabled, isFalse);
      expect(memory.autoApproveEnabled, isFalse);
      expect(memory.maxInjectedEntries, 7);
    });

    test('the old memory search limit is raised once', () async {
      Future<int> loaded(Map<String, Object?> saved) async {
        final container = _container({'memorySettings': jsonEncode(saved)});
        await container.read(memoryGlobalSettingsProvider.notifier).load();
        return container.read(memoryGlobalSettingsProvider).queryMaxChars;
      }

      expect(const MemoryGlobalSettings().queryMaxChars, 5000);
      expect(await loaded({'queryMaxChars': 1500}), 5000);
      expect(await loaded({'queryMaxChars': 750}), 750);
      // Picked after the raise: it is a choice, not the old default.
      expect(
        await loaded(const MemoryGlobalSettings(queryMaxChars: 1500).toJson()),
        1500,
      );
    });

    test('the old interval setting keeps auto-summary off', () async {
      final container = _container({'summaryAutoInterval': 0});
      final summary = await container.read(
        summaryCompactionSettingsProvider.future,
      );
      expect(summary.autoEnabled, isFalse);
    });

    test('a connection keeps its trim, cache and reply limit', () {
      final config = ApiConfig.fromJson(const {'id': 'a', 'name': 'A'});
      expect(config.maxTokens, 1500);
      expect(config.historyTrimMode, HistoryTrimMode.sliding);
      expect(config.cacheControlTtl, 'off');
      expect(config.cacheBreakpointMode, 'depth');
    });
  });

  test('a block retells ten times its size, more only for a backlog', () {
    int cap(int backlog, {int input = 60000}) =>
        SummaryGenerationService.sourceCapFor(
          backlogTokens: backlog,
          inputCap: input,
          settings: const SummaryCompactionSettings(),
        );
    expect(cap(30000), 10000);
    expect(cap(120000), 20000);
    expect(cap(900000), 60000);
    expect(cap(30000, input: 6000), 6000);
  });

  test('a merge takes at most the blocks it may', () {
    final messages = [
      for (var i = 0; i < 8; i++)
        ChatMessage(id: 'm$i', role: 'user', content: 'Text $i'),
    ];
    final index = SummaryChain.index(messages);
    final blocks = [
      for (var i = 0; i < 6; i++)
        SummaryBlock(
          id: 'b$i',
          level: 1,
          content: 'Block $i',
          messageIds: ['m$i'],
          sourceHash: SummaryChain.fingerprint(['m$i'], index),
          tokens: 100,
          createdAt: i,
        ),
    ];
    List<String> parts(int? max) => [
      for (final b in SummaryChain.mergeCandidate(
        blocks,
        messages,
        maxInputTokens: 10000,
        maxBlocks: max,
      ))
        b.id,
    ];
    expect(parts(4), ['b0', 'b1', 'b2', 'b3']);
    expect(parts(null), hasLength(6));
  });

  test('a compaction that covered the anchor cuts nothing further', () {
    // The history a run left: past the refill line, but it fits.
    final history = [
      for (var i = 0; i < 6; i++)
        PromptMessage(
          role: i.isEven ? 'user' : 'assistant',
          content: 'word ' * 800,
          isHistory: true,
          sourceMessageId: 'm$i',
        ),
    ];
    for (final anchor in ['covered', null]) {
      final result = ContextCalculator(
        contextSize: 10000,
        maxTokens: 1000,
        historyTrimMode: HistoryTrimMode.stepped,
        historyAnchorId: anchor,
      ).calculate(staticBlocks: const [], historyMessages: history);
      expect(result.trimmedHistory, hasLength(6), reason: '$anchor');
    }
  });
}

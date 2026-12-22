import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/llm/aux_llm_client.dart';
import 'package:glaze_flutter/core/llm/summary_service.dart';
import 'package:glaze_flutter/core/llm/transport/llm_capture_context.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/summary_providers.dart';
import 'package:glaze_flutter/features/chat/abort_handler.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat/services/stages/auto_summary_stage.dart';
import 'package:glaze_flutter/features/chat/services/stages/stage_context.dart';
import 'package:glaze_flutter/features/chat/state/summary_compaction_provider.dart';
import 'package:glaze_flutter/features/settings/api_list_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';

/// A summary that runs by itself and fails is paid for all the same. It must
/// not be tried again after every reply.
class _FailingLlmClient extends AuxLlmClient {
  int calls = 0;
  bool failing = true;

  @override
  Future<String> callOnce({
    required AuxApiConfig config,
    String prompt = '',
    List<Map<String, String>>? messages,
    required int maxTokens,
    required double temperature,
    required int timeoutMs,
    CancelToken? cancelToken,
    LlmCaptureContext? captureContext,
    AuxRawResponseSink? onRawResponse,
  }) async {
    calls++;
    if (failing) throw StateError('summarizer is down');
    return 'summary';
  }
}

const _config = ApiConfig(
  id: 'chat',
  endpoint: 'https://chat.example.com/v1',
  apiKey: 'chat-key',
  model: 'chat-model',
  maxTokens: 900,
  contextSize: 4000,
);

/// The chat after [n] messages, the last one a reply when [n] is even.
ChatSession _chat(int n) => ChatSession(
  id: 'session',
  characterId: 'char',
  sessionIndex: 0,
  messages: [
    for (var i = 0; i < n; i++)
      ChatMessage(
        id: 'm$i',
        role: i.isEven ? 'user' : 'assistant',
        content: 'They walked on through the snow. ' * 500,
      ),
  ],
);

class _Harness {
  _Harness(this.container, this.llm);

  final ProviderContainer container;
  final _FailingLlmClient llm;

  static Future<_Harness> open() async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final llm = _FailingLlmClient();
    final container = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        summaryServiceProvider.overrideWith(
          (ref) => SummaryService(ref.watch(summaryRepoProvider), llm: llm),
        ),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container.read(apiConfigRepoProvider).put(_config);
    container.invalidate(apiListProvider);
    await container.read(apiListProvider.future);
    container.read(activeApiPresetIdProvider.notifier).state = _config.id;
    await container
        .read(summaryCompactionSettingsProvider.notifier)
        .save(const SummaryCompactionSettings(autoEnabled: true));
    return _Harness(container, llm);
  }

  late final _stage = Provider<AutoSummaryStage>((ref) {
    late AsyncValue<ChatState> state = const AsyncData(ChatState());
    return AutoSummaryStage(
      StageContext(
        ref: ref,
        charId: 'char',
        abortHandler: AbortHandler(
          ref: ref,
          charId: 'char',
          setState: (next) => state = next,
          getState: () => state,
          mutateSession: (_, _) async => null,
          loadSession: (_) async => null,
        ),
        setState: (next) => state = next,
        getState: () => state,
      ),
    );
  });

  /// Whether the reply that made the chat [messages] long was billed for a
  /// summary.
  Future<bool> reply(int messages) async {
    final before = llm.calls;
    await container.read(_stage).run(_chat(messages));
    return llm.calls > before;
  }

  /// The lengths of the chat, of those from [from] to [to], at which a reply
  /// was billed for a summary.
  Future<List<int>> replies(int from, int to) async => [
    for (var n = from; n <= to; n += 2)
      if (await reply(n)) n,
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a failing summary waits longer each time, then stops', () async {
    final h = await _Harness.open();
    expect(await h.replies(12, 90), [12, 22, 52]);
  });

  test('it starts afresh once a manual run works', () async {
    final h = await _Harness.open();
    await h.replies(12, 60);
    h.llm.failing = false;
    await h.container
        .read(summaryCompactionProvider.notifier)
        .compact(charId: 'char', session: _chat(60));
    h.llm.failing = true;
    expect(await h.reply(80), isTrue);
  });

  test('a manual run that fails counts as the first failure', () async {
    final h = await _Harness.open();
    await h.replies(12, 60);
    await h.container
        .read(summaryCompactionProvider.notifier)
        .compact(charId: 'char', session: _chat(60));
    expect(await h.replies(62, 90), [70]);
  });

  test('another connection is tried at once', () async {
    final h = await _Harness.open();
    await h.replies(12, 60);
    expect(await h.reply(62), isFalse);
    await h.container
        .read(apiConfigRepoProvider)
        .put(_config.copyWith(model: 'another-model'));
    h.container.invalidate(apiListProvider);
    await h.container.read(apiListProvider.future);
    expect(await h.reply(64), isTrue);
  });

  test('a run that works does not slow the next one down', () async {
    final h = await _Harness.open();
    expect(await h.reply(12), isTrue);
    h.llm.failing = false;
    expect(await h.reply(22), isTrue);
    h.llm.failing = true;
    expect(await h.reply(24), isTrue);
    // That was the first failure again, not the second.
    expect(await h.reply(34), isTrue);
  });

  testWidgets('the reader is told once, when the runs stop', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ProviderScope(child: Overlay(key: toastOverlayKey)),
      ),
    );
    final h = (await tester.runAsync(_Harness.open))!;
    final toast = find.textContaining('summary_auto_stopped_toast');
    final told = <int>[];
    for (var n = 12; n <= 60; n += 2) {
      await tester.runAsync(() => h.reply(n));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      if (toast.evaluate().isNotEmpty) {
        told.add(n);
        GlazeToast.hide();
      }
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    }
    expect(told, [52]);
  });
}

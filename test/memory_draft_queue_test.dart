import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/memory_settings_provider.dart';
import 'package:glaze_flutter/features/chat/abort_handler.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat/services/stages/memory_draft_stage.dart';
import 'package:glaze_flutter/features/chat/services/stages/stage_context.dart';

/// Automatic drafts over a chat that has several waiting at once.
class _Harness {
  _Harness(this.container);

  final ProviderContainer container;
  final written = <String>[];

  /// Titles of drafts the model fails on; everything when null.
  Set<String>? failing = const {};

  static Future<_Harness> open({int batchSize = 1, int interval = 2}) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [appDbProvider.overrideWithValue(db)],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container
        .read(memoryGlobalSettingsProvider.notifier)
        .save(
          MemoryGlobalSettings(
            autoGenerateEnabled: true,
            autoCreateInterval: interval,
            autoCreateLagMessages: 0,
            batchSize: batchSize,
          ),
        );
    return _Harness(container);
  }

  late final _stage = Provider<MemoryDraftStage>((ref) {
    late AsyncValue<ChatState> state = const AsyncData(ChatState());
    return MemoryDraftStage(
      StageContext(
        ref: ref,
        charId: 'c1',
        abortHandler: AbortHandler(
          ref: ref,
          charId: 'c1',
          setState: (next) => state = next,
          getState: () => state,
          mutateSession: (_, _) async => null,
          loadSession: (_) async => null,
        ),
        setState: (next) => state = next,
        getState: () => state,
      ),
      generate:
          ({
            required draft,
            required settings,
            required pipeline,
            required messages,
            required charId,
            required sessionId,
            required sessionVars,
          }) async {
            final first = messages.first.id;
            written.add(first);
            if (failing?.contains(first) ?? true) {
              throw StateError('provider failed');
            }
            return draft.copyWith(content: 'Memory', keys: ['k']);
          },
    );
  });

  Future<void> reply(int messages) async {
    final session = ChatSession(
      id: 's1',
      characterId: 'c1',
      sessionIndex: 0,
      messages: [
        for (var i = 0; i < messages; i++)
          ChatMessage(
            id: 'm$i',
            role: i.isEven ? 'user' : 'assistant',
            content: 'Line $i',
          ),
      ],
    );
    final stage = container.read(_stage);
    await stage.run(
      session,
      generationLease: stage.reserveAutoGeneration(session),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('drafts past the first batch get their turn', () async {
    final h = await _Harness.open();
    // Three drafts are planned at once, one is written per reply.
    await h.reply(6);
    await h.reply(6);
    await h.reply(6);
    expect(h.written, ['m0', 'm2', 'm4']);
    await h.reply(6);
    expect(h.written, hasLength(3));
  });

  test('a failing connection is not paid for after every reply', () async {
    final h = await _Harness.open(batchSize: 3)
      ..failing = null;
    final billed = <int>[];
    for (var n = 6; n <= 90; n += 2) {
      final before = h.written.length;
      await h.reply(n);
      if (h.written.length > before) billed.add(n);
    }
    expect(billed, [6, 16, 46]);
    // The rest of a batch is not tried once one draft of it failed.
    expect(h.written, hasLength(3));
  });

  test('one draft that never works does not hold up the others', () async {
    final h = await _Harness.open(interval: 6)
      ..failing = const {'m0'};
    for (var n = 6; n <= 200; n += 2) {
      await h.reply(n);
    }
    expect(h.written.where((id) => id == 'm0'), hasLength(3));
    final book = await h.container
        .read(memoryBookRepoProvider)
        .getBySessionId('s1');
    expect(
      [
        for (final d in book!.pendingDrafts)
          if (d.content.isEmpty) d.messageIds.first,
      ],
      ['m0'],
    );
  });
}

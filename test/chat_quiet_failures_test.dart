import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/presets/preset_list_provider.dart';
import 'package:glaze_flutter/shared/widgets/glaze_toast.dart';

import 'helpers/live_chat.dart';

/// Failures that used to leave the reader with nothing on screen.
void main() {
  late LiveChat chat;

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ProviderScope(child: Overlay(key: toastOverlayKey)),
      ),
    );
    await tester.runAsync(() async {
      chat = await LiveChat.open(const [
        ChatMessage(id: 'm0', role: 'assistant', content: 'Hello.'),
      ]);
      final presets = chat.container.read(presetRepoProvider);
      final preset = (await presets.getById('p'))!;
      await presets.put(preset.copyWith(impersonationPrompt: 'Write for me.'));
      chat.container.invalidate(presetListProvider);
      await chat.container.read(presetListProvider.future);
    });
  }

  Future<void> close(WidgetTester tester) async {
    GlazeToast.hide();
    await tester.pumpAndSettle();
    await tester.runAsync(chat.close);
  }

  testWidgets('a failed "write for me" says why', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      await chat.model.stop();
      await chat.notifier.impersonate();
    });
    await tester.pump();
    expect(find.textContaining('impersonation_failed'), findsOneWidget);
    expect(chat.state.isGenerating, isFalse);
    await close(tester);
  });

  testWidgets('a stopped "write for me" says nothing', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      final run = chat.notifier.impersonate();
      for (var i = 0; i < 300 && chat.model.requests.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(chat.model.requests, hasLength(1));
      chat.notifier.abortGeneration();
      await run;
    });
    await tester.pump();
    expect(find.textContaining('impersonation_failed'), findsNothing);
    await close(tester);
  });

  testWidgets('a message that cannot be stored leaves the chat again', (
    tester,
  ) async {
    await open(tester);
    await tester.runAsync(() async {
      await chat.db.customStatement(
        "CREATE TRIGGER full BEFORE UPDATE ON chat_sessions "
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      expect(await chat.notifier.trySendMessage('Lost words'), isFalse);
    });
    await tester.pump();
    expect([for (final m in chat.state.messages) m.content], ['Hello.']);
    expect(chat.idle, isTrue);
    expect(find.textContaining('send_not_saved'), findsOneWidget);
    await close(tester);
  });
}

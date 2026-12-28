import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_session_service.dart';
import 'package:glaze_flutter/features/chat/quick_replies_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/authors_note_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/magic_drawer_catalog.dart';
import 'package:glaze_flutter/features/chat/widgets/magic_drawer_widgets.dart';
import 'package:glaze_flutter/features/chat/widgets/message_actions.dart';
import 'package:glaze_flutter/features/chat/widgets/message_scripts_prompt_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/quick_replies_panel.dart';
import 'package:glaze_flutter/features/chat/widgets/session_picker_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/triggered_items_sheet.dart';
import 'package:glaze_flutter/features/chat/widgets/variant_picker_sheet.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_provider.dart';

import 'chat_tools_fixture.dart';
import 'memory_fixture.dart';
import 'support.dart';

/// A page with one button per sheet, opened the way the chat opens them.
class _Opener extends ConsumerWidget {
  const _Opener(this.open);

  final void Function(BuildContext context, WidgetRef ref) open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref
      ..watch(chatProvider(memCharId))
      ..watch(chatHistoryProvider)
      ..watch(quickRepliesProvider);
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => open(context, ref),
          child: const Text('open'),
        ),
      ),
    );
  }
}

const _versioned = ChatMessage(
  id: 'last',
  role: 'assistant',
  content: 'Second try.',
  timestamp: 99,
  swipes: ['First try.', 'Second try.'],
  swipeId: 1,
);

Future<void> _open(
  WidgetTester tester,
  ToolsFixture fx,
  void Function(BuildContext context, WidgetRef ref) open,
) async {
  await pumpK8(tester, _Opener(open), overrides: fx.overrides);
  await tapText(tester, 'open');
}

Future<ToolsFixture> _seedVersions(WidgetTester tester) async {
  final fx = await seedTools(tester, requests: false);
  await tester.runAsync(() async {
    await fx.setMessages([...MemoryFixture.messages.take(4), _versioned]);
    ChatSessionService.clearCache();
  });
  return fx;
}

void _menu(BuildContext context, WidgetRef ref) => showMessageContextMenu(
  context: context,
  ref: ref,
  charId: memCharId,
  sessionId: memSessionId,
  messageIndex: 4,
  messageId: 'last',
  isUser: false,
  isTyping: false,
  isError: false,
  isLast: true,
  isGenerating: false,
  isHidden: false,
  canDeleteSwipe: true,
  canDeleteAgentSwipe: false,
);

void main() {
  setUpAll(setUpK8);

  testWidgets('deleting a version asks first, then keeps the other one', (
    tester,
  ) async {
    final fx = await _seedVersions(tester);
    await _open(tester, fx, _menu);
    expect(find.text('New chat from here'), findsOneWidget);
    expect(find.text('Export chat'), findsOneWidget);
    await preview('tools-message-menu-412');

    await tapText(tester, 'Delete this version');
    expect(find.text('Delete this version?'), findsOneWidget);
    await tapText(tester, 'Cancel');
    expect((await tester.runAsync(fx.messages))!.last.swipes, hasLength(2));

    await tapText(tester, 'open');
    await tapText(tester, 'Delete this version');
    await tapText(tester, 'Delete');
    expect((await tester.runAsync(fx.messages))!.last.content, 'First try.');
    await closeK8(tester);
  });

  testWidgets('versions are picked from their text', (tester) async {
    final fx = await _seedVersions(tester);
    await _open(
      tester,
      fx,
      (context, ref) => showVariantPickerSheet(
        context: context,
        ref: ref,
        charId: memCharId,
        messageId: 'last',
        kind: 'swipe',
      ),
    );
    expect(find.text('First try.'), findsOneWidget);
    await preview('tools-variants-412');
    await closeK8(tester);
  });

  testWidgets('sessions are listed with their names', (tester) async {
    final fx = await seedTools(tester, requests: false);
    await _open(
      tester,
      fx,
      (context, _) => showSessionPickerSheet(context, charId: memCharId),
    );
    expect(find.text('The other road'), findsOneWidget);
    await preview('tools-sessions-412');
    await closeK8(tester);
  });

  testWidgets('triggered items say what set them off', (tester) async {
    final fx = await seedTools(tester, requests: false);
    await _open(
      tester,
      fx,
      (context, _) => showTriggeredItemsSheet(
        context,
        lorebooks: const [
          TriggeredEntry(
            id: '1',
            name: 'The northern pass',
            lorebookName: 'The road book',
            lorebookId: 'b',
          ),
          TriggeredEntry(
            id: '2',
            name: 'Guild law',
            lorebookName: 'The road book',
            source: 'vector',
          ),
        ],
        memories: const [
          TriggeredEntry(
            id: '3',
            name: 'A debt to the guild',
            source: 'memory',
          ),
        ],
        regexes: const [
          TriggeredEntry(
            id: '4',
            name: 'Quotes',
            source: 'regex',
            pattern: '"',
          ),
          TriggeredEntry(id: '5', name: '', source: 'regex'),
        ],
      ),
    );
    expect(find.text('The road book · found by a trigger word'), findsOneWidget);
    expect(find.text('Trims the text'), findsOneWidget);
    await preview('tools-triggered-412');
    await closeK8(tester);
  });

  testWidgets("the author's note names its switch", (tester) async {
    final fx = await seedTools(tester, requests: false);
    await _open(
      tester,
      fx,
      (context, _) => showAuthorsNoteSheet(context, memCharId),
    );
    expect(find.text('Send the note'), findsOneWidget);
    await preview('tools-note-412');
    await closeK8(tester);
    await _open(
      tester,
      fx,
      (context, _) => showAuthorsNoteSheet(context, null),
    );
    expect(find.textContaining('belongs to a chat'), findsOneWidget);
    await closeK8(tester);
  });

  testWidgets('a quick button keeps its exact text and asks before it goes', (
    tester,
  ) async {
    final fx = await seedTools(tester, requests: false);
    late ProviderContainer container;
    QuickReply mine() => container
        .read(quickRepliesProvider)
        .value!
        .firstWhere((r) => !r.isBuiltIn && r.label == 'Listen in');

    await _open(tester, fx, (context, ref) {
      container = ProviderScope.containerOf(context);
      showQuickReplyEditSheet(context, ref);
    });
    await tester.enterText(find.byType(EditableText).first, 'Listen in');
    await tester.enterText(find.byType(EditableText).last, '  *looks*\n\n ');
    await settle(tester);
    await preview('tools-quick-reply-412');

    // Leaving with text in the form asks; staying keeps it.
    await tester.tap(find.byIcon(Icons.arrow_back_rounded).first);
    await settle(tester);
    expect(find.text('Listen in'), findsOneWidget);
    expect(find.textContaining('iscard'), findsWidgets);
    await tapText(tester, 'Cancel');

    await tester.tap(find.byTooltip('Save'));
    await settle(tester);
    expect(mine().text, '  *looks*\n\n ');
    await closeK8(tester);
  });

  testWidgets('the add list is translated and grouped', (tester) async {
    await pumpK8(
      tester,
      Scaffold(
        body: SingleChildScrollView(
          child: MagicDrawerAddList(
            items: buildMagicDrawerItems(),
            onSelect: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('This chat'), findsOneWidget);
    await preview('tools-drawer-add-412');
  });

  testWidgets('script consent changes nothing until it is answered', (
    tester,
  ) async {
    final fx = await seedTools(tester, requests: false);
    await _open(tester, fx, (context, ref) {
      maybeShowMessageScriptsPrompt(context, ref);
    });
    await preview('tools-scripts-412');
    await closeK8(tester);
  });
}

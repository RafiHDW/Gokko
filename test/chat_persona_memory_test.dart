import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/persona.dart';
import 'package:glaze_flutter/core/navigation/router.dart';
import 'package:glaze_flutter/core/state/active_selection_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/editing_message_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_page_header.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_input_bar.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_menu_button.dart';
import 'package:glaze_flutter/features/chat/widgets/composer_away.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_provider.dart';

import 'helpers/live_chat_fixture.dart';
import 'helpers/pump_glaze_app.dart';

void main() {
  setUpAll(initLocalizationOnce);

  const a = (charId: 'c0', sessionId: 'c0_0');
  const b = (charId: 'c1', sessionId: 'c1_0');

  /// The open chat `c0`, another one with `c1`, and two personas.
  Future<LiveChatFixture> twoChats(WidgetTester t) async {
    final f = await LiveChatFixture.create(t);
    await t.runAsync(() async {
      await f.library.character('c1', name: 'Oswin Thatch');
      await f.library.session('c1', 0, at: 1765555200000);
      await f.library.container
          .read(personaRepoProvider)
          .put(const Persona(id: 'sailor', name: 'Sailor'));
    });
    return f;
  }

  Persona? shown(LiveChatFixture f, EffectivePersonaChatKey chat) =>
      f.library.container.read(effectivePersonaForChatProvider(chat));

  Future<void> openMenu(LiveChatFixture f) => f.library.tap(
    find.descendant(
      of: find.byType(ChatPageHeader),
      matching: find.byIcon(Icons.more_vert_rounded),
    ),
  );

  Future<void> pick(LiveChatFixture f, String name) async {
    await openMenu(f);
    await f.library.tap(find.text(ChatMenuAction.personas.labelKey.tr()));
    await f.library.tap(find.text(name).last);
    await f.library.back();
  }

  testWidgets('a persona picked in one chat leaves the others alone', (
    t,
  ) async {
    final f = await twoChats(t);
    await f.open();
    await pick(f, 'Sailor');
    expect(shown(f, a)?.id, 'sailor');
    expect(shown(f, b)?.id, 'reader');

    f.library.container.read(routerProvider).go('/chat/c1?session=0');
    await f.library.settle();
    expect(shown(f, b)?.id, 'reader');
    f.library.container.read(routerProvider).go('/chat/c0?session=0');
    await f.library.settle();
    expect(shown(f, a)?.id, 'sailor');
    await f.library.finish();
  });

  testWidgets('an older chat goes back to the persona it was played as', (
    t,
  ) async {
    final f = await twoChats(t);
    await t.runAsync(() async {
      final repo = f.library.container.read(chatRepoProvider);
      final chat = (await repo.getById('c0_0'))!;
      await repo.put(
        chat.copyWith(
          messages: [
            ...chat.messages,
            const ChatMessage(
              id: 'mine',
              role: 'user',
              content: 'Cast off.',
              personaId: 'sailor',
            ),
          ],
        ),
      );
    });
    await f.open();
    expect(shown(f, a)?.id, 'sailor');
    await f.library.finish();
  });

  test('only a chat with no persona of its own remembers one', () {
    const personas = [
      Persona(id: 'reader', name: 'Reader'),
      Persona(id: 'sailor', name: 'Sailor'),
    ];
    const messages = [
      ChatMessage(id: '1', role: 'user', content: 'a', personaId: 'reader'),
      ChatMessage(id: '2', role: 'user', content: 'b', personaId: 'sailor'),
      ChatMessage(id: '3', role: 'assistant', content: 'c'),
    ];
    String? remembered(
      PersonaConnections connections, [
      List<Persona> known = personas,
    ]) => personaToRemember(known, connections, a, messages);

    expect(remembered(const PersonaConnections()), 'sailor');
    expect(
      remembered(const PersonaConnections(chat: {'c0_0': 'reader'})),
      isNull,
    );
    expect(
      remembered(const PersonaConnections(character: {'c0': 'reader'})),
      isNull,
    );
    expect(
      remembered(const PersonaConnections(), [personas.first]),
      isNull,
      reason: 'that persona is gone',
    );
  });

  testWidgets('a new chat asks who you are in it, and keeps the answer', (
    t,
  ) async {
    final f = await twoChats(t);
    await f.open();
    int chats() => f.library.container
        .read(chatHistoryProvider)
        .value!
        .where((s) => s.characterId == 'c0')
        .length;
    final newChat = find.text(ChatMenuAction.newChat.labelKey.tr());
    final question = find.text('persona_required_select'.tr());

    await openMenu(f);
    await f.library.tap(newChat);
    expect(question, findsOneWidget);
    await f.library.back();
    expect(question, findsNothing);
    expect(f.state.session!.id, 'c0_0', reason: 'closed means no new chat');
    expect(chats(), 1);

    await openMenu(f);
    await f.library.tap(newChat);
    await f.library.tap(find.text('Sailor'));
    expect(f.state.session!.id, 'c0_1');
    expect(shown(f, (charId: 'c0', sessionId: 'c0_1'))?.id, 'sailor');
    expect(shown(f, a)?.id, 'reader');
    expect(shown(f, b)?.id, 'reader');
    await f.library.finish();
  });

  testWidgets('with one persona a new chat asks nothing', (t) async {
    final f = await LiveChatFixture.create(t);
    await f.open();
    await openMenu(f);
    await f.library.tap(find.text(ChatMenuAction.newChat.labelKey.tr()));
    expect(f.state.session!.id, 'c0_1');
    await f.library.finish();
  });

  testWidgets(
    'the message box leaves while a message is edited on a phone',
    (t) async {
      final f = await LiveChatFixture.create(t);
      await f.open();
      final box = find.byType(ChatInputBar);
      double shownBy() => t
          .widget<FadeTransition>(
            find
                .descendant(
                  of: find.byType(ComposerAway),
                  matching: find.byType(FadeTransition),
                )
                .first,
          )
          .opacity
          .value;
      final height = t.getSize(box).height;
      final editing = f.library.container.read(
        editingMessageIdProvider('c0').notifier,
      );

      editing.state = 'm1';
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final phone = defaultTargetPlatform == TargetPlatform.android;
      expect(shownBy(), phone ? inExclusiveRange(0, 1) : 1);
      await f.library.settle();
      expect(shownBy(), phone ? 0 : 1);
      expect(box.hitTestable(), phone ? findsNothing : findsOneWidget);
      expect(t.getSize(box).height, height, reason: 'the messages stay put');

      editing.state = null;
      await f.library.settle();
      expect(shownBy(), 1);
      expect(box.hitTestable(), findsOneWidget);

      // A reply that is still coming can be stopped.
      editing.state = 'm1';
      await f.show((s) => s.copyWith(isGenerating: true));
      expect(shownBy(), 1);
      await f.show((s) => s.copyWith(isGenerating: false));
      editing.state = null;
      await f.library.finish();
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );
}

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/core/state/studio_feature_provider.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat/chat_state.dart';
import 'package:glaze_flutter/features/chat/widgets/message_actions.dart';
import 'package:glaze_flutter/features/settings/app_settings_provider.dart';

import 'helpers/pump_glaze_app.dart';

class _StubSettings extends AppSettingsNotifier {
  _StubSettings(this.value);

  final AppSettings value;

  @override
  Future<AppSettings> build() async => value;
}

void main() {
  setUpAll(initLocalizationOnce);

  /// Deletes the second of five messages and returns the ids that are left.
  /// [during] runs while the question is up.
  Future<List<String>> deleteSecond(
    WidgetTester tester, {
    required AppSettings settings,
    void Function(_FakeChat)? during,
  }) async {
    late _FakeChat chat;
    await tester.binding.setSurfaceSize(const Size(412, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final container = ProviderContainer(
      overrides: [
        appSettingsProvider.overrideWith(() => _StubSettings(settings)),
        studioFeatureSettledProvider.overrideWith((ref) => false),
        // The question looks for memories written from what goes.
        memoryBookProvider('s1').overrideWith((ref) async => null),
        chatProvider('c1').overrideWith(() => chat = _FakeChat()),
      ],
    );
    addTearDown(container.dispose);
    await container.read(appSettingsProvider.future);
    await container.read(chatProvider('c1').future);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: EasyLocalization(
            supportedLocales: const [Locale('en')],
            path: 'assets/translations',
            child: Builder(
              builder: (context) => MaterialApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                home: Scaffold(
                  body: Consumer(
                    builder: (context, ref, _) => ElevatedButton(
                      onPressed: () => deleteMessageWithConfirmation(
                        context,
                        ref,
                        charId: 'c1',
                        sessionId: 's1',
                        messageIndex: 1,
                      ),
                      child: const Text('go'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await tester.pump();
    });
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    if (settings.confirmMessageDelete) {
      expect(
        find.textContaining(
          settings.deleteFollowingMessages
              ? 'This message and the 3 after it will be removed.'
              : 'delete_messages_warning_base'.tr(),
        ),
        findsOneWidget,
      );
      during?.call(chat);
      await tester.tap(find.text('delete_messages_confirm'.tr()));
      await tester.pumpAndSettle();
    }
    return [for (final m in chat.state.requireValue.messages) m.id];
  }

  testWidgets('deleting one message leaves the later ones', (tester) async {
    expect(await deleteSecond(tester, settings: const AppSettings()), [
      'm1',
      'm3',
      'm4',
      'm5',
    ]);
  });

  testWidgets('with the setting on, every later message goes too', (
    tester,
  ) async {
    const on = AppSettings(deleteFollowingMessages: true);
    expect(await deleteSecond(tester, settings: on), ['m1']);
    // No question asked: the same messages go.
    expect(
      await deleteSecond(
        tester,
        settings: on.copyWith(confirmMessageDelete: false),
      ),
      ['m1'],
    );
  });

  testWidgets('a message that arrived after the question stays', (
    tester,
  ) async {
    expect(
      await deleteSecond(
        tester,
        settings: const AppSettings(deleteFollowingMessages: true),
        during: (chat) => chat.add('m6'),
      ),
      ['m1', 'm6'],
    );
  });
}

/// Five messages, deleted straight from the state.
class _FakeChat extends ChatNotifier {
  _FakeChat() : super('c1');

  @override
  Future<ChatState> build() async => ChatState(
    session: ChatSession(
      id: 's1',
      characterId: 'c1',
      sessionIndex: 0,
      messages: [
        for (var i = 1; i <= 5; i++)
          ChatMessage(
            id: 'm$i',
            role: i.isOdd ? 'user' : 'assistant',
            content: 'Text',
          ),
      ],
    ),
  );

  void _set(List<ChatMessage> messages) {
    final current = state.requireValue;
    state = AsyncData(
      current.copyWith(session: current.session!.copyWith(messages: messages)),
    );
  }

  void add(String id) => _set([
    ...state.requireValue.messages,
    ChatMessage(id: id, role: 'assistant', content: 'Text'),
  ]);

  @override
  Future<void> deleteMessages(Set<int> indices) async => _set([
    for (final (i, m) in state.requireValue.messages.indexed)
      if (!indices.contains(i)) m,
  ]);
}

import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
// The save dialog is replaced below; the package exports no seam for it.
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/services/chat_import_export.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/chat_actions_service.dart';
import 'package:glaze_flutter/features/chat/chat_provider.dart';
import 'package:glaze_flutter/features/chat_history/chat_history_provider.dart';

import 'helpers/live_chat.dart';

/// Leaving, rebuilding, scrolling or deleting while a reply is half written
/// costs neither the reply nor the place the reader was at.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LiveChat chat;

  setUp(() async {
    chat = await LiveChat.open([
      for (var i = 0; i < 100; i++) ...[
        ChatMessage(id: 'u$i', role: 'user', content: 'Question $i'),
        ChatMessage(id: 'a$i', role: 'assistant', content: 'Answer $i'),
      ],
    ]);
  });
  tearDown(() => chat.close());

  Future<({Future<void> run})> sending() =>
      chat.replying(() => chat.notifier.sendMessage('Go on'));

  Future<List<String>> tail(String sessionId) async => [
    for (final m in (await chat.stored(sessionId)).reversed.take(2)) m.content,
  ];

  Future<void> finish(Future<void> run) async {
    await chat.model.finish();
    await run;
    await chat.until(() => chat.idle);
  }

  group('opening another chat', () {
    test('keeps what was written in its own chat and stays there', () async {
      final (:run) = await sending();
      await chat.notifier.switchSession(1);

      expect(chat.state.session!.id, 'c_1');
      expect(chat.idle, isTrue);
      expect(await tail('c_0'), ['Half a reply', 'Go on']);
      // A server learns that the reader left from a write that fails.
      await chat.until(() {
        chat.model.write('late');
        return chat.model.closedByApp;
      });

      await run;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(chat.state.session!.id, 'c_1');
      expect(chat.state.messages.single.id, 'other');

      final next = await chat.replying(
        () => chat.notifier.sendMessage('Hi'),
        text: 'Second',
      );
      await finish(next.run);
      expect(await tail('c_1'), ['Second', 'Hi']);
      expect(await tail('c_0'), ['Half a reply', 'Go on']);
    });

    test('a new one, during a new variation', () async {
      final (:run) = await chat.replying(chat.notifier.regenerateLastAssistant);
      await chat.notifier.createNewSession();
      await run;

      expect(chat.state.session!.id, 'c_2');
      expect((await chat.stored('c_0')).last.swipes, [
        'Answer 99',
        'Half a reply',
      ]);
    });

    test('going back shows the kept text', () async {
      final (:run) = await sending();
      await chat.notifier.switchSession(1);
      await chat.notifier.switchSession(0);
      await run;
      expect(chat.state.messages.last.content, 'Half a reply');
    });
  });

  group('a rebuild', () {
    test('leaves the reply running and saves it', () async {
      final (:run) = await sending();
      chat.container.invalidate(chatProvider('c'));
      await chat.container.read(chatProvider('c').future);

      expect(chat.state.isGenerating, isTrue);
      chat.model.write(' and the rest');
      await finish(run);

      expect(chat.state.messages.last.content, 'Half a reply and the rest');
      expect(await tail('c_0'), ['Half a reply and the rest', 'Go on']);
    });

    test('during a new variation and a Continue', () async {
      var (:run) = await chat.replying(chat.notifier.regenerateLastAssistant);
      chat.container.invalidate(chatProvider('c'));
      await finish(run);
      expect((await chat.stored('c_0')).last.swipes.last, 'Half a reply');

      (:run) = await chat.replying(chat.notifier.continueMessage, text: 'More');
      chat.container.invalidate(chatProvider('c'));
      await finish(run);
      expect((await tail('c_0')).first, 'Half a reply\n\nMore');
      expect(chat.state.messages.last.content, 'Half a reply\n\nMore');
    });

    test(
      'takes in what another device changed once the reply is over',
      () async {
        final (:run) = await sending();
        await chat.container
            .read(chatRepoProvider)
            .mutateSession(
              sessionId: 'c_0',
              mutate: (s) => s.copyWith(
                messages: [
                  s.messages.first.copyWith(content: 'Synced'),
                  ...s.messages.skip(1),
                ],
              ),
            );
        chat.container.invalidate(chatProvider, asReload: true);
        await finish(run);

        expect(chat.state.messages.first.content, 'Synced');
        expect(chat.state.messages.last.content, 'Half a reply');
      },
    );

    test('leaves a chat that now belongs to another character', () async {
      final (:run) = await sending();
      final chats = chat.container.read(chatRepoProvider);
      await chats.put(
        (await chats.getById('c_0'))!.copyWith(characterId: 'variant'),
      );
      chat.container.invalidate(chatProvider, asReload: true);
      await chat.container.read(chatProvider('c').future);
      await chat.until(() => chat.state.session?.id == 'c_1');
      await run;
      expect(chat.idle, isTrue);
    });
  });

  test('renaming the chat shows the name and keeps the reply', () async {
    final (:run) = await sending();
    await chat.container
        .read(chatHistoryProvider.notifier)
        .renameSession('c_0', 'Rainy day');

    expect(chat.state.session!.sessionVars['sessionName'], 'Rainy day');
    expect(chat.state.isGenerating, isTrue);
    await finish(run);
    expect(await tail('c_0'), ['Half a reply', 'Go on']);
    expect(chat.state.session!.sessionVars['sessionName'], 'Rainy day');
  });

  test(
    'deleting another chat keeps the reply; deleting this one ends it',
    () async {
      final history = chat.container.read(chatHistoryProvider.notifier);
      var (:run) = await sending();
      await history.deleteSession('c_1');
      await finish(run);
      expect(await tail('c_0'), ['Half a reply', 'Go on']);

      (:run) = await sending();
      await history.deleteSession('c_0');
      await run;
      await chat.container.read(chatProvider('c').future);
      expect(chat.idle, isTrue);
      expect(chat.state.session!.messages, isEmpty);
    },
  );

  test('importing a chat keeps what was written in the one left', () async {
    final (:run) = await sending();
    await chat.container
        .read(chatActionsServiceProvider)
        .importChatFromResult(
          'c',
          ChatImportResult(
            messages: const [
              ChatMessage(id: 'i', role: 'user', content: 'Imported'),
            ],
          ),
        );
    await chat.container.read(chatProvider('c').future);
    await run;

    expect(chat.state.messages.single.content, 'Imported');
    expect(await tail('c_0'), ['Half a reply', 'Go on']);
  });

  test('messages cannot be deleted during a reply, only after it', () async {
    final (:run) = await sending();
    final last = chat.state.messages.length - 1;
    await chat.notifier.deleteMessage(last);
    expect(chat.state.messages.last.content, 'Go on');
    await finish(run);
    expect(await tail('c_0'), ['Half a reply', 'Go on']);

    await chat.notifier.deleteMessage(last);
    expect((await tail('c_0')), ['Half a reply', 'Answer 99']);
  });

  test('a delete right after Stop waits for the kept text', () async {
    final (:run) = await sending();
    final stop = chat.notifier.abortGeneration();
    await chat.notifier.deleteMessage(chat.state.messages.length - 1);
    await stop;
    await run;

    expect(await tail('c_0'), ['Go on', 'Answer 99']);
    expect(chat.state.messages.last.content, 'Go on');
  });

  for (final (name, act) in [
    ('reply', (ChatNotifier n) => n.sendMessage('Go on')),
    ('variation', (ChatNotifier n) => n.regenerateLastAssistant()),
    ('Continue', (ChatNotifier n) => n.continueMessage()),
  ]) {
    test('a $name with nowhere to go does not leave the chat stuck', () async {
      final (:run) = await chat.replying(() => act(chat.notifier));
      await chat.container
          .read(chatRepoProvider)
          .mutateSession(
            sessionId: 'c_0',
            mutate: (s) => s.copyWith(messages: s.messages.take(3).toList()),
          );
      await finish(run);

      expect(chat.state.messages, hasLength(3));
      expect(chat.state.visibleStartIndex, 0);
      expect(chat.state.regenTargetId, isNull);
      expect(chat.state.continuationTargetId, isNull);
      expect(chat.container.read(streamingStateProvider('c')).text, isEmpty);
    });
  }

  test('older messages loaded during a reply stay loaded', () async {
    final (:run) = await sending();
    chat.notifier
      ..loadOlderMessages()
      ..loadOlderMessages();
    final start = chat.state.visibleStartIndex;
    expect(start, 140);
    await finish(run);
    expect(chat.state.visibleStartIndex, start);
  });

  test(
    'exporting another chat leaves the open one and its reply',
    () async {
      final folder = await Directory.systemTemp.createTemp('gokko-export');
      addTearDown(() => folder.delete(recursive: true));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(paths, (_) async => folder.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final target = '${folder.path}/saved.jsonl';
      FilePickerPlatform.instance = _SaveTo(target);

      final (:run) = await sending();
      final saved = await chat.container
          .read(chatActionsServiceProvider)
          .exportChat('c', 'c_1');

      expect(saved, target);
      expect(
        const LineSplitter().convert(await File(target).readAsString()).last,
        contains('Other chat.'),
      );
      expect(chat.state.session!.id, 'c_0');
      expect(chat.state.isGenerating, isTrue);
      await finish(run);
      expect(await tail('c_0'), ['Half a reply', 'Go on']);
    },
    skip: Platform.isMacOS ? 'the save dialog is Windows and Linux' : null,
  );
}

/// Answers the save dialog with [path].
class _SaveTo extends FilePickerPlatform {
  _SaveTo(this.path);

  final String path;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async => path;
}

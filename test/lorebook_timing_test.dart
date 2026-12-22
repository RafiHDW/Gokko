import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/llm/lorebook_coverage.dart';
import 'package:glaze_flutter/core/llm/lorebook_scanner.dart';
import 'package:glaze_flutter/core/llm/lorebook_timed_state.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/models/lorebook.dart';
import 'package:glaze_flutter/features/chat/chat_message_service.dart';
import 'package:glaze_flutter/features/chat/services/continuation_message_merger.dart';

final _messageServiceProvider = Provider(ChatMessageService.new);

var _nextId = 0;

ChatMessage _user(String text) =>
    ChatMessage(id: 'm${_nextId++}', role: 'user', content: text);

TriggeredEntry _fired(String id) =>
    TriggeredEntry(id: id, name: id, lorebookId: 'b');

ChatMessage _reply(List<String> fired, {String text = 'A reply.'}) =>
    ChatMessage(
      id: 'm${_nextId++}',
      role: 'assistant',
      content: text,
      triggeredLorebooks: [for (final id in fired) _fired(id)],
    );

List<Lorebook> _books(
  List<LorebookEntry> entries, {
  LorebookSettings settings = const LorebookSettings(recursiveScan: true),
}) => [Lorebook(id: 'b', name: 'Book', entries: entries, settings: settings)];

/// The entries the next request gets, checked against the preview each time.
List<String> _scan(List<ChatMessage> history, List<Lorebook> books) {
  final text = history.lastWhere((m) => m.role == 'user').content;
  final scanned = scanLorebooks(
    history: history,
    char: null,
    textToScan: text,
    chatId: null,
    lorebooks: books,
    globalSettings: const LorebookGlobalSettings(),
    activations: const LorebookActivations(),
  ).map((e) => e.id).toList();
  final preview = computeLorebookCoverage(
    history: history,
    char: null,
    textToScan: text,
    chatId: null,
    lorebooks: books,
    globalSettings: const LorebookGlobalSettings(),
    activations: const LorebookActivations(),
  );
  expect(
    preview.entries.where((e) => e.activated).map((e) => e.id).toSet(),
    scanned.toSet(),
    reason: 'the preview must agree with the scan',
  );
  return scanned;
}

/// Plays [turns] user messages through the scan and says which turns fired.
List<bool> _play(
  LorebookEntry entry, {
  required int turns,
  String Function(int turn)? say,
}) {
  final history = <ChatMessage>[];
  final books = _books([entry]);
  return [
    for (var turn = 0; turn < turns; turn++)
      () {
        history.add(_user(say?.call(turn) ?? 'the castle'));
        final fired = _scan(history, books);
        history.add(_reply(fired));
        return fired.isNotEmpty;
      }(),
  ];
}

void main() {
  const castle = LorebookEntry(id: 'k', keys: ['castle'], content: 'A keep.');

  group('cooldown', () {
    test('fires, goes quiet for N messages, then fires again', () {
      // One turn is two messages, so four messages silence one turn: the one
      // two messages after the entry fired. The next is four after it.
      expect(_play(castle.copyWith(cooldown: 4), turns: 6), [
        true,
        false,
        true,
        false,
        true,
        false,
      ]);
      expect(_play(castle.copyWith(cooldown: 5), turns: 4), [
        true,
        false,
        false,
        true,
      ]);
    });

    test('a keyword in an earlier message does not start it', () {
      final history = [_user('the castle'), _reply([]), _user('the castle')];
      expect(_scan(history, _books([castle.copyWith(cooldown: 10)])), ['k']);
    });

    test('does not cut the scan depth', () {
      final history = [_user('the castle'), _reply([]), _user('go on')];
      expect(_scan(history, _books([castle.copyWith(cooldown: 1)])), ['k']);
    });

    test('holds a constant entry back too', () {
      final book = _books([castle.copyWith(constant: true, cooldown: 4)]);
      expect(
        _scan([
          _user('hi'),
          _reply(['k']),
          _user('hi'),
        ], book),
        isEmpty,
      );
    });
  });

  group('sticky', () {
    test('keeps the entry for N messages without its keyword', () {
      expect(
        _play(
          castle.copyWith(sticky: 5),
          turns: 5,
          say: (turn) => turn == 0 ? 'the castle' : 'go on',
        ),
        // The default scan depth (4) still sees the key on the second turn;
        // the third is held by sticky alone, and firing did not extend it.
        [true, true, true, false, false],
      );
    });

    test('ignores secondary keys and probability while it holds', () {
      final entry = castle.copyWith(
        sticky: 3,
        secondaryKeys: ['dragon'],
        selectiveLogic: 0,
        probability: 0,
      );
      expect(
        _scan([
          _user('x'),
          _reply(['k']),
          _user('go on'),
        ], _books([entry])),
        ['k'],
      );
    });

    test('is followed by the cooldown', () {
      expect(_play(castle.copyWith(sticky: 3, cooldown: 3), turns: 6), [
        true, // fires at length 1, sticky until 4
        true, // held
        false, // sticky over: cooldown runs from length 5 until 8
        false,
        true,
        true,
      ]);
    });
  });

  group('delay', () {
    test('keeps the entry out until the chat has N messages', () {
      expect(_play(castle.copyWith(delay: 4), turns: 4), [
        false,
        false,
        true,
        true,
      ]);
      final book = _books([castle.copyWith(delay: 3, constant: true)]);
      expect(_scan([_user('a'), _user('b')], book), isEmpty);
      expect(_scan([_user('a'), _user('b'), _user('c')], book), ['k']);
    });

    test('hidden messages count, error bubbles do not', () {
      final book = _books([castle.copyWith(delay: 2)]);
      final hidden = _user('old').copyWith(isHidden: true);
      final error = _reply([]).copyWith(isError: true);
      expect(_scan([hidden, _user('the castle')], book), ['k']);
      expect(_scan([error, _user('the castle')], book), isEmpty);
    });
  });

  group('delay until recursion', () {
    const waiting = LorebookEntry(
      id: 'w',
      keys: ['castle'],
      content: 'Waits.',
      delayUntilRecursion: true,
    );

    test('never fires on the first pass', () {
      expect(_scan([_user('the castle')], _books([waiting])), isEmpty);
    });

    test('fires once another entry brought in its keyword', () {
      const town = LorebookEntry(
        id: 't',
        keys: ['town'],
        content: 'Below the castle.',
      );
      final books = _books([waiting, town]);
      expect(_scan([_user('the town')], books), ['w', 't']);
      expect(
        _scan(
          [_user('the town')],
          _books([
            waiting,
            town,
          ], settings: const LorebookSettings(recursiveScan: false)),
        ),
        ['t'],
        reason: 'without recursion there is no pass to wait for',
      );
    });
  });

  group('the timer follows the chat', () {
    final books = _books([castle.copyWith(cooldown: 10)]);
    final first = _user('the castle');
    final reply = _reply(['k']);
    final second = _user('the castle');

    test('a regenerate sees the state before the reply it replaces', () {
      expect(_scan([first, reply, second], books), isEmpty);
      expect(_scan([first], books), ['k']);
    });

    test('deleting the reply, or branching before it, drops the timer', () {
      expect(_scan([first, second], books), ['k']);
    });

    test('a reply that failed starts nothing', () {
      final failed = reply.copyWith(isError: true);
      expect(_scan([first, failed, second], books), ['k']);
    });

    test('the timer is the one of the variation on screen', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final service = container.read(_messageServiceProvider);
      ChatSession session(int swipe) => service.setSwipe(
        ChatSession(
          id: 's',
          characterId: 'c',
          sessionIndex: 0,
          messages: [
            first,
            reply.copyWith(
              swipes: ['A reply.', 'Another.'],
              swipesMeta: [
                {
                  'triggeredLorebooks': [_fired('k').toJson()],
                },
                <String, dynamic>{},
              ],
            ),
            second,
          ],
        ),
        1,
        swipe,
      );
      expect(_scan(session(1).messages, books), ['k']);
      expect(_scan(session(0).messages, books), isEmpty);
    });

    test('editing the reply keeps it', () {
      final edited = reply.copyWith(content: 'Rewritten.');
      expect(_scan([first, edited, second], books), isEmpty);
    });

    test('hiding the reply does not turn the clock back', () {
      final hidden = reply.copyWith(isHidden: true);
      expect(_scan([first, hidden, second], books), isEmpty);
    });

    test('scanning again and again does not move it', () {
      final history = [first, reply, second];
      final before = LorebookTimedState.fromMessages(history, books).toJson();
      for (var i = 0; i < 5; i++) {
        _scan(history, books);
      }
      expect(LorebookTimedState.fromMessages(history, books).toJson(), before);
    });

    test('an entry only a continuation brought in starts its timer', () {
      final merged = mergeContinuationMessage(
        _reply(['other']),
        _reply(['k', 'other']),
      );
      expect(merged.triggeredLorebooks.map((e) => e.id), ['other', 'k']);
      expect(_scan([first, merged, second], books), isEmpty);
    });
  });

  test('the same entry id in another book has its own timer', () {
    final entry = castle.copyWith(cooldown: 10);
    final state = LorebookTimedState.fromMessages(
      [
        _user('x'),
        _reply(['k']),
        _user('x'),
      ],
      [
        Lorebook(id: 'b', name: 'B', entries: [entry]),
        Lorebook(id: 'b2', name: 'B2', entries: [entry]),
      ],
    );
    expect(state.coolingDown, {lorebookEntryKey('b', 'k')});
  });
}

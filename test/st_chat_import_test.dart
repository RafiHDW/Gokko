import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/services/chat_import_export.dart';
import 'package:glaze_flutter/features/chat/chat_actions_service.dart';

int _ms(
  int year,
  int month,
  int day, [
  int hour = 0,
  int minute = 0,
  int second = 0,
  int ms = 0,
]) =>
    DateTime(year, month, day, hour, minute, second, ms).millisecondsSinceEpoch;

String _line(String text, [Object? date]) => jsonEncode({
  'name': 'A',
  'is_user': false,
  'mes': text,
  'send_date': ?date,
});

List<ChatMessage> _read(List<String> lines) =>
    importChatFromJsonlString(lines.join('\n')).messages;

/// SillyTavern has written `send_date` in several forms over the years. An
/// old chat keeps every message, at the time it was sent.
void main() {
  final june = _ms(2023, 6, 19, 14, 20);

  for (final (name, date, expected) in <(String, Object, int)>[
    ('milliseconds', june, june),
    ('seconds', june ~/ 1000, june),
    ('fractional seconds', june / 1000, june),
    ('milliseconds as text', '$june', june),
    ('seconds as text', '${june ~/ 1000}', june),
    ('a month name', 'June 19, 2023 2:20pm', june),
    ('a short month name', 'Jun 19, 2023 02:20 PM', june),
    ('midnight', 'June 19, 2023 12:05am', _ms(2023, 6, 19, 0, 5)),
    ('noon', 'June 19, 2023 12:05pm', _ms(2023, 6, 19, 12, 5)),
    (
      'the @ form',
      '2023-06-19 @14h 20m 11s 123ms',
      _ms(2023, 6, 19, 14, 20, 11, 123),
    ),
    (
      'the @ form without padding',
      '2023-6-9 @4h 2m 1s 3ms',
      _ms(2023, 6, 9, 4, 2, 1, 3),
    ),
    (
      'the @ form of file names',
      '2023-6-19@14h20m11s',
      _ms(2023, 6, 19, 14, 20, 11),
    ),
    (
      'ISO',
      '2023-06-19T14:20:00.000Z',
      DateTime.utc(2023, 6, 19, 14, 20).millisecondsSinceEpoch,
    ),
    ('our own export', '2023-06-19 14:20:00', june),
  ]) {
    test('reads $name', () {
      final message = _read([_line('hi', date)]).single;
      expect(message.content, 'hi');
      expect(message.timestamp, expected);
    });
  }

  for (final date in <Object?>[
    null,
    'yesterday',
    '',
    0,
    -5,
    true,
    'June 31, 2023 2:20pm',
    'Juny 19, 2023 2:20pm',
    '2023-13-45 @14h 20m 11s 123ms',
  ]) {
    test('takes the time of the message before for "$date"', () {
      final messages = _read([_line('one', june), _line('two', date)]);
      expect(messages.map((m) => m.timestamp), [june, june]);
    });
  }

  test('undated messages at the start take the next known time', () {
    final messages = _read([_line('one', '?'), _line('two'), _line('3', june)]);
    expect(messages.map((m) => m.timestamp), [june, june, june]);
  });

  test('a chat without dates takes the time it was created, never now', () {
    final header = jsonEncode({
      'user_name': 'Me',
      'character_name': 'A',
      'create_date': '2023-06-19 @14h 20m 00s 0ms',
    });
    final chat = importChatFromJsonlString('$header\n${_line('one')}');
    expect(chat.userName, 'Me', reason: 'a header from before chat_metadata');
    expect(chat.messages.single.timestamp, june);
    expect(_read([_line('one')]).single.timestamp, isNull);
  });

  test('counts what it cannot read', () {
    final chat = importChatFromJsonlString(
      [
        jsonEncode({'user_name': 5, 'chat_metadata': <String, Object>{}}),
        _line('one', june),
        '{"mes":"cut o',
        '[1]',
        jsonEncode({
          'mes': {'a': 1},
        }),
        // Empty: nothing is lost with it.
        _line('  '),
        jsonEncode({'mes': 42, 'swipe_id': 'x', 'extra': 7}),
      ].join('\r\n'),
    );
    expect(chat.messages.map((m) => m.content), ['one', '42']);
    expect(chat.skipped, 3);
  });

  test('the reader is told how many messages are missing', () {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
    ChatImportSaveResult saved(int skipped) => ChatImportSaveResult(
      count: 4,
      sessionId: 's',
      sessionIndex: 1,
      skipped: skipped,
    );
    expect(
      saved(3).withSkipped('Done'),
      'Done. 3 messages could not be read and were skipped',
    );
    expect(saved(0).withSkipped('Done'), 'Done');
  });
}

import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/character_repo.dart';
import 'package:glaze_flutter/core/db/repositories/chat_repo.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/services/usage_stats_ledger.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_stats_data.dart';
import 'package:glaze_flutter/features/chat/widgets/chat_stats_sheet.dart';

import 'support.dart';

ChatSession _session(String id, String characterId, int index, int messages) =>
    ChatSession(
      id: id,
      characterId: characterId,
      sessionIndex: index,
      updatedAt: 100 - index,
      sessionVars: {ChatSessionX.deletedMessagesVarKey: '$index'},
      messages: [
        for (var i = 0; i < messages; i++)
          ChatMessage(
            id: '$id-$i',
            role: i.isEven ? 'user' : 'assistant',
            content: 'A line of the walk.',
            timestamp: DateTime(2026, 3, 1, 9, i).millisecondsSinceEpoch,
            tokens: 1200,
            swipes: i == 1 ? const ['one', 'two', 'three'] : const [],
          ),
      ],
    );

Future<AppDatabase> _seed(WidgetTester tester, {bool empty = false}) async {
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  addTearDown(db.close);
  SharedPreferences.setMockInitialValues({
    UsageStatsLedger.deviceIdKey: 'a-desktop',
    if (!empty) ...{
      'chat_time_mira': 9300,
      'chat_time_gone': 61,
      UsageStatsLedger.modelUsageKey: jsonEncode({
        'plain-large': 1240,
        'vendor/a-model-with-a-very-long-name-2026-03-preview': 310,
        'plain-small': 12,
      }),
      UsageStatsLedger.otherDevicesKey: jsonEncode({
        'b-phone': {
          'name': 'Android',
          'chatTime': {'mira': 600},
          'modelUsage': {'plain-small': 4},
        },
      }),
    },
  });
  UsageStatsLedger.debugDeviceName = 'Windows · DESK';
  addTearDown(() => UsageStatsLedger.debugDeviceName = null);
  if (!empty) {
    await tester.runAsync(() async {
      await CharacterRepo(db).put(const Character(id: 'mira', name: 'Mira'));
      final chats = ChatRepo(db);
      await chats.put(_session('mira_0', 'mira', 0, 12));
      await chats.put(_session('mira_1', 'mira', 1, 4));
      await chats.put(_session('gone_2', 'gone', 2, 3));
    });
  }
  return db;
}

Future<void> _pump(
  WidgetTester tester,
  AppDatabase db, {
  Size size = const Size(412, 840),
  double textScale = 1,
  Brightness brightness = Brightness.dark,
  Locale locale = const Locale('en'),
}) => pumpK8(
  tester,
  const ChatStatsSheet(initialCharId: ''),
  overrides: [appDbProvider.overrideWithValue(db)],
  size: size,
  textScale: textScale,
  brightness: brightness,
  locale: locale,
);

void main() {
  setUpAll(setUpK8);

  test('the figures add up over several chats', () {
    final stats = ChatStats.of([
      _session('a', 'x', 1, 4),
      _session('b', 'x', 2, 2),
    ]);
    expect(stats.messages, 6);
    expect(stats.tokens, 7200);
    expect(stats.regenerations, 4);
    expect(stats.deleted, 3);
    expect(
      stats.firstMessageMs,
      DateTime(2026, 3, 1, 9).millisecondsSinceEpoch,
    );
    expect(ChatStats.of(const []).firstMessageMs, isNull);
  });

  testWidgets('a chat, a character and everything, deleted ones included', (
    tester,
  ) async {
    final db = await _seed(tester);
    await _pump(tester, db);
    // Opened from More, it starts on everything.
    expect(find.text('Overall'), findsOneWidget);
    await tapText(tester, 'Chat');
    expect(find.text('Mira'), findsOneWidget);
    expect(find.text('Chat 1'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('12')), findsWidgets);
    await preview('stats-chat-412');

    await tapText(tester, 'Chat 1');
    expect(find.text('Deleted character'), findsOneWidget);
    expect(find.textContaining('gone'), findsNothing);
    await preview('stats-pick-412');
    await tapText(tester, 'Deleted character');
    expect(find.text('Chat 3'), findsOneWidget);

    await tapText(tester, 'Character');
    await tapText(tester, 'Mira');
    await tapText(tester, 'Deleted character');
    expect(find.text('1 chat left'), findsOneWidget);
    await preview('stats-character-412');

    await tapText(tester, 'General');
    expect(find.text('Overall'), findsOneWidget);
    expect(find.text('plain-large'), findsOneWidget);
    await preview('stats-general-412');
    await closeK8(tester);
  });

  testWidgets('an empty app says so instead of showing zeros', (tester) async {
    final db = await _seed(tester, empty: true);
    await _pump(tester, db);
    await tapText(tester, 'Chat');
    expect(find.textContaining('There are no chats yet'), findsOneWidget);
    await preview('stats-empty-412');
    await tapText(tester, 'Character');
    expect(find.text('There are no characters yet.'), findsOneWidget);
    await tapText(tester, 'General');
    expect(find.text('No model usage yet'), findsOneWidget);
    await closeK8(tester);
  });

  testWidgets('it holds on a small phone, large text and desktop', (
    tester,
  ) async {
    final db = await _seed(tester);
    for (final (name, size, scale, light, ru) in [
      ('320', k8Sizes[0], 1.0, false, false),
      ('1280', k8Sizes[2], 1.0, false, false),
      ('ru-light-2x', k8Sizes[1], 2.0, true, true),
    ]) {
      await _pump(
        tester,
        db,
        size: size,
        textScale: scale,
        brightness: light ? Brightness.light : Brightness.dark,
        locale: Locale(ru ? 'ru' : 'en'),
      );
      await tapText(tester, ru ? 'Всё' : 'General');
      expect(tester.takeException(), isNull);
      await preview('stats-general-$name');
      await closeK8(tester);
    }
  });
}

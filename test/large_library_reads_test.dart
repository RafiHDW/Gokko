import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/character.dart';
import 'package:glaze_flutter/core/models/chat_message.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/state/character_provider.dart';
import 'package:glaze_flutter/core/state/chat_session_ops_provider.dart';
import 'package:glaze_flutter/core/state/db_provider.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Notes the size of every read.
class _Reads extends QueryInterceptor {
  final List<({String sql, int rows})> all = [];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    all.add((sql: statement, rows: rows.length));
    return rows;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Reads reads;
  late AppDatabase db;
  late ProviderContainer container;
  late Directory temp;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('large_library_reads');
    reads = _Reads();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(reads));
    container = ProviderContainer(
      overrides: [
        appDbProvider.overrideWithValue(db),
        imageStorageProvider.overrideWith(
          (ref) async => ImageStorageService(temp.path),
        ),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await db.close();
    await temp.delete(recursive: true);
  });

  File avatar(String name) => File(p.join(temp.path, 'avatars', name));

  test('deleting many characters does not read the rest for each of them, and '
      'keeps a picture that is still used', () async {
    await avatar('own0.png').create(recursive: true);
    await avatar('shared.png').create();
    await container.read(characterRepoProvider).putAll([
      for (var i = 0; i < 10; i++)
        Character(
          id: 'gone$i',
          name: 'Gone $i',
          avatarPath: avatar(i == 9 ? 'shared.png' : 'own$i.png').path,
        ),
      for (var i = 0; i < 20; i++)
        Character(
          id: 'kept$i',
          name: 'Kept $i',
          avatarPath: i == 0 ? avatar('shared.png').path : null,
        ),
    ]);
    await container.read(charactersProvider.future);
    reads.all.clear();

    await container.read(charactersProvider.notifier).removeMany({
      for (var i = 0; i < 10; i++) 'gone$i',
    });

    // The list on screen follows its own table; that is not per character.
    final wholeTable = reads.all.where(
      (read) => read.rows == 20 && read.sql.contains('"characters"'),
    );
    expect(wholeTable.length, lessThan(3));
    expect(avatar('own0.png').existsSync(), isFalse);
    expect(avatar('shared.png').existsSync(), isTrue);
  });

  test('listing chats does not read their messages', () async {
    final chats = container.read(chatRepoProvider);
    for (var i = 0; i < 3; i++) {
      await chats.put(
        ChatSession(
          id: 's$i',
          characterId: 'c',
          sessionIndex: i,
          updatedAt: i,
          messages: const [
            ChatMessage(id: 'm', role: 'user', content: 'hi', timestamp: 1),
          ],
        ),
      );
    }
    reads.all.clear();

    final list = await container.read(chatSessionOpsProvider.future);

    expect(list.map((s) => (s.sessionId, s.sessionIndex, s.messageCount)), [
      ('s2', 2, 1),
      ('s1', 1, 1),
      ('s0', 0, 1),
    ]);
    expect(
      reads.all.where((read) => read.sql.contains('"chat_sessions"')),
      isEmpty,
    );
  });
}

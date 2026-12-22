import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart'
    show ApplyInterceptor, BatchedStatements, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/services/backup/backup_cancel.dart';
import 'package:glaze_flutter/core/services/backup/flutter_backup_importer.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The rows and the text of every batch sent to the database.
class _Batches extends QueryInterceptor {
  final rows = <int>[];
  final sizes = <int>[];

  @override
  Future<void> runBatched(
    QueryExecutor executor,
    BatchedStatements statements,
  ) {
    rows.add(statements.arguments.length);
    sizes.add(
      statements.arguments
          .expand((a) => a.arguments)
          .whereType<String>()
          .fold(0, (sum, text) => sum + text.length),
    );
    return super.runBatched(executor, statements);
  }
}

/// A restore must not hold a whole library in memory: one chat is one row, so
/// its batches are limited by size as well as by rows.
void main() {
  const mb = 1024 * 1024;
  late Directory dir;
  late AppDatabase db;
  late _Batches batches;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('glz_restore_memory_');
    batches = _Batches();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(batches));
    await db.customStatement(
      "INSERT INTO characters (char_id, name) VALUES ('old', 'Original')",
    );
    batches
      ..rows.clear()
      ..sizes.clear();
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  File backup(Map<String, Iterable<Map<String, Object?>>> tables) {
    final archive = Archive()
      ..addFile(
        ArchiveFile.bytes(
          'manifest.json',
          utf8.encode(jsonEncode({'schemaVersion': 15})),
        ),
      );
    for (final MapEntry(key: name, value: rows) in tables.entries) {
      archive.addFile(
        ArchiveFile.bytes(
          'tables/$name.jsonl',
          utf8.encode(rows.map((r) => '${jsonEncode(r)}\n').join()),
        ),
      );
    }
    return File('${dir.path}/test.glz')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  Map<String, Object?> chat(int index, int size) => {
    'session_id': 's$index',
    'character_id': 'new',
    'session_index': index,
    'messages_json': jsonEncode(['x' * size]),
  };

  const characters = [
    {'char_id': 'new', 'name': 'Incoming'},
  ];

  test('never holds many large chats at once', () async {
    final file = backup({
      'characters': characters,
      'chat_sessions': [
        for (var i = 0; i < 24; i++) chat(i, mb),
        // Larger than a batch: it still has to come over, alone.
        chat(24, 6 * mb),
        chat(25, 0),
      ],
    });

    await FlutterBackupImporter(
      db,
      ImageStorageService(dir.path),
    ).importFromZipFile(file.path);

    for (var i = 0; i < batches.rows.length; i++) {
      expect(
        batches.sizes[i] <= 4 * mb || batches.rows[i] == 1,
        isTrue,
        reason: '${batches.rows[i]} rows with ${batches.sizes[i]} characters',
      );
    }
    final lengths = await db
        .customSelect(
          'SELECT length(messages_json) AS n FROM chat_sessions '
          'ORDER BY session_index',
        )
        .get();
    expect(
      [for (final row in lengths) row.read<int>('n') - '[""]'.length],
      [for (var i = 0; i < 24; i++) mb, 6 * mb, 0],
    );
  });

  test('still writes at most 500 small rows at once', () async {
    final file = backup({
      'personas': [
        for (var i = 0; i < 1203; i++) {'persona_id': 'p$i', 'name': 'P'},
      ],
    });

    await FlutterBackupImporter(
      db,
      ImageStorageService(dir.path),
    ).importFromZipFile(file.path);

    expect(batches.rows, [500, 500, 203]);
    expect(await db.select(db.personas).get(), hasLength(1203));
  });

  test('a cancel between two batches of one table changes nothing', () async {
    final file = backup({
      'characters': characters,
      'chat_sessions': [for (var i = 0; i < 12; i++) chat(i, mb)],
    });
    // The characters are one batch, and the first chats another.
    bool cancelled() => batches.rows.length >= 2;
    final importer = FlutterBackupImporter(
      db,
      ImageStorageService(dir.path),
      ImportCancellationToken.wrap(
        isCancelled: cancelled,
        check: () {
          if (cancelled()) throw const ImportCancelledException();
        },
      ),
    );

    await expectLater(
      importer.importFromZipFile(file.path),
      throwsA(isA<ImportCancelledException>()),
    );

    expect(batches.rows, hasLength(2));
    expect((await db.select(db.characters).getSingle()).charId, 'old');
    expect(await db.select(db.chatSessions).get(), isEmpty);
  });
}

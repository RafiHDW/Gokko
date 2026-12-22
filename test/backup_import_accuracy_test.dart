import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/character_repo.dart';
import 'package:glaze_flutter/core/services/backup/backup_exporter.dart';
import 'package:glaze_flutter/core/services/backup/library_replacement.dart';
import 'package:glaze_flutter/core/services/backup_service.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/core/utils/platform_paths.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// The bytes the largest answer about the chats table held.
class _ChatReads extends QueryInterceptor {
  int largest = 0;
  final seen = <Object?>[];

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await super.runSelect(executor, statement, args);
    if (statement.contains('chat_sessions')) {
      final bytes = rows.fold<int>(
        0,
        (sum, row) => sum + ((row['messages_json'] as String?)?.length ?? 0),
      );
      if (bytes > largest) largest = bytes;
      seen.addAll([
        for (final row in rows)
          if (row.containsKey('messages_json')) row['session_id'],
      ]);
    }
    return rows;
  }
}

/// Fails to write one picture, as a full or damaged disk would.
class _BadDisk extends ImageStorageService {
  _BadDisk(super.baseDir, this.filename);

  final String filename;

  @override
  Future<String> saveBytes(
    Uint8List bytes,
    String subfolder,
    String filename,
    String ext,
  ) => filename == this.filename
      ? throw const FileSystemException('disk full')
      : super.saveBytes(bytes, subfolder, filename, ext);
}

/// What a backup or an import brings over is what was there.
void main() {
  late Directory temp;
  late Directory here;
  late Directory there;
  late AppDatabase db;
  late _ChatReads reads;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    temp = Directory.systemTemp.createTempSync('backup_accuracy_');
    here = Directory(p.join(temp.path, 'here'))..createSync();
    there = Directory(p.join(temp.path, 'there'))..createSync();
    reads = _ChatReads();
    db = AppDatabase.forTesting(NativeDatabase.memory().interceptWith(reads));
  });

  tearDown(() async {
    await db.close();
    temp.deleteSync(recursive: true);
  });

  Future<void> addCharacter(String id, [Object? gallery]) => db.customStatement(
    'INSERT INTO characters (char_id, name, gallery_json) VALUES (?, ?, ?)',
    [id, id, gallery == null ? null : jsonEncode(gallery)],
  );

  Future<void> addChat(String id, Object messages) => db.customStatement(
    'INSERT INTO chat_sessions '
    '(session_id, character_id, session_index, messages_json) '
    "VALUES (?, 'c1', 1, ?)",
    [id, messages is String ? messages : jsonEncode(messages)],
  );

  void picture(String path) => File(p.join(here.path, path))
    ..createSync(recursive: true)
    ..writeAsStringSync(path);

  Future<File> backUp({bool includeApiKeys = true}) => BackupExporter(
    db,
    ImageStorageService(here.path),
    includeApiKeys: includeApiKeys,
  ).buildArchive(temp);

  /// Restores [file] into an empty database and data folder.
  Future<(AppDatabase, List<String>)> restore(
    File file, [
    ImageStorageService? images,
  ]) async {
    final other = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(other.close);
    final skipped = await BackupService(
      other,
      images ?? ImageStorageService(there.path),
    ).importBackupFromFile(file.path);
    return (other, skipped);
  }

  Map<String, dynamic> entry(String id, String path) => {
    'id': id,
    'characterId': 'c1',
    'imagePath': path,
    'label': 'Label $id',
    'createdAt': 1000 + id.length,
  };

  group('a restored gallery', () {
    test('keeps labels, dates and order', () async {
      final gallery = [
        entry('z', 'gallery/c1/z.png'),
        entry('a', 'gallery/c1/a.jpg'),
        entry('mm', 'gallery/c1/mm.png'),
      ];
      await addCharacter('c1', gallery);
      for (final name in ['z.png', 'a.jpg', 'mm.png']) {
        picture('gallery/c1/$name');
      }

      final (other, skipped) = await restore(await backUp());

      final row = await other.select(other.characters).getSingle();
      expect(jsonDecode(row.galleryJson!), gallery);
      expect(skipped, isEmpty);
      final restored = (await CharacterRepo(other).getById('c1'))!.gallery;
      for (final e in restored) {
        expect(
          File(p.join(there.path, e.imagePath)).readAsStringSync(),
          e.imagePath,
        );
      }
    });

    test('shows pictures whose path was spelled on another platform', () async {
      final foreign = Platform.isWindows
          ? '/data/user/0/app/Glaze-R/gallery/c1/a.png'
          : r'C:\Users\Me\AppData\Roaming\Gokko\gallery\c1\a.png';
      await addCharacter('c1', [entry('a', foreign)]);
      picture('gallery/c1/a.png');

      final (other, _) = await restore(await backUp());

      final e = (await CharacterRepo(other).getById('c1'))!.gallery.single;
      expect(e.label, 'Label a');
      expect(e.imagePath, 'gallery/c1/a.png');
    });

    test('gains entries only for pictures the list does not name', () async {
      await addCharacter('c1', [entry('b', 'gallery/c1/b.png')]);
      picture('gallery/c1/a.png');
      picture('gallery/c1/b.png');
      await addCharacter('bare');
      picture('gallery/bare/x.png');

      final (other, _) = await restore(await backUp());

      final repo = CharacterRepo(other);
      final gallery = (await repo.getById('c1'))!.gallery;
      expect(gallery.map((e) => e.id), ['b', 'a']);
      expect(gallery.map((e) => e.label), ['Label b', null]);
      expect(
        (await repo.getById('bare'))!.gallery.single.imagePath,
        'gallery/bare/x.png',
      );
    });

    test('reports a picture that could not be written', () async {
      await addCharacter('c1', [
        entry('a', 'gallery/c1/a.png'),
        entry('b', 'gallery/c1/b.png'),
      ]);
      picture('gallery/c1/a.png');
      picture('gallery/c1/b.png');

      final (other, skipped) = await restore(
        await backUp(),
        _BadDisk(there.path, 'a'),
      );

      expect(skipped.single, allOf(contains('a.png'), contains('disk full')));
      final gallery = (await CharacterRepo(other).getById('c1'))!.gallery;
      expect(gallery.map((e) => e.label), ['Label a', 'Label b']);
    });
  });

  group('pictures of old chats', () {
    for (final includeApiKeys in [true, false]) {
      test('travel when a chat shows them (keys: $includeApiKeys)', () async {
        await addCharacter('c1');
        await addChat('s1', [
          {
            'id': 'm1',
            'role': 'assistant',
            'content':
                '<img src="generated/rel.jpg"> [IMG:RESULT:'
                r'C:\Users\Me\AppData\Roaming\Glaze\generated\win.png|{}]',
            'swipes': [
              '[IMG:RESULT:/x/Glaze/generated/v1.png;;*generated/v2.png]',
            ],
            'imagePath': 'generated/attached.webp',
          },
          {
            'id': 'm2',
            'role': 'user',
            'content':
                'http://127.0.0.1:5/__glaze_file__?path=C%3A%5CGlaze%5Cgenerated%5Curl.png'
                ' or see generated/end.png.',
          },
        ]);
        const shown = [
          'rel.jpg',
          'win.png',
          'v1.png',
          'v2.png',
          'attached.webp',
          'url.png',
          'end.png',
        ];
        for (final name in [...shown, 'orphan.png']) {
          picture('generated/$name');
        }

        final file = await backUp(includeApiKeys: includeApiKeys);
        final (_, skipped) = await restore(file);

        expect(skipped, isEmpty);
        expect(
          Directory(
            p.join(there.path, 'generated'),
          ).listSync().map((f) => p.basename(f.path)),
          unorderedEquals(shown),
        );
      });
    }

    test('are found in the new data folder, whatever wrote the path', () {
      final file = File(p.join(there.path, 'generated', 'a.png'))
        ..createSync(recursive: true);
      for (final path in [
        r'C:\Users\Me\AppData\Roaming\Glaze\generated\a.png',
        '/var/mobile/Containers/Data/OLD/Documents/Glaze-R/generated/a.png',
      ]) {
        final found = rebaseGlazePath(path, there.path);
        expect(found, isNotNull, reason: path);
        expect(p.equals(found!, file.path), isTrue, reason: found);
      }
      expect(rebaseGlazePath('generated/a.png', there.path), isNull);
      expect(rebaseGlazePath('/elsewhere/a.png', there.path), isNull);
    });

    test('cannot be written outside their folder', () async {
      final archive = Archive();
      void add(String name, String text) =>
          archive.addFile(ArchiveFile.bytes(name, utf8.encode(text)));
      add('manifest.json', jsonEncode({'schemaVersion': 15}));
      add('generated/..\\evil.png', 'x');
      add('gallery/../evil.png', 'x');
      final file = File(p.join(temp.path, 'evil.glz'))
        ..writeAsBytesSync(ZipEncoder().encode(archive));

      await restore(file);

      expect(
        temp
            .listSync(recursive: true)
            .where((f) => p.basename(f.path).contains('evil.png')),
        isEmpty,
      );
    });
  });

  group('an export', () {
    test('never holds many large chats at once', () async {
      const chatBytes = 1024 * 1024;
      await addCharacter('c1');
      for (var i = 0; i < 24; i++) {
        await addChat('s$i', jsonEncode(['x' * chatBytes]));
      }
      // Larger than a page: it still has to come over, alone.
      await addChat('huge', jsonEncode(['y' * (6 * chatBytes)]));
      await addChat('last', '[]');
      reads
        ..largest = 0
        ..seen.clear();

      final file = await backUp();

      expect(reads.largest, lessThan(7 * chatBytes));
      expect(reads.seen, [for (var i = 0; i < 24; i++) 's$i', 'huge', 'last']);
      final (other, _) = await restore(file);
      expect(await other.select(other.chatSessions).get(), hasLength(26));
    });

    test('brings every row of a table longer than a page', () async {
      await db.customStatement(
        'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
        'WHERE i < 1203) INSERT INTO personas (persona_id, name) '
        "SELECT 'p' || i, 'P' FROM n",
      );
      // A gap where a page would end.
      await db.customStatement(
        'DELETE FROM personas WHERE rowid BETWEEN 490 AND 510',
      );
      final (other, _) = await restore(await backUp());
      expect(await other.select(other.personas).get(), hasLength(1203 - 21));
    });
  });

  group('an import from another app', () {
    /// One row in every table, so none can be forgotten.
    Future<void> fillEveryTable() async {
      await db.customStatement('PRAGMA foreign_keys = OFF');
      await db.customStatement('PRAGMA ignore_check_constraints = ON');
      // These demand rows of other tables to exist first.
      for (final name in [
        'lorebook_use_selection_requires_variation',
        'lorebook_use_selection_requires_entry',
      ]) {
        await db.customStatement('DROP TRIGGER $name');
      }
      for (final table in db.allTables) {
        final name = table.actualTableName;
        final info = await db.customSelect("PRAGMA table_info('$name')").get();
        final columns = [
          for (final c in info)
            if (c.data['dflt_value'] == null &&
                (c.read<int>('notnull') == 1 || c.read<int>('pk') > 0))
              c,
        ];
        String value(String type) => switch (type) {
          'INTEGER' => '7',
          'REAL' => '0.5',
          _ => "'old'",
        };
        await db.customStatement(
          'INSERT OR REPLACE INTO "$name" '
          '(${columns.map((c) => '"${c.read<String>('name')}"').join(', ')}) '
          'VALUES '
          '(${columns.map((c) => value(c.read<String>('type'))).join(', ')})',
        );
      }
      await db.customStatement('PRAGMA ignore_check_constraints = OFF');
    }

    Future<Map<String, int>> rows() async => {
      for (final table in db.allTables)
        table.actualTableName:
            (await db
                    .customSelect(
                      'SELECT count(*) AS n FROM "${table.actualTableName}"',
                    )
                    .getSingle())
                .read<int>('n'),
    };

    File oldGlaze(List<Object> characters) =>
        File(p.join(temp.path, 'old.json'))..writeAsStringSync(
          jsonEncode({'_isGlazeBackup': true, 'characters': characters}),
        );

    File tavern(String content) {
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('worlds/book.json', utf8.encode(content)));
      return File(p.join(temp.path, 'st.zip'))
        ..writeAsBytesSync(ZipEncoder().encode(archive));
    }

    for (final (app, file, brought) in <(String, File Function(), String)>[
      ('SillyTavern', () => tavern('{"entries":{}}'), 'lorebooks'),
      (
        'Tavo',
        () => File('test/fixtures/tavo/tavo_backup_v1.6.2.tbk'),
        'characters',
      ),
      (
        'old Glaze',
        () => oldGlaze([
          {'id': 'new', 'name': 'New'},
        ]),
        'characters',
      ),
    ]) {
      test('$app leaves no row of the old library behind', () async {
        await fillEveryTable();
        await BackupService(
          db,
          ImageStorageService(here.path),
        ).importBackupFromFile(file().path);

        final old = <String>[];
        for (final table in db.allTables) {
          final name = table.actualTableName;
          final found = await db.customSelect('SELECT * FROM "$name"').get();
          if (found.any((r) => r.data.values.contains('old'))) old.add(name);
        }
        expect(old, ['studio_preset_rows'], reason: 'the only one kept');
        expect((await rows())[brought], greaterThan(0));
      });
    }

    for (final (app, file) in <(String, File Function())>[
      ('SillyTavern', () => tavern('{')),
      ('old Glaze', () => oldGlaze([])),
    ]) {
      test('$app that is refused changes no table', () async {
        await fillEveryTable();
        final before = await rows();
        expect(before.values, everyElement(greaterThan(0)));
        await expectLater(
          BackupService(
            db,
            ImageStorageService(here.path),
          ).importBackupFromFile(file().path),
          throwsA(isA<NothingToImportException>()),
        );
        expect(await rows(), before);
      });
    }

    test('SillyTavern reports unreadable messages', () async {
      final card = base64Encode(
        utf8.encode(
          jsonEncode({
            'spec': 'chara_card_v2',
            'data': {'name': 'Ann'},
          }),
        ),
      );
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('characters/Ann.png', _png(card)))
        ..addFile(
          ArchiveFile.bytes(
            'chats/Ann/one.jsonl',
            utf8.encode(
              '{"user_name":"Me","character_name":"Ann","create_date":1}\n'
              '{"mes":"hi","is_user":true,"send_date":1687184400}\n'
              '{"mes":"broken\n'
              '{"mes":"hello","send_date":"June 19, 2023 2:20pm"}\n',
            ),
          ),
        );
      final file = File(p.join(temp.path, 'st.zip'))
        ..writeAsBytesSync(ZipEncoder().encode(archive));

      final skipped = await BackupService(
        db,
        ImageStorageService(here.path),
      ).importBackupFromFile(file.path);

      expect(
        skipped.single,
        allOf(contains('one.jsonl'), contains('1 unreadable message')),
      );
      final chat = await db.select(db.chatSessions).getSingle();
      expect(
        (jsonDecode(chat.messagesJson) as List).map((m) => m['timestamp']),
        [1687184400000, DateTime(2023, 6, 19, 14, 20).millisecondsSinceEpoch],
      );
    });
  });
}

/// A PNG holding nothing but a character card.
Uint8List _png(String card) {
  List<int> chunk(String type, List<int> data) => [
    ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
    ...ascii.encode(type),
    ...data,
    0,
    0,
    0,
    0,
  ];
  return Uint8List.fromList([
    137, 80, 78, 71, 13, 10, 26, 10, //
    ...chunk('tEXt', [...ascii.encode('chara'), 0, ...ascii.encode(card)]),
    ...chunk('IEND', const []),
  ]);
}

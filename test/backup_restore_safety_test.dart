import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/services/backup/backup_exporter.dart';
import 'package:glaze_flutter/core/services/backup/library_replacement.dart';
import 'package:glaze_flutter/core/services/backup_service.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';

const _tavoBackup = 'test/fixtures/tavo/tavo_backup_v1.6.2.tbk';

/// What the sync engine remembers about the library that is there now. Kept
/// across a restore, it would make the next push unlist that library.
const _history = {
  'gz_sync_manifest_v2': 'old manifest',
  'gz_sync_deleted_entries': 'old deletions',
  'gz_sync_pending_pull_manifest': 'old pull',
};

class _Images extends ImageStorageService {
  _Images(super.basePath);

  final avatars = <String>{};

  @override
  Future<String> saveAvatar(String characterId, Uint8List imageBytes) async {
    avatars.add(characterId);
    return '/avatars/$characterId.png';
  }

  @override
  Future<String?> saveThumbnail(String id, Uint8List imageBytes) async => null;

  @override
  Future<void> deleteAvatar(String characterId) async =>
      avatars.remove(characterId);
}

/// A restore replaces the whole library, so a file that is not what it looks
/// like, or that turns out to be damaged, must leave the old one alone.
void main() {
  late Directory dir;
  late AppDatabase db;
  late _Images images;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      ..._history,
      'gz_sync_device_id': 'this device',
      'activePersonaId': 'old persona',
    });
    prefs = await SharedPreferences.getInstance();
    dir = Directory.systemTemp.createTempSync('restore_safety_');
    images = _Images(dir.path);
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.customStatement(
      "INSERT INTO characters (char_id, name) VALUES ('old', 'Original')",
    );
  });

  tearDown(() async {
    await db.close();
    dir.deleteSync(recursive: true);
  });

  String zip(Map<String, List<int>> files) {
    final archive = Archive();
    for (final MapEntry(key: name, value: bytes) in files.entries) {
      archive.addFile(ArchiveFile.bytes(name, bytes));
    }
    return (File(
      '${dir.path}/backup.zip',
    )..writeAsBytesSync(ZipEncoder().encode(archive))).path;
  }

  String json(Object? data) => (File(
    '${dir.path}/backup.json',
  )..writeAsStringSync(jsonEncode(data))).path;

  Future<List<String>> characterNames() async => [
    for (final row in await db.select(db.characters).get()) row.name,
  ];

  Future<List<String>> restore(String path) =>
      BackupService(db, images).importBackupFromFile(path);

  Future<void> expectUntouched() async {
    expect(await characterNames(), ['Original']);
    expect(await db.select(db.personas).get(), isEmpty);
    expect(await db.select(db.lorebooks).get(), isEmpty);
    expect(images.avatars, isEmpty, reason: 'no leftover picture files');
    expect(
      {for (final key in _history.keys) key: prefs.get(key)},
      _history,
      reason: 'the library is the old one, so its history still holds',
    );
    expect(prefs.getString('activePersonaId'), 'old persona');
  }

  void expectHistoryReset() {
    expect(_history.keys.where(prefs.containsKey), isEmpty);
    expect(prefs.getString('gz_sync_device_id'), 'this device');
  }

  group('a Gokko backup is recognised by its own manifest', () {
    Map<String, List<int>> gokko([Map<String, List<int>> extra = const {}]) => {
      ...extra,
      'manifest.json': utf8.encode(
        jsonEncode({'schemaVersion': BackupExporter.schemaVersion}),
      ),
      'tables/characters.jsonl': utf8.encode(
        '{"char_id":"new","name":"Incoming"}',
      ),
    };

    for (final name in [
      'settings.json',
      'plugins/weather/settings.json',
      'plugins/weather/data.mdb',
      'plugins/weather/characters/a.png',
    ]) {
      test('although it holds $name', () async {
        BackupFormat? format;
        await BackupService(db, images).importBackupFromFile(
          zip(gokko({name: utf8.encode('{}')})),
          onDetected: (f) => format = f,
        );
        expect(format, BackupFormat.flutterZip);
        expect(await characterNames(), ['Incoming']);
        expectHistoryReset();
      });
    }
  });

  group('SillyTavern', () {
    Map<String, List<int>> tavern({String root = ''}) => {
      '${root}settings.json': utf8.encode(
        jsonEncode({
          'user_avatar': 'me.png',
          'power_user': {
            'personas': {'me.png': 'Me'},
          },
        }),
      ),
      '${root}User Avatars/me.png': [1],
      '${root}characters/Seraphina.png': _characterPng('Seraphina'),
      '${root}worlds/book.json': utf8.encode(
        jsonEncode({
          'entries': {
            '0': {
              'uid': 0,
              'key': ['k'],
              'content': 'c',
            },
          },
        }),
      ),
      '${root}chats/Seraphina/one.jsonl': utf8.encode(
        '{"name":"Me","is_user":true,"mes":"hi"}\n'
        '{"name":"Seraphina","is_user":false,"mes":"hello"}\n',
      ),
    };

    for (final root in ['', 'default-user/']) {
      test('a backup at "$root" replaces the library', () async {
        expect(await restore(zip(tavern(root: root))), isEmpty);
        expect(await characterNames(), ['Seraphina']);
        expect(await db.select(db.lorebooks).get(), hasLength(1));
        expect(await db.select(db.chatSessions).get(), hasLength(1));
        final persona = await db.select(db.personas).getSingle();
        expect(prefs.getString('activePersonaId'), persona.personaId);
        expectHistoryReset();
      });
    }

    test('only the worlds that were on for every chat stay on', () async {
      final files = tavern();
      files['settings.json'] = utf8.encode(
        jsonEncode({
          'world_info_settings': {
            'world_info': {
              'globalSelect': ['book'],
            },
          },
        }),
      );
      files['worlds/other.json'] = files['worlds/book.json']!;
      expect(await restore(zip(files)), isEmpty);
      final books = await db.select(db.lorebooks).get();
      expect(
        {for (final book in books) book.name: book.enabled},
        {'book': true, 'other': false},
      );
    });

    test('what could not be read is reported', () async {
      final skipped = await restore(
        zip({
          ...tavern(),
          'characters/Broken.png': [1, 2, 3],
          'worlds/broken.json': utf8.encode('{'),
        }),
      );
      expect(await characterNames(), ['Seraphina']);
      expect(skipped, hasLength(2));
      expect(
        skipped.join(),
        allOf(contains('Broken.png'), contains('broken.json')),
      );
    });

    test('a file with nothing to import is refused', () async {
      await expectLater(
        restore(zip({'settings.json': utf8.encode('{}')})),
        throwsA(isA<NothingToImportException>()),
      );
      await expectUntouched();
    });

    test('a file where no character can be read is refused', () async {
      await expectLater(
        restore(
          zip({
            ...tavern(),
            'characters/Seraphina.png': [1, 2, 3],
          }),
        ),
        throwsA(
          isA<NothingToImportException>().having(
            (e) => e.skipped.join(),
            'skipped',
            contains('Seraphina.png'),
          ),
        ),
      );
      await expectUntouched();
    });

    test('a failed write brings the old library back', () async {
      await db.customStatement(
        'CREATE TRIGGER full_disk BEFORE INSERT ON lorebooks '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await expectLater(restore(zip(tavern())), throwsA(anything));
      await expectUntouched();
    });

    test('a cancel brings the old library back', () async {
      final service = BackupService(db, images);
      await expectLater(
        service.importBackupFromFile(
          zip(tavern()),
          onProgress: (stage) {
            if (stage == 'Importing chats...') service.cancelImport();
          },
        ),
        throwsA(anything),
      );
      await expectUntouched();
    });

    test('a settings.json deep inside some other ZIP is no backup', () async {
      await expectLater(
        restore(zip({'some/tool/settings.json': utf8.encode('{}')})),
        throwsFormatException,
      );
      await expectUntouched();
    });
  });

  group('Tavo', () {
    test('a backup replaces the library', () async {
      await restore(_tavoBackup);
      expect(await characterNames(), ['Victoria Ling', 'Mira Vale']);
      expect(await db.select(db.chatSessions).get(), hasLength(3));
      expectHistoryReset();
    });

    test('a failed write brings the old library back', () async {
      await db.customStatement(
        'CREATE TRIGGER full_disk BEFORE INSERT ON chat_sessions '
        "BEGIN SELECT RAISE(ABORT, 'disk full'); END",
      );
      await expectLater(restore(_tavoBackup), throwsA(anything));
      await expectUntouched();
    });

    test('a damaged database is refused', () async {
      await expectLater(
        restore(zip({'objectbox/data.mdb': List.filled(64, 7)})),
        throwsA(anything),
      );
      await expectUntouched();
    });
  });

  group('an old Glaze JSON', () {
    Map<String, dynamic> glaze([Map<String, dynamic> keyvalue = const {}]) => {
      '_isGlazeBackup': true,
      'characters': [
        {'id': 'new', 'name': 'Incoming'},
      ],
      'keyvalue': keyvalue,
      'localStorage': {'gz_active_persona': '{"id":"new persona"}'},
    };

    test('replaces the library and reports what it left out', () async {
      final skipped = await restore(
        json(
          glaze({
            'gz_chat_ghost': {'sessions': <String, dynamic>{}},
          }),
        ),
      );
      expect(await characterNames(), ['Incoming']);
      expect(prefs.getString('activePersonaId'), 'new persona');
      expect(skipped.single, contains('ghost'));
      expectHistoryReset();
    });

    test('that fails half-way brings the old library back', () async {
      await expectLater(
        restore(json(glaze({'gz_chat_new': 'not a chat'}))),
        throwsA(anything),
      );
      await expectUntouched();
    });

    test('with nothing to import is refused', () async {
      await expectLater(
        restore(json({'_isGlazeBackup': true, 'characters': <Object>[]})),
        throwsA(isA<NothingToImportException>()),
      );
      await expectUntouched();
    });

    test('cannot bring its own sync history', () async {
      await restore(
        json({
          ...glaze(),
          'preferences': {'gz_sync_manifest_v2': 'theirs'},
        }),
      );
      expectHistoryReset();
    });
  });
}

/// A PNG with a character card in its `chara` chunk. Its checksums are zero,
/// which the card reader does not mind.
Uint8List _characterPng(String name) {
  final card = base64Encode(
    utf8.encode(
      jsonEncode({
        'spec': 'chara_card_v2',
        'data': {'name': name},
      }),
    ),
  );
  final text = [...utf8.encode('chara'), 0, ...utf8.encode(card)];
  final length = ByteData(4)..setUint32(0, text.length);
  return Uint8List.fromList([
    ...[137, 80, 78, 71, 13, 10, 26, 10],
    ...length.buffer.asUint8List(),
    ...utf8.encode('tEXt'),
    ...text,
    ...[0, 0, 0, 0],
    ...[0, 0, 0, 0],
    ...utf8.encode('IEND'),
    ...[0, 0, 0, 0],
  ]);
}

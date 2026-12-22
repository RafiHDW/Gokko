@Tags(['db-migration'])
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/database_file.dart';
import 'package:glaze_flutter/core/db/repositories/api_config_repo.dart';
import 'package:glaze_flutter/core/db/upgrade_safety_copy.dart';
import 'package:glaze_flutter/core/services/credentials/aes_gcm_cipher.dart';
import 'package:glaze_flutter/core/services/credentials/secret_box.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

import 'support/interrupted_database.dart';

const _v79 = 'test/fixtures/db/glaze_v079_0.7.0.db';
const _mark = 'planted7';

void main() {
  late Directory temp;
  late File file;
  late UpgradeSafetyCopy copy;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    SecretBox.instance = SecretBox(null);
    temp = await Directory.systemTemp.createTemp('upgrade_safety');
    file = await File(_v79).copy(p.join(temp.path, 'glaze.db'));
    copy = UpgradeSafetyCopy(file);
  });
  tearDown(() async {
    SecretBox.instance = SecretBox(null);
    await temp.delete(recursive: true);
  });

  T withFile<T>(File file, T Function(Database db) read) {
    final db = sqlite3.open(file.path);
    try {
      return read(db);
    } finally {
      db.close();
    }
  }

  /// Everything the file says, table by table.
  Map<String, Object?> contentsOf(File file) => withFile(file, (db) {
    final schema = db.select('SELECT name, sql FROM sqlite_master ORDER BY 1');
    return {
      'version': db.userVersion,
      for (final row in schema) '${row['name']}': row['sql'],
      for (final table in db.select(
        "SELECT name FROM sqlite_master WHERE type = 'table'",
      ))
        'rows ${table['name']}':
            '${db.select('SELECT * FROM ${table['name']}').rows}',
    };
  });

  Future<void> open(AppDatabase db) async {
    try {
      await db.customSelect('SELECT 1').get();
    } finally {
      await db.close();
    }
  }

  List<String> names() =>
      temp.listSync().map((e) => p.basename(e.path)).toList()..sort();

  group('an interrupted upgrade', () {
    test('changes nothing and can be started again', () async {
      final before = contentsOf(file);
      var points = 0;
      for (var stop = 20; ; stop += 45) {
        var killed = false;
        final db = AppDatabase.forTesting(
          openInterrupted(file, (count, _) => killed = count >= stop),
        );
        await open(db).catchError((_) {});
        if (!killed) break;
        points++;
        expect(contentsOf(file), before, reason: 'killed at statement $stop');
      }
      expect(points, greaterThan(4));
      expect(contentsOf(file)['version'], AppDatabase.currentSchemaVersion);
    });

    test('the new version is part of the same step', () async {
      final db = AppDatabase.forTesting(
        // Drift's own note of the version, after the upgrade was stored.
        openInterrupted(file, (_, sql) => sql == 'PRAGMA user_version'),
      );
      await open(db).catchError((_) {});
      expect(contentsOf(file)['version'], AppDatabase.currentSchemaVersion);
      await open(AppDatabase.inFile(file));
    });

    // Every step of the rebuilds that older versions could be cut off in.
    for (final next in const [
      'CREATE TABLE character_revision_rows (',
      'INSERT INTO character_revision_rows ',
      'DROP TABLE character_revision_rows_v113',
      'INSERT INTO card_evolution_collector_runs ',
      'DROP TABLE card_evolution_collector_runs_v126',
      'INSERT INTO card_evolution_claims ',
      'DROP TABLE card_evolution_claims_v127',
      'INSERT INTO studio_config_rows_v99',
      'DROP TABLE studio_config_rows',
      'ALTER TABLE studio_config_rows_v99 ',
      'INSERT INTO studio_config_rows_v101',
      'ALTER TABLE studio_config_rows_v101 ',
    ]) {
      test('by an older version, before "$next"', () async {
        var killed = false;
        final old = AppDatabase.forTesting(
          openInterrupted(
            file,
            (_, sql) => killed = killed || sql.trim().startsWith(next),
            atomic: false,
          ),
        );
        await open(old).catchError((_) {});
        expect(killed, isTrue);
        expect(contentsOf(file)['version'], 79);

        await open(AppDatabase.forTesting(NativeDatabase(file)));

        final after = contentsOf(file);
        expect(after['version'], AppDatabase.currentSchemaVersion);
        expect(
          after.keys.where((name) => RegExp(r'_v\d+$').hasMatch(name)),
          isEmpty,
        );
        expect(
          withFile(
            file,
            (db) =>
                db.select('SELECT count(*) AS n FROM characters').single['n'],
          ),
          3,
        );
      });
    }
  });

  group('a database from a newer version', () {
    setUp(() => withFile(file, (db) => db.userVersion = 999));

    test('is refused and left alone', () async {
      final before = await file.readAsBytes();
      await expectLater(
        open(AppDatabase.inFile(file)),
        throwsA(
          isA<DatabaseFromNewerVersionException>()
              .having((e) => e.stored, 'stored', 999)
              .having(
                (e) => e.supported,
                'supported',
                AppDatabase.currentSchemaVersion,
              ),
        ),
      );
      expect(await file.readAsBytes(), before);
      expect(names(), ['glaze.db']);
    });

    test('is refused by the upgrade itself too', () async {
      await expectLater(
        open(AppDatabase.forTesting(NativeDatabase(file))),
        throwsA(isA<DatabaseFromNewerVersionException>()),
      );
      expect(contentsOf(file)['version'], 999);
    });
  });

  test('the stored version is read, or null without a database', () async {
    expect(await readDatabaseVersion(file), 79);
    expect(await readDatabaseVersion(File(p.join(temp.path, 'none'))), isNull);
    expect(names(), ['glaze.db']);
    final text = File(p.join(temp.path, 'text'))..writeAsStringSync('no' * 999);
    expect(await readDatabaseVersion(text), isNull);
  });

  group('the safety copy', () {
    test('holds the library from before the upgrade', () async {
      final before = contentsOf(file);
      await open(AppDatabase.inFile(file));
      expect(contentsOf(copy.file), before);
      expect(names(), [UpgradeSafetyCopy.fileName, 'glaze.db']);
    });

    test('is only made for an upgrade', () async {
      await open(AppDatabase.inFile(file));
      await copy.delete();
      await open(AppDatabase.inFile(file));
      await file.delete();
      await open(AppDatabase.inFile(file));
      expect(names(), ['glaze.db']);
    });

    test('is replaced by the next one', () async {
      await copy.file.writeAsString('an older copy');
      await open(AppDatabase.inFile(file));
      expect(contentsOf(copy.file)['version'], 79);
      expect(names(), [UpgradeSafetyCopy.fileName, 'glaze.db']);
    });

    test('has what is still in the write-ahead log', () async {
      final db = sqlite3.open(file.path)
        ..select('PRAGMA journal_mode = WAL')
        ..execute("UPDATE personas SET name = 'in the log'");
      try {
        expect(File('${file.path}-wal').lengthSync(), greaterThan(0));
        expect(await copy.create(), isTrue);
      } finally {
        db.close();
      }
      expect(
        withFile(
          copy.file,
          (db) => db.select('SELECT name FROM personas').single['name'],
        ),
        'in the log',
      );
    });

    test(
      'that cannot be made keeps the earlier one, and the app opens',
      () async {
        await copy.file.writeAsString('an older copy');
        // In the way of the file the copy is written to first.
        final obstacle = Directory('${copy.file.path}.part');
        await Directory(p.join(obstacle.path, 'x')).create(recursive: true);

        await open(AppDatabase.inFile(file));

        expect(contentsOf(file)['version'], AppDatabase.currentSchemaVersion);
        expect(await copy.file.readAsString(), 'an older copy');
      },
    );

    test('gives way when the disk is too full to upgrade', () async {
      late Database raw;
      var freed = 0;
      final db = AppDatabase.forTesting(
        NativeDatabase(
          file,
          setup: (db) {
            raw = db;
            final pages = db.select('PRAGMA page_count').single.values.single;
            db.select('PRAGMA max_page_count = $pages');
          },
        ),
        freeUpgradeSpace: () async {
          freed++;
          raw.select('PRAGMA max_page_count = 1000000');
        },
      );
      await open(db);
      expect(freed, 1);
      expect(contentsOf(file)['version'], AppDatabase.currentSchemaVersion);
    });
  });

  group('keys in the safety copy', () {
    final box = SecretBox(AesGcmCipher(Uint8List(32)..fillRange(0, 32, 5)));

    bool holdsPlain(File file) =>
        latin1.decode(file.readAsBytesSync()).contains(_mark);

    setUp(() {
      withFile(file, (db) {
        // Removed again, so it is left in a free page.
        db
          ..execute("UPDATE personas SET prompt = '${'$_mark-old ' * 3000}'")
          ..execute("UPDATE personas SET prompt = ''")
          ..execute("UPDATE api_configs SET api_key = '$_mark-key'");
      });
      expect(holdsPlain(file), isTrue);
    });

    test('are sealed before the copy gets its name', () async {
      SecretBox.instance = box;
      expect(await copy.create(), isTrue);
      expect(holdsPlain(copy.file), isFalse);
      expect(names(), [UpgradeSafetyCopy.fileName, 'glaze.db']);

      // Put back, it opens like any library and still has its keys.
      await copy.file.rename(file.path);
      final db = AppDatabase.inFile(file);
      final configs = await ApiConfigRepo(db).getAll();
      await db.close();
      expect(configs.map((c) => c.apiKey).toSet(), {'$_mark-key'});
    });

    test('are sealed later when there was no secure store', () async {
      expect(await copy.create(), isTrue);
      expect(holdsPlain(copy.file), isTrue);

      SecretBox.instance = box;
      await copy.sealKeys();
      expect(holdsPlain(copy.file), isFalse);
      expect(names(), [UpgradeSafetyCopy.fileName, 'glaze.db']);
    });
  });
}

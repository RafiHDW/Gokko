import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/db/repositories/api_config_repo.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/models/extra_request_parameter.dart';
import 'package:glaze_flutter/core/services/backup/backup_exporter.dart';
import 'package:glaze_flutter/core/services/backup/flutter_backup_importer.dart';
import 'package:glaze_flutter/core/services/credentials/aes_gcm_cipher.dart';
import 'package:glaze_flutter/core/services/credentials/dpapi_cipher.dart';
import 'package:glaze_flutter/core/services/credentials/secret_box.dart';
import 'package:glaze_flutter/core/services/credentials/secret_migration.dart';
import 'package:glaze_flutter/core/services/credentials/secret_prefs.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _mark = 'planted7';
String _key(String place) => '${_mark}x$place';

SecretBox _box(int seed) =>
    SecretBox(AesGcmCipher(Uint8List(32)..fillRange(0, 32, seed)));

/// Works until [budget] values were sealed, then fails like a store that
/// went away.
class _Failing implements SecretCipher {
  _Failing(this.budget);
  int budget;
  final _inner = AesGcmCipher(Uint8List(32));

  @override
  String get tag => _inner.tag;
  @override
  Uint8List seal(Uint8List plain) =>
      budget-- > 0 ? _inner.seal(plain) : throw StateError('gone');
  @override
  Uint8List open(Uint8List sealed) => _inner.open(sealed);
}

/// Seals into something that opens to other text.
class _Corrupting extends _Failing {
  _Corrupting() : super(1 << 20);
  @override
  Uint8List open(Uint8List sealed) => utf8.encode('something else');
}

final _config = ApiConfig(
  id: 'main',
  name: 'Main',
  endpoint: 'https://main.example/v1/chat/completions',
  apiKey: _key('main'),
  embeddingApiKey: _key('embedding'),
  extraRequestParameters: [
    ExtraRequestParameter(key: 'X-Any', value: _key('header')),
    const ExtraRequestParameter(key: 'top_a', value: '0.5'),
  ],
);

final _prefs = <String, Object>{
  'gz_sync_tokens': jsonEncode({'dropbox': _key('cloud')}),
  'gz_chub_api_key': _key('chub'),
  'gz_dc_token': _key('datacat'),
  'pipelineSettings': jsonEncode({
    'memoryBookApi': {
      'generationEndpoint': 'https://memory.example',
      'generationApiKey': _key('memory'),
      'generationModel': 'm',
    },
  }),
};

void main() {
  late Directory temp;
  late AppDatabase db;
  late File file;

  AppDatabase openFile() => AppDatabase.forTesting(NativeDatabase(file));

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('secret_storage');
    file = File(p.join(temp.path, 'glaze.db'));
    SecretBox.instance = SecretBox(null);
    SharedPreferences.setMockInitialValues(_prefs);
    db = openFile();
  });

  tearDown(() async {
    SecretBox.instance = SecretBox(null);
    await db.close();
    await temp.delete(recursive: true);
  });

  Future<Map<String, Object?>> rawRow([String id = 'main']) async =>
      (await db
              .customSelect(
                'SELECT * FROM api_configs WHERE config_id = ?',
                variables: [Variable(id)],
              )
              .getSingle())
          .data;

  /// Places that still hold a planted key in plain text.
  Future<List<String>> plain() async => [
    for (final f in temp.listSync().whereType<File>())
      if (latin1.decode(await f.readAsBytes()).contains(_mark))
        p.basename(f.path),
    for (final key in (await SharedPreferences.getInstance()).getKeys())
      if ('${(await SharedPreferences.getInstance()).get(key)}'.contains(_mark))
        key,
  ];

  Future<void> expectAllReadable() async {
    expect(await ApiConfigRepo(db).getById('main'), isNotNull);
    final config = (await ApiConfigRepo(db).getById('main'))!;
    expect(config.apiKey, _config.apiKey);
    expect(config.embeddingApiKey, _config.embeddingApiKey);
    expect(config.extraRequestParameters, _config.extraRequestParameters);
    final prefs = await SharedPreferences.getInstance();
    for (final e in _prefs.entries) {
      expect(prefs.getSecret(e.key), e.value, reason: e.key);
    }
  }

  group('sealing', () {
    test('opens to the same text, and never twice the same bytes', () {
      final box = _box(1);
      final sealed = box.seal('ключ-key');
      expect(SecretBox.isSealed(sealed), isTrue);
      expect(sealed, isNot(box.seal('ключ-key')));
      expect(box.open(sealed), 'ключ-key');
      expect(box.seal(sealed), sealed);
      expect(box.seal(''), '');
      expect(box.open('plain'), 'plain');
    });

    test('a foreign or damaged value is locked, not garbage', () {
      final sealed = _box(1).seal('key');
      expect(_box(2).open(sealed), isNull);
      expect(_box(2).isLocked(sealed), isTrue);
      expect(SecretBox(null).isLocked(sealed), isTrue);
      final damaged =
          '${sealed.substring(0, sealed.length - 4)}${sealed.endsWith('AAAA') ? 'BBBB' : 'AAAA'}';
      expect(_box(1).open(damaged), isNull);
    });

    test('Windows data protection works for this account', () {
      final box = SecretBox(DpapiCipher());
      final sealed = box.seal(_key('windows'));
      expect(SecretBox.isSealed(sealed), isTrue);
      expect(box.open(sealed), _key('windows'));
      final bytes = base64Url.decode(base64Url.normalize(sealed.split(':')[2]));
      expect(latin1.decode(bytes), isNot(contains(_mark)));
      expect(box.open('gokko-key:w1:AAAA'), isNull);
    }, skip: !Platform.isWindows);
  });

  group('moving keys into it', () {
    test('leaves no plain copy, not even in free pages', () async {
      final repo = ApiConfigRepo(db);
      await repo.put(_config);
      // An older key, long since replaced and deleted.
      for (var i = 0; i < 40; i++) {
        await repo.put(_config.copyWith(id: 'old$i', name: 'x' * 900));
      }
      for (var i = 0; i < 40; i++) {
        await repo.delete('old$i');
      }
      expect(await plain(), contains('glaze.db'));

      SecretBox.instance = _box(1);
      await SecretMigration(db).run();
      await expectAllReadable();
      final row = await rawRow();
      expect(SecretBox.isSealed(row['api_key'] as String), isTrue);
      expect(row['extra_request_parameters_json'], contains('top_a'));
      expect(await plain(), isEmpty);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          SecretMigration.cleanupPref,
        ),
        isNull,
      );

      // Nothing left to do: the next start changes nothing.
      await SecretMigration(db).run();
      expect(await rawRow(), row);
    });

    test(
      'stopping after any step loses nothing and the next run finishes',
      () async {
        await ApiConfigRepo(db).put(_config);
        for (var budget = 0; budget < 8; budget++) {
          SecretBox.instance = SecretBox(_Failing(budget));
          await SecretMigration(db).run();
          await expectAllReadable();
          // The process is gone; the file is opened anew.
          await db.close();
          db = openFile();
          await expectAllReadable();
        }
        SecretBox.instance = SecretBox(_Failing(100));
        await SecretMigration(db).run();
        await expectAllReadable();
        expect(await plain(), isEmpty);
      },
    );

    test('an interrupted cleanup is done at the next start', () async {
      SecretBox.instance = _box(1);
      await ApiConfigRepo(db).put(_config);
      SharedPreferences.setMockInitialValues({
        SecretMigration.cleanupPref: true,
      });
      await SecretMigration(db).run();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(SecretMigration.cleanupPref), isNull);
    });

    test('a store that gives back something else changes nothing', () async {
      await ApiConfigRepo(db).put(_config);
      final before = await rawRow();
      SecretBox.instance = SecretBox(_Corrupting());
      await SecretMigration(db).run();
      expect(await rawRow(), before);
      await expectAllReadable();
    });

    test('without a store the app works as before', () async {
      await ApiConfigRepo(db).put(_config);
      final before = await rawRow();
      await SecretMigration(db).run();
      expect(await rawRow(), before);
      await expectAllReadable();
    });
  });

  group('living with it', () {
    test('a copy works alone, and deleting removes the key', () async {
      SecretBox.instance = _box(1);
      final repo = ApiConfigRepo(db);
      await repo.put(_config);
      await repo.put((await repo.getById('main'))!.copyWith(id: 'copy'));
      await repo.delete('main');
      expect((await repo.getById('copy'))!.apiKey, _config.apiKey);
      final left = await db.customSelect('SELECT * FROM api_configs').get();
      expect(left, hasLength(1));
    });

    test(
      'keys that cannot be opened show as empty and survive a save',
      () async {
        SecretBox.instance = _box(1);
        final repo = ApiConfigRepo(db);
        await repo.put(_config);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        await prefs.setSecret(
          'pipelineSettings',
          _prefs['pipelineSettings']! as String,
        );

        SecretBox.instance = SecretBox(null);
        final shown = (await repo.getById('main'))!;
        expect(shown.apiKey, '');
        expect(shown.extraRequestParameters.first.enabled, isFalse);
        expect(await repo.lockedIds(), {'main'});
        await repo.put(shown.copyWith(name: 'Renamed'));
        final settings = prefs.getSecret('pipelineSettings')!;
        expect(settings, contains('"generationModel":"m"'));
        await prefs.setSecret('pipelineSettings', settings);

        // The store is back.
        SecretBox.instance = _box(1);
        final back = (await repo.getById('main'))!;
        expect(back, _config.copyWith(name: 'Renamed'));
        expect(prefs.getSecret('pipelineSettings'), contains(_key('memory')));
        expect(await repo.lockedIds(), isEmpty);
      },
    );

    test('a locked key does not follow to another address', () async {
      SecretBox.instance = _box(1);
      final repo = ApiConfigRepo(db);
      await repo.put(_config);
      SecretBox.instance = SecretBox(null);
      await repo.put(
        (await repo.getById(
          'main',
        ))!.copyWith(endpoint: 'https://other.example/v1'),
      );
      SecretBox.instance = _box(1);
      expect((await repo.getById('main'))!.apiKey, '');
    });

    test('an entered key replaces a locked one', () async {
      SecretBox.instance = _box(1);
      final repo = ApiConfigRepo(db);
      await repo.put(_config);
      SecretBox.instance = _box(2);
      await repo.put((await repo.getById('main'))!.copyWith(apiKey: 'new'));
      expect((await repo.getById('main'))!.apiKey, 'new');
    });

    Future<File> export({required bool keys}) => BackupExporter(
      db,
      ImageStorageService(p.join(temp.path, 'device')),
      includeApiKeys: keys,
    ).buildArchive(Directory(p.join(temp.path, 'out'))..createSync());

    Future<void> restore(File archive, AppDatabase into) =>
        FlutterBackupImporter(
          into,
          ImageStorageService(p.join(temp.path, 'device')),
        ).importFromZipFile(archive.path);

    test('a backup for me opens on another device', () async {
      SecretBox.instance = _box(1);
      await ApiConfigRepo(db).put(_config);
      await SecretMigration(db).run();
      final archive = await export(keys: true);

      SecretBox.instance = _box(2);
      SharedPreferences.setMockInitialValues({});
      await db.close();
      file = File(p.join(temp.path, 'other.db'));
      db = openFile();
      await restore(archive, db);
      await expectAllReadable();
      await SecretMigration(db).run();
      await expectAllReadable();
      final row = await rawRow();
      expect(SecretBox.isSealed(row['api_key'] as String), isTrue);
    });

    test('a backup to share holds neither plain nor sealed keys', () async {
      SecretBox.instance = _box(1);
      await ApiConfigRepo(db).put(_config);
      await SecretMigration(db).run();
      final archive = await export(keys: false);
      // Restored where there is nothing, so whatever it held would show.
      await db.close();
      file = File(p.join(temp.path, 'other.db'));
      db = openFile();
      SharedPreferences.setMockInitialValues({});
      await restore(archive, db);
      final prefs = await SharedPreferences.getInstance();
      final all =
          '${await rawRow()}${{for (final k in prefs.getKeys()) k: prefs.get(k)}}';
      expect(all, isNot(contains(_mark)));
      expect(SecretBox.holdsSealed(all), isFalse);
    });

    test('a keyless restore keeps sealed keys, opened or locked', () async {
      SecretBox.instance = _box(1);
      await ApiConfigRepo(db).put(_config);
      await SecretMigration(db).run();
      final archive = await export(keys: false);
      await restore(archive, db);
      await expectAllReadable();

      SecretBox.instance = SecretBox(null);
      await restore(archive, db);
      SecretBox.instance = _box(1);
      await expectAllReadable();
    });
  });
}

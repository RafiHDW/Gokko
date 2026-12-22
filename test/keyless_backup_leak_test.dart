import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:drift/drift.dart' show Value, Variable;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/db/app_db.dart';
import 'package:glaze_flutter/core/models/api_config.dart';
import 'package:glaze_flutter/core/services/backup/backup_exporter.dart';
import 'package:glaze_flutter/core/services/backup/backup_secrets.dart';
import 'package:glaze_flutter/core/services/backup/flutter_backup_importer.dart';
import 'package:glaze_flutter/core/services/credentials/connection_keys.dart';
import 'package:glaze_flutter/core/services/credentials/credential_filter.dart';
import 'package:glaze_flutter/core/services/image_storage_service.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_manifest_parser.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_package_reader.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_store.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// Every planted key starts with this, so one search finds them all. None
/// looks like a known provider's key: a leak must not depend on the shape.
const _mark = 'planted7';

String _key(String place) => '${_mark}x$place';

/// The bytes of [archive] and of every file in it, as one searchable text.
Future<Map<String, String>> _contents(File archive) async {
  final bytes = await archive.readAsBytes();
  return {
    '(raw)': latin1.decode(bytes),
    for (final f in ZipDecoder().decodeBytes(bytes).files)
      if (f.isFile) f.name: '${f.name}\n${latin1.decode(f.readBytes()!)}',
  };
}

void main() {
  late Directory temp;
  late AppDatabase db;
  late String base;

  final prefs = <String, Object>{
    'pipelineSettings': jsonEncode({
      'memoryBookApi': {
        'generationEndpoint': 'https://memory.example/v1',
        'generationApiKey': _key('memory'),
        'generationModel': 'm',
      },
    }),
    'gz_sync_tokens': jsonEncode({
      'dropbox': {'refresh_token': _key('dropbox')},
      'gdrive': {'access_token': _key('gdrive')},
    }),
    'gz_chub_api_key': _key('chub'),
    'gz_janny_token': _key('janny'),
    'gz_cf_cookie_janitor': _key('cookie'),
    'gz_dc_session': _key('datacat'),
    'gz_imggen_api_key': _key('imggen'),
    'gz_embedding_key': _key('embeddingpref'),
    'gz_future_password': _key('future'),
    'imageProfiles': jsonEncode([
      {
        'id': 'p1',
        'name': 'Art',
        'endpoint': 'https://art.example/v1?key=${_key('arturl')}',
        'apiKey': _key('art'),
        'customHeaders': {'X-Whatever': _key('artheader')},
      },
    ]),
    'glaze.global_variables': jsonEncode({'k': _key('oldvariables')}),
    'theme_accent': '7996CE',
  };

  final parameters = [
    {'key': 'X-Service', 'value': _key('header'), 'enabled': true},
    {
      'key': 'nested',
      'value': jsonEncode({
        'auth': {'user': _key('body')},
      }),
      'enabled': true,
    },
    {'key': 'top_a', 'value': '0.5', 'enabled': true},
  ];
  final endpoint =
      'https://user:${_key('userinfo')}@main.example/v1/chat/completions?token=${_key('query')}';

  PluginStore store(String root) => PluginStore.inAppData(root);

  Future<void> plant() async {
    await db
        .into(db.apiConfigs)
        .insert(
          ApiConfigsCompanion.insert(
            configId: 'main',
            name: 'Main',
            endpoint: Value(endpoint),
            apiKey: Value(_key('0123456789main')),
            embeddingApiKey: Value(_key('embedding')),
            extraRequestParametersJson: Value(jsonEncode(parameters)),
          ),
        );
    await db.customInsert(
      'INSERT INTO extension_presets (id, name, config_json) '
      'VALUES (?, ?, ?)',
      variables: [
        Variable.withString('ext'),
        Variable.withString('Ext'),
        Variable.withString(
          jsonEncode({
            'connection': {
              'endpoint': 'https://ext.example/v1',
              'apiKey': _key('extension'),
            },
          }),
        ),
      ],
    );
    // Pasted into a chat by the user, or quoted there by an error.
    await db
        .into(db.chatSessions)
        .insert(
          ChatSessionsCompanion.insert(
            sessionId: 's1',
            characterId: 'c1',
            sessionIndex: 0,
            messagesJson: jsonEncode([
              {'content': 'my key is ${_key('0123456789main')} ok'},
            ]),
          ),
        );
    const manifest = {
      'format': 1,
      'id': 'com.example.note',
      'name': 'Note',
      'version': '1.0.0',
      'main': 'main.js',
      'author': 'Example',
      'permissions': ['network'],
    };
    final plugins = store(base);
    final plugin = await plugins.install(
      PluginPackage(
        manifest: parsePluginManifest(manifest),
        files: {
          'plugin.json': utf8.encode(jsonEncode(manifest)),
          'main.js': utf8.encode('console.log(1)'),
        },
      ),
    );
    await plugins.save(
      plugin.copyWith(config: {'service': _key('pluginsetting')}),
    );
    final data = plugins.dataDir('com.example.note');
    for (final (path, place) in [
      (p.join(data, 'storage.json'), 'pluginstorage'),
      (p.join(data, 'variables.json'), 'pluginvariables'),
      (p.join(data, 'history.json'), 'pluginhistory'),
      (p.join(data, 'network.json'), 'pluginlog'),
      (p.join(data, 'files', 'global', 'n.txt'), 'pluginfile'),
      (p.join(plugins.dataRoot, '_shared_variables.json'), 'pluginshared'),
    ]) {
      await File(path).create(recursive: true);
      await File(path).writeAsString(jsonEncode({'k': _key(place)}));
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(prefs);
    temp = await Directory.systemTemp.createTemp('keyless_leak');
    base = p.join(temp.path, 'device');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await plant();
  });

  tearDown(() async {
    await db.close();
    await temp.delete(recursive: true);
  });

  Future<File> export({required bool keys}) async {
    final out = await Directory(p.join(temp.path, 'out$keys')).create();
    return BackupExporter(
      db,
      ImageStorageService(base),
      includeApiKeys: keys,
    ).buildArchive(out);
  }

  Future<void> restore(File archive, AppDatabase into, String root) =>
      FlutterBackupImporter(
        into,
        ImageStorageService(root),
      ).importFromZipFile(archive.path);

  test('a backup to share holds none of the planted keys', () async {
    final contents = await _contents(await export(keys: false));
    final leaks = {
      for (final e in contents.entries)
        for (final m in RegExp('${_mark}x\\w*').allMatches(e.value))
          '${e.key}: ${m[0]}',
    };
    expect(leaks, isEmpty);
    // It is still a useful copy.
    expect(contents['tables/api_configs.jsonl'], contains('main.example/v1'));
    expect(contents['tables/api_configs.jsonl'], contains('top_a'));
    expect(contents['tables/chat_sessions.jsonl'], contains('my key is'));
    expect(contents.keys, contains('plugins/com.example.note/main.js'));
    expect(contents.keys.where((n) => n.startsWith('plugin_data/')), isEmpty);
  });

  test('a backup for me brings every key to a fresh install', () async {
    final archive = await export(keys: true);
    final fresh = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(fresh.close);
    SharedPreferences.setMockInitialValues({});
    final freshBase = p.join(temp.path, 'fresh');
    await restore(archive, fresh, freshBase);

    final config = await fresh.select(fresh.apiConfigs).getSingle();
    expect(config.apiKey, _key('0123456789main'));
    expect(config.embeddingApiKey, _key('embedding'));
    expect(config.endpoint, endpoint);
    expect(config.extraRequestParametersJson, contains(_key('header')));
    expect(config.extraRequestParametersJson, contains(_key('body')));
    final restored = await SharedPreferences.getInstance();
    for (final e in prefs.entries) {
      expect(restored.get(e.key), e.value, reason: e.key);
    }
    final ext = await fresh
        .customSelect('SELECT config_json FROM extension_presets')
        .get();
    expect('${ext.map((r) => r.data)}', contains(_key('extension')));
    final plugins = store(freshBase);
    expect((await plugins.loadAll()).single.config, {
      'service': _key('pluginsetting'),
    });
    final saved = File(
      p.join(plugins.dataDir('com.example.note'), 'storage.json'),
    );
    expect(await saved.readAsString(), contains(_key('pluginstorage')));
  });

  test('restoring a backup to share changes no key on this device', () async {
    final archive = await export(keys: false);
    await restore(archive, db, base);

    final config = await db.select(db.apiConfigs).getSingle();
    expect(config.apiKey, _key('0123456789main'));
    expect(config.embeddingApiKey, _key('embedding'));
    expect(config.endpoint, endpoint);
    expect(jsonDecode(config.extraRequestParametersJson), parameters);
    final after = await SharedPreferences.getInstance();
    for (final e in prefs.entries) {
      final value = after.get(e.key);
      expect(
        e.value.toString().startsWith(RegExp(r'[\[{]'))
            ? jsonDecode(value! as String)
            : value,
        e.value.toString().startsWith(RegExp(r'[\[{]'))
            ? jsonDecode(e.value as String)
            : e.value,
        reason: e.key,
      );
    }
    final ext = await db
        .customSelect('SELECT config_json FROM extension_presets')
        .get();
    expect('${ext.map((r) => r.data)}', contains(_key('extension')));
    final plugins = store(base);
    expect((await plugins.loadAll()).single.config, {
      'service': _key('pluginsetting'),
    });
    final saved = File(
      p.join(plugins.dataDir('com.example.note'), 'storage.json'),
    );
    expect(await saved.readAsString(), contains(_key('pluginstorage')));
  });

  test('a restore names the connections still missing their key', () async {
    final archive = await export(keys: false);
    final fresh = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(fresh.close);
    SharedPreferences.setMockInitialValues({});
    final importer = FlutterBackupImporter(
      fresh,
      ImageStorageService(p.join(temp.path, 'fresh')),
    );
    await importer.importFromZipFile(archive.path);
    expect(importer.missingKeys.map((c) => c.id), ['main']);

    // Over the device that has the key, nothing is missing.
    SharedPreferences.setMockInitialValues(prefs);
    final here = FlutterBackupImporter(db, ImageStorageService(base));
    await here.importFromZipFile(archive.path);
    expect(here.missingKeys, isEmpty);
  });

  group('a kept key never reaches another provider', () {
    ApiConfig connection(String id, String host, [String key = '']) =>
        ApiConfig(id: id, name: id, endpoint: 'https://$host/v1', apiKey: key);

    test('connections pair by id and address, never by position', () {
      final merged = ConnectionKeys.merge(
        [
          connection('b', 'b.example'),
          connection('a', 'elsewhere.example'),
          connection('new', 'new.example'),
        ],
        [
          connection('a', 'a.example', 'key-a'),
          connection('b', 'b.example', 'key-b'),
        ],
        keepMissing: true,
      );
      final keys = {
        for (final c in [...merged.connections, ...merged.kept])
          Uri.parse(c.endpoint).host: c.apiKey,
      };
      expect(keys['b.example'], 'key-b');
      expect(keys['elsewhere.example'], '');
      expect(keys['new.example'], '');
      // The key that found no home stays usable, at its own address.
      expect(keys['a.example'], 'key-a');
    });

    test('list items pair by id, whatever their order', () {
      Map<String, Object?> profile(String id, String key) => {
        'id': id,
        'endpoint': 'https://$id.example',
        'apiKey': key,
      };
      final out = CredentialFilter.refill(
        'profiles',
        [profile('b', ''), profile('new', ''), profile('a', '')],
        [profile('a', 'key-a'), profile('b', 'key-b')],
        keepMissing: true,
      );
      expect(out, [
        profile('b', 'key-b'),
        profile('new', ''),
        profile('a', 'key-a'),
      ]);
    });

    test('items without an id do not take the key at their position', () {
      final out = CredentialFilter.refill(
        'profiles',
        [
          {'url': 'https://b.example', 'apiKey': ''},
        ],
        [
          {'url': 'https://a.example', 'apiKey': 'key-a'},
        ],
      );
      expect(jsonEncode(out), isNot(contains('key-a')));
    });

    test('a moved address does not take the key along', () {
      final out = CredentialFilter.refill(
        'settings',
        {'generationEndpoint': 'https://b.example', 'generationApiKey': ''},
        {
          'generationEndpoint': 'https://a.example',
          'generationApiKey': 'key-a',
        },
      );
      expect(out, {
        'generationEndpoint': 'https://a.example',
        'generationApiKey': 'key-a',
      });
    });
  });

  test('stripping is stable and leaves ordinary settings alone', () {
    const settings = {
      'maxTokens': 4096,
      'tokenizer': 'claude',
      'endpoint': 'https://api.example/v1',
      'keys': ['dragon'],
      'request_parameters': [
        {'key': 'reasoning_effort', 'value': 'high', 'enabled': true},
        {'key': 'seed', 'value': '7', 'enabled': true},
      ],
    };
    expect(CredentialFilter.strip('settings', settings), settings);
    final once = CredentialFilter.strip('request_parameters', parameters);
    expect(CredentialFilter.strip('request_parameters', once), once);
  });

  test('every table that is not chat content is stripped by default', () {
    final row = BackupSecrets.stripRow('a_table_added_later', {
      'api_key': 'k1',
      'settings_json': jsonEncode({'accessToken': 'k2', 'size': 3}),
    });
    expect(row['api_key'], isNull);
    expect(jsonDecode(row['settings_json']! as String), {
      'accessToken': '',
      'size': 3,
    });
  });
}

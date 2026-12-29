import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:glaze_flutter/features/plugins/models/installed_plugin.dart';
import 'package:glaze_flutter/features/plugins/providers/plugin_library_provider.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_package_reader.dart';
import 'package:glaze_flutter/features/plugins/services/plugin_store.dart';

/// Plugin packages and stores in a temporary folder.
class PluginFixture {
  PluginFixture._(this.temp, this.store);

  static PluginFixture create() {
    final temp = Directory.systemTemp.createTempSync('k8_plugins');
    return PluginFixture._(
      temp,
      PluginStore(root: '${temp.path}/p', dataRoot: '${temp.path}/d'),
    );
  }

  final Directory temp;
  final PluginStore store;

  late final overrides = [
    pluginStoreProvider.overrideWith((ref) async => store),
  ];

  void dispose() {
    try {
      temp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows can hold a file a moment longer than the test.
    }
  }

  static Uint8List zip(Map<String, Object> files) {
    final archive = Archive();
    for (final e in files.entries) {
      archive.addFile(ArchiveFile.string(e.key, e.value as String));
    }
    return Uint8List.fromList(ZipEncoder().encode(archive));
  }

  static PluginPackage tavo({
    String id = 'com.example.radio',
    String name = 'Radio',
    String version = '1.0.0',
    List<String> permissions = const ['network'],
    String main = "fetch('https://api.radio.io/v1');",
  }) => readPluginPackage(
    zip({
      'manifest.json': jsonEncode({
        'specVersion': 2,
        'id': id,
        'name': name,
        'version': version,
        'entry': 'main.js',
        'author': 'Mira Sol',
        'description':
            'Plays a station that fits the scene, and fades it when the '
            'mood changes.',
        'localization': {
          'defaultLocale': 'en',
          'resources': {'en': 'en.json'},
        },
        'permissions': permissions,
      }),
      'main.js': main,
      'en.json': '{}',
    }),
  );

  static PluginPackage native({
    String version = '1.0.0',
    List<String> permissions = const ['network'],
    List<String> hosts = const ['api.notes.io'],
    String id = 'com.example.notes',
    String name = 'Field Notes',
    bool overChat = false,
  }) => readPluginPackage(
    zip({
      'plugin.json': jsonEncode({
        'format': 1,
        'id': id,
        'name': name,
        'version': version,
        'main': 'main.js',
        'author': 'Example',
        'permissions': permissions,
        'hosts': hosts,
        if (overChat)
          'contributes': {
            'panels': [
              {'id': 'button', 'placement': 'chat', 'src': 'button.html'},
            ],
          },
      }),
      'main.js': '',
      'button.html': '<button>Open</button>',
    }),
  );

  /// Puts [id] back to how an earlier Glaze stored it: without the hosts,
  /// and without [permissions].
  Future<void> asConvertedBefore(
    String id, {
    Set<String> permissions = const {},
  }) async {
    final file = File('${store.packageDir(id)}/plugin.json');
    final json = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    json['tavoInference'] = 2;
    json.remove('hosts');
    json['permissions'] = [
      for (final p in json['permissions'] as List)
        if (!permissions.contains(p)) p,
    ];
    await file.writeAsString(jsonEncode(json));
  }

  Future<InstalledPlugin> reload(String id) async =>
      (await reopened().loadAll()).firstWhere((x) => x.id == id);

  /// The same folders as the next launch opens them. Also what keeps a read
  /// from waiting on a save left in a widget test's stopped clock.
  PluginStore reopened() =>
      PluginStore(root: '${temp.path}/p', dataRoot: '${temp.path}/d');
}

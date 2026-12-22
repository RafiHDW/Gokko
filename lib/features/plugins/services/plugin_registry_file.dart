import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// `registry.json`: one record per installed plugin, in install order.
///
/// It is kept twice, because a damaged one would otherwise empty the plugin
/// list and the next write would make that final. The copy is written first,
/// so it is never older than the registry: a permission that was taken away
/// cannot come back with it.
class PluginRegistryFile {
  PluginRegistryFile(this.root);

  final String root;

  /// Names in [root] that start with a dot never leave the device.
  static const backupName = '.registry-backup.json';
  static const unreadableName = '.registry-unreadable.json';

  File get _file => File(p.join(root, 'registry.json'));
  File get _backup => File(p.join(root, backupName));

  Future<List<Map<String, dynamic>>> read() async {
    if (!await _file.exists()) return [];
    try {
      return await _parse(_file);
    } catch (e) {
      debugPrint('[PluginStore] registry unreadable: $e');
    }
    try {
      await _file.copy(p.join(root, unreadableName));
    } catch (e) {
      debugPrint('[PluginStore] unreadable registry not kept: $e');
    }
    try {
      return await _parse(_backup);
    } catch (e) {
      debugPrint('[PluginStore] registry copy unreadable: $e');
      return [];
    }
  }

  Future<void> write(List<Map<String, Object?>> records) async {
    await Directory(root).create(recursive: true);
    final json = jsonEncode({'version': 1, 'plugins': records});
    for (final file in [_backup, _file]) {
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(json, flush: true);
      await tmp.rename(file.path);
    }
  }

  static Future<List<Map<String, dynamic>>> _parse(File file) async {
    final json = jsonDecode(await file.readAsString());
    final list = json is Map ? json['plugins'] : null;
    if (list is! List) throw const FormatException('no list of plugins');
    return [
      for (final r in list)
        if (r is Map && r['id'] is String) Map<String, dynamic>.from(r),
    ];
  }
}

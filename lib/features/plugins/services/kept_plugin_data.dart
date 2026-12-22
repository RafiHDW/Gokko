import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/plugin_manifest.dart';
import '../runtime/plugin_storage_buffer.dart';
import 'plugin_permission_settler.dart';
import 'plugin_store.dart';

/// What a plugin saved here, set aside when another device removed the
/// plugin through sync. That device may not sync plugin data, so it cannot
/// know what it would delete. The data comes back when the plugin, by the
/// same author, is installed here again.
///
/// Moved out of the plugin's own folder: another author's plugin under the
/// same id must not find it.
class KeptPluginData {
  KeptPluginData(this.store);

  final PluginStore store;

  static const _folder = '.removed';
  static const _recordFile = 'record.json';

  Directory _dir(String id) => Directory(p.join(store.dataRoot, _folder, id));

  static String _norm(Object? author) => '${author ?? ''}'.trim().toLowerCase();

  Future<void> setAside(String id, PluginLocalPermissions plugin) async {
    await PluginStorageBuffer.flush(store.dataDir(id));
    final data = Directory(store.dataDir(id));
    final config = plugin.record['config'];
    final hasData = await data.exists();
    if (!hasData && (config is! Map || config.isEmpty)) return;
    final target = _dir(id);
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);
    await File(p.join(target.path, _recordFile)).writeAsString(
      jsonEncode({'author': plugin.manifest?.author, 'config': config}),
      flush: true,
    );
    if (hasData) await data.rename(p.join(target.path, 'data'));
  }

  /// Puts plugin [id]'s data back and returns its settings; null when none
  /// were set aside or they are another author's.
  Future<Object?> bringBack(String id, PluginManifest manifest) async {
    final kept = _dir(id);
    try {
      final json = jsonDecode(
        await File(p.join(kept.path, _recordFile)).readAsString(),
      );
      if (json is! Map || _norm(json['author']) != _norm(manifest.author)) {
        return null;
      }
      final from = Directory(p.join(kept.path, 'data'));
      final to = Directory(store.dataDir(id));
      if (await from.exists() && !await to.exists()) await from.rename(to.path);
      await kept.delete(recursive: true);
      return json['config'];
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }
}

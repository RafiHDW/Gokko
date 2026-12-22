import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../services/credentials/secret_box.dart';
import 'repositories/api_config_repo.dart';

/// The library as it was before the last schema upgrade. There is one copy at
/// most: the next upgrade replaces it.
///
/// It is made by SQLite (`VACUUM INTO`), not by copying the file: that takes in
/// what a journal still holds, and leaves out free pages, where keys from
/// before they were sealed can remain. Keys that are still plain text in the
/// library are sealed in the copy before it gets its name.
class UpgradeSafetyCopy {
  UpgradeSafetyCopy(this.database);

  final File database;

  static const fileName = 'glaze-before-upgrade.db';

  File get file => File(p.join(p.dirname(database.path), fileName));

  /// Replaces the copy with the library as it is now. When that fails, as on a
  /// full disk, the earlier copy stays and false is returned: the upgrade is
  /// one transaction, so it can go ahead without a copy.
  Future<bool> create() async {
    final source = database.path;
    final target = file.path;
    final box = SecretBox.instance;
    try {
      await Isolate.run(() => _create(source, target, box));
      return true;
    } catch (error) {
      debugPrint('No safety copy before the upgrade: $error');
      return false;
    }
  }

  /// Seals keys that are still plain text in the copy, for one that was made
  /// while the secure store was not available. Never throws.
  Future<void> sealKeys() async {
    final box = SecretBox.instance;
    if (!box.isAvailable || !await file.exists()) return;
    final path = file.path;
    try {
      await Isolate.run(() => _sealKeys(path, box));
    } catch (error) {
      debugPrint('Keys in the safety copy not sealed: $error');
    }
  }

  Future<void> delete() async {
    if (await file.exists()) await file.delete();
  }

  static void _create(String source, String target, SecretBox box) {
    final partial = File('$target.part');
    if (partial.existsSync()) partial.deleteSync();
    try {
      final db = sqlite3.open(source, mode: OpenMode.readWrite);
      try {
        db.execute('VACUUM INTO ?', [partial.path]);
      } finally {
        db.close();
      }
      _sealKeys(partial.path, box);
      partial.openSync(mode: FileMode.append)
        ..flushSync()
        ..closeSync();
      partial.renameSync(target);
    } catch (_) {
      if (partial.existsSync()) partial.deleteSync();
      rethrow;
    }
  }

  static void _sealKeys(String path, SecretBox box) {
    if (!box.isAvailable) return;
    // This isolate has its own, still empty, instance.
    SecretBox.instance = box;
    final db = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      // The replaced text is zeroed, and never reaches a journal file.
      db.execute('PRAGMA secure_delete = ON');
      db.select('PRAGMA journal_mode = MEMORY');
      final existing = {
        for (final row in db.select("PRAGMA table_info('api_configs')"))
          row['name'] as String,
      };
      for (final column in ApiConfigRepo.keyColumns) {
        if (!existing.contains(column)) continue;
        for (final row in db.select(
          'SELECT config_id, $column AS value FROM api_configs',
        )) {
          final raw = row['value'];
          if (raw is! String || raw.isEmpty) continue;
          final sealed = ApiConfigRepo.sealColumn(column, raw);
          if (sealed == raw) continue;
          db.execute('UPDATE api_configs SET $column = ? WHERE config_id = ?', [
            sealed,
            row['config_id'],
          ]);
        }
      }
    } finally {
      db.close();
    }
  }
}

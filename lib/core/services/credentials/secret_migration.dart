import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/build_channel.dart';
import '../../db/app_db.dart';
import '../../db/repositories/api_config_repo.dart';
import 'secret_box.dart';
import 'secret_prefs.dart';

/// Seals the keys that are still stored as plain text: those saved by older
/// versions, by a restore, or while the secure store was not available.
///
/// Runs at every start and after every restore, and does nothing when there
/// is nothing left. Each value is replaced in one step, only after the sealed
/// one was opened and compared, so a crash at any point leaves it readable
/// one way or the other and the next start goes on from there.
class SecretMigration {
  SecretMigration(this._db);

  final AppDatabase _db;

  /// Set before the first value is replaced and removed after the free pages
  /// are cleared, so an interrupted cleanup is done at the next start.
  /// Named per build: on Windows both builds share the preferences.
  static const cleanupPref = 'gz_keys_cleanup_pending_$buildChannel';

  /// Rebuilding a larger file would keep the app waiting too long; there,
  /// only what this run replaced is overwritten.
  static const _maxRebuildBytes = 512 * 1024 * 1024;

  Future<void> run() async {
    if (!SecretBox.instance.isAvailable) return;
    final prefs = await SharedPreferences.getInstance();
    await _sealPreferences(prefs);
    await _sealConnections(prefs);
    if (prefs.getBool(cleanupPref) ?? false) await _cleanUp(prefs);
  }

  Future<void> _sealPreferences(SharedPreferences prefs) async {
    for (final key in SecretPrefs.all) {
      final raw = prefs.get(key);
      if (raw is! String) continue;
      final plain = prefs.getSecret(key);
      if (plain == null) continue;
      final sealed = SecretPrefs.sealedFor(key, plain, raw);
      if (SecretBox.holdsSealed(raw) || !SecretBox.holdsSealed(sealed)) {
        continue;
      }
      await prefs.setString(key, sealed);
      if (prefs.getSecret(key) != plain) await prefs.setString(key, raw);
    }
  }

  Future<void> _sealConnections(SharedPreferences prefs) async {
    const columns = [
      'api_key',
      'embedding_api_key',
      'extra_request_parameters_json',
    ];
    final rows = await _db
        .customSelect(
          'SELECT config_id, ${columns.join(', ')} FROM api_configs',
        )
        .get();
    var overwrites = false;
    for (final row in rows) {
      for (final column in columns) {
        final raw = row.data[column];
        if (raw is! String || raw.isEmpty) continue;
        final isKey = column != columns.last;
        final sealed = isKey
            ? SecretBox.instance.seal(raw)
            : ApiConfigRepo.sealParametersJson(raw);
        if (sealed == raw) continue;
        if (!overwrites) {
          overwrites = true;
          await prefs.setBool(cleanupPref, true);
          // The bytes that are replaced get zeroed instead of left behind.
          await _db.customStatement('PRAGMA secure_delete = ON');
        }
        await _replace(row.read<String>('config_id'), column, raw, sealed);
      }
    }
  }

  /// Replaces [raw] unless the user changed it meanwhile, and takes it back
  /// when what was stored does not open to the same text.
  Future<void> _replace(String id, String column, String raw, String sealed) =>
      _db.transaction(() async {
        await _db.customUpdate(
          'UPDATE api_configs SET $column = ? '
          'WHERE config_id = ? AND $column = ?',
          variables: [Variable(sealed), Variable(id), Variable(raw)],
        );
        final stored = await _db
            .customSelect(
              'SELECT $column AS v FROM api_configs WHERE config_id = ?',
              variables: [Variable(id)],
            )
            .getSingleOrNull();
        final value = stored?.data['v'];
        if (value == sealed &&
            SecretBox.instance.openText(sealed) !=
                SecretBox.instance.openText(raw)) {
          throw StateError('a sealed key did not open again');
        }
      });

  /// Rebuilds the file, so earlier copies of the keys in its free pages and
  /// its write-ahead log are gone too.
  Future<void> _cleanUp(SharedPreferences prefs) async {
    try {
      final size = await _db
          .customSelect(
            'SELECT page_count * page_size AS n '
            'FROM pragma_page_count(), pragma_page_size()',
          )
          .getSingle();
      if (size.read<int>('n') <= _maxRebuildBytes) {
        await _db.customStatement('VACUUM');
      }
      await _db.customSelect('PRAGMA wal_checkpoint(TRUNCATE)').get();
      await prefs.remove(cleanupPref);
    } catch (error) {
      // A full disk or a busy file: the keys are sealed, only the cleanup
      // waits for the next start.
      debugPrint('Key cleanup postponed: $error');
    } finally {
      await _db.customStatement('PRAGMA secure_delete = OFF');
    }
  }
}

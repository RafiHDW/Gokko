import 'package:shared_preferences/shared_preferences.dart';

import '../../db/app_db.dart';
import '../../db/repositories/api_config_repo.dart';
import '../credentials/connection_keys.dart';
import 'backup_sync_history.dart';

/// Thrown when nothing in a backup could be read, so the library was kept.
class NothingToImportException implements Exception {
  /// Why each item was left out, when the file held any.
  final List<String> skipped;

  const NothingToImportException([this.skipped = const []]);

  @override
  String toString() => [
    'Nothing in this file could be imported.',
    ...skipped,
  ].join('\n');
}

/// Runs [import], which clears and refills the library, in one transaction.
///
/// Every importer goes through here. If [import] throws (a damaged file, a
/// cancel, [NothingToImportException]), the old library stays as it was. If it
/// succeeds, the sync history is dropped with it: that history describes the
/// old library, and kept, it would make the next push remove the old library
/// from the cloud. It is dropped before the commit, so a crash in between
/// leaves the old library without a history, never the reverse.
Future<T> replaceLibrary<T>(
  AppDatabase db,
  Future<T> Function() import, {
  void Function()? onReplaced,
}) async {
  // foreign_keys cannot change inside a transaction, so it is set outside.
  await db.customStatement('PRAGMA foreign_keys = OFF');
  final T result;
  try {
    result = await db.transaction(() async {
      final imported = await import();
      await BackupSyncHistory.reset();
      return imported;
    });
  } finally {
    await db.customStatement('PRAGMA foreign_keys = ON');
  }
  onReplaced?.call();
  return result;
}

/// Tables that stay when a backup from another app replaces the library.
///
/// Studio presets are the user's own setup. No other app's backup can bring
/// any, and the built-in one is only made with a new database.
const _keptTables = {'studio_preset_rows'};

/// Empties the library before a backup from another app fills it: every table
/// but [_keptTables], so a new table is covered without being named here. The
/// rows of the old library left in one would attach to imported chats and
/// characters that happen to get the same id.
///
/// Call it inside [replaceLibrary], which brings the rows back on a failure.
Future<void> clearLibraryTables(AppDatabase db) async {
  for (final table in db.allTables) {
    if (_keptTables.contains(table.actualTableName)) continue;
    await db.customStatement('DELETE FROM "${table.actualTableName}"');
  }
}

/// Runs [import], which replaces the connections, and puts this device's keys
/// back into those that arrived without one. Connections of this device that
/// hold a key and did not arrive stay too: nothing in the file replaces it.
///
/// For a backup of another app ([foreign]) this applies only when it brought
/// no key at all; one that did replaces the connections like the rest.
Future<void> keepingLocalConnections(
  AppDatabase db,
  Future<void> Function() import, {
  bool foreign = false,
}) async {
  final repo = ApiConfigRepo(db);
  final local = await repo.getAll();
  final locked = await repo.lockedRows();
  await import();
  final arrived = await repo.getAll();
  if (foreign && arrived.any(ConnectionKeys.holdsKeys)) return;
  final merged = ConnectionKeys.merge(
    arrived,
    local,
    keepMissing: true,
  );
  for (final config in [...merged.connections, ...merged.kept]) {
    await repo.put(config);
  }
  await repo.restoreLocked(locked);
}

/// Runs [body] and, if it throws, puts every preference back as it was.
Future<T> restoringPreferencesOnError<T>(Future<T> Function() body) async {
  final prefs = await SharedPreferences.getInstance();
  final before = {for (final key in prefs.getKeys()) key: prefs.get(key)};
  try {
    return await body();
  } catch (_) {
    for (final key in prefs.getKeys()) {
      if (!before.containsKey(key)) await prefs.remove(key);
    }
    for (final MapEntry(:key, :value) in before.entries) {
      if (prefs.get(key) == value) continue;
      switch (value) {
        case bool():
          await prefs.setBool(key, value);
        case int():
          await prefs.setInt(key, value);
        case double():
          await prefs.setDouble(key, value);
        case String():
          await prefs.setString(key, value);
        case List():
          await prefs.setStringList(key, value.cast<String>());
      }
    }
    rethrow;
  }
}

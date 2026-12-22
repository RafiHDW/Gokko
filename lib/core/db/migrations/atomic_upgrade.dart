part of '../app_db.dart';

extension _AppDatabaseAtomicUpgrade on AppDatabase {
  /// Runs [steps] and stores the new version [to] in one transaction. An
  /// upgrade that is cut off leaves the database as it was, and the next start
  /// runs it again from the beginning.
  Future<void> _atomically(int to, Future<void> Function() steps) =>
      transaction(() async {
        await steps();
        // Drift only stores the version after this returns. Without it here, a
        // crash in between would run every step again on the finished tables.
        await customStatement('PRAGMA user_version = $to');
      });

  Future<void> _upgradeAtomically(
    int from,
    int to,
    Future<void> Function() steps,
  ) async {
    if (from > to) throw DatabaseFromNewerVersionException(from, to);
    try {
      await _atomically(to, steps);
    } catch (error) {
      final freeSpace = _freeUpgradeSpace;
      if (freeSpace == null || !_isDiskFull(error)) rethrow;
      // The safety copy may be what filled the disk. Nothing was changed, so
      // the library is more use upgraded than locked behind its own copy.
      debugPrint('Upgrade again without a safety copy: the disk is full');
      await freeSpace();
      await _atomically(to, steps);
    }
  }

  /// Names a table that is about to be rebuilt [oldName].
  ///
  /// Versions before the upgrade ran in one transaction could be cut off with
  /// [oldName] in place. It holds every row until the rebuild drops it, so
  /// what was built from it is thrown away and built again.
  Future<void> _renameForRebuild(String table, String oldName) async {
    if (await _tableExists(oldName)) {
      await customStatement('DROP TABLE IF EXISTS $table');
    } else {
      await customStatement('ALTER TABLE $table RENAME TO $oldName');
    }
  }

  /// The same for a rebuild that fills [newName] and then puts it in the place
  /// of [table]: without [table], [newName] is finished and only its name is
  /// not. Otherwise it may be half full and is built again.
  Future<void> _finishRebuild(String table, String newName) async {
    if (!await _tableExists(newName)) return;
    await customStatement(
      await _tableExists(table)
          ? 'DROP TABLE $newName'
          : 'ALTER TABLE $newName RENAME TO $table',
    );
  }

  Future<bool> _tableExists(String name) async => (await customSelect(
    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
    variables: [Variable(name)],
  ).get()).isNotEmpty;
}

/// Whether [error] is SQLite's "disk is full". Drift wraps errors from its
/// background isolate and from a failed rollback; their text names the cause.
bool _isDiskFull(Object error) => '$error'.contains('SqliteException(13)');

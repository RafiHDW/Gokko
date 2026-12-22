import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../utils/platform_paths.dart';

/// The file that holds the library.
Future<File> databaseFile() async =>
    File(p.join(await getAppDataDir(), 'glaze.db'));

/// The database was last written by a newer version of the app, whose tables
/// this one does not know. Opening it would lower its version number, and the
/// next update would then run its steps on tables that already have them.
class DatabaseFromNewerVersionException implements Exception {
  const DatabaseFromNewerVersionException(this.stored, this.supported);

  final int stored;
  final int supported;

  @override
  String toString() =>
      'The library was saved by a newer version of the app '
      '(database version $stored, this app knows $supported). '
      'Nothing was changed.';
}

/// The schema version stored in [file], or null when there is no database or
/// it cannot be read.
///
/// Asks SQLite instead of reading the file header: after a crash the header
/// can hold a version that is about to be rolled back.
Future<int?> readDatabaseVersion(File file) async {
  if (!await file.exists() || await file.length() == 0) return null;
  final path = file.path;
  return Isolate.run(() {
    try {
      final db = sqlite3.open(path, mode: OpenMode.readWrite);
      try {
        return db.userVersion;
      } finally {
        db.close();
      }
    } on SqliteException {
      return null;
    }
  });
}

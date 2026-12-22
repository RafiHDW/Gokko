import 'dart:io';

import 'id_generator.dart';

/// Writes [bytes] next to [path] and renames the result into place, so a crash
/// or a full disk leaves the old file, or none, but never half of a new one.
Future<void> writeFileAtomically(String path, List<int> bytes) async {
  final temporary = File('$path.${generateId()}$_suffix');
  try {
    await temporary.writeAsBytes(bytes, flush: true);
    await _replace(temporary, path);
  } catch (_) {
    try {
      await temporary.delete();
    } on FileSystemException {
      // It was never created, or [deleteLeftoverTemporaryFiles] gets it.
    }
    rethrow;
  }
}

const _suffix = '.gokko-tmp';

/// Removes what a crash in [writeFileAtomically] left in [folder] and the
/// folders in it. Files young enough to be a write in progress stay.
Future<void> deleteLeftoverTemporaryFiles(Directory folder) async {
  if (!await folder.exists()) return;
  final limit = DateTime.now().subtract(const Duration(hours: 1));
  await for (final entity in folder.list(recursive: true)) {
    if (entity is! File || !entity.path.endsWith(_suffix)) continue;
    try {
      if ((await entity.lastModified()).isBefore(limit)) await entity.delete();
    } on FileSystemException {
      // In use or already gone.
    }
  }
}

/// Windows refuses to replace a file while something reads it, such as an
/// avatar that is being drawn. That is over in a moment.
Future<void> _replace(File temporary, String path) async {
  for (var attempt = 1; ; attempt++) {
    try {
      await temporary.rename(path);
      return;
    } on FileSystemException {
      if (!Platform.isWindows || attempt == 10) rethrow;
      await Future<void>.delayed(Duration(milliseconds: 20 * attempt));
    }
  }
}

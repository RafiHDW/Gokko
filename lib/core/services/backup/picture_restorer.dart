import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:path/path.dart' as p;

import '../../db/app_db.dart';
import '../image_storage_service.dart';
import 'backup_cancel.dart';
import 'backup_storage.dart';
import 'generated_pictures.dart';

/// Writes the gallery and chat pictures of a backup into the data folder.
class PictureRestorer {
  final AppDatabase _db;
  final ImageStorageService _images;
  final ImportCancellationToken _cancel;

  /// Pictures that could not be restored, for the end of the restore.
  final List<String> skipped;

  PictureRestorer(this._db, this._images, this._cancel, this.skipped);

  /// Restores `gallery/<character>/<file>`. The characters came back with
  /// their gallery lists, so labels, dates and order are already there.
  Future<void> restoreGallery(Iterable<ArchiveFile> files) async {
    final written = <String, List<String>>{};
    for (final file in files) {
      _cancel.check();
      final parts = file.name.split('/');
      if (parts.length != 3) continue;
      final path = await _write(file, 'gallery/${parts[1]}', parts);
      if (path != null) {
        written.putIfAbsent(parts[1], () => []).add(p.basename(path));
      }
    }
    for (final MapEntry(key: charId, value: names) in written.entries) {
      try {
        await _link(charId, names);
      } catch (e) {
        skipped.add('Gallery of $charId: $e');
      }
    }
  }

  /// Restores `generated/<file>`, the pictures chats refer to.
  Future<void> restoreGenerated(Iterable<ArchiveFile> files) async {
    for (final file in files) {
      _cancel.check();
      final parts = file.name.split('/');
      if (parts.length != 2) continue;
      await _write(file, GeneratedPictures.folder, parts);
    }
  }

  /// Writes [file] into [folder] and returns where, or null when it failed.
  Future<String?> _write(
    ArchiveFile file,
    String folder,
    List<String> parts,
  ) async {
    try {
      if (!parts.every(_isPlainName)) {
        throw const FormatException('unsafe file name');
      }
      final bytes = file.readBytes();
      if (bytes == null) throw const FormatException('unreadable');
      final ext = p.extension(parts.last).replaceFirst('.', '');
      return await _images.saveBytes(
        bytes,
        folder,
        p.basenameWithoutExtension(parts.last),
        ext.isEmpty ? 'png' : ext,
      );
    } catch (e) {
      // One bad picture is left out; a full disk would leave out all the rest.
      if (isOutOfSpace(e)) rethrow;
      skipped.add('Image ${file.name}: $e');
      return null;
    } finally {
      file.clear();
    }
  }

  /// A name that stays inside its folder on every platform.
  static bool _isPlainName(String name) =>
      name.isNotEmpty &&
      name != '.' &&
      name != '..' &&
      !name.contains(RegExp(r'[\\/:]'));

  /// Makes the gallery list of [charId] show the pictures [names]. An entry
  /// changes only when its path does not lead to its picture on this device,
  /// and only pictures no entry names get a new one.
  Future<void> _link(String charId, List<String> names) async {
    final row = await _db
        .customSelect(
          'SELECT gallery_json FROM characters WHERE char_id = ?',
          variables: [Variable.withString(charId)],
        )
        .getSingleOrNull();
    if (row == null) return;

    final entries = _entries(row.readNullable<String>('gallery_json'));
    final unlisted = [...names];
    var changed = false;
    for (final entry in entries) {
      final name = _pictureOf(entry, names);
      if (name == null) continue;
      unlisted.remove(name);
      final path = entry['imagePath'];
      final found = path is String ? _images.absolutePath(path) : null;
      final target = p.join(_images.baseDir, 'gallery', charId, name);
      if (found != null && p.equals(found, target)) continue;
      entry['imagePath'] = 'gallery/$charId/$name';
      changed = true;
    }
    for (final name in unlisted) {
      entries.add({
        'id': p.basenameWithoutExtension(name),
        'characterId': charId,
        'imagePath': 'gallery/$charId/$name',
      });
      changed = true;
    }
    if (!changed) return;
    await _db.customStatement(
      'UPDATE characters SET gallery_json = ? WHERE char_id = ?',
      [jsonEncode(entries), charId],
    );
  }

  static List<Map<String, dynamic>> _entries(String? json) {
    if (json == null || json.isEmpty) return [];
    try {
      return (jsonDecode(json) as List)
          .whereType<Map<String, dynamic>>()
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// The picture of [entry] among [names]: by file name, else by id.
  static String? _pictureOf(Map<String, dynamic> entry, List<String> names) {
    final path = entry['imagePath'];
    if (path is String) {
      final name = path.split(RegExp(r'[\\/]')).last;
      if (names.contains(name)) return name;
    }
    for (final name in names) {
      if (p.basenameWithoutExtension(name) == entry['id']) return name;
    }
    return null;
  }
}

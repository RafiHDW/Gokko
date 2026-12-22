import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../db/repositories/character_repo.dart';
import '../db/repositories/persona_repo.dart';
import '../db/repositories/preset_repo.dart';
import '../utils/platform_paths.dart';
import 'image_storage_service.dart';

/// Deletes the picture files of characters, personas and presets that were
/// removed from the library on this device.
///
/// Touches nothing outside the app's own `avatars`, `thumbnails` and `gallery`
/// folders, and nothing another item still shows. When it cannot tell, it
/// leaves the files where they are. The counterpart for deletions that arrive
/// from another device is `SyncDeletedPictures`.
class LibraryPictureCleanup {
  final CharacterRepo _characters;
  final PersonaRepo _personas;
  final PresetRepo _presets;
  final ImageStorageService _images;

  LibraryPictureCleanup(
    this._characters,
    this._personas,
    this._presets,
    this._images,
  );

  /// Call when the items are gone from the database. [avatars] are the stored
  /// avatar or cover paths they had, [characterIds] the deleted characters,
  /// whose gallery folders go too.
  Future<void> afterDeletion({
    Iterable<String?> avatars = const [],
    Iterable<String> characterIds = const [],
  }) async {
    try {
      final used = await _picturesInUse();
      for (final avatar in avatars) {
        await _attempt(() => _deleteAvatar(avatar, used));
      }
      for (final id in characterIds) {
        await _attempt(() => _deleteGallery(id, used));
      }
    } catch (error) {
      // The deletion itself is done; only disk space is lost.
      debugPrint('[library] pictures of a deleted item: $error');
    }
  }

  /// One file that cannot be deleted does not keep the others.
  Future<void> _attempt(Future<void> Function() delete) async {
    try {
      await delete();
    } on FileSystemException catch (error) {
      debugPrint('[library] picture of a deleted item: $error');
    }
  }

  Future<Set<String>> _picturesInUse() async => {
    for (final path in [
      ...await _characters.getPicturePaths(),
      for (final persona in await _personas.getAll()) ?persona.avatarPath,
      for (final preset in await _presets.getAll()) ?preset.imagePath,
    ])
      if (_images.absolutePath(path) case final absolute? when path.isNotEmpty)
        p.canonicalize(absolute),
  };

  Future<void> _deleteAvatar(String? stored, Set<String> used) async {
    if (stored == null || stored.isEmpty) return;
    final path = _images.absolutePath(stored);
    if (path == null ||
        !p.isWithin(p.join(_images.baseDir, 'avatars'), path) ||
        used.contains(p.canonicalize(path))) {
      return;
    }
    await _deleteFile(File(path));
    // Another avatar of the same name has the same thumbnail.
    final own = p.basenameWithoutExtension(p.canonicalize(path));
    if (used.any((u) => p.basenameWithoutExtension(u) == own)) return;
    final name = p.basenameWithoutExtension(path);
    for (final ext in kThumbnailExtensions) {
      await _deleteFile(
        File(p.join(_images.baseDir, 'thumbnails', '$name.$ext')),
      );
    }
  }

  Future<void> _deleteGallery(String id, Set<String> used) async {
    if (!_isPlain(id) || await _characters.getById(id) != null) return;
    final folder = Directory(p.join(_images.baseDir, 'gallery', id));
    if (!await folder.exists()) return;
    if (!used.any((u) => p.isWithin(folder.path, u))) {
      await folder.delete(recursive: true);
      return;
    }
    await for (final file in folder.list(followLinks: false)) {
      if (file is File && !used.contains(p.canonicalize(file.path))) {
        await _attempt(() => _deleteFile(file));
      }
    }
  }

  /// False for an id that would name another folder, as `..` does. Windows
  /// drops dots and spaces at the end of a name.
  static bool _isPlain(String id) =>
      id.isNotEmpty &&
      id.trim() == id &&
      !id.startsWith('.') &&
      !id.endsWith('.') &&
      !RegExp(r'[/\\:\x00-\x1f]').hasMatch(id);

  static Future<void> _deleteFile(File file) async {
    if (await file.exists()) await file.delete();
  }
}

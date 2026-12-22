import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/utils/platform_paths.dart';
import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_publication.dart';

/// Removes the avatar and gallery of deleted characters and personas: in the
/// cloud after the deletion was published, and on a device that received it.
///
/// An item that is absent, or could not be read, is never taken for a deleted
/// one. Anything unclear leaves the files where they are.
class SyncDeletedPictures {
  static const _pendingKey = 'gz_sync_pending_picture_trash';
  static const _types = {'character', 'persona'};

  final CloudAdapter _adapter;
  final SyncCharacterStore _characters;
  final SyncPersonaStore _personas;
  final SyncPresetStore _presets;
  final SyncImageStore _images;

  SyncDeletedPictures(
    this._adapter,
    this._characters,
    this._personas,
    this._presets,
    this._images,
  );

  static bool handles(String type) => _types.contains(type);

  /// The cloud folder that holds nothing but the pictures of this item. Null
  /// for an id that would name another folder.
  static String? cloudFolder(String type, String id) => !_isPlain(id)
      ? null
      : switch (type) {
          'character' => '$cloudBase/gallery/$id',
          'persona' => '$cloudBase/persona_avatars/$id',
          _ => null,
        };

  static bool _isPlain(String id) =>
      id.trim() == id &&
      id.isNotEmpty &&
      !id.startsWith('.') &&
      !RegExp(r'[/\\:\x00-\x1f]').hasMatch(id);

  // ── Cloud ──

  /// Notes what is about to be deleted, so a push that stops in between does
  /// not forget the pictures.
  Future<void> announce(Iterable<SyncManifestEntry> entries) async {
    final keys = {
      for (final e in entries)
        if (e.deleted && handles(e.type)) e.key,
    };
    if (keys.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _pendingKey,
      {...?prefs.getStringList(_pendingKey), ...keys}.toList(),
    );
  }

  /// Moves the pictures of what this device deleted to the cloud's trash. The
  /// published manifest must list the item as deleted, no other push may be
  /// bringing it back, and it must not exist here.
  Future<void> trashAnnounced(
    Future<SyncPublicationView> Function() readCloud,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final pending = prefs.getStringList(_pendingKey) ?? const <String>[];
    if (pending.isEmpty) return;
    final view = await readCloud();
    final listed = view.manifest?.entries;
    if (!view.complete || listed == null) return;
    final left = <String>[];
    for (final key in pending) {
      try {
        if (!await _trash(key, listed, view)) left.add(key);
      } catch (e) {
        debugPrint('[sync] pictures of a deleted item: ${e.runtimeType}');
        left.add(key);
      }
    }
    left.isEmpty
        ? await prefs.remove(_pendingKey)
        : await prefs.setStringList(_pendingKey, left);
  }

  /// Whether nothing is left to do for [key].
  Future<bool> _trash(
    String key,
    Map<String, SyncManifestEntry> listed,
    SyncPublicationView view,
  ) async {
    final colon = key.indexOf(':');
    if (colon < 0) return true;
    final type = key.substring(0, colon);
    final id = key.substring(colon + 1);
    final folder = cloudFolder(type, id);
    if (folder == null) return true;
    final entry = listed[key];
    // Not listed says nothing about whether it was deleted.
    if (entry == null) return false;
    // It is back.
    if (!entry.deleted || await _exists(type, id)) return true;
    if (view.notices.values.any(
      (notice) => notice.changes[key]?.entry.deleted == false,
    )) {
      return false;
    }
    try {
      await _adapter.trash(folder);
    } on CloudFileNotFoundException {
      // It had none, or another device was first.
    }
    return true;
  }

  Future<bool> _exists(String type, String id) async => type == 'character'
      ? await _characters.getById(id) != null
      : await _personas.getById(id) != null;

  // ── Here ──

  /// Runs [delete], which removes the item from the library, and then deletes
  /// its picture files, unless something else shows them.
  Future<void> deleteHere(
    String type,
    String id,
    Future<void> Function() delete,
  ) async {
    final avatar = type == 'character'
        ? (await _characters.getById(id))?.avatarPath
        : (await _personas.getById(id))?.avatarPath;
    await delete();
    if (!_isPlain(id)) return;
    try {
      if (await _exists(type, id)) return;
      final used = await _picturesInUse();
      await _deleteAvatar(avatar, used);
      if (type == 'character') await _deleteGallery(id, used);
    } catch (e) {
      // The deletion itself is done; only disk space is lost.
      debugPrint('[sync] files of a deleted item: ${e.runtimeType}');
    }
  }

  Future<Set<String>> _picturesInUse() async => {
    for (final path in [
      for (final c in await _characters.getAll()) ...[
        c.avatarPath,
        for (final image in c.gallery) image.imagePath,
      ],
      for (final persona in await _personas.getAll()) persona.avatarPath,
      for (final preset in await _presets.getAll()) preset.imagePath,
    ])
      if (path != null && path.isNotEmpty)
        if (_images.absolutePath(path) case final absolute?)
          p.canonicalize(absolute),
  };

  Future<void> _deleteAvatar(String? stored, Set<String> used) async {
    final path = stored == null || stored.isEmpty
        ? null
        : _images.absolutePath(stored);
    final avatars = _images.absolutePath('avatars');
    final thumbnails = _images.absolutePath('thumbnails');
    if (path == null ||
        avatars == null ||
        !p.isWithin(avatars, path) ||
        used.contains(p.canonicalize(path))) {
      return;
    }
    await _deleteFile(File(path));
    if (thumbnails == null) return;
    final name = p.basenameWithoutExtension(path);
    final own = p.basenameWithoutExtension(p.canonicalize(path));
    // Another avatar of that name has the same thumbnail.
    if (used.any((u) => p.basenameWithoutExtension(u) == own)) {
      return;
    }
    for (final ext in kThumbnailExtensions) {
      await _deleteFile(File(p.join(thumbnails, '$name.$ext')));
    }
  }

  Future<void> _deleteGallery(String id, Set<String> used) async {
    final path = _images.absolutePath('gallery/$id');
    if (path == null) return;
    if (used.any((u) => p.isWithin(p.canonicalize(path), u))) return;
    final folder = Directory(path);
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  static Future<void> _deleteFile(File file) async {
    if (await file.exists()) await file.delete();
  }
}

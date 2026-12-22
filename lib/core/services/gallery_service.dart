import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../db/repositories/character_repo.dart';
import '../models/gallery_entry.dart';
import '../services/image_storage_service.dart';
import '../utils/id_generator.dart';

class GalleryService {
  final CharacterRepo _characterRepo;
  final ImageStorageService _imageStorage;

  GalleryService(this._characterRepo, this._imageStorage);

  Future<List<GalleryEntry>> getGallery(String charId) async {
    final c = await _characterRepo.getById(charId);
    return c?.gallery ?? [];
  }

  Future<GalleryEntry> addImage(
    String charId,
    String imagePath, {
    String? label,
  }) async {
    final sourceFile = File(_imageStorage.absolutePath(imagePath) ?? imagePath);
    if (!await sourceFile.exists()) {
      throw Exception('Image file not found: $imagePath');
    }

    final ext = p.extension(imagePath).replaceFirst('.', '');
    return addImageBytes(
      charId,
      await sourceFile.readAsBytes(),
      ext,
      label: label,
    );
  }

  Future<GalleryEntry> addImageBytes(
    String charId,
    List<int> bytes,
    String ext, {
    String? label,
  }) async {
    final id = 'gal_${generateId()}';
    final destPath = await _imageStorage.saveBytes(
      bytes is! Uint8List ? Uint8List.fromList(bytes) : bytes,
      'gallery/$charId',
      id,
      ext,
    );

    final entry = GalleryEntry(
      id: id,
      characterId: charId,
      imagePath: destPath,
      label: label,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );

    await _characterRepo.mutate(
      charId,
      (latest) => latest.copyWith(gallery: [...latest.gallery, entry]),
    );

    return entry;
  }

  Future<void> deleteImage(String charId, String entryId) async {
    var removed = <GalleryEntry>[];
    final saved = await _characterRepo.mutate(charId, (latest) {
      removed = latest.gallery.where((e) => e.id == entryId).toList();
      return latest.copyWith(
        gallery: latest.gallery.where((e) => e.id != entryId).toList(),
      );
    });
    if (saved == null) return;

    // After the entry is gone: a crash in between leaves an unused file, not
    // an entry without its picture.
    final inUse = saved.gallery.map((e) => e.imagePath).toSet();
    for (final entry in removed) {
      if (inUse.contains(entry.imagePath)) continue;
      final file = File(
        _imageStorage.absolutePath(entry.imagePath) ?? entry.imagePath,
      );
      if (await file.exists()) await file.delete();
    }
  }

  Future<void> setAsAvatar(String charId, String entryId) async {
    final c = await _characterRepo.getById(charId);
    final entry = c?.gallery.where((e) => e.id == entryId).firstOrNull;
    if (entry == null) return;

    final sourceFile = File(
      _imageStorage.absolutePath(entry.imagePath) ?? entry.imagePath,
    );
    if (!await sourceFile.exists()) return;

    final avatarPath = await _imageStorage.saveAvatar(
      charId,
      await sourceFile.readAsBytes(),
    );
    await _characterRepo.mutate(
      charId,
      (latest) => latest.copyWith(avatarPath: avatarPath),
    );
  }
}

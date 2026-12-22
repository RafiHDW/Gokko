import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../core/models/gallery_entry.dart';
import '../../../core/models/preset.dart';
import '../../../core/services/preset_image_paths.dart';
import '../cloud_adapter.dart';
import '../sync_models.dart';
import '../sync_repo_interfaces.dart';
import 'sync_image_hashes.dart';
import 'sync_queue.dart';

/// A picture downloaded from the cloud.
typedef CloudImage = ({Uint8List bytes, String ext});

/// Moves avatars, gallery images and preset covers between this device and the
/// cloud. A failed transfer throws, so the queue retries it and the entry it
/// belongs to is not recorded as synced; only a file that is not there is
/// no error.
class SyncBinaryAssetSyncer {
  final CloudAdapter _adapter;
  final SyncPresetStore _presetRepo;
  final SyncImageStore _imageStorage;

  /// Cloud paths this push already wrote, so a retry sends only the rest.
  final Set<String> _uploaded = {};

  SyncBinaryAssetSyncer(this._adapter, this._presetRepo, this._imageStorage);

  /// Extensions tried when the one a picture was stored with finds nothing.
  static const _imageExtensions = ['png', 'jpg', 'webp', 'gif'];

  void beginPush() => _uploaded.clear();

  /// Uploads the avatar stored at [avatarPath], if there is one. False when it
  /// is no longer the picture [expectedHash] describes.
  Future<bool> pushAvatar(
    String? avatarPath, {
    required String expectedHash,
    required String folder,
    required String Function(String ext) cloudPathFor,
  }) async {
    final file = _fileOf(avatarPath);
    if (file == null || !await file.exists()) return expectedHash.isEmpty;
    final bytes = await file.readAsBytes();
    if (SyncImageHashes.ofBytes(bytes) != expectedHash) return false;
    final path = cloudPathFor(_extensionOf(avatarPath!));
    if (_uploaded.contains(path)) return true;
    await _adapter.ensureFolder(folder);
    await _adapter.uploadBinary(path, bytes);
    _uploaded.add(path);
    return true;
  }

  Future<void> pushGallery(String charId, List<GalleryEntry> images) async {
    if (images.isEmpty) return;
    final folder = '$cloudBase/gallery/$charId';
    await _uploadEach([
      for (final e in images)
        (
          local: e.imagePath,
          folder: folder,
          cloud: galleryCloudPath(charId, e.id, _extensionOf(e.imagePath)),
        ),
    ]);
  }

  /// Uploads every preset cover that lives on this device.
  ///
  /// Presets travel as one `theme_presets` singleton, so this runs once for the
  /// whole list instead of per entry. Covers pointing at a bundled `assets/...`
  /// path are skipped — they ship with the app on every device.
  Future<void> pushPresetImages() async {
    await _uploadEach([
      for (final preset in await _presetRepo.getAll())
        if (_ownCover(preset) case final path?)
          (
            local: path,
            folder: '$cloudBase/preset_images/${preset.id}',
            cloud: presetImageCloudPath(preset.id, _extensionOf(path)),
          ),
    ]);
  }

  /// One failure does not keep the others from being sent.
  Future<void> _uploadEach(
    List<({String local, String folder, String cloud})> images,
  ) async {
    final errors = <Object>[];
    for (final image in images) {
      if (_uploaded.contains(image.cloud)) continue;
      final file = _fileOf(image.local);
      if (file == null || !await file.exists()) continue;
      try {
        final bytes = await file.readAsBytes();
        await _adapter.ensureFolder(image.folder);
        await _adapter.uploadBinary(image.cloud, bytes);
        _uploaded.add(image.cloud);
      } catch (e) {
        errors.add(e);
      }
    }
    if (errors.isNotEmpty) throw SyncQueueAggregateError(errors);
  }

  /// Downloads the covers [presets] name and this device does not have. The
  /// result maps a preset to its cover path where the cloud had the picture in
  /// another format than the preset says.
  ///
  /// The stored path is relative and carries its own version suffix, so it is
  /// valid on every device and never rewritten here — the pull only has to put
  /// the bytes where the path already points. A cover that is not in the cloud
  /// is left alone: the next push from the device that owns the file must not
  /// be told the image is gone, and the UI simply shows no cover meanwhile.
  Future<Map<String, String>> fetchPresetImages(
    Iterable<Preset> presets,
  ) async {
    final moved = <String, String>{};
    final errors = <Object>[];
    for (final preset in presets) {
      final path = _ownCover(preset);
      if (path == null) continue;
      final storageId = presetImageStorageIdOf(path);
      if (storageId == null) continue;
      final file = _fileOf(path);
      if (file != null && await file.exists()) continue;
      try {
        final image = await download(
          (ext) => presetImageCloudPath(preset.id, ext),
          path,
        );
        if (image == null) continue;
        await _imageStorage.saveBytes(
          image.bytes,
          'avatars',
          storageId,
          image.ext,
        );
        final relative = presetImageRelativePath(storageId, image.ext);
        if (relative != path) moved[preset.id] = relative;
      } catch (e) {
        errors.add(e);
      }
    }
    if (errors.isNotEmpty) throw SyncQueueAggregateError(errors);
    return moved;
  }

  /// [fetchPresetImages] for the presets stored here.
  Future<void> pullPresetImages() async =>
      movePresetImages(await fetchPresetImages(await _presetRepo.getAll()));

  Future<void> movePresetImages(Map<String, String> moved) async {
    for (final e in moved.entries) {
      final preset = await _presetRepo.getById(e.key);
      if (preset == null) continue;
      await _presetRepo.put(preset.copyWith(imagePath: e.value));
    }
  }

  /// The picture at [cloudPathFor], trying the extension of [storedPath] first.
  /// Null when the cloud has none.
  Future<CloudImage?> download(
    String Function(String ext) cloudPathFor,
    String? storedPath,
  ) async {
    for (final ext in _extensionsToProbe(storedPath)) {
      try {
        final bytes = await _adapter.downloadBinary(cloudPathFor(ext));
        if (bytes.isNotEmpty) return (bytes: bytes, ext: ext);
      } on CloudFileNotFoundException {
        // Perhaps stored in another format.
      }
    }
    return null;
  }

  /// Stores [image] as the avatar of [id], with a new thumbnail: lists show
  /// that, and the one there is of the previous picture.
  Future<String> saveAvatar(String id, CloudImage image) async {
    final storage = _imageStorage;
    final path = await storage.saveBytes(image.bytes, 'avatars', id, image.ext);
    if (storage is SyncThumbnailStore) {
      try {
        await (storage as SyncThumbnailStore).saveThumbnail(id, image.bytes);
      } catch (e) {
        debugPrint('[sync] thumbnail failed for $id: ${e.runtimeType}');
      }
    }
    return path;
  }

  Future<String> saveGalleryImage(
    String charId,
    String imageId,
    CloudImage image,
  ) => _imageStorage.saveBytes(
    image.bytes,
    'gallery/$charId',
    imageId,
    image.ext,
  );

  Future<bool> hasFile(String? path) async =>
      await _fileOf(path)?.exists() ?? false;

  Future<int> sizeOf(String? path) async => await _fileOf(path)?.length() ?? 0;

  Future<void> deleteFile(String? path) async {
    try {
      await _fileOf(path)?.delete();
    } on FileSystemException {
      // Already gone, or in use: only disk space is lost.
    }
  }

  File? _fileOf(String? path) {
    if (path == null || path.isEmpty) return null;
    final absolute = _imageStorage.absolutePath(path);
    return absolute == null ? null : File(absolute);
  }

  /// The cover file of [preset]. Bundled covers (a cloned featured preset)
  /// exist in every install, so they are neither uploaded nor downloaded.
  static String? _ownCover(Preset preset) {
    final path = preset.imagePath;
    return path == null || path.isEmpty || isPresetAssetImage(path)
        ? null
        : path;
  }

  static String _extensionOf(String path) => path.split('.').last;

  static List<String> _extensionsToProbe(String? storedPath) {
    final own = storedPath == null ? '' : _extensionOf(storedPath);
    return {
      if (RegExp(r'^[A-Za-z0-9]{1,5}$').hasMatch(own)) own,
      ..._imageExtensions,
    }.toList();
  }
}

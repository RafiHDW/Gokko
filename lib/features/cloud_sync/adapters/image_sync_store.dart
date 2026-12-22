import 'dart:typed_data';

import '../../../core/services/image_storage_service.dart';
import '../sync_repo_interfaces.dart';

/// The app's image storage as cloud sync uses it.
class ImageSyncStore implements SyncImageStore, SyncThumbnailStore {
  final ImageStorageService _storage;

  ImageSyncStore(this._storage);

  @override
  String? absolutePath(String? relativePath) =>
      _storage.absolutePath(relativePath);

  @override
  Future<String> saveBytes(
    Uint8List bytes,
    String subfolder,
    String filename,
    String ext,
  ) => _storage.saveBytes(bytes, subfolder, filename, ext);

  @override
  Future<void> saveThumbnail(String name, Uint8List imageBytes) =>
      _storage.saveThumbnail(name, imageBytes);
}

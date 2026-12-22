import 'dart:typed_data';

export '../../core/application/sync_repo_interfaces.dart';
export '../../shared/application/sync_theme_store.dart';

import 'sync_models.dart';

/// The installed plugins as two sync entities: `plugins`, which always
/// travels, and `plugin_data`, which travels only with keys, because a plugin
/// may keep one anywhere. The files go as one zip per plugin and entity.
abstract class SyncPluginStore {
  /// The packages: see `PluginSnapshot.packagesPayload`.
  Future<Map<String, dynamic>> readPackages();

  /// What the plugins saved: see `PluginSnapshot.dataPayload`.
  Future<Map<String, dynamic>> readData();

  /// Plugin [id]'s package, or with [data] what it saved, as a zip.
  Future<Uint8List> pack(String id, {required bool data});

  /// Makes this device's plugins those of [payload], fetching each package
  /// that differs with [download]. [withData] allows taking the plugin data
  /// that older versions sent along.
  Future<void> applyPackages(
    Map<String, dynamic> payload,
    Future<Uint8List> Function(String id) download, {
    required bool withData,
  });

  /// Takes over plugin data; plugins [payload] does not list keep theirs.
  Future<void> applyData(
    Map<String, dynamic> payload,
    Future<Uint8List> Function(String id) download,
  );
}

/// An image store that also keeps the small avatars lists show.
abstract interface class SyncThumbnailStore {
  /// Replaces the thumbnail of avatar [name].
  Future<void> saveThumbnail(String name, Uint8List imageBytes);
}

abstract class SyncManifestProvider {
  Future<SyncManifest> buildLocalManifest({
    SyncManifest? cloudManifest,
    bool applyAcceptedHashes = true,
  });
  Future<SyncManifest> readLocalManifest();
  Future<void> writeLocalManifest(SyncManifest manifest);
  Future<void> clearLocalManifest();
  Future<void> clearDeleted(Set<String> keys);
  Future<String> getDeviceId();
  Future<bool> isDeleted(String type, String id);
}
